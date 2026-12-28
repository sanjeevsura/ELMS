"""
Deterministic Multi-Vehicle Traffic Simulation Controller for ELMS.

Exercises the exact production mathematical engine and corridor service on every tick.
Supports N=4..100 reproducible vehicles, strict simulation_run_id namespace isolation
(never mixes or leaks with live records or subsequent runs), optional auto-drive,
and automatic cleanup of transient simulated vehicle records on stop.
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
    road_geometry_verified: bool = False
    has_curb_or_median_data: bool = False
    left_lane_available: Optional[bool] = None
    right_lane_available: Optional[bool] = None
    gps_accuracy_m: Optional[float] = 3.0


class SimulationController:
    """Deterministic namespace-isolated asyncio simulation runner."""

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

        self._dest_lat, self._dest_lon = destination_point(
            self._emg_lat, self._emg_lon, self._emg_heading, 2500.0
        )

        db = db_manager.require_db()
        # Clean up any leftover previous simulated records so runs never contaminate one another
        await db.vehicles.delete_many({"is_simulated": True})

        existing_emg = await db.emergencies.find_one({"emergency_id": req.emergency_id})
        if existing_emg and existing_emg.get("status") == "ACTIVE":
            await emergency_service.stop_emergency(req.emergency_id)

        def place_relative(long_m: float, lat_offset_m: float) -> tuple[float, float]:
            if long_m >= 0.0:
                fwd_lat, fwd_lon = destination_point(
                    self._emg_lat, self._emg_lon, self._emg_heading, long_m
                )
            else:
                fwd_lat, fwd_lon = destination_point(
                    self._emg_lat, self._emg_lon, (self._emg_heading + 180.0) % 360.0, abs(long_m)
                )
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
                road_geometry_verified=True,
                has_curb_or_median_data=True,
                left_lane_available=True,
                right_lane_available=True,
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
                road_geometry_verified=True,
                has_curb_or_median_data=True,
                left_lane_available=True,
                right_lane_available=True,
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
                road_geometry_verified=True,
                has_curb_or_median_data=True,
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

        # Deterministic extra vehicles when scaling N > 4 (10, 20, 50, 100)
        for idx in range(5, req.vehicle_count + 1):
            vid = f"V{100 + idx}"
            bucket = idx % 4
            if bucket == 0:
                long_m = 80.0 + float((idx * 17) % 160)
                lat_m = self._rng.choice([-1.5, 0.0, 1.5])
                hdg = self._emg_heading
                role = "extra_forward"
            elif bucket == 1:
                long_m = -20.0 - float((idx * 13) % 140)
                lat_m = 0.0
                hdg = self._emg_heading
                role = "extra_trailing"
            elif bucket == 2:
                long_m = 40.0 + float((idx * 19) % 240)
                lat_m = 8.5  # adjacent frontage/parallel road (> 6.5m)
                hdg = self._emg_heading
                role = "extra_adjacent_road"
            else:
                long_m = 50.0 + float((idx * 23) % 300)
                lat_m = -4.5
                hdg = (self._emg_heading + 180.0) % 360.0
                role = "extra_opposite"

            p_lat, p_lon = place_relative(long_m, lat_m)
            self._vehicles.append(
                SimVehicleState(
                    vehicle_id=vid,
                    role=role,
                    lat=p_lat,
                    lon=p_lon,
                    heading=hdg,
                    speed_kmh=30.0 + float((idx * 3) % 20),
                    longitudinal_m=long_m,
                    lateral_m=lat_m,
                    road_geometry_verified=(bucket == 0),
                    has_curb_or_median_data=(bucket == 0),
                    left_lane_available=True,
                    right_lane_available=True,
                )
            )

        for sv in self._vehicles:
            await vehicle_service.register_vehicle(
                VehicleRegisterRequest(
                    vehicle_id=sv.vehicle_id,
                    latitude=sv.lat,
                    longitude=sv.lon,
                    heading=sv.heading,
                    speed_kmh=sv.speed_kmh,
                    gps_accuracy_m=sv.gps_accuracy_m,
                    vehicle_type="CAR",
                    location_sharing=True,
                    is_simulated=True,
                    simulation_run_id=self.simulation_run_id,
                    road_geometry_verified=sv.road_geometry_verified,
                    has_curb_or_median_data=sv.has_curb_or_median_data,
                    left_lane_available=sv.left_lane_available,
                    right_lane_available=sv.right_lane_available,
                )
            )

        start_res = await emergency_service.start_emergency(
            EmergencyStartRequest(
                emergency_id=self.emergency_id,
                emergency_type=self._emg_type,
                latitude=self._emg_lat,
                longitude=self._emg_lon,
                heading=self._emg_heading,
                speed_kmh=self._emg_speed_kmh,
                gps_accuracy_m=3.0,
                destination=LatLonPoint(latitude=self._dest_lat, longitude=self._dest_lon),
                is_simulated=True,
                simulation_run_id=self.simulation_run_id,
            )
        )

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
                    "vehicle_count": len(self._vehicles),
                },
            }
        )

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
            "corridor": start_res.get("corridor"),
        }

    async def step_once(self) -> Dict[str, Any]:
        """Advance emergency + simulated vehicles by 1 step using the real production pipeline."""
        if self.emergency_id is None:
            raise RuntimeError("No active simulation emergency_id.")

        dt = 1.0
        self.tick_count += 1

        if self.auto_drive:
            step_m = (self._emg_speed_kmh / 3.6) * dt
            if 10 <= self.tick_count <= 20:
                self._emg_heading = (self._emg_heading + 1.5) % 360.0
            self._emg_lat, self._emg_lon = destination_point(
                self._emg_lat, self._emg_lon, self._emg_heading, step_m
            )
            self._dest_lat, self._dest_lon = destination_point(
                self._emg_lat, self._emg_lon, self._emg_heading, 2000.0
            )

        for sv in self._vehicles:
            if sv.vehicle_id == "V102" and 8 <= self.tick_count <= 16:
                shift_bearing = (self._emg_heading - 90.0) % 360.0
                sv.lat, sv.lon = destination_point(sv.lat, sv.lon, shift_bearing, 0.45)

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
                    gps_accuracy_m=sv.gps_accuracy_m,
                    location_sharing=True,
                    is_simulated=True,
                    simulation_run_id=self.simulation_run_id,
                    road_geometry_verified=sv.road_geometry_verified,
                    has_curb_or_median_data=sv.has_curb_or_median_data,
                    left_lane_available=sv.left_lane_available,
                    right_lane_available=sv.right_lane_available,
                ),
                bypass_jump_check=True,
            )

        result = await corridor_service.process_emergency_update(
            emergency_id=self.emergency_id,
            req=EmergencyUpdateRequest(
                latitude=self._emg_lat,
                longitude=self._emg_lon,
                speed_kmh=self._emg_speed_kmh,
                heading=self._emg_heading,
                gps_accuracy_m=3.0,
                emergency_type=self._emg_type,
                destination=LatLonPoint(latitude=self._dest_lat, longitude=self._dest_lon),
                is_simulated=True,
                simulation_run_id=self.simulation_run_id,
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
            if emg_doc and emg_doc.get("status") == "ACTIVE":
                await emergency_service.stop_emergency(emg_id)

        # Clean up ephemeral simulated vehicle records so they cannot contaminate future runs
        if db_manager.connected and db_manager.db is not None and run_id:
            await db_manager.db.vehicles.delete_many(
                {"is_simulated": True, "simulation_run_id": run_id}
            )
            for sv in self._vehicles:
                engine.gps_filter.reset(sv.vehicle_id)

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
