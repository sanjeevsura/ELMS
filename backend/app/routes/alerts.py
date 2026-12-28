"""Alert retrieval and driver acknowledgement routes."""

from __future__ import annotations

from typing import Optional

from fastapi import APIRouter, Body, HTTPException

from app.models import AlertAcknowledgeRequest, AlertReceiptRequest
from app.security import require_session
from app.services.alert_service import alert_service

router = APIRouter(prefix="/api/alerts", tags=["Alerts"])


@router.get("/{vehicle_id}", dependencies=[require_session(allowed_roles=["driver", "emergency", "researcher"], subject_param="vehicle_id")])
async def get_vehicle_alerts(vehicle_id: str) -> dict:
    try:
        return await alert_service.get_vehicle_alerts(vehicle_id)
    except RuntimeError as exc:
        raise HTTPException(status_code=503, detail=str(exc)) from exc


@router.post("/{vehicle_id}/receipt", dependencies=[require_session(allowed_roles=["driver", "researcher"], subject_param="vehicle_id")])
async def confirm_alert_receipt(
    vehicle_id: str,
    req: AlertReceiptRequest,
) -> dict:
    try:
        return await alert_service.record_receipt(vehicle_id, req)
    except KeyError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
    except RuntimeError as exc:
        raise HTTPException(status_code=503, detail=str(exc)) from exc


@router.post("/{vehicle_id}/acknowledge", dependencies=[require_session(allowed_roles=["driver", "researcher"], subject_param="vehicle_id")])
async def acknowledge_vehicle_alert(
    vehicle_id: str,
    req: Optional[AlertAcknowledgeRequest] = Body(default=None),
) -> dict:
    try:
        return await alert_service.acknowledge_alert(vehicle_id, req or AlertAcknowledgeRequest())
    except KeyError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
    except RuntimeError as exc:
        raise HTTPException(status_code=503, detail=str(exc)) from exc
