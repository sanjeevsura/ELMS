"""Vehicle registration, GPS location updates, and geospatial proximity queries."""

from __future__ import annotations

from fastapi import APIRouter, Depends, HTTPException, Query

from app.models import (
    VehicleFcmTokenRequest,
    VehicleLocationUpdateRequest,
    VehicleLeaveRequest,
    VehicleRegisterRequest,
)
from app.security import Principal, authorize, guard_simulation, require_principal
from app.services.vehicle_service import public_vehicle, vehicle_service
from app.services.participation import ParticipationError

router = APIRouter(prefix="/api/vehicles", tags=["Vehicles"])


@router.post("/register")
async def register_vehicle(req: VehicleRegisterRequest, principal: Principal | None = Depends(require_principal)) -> dict:
    authorize(principal, "driver", req.vehicle_id)
    guard_simulation(req.is_simulated)
    try:
        vehicle = await vehicle_service.register_vehicle(req)
        return {"status": "registered", "vehicle": public_vehicle(vehicle), "participation_id": vehicle.get("participation_id")}
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    except RuntimeError as exc:
        raise HTTPException(status_code=503, detail=str(exc)) from exc


@router.post("/{vehicle_id}/location")
async def update_vehicle_location(vehicle_id: str, req: VehicleLocationUpdateRequest, principal: Principal | None = Depends(require_principal)) -> dict:
    authorize(principal, "driver", vehicle_id)
    guard_simulation(req.is_simulated)
    try:
        vehicle = await vehicle_service.update_location(vehicle_id, req)
        return {"status": "updated", "vehicle": public_vehicle(vehicle)}
    except KeyError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
    except ParticipationError as exc:
        raise HTTPException(status_code=409, detail=str(exc)) from exc
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    except RuntimeError as exc:
        raise HTTPException(status_code=503, detail=str(exc)) from exc


@router.post("/{vehicle_id}/fcm-token")
async def update_vehicle_fcm_token(vehicle_id: str, req: VehicleFcmTokenRequest, principal: Principal | None = Depends(require_principal)) -> dict:
    authorize(principal, "driver", vehicle_id)
    try:
        vehicle = await vehicle_service.update_fcm_token(vehicle_id, req.fcm_token or "", req.participation_id)
        return {
            "status": "token_updated",
            "vehicle_id": vehicle_id,
            "fcm_token_registered": bool(vehicle.get("fcm_token")),
            "updated_at": vehicle.get("updated_at"),
        }
    except KeyError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
    except ParticipationError as exc:
        raise HTTPException(status_code=409, detail=str(exc)) from exc
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    except RuntimeError as exc:
        raise HTTPException(status_code=503, detail=str(exc)) from exc


@router.post("/{vehicle_id}/leave")
async def leave_vehicle(vehicle_id: str, req: VehicleLeaveRequest, principal: Principal | None = Depends(require_principal)) -> dict:
    authorize(principal, "driver", vehicle_id)
    try:
        return await vehicle_service.leave(vehicle_id, req.participation_id)
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    except RuntimeError as exc:
        raise HTTPException(status_code=503, detail=str(exc)) from exc


@router.get("/nearby")
async def get_nearby_vehicles(
    latitude: float = Query(..., ge=-90.0, le=90.0),
    longitude: float = Query(..., ge=-180.0, le=180.0),
    radius_m: float = Query(default=500.0, gt=0.0, le=10000.0),
    principal: Principal | None = Depends(require_principal),
) -> dict:
    authorize(principal, "operator")
    try:
        vehicles = await vehicle_service.get_nearby_vehicles(
            latitude=latitude,
            longitude=longitude,
            radius_m=radius_m,
        )
        vehicles = [v for v in vehicles if v.get("participant_mode") != "CITIZEN"]
        return {"count": len(vehicles), "radius_m": radius_m, "vehicles": [public_vehicle(vehicle) for vehicle in vehicles]}
    except RuntimeError as exc:
        raise HTTPException(status_code=503, detail=str(exc)) from exc
