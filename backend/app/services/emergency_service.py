"""Emergency mission start, stop, and active corridor query service."""

from __future__ import annotations

from typing import Any, Dict, Optional
from uuid import uuid4

from app.database import db_manager
from app.engine import engine
from app.models import (
    ActionType,
    EmergencyStartRequest,
    EmergencyStatus,
    EmergencyUpdateRequest,
)
from app.services.corridor_service import corridor_service
from app.services.guidance_service import active_mission_ids, publish_vehicle_guidance
from app.services.mission_lock import mission_state_lock
from app.services.mission_freshness import mission_telemetry
from app.security import auth_enabled
from app.services.vehicle_service import public_vehicle, vehicle_service
from app.utils.time_utils import accepted_telemetry_time, utc_iso, utc_now
from app.websocket_manager import ws_manager


class EmergencyService:
    """Manages active emergency missions in MongoDB and broadcasts lifecycle events."""

    async def start_emergency(self, req: EmergencyStartRequest) -> Dict[str, Any]:
        async with mission_state_lock():
            return await self._start_emergency(req)

    async def _start_emergency(self, req: EmergencyStartRequest) -> Dict[str, Any]:
        db = db_manager.require_db()
        received_at = utc_now()
        now = utc_iso(received_at)
        if auth_enabled() and not req.is_simulated and not req.client_timestamp:
            raise ValueError("Secure mission start requires a fresh GPS observation timestamp.")
        observed_at = utc_iso(accepted_telemetry_time(req.client_timestamp, received_at))

        existing = await db.emergencies.find_one({"emergency_id": req.emergency_id})
        if existing and existing.get("status") == EmergencyStatus.ACTIVE.value:
            # Prevent silent duplicate start; return clear conflict indicator or idempotent info
            raise ValueError(f"Emergency mission '{req.emergency_id}' is already ACTIVE.")
        if existing and bool(existing.get("is_simulated", False)) != req.is_simulated:
            raise ValueError("Emergency ID belongs to a different operating mode. Use an isolated database.")
        opposite_mode = {"is_simulated": {"$ne": True}} if req.is_simulated else {"is_simulated": True}
        if await db.emergencies.find_one({"status": EmergencyStatus.ACTIVE.value, **opposite_mode}):
            raise ValueError("Live and simulation missions cannot run together in the same backend.")

        engine.gps_filter.reset(req.emergency_id)
        corridor = engine.predict_corridor(
            emergency_id=req.emergency_id,
            emergency_type=req.emergency_type,
            raw_lat=req.latitude,
            raw_lon=req.longitude,
            heading=req.heading,
            speed_kmh=req.speed_kmh,
            destination=req.destination,
            use_ema=True,
            bypass_jump_check=True,
        )

        doc: Dict[str, Any] = {
            "emergency_id": req.emergency_id,
            "vehicle_id": req.vehicle_id or req.emergency_id,
            "emergency_type": req.emergency_type.value,
            "location": {
                "type": "Point",
                "coordinates": [corridor.smoothed_location.longitude, corridor.smoothed_location.latitude],
            },
            "raw_location": {
                "type": "Point",
                "coordinates": [req.longitude, req.latitude],
            },
            "heading": corridor.effective_heading,
            "speed_kmh": corridor.speed_kmh,
            "destination": (
                {
                    "type": "Point",
                    "coordinates": [req.destination.longitude, req.destination.latitude],
                }
                if req.destination
                else None
            ),
            "predicted_path": [wp.model_dump() for wp in corridor.waypoints],
            "corridor_polygon": corridor.corridor_polygon.model_dump(),
            "status": EmergencyStatus.ACTIVE.value,
            "is_simulated": req.is_simulated,
            "updated_at": now,
            "last_calculation_at": now,
            "location_observed_at": observed_at,
            "mission_started_at": now,
            "telemetry_paused": False,
            "pause_generation": None,
        }

        if existing:
            await db.emergencies.update_one({"emergency_id": req.emergency_id}, {"$set": doc})
            doc["created_at"] = existing.get("created_at", now)
        else:
            doc["created_at"] = now
            await db.emergencies.insert_one(doc)

        # Reset only this mission's cached decisions on restart; never reset
        # unrelated emergency guidance or mark positions fresh.
        await db.guidance_decisions.delete_many({"emergency_id": req.emergency_id})

        start_event = ws_manager.build_event(
            event="MISSION_STARTED",
            emergency_id=req.emergency_id,
            payload={
                "emergency_id": req.emergency_id,
                "emergency_type": req.emergency_type.value,
                "status": EmergencyStatus.ACTIVE.value,
                "corridor": corridor.model_dump(),
            },
        )
        await ws_manager.broadcast_all(start_event)

        # Immediately evaluate any already-registered nearby vehicles
        update_req = EmergencyUpdateRequest(
            latitude=req.latitude,
            longitude=req.longitude,
            speed_kmh=req.speed_kmh,
            heading=req.heading,
            emergency_type=req.emergency_type,
            destination=req.destination,
            is_simulated=req.is_simulated,
            client_timestamp=req.client_timestamp,
        )
        evaluation_result = await corridor_service._process_emergency_update(
            emergency_id=req.emergency_id,
            req=update_req,
            bypass_jump_check=True,
        )

        return {
            "status": EmergencyStatus.ACTIVE.value,
            "emergency_id": req.emergency_id,
            "emergency_type": req.emergency_type.value,
            "destination": doc.get("destination"),
            "corridor": evaluation_result["corridor"],
            "summary": evaluation_result["summary"],
            **{k: evaluation_result.get(k) for k in ("telemetry_status", "corridor_valid_until", "location_observed_at", "mission_updated_at", "mission_started_at", "pause_generation")},
        }

    async def pause_emergency(self, emergency_id: str) -> Dict[str, Any]:
        """Pause active telemetry without claiming the emergency has ended."""
        async with mission_state_lock():
            db = db_manager.require_db()
            existing = await db.emergencies.find_one({"emergency_id": emergency_id})
            if not existing:
                raise KeyError(f"Emergency '{emergency_id}' not found.")
            if existing.get("status") != EmergencyStatus.ACTIVE.value:
                raise ValueError("Only an active mission can be paused.")
            if existing.get("is_simulated"):
                raise ValueError("Use the demo simulator controls for synthetic missions.")
            if existing.get("telemetry_paused"):
                return {"status": "ACTIVE", "emergency_id": emergency_id, **mission_telemetry(existing)}
            now = utc_iso()
            generation = uuid4().hex
            fields = {"telemetry_paused": True, "pause_generation": generation,
                      "predicted_path": [], "corridor_polygon": None, "updated_at": now}
            await db.emergencies.update_one({"emergency_id": emergency_id}, {"$set": fields})
            affected = await db.guidance_decisions.find({"emergency_id": emergency_id}, {"vehicle_id": 1}).to_list(length=None)
            affected_ids = {d["vehicle_id"] for d in affected}
            displayed = await db.vehicles.find({"guidance_emergency_id": emergency_id}, {"vehicle_id": 1}).to_list(length=None)
            affected_ids.update(d["vehicle_id"] for d in displayed)
            await db.guidance_decisions.delete_many({"emergency_id": emergency_id})
            event = ws_manager.build_event(event="MISSION_PAUSED", emergency_id=emergency_id,
                payload={"status": "ACTIVE", **mission_telemetry({**existing, **fields})})
            await ws_manager.broadcast_to_emergency(emergency_id, event)
            for vehicle_id in affected_ids:
                # No generation secret or live geometry should be sent to drivers.
                driver_event = ws_manager.build_event(event="MISSION_PAUSED", emergency_id=emergency_id,
                    vehicle_id=vehicle_id, payload={"telemetry_status": "PAUSED"})
                await ws_manager.send_to_driver(vehicle_id, driver_event)
            remaining = await active_mission_ids(db, False)
            for vehicle_id in affected_ids:
                await db.vehicles.update_one({"vehicle_id": vehicle_id, "guidance_emergency_id": emergency_id},
                    {"$set": {"last_dispatched_action": ActionType.NO_ALERT.value, "guidance_valid_until": now}})
                await publish_vehicle_guidance(db, corridor_service.notifier, vehicle_id, remaining, now, now)
            return {"status": "ACTIVE", "emergency_id": emergency_id, **mission_telemetry({**existing, **fields})}

    async def stop_emergency(self, emergency_id: str) -> Dict[str, Any]:
        async with mission_state_lock():
            return await self._stop_emergency(emergency_id)

    async def _stop_emergency(self, emergency_id: str) -> Dict[str, Any]:
        db = db_manager.require_db()
        now = utc_iso()

        existing = await db.emergencies.find_one({"emergency_id": emergency_id})
        if not existing:
            raise KeyError(f"Emergency '{emergency_id}' not found.")

        await db.emergencies.update_one(
            {"emergency_id": emergency_id},
            {
                "$set": {
                    "status": EmergencyStatus.STOPPED.value,
                    "telemetry_paused": False,
                    "pause_generation": None,
                    "predicted_path": [],
                    "corridor_polygon": None,
                    "updated_at": now,
                }
            },
        )
        affected = await db.guidance_decisions.find({"emergency_id": emergency_id}, {"vehicle_id": 1}).to_list(length=None)
        affected_ids = {d["vehicle_id"] for d in affected}
        displayed = await db.vehicles.find({"guidance_emergency_id": emergency_id}, {"vehicle_id": 1}).to_list(length=None)
        affected_ids.update(d["vehicle_id"] for d in displayed)
        await db.guidance_decisions.delete_many({"emergency_id": emergency_id})
        engine.gps_filter.reset(emergency_id)

        stop_event = ws_manager.build_event(
            event="MISSION_STOPPED",
            emergency_id=emergency_id,
            payload={
                "emergency_id": emergency_id,
                "status": EmergencyStatus.STOPPED.value,
                "stopped_at": now,
            },
        )
        await ws_manager.broadcast_all(stop_event)
        if auth_enabled():
            for vehicle_id in affected_ids:
                await ws_manager.send_to_driver(vehicle_id, stop_event)
        remaining = await active_mission_ids(db, bool(existing.get("is_simulated", False)))
        # Refresh other still-valid decisions for impacted drivers; only clear
        # a vehicle whose displayed guidance actually belonged to this mission.
        for vehicle_id in affected_ids:
            await db.vehicles.update_one(
                {"vehicle_id": vehicle_id, "guidance_emergency_id": emergency_id},
                {"$set": {"last_dispatched_action": ActionType.NO_ALERT.value, "guidance_valid_until": now}},
            )
            await publish_vehicle_guidance(db, corridor_service.notifier, vehicle_id, remaining, now, now)
        # Legacy records that predate mission-scoped decision storage.
        await db.vehicles.update_many(
            {"guidance_emergency_id": emergency_id},
            {"$set": {"last_dispatched_action": ActionType.NO_ALERT.value, "guidance_valid_until": now}},
        )

        return {
            "status": EmergencyStatus.STOPPED.value,
            "emergency_id": emergency_id,
            "stopped_at": now,
        }

    async def get_corridor(self, emergency_id: str) -> Dict[str, Any]:
        db = db_manager.require_db()
        doc = await db.emergencies.find_one({"emergency_id": emergency_id}, {"_id": 0})
        if not doc:
            raise KeyError(f"Emergency '{emergency_id}' not found.")

        coords = doc.get("location", {}).get("coordinates", [0.0, 0.0])
        telemetry = mission_telemetry(doc)
        fresh = telemetry["telemetry_status"] == "FRESH"
        nearby = await vehicle_service.get_nearby_vehicles(
            latitude=float(coords[1]),
            longitude=float(coords[0]),
            radius_m=500.0,
            is_simulated=bool(doc.get("is_simulated", False)),
        ) if fresh else []

        return {
            "emergency_id": doc["emergency_id"],
            "emergency_type": doc.get("emergency_type"),
            "status": doc.get("status"),
            "location": doc.get("location"),
            "destination": doc.get("destination"),
            "heading": doc.get("heading"),
            "speed_kmh": doc.get("speed_kmh"),
            "predicted_path": doc.get("predicted_path", []) if fresh else [],
            "corridor_polygon": doc.get("corridor_polygon") if fresh else None,
            **telemetry,
            "nearby_vehicles": [public_vehicle(vehicle) for vehicle in nearby],
            "last_calculation_at": doc.get("last_calculation_at"),
        }


emergency_service = EmergencyService()
