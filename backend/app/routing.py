"""
Road-aware routing, route preview, and route deviation detection module.

Preserves the IEEE research baseline (`baseline_v1`) completely separately while
providing optional OSRM road-snapped geometry (`road_aware_v2`) with bounded
timeouts and graceful geodesic fallback when offline or unreachable.
"""

from __future__ import annotations

import logging
import time
from typing import Any, Dict, List, Optional, Tuple

import httpx

from app.config import get_settings
from app.utils.geo_utils import (
    destination_point,
    haversine_distance_m,
    initial_bearing_deg,
    project_point_onto_path,
)

logger = logging.getLogger(__name__)


class RoadRoutingService:
    """Fetches and caches road-network routes with graceful geodesic fallback."""

    def __init__(self) -> None:
        self._cache: Dict[str, Tuple[float, Dict[str, Any]]] = {}
        self._cache_ttl_sec: float = 120.0

    @staticmethod
    def _cache_key(o_lat: float, o_lon: float, d_lat: float, d_lon: float) -> str:
        return f"{o_lat:.4f},{o_lon:.4f}->{d_lat:.4f},{d_lon:.4f}"

    async def preview_route(
        self,
        origin_lat: float,
        origin_lon: float,
        dest_lat: float,
        dest_lon: float,
        use_road_routing: Optional[bool] = None,
    ) -> Dict[str, Any]:
        """
        Return route geometry between origin and destination.
        Never blocks emergency start: falls back cleanly if OSRM is disabled/unreachable.
        """
        settings = get_settings()
        should_query = settings.ENABLE_ROAD_ROUTING if use_road_routing is None else use_road_routing

        key = self._cache_key(origin_lat, origin_lon, dest_lat, dest_lon)
        cached = self._cache.get(key)
        if cached and (time.monotonic() - cached[0]) < self._cache_ttl_sec:
            return dict(cached[1])

        if should_query:
            osrm_res = await self._query_osrm(origin_lat, origin_lon, dest_lat, dest_lon, settings.OSRM_BASE_URL)
            if osrm_res is not None:
                self._cache[key] = (time.monotonic(), osrm_res)
                return dict(osrm_res)

        fallback = self._geodesic_preview(origin_lat, origin_lon, dest_lat, dest_lon)
        return fallback

    async def _query_osrm(
        self,
        origin_lat: float,
        origin_lon: float,
        dest_lat: float,
        dest_lon: float,
        base_url: str,
    ) -> Optional[Dict[str, Any]]:
        url = (
            f"{base_url.rstrip('/')}/route/v1/driving/"
            f"{origin_lon:.6f},{origin_lat:.6f};{dest_lon:.6f},{dest_lat:.6f}"
        )
        params = {
            "overview": "full",
            "geometries": "geojson",
            "steps": "false",
        }
        try:
            async with httpx.AsyncClient(timeout=2.5) as client:
                resp = await client.get(url, params=params)
                if resp.status_code != 200:
                    return None
                data = resp.json()
                routes = data.get("routes") or []
                if not routes:
                    return None
                best = routes[0]
                coords = best.get("geometry", {}).get("coordinates") or []
                route_points = [
                    {"latitude": float(pt[1]), "longitude": float(pt[0])}
                    for pt in coords
                    if isinstance(pt, list) and len(pt) >= 2
                ]
                if len(route_points) < 2:
                    return None
                return {
                    "provider": "osrm",
                    "road_matched": True,
                    "routing_confidence": "ROAD_MATCHED",
                    "distance_m": round(float(best.get("distance", 0.0)), 2),
                    "duration_sec": round(float(best.get("duration", 0.0)), 1),
                    "route_points": route_points,
                    "disclaimer": (
                        "Advisory road context from OSRM; not lane-level navigation or verified road clearance."
                    ),
                }
        except Exception as exc:
            logger.debug("OSRM route lookup unavailable, falling back to geodesic preview: %s", exc)
            return None

    @staticmethod
    def _geodesic_preview(
        origin_lat: float,
        origin_lon: float,
        dest_lat: float,
        dest_lon: float,
    ) -> Dict[str, Any]:
        dist_m = haversine_distance_m(origin_lat, origin_lon, dest_lat, dest_lon)
        bearing = initial_bearing_deg(origin_lat, origin_lon, dest_lat, dest_lon)
        points: List[Dict[str, float]] = []
        steps = 8
        for i in range(steps + 1):
            d = dist_m * (i / float(steps))
            lat, lon = destination_point(origin_lat, origin_lon, bearing, d)
            points.append({"latitude": round(lat, 6), "longitude": round(lon, 6)})
        est_dur = round(dist_m / 12.0, 1)
        return {
            "provider": "fallback_geodesic",
            "road_matched": False,
            "routing_confidence": "DEGRADED_GEODESIC",
            "distance_m": round(dist_m, 2),
            "duration_sec": est_dur,
            "route_points": points,
            "disclaimer": (
                "Degraded straight-line approximation (road matching offline/disabled); "
                "do not treat as verified turn-by-turn navigation."
            ),
        }

    @staticmethod
    def compute_route_deviation_m(
        lat: float,
        lon: float,
        route_points: List[Tuple[float, float]],
        fallback_heading_deg: float,
    ) -> float:
        if len(route_points) < 2:
            return 0.0
        _, _, abs_lat_m = project_point_onto_path(lat, lon, route_points, fallback_heading_deg)
        return round(abs_lat_m, 2)

    async def reroute_if_deviated(
        self,
        lat: float,
        lon: float,
        route_points: List[Tuple[float, float]],
        dest_lat: float,
        dest_lon: float,
        fallback_heading_deg: float,
        threshold_m: Optional[float] = None,
    ) -> Dict[str, Any]:
        """Detect off-route deviation (> threshold_m) and fetch refreshed route geometry if needed."""
        limit_m = threshold_m if threshold_m is not None else get_settings().ROUTE_DEVIATION_THRESHOLD_M
        deviation_m = self.compute_route_deviation_m(lat, lon, route_points, fallback_heading_deg)
        if deviation_m <= limit_m:
            return {
                "deviated": False,
                "deviation_m": deviation_m,
                "threshold_m": limit_m,
                "rerouted": False,
            }
        updated = await self.preview_route(lat, lon, dest_lat, dest_lon)
        return {
            "deviated": True,
            "deviation_m": deviation_m,
            "threshold_m": limit_m,
            "rerouted": True,
            "route": updated,
        }


road_routing_service = RoadRoutingService()
