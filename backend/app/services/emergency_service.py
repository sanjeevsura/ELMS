"""Emergency mission start, stop, and active corridor query service."""

from __future__ import annotations

from typing import Any, Dict, Optional

from app.database import db_manager
from app.engine import engine
from app.models import (
    ActionType,
    EmergencyStartRequest,
    EmergencyStatus,
    EmergencyUpdateRequest,
)
from app.services.corridor_service import corridor_service
from app.services.vehicle_service import public_vehicle, vehicle_service
from app.utils.time_utils import utc_iso
from app.websocket_manager import ws_manager


class EmergencyService:
    """Manages active emergency missions in MongoDB and broadcasts lifecycle events."""

    async def start_emergency(self, req: EmergencyStartRequest) -> Dict[str, Any]:
        db = db_manager.require_db()
        now = utc_iso()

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
            "location_observed_at": now,
        }

        if existing:
            await db.emergencies.update_one({"emergency_id": req.emergency_id}, {"$set": doc})
            doc["created_at"] = existing.get("created_at", now)
        else:
            doc["created_at"] = now
            await db.emergencies.insert_one(doc)

        # Reset vehicle alert states on fresh emergency start
        mode_filter = {"is_simulated": True} if req.is_simulated else {"is_simulated": {"$ne": True}}
        await db.vehicles.update_many(
            mode_filter,
            {"$set": {
                "last_dispatched_action": ActionType.NO_ALERT.value,
                "guidance_emergency_id": None,
                "guidance_valid_until": None,
                "guidance_alert_id": None,
                "updated_at": now,
            }},
        )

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
        )
        evaluation_result = await corridor_service.process_emergency_update(
            emergency_id=req.emergency_id,
            req=update_req,
            bypass_jump_check=True,
        )

        return {
            "status": EmergencyStatus.ACTIVE.value,
            "emergency_id": req.emergency_id,
            "emergency_type": req.emergency_type.value,
            "corridor": evaluation_result["corridor"],
            "summary": evaluation_result["summary"],
        }

    async def stop_emergency(self, emergency_id: str) -> Dict[str, Any]:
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
                    "predicted_path": [],
                    "corridor_polygon": None,
                    "updated_at": now,
                }
            },
        )
        mode_filter = {"is_simulated": True} if existing.get("is_simulated") else {"is_simulated": {"$ne": True}}
        await db.vehicles.update_many(
            mode_filter,
            {"$set": {"last_dispatched_action": ActionType.NO_ALERT.value, "updated_at": now}},
        )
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
        nearby = await vehicle_service.get_nearby_vehicles(
            latitude=float(coords[1]),
            longitude=float(coords[0]),
            radius_m=500.0,
            is_simulated=bool(doc.get("is_simulated", False)),
        )

        return {
            "emergency_id": doc["emergency_id"],
            "emergency_type": doc.get("emergency_type"),
            "status": doc.get("status"),
            "location": doc.get("location"),
            "heading": doc.get("heading"),
            "speed_kmh": doc.get("speed_kmh"),
            "predicted_path": doc.get("predicted_path", []),
            "corridor_polygon": doc.get("corridor_polygon"),
            "nearby_vehicles": [public_vehicle(vehicle) for vehicle in nearby],
            "last_calculation_at": doc.get("last_calculation_at"),
        }


emergency_service = EmergencyService()
