"""Mission-scoped evaluations and conservative driver advisory arbitration.

The per-mission engine remains authoritative for corridor geometry and scoring.
Driver delivery is derived from the set of fresh decisions, never whichever
mission happened to update last.
"""
from __future__ import annotations

from datetime import datetime
from typing import Any
from uuid import uuid4

from app.models import ActionType
from app.services.participation import participating
from app.utils.time_utils import parse_utc, utc_iso, utc_now
from app.websocket_manager import ws_manager

NO_ALERT = ActionType.NO_ALERT.value


async def active_mission_ids(db: Any, is_simulated: bool) -> set[str]:
    mode = {"is_simulated": True} if is_simulated else {"is_simulated": {"$ne": True}}
    missions = await db.emergencies.find({"status": "ACTIVE", "telemetry_paused": {"$ne": True}, **mode}, {"emergency_id": 1}).to_list(length=None)
    return {mission["emergency_id"] for mission in missions}


def resolve_decisions(decisions: list[dict], now: datetime) -> dict | None:
    """Select a single conservative advisory, excluding expired decisions."""
    fresh = [d for d in decisions if (deadline := parse_utc(d.get("valid_until"))) is not None and deadline > now]
    if not fresh:
        return None
    actionable = [d for d in fresh if d["payload"]["action"] != NO_ALERT]
    candidates = actionable or fresh
    # Deterministic tie breaking avoids flicker if missions have equal ETA.
    nearest = min(candidates, key=lambda d: (d["payload"]["distance_m"], d["emergency_id"]))
    primary = min(actionable, key=lambda d: d["emergency_id"]) if len(actionable) > 1 else nearest
    payload = dict(primary["payload"])
    ids = sorted(d["emergency_id"] for d in actionable) if actionable else [primary["emergency_id"]]
    expiration = min(parse_utc(d["valid_until"]) for d in candidates)
    if len(actionable) > 1:
        # Separate corridor advisories may conflict or refer to different road
        # approaches. Never combine them into a directional lane instruction.
        payload.update({
            "action": ActionType.GENERAL_WARNING.value,
            "reason": "Multiple emergency vehicles nearby. Check surroundings and keep clear only when safe.",
            "safety_status": "MULTIPLE_EMERGENCIES",
            "distance_m": nearest["payload"]["distance_m"],
            "eta_seconds": min(d["payload"]["eta_seconds"] for d in actionable),
            "safer_side": None,
            "corridor_polygon": None,
            "predicted_path": [],
            "emergency_location": None,
            "source_direction": "UNKNOWN",
            "emergency_type": "UNKNOWN",
        })
    payload["guidance_emergency_ids"] = ids
    payload["guidance_valid_until"] = utc_iso(expiration)
    return {"emergency_id": primary["emergency_id"], "payload": payload, "ids": ids, "valid_until": expiration}


async def publish_vehicle_guidance(db: Any, notifier: Any, vehicle_id: str, active_ids: set[str],
                                   received_at: str, completed_at: str) -> dict | None:
    """Publish aggregate guidance for one vehicle and deduplicate actual delivery."""
    vehicle = await db.vehicles.find_one({"vehicle_id": vehicle_id})
    if not vehicle or not participating(vehicle):
        return None
    docs = await db.guidance_decisions.find({
        "vehicle_id": vehicle_id,
        "emergency_id": {"$in": list(active_ids)},
        "is_simulated": bool(vehicle.get("is_simulated", False)),
        "valid_until": {"$gt": utc_iso()},
    }).to_list(length=None)
    now = utc_now()
    result = resolve_decisions(docs, now)
    if result is None:
        return None

    payload = result["payload"]
    if vehicle.get("participation_id"):
        payload["participation_id"] = vehicle["participation_id"]
    action = payload["action"]
    primary_id = result["emergency_id"]
    ids = result["ids"]
    old_deadline = parse_utc(vehicle.get("guidance_valid_until"))
    old_action = vehicle.get("last_dispatched_action", NO_ALERT) if old_deadline and old_deadline > now else NO_ALERT
    old_ids = vehicle.get("guidance_emergency_ids") or ([vehicle["guidance_emergency_id"]] if vehicle.get("guidance_emergency_id") else [])
    changed = action != old_action or (action != NO_ALERT and (
        ids != old_ids or primary_id != vehicle.get("guidance_emergency_id")
    ))
    alert_id = vehicle.get("guidance_alert_id") if not changed and action != NO_ALERT else None
    dispatched_at = utc_iso()
    if changed and action != NO_ALERT:
        alert_id = f"ALT-{uuid4().hex[:12].upper()}"
        await db.alerts.insert_one({
            "alert_id": alert_id, "emergency_id": primary_id, "emergency_ids": ids,
            "vehicle_id": vehicle_id, "emergency_type": payload.get("emergency_type", "UNKNOWN"),
            "source_direction": payload.get("source_direction", "UNKNOWN"),
            "participant_mode": payload.get("participant_mode", "DRIVER"), "assigned_action": action, "previous_action": old_action,
            "reason": payload["reason"], "obstruction_score": payload["obstruction_score"],
            "distance_m": payload["distance_m"], "lateral_offset_m": payload["lateral_offset_m"],
            "eta_seconds": payload["eta_seconds"], "safety_status": payload["safety_status"],
            "acknowledged": False, "is_simulated": payload["is_simulated"],
            "created_at": dispatched_at, "dispatched_at": dispatched_at,
            "guidance_valid_until": payload["guidance_valid_until"], "acknowledged_at": None,
        })
    payload.update({"alert_id": alert_id, "previous_action": old_action, "action_changed": changed})
    event = ws_manager.build_event(
        event="TARGETED_ALERT" if changed else "DRIVER_TELEMETRY_UPDATE",
        emergency_id=primary_id, vehicle_id=vehicle_id, payload=payload,
        server_received_at=received_at, engine_completed_at=completed_at,
    )
    delivery = None
    if changed:
        delivery = await notifier.send_notification(
            vehicle_id=vehicle_id, payload=event,
            device_token=vehicle.get("fcm_token") or vehicle.get("device_token"),
        )
        success = delivery["success"]
    else:
        await ws_manager.send_to_driver(vehicle_id, event)
        success = True
    if success:
        await db.vehicles.update_one({"vehicle_id": vehicle_id}, {"$set": {
            "last_dispatched_action": action, "guidance_emergency_id": primary_id,
            "guidance_emergency_ids": ids, "guidance_valid_until": payload["guidance_valid_until"],
            "guidance_alert_id": alert_id, "updated_at": dispatched_at,
        }})
    elif changed:
        # Don't present a superseded directional advisory as current if new
        # delivery failed. Alert history remains an audit of attempted delivery.
        await db.vehicles.update_one({"vehicle_id": vehicle_id}, {"$set": {
            "guidance_valid_until": dispatched_at,
        }})
    if changed and alert_id:
        return {"alert_id": alert_id, "vehicle_id": vehicle_id, "action": action, "delivery": delivery}
    return None
