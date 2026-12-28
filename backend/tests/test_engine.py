"""Unit tests for the authoritative ELMS mathematical corridor and decision engine."""

import math

import pytest
from shapely.geometry import Polygon

from app.engine import CorridorDecisionEngine, GpsEmaFilter, VehicleInput
from app.models import ActionType, EmergencyType, LatLonPoint, SafetyStatus
from app.utils.geo_utils import (
    angular_difference_deg,
    circular_weighted_mean_deg,
    destination_point,
    haversine_distance_m,
)


def _place(origin_lat: float, origin_lon: float, heading: float, long_m: float, lat_m: float):
    fwd_lat, fwd_lon = destination_point(origin_lat, origin_lon, heading, long_m)
    if abs(lat_m) < 1e-6:
        return fwd_lat, fwd_lon
    side_b = (heading + (90.0 if lat_m >= 0 else -90.0)) % 360.0
    return destination_point(fwd_lat, fwd_lon, side_b, abs(lat_m))


def test_effective_speed_minimum_clamp():
    eng = CorridorDecisionEngine()
    assert eng.compute_effective_speed(0.0) == 12.0
    assert eng.compute_effective_speed(36.0) == 12.0  # 10 m/s clamped to 12.0
    assert math.isclose(eng.compute_effective_speed(54.0), 15.0, rel_tol=1e-6)


def test_circular_heading_wraparound():
    # Averaging 350 deg (weight 0.7) and 10 deg (weight 0.3) must wrap near 356 deg, NOT 180 deg!
    avg = circular_weighted_mean_deg(350.0, 0.7, 10.0, 0.3)
    assert avg > 345.0 or avg < 5.0
    assert angular_difference_deg(avg, 356.0) < 1.0

    eng = CorridorDecisionEngine()
    # Speed <= 5 km/h uses raw heading without blending destination bearing
    h_slow = eng.compute_effective_heading(
        12.9716, 77.5946, 350.0, 4.0, LatLonPoint(latitude=12.98, longitude=77.60)
    )
    assert math.isclose(h_slow, 350.0, abs_tol=1e-6)


def test_gps_ema_smoothing_and_jump_rejection():
    gps = GpsEmaFilter(alpha=0.35, max_jump_speed_kmh=300.0)
    lat1, lon1 = gps.update("AMB001", 12.9716, 77.5946, timestamp_epoch=1000.0)
    assert (lat1, lon1) == (12.9716, 77.5946)

    # Normal movement (~15m in 1s -> 54 km/h)
    nxt_lat, nxt_lon = destination_point(12.9716, 77.5946, 90.0, 15.0)
    s_lat, s_lon = gps.update("AMB001", nxt_lat, nxt_lon, timestamp_epoch=1001.0)
    assert math.isclose(s_lat, 0.35 * nxt_lat + 0.65 * 12.9716, abs_tol=1e-9)
    assert math.isclose(s_lon, 0.35 * nxt_lon + 0.65 * 77.5946, abs_tol=1e-9)

    # Implausible jump (> 5 km in 1 second) must be rejected
    with pytest.raises(ValueError, match="unrealistic GPS jump"):
        gps.update("AMB001", 13.05, 77.70, timestamp_epoch=1002.0)

    # Out-of-bounds latitude rejected
    with pytest.raises(ValueError):
        gps.update("AMB001", 95.0, 77.5946, timestamp_epoch=1003.0)


def test_path_prediction_six_waypoints_and_7m_valid_corridor():
    eng = CorridorDecisionEngine()
    corridor = eng.predict_corridor(
        emergency_id="AMB001",
        emergency_type=EmergencyType.AMBULANCE,
        raw_lat=12.9716,
        raw_lon=77.5946,
        heading=90.0,
        speed_kmh=54.0,  # 15 m/s -> 450m over 30s
        destination=None,
    )
    assert math.isclose(corridor.effective_speed_mps, 15.0, rel_tol=1e-3)
    assert math.isclose(corridor.prediction_distance_m, 450.0, rel_tol=1e-3)
    assert len(corridor.waypoints) == 6
    assert math.isclose(corridor.waypoints[-1].distance_m, 450.0, rel_tol=1e-3)

    ring = corridor.corridor_polygon.coordinates[0]
    assert ring[0] == ring[-1]  # Closed GeoJSON polygon
    poly = Polygon(ring)
    assert poly.is_valid
    assert poly.area > 0.0

    # Verify destination clamping when destination is closer than v_eff * 30s (e.g. 200m away)
    dest_lat, dest_lon = destination_point(12.9716, 77.5946, 90.0, 200.0)
    clamped = eng.predict_corridor(
        emergency_id="AMB002",
        emergency_type=EmergencyType.FIRE,
        raw_lat=12.9716,
        raw_lon=77.5946,
        heading=90.0,
        speed_kmh=54.0,
        destination=LatLonPoint(latitude=dest_lat, longitude=dest_lon),
    )
    assert math.isclose(clamped.prediction_distance_m, 200.0, abs_tol=1.0)


def test_obstruction_scoring_exact_formula():
    # Centerline at 100m, ETA 10s
    # S_p = 100 * (1 - 100/500) = 80.0
    # S_o = 100.0
    # S_eta = 100 * (1 - 10/45) = 77.7778
    # S_obs = round(0.35*80 + 0.45*100 + 0.20*77.7778, 2) = round(28 + 45 + 15.5556, 2) = 88.56
    scores, s_obs = CorridorDecisionEngine.compute_component_scores(
        distance_m=100.0,
        lateral_offset_m=0.0,
        eta_sec=10.0,
    )
    assert scores.proximity_score == 80.0
    assert scores.spatial_score == 100.0
    assert math.isclose(scores.eta_score, 77.78, abs_tol=0.01)
    assert math.isclose(s_obs, 88.56, abs_tol=0.02)

    # Adjacent boundary (3.5 < 5.0 <= 6.5 -> S_o = 30.0)
    scores_adj, _ = CorridorDecisionEngine.compute_component_scores(
        distance_m=150.0, lateral_offset_m=5.0, eta_sec=10.0
    )
    assert scores_adj.spatial_score == 30.0

    # Outside boundary (> 6.5 -> S_o = 0.0)
    scores_out, _ = CorridorDecisionEngine.compute_component_scores(
        distance_m=150.0, lateral_offset_m=8.0, eta_sec=60.0
    )
    assert scores_out.spatial_score == 0.0
    assert scores_out.eta_score == 0.0


def test_minimum_intervention_decisions_and_dedup():
    eng = CorridorDecisionEngine()
    origin_lat, origin_lon = 12.9716, 77.5946
    corridor = eng.predict_corridor(
        emergency_id="AMB001",
        emergency_type=EmergencyType.AMBULANCE,
        raw_lat=origin_lat,
        raw_lon=origin_lon,
        heading=90.0,
        speed_kmh=54.0,  # 15 m/s
    )

    # 1. Blocking ahead < 5s ETA -> SLOW_DOWN_AND_KEEP_CLEAR
    v1_lat, v1_lon = _place(origin_lat, origin_lon, 90.0, 50.0, 0.0)
    # 2. Slightly ahead, -1.0m left -> MOVE_LEFT_WHEN_SAFE
    v2_lat, v2_lon = _place(origin_lat, origin_lon, 90.0, 130.0, -1.0)
    # 3. Adjacent lane +4.8m -> STAY_IN_LANE
    v3_lat, v3_lon = _place(origin_lat, origin_lon, 90.0, 90.0, 4.8)
    # 4. Opposite heading (270 deg) -> NO_ALERT (placed further ahead so it doesn't block V102's left lane)
    v4_lat, v4_lon = _place(origin_lat, origin_lon, 90.0, 220.0, -4.0)
    # 5. Privacy fallback (location_sharing=False at 320m) -> GENERAL_WARNING
    v5_lat, v5_lon = _place(origin_lat, origin_lon, 90.0, 320.0, 0.0)
    # 6. Both sides blocked -> SLOW_DOWN_AND_KEEP_CLEAR
    v6_lat, v6_lon = _place(origin_lat, origin_lon, 90.0, 210.0, 0.0)
    v6_left_lat, v6_left_lon = _place(origin_lat, origin_lon, 90.0, 210.0, -3.5)
    v6_right_lat, v6_right_lon = _place(origin_lat, origin_lon, 90.0, 210.0, 3.5)

    vehicles = [
        VehicleInput("V101", v1_lat, v1_lon, 90.0, 20.0, True, ActionType.NO_ALERT),
        VehicleInput("V102", v2_lat, v2_lon, 90.0, 30.0, True, ActionType.NO_ALERT),
        VehicleInput("V103", v3_lat, v3_lon, 90.0, 40.0, True, ActionType.NO_ALERT),
        VehicleInput("V104", v4_lat, v4_lon, 270.0, 40.0, True, ActionType.NO_ALERT),
        VehicleInput("V105", v5_lat, v5_lon, 90.0, 30.0, False, ActionType.NO_ALERT),
        VehicleInput("V106", v6_lat, v6_lon, 90.0, 30.0, True, ActionType.NO_ALERT),
        VehicleInput("V106L", v6_left_lat, v6_left_lon, 90.0, 30.0, True, ActionType.NO_ALERT),
        VehicleInput("V106R", v6_right_lat, v6_right_lon, 90.0, 30.0, True, ActionType.NO_ALERT),
    ]

    evals, calc_ms = eng.evaluate_vehicles(corridor, vehicles)
    assert calc_ms >= 0.0
    by_id = {e.vehicle_id: e for e in evals}

    assert by_id["V101"].assigned_action == ActionType.SLOW_DOWN_AND_KEEP_CLEAR
    assert by_id["V101"].action_changed is True

    assert by_id["V102"].assigned_action == ActionType.MOVE_LEFT_WHEN_SAFE
    assert by_id["V102"].action_changed is True

    assert by_id["V103"].assigned_action == ActionType.STAY_IN_LANE
    assert by_id["V103"].safety_status == SafetyStatus.ADJACENT_SAFE

    assert by_id["V104"].assigned_action == ActionType.NO_ALERT
    assert by_id["V104"].obstruction_score == 0.0
    assert by_id["V104"].safety_status == SafetyStatus.OPPOSITE_DIRECTION
    assert by_id["V104"].action_changed is False

    assert by_id["V105"].assigned_action == ActionType.GENERAL_WARNING
    assert by_id["V105"].safety_status == SafetyStatus.PRIVACY_FALLBACK

    assert by_id["V106"].assigned_action == ActionType.SLOW_DOWN_AND_KEEP_CLEAR

    # Deduplication check: re-evaluating when last_dispatched_action matches must report action_changed=False
    v2_same = VehicleInput(
        "V102", v2_lat, v2_lon, 90.0, 30.0, True, ActionType.MOVE_LEFT_WHEN_SAFE
    )
    evals_2, _ = eng.evaluate_vehicles(corridor, [v2_same])
    assert evals_2[0].assigned_action == ActionType.MOVE_LEFT_WHEN_SAFE
    assert evals_2[0].action_changed is False


def test_vehicle_behind_corridor_is_not_directed_to_change_lane():
    """A vehicle behind the emergency vehicle must clear any previous advisory."""
    eng = CorridorDecisionEngine()
    lat, lon = 12.9716, 77.5946
    corridor = eng.predict_corridor(
        emergency_id="AMB001", emergency_type=EmergencyType.AMBULANCE,
        raw_lat=lat, raw_lon=lon, heading=90.0, speed_kmh=54.0,
    )
    behind_lat, behind_lon = destination_point(lat, lon, 270.0, 80.0)
    evaluations, _ = eng.evaluate_vehicles(corridor, [
        VehicleInput("BEHIND", behind_lat, behind_lon, 90.0, 30.0, True,
                     ActionType.MOVE_RIGHT_WHEN_SAFE),
    ])
    result = evaluations[0]
    assert result.longitudinal_m < 0
    assert result.assigned_action == ActionType.NO_ALERT
    assert result.obstruction_score == 0.0
    assert result.action_changed is True

def test_destination_shortens_prediction_and_beyond_endpoint_never_directs_lane_change():
    from app.models import LatLonPoint
    eng = CorridorDecisionEngine()
    lat, lon = 12.9716, 77.5946
    dest_lat, dest_lon = destination_point(lat, lon, 90, 80)
    corridor = eng.predict_corridor(emergency_id="DEST", emergency_type=EmergencyType.AMBULANCE,
        raw_lat=lat, raw_lon=lon, heading=90, speed_kmh=54,
        destination=LatLonPoint(latitude=dest_lat,longitude=dest_lon))
    assert corridor.prediction_distance_m == pytest.approx(80,abs=0.5)
    beyond_lat,beyond_lon=destination_point(lat,lon,90,150)
    evaluations,_=eng.evaluate_vehicles(corridor,[VehicleInput("BEYOND",beyond_lat,beyond_lon,90,25,True,ActionType.MOVE_LEFT_WHEN_SAFE)])
    evaluation=evaluations[0]
    assert evaluation.longitudinal_m > corridor.prediction_distance_m
    assert evaluation.assigned_action == ActionType.GENERAL_WARNING
    assert evaluation.safety_status.value == "BEYOND_PREDICTION"
    assert evaluation.obstruction_score == 0

def test_at_destination_degenerate_path_never_invents_directional_advisory():
    from app.models import LatLonPoint
    eng = CorridorDecisionEngine()
    lat,lon=12.9716,77.5946
    corridor=eng.predict_corridor(emergency_id="ARRIVAL",emergency_type=EmergencyType.AMBULANCE,
        raw_lat=lat,raw_lon=lon,heading=90,speed_kmh=0,destination=LatLonPoint(latitude=lat,longitude=lon))
    assert corridor.prediction_distance_m == 0
    ahead_lat,ahead_lon=destination_point(lat,lon,90,100)
    behind_lat,behind_lon=destination_point(lat,lon,270,100)
    results,_=eng.evaluate_vehicles(corridor,[
        VehicleInput("AHEAD",ahead_lat,ahead_lon,90,25,True,ActionType.NO_ALERT),
        VehicleInput("BEHIND",behind_lat,behind_lon,90,25,True,ActionType.NO_ALERT),
    ])
    assert results[0].assigned_action == ActionType.GENERAL_WARNING
    assert results[1].assigned_action == ActionType.NO_ALERT
    assert results[1].longitudinal_m < 0
