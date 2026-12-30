"""Administrative & Authority Command Center routes for ELMS CONTROL."""

from __future__ import annotations

import time
from typing import Any, Dict, List, Optional

from fastapi import APIRouter, HTTPException, Query

from app.config import get_settings
from app.database import db_manager
from app.models import EmergencyStatus, EmergencyVehicleEnrollRequest
from app.security import require_session
from app.services.audit_service import audit_service
from app.services.corridor_service import corridor_service
from app.simulator import sim_controller
from app.utils.time_utils import utc_iso
from app.websocket_manager import ws_manager

router = APIRouter(prefix="/api/admin", tags=["Authority Control"])


@router.get("/overview", dependencies=[require_session(allowed_roles=["authority", "researcher", "emergency"])])
async def get_admin_overview() -> dict:
    db = db_manager.require_db()
    settings = get_settings()
    now_epoch = time.time()
    min_fresh_epoch = now_epoch - settings.TELEMETRY_TTL_SEC

    active_emergencies = await db.emergencies.count_documents({"status": EmergencyStatus.ACTIVE.value})
    total_missions = await db.emergencies.count_documents({})
    total_vehicles = await db.vehicles.count_documents({"is_simulated": False})
    fresh_vehicles = await db.vehicles.count_documents(
        {"is_simulated": False, "last_seen_epoch": {"$gte": min_fresh_epoch}}
    )
    total_alerts = await db.alerts.count_documents({"is_simulated": False})
    confirmed_receipts = await db.notification_receipts.count_documents({"device_receipt_confirmed": True})
    acknowledged_count = await db.acknowledgements.count_documents({"source": "live"})
    enrolled_units = await db.emergency_vehicles.count_documents({"authorized": True})

    return {
        "timestamp": utc_iso(),
        "active_emergencies": active_emergencies,
        "total_missions": total_missions,
        "participating_vehicles_total": total_vehicles,
        "participating_vehicles_fresh": fresh_vehicles,
        "enrolled_emergency_units": enrolled_units,
        "live_alerts_dispatched": total_alerts,
        "confirmed_device_receipts": confirmed_receipts,
        "live_acknowledgements": acknowledged_count,
        "websocket_active": ws_manager.active_counts(),
        "simulation": sim_controller.status(),
        "health": {
            "database_connected": db_manager.connected,
            "fcm_initialized": corridor_service.notifier.fcm_initialized,
            "road_routing_enabled": settings.ENABLE_ROAD_ROUTING,
        },
    }


@router.get("/emergencies", dependencies=[require_session(allowed_roles=["authority", "researcher", "emergency"])])
async def list_all_emergencies(limit: int = Query(default=50, ge=1, le=200)) -> dict:
    db = db_manager.require_db()
    docs = await db.emergencies.find({}, {"_id": 0}).sort("updated_at", -1).limit(limit).to_list(length=limit)
    return {"count": len(docs), "emergencies": docs}


@router.get("/vehicles", dependencies=[require_session(allowed_roles=["authority", "researcher"])])
async def list_redacted_vehicles(
    include_simulated: bool = Query(default=False),
    limit: int = Query(default=100, ge=1, le=500),
) -> dict:
    """Return pseudonymous vehicle operational state with tokens strictly redacted."""
    db = db_manager.require_db()
    filt: Dict[str, Any] = {} if include_simulated else {"is_simulated": False}
    docs = await db.vehicles.find(
        filt,
        {
            "_id": 0,
            "fcm_token": 0,
            "device_token": 0,
        },
    ).sort("last_seen_epoch", -1).limit(limit).to_list(length=limit)
    now_epoch = time.time()
    ttl = get_settings().TELEMETRY_TTL_SEC
    for d in docs:
        ls = d.get("last_seen_epoch")
        age = max(0.0, now_epoch - float(ls)) if ls is not None else None
        d["telemetry_age_sec"] = round(age, 1) if age is not None else None
        d["is_stale"] = (age > ttl) if age is not None else False
    return {"count": len(docs), "vehicles": docs}


@router.get("/alerts", dependencies=[require_session(allowed_roles=["authority", "researcher"])])
async def list_recent_alerts(
    include_simulated: bool = Query(default=False),
    limit: int = Query(default=100, ge=1, le=500),
) -> dict:
    db = db_manager.require_db()
    filt: Dict[str, Any] = {} if include_simulated else {"is_simulated": False}
    docs = await db.alerts.find(filt, {"_id": 0}).sort("created_at", -1).limit(limit).to_list(length=limit)
    return {"count": len(docs), "alerts": docs}


@router.get("/emergency-vehicles", dependencies=[require_session(allowed_roles=["authority", "emergency", "researcher"])])
async def list_enrolled_emergency_vehicles() -> dict:
    db = db_manager.require_db()
    docs = await db.emergency_vehicles.find({}, {"_id": 0}).sort("updated_at", -1).to_list(length=200)
    return {"count": len(docs), "emergency_vehicles": docs}


@router.post("/emergency-vehicles", dependencies=[require_session(allowed_roles=["authority", "emergency"])])
async def enroll_emergency_vehicle(req: EmergencyVehicleEnrollRequest) -> dict:
    db = db_manager.require_db()
    now = utc_iso()
    doc = {
        "vehicle_id": req.vehicle_id,
        "dispatch_type": req.dispatch_type.value,
        "agency_name": req.agency_name,
        "authorized": req.authorized,
        "updated_at": now,
    }
    await db.emergency_vehicles.update_one(
        {"vehicle_id": req.vehicle_id},
        {"$set": doc, "$setOnInsert": {"created_at": now}},
        upsert=True,
    )
    await audit_service.record_event(
        action="EMERGENCY_VEHICLE_ENROLLED" if req.authorized else "EMERGENCY_VEHICLE_REVOKED",
        entity_type="emergency_vehicle",
        entity_id=req.vehicle_id,
        actor_role="authority",
        details={"dispatch_type": req.dispatch_type.value, "authorized": req.authorized},
    )
    return {"status": "updated", "emergency_vehicle": doc}


@router.delete("/emergency-vehicles/{vehicle_id}", dependencies=[require_session(allowed_roles=["authority"])])
async def revoke_emergency_vehicle(vehicle_id: str) -> dict:
    db = db_manager.require_db()
    res = await db.emergency_vehicles.update_one(
        {"vehicle_id": vehicle_id},
        {"$set": {"authorized": False, "updated_at": utc_iso()}},
    )
    if res.matched_count == 0:
        raise HTTPException(status_code=404, detail=f"Emergency unit '{vehicle_id}' not enrolled.")
    await audit_service.record_event(
        action="EMERGENCY_VEHICLE_REVOKED",
        entity_type="emergency_vehicle",
        entity_id=vehicle_id,
        actor_role="authority",
    )
    return {"status": "revoked", "vehicle_id": vehicle_id}


@router.get("/audit-logs", dependencies=[require_session(allowed_roles=["authority", "researcher"])])
async def list_audit_logs(limit: int = Query(default=100, ge=1, le=500)) -> dict:
    db = db_manager.require_db()
    docs = await db.audit_events.find({}, {"_id": 0}).sort("created_at", -1).limit(limit).to_list(length=limit)
    return {"count": len(docs), "audit_events": docs}


@router.get("/analytics", dependencies=[require_session(allowed_roles=["authority", "researcher", "emergency"])])
async def get_admin_analytics(
    range_window: str = Query(default="daily", pattern=r"^(daily|weekly|monthly|custom)$"),
    start_iso: Optional[str] = Query(default=None),
    end_iso: Optional[str] = Query(default=None),
) -> dict:
    """Compute genuine operational analytics from MongoDB without fabricating empty metrics."""
    from datetime import datetime, timedelta, timezone

    db = db_manager.require_db()
    now_dt = datetime.now(timezone.utc)
    if range_window == "weekly":
        since_dt = now_dt - timedelta(days=7)
    elif range_window == "monthly":
        since_dt = now_dt - timedelta(days=30)
    elif range_window == "custom" and start_iso:
        try:
            since_dt = datetime.fromisoformat(start_iso.replace("Z", "+00:00"))
        except Exception:
            since_dt = now_dt - timedelta(days=1)
    else:
        since_dt = now_dt - timedelta(days=1)

    since_str = since_dt.isoformat().replace("+00:00", "Z")
    end_str = end_iso or now_dt.isoformat().replace("+00:00", "Z")

    emgs = await db.emergencies.find(
        {"is_simulated": False, "created_at": {"$gte": since_str, "$lte": end_str}},
        {"_id": 0},
    ).to_list(length=500)
    alerts = await db.alerts.find(
        {"is_simulated": False, "created_at": {"$gte": since_str, "$lte": end_str}},
        {"_id": 0},
    ).to_list(length=2000)
    receipts = await db.notification_receipts.find(
        {"created_at": {"$gte": since_str, "$lte": end_str}},
        {"_id": 0},
    ).to_list(length=2000)
    acks = await db.acknowledgements.find(
        {"source": "live", "acknowledged_at": {"$gte": since_str, "$lte": end_str}},
        {"_id": 0},
    ).to_list(length=2000)

    by_dispatch: Dict[str, int] = {"AMBULANCE": 0, "FIRE": 0, "POLICE": 0}
    durations: List[float] = []
    for e in emgs:
        dt_key = str(e.get("emergency_type", "AMBULANCE")).upper()
        by_dispatch[dt_key] = by_dispatch.get(dt_key, 0) + 1
        try:
            s = datetime.fromisoformat(str(e.get("created_at", "")).replace("Z", "+00:00"))
            t = datetime.fromisoformat(str(e.get("stopped_at") or e.get("updated_at") or "").replace("Z", "+00:00"))
            durations.append(max(0.0, (t - s).total_seconds()))
        except Exception:
            pass

    by_action: Dict[str, int] = {}
    by_severity: Dict[str, int] = {}
    for a in alerts:
        act = str(a.get("assigned_action", "UNKNOWN"))
        sev = str(a.get("alert_severity", "NOMINAL"))
        by_action[act] = by_action.get(act, 0) + 1
        by_severity[sev] = by_severity.get(sev, 0) + 1

    ack_rtts = [float(x["ack_roundtrip_ms"]) for x in acks if x.get("ack_roundtrip_ms") is not None]
    confirmed = sum(1 for r in receipts if r.get("device_receipt_confirmed"))
    displayed = sum(1 for r in receipts if r.get("displayed"))

    return {
        "range_window": range_window,
        "start_iso": since_str,
        "end_iso": end_str,
        "missions_total": len(emgs),
        "missions_by_dispatch": by_dispatch,
        "mission_duration_mean_sec": round(sum(durations) / len(durations), 1) if durations else None,
        "alerts_total": len(alerts),
        "alerts_by_action": by_action,
        "alerts_by_severity": by_severity,
        "delivery_funnel": {
            "dispatched": len(alerts),
            "device_receipt_confirmed": confirmed,
            "displayed": displayed,
            "acknowledged": len(acks),
            "ack_rate_pct": round((len(acks) / float(len(alerts))) * 100.0, 1) if alerts else None,
        },
        "ack_roundtrip_mean_ms": round(sum(ack_rtts) / len(ack_rtts), 2) if ack_rtts else None,
        "ack_roundtrip_max_ms": round(max(ack_rtts), 2) if ack_rtts else None,
        "generated_at": utc_iso(),
    }
