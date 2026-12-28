"""Generation 1+ backend tests: severity, receipts, expiry, consent, routing, admin, and research."""

from datetime import datetime, timedelta, timezone

import pytest
from fastapi.testclient import TestClient

from app.engine import CorridorDecisionEngine, VehicleInput
from app.main import app
from app.models import ActionType, AlertSeverity, AlgorithmVersion, EmergencyType
from app.utils.geo_utils import destination_point


def test_road_aware_v2_and_uncertainty_aware_v3_corridors():
    eng = CorridorDecisionEngine()
    origin_lat, origin_lon = 12.9716, 77.5946
    curved_pts = [
        destination_point(origin_lat, origin_lon, 90.0 + i * 6.0, i * 90.0)
        for i in range(1, 7)
    ]

    v2 = eng.predict_corridor(
        emergency_id="AMB_V2",
        emergency_type=EmergencyType.AMBULANCE,
        raw_lat=origin_lat,
        raw_lon=origin_lon,
        heading=90.0,
        speed_kmh=54.0,
        use_ema=False,
        algorithm_version=AlgorithmVersion.ROAD_AWARE_V2.value,
        route_points=curved_pts,
        route_provider="synthetic_osrm",
    )
    assert v2.road_matched is True
    assert len(v2.waypoints) == 6
    assert v2.algorithm_version == "road_aware_v2"

    v3 = eng.predict_corridor(
        emergency_id="AMB_V3",
        emergency_type=EmergencyType.AMBULANCE,
        raw_lat=origin_lat,
        raw_lon=origin_lon,
        heading=90.0,
        speed_kmh=54.0,
        use_ema=False,
        algorithm_version=AlgorithmVersion.UNCERTAINTY_AWARE_V3.value,
        gps_accuracy_m=8.0,
    )
    assert v3.algorithm_version == "uncertainty_aware_v3"
    assert v3.gps_uncertainty_m == 8.0
    assert len(v3.corridor_polygon.coordinates[0]) >= 4


def test_bisect_adjacent_scaling_n1000_fast():
    eng = CorridorDecisionEngine()
    origin_lat, origin_lon = 12.9716, 77.5946
    corridor = eng.predict_corridor(
        emergency_id="AMB_SCALE",
        emergency_type=EmergencyType.AMBULANCE,
        raw_lat=origin_lat,
        raw_lon=origin_lon,
        heading=90.0,
        speed_kmh=54.0,
        use_ema=False,
    )
    vehicles = []
    for i in range(1000):
        lat, lon = destination_point(origin_lat, origin_lon, 90.0, 20.0 + i * 0.8)
        vehicles.append(
            VehicleInput(
                vehicle_id=f"V{i:04d}",
                latitude=lat,
                longitude=lon,
                heading=90.0,
                speed_kmh=30.0,
                location_sharing=True,
                gps_accuracy_m=3.0,
                road_geometry_verified=True,
                has_curb_or_median_data=True,
            )
        )
    evals, calc_ms = eng.evaluate_vehicles(corridor, vehicles)
    assert len(evals) == 1000
    assert calc_ms < 150.0, f"Expected fast O(N log N) evaluation, got {calc_ms}ms"


@pytest.mark.asyncio
async def test_receipts_expiry_consent_mission_report_and_snapshot_sync(isolated_db):
    with TestClient(app) as client:
        v_lat, v_lon = destination_point(12.9716, 77.5946, 90.0, 120.0)
        client.post(
            "/api/vehicles/register",
            json={
                "vehicle_id": "V102",
                "fcm_token": "secret-fcm-token-123",
                "latitude": v_lat,
                "longitude": v_lon,
                "heading": 90.0,
                "speed_kmh": 30.0,
                "gps_accuracy_m": 3.0,
                "road_geometry_verified": True,
                "has_curb_or_median_data": True,
            },
        )
        client.post(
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

        # Snapshot sync sent immediately on driver WS connect
        with client.websocket_connect("/ws/driver/V102") as ws:
            ack = ws.receive_json()
            assert ack["event"] == "CONNECTION_ACK"
            snap = ws.receive_json()
            assert snap["event"] == "SNAPSHOT_SYNC"
            assert snap["payload"]["current_action"] != "NO_ALERT"
            assert snap["payload"]["current_severity"] in {
                AlertSeverity.URGENT.value,
                AlertSeverity.CRITICAL.value,
                AlertSeverity.WARNING.value,
            }

        # Confirm device receipt & UI display
        alerts_res = client.get("/api/alerts/V102").json()
        alert_id = alerts_res["active_alert"]["alert_id"]
        rcpt = client.post(
            "/api/alerts/V102/receipt",
            json={"alert_id": alert_id, "status": "DISPLAYED", "channel": "ws"},
        )
        assert rcpt.status_code == 200
        assert rcpt.json()["delivery_status"] == "DISPLAYED"

        # Active missions & completion report
        active = client.get("/api/emergency/active").json()
        assert active["count"] == 1

        report = client.get("/api/emergency/AMB001/report").json()
        assert report["confirmed_device_receipts"] == 1
        assert report["displayed_count"] == 1

        # Admin overview & token redaction check
        vehicles_admin = client.get("/api/admin/vehicles").json()
        assert vehicles_admin["count"] == 1
        assert "fcm_token" not in vehicles_admin["vehicles"][0]
        assert "device_token" not in vehicles_admin["vehicles"][0]

        # Emergency vehicle enrollment
        enroll = client.post(
            "/api/admin/emergency-vehicles",
            json={"vehicle_id": "AMB001", "dispatch_type": "AMBULANCE", "authorized": True},
        )
        assert enroll.status_code == 200

        # Expiry test: force expires_at into past -> alert no longer returned as active
        past_iso = (datetime.now(timezone.utc) - timedelta(seconds=10)).isoformat().replace("+00:00", "Z")
        await isolated_db.db.vehicle_emergency_states.update_one(
            {"emergency_id": "AMB001", "vehicle_id": "V102"},
            {"$set": {"expires_at": past_iso}},
        )
        expired_check = client.get("/api/alerts/V102").json()
        assert expired_check["current_action"] == "NO_ALERT"

        # Consent withdrawal deletes vehicle cleanly
        consent = client.post(
            "/api/vehicles/V102/consent",
            json={"location_sharing": False, "withdraw_completely": True},
        )
        assert consent.status_code == 200
        assert consent.json()["status"] == "withdrawn"
        assert await isolated_db.db.vehicles.find_one({"vehicle_id": "V102"}) is None


@pytest.mark.asyncio
async def test_route_preview_and_research_endpoints(isolated_db):
    with TestClient(app) as client:
        preview = client.post(
            "/api/emergency/route-preview",
            json={
                "origin_latitude": 12.9716,
                "origin_longitude": 77.5946,
                "destination_latitude": 12.9760,
                "destination_longitude": 77.6050,
                "use_road_routing": False,
            },
        )
        assert preview.status_code == 200
        assert preview.json()["road_matched"] is False
        assert len(preview.json()["route_points"]) >= 2

        scenarios = client.get("/api/research/scenarios").json()
        assert scenarios["count"] == 18

        run = client.post(
            "/api/research/run-scenario",
            json={
                "scenario_id": "behind_emergency",
                "algorithm_version": "baseline_v1",
                "seed": 42,
                "vehicle_count": 20,
                "ticks": 3,
            },
        )
        assert run.status_code == 200
        rdata = run.json()
        assert rdata["simulation_only"] is True
        assert rdata["classification"]["fp"] == 0
        assert rdata["classification"]["precision"] == 1.0

        bench = client.post(
            "/api/research/benchmark",
            json={
                "vehicle_counts": [10, 50],
                "seed": 42,
                "ticks_per_scale": 2,
                "algorithms": ["radius_baseline", "baseline_v1"],
            },
        )
        assert bench.status_code == 200
        bdata = bench.json()
        assert len(bdata["results"]) == 4

        ctrl_html = client.get("/control/")
        assert ctrl_html.status_code == 200
        assert "ELMS CONTROL" in ctrl_html.text

        web_html = client.get("/web/")
        assert web_html.status_code == 200
        assert "ELMS WEB" in web_html.text
