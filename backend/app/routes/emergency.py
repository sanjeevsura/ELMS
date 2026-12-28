"""Emergency mission lifecycle and corridor routes."""

from __future__ import annotations

from typing import Optional

from fastapi import APIRouter, Body, Depends, HTTPException, Query

from app.models import EmergencyStartRequest, EmergencyStopRequest, EmergencyUpdateRequest
from app.security import Principal, authorize, guard_simulation, require_principal
from app.services.corridor_service import corridor_service
from app.services.emergency_service import emergency_service

router = APIRouter(prefix="/api/emergency", tags=["Emergency"])


@router.post("/start")
async def start_emergency(req: EmergencyStartRequest, principal: Principal | None = Depends(require_principal)) -> dict:
    authorize(principal, "emergency", req.emergency_id)
    authorize(principal, "emergency", req.vehicle_id)
    guard_simulation(req.is_simulated)
    try:
        return await emergency_service.start_emergency(req)
    except ValueError as exc:
        raise HTTPException(status_code=409, detail=str(exc)) from exc
    except RuntimeError as exc:
        raise HTTPException(status_code=503, detail=str(exc)) from exc


@router.post("/stop")
async def stop_emergency(
    req: Optional[EmergencyStopRequest] = Body(default=None),
    emergency_id: Optional[str] = Query(default=None),
    principal: Principal | None = Depends(require_principal),
) -> dict:
    target_id = (req.emergency_id if req else None) or emergency_id or "AMB001"
    authorize(principal, "emergency", target_id)
    try:
        return await emergency_service.stop_emergency(target_id)
    except KeyError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
    except RuntimeError as exc:
        raise HTTPException(status_code=503, detail=str(exc)) from exc


@router.post("/{emergency_id}/pause")
async def pause_emergency(emergency_id: str, principal: Principal | None = Depends(require_principal)) -> dict:
    authorize(principal, "emergency", emergency_id)
    try:
        return await emergency_service.pause_emergency(emergency_id)
    except KeyError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
    except ValueError as exc:
        raise HTTPException(status_code=409, detail=str(exc)) from exc
    except RuntimeError as exc:
        raise HTTPException(status_code=503, detail=str(exc)) from exc


@router.post("/{emergency_id}/update")
async def update_emergency(emergency_id: str, req: EmergencyUpdateRequest, principal: Principal | None = Depends(require_principal)) -> dict:
    authorize(principal, "emergency", emergency_id)
    guard_simulation(req.is_simulated)
    try:
        return await corridor_service.process_emergency_update(emergency_id, req)
    except KeyError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    except RuntimeError as exc:
        raise HTTPException(status_code=503, detail=str(exc)) from exc


@router.get("/{emergency_id}/corridor")
async def get_emergency_corridor(emergency_id: str, principal: Principal | None = Depends(require_principal)) -> dict:
    authorize(principal, "emergency", emergency_id)
    try:
        return await emergency_service.get_corridor(emergency_id)
    except KeyError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
    except RuntimeError as exc:
        raise HTTPException(status_code=503, detail=str(exc)) from exc
