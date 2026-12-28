"""
WebSocket connection manager and structured event dispatcher.

Supports:
- /ws/{client_type}/{client_id} where client_type in {"emergency", "driver"}
- /ws/live (general telemetry stream + optional client subscription)
"""

from __future__ import annotations

import logging
from typing import Any, Dict, List, Optional, Set
from uuid import uuid4

from fastapi import WebSocket

from app.config import get_settings
from app.security import auth_enabled
from app.utils.time_utils import utc_iso

logger = logging.getLogger(__name__)


class WebSocketManager:
    """Manages active WebSocket clients and routes targeted/broadcast events."""

    def __init__(self) -> None:
        self.emergency_connections: Dict[str, Set[WebSocket]] = {}
        self.driver_connections: Dict[str, Set[WebSocket]] = {}
        self.live_connections: Set[WebSocket] = set()
        self.settings = get_settings()

    async def connect(
        self,
        websocket: WebSocket,
        client_type: str,
        client_id: Optional[str] = None,
        already_accepted: bool = False,
    ) -> None:
        """Accept and register an already-authorized WebSocket connection."""
        if not already_accepted:
            await websocket.accept()
        ctype = client_type.lower()
        if ctype == "emergency" and client_id:
            self.emergency_connections.setdefault(client_id, set()).add(websocket)
        elif ctype == "driver" and client_id:
            self.driver_connections.setdefault(client_id, set()).add(websocket)
        else:
            self.live_connections.add(websocket)

        logger.info("WebSocket connected: type=%s id=%s", ctype, client_id or "live")

        await self._safe_send(
            websocket,
            self.build_event(
                event="CONNECTION_ACK",
                emergency_id=client_id if ctype == "emergency" else None,
                vehicle_id=client_id if ctype == "driver" else None,
                payload={
                    "status": "CONNECTED",
                    "client_type": ctype,
                    "client_id": client_id,
                },
            ),
        )

    def disconnect(
        self,
        websocket: WebSocket,
        client_type: str,
        client_id: Optional[str] = None,
    ) -> None:
        """Remove a closed WebSocket connection."""
        ctype = client_type.lower()
        if ctype == "emergency" and client_id:
            conns = self.emergency_connections.get(client_id)
            if conns:
                conns.discard(websocket)
                if not conns:
                    self.emergency_connections.pop(client_id, None)
        elif ctype == "driver" and client_id:
            conns = self.driver_connections.get(client_id)
            if conns:
                conns.discard(websocket)
                if not conns:
                    self.driver_connections.pop(client_id, None)
        else:
            self.live_connections.discard(websocket)
        logger.info("WebSocket disconnected: type=%s id=%s", ctype, client_id or "live")

    def build_event(
        self,
        event: str,
        payload: Dict[str, Any],
        emergency_id: Optional[str] = None,
        vehicle_id: Optional[str] = None,
        server_received_at: Optional[str] = None,
        engine_completed_at: Optional[str] = None,
    ) -> Dict[str, Any]:
        """Create a standard schema-versioned WebSocket event envelope."""
        now_iso = utc_iso()
        return {
            "schema_version": self.settings.SCHEMA_VERSION,
            "event": event,
            "event_id": str(uuid4()),
            "timestamp": now_iso,
            "emergency_id": emergency_id,
            "vehicle_id": vehicle_id,
            "payload": payload,
            "trace": {
                "server_received_at": server_received_at or now_iso,
                "engine_completed_at": engine_completed_at or now_iso,
                "dispatched_at": now_iso,
            },
        }

    async def _safe_send(self, websocket: WebSocket, data: Dict[str, Any]) -> bool:
        try:
            await websocket.send_json(data)
            return True
        except Exception as exc:
            logger.debug("WebSocket send failed, pruning socket: %s", exc)
            return False

    async def _send_to_set(self, sockets: Set[WebSocket], data: Dict[str, Any]) -> int:
        sent = 0
        stale: List[WebSocket] = []
        for ws in list(sockets):
            ok = await self._safe_send(ws, data)
            if ok:
                sent += 1
            else:
                stale.append(ws)
        for ws in stale:
            sockets.discard(ws)
        return sent

    async def send_to_driver(self, vehicle_id: str, event_data: Dict[str, Any]) -> bool:
        """Send targeted alert/guidance exclusively to the intended driver vehicle."""
        sockets = self.driver_connections.get(vehicle_id)
        if not sockets:
            return False
        sent_count = await self._send_to_set(sockets, event_data)
        return sent_count > 0

    async def broadcast_to_emergency(self, emergency_id: str, event_data: Dict[str, Any]) -> int:
        """Send corridor and telemetry updates to emergency dashboard clients and live observers."""
        total = 0
        if emergency_id in self.emergency_connections:
            total += await self._send_to_set(self.emergency_connections[emergency_id], event_data)
        if self.live_connections:
            total += await self._send_to_set(self.live_connections, event_data)
        return total

    async def broadcast_all(self, event_data: Dict[str, Any]) -> int:
        """Legacy demo broadcast; in authenticated mode only the owner and operator observe it."""
        if auth_enabled():
            emergency_id = event_data.get("emergency_id")
            if emergency_id:
                return await self.broadcast_to_emergency(emergency_id, event_data)
            return await self._send_to_set(self.live_connections, event_data)
        total = 0
        for sockets in list(self.emergency_connections.values()):
            total += await self._send_to_set(sockets, event_data)
        for sockets in list(self.driver_connections.values()):
            total += await self._send_to_set(sockets, event_data)
        if self.live_connections:
            total += await self._send_to_set(self.live_connections, event_data)
        return total

    def active_counts(self) -> Dict[str, int]:
        """Return count of active connections by client type."""
        return {
            "emergency_clients": sum(len(s) for s in self.emergency_connections.values()),
            "driver_clients": sum(len(s) for s in self.driver_connections.values()),
            "live_clients": len(self.live_connections),
        }


ws_manager = WebSocketManager()
