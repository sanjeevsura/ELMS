"""Vehicle registration, GPS smoothing update, and geospatial lookup service."""

from __future__ import annotations

import logging
from datetime import timedelta
from typing import Any, Dict, List, Optional

from app.config import get_settings
from app.database import db_manager
from app.engine import engine
from app.models import ActionType, VehicleLocationUpdateRequest, VehicleRegisterRequest
from app.utils.geo_utils import haversine_distance_m
from app.services.mission_lock import mission_state_lock
from app.utils.time_utils import accepted_telemetry_time, utc_iso, utc_now

logger = logging.getLogger(__name__)


def public_vehicle(document: Dict[str, Any]) -> Dict[str, Any]:
    """Create a client-facing vehicle record without private push delivery tokens."""
    return {
        key: value for key, value in document.items()
        if key not in {"_id", "device_token", "fcm_token"}
    }


class VehicleService:
    """Handles vehicle lifecycle and geospatial queries in MongoDB."""

    async def register_vehicle(self, req: VehicleRegisterRequest) -> Dict[str, Any]:
        async with mission_state_lock():
            return await self._register_vehicle(req)

    async def _register_vehicle(self, req: VehicleRegisterRequest) -> Dict[str, Any]:
        db = db_manager.require_db()
        received_at = utc_now()
        now = utc_iso(received_at)
        observed_at = utc_iso(accepted_telemetry_time(req.client_timestamp, received_at))
        existing = await db.vehicles.find_one({"vehicle_id": req.vehicle_id})
        if existing and bool(existing.get("is_simulated", False)) != req.is_simulated:
            raise ValueError("Vehicle ID belongs to a different operating mode. Use an isolated simulation database.")
        engine.gps_filter.reset(req.vehicle_id)
        s_lat, s_lon = engine.gps_filter.update(
            req.vehicle_id, req.latitude, req.longitude, bypass_jump_check=True
        )

        token = req.fcm_token or req.device_token
        doc = {
            "vehicle_id": req.vehicle_id,
            "device_token": token,
            "fcm_token": token,
            "location": {"type": "Point", "coordinates": [s_lon, s_lat]},
            "raw_location": {"type": "Point", "coordinates": [req.longitude, req.latitude]},
            "heading": float(req.heading % 360.0),
            "speed_kmh": float(req.speed_kmh),
            "vehicle_type": req.vehicle_type,
            "location_sharing": req.location_sharing,
            "last_dispatched_action": ActionType.NO_ALERT.value,
            "guidance_emergency_id": None,
            "guidance_emergency_ids": [],
            "guidance_valid_until": None,
            "guidance_alert_id": None,
            "is_simulated": req.is_simulated,
            "last_seen": now,
            "location_observed_at": observed_at,
            "updated_at": now,
        }

        if existing:
            await db.vehicles.update_one(
                {"vehicle_id": req.vehicle_id},
                {"$set": doc},
            )
            created_at = existing.get("created_at", now)
        else:
            doc["created_at"] = now
            await db.vehicles.insert_one(doc)
            created_at = now

        await db.guidance_decisions.delete_many({"vehicle_id": req.vehicle_id})
        doc["created_at"] = created_at
        doc.pop("_id", None)
        return doc

    async def update_location(
        self,
        vehicle_id: str,
        req: VehicleLocationUpdateRequest,
        bypass_jump_check: bool = False,
    ) -> Dict[str, Any]:
        db = db_manager.require_db()
        received_at = utc_now()
        now = utc_iso(received_at)
        observed_at = utc_iso(accepted_telemetry_time(req.client_timestamp, received_at))

        existing = await db.vehicles.find_one({"vehicle_id": vehicle_id})
        if not existing:
            raise KeyError(f"Vehicle '{vehicle_id}' is not registered.")
        if bool(existing.get("is_simulated", False)) != req.is_simulated:
            raise ValueError("Vehicle update does not match the registered operating mode.")

        s_lat, s_lon = engine.gps_filter.update(
            vehicle_id,
            req.latitude,
            req.longitude,
            bypass_jump_check=bypass_jump_check or req.is_simulated,
        )

        update_fields: Dict[str, Any] = {
            "location": {"type": "Point", "coordinates": [s_lon, s_lat]},
            "raw_location": {"type": "Point", "coordinates": [req.longitude, req.latitude]},
            "heading": float(req.heading % 360.0),
            "speed_kmh": float(req.speed_kmh),
            "is_simulated": req.is_simulated,
            "last_seen": now,
            "location_observed_at": observed_at,
            "updated_at": now,
        }
        if req.location_sharing is not None:
            update_fields["location_sharing"] = req.location_sharing

        await db.vehicles.update_one({"vehicle_id": vehicle_id}, {"$set": update_fields})
        updated = await db.vehicles.find_one({"vehicle_id": vehicle_id}, {"_id": 0})
        return updated or update_fields

    async def update_fcm_token(self, vehicle_id: str, fcm_token: str) -> Dict[str, Any]:
        """Store or refresh the FCM registration token for an existing vehicle."""
        db = db_manager.require_db()
        now = utc_iso()
        existing = await db.vehicles.find_one({"vehicle_id": vehicle_id})
        if not existing:
            raise KeyError(f"Vehicle '{vehicle_id}' is not registered.")

        await db.vehicles.update_one(
            {"vehicle_id": vehicle_id},
            {
                "$set": {
                    "fcm_token": fcm_token,
                    "device_token": fcm_token,
                    "fcm_updated_at": now,
                    "updated_at": now,
                }
            },
        )
        updated = await db.vehicles.find_one({"vehicle_id": vehicle_id}, {"_id": 0})
        return updated or {"vehicle_id": vehicle_id, "fcm_token": fcm_token, "updated_at": now}

    async def get_nearby_vehicles(
        self,
        latitude: float,
        longitude: float,
        radius_m: float = 1000.0,
        limit: int = 100,
        is_simulated: Optional[bool] = None,
    ) -> List[Dict[str, Any]]:
        """Query nearby vehicles using MongoDB 2dsphere geospatial index."""
        db = db_manager.require_db()

        docs: List[Dict[str, Any]] = []
        cutoff = utc_iso(utc_now() - timedelta(seconds=get_settings().GPS_MAX_TELEMETRY_AGE_SEC))
        # last_seen is GPS receipt time (not token refresh or mission-state writes).
        # Legacy records without observation time remain eligible only if received recently.
        mode_filter: Dict[str, Any] = {
            "last_seen": {"$gte": cutoff},
            "$or": [
                {"location_observed_at": {"$gte": cutoff}},
                {"location_observed_at": {"$exists": False}},
            ],
        }
        if is_simulated is not None:
            mode_filter["is_simulated"] = True if is_simulated else {"$ne": True}
        try:
            cursor = db.vehicles.find(
                {
                    **mode_filter,
                    "location": {
                        "$nearSphere": {
                            "$geometry": {
                                "type": "Point",
                                "coordinates": [longitude, latitude],
                            },
                            "$maxDistance": radius_m,
                        }
                    }
                },
                {"_id": 0},
            ).limit(limit)
            docs = await cursor.to_list(length=limit)
        except Exception:
            # Fallback for mock drivers that do not implement $nearSphere
            all_docs = await db.vehicles.find(mode_filter, {"_id": 0}).to_list(length=500)
            for d in all_docs:
                coords = d.get("location", {}).get("coordinates")
                if coords and len(coords) == 2:
                    dist = haversine_distance_m(latitude, longitude, coords[1], coords[0])
                    if dist <= radius_m:
                        d["distance_m"] = round(dist, 2)
                        docs.append(d)
            docs.sort(key=lambda x: x.get("distance_m", 0.0))
            docs = docs[:limit]
            return docs

        for d in docs:
            coords = d.get("location", {}).get("coordinates", [longitude, latitude])
            d["distance_m"] = round(
                haversine_distance_m(latitude, longitude, coords[1], coords[0]), 2
            )
        return docs


vehicle_service = VehicleService()
