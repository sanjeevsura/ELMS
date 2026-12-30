"""Vehicle registration, GPS location updates, privacy deletion, and geospatial queries."""

from __future__ import annotations

from fastapi import APIRouter, HTTPException, Query

from app.models import (
    ConsentUpdateRequest,
    VehicleFcmTokenRequest,
    VehicleLocationUpdateRequest,
    VehicleRegisterRequest,
    WebPushSubscriptionRequest,
)
from app.security import require_session
from app.services.vehicle_service import vehicle_service

router = APIRouter(prefix="/api/vehicles", tags=["Vehicles"])


@router.post("/register", dependencies=[require_session(allowed_roles=["driver", "emergency", "researcher"])])
async def register_vehicle(req: VehicleRegisterRequest) -> dict:
    try:
        vehicle = await vehicle_service.register_vehicle(req)
        return {"status": "registered", "vehicle": vehicle}
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    except RuntimeError as exc:
        raise HTTPException(status_code=503, detail=str(exc)) from exc


@router.post("/{vehicle_id}/location", dependencies=[require_session(allowed_roles=["driver", "researcher"], subject_param="vehicle_id")])
async def update_vehicle_location(vehicle_id: str, req: VehicleLocationUpdateRequest) -> dict:
    try:
        vehicle = await vehicle_service.update_location(vehicle_id, req)
        return {"status": "updated", "vehicle": vehicle}
    except KeyError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    except RuntimeError as exc:
        raise HTTPException(status_code=503, detail=str(exc)) from exc


@router.post("/{vehicle_id}/fcm-token", dependencies=[require_session(allowed_roles=["driver", "emergency"], subject_param="vehicle_id")])
async def update_vehicle_fcm_token(vehicle_id: str, req: VehicleFcmTokenRequest) -> dict:
    try:
        vehicle = await vehicle_service.update_fcm_token(vehicle_id, req.fcm_token or "")
        return {
            "status": "token_updated",
            "vehicle_id": vehicle_id,
            "fcm_token_registered": bool(vehicle.get("fcm_token")),
            "updated_at": vehicle.get("updated_at"),
        }
    except KeyError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    except RuntimeError as exc:
        raise HTTPException(status_code=503, detail=str(exc)) from exc


@router.delete("/{vehicle_id}", dependencies=[require_session(allowed_roles=["driver", "emergency", "researcher"], subject_param="vehicle_id")])
async def delete_vehicle(vehicle_id: str) -> dict:
    """Withdraw location consent and remove stored vehicle state cleanly."""
    try:
        return await vehicle_service.delete_vehicle(vehicle_id)
    except KeyError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
    except RuntimeError as exc:
        raise HTTPException(status_code=503, detail=str(exc)) from exc


@router.get("/{vehicle_id}/consent", dependencies=[require_session(allowed_roles=["driver", "researcher"], subject_param="vehicle_id")])
async def get_vehicle_consent(vehicle_id: str) -> dict:
    try:
        return await vehicle_service.get_consent(vehicle_id)
    except RuntimeError as exc:
        raise HTTPException(status_code=503, detail=str(exc)) from exc


@router.post("/{vehicle_id}/consent", dependencies=[require_session(allowed_roles=["driver", "researcher"], subject_param="vehicle_id")])
async def update_vehicle_consent(vehicle_id: str, req: ConsentUpdateRequest) -> dict:
    try:
        return await vehicle_service.update_consent(vehicle_id, req)
    except RuntimeError as exc:
        raise HTTPException(status_code=503, detail=str(exc)) from exc


@router.get("/{vehicle_id}/consent/history", dependencies=[require_session(allowed_roles=["driver", "researcher", "authority"], subject_param="vehicle_id")])
async def get_vehicle_consent_history(vehicle_id: str) -> dict:
    try:
        return await vehicle_service.get_consent_history(vehicle_id)
    except RuntimeError as exc:
        raise HTTPException(status_code=503, detail=str(exc)) from exc


@router.post("/{vehicle_id}/web-push", dependencies=[require_session(allowed_roles=["driver", "researcher"], subject_param="vehicle_id")])
async def register_web_push_subscription(vehicle_id: str, req: WebPushSubscriptionRequest) -> dict:
    try:
        return await vehicle_service.save_web_push_subscription(vehicle_id, req.subscription)
    except RuntimeError as exc:
        raise HTTPException(status_code=503, detail=str(exc)) from exc


@router.get("/nearby", dependencies=[require_session(allowed_roles=["emergency", "researcher"])])
async def get_nearby_vehicles(
    latitude: float = Query(..., ge=-90.0, le=90.0),
    longitude: float = Query(..., ge=-180.0, le=180.0),
    radius_m: float = Query(default=500.0, gt=0.0, le=10000.0),
) -> dict:
    try:
        vehicles = await vehicle_service.get_nearby_vehicles(
            latitude=latitude,
            longitude=longitude,
            radius_m=radius_m,
            is_simulated=False,
        )
        return {"count": len(vehicles), "radius_m": radius_m, "vehicles": vehicles}
    except RuntimeError as exc:
        raise HTTPException(status_code=503, detail=str(exc)) from exc
