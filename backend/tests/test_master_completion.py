"""Tests for ELMS Master Completion upgrades across safety, routing, facilities, auth, and analytics."""

from __future__ import annotations

from datetime import datetime, timezone

import pytest
from fastapi.testclient import TestClient

from app.config import get_settings
from app.engine import CorridorDecisionEngine, VehicleInput
from app.main import app
from app.models import ActionType, AlgorithmVersion, EmergencyType, SafetyStatus
from app.routing import RoadRoutingService
from app.utils.geo_utils import destination_point


def test_perpendicular_filter_and_strict_safety_gate(monkeypatch):
    """Perpendicular traffic outside 7m is filtered; crossing inside 7m is preserved; degraded geodesic blocks directional moves."""
    eng = CorridorDecisionEngine()
    o_lat, o_lon = 12.9716, 77.5946
    corridor = eng.predict_corridor(
        emergency_id="POL001",
        emergency_type=EmergencyType.POLICE,
        raw_lat=o_lat,
        raw_lon=o_lon,
        heading=90.0,
        speed_kmh=54.0,
        use_ema=False,
        algorithm_version=AlgorithmVersion.ROAD_AWARE_V2.value,
        route_points=None,  # Forces DEGRADED_GEODESIC
    )
    assert corridor.routing_confidence == "DEGRADED_GEODESIC"

    # Cross-street perpendicular car 120m ahead and 5.0m north (outside 3.5m centerline corridor)
    perp_lat, perp_lon = destination_point(*destination_point(o_lat, o_lon, 90.0, 120.0), 0.0, 5.0)
    # Vehicle directly inside 7m corridor even with verified geometry flags
    in_lat, in_lon = destination_point(*destination_point(o_lat, o_lon, 90.0, 130.0), 0.0, 1.0)

    evals, calc_ms = eng.evaluate_vehicles(
        corridor,
        [
            VehicleInput("PERP_SIDE", perp_lat, perp_lon, 0.0, 35.0, True, ActionType.NO_ALERT),
            VehicleInput(
                "V_DEGRADED",
                in_lat,
                in_lon,
                90.0,
                30.0,
                True,
                ActionType.NO_ALERT,
                gps_accuracy_m=3.0,
                road_geometry_verified=True,
                has_curb_or_median_data=True,
            ),
        ],
    )
    by_id = {e.vehicle_id: e for e in evals}
    assert by_id["PERP_SIDE"].assigned_action == ActionType.NO_ALERT
    assert by_id["PERP_SIDE"].safety_status == SafetyStatus.PERPENDICULAR_ROAD
    assert by_id["V_DEGRADED"].assigned_action == ActionType.GENERAL_WARNING
    assert by_id["V_DEGRADED"].safety_status == SafetyStatus.DEGRADED_ROUTING
    assert calc_ms < 50.0


def test_n5000_engine_scale_latency_and_accuracy():
    """Verify optimized ENU precomputation scales cleanly to N=5000 synthetic vehicles."""
    eng = CorridorDecisionEngine()
    o_lat, o_lon = 12.9716, 77.5946
    corridor = eng.predict_corridor(
        emergency_id="AMB5K",
        emergency_type=EmergencyType.AMBULANCE,
        raw_lat=o_lat,
        raw_lon=o_lon,
        heading=90.0,
        speed_kmh=54.0,
        use_ema=False,
    )
    vehicles = [
        VehicleInput(
            vehicle_id=f"V{i:05d}",
            latitude=o_lat + (i % 50) * 0.0001,
            longitude=o_lon + (i * 0.00001),
            heading=90.0,
            speed_kmh=30.0,
            location_sharing=True,
        )
        for i in range(5000)
    ]
    evals, calc_ms = eng.evaluate_vehicles(corridor, vehicles)
    assert len(evals) == 5000
    assert calc_ms < 500.0


@pytest.mark.asyncio
async def test_police_dispatch_facilities_auth_revoke_overlap_and_analytics(isolated_db, monkeypatch):
    with TestClient(app) as client:
        # 1. Offline facility search & nearby lookup
        near_hosp = client.get(
            "/api/facilities/nearby",
            params={"latitude": 12.9716, "longitude": 77.5946, "facility_type": "HOSPITAL", "limit": 3},
        )
        assert near_hosp.status_code == 200
        hdata = near_hosp.json()
        assert hdata["offline_cached"] is True
        assert hdata["count"] == 3
        assert hdata["facilities"][0]["capabilities_verified"] is False

        search_pol = client.get(
            "/api/facilities/search",
            params={"q": "Cubbon", "facility_type": "POLICE_STATION"},
        )
        assert search_pol.status_code == 200
        assert search_pol.json()["count"] >= 1

        # 2. Auth inspect & token revocation
        monkeypatch.setattr(get_settings(), "AUTH_REQUIRED", True)
        sess = client.post("/api/auth/session", json={"subject_id": "POL001", "role": "emergency"}).json()
        headers = {"Authorization": f"Bearer {sess['access_token']}"}
        me = client.get("/api/auth/me", headers=headers)
        assert me.status_code == 200
        assert me.json()["claims"]["sub"] == "POL001"

        rev = client.post("/api/auth/revoke", headers=headers)
        assert rev.status_code == 200
        assert rev.json()["revoked"] is True

        # Revoked token rejected
        me_after = client.get("/api/auth/me", headers=headers)
        assert me_after.status_code == 401

        # Issue fresh emergency + authority sessions
        emg_sess = client.post("/api/auth/session", json={"subject_id": "POL001", "role": "emergency"}).json()
        emg_headers = {"Authorization": f"Bearer {emg_sess['access_token']}"}
        auth_sess = client.post("/api/auth/session", json={"subject_id": "ADMIN1", "role": "authority"}).json()
        auth_headers = {"Authorization": f"Bearer {auth_sess['access_token']}"}

        # 3. Unit authorization check + POLICE start
        client.post(
            "/api/admin/emergency-vehicles",
            headers=auth_headers,
            json={"vehicle_id": "REVOKED01", "dispatch_type": "POLICE", "authorized": False},
        )
        rev_sess = client.post("/api/auth/session", json={"subject_id": "REVOKED01", "role": "emergency"}).json()
        r_denied = client.post(
            "/api/emergency/start",
            headers={"Authorization": f"Bearer {rev_sess['access_token']}"},
            json={
                "emergency_id": "REVOKED01",
                "emergency_type": "POLICE",
                "latitude": 12.9716,
                "longitude": 77.5946,
                "heading": 90.0,
                "speed_kmh": 54.0,
            },
        )
        assert r_denied.status_code == 403

        r_pol = client.post(
            "/api/emergency/start",
            headers=emg_headers,
            json={
                "emergency_id": "POL001",
                "emergency_type": "POLICE",
                "latitude": 12.9716,
                "longitude": 77.5946,
                "heading": 90.0,
                "speed_kmh": 54.0,
            },
        )
        assert r_pol.status_code == 200
        assert r_pol.json()["emergency_type"] == "POLICE"

        # Overlapping concurrent ambulance on same corridor detects corridor polygon intersection
        amb_sess = client.post("/api/auth/session", json={"subject_id": "AMB777", "role": "emergency"}).json()
        r_amb = client.post(
            "/api/emergency/start",
            headers={"Authorization": f"Bearer {amb_sess['access_token']}"},
            json={
                "emergency_id": "AMB777",
                "emergency_type": "AMBULANCE",
                "latitude": 12.9716,
                "longitude": 77.5950,
                "heading": 90.0,
                "speed_kmh": 54.0,
            },
        )
        assert r_amb.status_code == 200
        assert "POL001" in r_amb.json()["summary"].get("overlapping_emergencies", [])

        # 4. Route deviation detection
        dev_res = client.post(
            "/api/emergency/reroute-check",
            headers=emg_headers,
            json={
                "latitude": 12.9740,
                "longitude": 77.5960,
                "destination_latitude": 12.9800,
                "destination_longitude": 77.6100,
                "route_points": [
                    {"latitude": 12.9716, "longitude": 77.5946},
                    {"latitude": 12.9716, "longitude": 77.6100},
                ],
            },
        )
        assert dev_res.status_code == 200
        assert dev_res.json()["deviated"] is True
        assert dev_res.json()["rerouted"] is True

        # 5. Admin analytics verification
        ana = client.get("/api/admin/analytics", headers=auth_headers, params={"range_window": "daily"})
        assert ana.status_code == 200
        adata = ana.json()
        assert adata["missions_total"] >= 2
        assert adata["missions_by_dispatch"]["POLICE"] >= 1
