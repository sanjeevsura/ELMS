"""Offline and cached emergency facility lookup routes (Hospitals, Fire Stations, Police Stations)."""

from __future__ import annotations

from typing import Optional

from fastapi import APIRouter, Query

from app.security import require_session
from app.services.facility_service import facility_service

router = APIRouter(prefix="/api/facilities", tags=["Emergency Facilities"])


@router.get("/nearby", dependencies=[require_session()])
async def get_nearby_facilities(
    latitude: float = Query(..., ge=-90.0, le=90.0),
    longitude: float = Query(..., ge=-180.0, le=180.0),
    facility_type: Optional[str] = Query(default=None, description="HOSPITAL, FIRE_STATION, or POLICE_STATION"),
    radius_km: float = Query(default=150.0, ge=1.0, le=5000.0),
    limit: int = Query(default=20, ge=1, le=100),
) -> dict:
    return facility_service.nearby(
        latitude=latitude,
        longitude=longitude,
        facility_type=facility_type,
        radius_km=radius_km,
        limit=limit,
    )


@router.get("/search", dependencies=[require_session()])
async def search_facilities(
    q: str = Query(default="", max_length=120),
    facility_type: Optional[str] = Query(default=None),
    latitude: Optional[float] = Query(default=None, ge=-90.0, le=90.0),
    longitude: Optional[float] = Query(default=None, ge=-180.0, le=180.0),
    limit: int = Query(default=20, ge=1, le=100),
) -> dict:
    return facility_service.search(
        query=q,
        facility_type=facility_type,
        latitude=latitude,
        longitude=longitude,
        limit=limit,
    )
