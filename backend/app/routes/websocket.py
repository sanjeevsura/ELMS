"""WebSocket endpoints for emergency dashboards, targeted driver alerts, and live telemetry."""

from __future__ import annotations

import asyncio
import json
import logging
from typing import Optional

from fastapi import APIRouter, HTTPException, Query, WebSocket, WebSocketDisconnect

from app.security import auth_enabled, authenticate_token, authorize, bearer_token
from app.utils.time_utils import utc_iso
from app.websocket_manager import ws_manager

router = APIRouter(tags=["WebSockets"])
logger = logging.getLogger(__name__)


async def _handle_ws_session(
    websocket: WebSocket,
    client_type: str,
    client_id: Optional[str] = None,
) -> None:
    accepted = False
    if auth_enabled():
        try:
            role = "operator" if client_type == "live" else client_type
            subject = None if role == "operator" else client_id
            authorization = websocket.headers.get("authorization")
            if authorization:
                token = bearer_token(authorization)
            else:
                # Web clients cannot send arbitrary upgrade headers. Require
                # a bounded AUTH first message before registering the socket.
                await websocket.accept()
                accepted = True
                raw = await asyncio.wait_for(websocket.receive_text(), timeout=5.0)
                if len(raw) > 1024:
                    raise ValueError("Invalid handshake")
                message = json.loads(raw)
                token = message.get("token") if isinstance(message, dict) and message.get("type") == "AUTH" else None
            principal = authenticate_token(token)
            authorize(principal, role, subject)
        except (HTTPException, ValueError, asyncio.TimeoutError, WebSocketDisconnect, KeyError):
            try:
                await websocket.close(code=1008, reason="Authentication required or not authorized.")
            except RuntimeError:
                pass
            return
    await ws_manager.connect(websocket, client_type=client_type, client_id=client_id, already_accepted=accepted)
    try:
        while True:
            raw_msg = await websocket.receive_text()
            try:
                msg = json.loads(raw_msg)
            except json.JSONDecodeError:
                msg = {"type": raw_msg}

            if not isinstance(msg, dict):
                continue
            msg_type = str(msg.get("type", "")).upper()
            if msg_type == "PING":
                await websocket.send_json(
                    {
                        "event": "PONG",
                        "client_timestamp": msg.get("client_timestamp"),
                        "server_timestamp": utc_iso(),
                    }
                )
    except WebSocketDisconnect:
        ws_manager.disconnect(websocket, client_type=client_type, client_id=client_id)
    except Exception as exc:
        logger.debug("WebSocket session ended unexpectedly: %s", exc)
        ws_manager.disconnect(websocket, client_type=client_type, client_id=client_id)


@router.websocket("/ws/live")
async def websocket_live(
    websocket: WebSocket,
    client_type: str = Query(default="live"),
    client_id: Optional[str] = Query(default=None),
) -> None:
    if auth_enabled() and (client_type != "live" or client_id is not None):
        await websocket.close(code=1008, reason="Use the scoped WebSocket endpoint.")
        return
    await _handle_ws_session(websocket, client_type=client_type, client_id=client_id)


@router.websocket("/ws/{client_type}/{client_id}")
async def websocket_typed_client(
    websocket: WebSocket,
    client_type: str,
    client_id: str,
) -> None:
    ctype = client_type.lower()
    if ctype not in {"emergency", "driver"}:
        await websocket.close(code=1008, reason="Invalid client_type; expected 'emergency' or 'driver'.")
        return
    await _handle_ws_session(websocket, client_type=ctype, client_id=client_id)
