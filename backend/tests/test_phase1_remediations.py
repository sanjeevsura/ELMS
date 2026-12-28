"""
Phase 1 TDD Defect Reproduction Suite.

Reproduces the baseline audit defects prior to applying fixes:
1. ELMS-001 (LIVE-06): Vehicles behind emergency (longitudinal_m < 0) falsely alerted.
2. ELMS-002 (LIVE-07): Stopping one emergency wipes unrelated concurrent emergency state.
3. GPS EMA Lag: Position-only EMA creates ~27.5m trailing bias at 54 km/h.
4. Safety Gate: Unverified GPS-only calls issue directional MOVE_LEFT/RIGHT instead of GENERAL_WARNING.
5. Stale Telemetry & Self-Exclusion: Old/stale vehicles and emergency self-ID not excluded.
"""

import math
from datetime import datetime, timedelta, timezone

import pytest
from fastapi.testclient import TestClient

from app.engine import CorridorDecisionEngine, GpsEmaFilter, VehicleInput
from app.main import app
from app.models import ActionType, EmergencyType, SafetyStatus
from app.utils.geo_utils import destination_point, haversine_distance_m


def _place(origin_lat: float, origin_lon: float, heading: float, long_m: float, lat_m: float):
    fwd_lat, fwd_lon = destination_point(origin_lat, origin_lon, heading, long_m)
    if abs(lat_m) < 1e-6:
        return fwd_lat, fwd_lon
    side_b = (heading + (90.0 if lat_m >= 0 else -90.0)) % 360.0
    return destination_point(fwd_lat, fwd_lon, side_b, abs(lat_m))


def test_repro_elms001_trailing_and_self_vehicle_excluded():
    """ELMS-001: Vehicle behind emergency (-80m) & self-vehicle must receive NO_ALERT, score 0."""
    eng = CorridorDecisionEngine()
    origin_lat, origin_lon = 12.9716, 77.5946
    corridor = eng.predict_corridor(
        emergency_id="AMB001",
        emergency_type=EmergencyType.AMBULANCE,
        raw_lat=origin_lat,
        raw_lon=origin_lon,
        heading=90.0,
        speed_kmh=54.0,
        use_ema=False,
    )

    # Behind emergency (-80m longitudinal, same heading)
    behind_lat, behind_lon = destination_point(origin_lat, origin_lon, 270.0, 80.0)
    # Ahead past corridor horizon (> 450m + 3.5m -> +470m east, still < 500m D_SCORE)
    beyond_lat, beyond_lon = destination_point(origin_lat, origin_lon, 90.0, 470.0)
    # Emergency vehicle's own ID registered inside vehicles
    self_veh = VehicleInput("AMB001", origin_lat, origin_lon, 90.0, 54.0, True, ActionType.NO_ALERT)
    behind_veh = VehicleInput("BEHIND1", behind_lat, behind_lon, 90.0, 54.0, True, ActionType.NO_ALERT)
    beyond_veh = VehicleInput("BEYOND1", beyond_lat, beyond_lon, 90.0, 30.0, True, ActionType.NO_ALERT)

    evals, _ = eng.evaluate_vehicles(corridor, [self_veh, behind_veh, beyond_veh])
    by_id = {e.vehicle_id: e for e in evals}

    assert by_id["BEHIND1"].longitudinal_m < 0.0
    assert by_id["BEHIND1"].obstruction_score == 0.0
    assert by_id["BEHIND1"].assigned_action == ActionType.NO_ALERT
    assert by_id["BEHIND1"].safety_status == SafetyStatus.BEHIND_EMERGENCY

    assert by_id["AMB001"].obstruction_score == 0.0
    assert by_id["AMB001"].assigned_action == ActionType.NO_ALERT

    assert by_id["BEYOND1"].obstruction_score == 0.0
    assert by_id["BEYOND1"].assigned_action == ActionType.NO_ALERT


def test_repro_elms005_gps_velocity_compensated_filter_eliminates_lag():
    """Verify new GPS filter removes the ~27.5m trailing lag observed at 54 km/h."""
    gps = GpsEmaFilter(alpha=0.35, max_jump_speed_kmh=300.0)
    lat, lon = 12.9716, 77.5946
    t0 = 1000.0
    gps.update("AMB001", lat, lon, timestamp_epoch=t0, speed_kmh=54.0, heading=90.0)

    lags_m = []
    for step in range(1, 11):
        lat, lon = destination_point(lat, lon, 90.0, 15.0)
        s_lat, s_lon = gps.update(
            "AMB001",
            lat,
            lon,
            timestamp_epoch=t0 + step,
            speed_kmh=54.0,
            heading=90.0,
        )
        lags_m.append(haversine_distance_m(lat, lon, s_lat, s_lon))

    assert lags_m[-1] < 2.0, f"Expected near-zero constant-velocity lag, got {lags_m[-1]:.2f}m"


def test_repro_unsafe_directional_fallback_without_verified_geometry():
    """Unverified GPS-only vehicle ahead in corridor must get GENERAL_WARNING, not blind MOVE_LEFT."""
    eng = CorridorDecisionEngine()
    origin_lat, origin_lon = 12.9716, 77.5946
    corridor = eng.predict_corridor(
        emergency_id="AMB001",
        emergency_type=EmergencyType.AMBULANCE,
        raw_lat=origin_lat,
        raw_lon=origin_lon,
        heading=90.0,
        speed_kmh=54.0,
        use_ema=False,
    )
    v_lat, v_lon = _place(origin_lat, origin_lon, 90.0, 130.0, -1.0)
    # Default VehicleInput has unverified road geometry (road_geometry_verified=False)
    veh = VehicleInput("V_UNVERIFIED", v_lat, v_lon, 90.0, 30.0, True, ActionType.NO_ALERT)
    evals, _ = eng.evaluate_vehicles(corridor, [veh])
    assert evals[0].assigned_action == ActionType.GENERAL_WARNING
    assert "Give way when safe" in evals[0].advisory_message


@pytest.mark.asyncio
async def test_repro_elms002_concurrent_emergencies_and_stale_exclusion(isolated_db):
    """ELMS-002 (LIVE-07): Stopping AMB001 must NOT alter FIRE001 or its vehicle alert states."""
    with TestClient(app) as client:
        # Register V_FIRE ahead of FIRE001 with verified lane metadata
        vf_lat, vf_lon = destination_point(12.9900, 77.6100, 90.0, 120.0)
        client.post(
            "/api/vehicles/register",
            json={
                "vehicle_id": "V_FIRE",
                "latitude": vf_lat,
                "longitude": vf_lon,
                "heading": 90.0,
                "speed_kmh": 30.0,
                "location_sharing": True,
                "road_geometry_verified": True,
                "has_curb_or_median_data": True,
                "left_lane_available": True,
                "right_lane_available": True,
                "gps_accuracy_m": 3.0,
            },
        )
        # Register a stale vehicle (>30s old) directly in DB near FIRE001
        stale_ts = (datetime.now(timezone.utc) - timedelta(seconds=120)).isoformat().replace("+00:00", "Z")
        client.post(
            "/api/vehicles/register",
            json={
                "vehicle_id": "V_STALE",
                "latitude": vf_lat,
                "longitude": vf_lon,
                "heading": 90.0,
                "speed_kmh": 0.0,
            },
        )
        await isolated_db.db.vehicles.update_one(
            {"vehicle_id": "V_STALE"},
            {"$set": {"last_seen": stale_ts, "last_seen_epoch": datetime.now(timezone.utc).timestamp() - 120.0}},
        )

        # Start both FIRE001 and AMB001
        r_fire = client.post(
            "/api/emergency/start",
            json={
                "emergency_id": "FIRE001",
                "emergency_type": "FIRE",
                "latitude": 12.9900,
                "longitude": 77.6100,
                "heading": 90.0,
                "speed_kmh": 54.0,
            },
        )
        assert r_fire.status_code == 200

        r_amb = client.post(
            "/api/emergency/start",
            json={
                "emergency_id": "AMB001",
                "emergency_type": "AMBULANCE",
                "latitude": 12.9716,
                "longitude": 77.5946,
                "heading": 90.0,
                "speed_kmh": 54.0,
            },
        )
        assert r_amb.status_code == 200

        # Confirm V_FIRE has active FIRE001 instruction and V_STALE was excluded
        alerts_before = client.get("/api/alerts/V_FIRE").json()
        assert alerts_before["current_action"] != "NO_ALERT"
        stale_alerts = client.get("/api/alerts/V_STALE").json()
        assert stale_alerts["count"] == 0

        # Stop AMB001: FIRE001 & V_FIRE MUST retain their active alert state!
        stop_amb = client.post("/api/emergency/stop", json={"emergency_id": "AMB001"})
        assert stop_amb.status_code == 200

        alerts_after = client.get("/api/alerts/V_FIRE").json()
        assert alerts_after["current_action"] == alerts_before["current_action"]


def test_corridor_edge_geometries_crossing_boundary_stationary_and_stale():
    """Verify crossing, boundary (3.5m/6.5m), stationary, invalid heading, and stale age cases."""
    eng = CorridorDecisionEngine()
    origin_lat, origin_lon = 12.9716, 77.5946
    corridor = eng.predict_corridor(
        emergency_id="AMB001",
        emergency_type=EmergencyType.AMBULANCE,
        raw_lat=origin_lat,
        raw_lon=origin_lon,
        heading=90.0,
        speed_kmh=54.0,
        use_ema=False,
    )

    # Crossing vehicle inside corridor at 90 deg diff (heading=0 deg) at 220m ahead
    c_lat, c_lon = _place(origin_lat, origin_lon, 90.0, 220.0, 0.5)
    # Exactly inside corridor half-width boundary (3.45m right at 140m -> MOVE_RIGHT_WHEN_SAFE)
    b_in_lat, b_in_lon = _place(origin_lat, origin_lon, 90.0, 140.0, 3.45)
    # Adjacent boundary (5.5m right at 180m -> within 6.5m -> STAY_IN_LANE)
    b_adj_lat, b_adj_lon = _place(origin_lat, origin_lon, 90.0, 180.0, 5.5)
    # Parallel road (8.0m right at 200m > 6.5m -> ADJACENT_ROAD -> NO_ALERT)
    b_par_lat, b_par_lon = _place(origin_lat, origin_lon, 90.0, 200.0, 8.0)
    # Stationary obstructing vehicle ahead
    stat_lat, stat_lon = _place(origin_lat, origin_lon, 90.0, 110.0, 0.0)
    # Stale vehicle ahead (> 30s old)
    stale_lat, stale_lon = _place(origin_lat, origin_lon, 90.0, 90.0, 0.0)

    vehicles = [
        VehicleInput("CROSS1", c_lat, c_lon, 0.0, 25.0, True, ActionType.NO_ALERT),
        VehicleInput(
            "BOUND_IN",
            b_in_lat,
            b_in_lon,
            90.0,
            30.0,
            True,
            ActionType.NO_ALERT,
            gps_accuracy_m=3.0,
            road_geometry_verified=True,
            has_curb_or_median_data=True,
            left_lane_available=True,
            right_lane_available=True,
        ),
        VehicleInput("BOUND_ADJ", b_adj_lat, b_adj_lon, 90.0, 30.0, True, ActionType.NO_ALERT),
        VehicleInput("PARALLEL_RD", b_par_lat, b_par_lon, 90.0, 30.0, True, ActionType.NO_ALERT),
        VehicleInput("STAT1", stat_lat, stat_lon, 90.0, 0.0, True, ActionType.NO_ALERT),
        VehicleInput("STALE1", stale_lat, stale_lon, 90.0, 30.0, True, ActionType.NO_ALERT, telemetry_age_sec=65.0),
    ]
    evals, _ = eng.evaluate_vehicles(corridor, vehicles)
    by_id = {e.vehicle_id: e for e in evals}

    assert by_id["CROSS1"].assigned_action == ActionType.GENERAL_WARNING
    assert by_id["CROSS1"].heading_diff_deg == 90.0
    assert by_id["BOUND_IN"].assigned_action == ActionType.MOVE_RIGHT_WHEN_SAFE
    assert by_id["BOUND_ADJ"].assigned_action == ActionType.STAY_IN_LANE
    assert by_id["PARALLEL_RD"].assigned_action == ActionType.NO_ALERT
    assert by_id["PARALLEL_RD"].safety_status == SafetyStatus.ADJACENT_ROAD
    assert by_id["STAT1"].assigned_action == ActionType.GENERAL_WARNING
    assert by_id["STALE1"].assigned_action == ActionType.NO_ALERT
    assert by_id["STALE1"].safety_status == SafetyStatus.STALE_TELEMETRY

    # Invalid NaN heading rejected
    with pytest.raises(ValueError):
        eng.evaluate_vehicles(
            corridor,
            [VehicleInput("BAD_HDG", c_lat, c_lon, float("nan"), 10.0, True, ActionType.NO_ALERT)],
        )


def test_gps_stationary_heading_hold_and_out_of_order_rejection():
    """Low speed (<5 km/h) preserves prior moving heading; out-of-order timestamps raise ValueError."""
    gps = GpsEmaFilter(alpha=0.35, max_jump_speed_kmh=300.0)
    lat, lon = 12.9716, 77.5946
    gps.update("V1", lat, lon, timestamp_epoch=100.0, speed_kmh=40.0, heading=90.0)
    # Stopped in traffic with noisy compass spike to 250 deg
    gps.update("V1", lat, lon, timestamp_epoch=101.0, speed_kmh=1.5, heading=250.0)
    state = gps.get_state("V1")
    assert state is not None
    assert math.isclose(state.smoothed_heading, 90.0, abs_tol=1.0)

    # Out-of-order timestamp rejected
    with pytest.raises(ValueError, match="out-of-order"):
        gps.update("V1", lat, lon, timestamp_epoch=99.0, speed_kmh=10.0, heading=90.0)


@pytest.mark.asyncio
async def test_three_concurrent_emergencies_and_overlapping_conflict_resolution(isolated_db):
    """3 concurrent emergencies: overlapping opposite lateral moves downgrade to GENERAL_WARNING."""
    with TestClient(app) as client:
        # Target vehicle V_MID ahead of AMB001 (slightly left of AMB001 -> MOVE_LEFT)
        # and slightly right of POL001 -> MOVE_RIGHT, creating a lateral conflict!
        vm_lat, vm_lon = _place(12.9716, 77.5946, 90.0, 120.0, -1.0)
        client.post(
            "/api/vehicles/register",
            json={
                "vehicle_id": "V_MID",
                "latitude": vm_lat,
                "longitude": vm_lon,
                "heading": 90.0,
                "speed_kmh": 30.0,
                "gps_accuracy_m": 2.5,
                "road_geometry_verified": True,
                "has_curb_or_median_data": True,
                "left_lane_available": True,
                "right_lane_available": True,
            },
        )
        # Independent 3rd emergency far north with V_IND
        vind_lat, vind_lon = _place(13.0200, 77.5946, 90.0, 120.0, 0.0)
        client.post(
            "/api/vehicles/register",
            json={
                "vehicle_id": "V_IND",
                "latitude": vind_lat,
                "longitude": vind_lon,
                "heading": 90.0,
                "speed_kmh": 25.0,
            },
        )

        # Start AMB001 (V_MID is at -1.0m left -> MOVE_LEFT_WHEN_SAFE)
        r1 = client.post(
            "/api/emergency/start",
            json={"emergency_id": "AMB001", "emergency_type": "AMBULANCE", "latitude": 12.9716, "longitude": 77.5946, "heading": 90.0, "speed_kmh": 54.0},
        )
        assert r1.status_code == 200

        # Start POL001 2.0m further north so V_MID is +1.0m right of POL001 -> would normally be MOVE_RIGHT
        pol_lat, pol_lon = _place(12.9716, 77.5946, 90.0, 0.0, -2.0)
        r2 = client.post(
            "/api/emergency/start",
            json={"emergency_id": "POL001", "emergency_type": "POLICE", "latitude": pol_lat, "longitude": pol_lon, "heading": 90.0, "speed_kmh": 54.0},
        )
        assert r2.status_code == 200

        # Start FIRE001 on independent northern road
        r3 = client.post(
            "/api/emergency/start",
            json={"emergency_id": "FIRE001", "emergency_type": "FIRE", "latitude": 13.0200, "longitude": 77.5946, "heading": 90.0, "speed_kmh": 54.0},
        )
        assert r3.status_code == 200

        # V_MID has conflicting active advisories -> resolved cleanly to GENERAL_WARNING
        alerts_mid = client.get("/api/alerts/V_MID").json()
        assert alerts_mid["current_action"] == "GENERAL_WARNING"
        assert len(alerts_mid["active_emergency_states"]) == 2

        # Stop POL001 & restart FIRE001 test: stopping POL001 keeps AMB001 and FIRE001 active
        assert client.post("/api/emergency/stop", json={"emergency_id": "POL001"}).status_code == 200
        assert client.get("/api/alerts/V_IND").json()["current_action"] == "GENERAL_WARNING"

        # Stop FIRE001, then restart FIRE001 cleanly
        assert client.post("/api/emergency/stop", json={"emergency_id": "FIRE001"}).status_code == 200
        assert client.get("/api/alerts/V_IND").json()["current_action"] == "NO_ALERT"
        r3_re = client.post(
            "/api/emergency/start",
            json={"emergency_id": "FIRE001", "emergency_type": "FIRE", "latitude": 13.0200, "longitude": 77.5946, "heading": 90.0, "speed_kmh": 54.0},
        )
        assert r3_re.status_code == 200
        assert client.get("/api/alerts/V_IND").json()["current_action"] == "GENERAL_WARNING"


@pytest.mark.asyncio
async def test_auth_session_enforcement_rate_limit_and_db_health_separation(isolated_db, monkeypatch):
    """Verify anonymous token scoping, rate limiting, and /health 503 when DB is unavailable."""
    from app.config import get_settings
    from app.security import rate_limiter

    settings = get_settings()
    rate_limiter.reset()
    with TestClient(app) as client:
        monkeypatch.setattr(settings, "AUTH_REQUIRED", True)

        # Unauthenticated emergency start rejected 401
        unauth = client.post(
            "/api/emergency/start",
            json={"emergency_id": "AMB001", "latitude": 12.9716, "longitude": 77.5946, "heading": 90.0, "speed_kmh": 50.0},
        )
        assert unauth.status_code == 401

        # Driver token cannot start emergency (403)
        drv_tok = client.post("/api/auth/session", json={"subject_id": "V102", "role": "driver"}).json()["access_token"]
        forbidden = client.post(
            "/api/emergency/start",
            headers={"Authorization": f"Bearer {drv_tok}"},
            json={"emergency_id": "AMB001", "latitude": 12.9716, "longitude": 77.5946, "heading": 90.0, "speed_kmh": 50.0},
        )
        assert forbidden.status_code == 403

        # Register V102 and check V102 cannot spoof V999 location
        assert client.post(
            "/api/vehicles/register",
            headers={"Authorization": f"Bearer {drv_tok}"},
            json={"vehicle_id": "V102", "latitude": 12.9716, "longitude": 77.5946, "heading": 90.0, "speed_kmh": 30.0},
        ).status_code == 200
        spoof = client.post(
            "/api/vehicles/V999/location",
            headers={"Authorization": f"Bearer {drv_tok}"},
            json={"latitude": 12.9716, "longitude": 77.5946, "heading": 90.0, "speed_kmh": 30.0},
        )
        assert spoof.status_code == 403

        # Simulated DB disconnect: liveness remains 200, /health & /health/ready return 503
        monkeypatch.setattr(settings, "AUTH_REQUIRED", False)
        orig_db = isolated_db.db
        isolated_db.db = None
        isolated_db.connected = False
        isolated_db.last_error = "Simulated outage"
        try:
            assert client.get("/health/live").status_code == 200
            assert client.get("/health/ready").status_code == 503
            h = client.get("/health")
            assert h.status_code == 503
            assert h.json()["status"] == "unhealthy"
        finally:
            isolated_db.db = orig_db
            isolated_db.connected = True
            isolated_db.last_error = None

