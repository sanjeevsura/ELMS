"""Input coordinate, speed, heading, accuracy, and jump validators."""

import math
from typing import Optional

from app.utils.geo_utils import haversine_distance_m


def validate_coordinates(lat: float, lon: float) -> None:
    """Validate WGS84 latitude and longitude bounds and finiteness."""
    if not (math.isfinite(lat) and math.isfinite(lon)):
        raise ValueError("Latitude and longitude must be finite numbers.")
    if not (-90.0 <= lat <= 90.0):
        raise ValueError(f"Latitude {lat} out of valid range [-90, 90].")
    if not (-180.0 <= lon <= 180.0):
        raise ValueError(f"Longitude {lon} out of valid range [-180, 180].")


def normalize_heading(heading: float) -> float:
    """Normalize heading angle into [0.0, 360.0)."""
    if not math.isfinite(heading):
        raise ValueError("Heading must be a finite number.")
    return float(heading % 360.0)


def validate_speed(speed_kmh: float) -> float:
    """Validate non-negative finite speed in km/h."""
    if not math.isfinite(speed_kmh) or speed_kmh < 0.0:
        raise ValueError(f"Invalid speed_kmh: {speed_kmh}. Must be >= 0.")
    return float(speed_kmh)


def validate_accuracy(gps_accuracy_m: Optional[float]) -> Optional[float]:
    """Validate optional GPS horizontal accuracy radius in metres."""
    if gps_accuracy_m is None:
        return None
    if not math.isfinite(gps_accuracy_m) or gps_accuracy_m < 0.0:
        raise ValueError(f"Invalid gps_accuracy_m: {gps_accuracy_m}. Must be >= 0.")
    return float(gps_accuracy_m)


def is_unrealistic_gps_jump(
    prev_lat: Optional[float],
    prev_lon: Optional[float],
    prev_ts_epoch: Optional[float],
    curr_lat: float,
    curr_lon: float,
    curr_ts_epoch: float,
    max_speed_kmh: float = 300.0,
) -> bool:
    """
    Detect physically implausible GPS jumps between consecutive updates.

    Allows small GNSS jitter up to 150m while rejecting high-speed teleports.
    """
    if prev_lat is None or prev_lon is None or prev_ts_epoch is None:
        return False

    dist_m = haversine_distance_m(prev_lat, prev_lon, curr_lat, curr_lon)
    dt = max(curr_ts_epoch - prev_ts_epoch, 0.25)
    implied_kmh = (dist_m / dt) * 3.6
    return implied_kmh > max_speed_kmh and dist_m > 150.0
