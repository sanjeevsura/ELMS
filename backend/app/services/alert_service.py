"""Alert retrieval, multi-emergency conflict resolution, and acknowledgement latency service."""

from __future__ import annotations

from datetime import datetime, timezone
from typing import Any, Dict, List, Optional

from app.database import db_manager
from app.metrics import metrics_collector
from app.models import (
    ActionType,
    AlertAcknowledgeRequest,
    AlertReceiptRequest,
    AlertSeverity,
    DeliveryStatus,
    EmergencyStatus,
    SafetyStatus,
)
from app.utils.time_utils import utc_iso, utc_now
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


_ACTION_PRIORITY: Dict[str, int] = {
    ActionType.SLOW_DOWN_AND_KEEP_CLEAR.value: 5,
    ActionType.MOVE_LEFT_WHEN_SAFE.value: 4,
    ActionType.MOVE_RIGHT_WHEN_SAFE.value: 4,
    ActionType.GENERAL_WARNING.value: 3,
    ActionType.STAY_IN_LANE.value: 2,
    ActionType.NO_ALERT.value: 0,
}


class AlertService:
    """Handles vehicle alert history, active multi-emergency resolution, and acknowledgement telemetry."""

    async def get_vehicle_alerts(self, vehicle_id: str, limit: int = 50) -> Dict[str, Any]:
        db = db_manager.require_db()

        # Fetch only active emergency IDs so stopped missions never leak into current_action
        active_emg_docs = await db.emergencies.find(
            {"status": EmergencyStatus.ACTIVE.value}, {"_id": 0, "emergency_id": 1}
        ).to_list(length=100)
        active_emg_ids = [d["emergency_id"] for d in active_emg_docs]

        active_states: List[Dict[str, Any]] = []
        now_dt = utc_now()
        if active_emg_ids:
            raw_states = await db.vehicle_emergency_states.find(
                {
                    "vehicle_id": vehicle_id,
                    "emergency_id": {"$in": active_emg_ids},
                },
                {"_id": 0},
            ).to_list(length=50)
            for st in raw_states:
                exp_dt = _parse_iso(st.get("expires_at"))
                if exp_dt is not None and exp_dt < now_dt:
                    continue
                active_states.append(st)

        non_clear = [
            s for s in active_states if s.get("assigned_action", ActionType.NO_ALERT.value) != ActionType.NO_ALERT.value
        ]

        current_action = ActionType.NO_ALERT.value
        current_severity = AlertSeverity.NOMINAL.value
        primary_emergency_id: Optional[str] = None
        if non_clear:
            actions_set = {s.get("assigned_action") for s in non_clear}
            has_conflict_flag = any(
                s.get("safety_status") == SafetyStatus.CONFLICTING_CORRIDORS.value
                for s in non_clear
            )
            # Resolve conflicting opposite lateral advisories cleanly
            if has_conflict_flag or (
                ActionType.MOVE_LEFT_WHEN_SAFE.value in actions_set
                and ActionType.MOVE_RIGHT_WHEN_SAFE.value in actions_set
            ):
                current_action = ActionType.GENERAL_WARNING.value
                top_conflict = max(
                    non_clear, key=lambda s: float(s.get("obstruction_score", 0.0))
                )
                primary_emergency_id = top_conflict.get("emergency_id")
                current_severity = top_conflict.get("alert_severity", AlertSeverity.URGENT.value)
            else:
                top_state = max(
                    non_clear,
                    key=lambda s: (
                        _ACTION_PRIORITY.get(s.get("assigned_action", "NO_ALERT"), 0),
                        float(s.get("obstruction_score", 0.0)),
                    ),
                )
                current_action = top_state.get("assigned_action", ActionType.NO_ALERT.value)
                primary_emergency_id = top_state.get("emergency_id")
                current_severity = top_state.get("alert_severity", AlertSeverity.WARNING.value)

        alerts = (
            await db.alerts.find({"vehicle_id": vehicle_id}, {"_id": 0})
            .sort("created_at", -1)
            .limit(limit)
            .to_list(length=limit)
        )
        active_alert = next(
            (
                a
                for a in alerts
                if not a.get("acknowledged", False)
                and a.get("emergency_id") in active_emg_ids
                and ((_parse_iso(a.get("expires_at")) is None) or (_parse_iso(a.get("expires_at")) >= now_dt))
            ),
            None,
        )
        return {
            "vehicle_id": vehicle_id,
            "current_action": current_action,
            "current_severity": current_severity,
            "primary_emergency_id": primary_emergency_id,
            "active_emergency_states": active_states,
            "active_alert": active_alert,
            "history": alerts,
            "count": len(alerts),
        }

    async def record_receipt(
        self,
        vehicle_id: str,
        req: AlertReceiptRequest,
    ) -> Dict[str, Any]:
        """Confirm actual device receipt or UI display latency separately from provider submit."""
        db = db_manager.require_db()
        now_dt = utc_now()
        now_iso = utc_iso(now_dt)

        query: Dict[str, Any] = {"vehicle_id": vehicle_id}
        if req.alert_id:
            query["alert_id"] = req.alert_id
        elif req.emergency_id:
            query["emergency_id"] = req.emergency_id

        alert_doc = await db.alerts.find_one(query, sort=[("created_at", -1)])
        if alert_doc is None:
            raise KeyError(f"Alert not found for receipt confirmation on vehicle '{vehicle_id}'.")

        dispatched_dt = _parse_iso(alert_doc.get("dispatched_at") or alert_doc.get("created_at"))
        delivery_ms = (
            round(max(0.0, (now_dt - dispatched_dt).total_seconds() * 1000.0), 3)
            if dispatched_dt is not None
            else 0.0
        )

        update_fields: Dict[str, Any] = {
            "status": req.status.value,
            "channel": req.channel,
            "device_receipt_confirmed": True,
            "device_received_at": now_iso,
            "client_received_at": req.client_received_at,
            "end_to_end_receipt_ms": delivery_ms,
            "updated_at": now_iso,
        }
        if req.status == DeliveryStatus.DISPLAYED:
            update_fields["displayed"] = True
            update_fields["client_displayed_at"] = req.client_displayed_at or now_iso

        await db.notification_receipts.update_one(
            {"alert_id": alert_doc["alert_id"]},
            {"$set": update_fields},
            upsert=True,
        )
        await db.alerts.update_one(
            {"alert_id": alert_doc["alert_id"]},
            {"$set": {"delivery_status": req.status.value}},
        )
        return {
            "status": "receipt_confirmed",
            "alert_id": alert_doc["alert_id"],
            "vehicle_id": vehicle_id,
            "delivery_status": req.status.value,
            "end_to_end_receipt_ms": delivery_ms,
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
            if req.emergency_id:
                query["emergency_id"] = req.emergency_id

        alert_doc = await db.alerts.find_one(query, sort=[("created_at", -1)])
        if alert_doc is None and req.alert_id:
            raise KeyError(f"Alert '{req.alert_id}' not found for vehicle '{vehicle_id}'.")

        if alert_doc is None:
            fallback_query: Dict[str, Any] = {"vehicle_id": vehicle_id}
            if req.emergency_id:
                fallback_query["emergency_id"] = req.emergency_id
            latest = await db.alerts.find_one(fallback_query, sort=[("created_at", -1)])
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
                    "delivery_status": DeliveryStatus.ACKNOWLEDGED.value,
                    "acknowledged_at": server_ack_iso,
                    "client_acknowledged_at": req.client_acknowledged_at,
                    "ack_roundtrip_ms": ack_roundtrip_ms,
                }
            },
        )
        await db.notification_receipts.update_one(
            {"alert_id": alert_doc["alert_id"]},
            {
                "$set": {
                    "status": DeliveryStatus.ACKNOWLEDGED.value,
                    "acknowledged": True,
                    "acknowledged_at": server_ack_iso,
                    "updated_at": server_ack_iso,
                }
            },
        )

        # Keep mission-scoped state synchronized with acknowledgement
        await db.vehicle_emergency_states.update_one(
            {
                "emergency_id": alert_doc.get("emergency_id"),
                "vehicle_id": vehicle_id,
            },
            {
                "$set": {
                    "acknowledged": True,
                    "acknowledged_at": server_ack_iso,
                    "updated_at": server_ack_iso,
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
            emergency_id=alert_doc.get("emergency_id", "AMB001"),
            ack_roundtrip_ms=ack_roundtrip_ms,
            source=ack_record["source"],
        )

        ack_event = ws_manager.build_event(
            event="ALERT_ACKNOWLEDGED",
            emergency_id=alert_doc.get("emergency_id"),
            vehicle_id=vehicle_id,
            payload={
                "alert_id": alert_doc["alert_id"],
                "vehicle_id": vehicle_id,
                "emergency_id": alert_doc.get("emergency_id"),
                "assigned_action": alert_doc.get("assigned_action"),
                "acknowledged_at": server_ack_iso,
                "ack_roundtrip_ms": ack_roundtrip_ms,
            },
        )
        if alert_doc.get("emergency_id"):
            await ws_manager.broadcast_to_emergency(alert_doc["emergency_id"], ack_event)

        return {
            "status": "acknowledged",
            "already_acknowledged": False,
            "alert_id": alert_doc["alert_id"],
            "vehicle_id": vehicle_id,
            "emergency_id": alert_doc.get("emergency_id"),
            "acknowledged_at": server_ack_iso,
            "ack_roundtrip_ms": ack_roundtrip_ms,
        }


alert_service = AlertService()
