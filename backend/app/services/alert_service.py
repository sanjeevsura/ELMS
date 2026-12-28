"""Alert retrieval and acknowledgement latency recording service."""

from __future__ import annotations

from datetime import datetime, timezone
from typing import Any, Dict, Optional

from app.database import db_manager
from app.metrics import metrics_collector
from app.models import AlertAcknowledgeRequest
from app.services.participation import participating
from app.utils.time_utils import parse_utc, utc_iso, utc_now
from app.websocket_manager import ws_manager


def _parse_iso(ts: Optional[str]) -> Optional[datetime]:
    if not ts:
        return None
    try:
        cleaned = ts.replace("Z", "+00:00")
        dt = datetime.fromisoformat(cleaned)
        if dt.tzinfo is None:
            dt = dt.replace(tzinfo=timezone.utc)
        return dt.astimezone(timezone.utc)
    except Exception:
        return None


class AlertService:
    """Handles vehicle alert history and acknowledgement round-trip telemetry."""

    async def get_vehicle_alerts(self, vehicle_id: str, limit: int = 50) -> Dict[str, Any]:
        db = db_manager.require_db()
        vehicle = await db.vehicles.find_one({"vehicle_id": vehicle_id}, {"_id": 0})
        alerts = (
            await db.alerts.find({"vehicle_id": vehicle_id}, {"_id": 0})
            .sort("created_at", -1)
            .limit(limit)
            .to_list(length=limit)
        )
        action = "NO_ALERT"
        active_alert = None
        guidance_status = "UNAVAILABLE"
        valid_until = None
        if vehicle and not participating(vehicle):
            guidance_status = "OPTED_OUT"
        elif vehicle and vehicle.get("guidance_emergency_id"):
            mission = await db.emergencies.find_one({"emergency_id": vehicle["guidance_emergency_id"]})
            deadline = parse_utc(vehicle.get("guidance_valid_until"))
            if not mission or mission.get("status") != "ACTIVE":
                guidance_status = "INACTIVE"
            elif mission.get("telemetry_paused"):
                guidance_status = "INACTIVE"
            elif deadline is None or deadline <= utc_now():
                guidance_status = "STALE"
            else:
                action = vehicle.get("last_dispatched_action", "NO_ALERT")
                valid_until = vehicle["guidance_valid_until"]
                guidance_status = "ACTIVE" if action != "NO_ALERT" else "NO_ALERT"
                if action != "NO_ALERT":
                    alert_id = vehicle.get("guidance_alert_id")
                    if alert_id:
                        active_alert = await db.alerts.find_one(
                            {"vehicle_id": vehicle_id, "alert_id": alert_id}, {"_id": 0},
                        )
        return {
            "vehicle_id": vehicle_id,
            "current_action": action,
            "guidance_status": guidance_status,
            "guidance_valid_until": valid_until,
            "guidance_emergency_ids": (vehicle.get("guidance_emergency_ids") or [vehicle["guidance_emergency_id"]]) if valid_until and vehicle else [],
            "active_alert": active_alert,
            "history": alerts,
            "count": len(alerts),
        }

    async def acknowledge_alert(
        self,
        vehicle_id: str,
        req: AlertAcknowledgeRequest,
    ) -> Dict[str, Any]:
        db = db_manager.require_db()
        server_ack_dt = utc_now()
        server_ack_iso = utc_iso(server_ack_dt)

        query: Dict[str, Any] = {"vehicle_id": vehicle_id}
        if req.alert_id:
            query["alert_id"] = req.alert_id
        else:
            query["acknowledged"] = False

        alert_doc = await db.alerts.find_one(query, sort=[("created_at", -1)])
        if alert_doc is None and req.alert_id:
            raise KeyError(f"Alert '{req.alert_id}' not found for vehicle '{vehicle_id}'.")

        if alert_doc is None:
            # Fallback to most recent alert if all were already acknowledged
            latest = await db.alerts.find_one({"vehicle_id": vehicle_id}, sort=[("created_at", -1)])
            if latest is None:
                raise KeyError(f"No alerts found for vehicle '{vehicle_id}'.")
            alert_doc = latest

        if alert_doc.get("acknowledged", False):
            return {
                "status": "already_acknowledged",
                "already_acknowledged": True,
                "alert_id": alert_doc["alert_id"],
                "vehicle_id": vehicle_id,
                "emergency_id": alert_doc.get("emergency_id"),
                "acknowledged_at": alert_doc.get("acknowledged_at"),
                "ack_roundtrip_ms": alert_doc.get("ack_roundtrip_ms", 0.0),
            }

        dispatched_dt = _parse_iso(alert_doc.get("dispatched_at") or alert_doc.get("created_at"))
        if dispatched_dt is not None:
            ack_roundtrip_ms = round(max(0.0, (server_ack_dt - dispatched_dt).total_seconds() * 1000.0), 3)
        else:
            ack_roundtrip_ms = 0.0

        await db.alerts.update_one(
            {"alert_id": alert_doc["alert_id"]},
            {
                "$set": {
                    "acknowledged": True,
                    "acknowledged_at": server_ack_iso,
                    "client_acknowledged_at": req.client_acknowledged_at,
                    "ack_roundtrip_ms": ack_roundtrip_ms,
                }
            },
        )

        ack_record = {
            "alert_id": alert_doc["alert_id"],
            "vehicle_id": vehicle_id,
            "emergency_id": alert_doc.get("emergency_id"),
            "assigned_action": alert_doc.get("assigned_action"),
            "dispatched_at": alert_doc.get("dispatched_at"),
            "client_acknowledged_at": req.client_acknowledged_at,
            "acknowledged_at": server_ack_iso,
            "ack_roundtrip_ms": ack_roundtrip_ms,
            "source": "simulation" if alert_doc.get("is_simulated") else "live",
        }
        await db.acknowledgements.update_one(
            {"alert_id": alert_doc["alert_id"]},
            {"$set": ack_record},
            upsert=True,
        )

        metrics_collector.record_ack(
            alert_id=alert_doc["alert_id"],
            vehicle_id=vehicle_id,
            emergency_id=alert_doc.get("emergency_id", ""),
            ack_roundtrip_ms=ack_roundtrip_ms,
            source=ack_record["source"],
        )

        emergency_id = alert_doc.get("emergency_id")
        if emergency_id:
            ack_event = ws_manager.build_event(
                event="ALERT_ACKNOWLEDGED",
                emergency_id=emergency_id,
                vehicle_id=vehicle_id,
                payload={
                    "alert_id": alert_doc["alert_id"],
                    "assigned_action": alert_doc.get("assigned_action"),
                    "acknowledged_at": server_ack_iso,
                    "ack_roundtrip_ms": ack_roundtrip_ms,
                },
            )
            await ws_manager.broadcast_to_emergency(emergency_id, ack_event)

        return {
            "status": "acknowledged",
            "already_acknowledged": False,
            "alert_id": alert_doc["alert_id"],
            "vehicle_id": vehicle_id,
            "emergency_id": emergency_id,
            "acknowledged_at": server_ack_iso,
            "ack_roundtrip_ms": ack_roundtrip_ms,
        }


alert_service = AlertService()
