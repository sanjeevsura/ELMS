"""Offline emergency facility reference service (Hospitals, Fire Stations, Police Stations)."""

from __future__ import annotations

import json
import logging
from pathlib import Path
from typing import Any, Dict, List, Optional

from app.config import get_settings
from app.utils.geo_utils import haversine_distance_m

logger = logging.getLogger(__name__)


class FacilityService:
    """Loads cached regional facility coordinates from bundled JSON without external dependencies."""

    def __init__(self) -> None:
        self._payload: Optional[Dict[str, Any]] = None

    def _load(self) -> Dict[str, Any]:
        if self._payload is not None:
            return self._payload
        settings = get_settings()
        base_dir = Path(__file__).resolve().parents[2]
        candidate = base_dir / settings.FACILITIES_DATA_PATH
        if not candidate.exists():
            candidate = Path(__file__).resolve().parents[1] / "data" / "facilities_in.json"
        if not candidate.exists():
            logger.warning("Facilities dataset file not found at %s", candidate)
            self._payload = {
                "dataset_version": "empty",
                "source": "unavailable",
                "disclaimer": "Offline facilities dataset unavailable.",
                "facilities": [],
            }
            return self._payload
        with candidate.open("r", encoding="utf-8") as fh:
            self._payload = json.load(fh)
        return self._payload

    def nearby(
        self,
        latitude: float,
        longitude: float,
        facility_type: Optional[str] = None,
        radius_km: float = 100.0,
        limit: int = 20,
    ) -> Dict[str, Any]:
        data = self._load()
        rows: List[Dict[str, Any]] = []
        norm_type = facility_type.strip().upper() if facility_type else None
        for item in data.get("facilities", []):
            if norm_type and item.get("facility_type", "").upper() != norm_type:
                continue
            dist_m = haversine_distance_m(latitude, longitude, float(item["latitude"]), float(item["longitude"]))
            dist_km = round(dist_m / 1000.0, 2)
            if dist_km <= radius_km:
                rows.append({**item, "distance_km": dist_km, "distance_m": round(dist_m, 1)})
        rows.sort(key=lambda r: r["distance_m"])
        return {
            "dataset_version": data.get("dataset_version", "unknown"),
            "source": data.get("source", "offline_cache"),
            "last_updated": data.get("last_updated"),
            "offline_cached": True,
            "disclaimer": data.get("disclaimer"),
            "count": len(rows[:limit]),
            "facilities": rows[:limit],
        }

    def search(
        self,
        query: str,
        facility_type: Optional[str] = None,
        latitude: Optional[float] = None,
        longitude: Optional[float] = None,
        limit: int = 20,
    ) -> Dict[str, Any]:
        data = self._load()
        q = query.strip().lower()
        norm_type = facility_type.strip().upper() if facility_type else None
        rows: List[Dict[str, Any]] = []
        for item in data.get("facilities", []):
            if norm_type and item.get("facility_type", "").upper() != norm_type:
                continue
            hay = f"{item.get('name', '')} {item.get('city', '')} {item.get('state', '')}".lower()
            if q and q not in hay:
                continue
            row = dict(item)
            if latitude is not None and longitude is not None:
                dist_m = haversine_distance_m(latitude, longitude, float(item["latitude"]), float(item["longitude"]))
                row["distance_m"] = round(dist_m, 1)
                row["distance_km"] = round(dist_m / 1000.0, 2)
            rows.append(row)
        if latitude is not None and longitude is not None:
            rows.sort(key=lambda r: r.get("distance_m", 0.0))
        return {
            "dataset_version": data.get("dataset_version", "unknown"),
            "source": data.get("source", "offline_cache"),
            "offline_cached": True,
            "disclaimer": data.get("disclaimer"),
            "count": len(rows[:limit]),
            "facilities": rows[:limit],
        }


facility_service = FacilityService()
