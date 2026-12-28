"""
NotificationService for ELMS.

Dispatches real-time foreground instructions over WebSockets and, when
ENABLE_FCM=true, delivers high-priority Android FCM push notifications via
Firebase Admin SDK.
"""

from __future__ import annotations

import asyncio
import logging
import json
import time
from datetime import timedelta
from pathlib import Path
from typing import Any, Dict, Optional, Tuple

from app.config import get_settings
from app.utils.time_utils import parse_utc, utc_iso, utc_now

logger = logging.getLogger(__name__)


def _action_human_text(action: str, distance_m: Any, eta_s: Any) -> str:
    dist_txt = f"{float(distance_m):.0f}m" if distance_m is not None else "nearby"
    eta_txt = f"{float(eta_s):.0f}s" if eta_s is not None else "--"
    labels = {
        "MOVE_LEFT_WHEN_SAFE": f"Move left when safe · {dist_txt} (ETA {eta_txt})",
        "MOVE_RIGHT_WHEN_SAFE": f"Move right when safe · {dist_txt} (ETA {eta_txt})",
        "SLOW_DOWN_AND_KEEP_CLEAR": f"Slow down & keep clear · {dist_txt} (ETA {eta_txt})",
        "STAY_IN_LANE": f"Hold lane — emergency passing adjacent ({dist_txt})",
        "GENERAL_WARNING": f"Emergency vehicle within {dist_txt} — check surroundings",
    }
    return labels.get(action, f"ELMS Alert: {action}")


class NotificationService:
    """Delivers targeted driver notifications via WebSockets and Firebase Cloud Messaging."""

    CRITICAL_CHANNEL_ID = "elms_critical_alerts"

    def __init__(self, ws_manager: Any = None) -> None:
        self.ws_manager = ws_manager
        self.settings = get_settings()
        self.fcm_initialized: bool = False
        self.fcm_error: Optional[str] = None
        self.credentials_path_resolved: Optional[str] = None

    def _resolve_credentials_path(self) -> Optional[Path]:
        backend_root = Path(__file__).resolve().parents[1]
        configured = Path(self.settings.FIREBASE_CREDENTIALS_PATH)
        candidates = [
            configured,
            backend_root / configured,
            backend_root / "firebase-service-account.json",
            backend_root / "firebase" / "service_account.json",
        ]
        for candidate in candidates:
            if candidate.exists() and candidate.is_file():
                return candidate
        return None

    def initialize_fcm(self, force: bool = False) -> bool:
        """Initialize Firebase Admin SDK when ENABLE_FCM=true."""
        self.settings = get_settings()
        if not self.settings.ENABLE_FCM:
            self.fcm_initialized = False
            self.fcm_error = None
            return False

        if self.fcm_initialized and not force:
            return True

        cred_path = self._resolve_credentials_path()
        if cred_path is None:
            self.fcm_initialized = False
            self.credentials_path_resolved = None
            self.fcm_error = (
                f"Firebase credentials file not found at '{self.settings.FIREBASE_CREDENTIALS_PATH}'."
            )
            logger.error("ENABLE_FCM=true but %s", self.fcm_error)
            return False

        try:
            import firebase_admin
            from firebase_admin import credentials

            self.credentials_path_resolved = str(cred_path)
            if not firebase_admin._apps:
                cred = credentials.Certificate(str(cred_path))
                firebase_admin.initialize_app(cred)
            self.fcm_initialized = True
            self.fcm_error = None
            logger.info("Firebase Admin SDK initialized using '%s'.", cred_path.name)
            return True
        except Exception as exc:
            self.fcm_initialized = False
            self.fcm_error = str(exc)
            logger.error("Failed to initialize Firebase Admin SDK: %s", exc)
            return False

    def status(self) -> Dict[str, Any]:
        return {
            "fcm_enabled": self.settings.ENABLE_FCM,
            "fcm_initialized": self.fcm_initialized,
            "fcm_error": self.fcm_error,
            "credentials_path": self.settings.FIREBASE_CREDENTIALS_PATH,
        }

    async def send_notification(
        self,
        vehicle_id: str,
        payload: Dict[str, Any],
        device_token: Optional[str] = None,
    ) -> Dict[str, Any]:
        """
        Dispatch a targeted notification to a vehicle over WebSocket and (when enabled
        and actionable) high-priority Android FCM.
        """
        dispatched_at = utc_iso()
        ws_sent = False
        fcm_sent = False
        fcm_dispatch_latency_ms: Optional[float] = None
        errors: list[str] = []

        if self.ws_manager is not None:
            try:
                ws_sent = await self.ws_manager.send_to_driver(vehicle_id, payload)
            except Exception as exc:
                logger.error("WebSocket notification failed for %s: %s", vehicle_id, exc)
                errors.append(f"ws: {exc}")

        inner_payload = payload.get("payload", {})
        action = str(inner_payload.get("action", "NO_ALERT"))

        if self.settings.ENABLE_FCM and device_token and action != "NO_ALERT":
            try:
                fcm_sent, fcm_dispatch_latency_ms = await self._send_fcm(
                    vehicle_id=vehicle_id,
                    device_token=device_token,
                    payload=payload,
                )
            except Exception as exc:
                logger.error("FCM notification failed for %s: %s", vehicle_id, exc)
                errors.append(f"fcm: {exc}")

        return {
            "vehicle_id": vehicle_id,
            "ws_sent": ws_sent,
            "fcm_sent": fcm_sent,
            "fcm_enabled": self.settings.ENABLE_FCM,
            "fcm_dispatch_latency_ms": fcm_dispatch_latency_ms,
            "dispatched_at": dispatched_at,
            "success": ws_sent
            or fcm_sent
            or (not self.settings.ENABLE_FCM)
            or (not self.fcm_initialized)
            or (not device_token)
            or (action == "NO_ALERT"),
            "errors": errors,
        }

    async def _send_fcm(
        self,
        vehicle_id: str,
        device_token: str,
        payload: Dict[str, Any],
    ) -> Tuple[bool, Optional[float]]:
        """Send high-priority Android FCM message without blocking the async event loop."""
        if not self.fcm_initialized and not self.initialize_fcm():
            return False, None

        from firebase_admin import messaging

        inner = payload.get("payload", {})
        emergency_id = str(payload.get("emergency_id") or "AMB001")
        action = str(inner.get("action") or "NO_ALERT")
        distance_m = inner.get("distance_m")
        eta_s = inner.get("eta_seconds")
        obstruction_score = inner.get("obstruction_score")
        alert_id = str(inner.get("alert_id") or "")

        deadline = parse_utc(inner.get("guidance_valid_until"))
        if deadline is None:
            return False, None
        ttl_seconds = int((deadline - utc_now()).total_seconds())
        if ttl_seconds <= 0:
            return False, None

        emergency_ids = inner.get("guidance_emergency_ids") or [emergency_id]
        multiple = len(emergency_ids) > 1
        data_fields = {
            "guidance_emergency_ids": json.dumps(emergency_ids),
            "guidance_valid_until": str(inner["guidance_valid_until"]),
            "emergency_id": emergency_id,
            "vehicle_id": str(vehicle_id),
            "action": action,
            "distance_m": f"{float(distance_m):.1f}" if distance_m is not None else "0.0",
            "eta_s": f"{float(eta_s):.1f}" if eta_s is not None else "0.0",
            "obstruction_score": (
                f"{float(obstruction_score):.2f}" if obstruction_score is not None else "0.0"
            ),
            "alert_id": alert_id,
            "safety_status": str(inner.get("safety_status") or ""),
            "reason": str(inner.get("reason") or ""),
        }

        session = inner.get("participation_id")
        if session:
            data_fields["participation_id"] = str(session)
        msg = messaging.Message(
            token=device_token,
            data=data_fields,
            notification=None if session else messaging.Notification(
                title="ELMS: Multiple emergency vehicles" if multiple else f"ELMS {emergency_id}: {action.replace('_', ' ')}",
                body="Check surroundings and keep clear only when safe." if multiple else _action_human_text(action, distance_m, eta_s),
            ),
            android=messaging.AndroidConfig(
                priority="high",
                ttl=timedelta(seconds=ttl_seconds),
                notification=None if session else messaging.AndroidNotification(
                    channel_id=self.CRITICAL_CHANNEL_ID,
                    priority="max",
                    default_sound=True,
                    default_vibrate_timings=True,
                ),
            ),
        )

        t0 = time.perf_counter()
        message_id = await asyncio.to_thread(messaging.send, msg)
        latency_ms = round((time.perf_counter() - t0) * 1000.0, 3)
        logger.info(
            "FCM sent to %s action=%s latency=%.2fms msg_id=%s",
            vehicle_id,
            action,
            latency_ms,
            message_id,
        )
        return True, latency_ms
