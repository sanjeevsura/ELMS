"""Alert retrieval and driver acknowledgement routes."""

from __future__ import annotations

from typing import Optional

from fastapi import APIRouter, Body, Depends, HTTPException

from app.models import AlertAcknowledgeRequest
from app.security import Principal, authorize, require_principal
from app.services.alert_service import alert_service

router = APIRouter(prefix="/api/alerts", tags=["Alerts"])


@router.get("/{vehicle_id}")
async def get_vehicle_alerts(vehicle_id: str, principal: Principal | None = Depends(require_principal)) -> dict:
    authorize(principal, "driver", vehicle_id)
    try:
        return await alert_service.get_vehicle_alerts(vehicle_id)
    except RuntimeError as exc:
        raise HTTPException(status_code=503, detail=str(exc)) from exc


@router.post("/{vehicle_id}/acknowledge")
async def acknowledge_vehicle_alert(
    vehicle_id: str,
    req: Optional[AlertAcknowledgeRequest] = Body(default=None),
    principal: Principal | None = Depends(require_principal),
) -> dict:
    authorize(principal, "driver", vehicle_id)
    try:
        return await alert_service.acknowledge_alert(vehicle_id, req or AlertAcknowledgeRequest())
    except KeyError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
    except RuntimeError as exc:
        raise HTTPException(status_code=503, detail=str(exc)) from exc
