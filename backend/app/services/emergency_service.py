"""Emergency mission start, stop, and active corridor query service (mission-scoped)."""

from __future__ import annotations

from typing import Any, Dict

from app.database import db_manager
from app.engine import engine
from app.models import (
    ActionType,
    EmergencyStartRequest,
    EmergencyStatus,
    EmergencyUpdateRequest,
)
from app.services.corridor_service import corridor_service
from app.services.vehicle_service import vehicle_service
from app.utils.time_utils import utc_iso
from app.websocket_manager import ws_manager


class EmergencyService:
    """Manages active emergency missions in MongoDB with strict per-mission isolation."""

    async def start_emergency(self, req: EmergencyStartRequest) -> Dict[str, Any]:
        db = db_manager.require_db()
        now = utc_iso()

        existing = await db.emergencies.find_one({"emergency_id": req.emergency_id})
        if existing and existing.get("status") == EmergencyStatus.ACTIVE.value:
            raise ValueError(f"Emergency mission '{req.emergency_id}' is already ACTIVE.")

        engine.gps_filter.reset(req.emergency_id)
        corridor = engine.predict_corridor(
            emergency_id=req.emergency_id,
            vehicle_id=req.vehicle_id or req.emergency_id,
            emergency_type=req.emergency_type,
            route_version=1,
            raw_lat=req.latitude,
            raw_lon=req.longitude,
            heading=req.heading,
            speed_kmh=req.speed_kmh,
            destination=req.destination,
            use_ema=True,
            bypass_jump_check=True,
            gps_accuracy_m=req.gps_accuracy_m,
        )

        doc: Dict[str, Any] = {
            "emergency_id": req.emergency_id,
            "vehicle_id": req.vehicle_id or req.emergency_id,
            "emergency_type": req.emergency_type.value,
            "route_version": 1,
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
            "gps_accuracy_m": req.gps_accuracy_m,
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
            "simulation_run_id": req.simulation_run_id if req.is_simulated else None,
            "updated_at": now,
            "last_calculation_at": now,
        }

        if existing:
            await db.emergencies.update_one({"emergency_id": req.emergency_id}, {"$set": doc})
            doc["created_at"] = existing.get("created_at", now)
        else:
            doc["created_at"] = now
            await db.emergencies.insert_one(doc)

        # ELMS-002 fix: Clear/reset ONLY states scoped to THIS emergency_id, never global db.vehicles!
        await db.vehicle_emergency_states.delete_many({"emergency_id": req.emergency_id})

        start_event = ws_manager.build_event(
            event="MISSION_STARTED",
            emergency_id=req.emergency_id,
            payload={
                "emergency_id": req.emergency_id,
                "vehicle_id": req.vehicle_id or req.emergency_id,
                "emergency_type": req.emergency_type.value,
                "status": EmergencyStatus.ACTIVE.value,
                "route_version": 1,
                "is_simulated": req.is_simulated,
                "corridor": corridor.model_dump(),
            },
        )
        await ws_manager.broadcast_all(start_event)

        update_req = EmergencyUpdateRequest(
            latitude=req.latitude,
            longitude=req.longitude,
            speed_kmh=req.speed_kmh,
            heading=req.heading,
            gps_accuracy_m=req.gps_accuracy_m,
            emergency_type=req.emergency_type,
            destination=req.destination,
            is_simulated=req.is_simulated,
            simulation_run_id=req.simulation_run_id,
        )
        evaluation_result = await corridor_service.process_emergency_update(
            emergency_id=req.emergency_id,
            req=update_req,
            simulation_run_id=req.simulation_run_id if req.is_simulated else None,
            bypass_jump_check=True,
        )

        return {
            "status": EmergencyStatus.ACTIVE.value,
            "emergency_id": req.emergency_id,
            "vehicle_id": req.vehicle_id or req.emergency_id,
            "emergency_type": req.emergency_type.value,
            "route_version": evaluation_result["corridor"]["route_version"],
            "corridor": evaluation_result["corridor"],
            "summary": evaluation_result["summary"],
        }

    async def stop_emergency(self, emergency_id: str) -> Dict[str, Any]:
        db = db_manager.require_db()
        now = utc_iso()

        existing = await db.emergencies.find_one({"emergency_id": emergency_id})
        if not existing:
            raise KeyError(f"Emergency '{emergency_id}' not found.")

        # Fetch vehicles currently holding active states for THIS emergency to notify corridor clearance
        affected_states = await db.vehicle_emergency_states.find(
            {"emergency_id": emergency_id}, {"_id": 0}
        ).to_list(length=1000)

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

        # ELMS-002 fix: Remove ONLY states tied to this emergency_id; concurrent emergencies stay intact!
        await db.vehicle_emergency_states.delete_many({"emergency_id": emergency_id})
        engine.gps_filter.reset(emergency_id)

        # Notify drivers who had active instructions from THIS stopped emergency
        for st in affected_states:
            vid = st.get("vehicle_id")
            if vid and st.get("assigned_action") != ActionType.NO_ALERT.value:
                clear_event = ws_manager.build_event(
                    event="CORRIDOR_CLEARED",
                    emergency_id=emergency_id,
                    vehicle_id=vid,
                    payload={
                        "emergency_id": emergency_id,
                        "vehicle_id": vid,
                        "action": ActionType.NO_ALERT.value,
                        "reason": f"Emergency '{emergency_id}' mission ended; corridor cleared.",
                        "stopped_at": now,
                    },
                )
                await ws_manager.send_to_driver(vid, clear_event)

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
        is_sim = bool(doc.get("is_simulated", False))
        sim_run_id = doc.get("simulation_run_id")
        nearby = await vehicle_service.get_nearby_vehicles(
            latitude=float(coords[1]),
            longitude=float(coords[0]),
            radius_m=500.0,
            is_simulated=is_sim,
            simulation_run_id=sim_run_id,
            exclude_vehicle_ids={emergency_id, doc.get("vehicle_id", emergency_id)},
        )

        return {
            "emergency_id": doc["emergency_id"],
            "vehicle_id": doc.get("vehicle_id", doc["emergency_id"]),
            "emergency_type": doc.get("emergency_type"),
            "status": doc.get("status"),
            "route_version": doc.get("route_version", 1),
            "location": doc.get("location"),
            "heading": doc.get("heading"),
            "speed_kmh": doc.get("speed_kmh"),
            "predicted_path": doc.get("predicted_path", []),
            "corridor_polygon": doc.get("corridor_polygon"),
            "corridor_classification": "PREDICTED_ALERT_REGION",
            "nearby_vehicles": nearby,
            "last_calculation_at": doc.get("last_calculation_at"),
        }


emergency_service = EmergencyService()
