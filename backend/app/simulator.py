"""
Deterministic Multi-Vehicle Traffic Simulation Controller for ELMS.

Exercises the exact production mathematical engine and corridor service on every tick.
Supports 4 reproducible test vehicles (V101-V104), optional emergency auto-drive,
start/pause/resume/stop controls, and MongoDB simulation_runs logging.
"""

from __future__ import annotations

import asyncio
import logging
import random
from dataclasses import dataclass
from typing import Any, Dict, List, Optional
from uuid import uuid4

from app.config import get_settings
from app.database import db_manager
from app.engine import engine
from app.models import (
    EmergencyStartRequest,
    EmergencyType,
    EmergencyUpdateRequest,
    LatLonPoint,
    SimulationScenarioRequest,
    VehicleLocationUpdateRequest,
    VehicleRegisterRequest,
)
from app.services.corridor_service import corridor_service
from app.services.emergency_service import emergency_service
from app.services.vehicle_service import vehicle_service
from app.utils.geo_utils import destination_point
from app.utils.time_utils import utc_iso
from app.websocket_manager import ws_manager

logger = logging.getLogger(__name__)


@dataclass
class SimVehicleState:
    vehicle_id: str
    role: str
    lat: float
    lon: float
    heading: float
    speed_kmh: float
    longitudinal_m: float
    lateral_m: float


class SimulationController:
    """Deterministic asyncio simulation runner."""

    def __init__(self) -> None:
        self._task: Optional[asyncio.Task] = None
        self.running: bool = False
        self.paused: bool = False
        self.simulation_run_id: Optional[str] = None
        self.scenario_id: Optional[str] = None
        self.emergency_id: Optional[str] = None
        self.auto_drive: bool = True
        self.tick_count: int = 0
        self._rng: Optional[random.Random] = None

        # Current emergency & vehicle states
        self._emg_lat: float = 12.9716
        self._emg_lon: float = 77.5946
        self._emg_heading: float = 90.0
        self._emg_speed_kmh: float = 54.0
        self._emg_type: EmergencyType = EmergencyType.AMBULANCE
        self._dest_lat: float = 12.9716
        self._dest_lon: float = 77.6146
        self._vehicles: List[SimVehicleState] = []

    def status(self) -> Dict[str, Any]:
        return {
            "running": self.running,
            "paused": self.paused,
            "simulation_run_id": self.simulation_run_id,
            "scenario_id": self.scenario_id,
            "emergency_id": self.emergency_id,
            "auto_drive": self.auto_drive,
            "tick_count": self.tick_count,
            "vehicles": [v.vehicle_id for v in self._vehicles],
        }

    async def start(self, req: SimulationScenarioRequest) -> Dict[str, Any]:
        if self.running:
            raise ValueError(
                f"Simulation '{self.simulation_run_id}' is already running for '{self.emergency_id}'. "
                "Stop the active simulation before spawning another."
            )

        # Fail before mutating controller state or database records if the standard
        # demo IDs are already associated with real vehicles or a live mission.
        db = db_manager.require_db()
        live = {"is_simulated": {"$ne": True}}
        if await db.emergencies.find_one({"status": "ACTIVE", **live}):
            raise ValueError("Stop the live mission before running a simulation in this backend.")
        if await db.emergencies.find_one({"emergency_id": req.emergency_id, **live}):
            raise ValueError("Simulation emergency ID belongs to a real mission. Use an isolated demo database.")
        if await db.vehicles.find_one({"vehicle_id": {"$in": ["V101", "V102", "V103", "V104"]}, **live}):
            raise ValueError("Simulation vehicle IDs are registered as real vehicles. Use an isolated demo database.")

        settings = get_settings()
        seed = req.seed if req.seed is not None else settings.SIMULATION_SEED
        self._rng = random.Random(seed)

        self.simulation_run_id = f"SIM-{uuid4().hex[:8].upper()}"
        self.scenario_id = req.scenario_id
        self.emergency_id = req.emergency_id
        self.auto_drive = req.auto_drive
        self.tick_count = 0
        self.paused = False

        self._emg_lat = req.origin_lat
        self._emg_lon = req.origin_lon
        self._emg_heading = float(req.heading % 360.0)
        self._emg_speed_kmh = float(req.speed_kmh)
        self._emg_type = req.emergency_type

        # Destination 2.5 km ahead along initial heading
        self._dest_lat, self._dest_lon = destination_point(
            self._emg_lat, self._emg_lon, self._emg_heading, 2500.0
        )

        # Only an existing simulated mission may be stopped by the simulator.
        existing_emg = await db.emergencies.find_one({"emergency_id": req.emergency_id})
        if existing_emg and existing_emg.get("status") == "ACTIVE" and existing_emg.get("is_simulated"):
            await emergency_service.stop_emergency(req.emergency_id)

        # Deterministic placement of the 4 canonical scenario vehicles relative to origin
        # Helper computes (lat, lon) from longitudinal (ahead) and signed lateral (right > 0, left < 0)
        def place_relative(long_m: float, lat_offset_m: float) -> tuple[float, float]:
            fwd_lat, fwd_lon = destination_point(self._emg_lat, self._emg_lon, self._emg_heading, long_m)
            if abs(lat_offset_m) < 1e-6:
                return fwd_lat, fwd_lon
            side_bearing = (self._emg_heading + (90.0 if lat_offset_m >= 0 else -90.0)) % 360.0
            return destination_point(fwd_lat, fwd_lon, side_bearing, abs(lat_offset_m))

        v101_lat, v101_lon = place_relative(60.0, 0.0)
        v102_lat, v102_lon = place_relative(135.0, -1.2)
        v103_lat, v103_lon = place_relative(95.0, 4.8)
        v104_lat, v104_lon = place_relative(220.0, -4.5)

        self._vehicles = [
            SimVehicleState(
                vehicle_id="V101",
                role="blocking_ahead",
                lat=v101_lat,
                lon=v101_lon,
                heading=self._emg_heading,
                speed_kmh=22.0,
                longitudinal_m=60.0,
                lateral_m=0.0,
            ),
            SimVehicleState(
                vehicle_id="V102",
                role="lateral_shift",
                lat=v102_lat,
                lon=v102_lon,
                heading=self._emg_heading,
                speed_kmh=34.0,
                longitudinal_m=135.0,
                lateral_m=-1.2,
            ),
            SimVehicleState(
                vehicle_id="V103",
                role="adjacent_lane",
                lat=v103_lat,
                lon=v103_lon,
                heading=self._emg_heading,
                speed_kmh=44.0,
                longitudinal_m=95.0,
                lateral_m=4.8,
            ),
            SimVehicleState(
                vehicle_id="V104",
                role="opposite_direction",
                lat=v104_lat,
                lon=v104_lon,
                heading=(self._emg_heading + 180.0) % 360.0,
                speed_kmh=42.0,
                longitudinal_m=220.0,
                lateral_m=-4.5,
            ),
        ]

        # Register all 4 simulated vehicles in MongoDB
        for sv in self._vehicles:
            await vehicle_service.register_vehicle(
                VehicleRegisterRequest(
                    vehicle_id=sv.vehicle_id,
                    latitude=sv.lat,
                    longitude=sv.lon,
                    heading=sv.heading,
                    speed_kmh=sv.speed_kmh,
                    vehicle_type="CAR",
                    location_sharing=True,
                    is_simulated=True,
                )
            )

        # Start emergency mission through production service
        start_res = await emergency_service.start_emergency(
            EmergencyStartRequest(
                emergency_id=self.emergency_id,
                emergency_type=self._emg_type,
                latitude=self._emg_lat,
                longitude=self._emg_lon,
                heading=self._emg_heading,
                speed_kmh=self._emg_speed_kmh,
                destination=LatLonPoint(latitude=self._dest_lat, longitude=self._dest_lon),
                is_simulated=True,
            )
        )

        # Log simulation_run record
        await db.simulation_runs.insert_one(
            {
                "simulation_run_id": self.simulation_run_id,
                "scenario_id": self.scenario_id,
                "emergency_id": self.emergency_id,
                "seed": seed,
                "auto_drive": self.auto_drive,
                "vehicle_count": len(self._vehicles),
                "started_at": utc_iso(),
                "ended_at": None,
                "cycles": 0,
                "status": "RUNNING",
                "config": {
                    "origin_lat": req.origin_lat,
                    "origin_lon": req.origin_lon,
                    "heading": self._emg_heading,
                    "speed_kmh": self._emg_speed_kmh,
                    "interval_sec": settings.SIMULATION_INTERVAL,
                },
            }
        )

        # Execute initial tick immediately so first cycle metrics & actions are ready
        initial_tick = await self.step_once()

        self.running = True
        self._task = asyncio.create_task(self._run_loop(settings.SIMULATION_INTERVAL))

        sim_event = ws_manager.build_event(
            event="SIMULATION_STARTED",
            emergency_id=self.emergency_id,
            payload={
                "simulation_run_id": self.simulation_run_id,
                "scenario_id": self.scenario_id,
                "vehicles": [v.vehicle_id for v in self._vehicles],
                "auto_drive": self.auto_drive,
            },
        )
        await ws_manager.broadcast_all(sim_event)

        return {
            "status": "RUNNING",
            "simulation_run_id": self.simulation_run_id,
            "scenario_id": self.scenario_id,
            "emergency_id": self.emergency_id,
            "seed": seed,
            "spawned_vehicles": [
                {"vehicle_id": v.vehicle_id, "role": v.role, "latitude": v.lat, "longitude": v.lon}
                for v in self._vehicles
            ],
            "initial_evaluation": initial_tick.get("evaluations", []),
            "corridor": initial_tick.get("corridor", start_res.get("corridor")),
            **{k: initial_tick.get(k) for k in ("telemetry_status", "corridor_valid_until", "location_observed_at", "mission_updated_at", "mission_started_at", "pause_generation")},
        }

    async def step_once(self) -> Dict[str, Any]:
        """Advance emergency + 4 vehicles by 1 simulation step and invoke production engine."""
        if self.emergency_id is None:
            raise RuntimeError("No active simulation emergency_id.")

        dt = 1.0
        self.tick_count += 1

        # Advance emergency vehicle if auto_drive is enabled
        if self.auto_drive:
            step_m = (self._emg_speed_kmh / 3.6) * dt
            # Gentle arterial curve after tick 10 to exercise curved corridor geometry
            if 10 <= self.tick_count <= 20:
                self._emg_heading = (self._emg_heading + 1.5) % 360.0
            self._emg_lat, self._emg_lon = destination_point(
                self._emg_lat, self._emg_lon, self._emg_heading, step_m
            )
            self._dest_lat, self._dest_lon = destination_point(
                self._emg_lat, self._emg_lon, self._emg_heading, 2000.0
            )

        # Advance each simulated vehicle deterministically
        for sv in self._vehicles:
            # V102 executes a realistic lateral lane-shift left between ticks 8..16
            if sv.vehicle_id == "V102" and 8 <= self.tick_count <= 16:
                shift_bearing = (self._emg_heading - 90.0) % 360.0
                sv.lat, sv.lon = destination_point(sv.lat, sv.lon, shift_bearing, 0.45)

            # V104 loops ahead again once 250m behind so opposite traffic keeps flowing in demos
            if sv.vehicle_id == "V104" and self.tick_count % 25 == 0:
                fwd_lat, fwd_lon = destination_point(self._emg_lat, self._emg_lon, self._emg_heading, 180.0)
                side_b = (self._emg_heading - 90.0) % 360.0
                sv.lat, sv.lon = destination_point(fwd_lat, fwd_lon, side_b, 4.5)
                engine.gps_filter.reset(sv.vehicle_id)

            move_m = (sv.speed_kmh / 3.6) * dt
            sv.lat, sv.lon = destination_point(sv.lat, sv.lon, sv.heading, move_m)

            await vehicle_service.update_location(
                sv.vehicle_id,
                VehicleLocationUpdateRequest(
                    latitude=sv.lat,
                    longitude=sv.lon,
                    heading=sv.heading,
                    speed_kmh=sv.speed_kmh,
                    location_sharing=True,
                    is_simulated=True,
                ),
                bypass_jump_check=True,
            )

        # Run real production corridor update & scoring engine
        result = await corridor_service.process_emergency_update(
            emergency_id=self.emergency_id,
            req=EmergencyUpdateRequest(
                latitude=self._emg_lat,
                longitude=self._emg_lon,
                speed_kmh=self._emg_speed_kmh,
                heading=self._emg_heading,
                emergency_type=self._emg_type,
                destination=LatLonPoint(latitude=self._dest_lat, longitude=self._dest_lon),
                is_simulated=True,
            ),
            simulation_run_id=self.simulation_run_id,
            scenario_id=self.scenario_id,
            bypass_jump_check=True,
        )

        if db_manager.connected and db_manager.db is not None and self.simulation_run_id:
            await db_manager.db.simulation_runs.update_one(
                {"simulation_run_id": self.simulation_run_id},
                {"$set": {"cycles": self.tick_count}},
            )

        return result

    async def _run_loop(self, interval_sec: float) -> None:
        try:
            while self.running:
                await asyncio.sleep(interval_sec)
                if not self.running:
                    break
                if self.paused:
                    continue
                try:
                    await self.step_once()
                except Exception as exc:
                    logger.error("Simulation tick error: %s", exc)
        except asyncio.CancelledError:
            pass

    def pause(self) -> Dict[str, Any]:
        if not self.running:
            raise ValueError("No simulation is currently running.")
        self.paused = True
        return self.status()

    def resume(self) -> Dict[str, Any]:
        if not self.running:
            raise ValueError("No simulation is currently running.")
        self.paused = False
        return self.status()

    async def stop(self) -> Dict[str, Any]:
        was_running = self.running
        self.running = False
        self.paused = False

        if self._task is not None:
            self._task.cancel()
            try:
                await self._task
            except asyncio.CancelledError:
                pass
            self._task = None

        run_id = self.simulation_run_id
        emg_id = self.emergency_id

        if db_manager.connected and db_manager.db is not None and run_id:
            await db_manager.db.simulation_runs.update_one(
                {"simulation_run_id": run_id},
                {"$set": {"status": "STOPPED", "ended_at": utc_iso(), "cycles": self.tick_count}},
            )

        if emg_id and db_manager.connected and db_manager.db is not None:
            emg_doc = await db_manager.db.emergencies.find_one({"emergency_id": emg_id})
            if emg_doc and emg_doc.get("status") == "ACTIVE" and emg_doc.get("is_simulated"):
                await emergency_service.stop_emergency(emg_id)

        if emg_id:
            stop_event = ws_manager.build_event(
                event="SIMULATION_STOPPED",
                emergency_id=emg_id,
                payload={
                    "simulation_run_id": run_id,
                    "cycles": self.tick_count,
                    "stopped_at": utc_iso(),
                },
            )
            await ws_manager.broadcast_all(stop_event)

        return {
            "status": "STOPPED",
            "was_running": was_running,
            "simulation_run_id": run_id,
            "emergency_id": emg_id,
            "cycles": self.tick_count,
        }


sim_controller = SimulationController()
