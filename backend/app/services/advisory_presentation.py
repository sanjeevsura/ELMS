"""Coarse, descriptive source direction; independent of the research engine.

Never infer a turn, lane, right-of-way or clear path from GPS coordinates.
Position accuracy is not reported by the baseline telemetry contract; avoid
directions at short range and ambiguous angular boundaries.
"""
import math
from app.models import ActionType, ComponentScores, SafetyStatus, VehicleEvaluation
from app.utils.geo_utils import project_point_onto_path
from app.utils.time_utils import utc_iso

from app.utils.geo_utils import haversine_distance_m, initial_bearing_deg


def source_direction(vehicle_lat: float, vehicle_lon: float, vehicle_heading: float,
                     vehicle_speed: float, emergency_lat: float, emergency_lon: float) -> str:
    values = (vehicle_lat, vehicle_lon, vehicle_heading, vehicle_speed, emergency_lat, emergency_lon)
    if not all(math.isfinite(v) for v in values):
        return "UNKNOWN"
    if not (-90 <= vehicle_lat <= 90 and -90 <= emergency_lat <= 90
            and -180 <= vehicle_lon <= 180 and -180 <= emergency_lon <= 180):
        return "UNKNOWN"
    if haversine_distance_m(vehicle_lat, vehicle_lon, emergency_lat, emergency_lon) < 100:
        return "UNKNOWN"
    bearing = initial_bearing_deg(vehicle_lat, vehicle_lon, emergency_lat, emergency_lon)
    if vehicle_speed >= 10 and 0 <= vehicle_heading < 360:
        relative = abs((bearing - vehicle_heading + 180) % 360 - 180)
        if relative >= 155:
            return "BEHIND"
        if relative <= 25:
            return "AHEAD"
    # Four coarse compass sectors; suppress near diagonals rather than invent
    # precise side information from low-resolution GPS observations.
    sector = round(bearing / 90) % 4
    offset = abs((bearing - sector * 90 + 180) % 360 - 180)
    return ("NORTH", "EAST", "SOUTH", "WEST")[sector] if offset <= 30 else "UNKNOWN"


def citizen_awareness(corridor, participant):
    """Distinct opt-in awareness mode, not a vehicle obstruction evaluation.

    A coarse 60m path buffer and 350m approach window are conservative demo
    parameters, not field-validated safety distances. Do not use phone heading
    to infer pedestrian movement or lane occupancy. The result is never
    included in IEEE obstruction metrics.
    """
    lat = corridor.smoothed_location.latitude
    lon = corridor.smoothed_location.longitude
    path = [(lat, lon)] + [(w.latitude, w.longitude) for w in corridor.waypoints]
    distance = haversine_distance_m(lat, lon, participant.latitude, participant.longitude)
    longitudinal, signed, lateral = project_point_onto_path(
        participant.latitude, participant.longitude, path, corridor.effective_heading)
    near = (0 <= longitudinal <= corridor.prediction_distance_m and lateral <= 60 and distance <= 350)
    action = ActionType.GENERAL_WARNING if near else ActionType.NO_ALERT
    return VehicleEvaluation(
        vehicle_id=participant.vehicle_id, emergency_id=corridor.emergency_id,
        latitude=participant.latitude, longitude=participant.longitude,
        heading=participant.heading, speed_kmh=participant.speed_kmh,
        location_sharing=participant.location_sharing, is_simulated=participant.is_simulated,
        distance_m=distance, longitudinal_m=longitudinal, signed_lateral_offset_m=signed,
        lateral_offset_m=lateral, heading_diff_deg=0,
        eta_sec=max(0, distance / corridor.effective_speed_mps),
        component_scores=ComponentScores(proximity_score=0, spatial_score=0, eta_score=0),
        obstruction_score=0, assigned_action=action, previous_action=participant.last_dispatched_action,
        action_changed=action != participant.last_dispatched_action,
        safety_status=SafetyStatus.CITIZEN_AWARENESS if near else SafetyStatus.CLEAR,
        reason="Citizen awareness only. Stay away from moving traffic when safe." if near else "No citizen awareness advisory.",
        evaluated_at=utc_iso(),
    )
