"""Emergency mission lifecycle and corridor routes."""

from __future__ import annotations

from typing import Optional

from fastapi import APIRouter, Body, HTTPException, Query

from app.models import (
    EmergencyStartRequest,
    EmergencyStopRequest,
    EmergencyUpdateRequest,
    RoutePreviewRequest,
)
from app.routing import road_routing_service
from app.security import require_session
from app.services.corridor_service import corridor_service
from app.services.emergency_service import emergency_service

router = APIRouter(prefix="/api/emergency", tags=["Emergency"])


@router.get("/active", dependencies=[require_session()])
async def list_active_emergencies() -> dict:
    try:
        items = await emergency_service.list_active_emergencies()
        return {"count": len(items), "emergencies": items}
    except RuntimeError as exc:
        raise HTTPException(status_code=503, detail=str(exc)) from exc


@router.get("/history", dependencies=[require_session(allowed_roles=["emergency", "researcher", "authority"])])
async def list_mission_history(limit: int = Query(default=50, ge=1, le=200)) -> dict:
    try:
        items = await emergency_service.list_mission_history(limit=limit)
        return {"count": len(items), "missions": items}
    except RuntimeError as exc:
        raise HTTPException(status_code=503, detail=str(exc)) from exc


@router.post("/route-preview", dependencies=[require_session()])
async def preview_emergency_route(req: RoutePreviewRequest) -> dict:
    return await road_routing_service.preview_route(
        origin_lat=req.origin_latitude,
        origin_lon=req.origin_longitude,
        dest_lat=req.destination_latitude,
        dest_lon=req.destination_longitude,
        use_road_routing=req.use_road_routing,
    )


@router.post("/reroute-check", dependencies=[require_session(allowed_roles=["emergency", "researcher"])])
async def check_route_deviation(payload: dict = Body(...)) -> dict:
    lat = float(payload["latitude"])
    lon = float(payload["longitude"])
    dest_lat = float(payload["destination_latitude"])
    dest_lon = float(payload["destination_longitude"])
    heading = float(payload.get("heading", 0.0))
    raw_pts = payload.get("route_points") or []
    pts = [
        (float(p["latitude"]), float(p["longitude"]))
        for p in raw_pts
        if isinstance(p, dict) and "latitude" in p and "longitude" in p
    ]
    return await road_routing_service.reroute_if_deviated(
        lat=lat,
        lon=lon,
        route_points=pts,
        dest_lat=dest_lat,
        dest_lon=dest_lon,
        fallback_heading_deg=heading,
    )


@router.post("/start", dependencies=[require_session(allowed_roles=["emergency", "researcher"])])
async def start_emergency(req: EmergencyStartRequest) -> dict:
    try:
        return await emergency_service.start_emergency(req)
    except PermissionError as exc:
        raise HTTPException(status_code=403, detail=str(exc)) from exc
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


@router.get("/{emergency_id}/report", dependencies=[require_session(allowed_roles=["emergency", "researcher", "authority"])])
async def get_emergency_report(emergency_id: str) -> dict:
    try:
        return await emergency_service.get_mission_report(emergency_id)
    except KeyError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
    except RuntimeError as exc:
        raise HTTPException(status_code=503, detail=str(exc)) from exc
