"""Emergency mission lifecycle and corridor routes."""

from __future__ import annotations

from typing import Optional

from fastapi import APIRouter, Body, HTTPException, Query

from app.models import EmergencyStartRequest, EmergencyStopRequest, EmergencyUpdateRequest
from app.security import require_session
from app.services.corridor_service import corridor_service
from app.services.emergency_service import emergency_service

router = APIRouter(prefix="/api/emergency", tags=["Emergency"])


@router.post("/start", dependencies=[require_session(allowed_roles=["emergency", "researcher"])])
async def start_emergency(req: EmergencyStartRequest) -> dict:
    try:
        return await emergency_service.start_emergency(req)
    except ValueError as exc:
        raise HTTPException(status_code=409, detail=str(exc)) from exc
    except RuntimeError as exc:
        raise HTTPException(status_code=503, detail=str(exc)) from exc


@router.post("/stop", dependencies=[require_session(allowed_roles=["emergency", "researcher"])])
async def stop_emergency(
    req: Optional[EmergencyStopRequest] = Body(default=None),
    emergency_id: Optional[str] = Query(default=None),
) -> dict:
    target_id = (req.emergency_id if req else None) or emergency_id or "AMB001"
    try:
        return await emergency_service.stop_emergency(target_id)
    except KeyError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
    except RuntimeError as exc:
        raise HTTPException(status_code=503, detail=str(exc)) from exc


@router.post("/{emergency_id}/update", dependencies=[require_session(allowed_roles=["emergency", "researcher"], subject_param="emergency_id")])
async def update_emergency(emergency_id: str, req: EmergencyUpdateRequest) -> dict:
    try:
        return await corridor_service.process_emergency_update(emergency_id, req)
    except KeyError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    except RuntimeError as exc:
        raise HTTPException(status_code=503, detail=str(exc)) from exc


@router.get("/{emergency_id}/corridor", dependencies=[require_session()])
async def get_emergency_corridor(emergency_id: str) -> dict:
    try:
        return await emergency_service.get_corridor(emergency_id)
    except KeyError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
    except RuntimeError as exc:
        raise HTTPException(status_code=503, detail=str(exc)) from exc
