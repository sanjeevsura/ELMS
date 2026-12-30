"""Vehicle registration, velocity-compensated GPS smoothing, TTL checks, and geospatial lookup."""

from __future__ import annotations

import logging
import time
from typing import Any, Dict, Iterable, List, Optional, Set

from app.config import get_settings
from app.database import db_manager
from app.engine import engine
from app.models import (
    ConsentUpdateRequest,
    VehicleLocationUpdateRequest,
    VehicleRegisterRequest,
)
from app.services.audit_service import audit_service
from app.utils.geo_utils import haversine_distance_m
from app.utils.time_utils import utc_iso

logger = logging.getLogger(__name__)


class VehicleService:
    """Handles vehicle lifecycle, consent/privacy state, and scoped geospatial queries in MongoDB."""

    async def register_vehicle(self, req: VehicleRegisterRequest) -> Dict[str, Any]:
        db = db_manager.require_db()
        now = utc_iso()
        now_epoch = time.time()

        engine.gps_filter.reset(req.vehicle_id)
        s_lat, s_lon = engine.gps_filter.update(
            req.vehicle_id,
            req.latitude,
            req.longitude,
            timestamp_epoch=now_epoch,
            bypass_jump_check=True,
            speed_kmh=req.speed_kmh,
            heading=req.heading,
            gps_accuracy_m=req.gps_accuracy_m,
        )

        token = req.fcm_token or req.device_token
        doc: Dict[str, Any] = {
            "vehicle_id": req.vehicle_id,
            "device_token": token,
            "fcm_token": token,
            "location": {"type": "Point", "coordinates": [s_lon, s_lat]},
            "raw_location": {"type": "Point", "coordinates": [req.longitude, req.latitude]},
            "heading": float(req.heading % 360.0),
            "speed_kmh": float(req.speed_kmh),
            "gps_accuracy_m": req.gps_accuracy_m,
            "vehicle_type": req.vehicle_type,
            "location_sharing": req.location_sharing,
            "is_simulated": req.is_simulated,
            "simulation_run_id": req.simulation_run_id if req.is_simulated else None,
            "road_geometry_verified": req.road_geometry_verified,
            "has_curb_or_median_data": req.has_curb_or_median_data,
            "left_lane_available": req.left_lane_available,
            "right_lane_available": req.right_lane_available,
            "last_seen": now,
            "last_seen_epoch": now_epoch,
            "updated_at": now,
        }

        existing = await db.vehicles.find_one({"vehicle_id": req.vehicle_id})
        if existing:
            await db.vehicles.update_one({"vehicle_id": req.vehicle_id}, {"$set": doc})
            created_at = existing.get("created_at", now)
        else:
            doc["created_at"] = now
            await db.vehicles.insert_one(doc)
            created_at = now

        doc["created_at"] = created_at
        doc.pop("_id", None)
        return doc

    async def update_location(
        self,
        vehicle_id: str,
        req: VehicleLocationUpdateRequest,
        bypass_jump_check: bool = False,
        timestamp_epoch: Optional[float] = None,
    ) -> Dict[str, Any]:
        db = db_manager.require_db()
        now = utc_iso()
        now_epoch = timestamp_epoch if timestamp_epoch is not None else time.time()

        existing = await db.vehicles.find_one({"vehicle_id": vehicle_id})
        if not existing:
            raise KeyError(f"Vehicle '{vehicle_id}' is not registered.")

        s_lat, s_lon = engine.gps_filter.update(
            vehicle_id,
            req.latitude,
            req.longitude,
            timestamp_epoch=now_epoch,
            bypass_jump_check=bypass_jump_check or req.is_simulated,
            speed_kmh=req.speed_kmh,
            heading=req.heading,
            gps_accuracy_m=req.gps_accuracy_m,
        )

        # Preserve strict consent withdrawal: if location sharing disabled, blank stored coords cleanly if requested?
        # Keep coarse/privacy-flagged coordinates for D_GEN 400m general fallback unless vehicle deletes registration.
        update_fields: Dict[str, Any] = {
            "location": {"type": "Point", "coordinates": [s_lon, s_lat]},
            "raw_location": {"type": "Point", "coordinates": [req.longitude, req.latitude]},
            "heading": float(req.heading % 360.0),
            "speed_kmh": float(req.speed_kmh),
            "gps_accuracy_m": req.gps_accuracy_m if req.gps_accuracy_m is not None else existing.get("gps_accuracy_m"),
            "is_simulated": req.is_simulated,
            "simulation_run_id": (req.simulation_run_id if req.is_simulated else None),
            "last_seen": now,
            "last_seen_epoch": now_epoch,
            "updated_at": now,
        }
        if req.location_sharing is not None:
            update_fields["location_sharing"] = req.location_sharing
        if req.road_geometry_verified is not None:
            update_fields["road_geometry_verified"] = req.road_geometry_verified
        if req.has_curb_or_median_data is not None:
            update_fields["has_curb_or_median_data"] = req.has_curb_or_median_data
        if req.left_lane_available is not None:
            update_fields["left_lane_available"] = req.left_lane_available
        if req.right_lane_available is not None:
            update_fields["right_lane_available"] = req.right_lane_available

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
        return updated or {"vehicle_id": vehicle_id, "updated_at": now}

    async def delete_vehicle(self, vehicle_id: str) -> Dict[str, Any]:
        """Delete vehicle profile and active emergency states on privacy withdrawal."""
        db = db_manager.require_db()
        res = await db.vehicles.delete_one({"vehicle_id": vehicle_id})
        await db.vehicle_emergency_states.delete_many({"vehicle_id": vehicle_id})
        await db.user_consent.delete_many({"vehicle_id": vehicle_id})
        await db.web_push_subscriptions.delete_many({"vehicle_id": vehicle_id})
        engine.gps_filter.reset(vehicle_id)
        if res.deleted_count == 0:
            raise KeyError(f"Vehicle '{vehicle_id}' not found.")
        await audit_service.record_event(
            action="CONSENT_WITHDRAWN_VEHICLE_DELETED",
            entity_type="vehicle",
            entity_id=vehicle_id,
            actor_id=vehicle_id,
            actor_role="driver",
        )
        return {"status": "deleted", "vehicle_id": vehicle_id}

    async def update_consent(self, vehicle_id: str, req: ConsentUpdateRequest) -> Dict[str, Any]:
        """Persist explicit opt-in/withdrawal preferences; stop sharing immediately on withdrawal."""
        db = db_manager.require_db()
        now = utc_iso()
        if req.withdraw_completely:
            try:
                await self.delete_vehicle(vehicle_id)
            except KeyError:
                pass
            return {
                "vehicle_id": vehicle_id,
                "status": "withdrawn",
                "location_sharing": False,
                "updated_at": now,
            }

        consent_doc = {
            "vehicle_id": vehicle_id,
            "location_sharing": req.location_sharing,
            "notifications_enabled": req.notifications_enabled,
            "analytics_consent": req.analytics_consent,
            "retention_days": req.retention_days,
            "updated_at": now,
        }
        await db.user_consent.update_one(
            {"vehicle_id": vehicle_id},
            {"$set": consent_doc},
            upsert=True,
        )
        await db.vehicles.update_one(
            {"vehicle_id": vehicle_id},
            {"$set": {"location_sharing": req.location_sharing, "updated_at": now}},
        )
        await audit_service.record_event(
            action="CONSENT_UPDATED",
            entity_type="vehicle",
            entity_id=vehicle_id,
            actor_id=vehicle_id,
            actor_role="driver",
            details={"location_sharing": req.location_sharing, "notifications_enabled": req.notifications_enabled},
        )
        return consent_doc

    async def get_consent(self, vehicle_id: str) -> Dict[str, Any]:
        db = db_manager.require_db()
        doc = await db.user_consent.find_one({"vehicle_id": vehicle_id}, {"_id": 0})
        if not doc:
            veh = await db.vehicles.find_one({"vehicle_id": vehicle_id}, {"_id": 0, "location_sharing": 1})
            return {
                "vehicle_id": vehicle_id,
                "location_sharing": bool(veh.get("location_sharing", True)) if veh else False,
                "notifications_enabled": True,
                "analytics_consent": True,
                "retention_days": 7,
            }
        return doc

    async def get_consent_history(self, vehicle_id: str, limit: int = 50) -> Dict[str, Any]:
        db = db_manager.require_db()
        events = await db.audit_events.find(
            {
                "entity_type": "vehicle",
                "entity_id": vehicle_id,
                "action": {"$in": ["CONSENT_UPDATED", "CONSENT_WITHDRAWN_VEHICLE_DELETED"]},
            },
            {"_id": 0},
        ).sort("created_at", -1).limit(limit).to_list(length=limit)
        return {"vehicle_id": vehicle_id, "count": len(events), "events": events}

    async def save_web_push_subscription(self, vehicle_id: str, subscription: Dict[str, Any]) -> Dict[str, Any]:
        db = db_manager.require_db()
        now = utc_iso()
        await db.web_push_subscriptions.update_one(
            {"vehicle_id": vehicle_id},
            {"$set": {"vehicle_id": vehicle_id, "subscription": subscription, "updated_at": now}},
            upsert=True,
        )
        return {"status": "subscribed", "vehicle_id": vehicle_id, "updated_at": now}

    async def get_nearby_vehicles(
        self,
        latitude: float,
        longitude: float,
        radius_m: float = 1000.0,
        limit: int = 200,
        is_simulated: Optional[bool] = None,
        simulation_run_id: Optional[str] = None,
        exclude_vehicle_ids: Optional[Iterable[str]] = None,
        include_stale: bool = False,
        telemetry_ttl_sec: Optional[float] = None,
    ) -> List[Dict[str, Any]]:
        """
        Query active, non-stale nearby vehicles scoped cleanly by simulation namespace.
        """
        db = db_manager.require_db()
        settings = get_settings()
        ttl = telemetry_ttl_sec if telemetry_ttl_sec is not None else settings.TELEMETRY_TTL_SEC
        now_epoch = time.time()
        min_epoch = now_epoch - ttl

        excluded: Set[str] = set(exclude_vehicle_ids or [])

        base_filter: Dict[str, Any] = {}
        if is_simulated is True:
            base_filter["is_simulated"] = True
            if simulation_run_id:
                base_filter["simulation_run_id"] = simulation_run_id
        elif is_simulated is False:
            base_filter["is_simulated"] = False

        if excluded:
            base_filter["vehicle_id"] = {"$nin": list(excluded)}

        if not include_stale:
            base_filter["$or"] = [
                {"last_seen_epoch": {"$gte": min_epoch}},
                {"last_seen_epoch": {"$exists": False}},
            ]

        docs: List[Dict[str, Any]] = []
        geo_query = {
            **base_filter,
            "location": {
                "$nearSphere": {
                    "$geometry": {"type": "Point", "coordinates": [longitude, latitude]},
                    "$maxDistance": radius_m,
                }
            },
        }

        if not db_manager.is_mock_client:
            try:
                cursor = db.vehicles.find(geo_query, {"_id": 0}).limit(limit)
                docs = await cursor.to_list(length=limit)
            except Exception as exc:
                if not settings.ALLOW_FALLBACK_GEO_QUERY:
                    logger.error("MongoDB $nearSphere query failed: %s", exc)
                    raise RuntimeError(f"Geospatial query failed: {exc}") from exc
                logger.warning("Falling back to Python Haversine scan: %s", exc)
                docs = await self._python_geo_scan(db, base_filter, latitude, longitude, radius_m, limit)
        else:
            docs = await self._python_geo_scan(db, base_filter, latitude, longitude, radius_m, limit)

        filtered: List[Dict[str, Any]] = []
        for d in docs:
            vid = d.get("vehicle_id")
            if vid in excluded:
                continue
            ls_epoch = d.get("last_seen_epoch")
            age_sec = max(0.0, now_epoch - float(ls_epoch)) if ls_epoch is not None else 0.0
            if not include_stale and ls_epoch is not None and age_sec > ttl:
                continue
            coords = d.get("location", {}).get("coordinates", [longitude, latitude])
            d["distance_m"] = round(haversine_distance_m(latitude, longitude, coords[1], coords[0]), 2)
            d["telemetry_age_sec"] = round(age_sec, 3)
            # Redact raw push tokens from general spatial listings
            d.pop("device_token", None)
            d.pop("fcm_token", None)
            filtered.append(d)

        return filtered

    @staticmethod
    async def _python_geo_scan(
        db: Any,
        base_filter: Dict[str, Any],
        latitude: float,
        longitude: float,
        radius_m: float,
        limit: int,
    ) -> List[Dict[str, Any]]:
        query_filter = {k: v for k, v in base_filter.items() if k != "$or"}
        all_docs = await db.vehicles.find(query_filter, {"_id": 0}).to_list(length=2000)
        matched: List[Dict[str, Any]] = []
        for d in all_docs:
            coords = d.get("location", {}).get("coordinates")
            if coords and len(coords) == 2:
                dist = haversine_distance_m(latitude, longitude, coords[1], coords[0])
                if dist <= radius_m:
                    d["distance_m"] = round(dist, 2)
                    matched.append(d)
        matched.sort(key=lambda x: x.get("distance_m", 0.0))
        return matched[:limit]


vehicle_service = VehicleService()
