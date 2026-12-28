"""
Geospatial calculation utilities for ELMS.

Coordinate conventions:
- Internal math accepts (lat, lon) in WGS84 decimal degrees.
- GeoJSON outputs strictly use [longitude, latitude] ordering per RFC 7946.
- Corridor geometry and cross-track offsets are computed in local metric ENU
  (East-North-Up) tangent coordinates in metres, never in raw degree arithmetic.
"""

import math
from typing import List, Sequence, Tuple

from shapely.geometry import LineString, MultiPolygon, Point, Polygon
from shapely.validation import make_valid

EARTH_RADIUS_M: float = 6371000.0


def haversine_distance_m(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    """Calculate great-circle distance in metres between two WGS84 coordinates."""
    phi1 = math.radians(lat1)
    phi2 = math.radians(lat2)
    d_phi = math.radians(lat2 - lat1)
    d_lambda = math.radians(lon2 - lon1)

    a = (
        math.sin(d_phi / 2.0) ** 2
        + math.cos(phi1) * math.cos(phi2) * math.sin(d_lambda / 2.0) ** 2
    )
    c = 2.0 * math.atan2(math.sqrt(a), math.sqrt(max(0.0, 1.0 - a)))
    return EARTH_RADIUS_M * c


def initial_bearing_deg(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    """Compute forward azimuth in degrees [0, 360) from point 1 to point 2."""
    phi1 = math.radians(lat1)
    phi2 = math.radians(lat2)
    d_lambda = math.radians(lon2 - lon1)

    y = math.sin(d_lambda) * math.cos(phi2)
    x = math.cos(phi1) * math.sin(phi2) - math.sin(phi1) * math.cos(phi2) * math.cos(d_lambda)
    bearing = math.degrees(math.atan2(y, x))
    return bearing % 360.0


def destination_point(lat: float, lon: float, bearing_deg: float, distance_m: float) -> Tuple[float, float]:
    """Compute geodesic destination (lat, lon) from origin, bearing (deg), and distance (m)."""
    if distance_m <= 0.0:
        return (lat, lon)

    delta = distance_m / EARTH_RADIUS_M
    theta = math.radians(bearing_deg)
    phi1 = math.radians(lat)
    lambda1 = math.radians(lon)

    sin_phi2 = math.sin(phi1) * math.cos(delta) + math.cos(phi1) * math.sin(delta) * math.cos(theta)
    sin_phi2 = max(-1.0, min(1.0, sin_phi2))
    phi2 = math.asin(sin_phi2)

    y = math.sin(theta) * math.sin(delta) * math.cos(phi1)
    x = math.cos(delta) - math.sin(phi1) * math.sin(phi2)
    lambda2 = lambda1 + math.atan2(y, x)

    dest_lat = math.degrees(phi2)
    dest_lon = ((math.degrees(lambda2) + 540.0) % 360.0) - 180.0
    return (dest_lat, dest_lon)


def circular_weighted_mean_deg(angle1_deg: float, weight1: float, angle2_deg: float, weight2: float) -> float:
    """Compute circular weighted mean of two angles in degrees, handling 0/360 wraparound."""
    r1 = math.radians(angle1_deg)
    r2 = math.radians(angle2_deg)
    sin_sum = weight1 * math.sin(r1) + weight2 * math.sin(r2)
    cos_sum = weight1 * math.cos(r1) + weight2 * math.cos(r2)
    if abs(sin_sum) < 1e-12 and abs(cos_sum) < 1e-12:
        return angle1_deg % 360.0
    return math.degrees(math.atan2(sin_sum, cos_sum)) % 360.0


def angular_difference_deg(angle1_deg: float, angle2_deg: float) -> float:
    """Return shortest unsigned angular difference in degrees [0, 180]."""
    diff = (angle1_deg - angle2_deg + 180.0) % 360.0 - 180.0
    return abs(diff)


def lat_lon_to_enu(lat: float, lon: float, origin_lat: float, origin_lon: float) -> Tuple[float, float]:
    """Convert WGS84 (lat, lon) to local East-North metres relative to origin."""
    cos_lat = max(1e-6, math.cos(math.radians(origin_lat)))
    x_east = math.radians(lon - origin_lon) * EARTH_RADIUS_M * cos_lat
    y_north = math.radians(lat - origin_lat) * EARTH_RADIUS_M
    return (x_east, y_north)


def enu_to_lat_lon(x_east: float, y_north: float, origin_lat: float, origin_lon: float) -> Tuple[float, float]:
    """Convert local East-North metres back to WGS84 (lat, lon)."""
    cos_lat = max(1e-6, math.cos(math.radians(origin_lat)))
    lat = origin_lat + math.degrees(y_north / EARTH_RADIUS_M)
    lon = origin_lon + math.degrees(x_east / (EARTH_RADIUS_M * cos_lat))
    return (lat, lon)


def build_corridor_polygon_geojson(
    path_lat_lon: Sequence[Tuple[float, float]],
    half_width_m: float = 3.5,
) -> dict:
    """
    Build a valid closed GeoJSON Polygon (lon-first) buffering the predicted path
    by `half_width_m` in local ENU metric coordinates.
    """
    if not path_lat_lon:
        raise ValueError("Cannot build corridor polygon from empty path.")

    origin_lat, origin_lon = path_lat_lon[0]
    enu_pts = [lat_lon_to_enu(lat, lon, origin_lat, origin_lon) for lat, lon in path_lat_lon]

    # Deduplicate consecutive identical points
    deduped: List[Tuple[float, float]] = [enu_pts[0]]
    for pt in enu_pts[1:]:
        if math.hypot(pt[0] - deduped[-1][0], pt[1] - deduped[-1][1]) > 1e-3:
            deduped.append(pt)

    if len(deduped) == 1:
        geom = Point(deduped[0]).buffer(half_width_m, quad_segs=16)
    else:
        line = LineString(deduped)
        geom = line.buffer(half_width_m, cap_style="flat", join_style="round", quad_segs=8)

    if not geom.is_valid:
        geom = make_valid(geom)
    if isinstance(geom, MultiPolygon):
        geom = max(geom.geoms, key=lambda g: g.area)
    if not isinstance(geom, Polygon):
        geom = geom.convex_hull

    ring_coords: List[List[float]] = []
    for x_e, y_n in geom.exterior.coords:
        lat, lon = enu_to_lat_lon(x_e, y_n, origin_lat, origin_lon)
        ring_coords.append([round(lon, 7), round(lat, 7)])

    if ring_coords and ring_coords[0] != ring_coords[-1]:
        ring_coords.append(ring_coords[0])

    return {
        "type": "Polygon",
        "coordinates": [ring_coords],
    }


def project_point_onto_path(
    point_lat: float,
    point_lon: float,
    path_lat_lon: Sequence[Tuple[float, float]],
    fallback_heading_deg: float,
) -> Tuple[float, float, float]:
    """
    Project a vehicle onto the predicted centerline path in local ENU metres.

    Returns:
        (longitudinal_m, signed_cross_track_m, abs_lateral_offset_m)
        - longitudinal_m >= 0 when ahead along the corridor; < 0 when behind origin.
        - signed_cross_track_m > 0 means RIGHT of corridor direction; < 0 means LEFT.
    """
    origin_lat, origin_lon = path_lat_lon[0]
    vx, vy = lat_lon_to_enu(point_lat, point_lon, origin_lat, origin_lon)

    enu_pts = [lat_lon_to_enu(lat, lon, origin_lat, origin_lon) for lat, lon in path_lat_lon]
    if len(enu_pts) < 2:
        rad = math.radians(fallback_heading_deg)
        ux, uy = math.sin(rad), math.cos(rad)
        longitudinal = vx * ux + vy * uy
        signed_lat = vx * uy - vy * ux
        return longitudinal, signed_lat, abs(signed_lat)

    best_dist_sq = float("inf")
    best_longitudinal = 0.0
    best_signed_lat = 0.0
    cum_len = 0.0

    for idx in range(len(enu_pts) - 1):
        ax, ay = enu_pts[idx]
        bx, by = enu_pts[idx + 1]
        dx = bx - ax
        dy = by - ay
        seg_len = math.hypot(dx, dy)
        if seg_len < 1e-6:
            continue
        ux = dx / seg_len
        uy = dy / seg_len

        # Unclamped longitudinal projection at first segment start or last segment end
        raw_proj = (vx - ax) * ux + (vy - ay) * uy
        if raw_proj < 0.0:
            clamped_proj = 0.0
        elif raw_proj > seg_len:
            clamped_proj = seg_len
        else:
            clamped_proj = raw_proj

        px = ax + clamped_proj * ux
        py = ay + clamped_proj * uy
        dist_sq = (vx - px) ** 2 + (vy - py) ** 2

        if dist_sq < best_dist_sq:
            best_dist_sq = dist_sq
            # Preserve signed longitudinal offset when behind origin or past final corridor endpoint
            if idx == 0 and raw_proj < 0.0:
                best_longitudinal = raw_proj
                best_signed_lat = (vx - ax) * uy - (vy - ay) * ux
            elif idx == len(enu_pts) - 2 and raw_proj > seg_len:
                best_longitudinal = cum_len + raw_proj
                best_signed_lat = (vx - px) * uy - (vy - py) * ux
            else:
                best_longitudinal = cum_len + clamped_proj
                best_signed_lat = (vx - px) * uy - (vy - py) * ux

        cum_len += seg_len

    return best_longitudinal, best_signed_lat, abs(best_signed_lat)


def resample_polyline_waypoints(
    origin_lat: float,
    origin_lon: float,
    polyline_lat_lon: Sequence[Tuple[float, float]],
    target_distance_m: float,
    waypoint_count: int = 6,
) -> List[Tuple[float, float, float]]:
    """
    Walk along a road-matched polyline starting near (origin_lat, origin_lon)
    and return `waypoint_count` evenly spaced points up to `target_distance_m`.

    Returns list of (lat, lon, cumulative_distance_m).
    """
    if not polyline_lat_lon or target_distance_m <= 0.0:
        return []

    pts = [(origin_lat, origin_lon)] + list(polyline_lat_lon)
    cum_dists: List[float] = [0.0]
    for i in range(1, len(pts)):
        seg = haversine_distance_m(pts[i - 1][0], pts[i - 1][1], pts[i][0], pts[i][1])
        cum_dists.append(cum_dists[-1] + seg)

    total_len = cum_dists[-1]
    if total_len < 1e-3:
        return []

    capped_dist = min(target_distance_m, total_len)
    result: List[Tuple[float, float, float]] = []
    for k in range(1, waypoint_count + 1):
        d = capped_dist * (k / float(waypoint_count))
        # Locate segment containing d
        for idx in range(len(pts) - 1):
            d0 = cum_dists[idx]
            d1 = cum_dists[idx + 1]
            if d <= d1 or idx == len(pts) - 2:
                span = max(1e-6, d1 - d0)
                t = max(0.0, min(1.0, (d - d0) / span))
                lat = pts[idx][0] + t * (pts[idx + 1][0] - pts[idx][0])
                lon = pts[idx][1] + t * (pts[idx + 1][1] - pts[idx][1])
                result.append((lat, lon, d))
                break
    return result
