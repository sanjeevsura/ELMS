"""API, WebSocket, geospatial index, simulation, and metrics integration tests."""

import pytest
from fastapi.testclient import TestClient

from app.main import app
from app.simulator import sim_controller
from app.utils.geo_utils import destination_point


@pytest.mark.asyncio
async def test_health_and_indexes_initialized(isolated_db):
    assert isolated_db.connected is True
    assert isolated_db.indexes_initialized is True

    veh_indexes = await isolated_db.db.vehicles.index_information()
    emg_indexes = await isolated_db.db.emergencies.index_information()
    assert "vehicles_location_2dsphere" in veh_indexes
    assert "emergencies_location_2dsphere" in emg_indexes


@pytest.mark.asyncio
async def test_full_emergency_vehicle_alert_ack_lifecycle(isolated_db):
    with TestClient(app) as client:
        health = client.get("/health")
        assert health.status_code == 200
        assert health.json()["database"]["connected"] is True

        # Register V102 directly ahead inside corridor (120m east, -1.0m north/left)
        v_lat, v_lon = destination_point(12.9716, 77.5946, 90.0, 120.0)
        v_lat, v_lon = destination_point(v_lat, v_lon, 0.0, 1.0)
        reg = client.post(
            "/api/vehicles/register",
            json={
                "vehicle_id": "V102",
                "latitude": v_lat,
                "longitude": v_lon,
                "heading": 90.0,
                "speed_kmh": 30.0,
                "location_sharing": True,
            },
        )
        assert reg.status_code == 200
        assert reg.json()["vehicle"]["vehicle_id"] == "V102"

        # Start emergency AMB001
        start = client.post(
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
        assert start.status_code == 200
        assert start.json()["status"] == "ACTIVE"

        # Duplicate start must return 409
        dup = client.post(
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
        assert dup.status_code == 409

        # Check corridor endpoint
        corridor = client.get("/api/emergency/AMB001/corridor")
        assert corridor.status_code == 200
        cdata = corridor.json()
        assert len(cdata["predicted_path"]) == 6
        assert cdata["corridor_polygon"]["type"] == "Polygon"

        # Check nearby vehicles
        nearby = client.get(
            "/api/vehicles/nearby",
            params={"latitude": 12.9716, "longitude": 77.5946, "radius_m": 500.0},
        )
        assert nearby.status_code == 200
        assert nearby.json()["count"] == 1

        # Check alert created for V102 & deduplication on identical update
        alerts = client.get("/api/alerts/V102")
        assert alerts.status_code == 200
        adata = alerts.json()
        assert adata["current_action"] == "MOVE_LEFT_WHEN_SAFE"
        assert adata["active_alert"] is not None
        alert_id = adata["active_alert"]["alert_id"]

        # Update AMB001 slightly forward without changing V102's action -> still only 1 alert
        upd_lat, upd_lon = destination_point(12.9716, 77.5946, 90.0, 5.0)
        upd = client.post(
            "/api/emergency/AMB001/update",
            json={
                "latitude": upd_lat,
                "longitude": upd_lon,
                "speed_kmh": 54.0,
                "heading": 90.0,
            },
        )
        assert upd.status_code == 200
        assert len(upd.json()["dispatched_alerts"]) == 0  # Deduplicated!

        # Acknowledge alert
        ack = client.post(
            "/api/alerts/V102/acknowledge",
            json={"alert_id": alert_id},
        )
        assert ack.status_code == 200
        assert ack.json()["status"] == "acknowledged"
        assert ack.json()["ack_roundtrip_ms"] >= 0.0

        # Duplicate acknowledgement prevented cleanly
        ack2 = client.post("/api/alerts/V102/acknowledge", json={"alert_id": alert_id})
        assert ack2.status_code == 200
        assert ack2.json()["already_acknowledged"] is True

        # Stop emergency
        stop = client.post("/api/emergency/stop", json={"emergency_id": "AMB001"})
        assert stop.status_code == 200
        assert stop.json()["status"] == "STOPPED"


@pytest.mark.asyncio
async def test_privacy_fallback_400m_general_warning(isolated_db):
    with TestClient(app) as client:
        v_lat, v_lon = destination_point(12.9716, 77.5946, 90.0, 320.0)
        reg = client.post(
            "/api/vehicles/register",
            json={
                "vehicle_id": "V102",
                "latitude": v_lat,
                "longitude": v_lon,
                "heading": 90.0,
                "speed_kmh": 30.0,
                "location_sharing": False,
            },
        )
        assert reg.status_code == 200

        start = client.post(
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
        assert start.status_code == 200

        alerts = client.get("/api/alerts/V102")
        assert alerts.status_code == 200
        assert alerts.json()["current_action"] == "GENERAL_WARNING"


@pytest.mark.asyncio
async def test_simulation_four_scenarios_and_metrics(isolated_db):
    with TestClient(app) as client:
        sim_start = client.post(
            "/api/sim/scenario",
            json={
                "emergency_id": "AMB001",
                "emergency_type": "AMBULANCE",
                "auto_drive": True,
                "seed": 42,
            },
        )
        assert sim_start.status_code == 200
        sdata = sim_start.json()
        assert sdata["status"] == "RUNNING"
        assert len(sdata["spawned_vehicles"]) == 4

        evals = {e["vehicle_id"]: e for e in sdata["initial_evaluation"]}
        assert evals["V101"]["assigned_action"] == "SLOW_DOWN_AND_KEEP_CLEAR"
        assert evals["V102"]["assigned_action"] == "MOVE_LEFT_WHEN_SAFE"
        assert evals["V103"]["assigned_action"] == "STAY_IN_LANE"
        assert evals["V104"]["assigned_action"] == "NO_ALERT"
        assert evals["V104"]["obstruction_score"] == 0.0

        # Duplicate simulation spawn must return 409
        dup_sim = client.post("/api/sim/spawn", json={"emergency_id": "AMB001"})
        assert dup_sim.status_code == 409

        # Advance 1 deterministic tick
        await sim_controller.step_once()

        # Check research metrics summary
        summary = client.get("/api/metrics/summary", params={"source": "simulation"})
        assert summary.status_code == 200
        m = summary.json()
        assert m["total_cycles"] >= 2
        assert m["total_baseline_alerts"] >= 8
        assert m["alert_reduction_pct"] >= 20.0
        assert m["engine_latency"]["mean_ms"] is not None
        assert len(m["csv_exports"]) >= 1

        # Stop simulation
        sim_stop = client.post("/api/sim/stop")
        assert sim_stop.status_code == 200
        assert sim_stop.json()["status"] == "STOPPED"


@pytest.mark.asyncio
async def test_websocket_targeted_routing_and_ping(isolated_db):
    with TestClient(app) as client:
        v102_lat, v102_lon = destination_point(12.9716, 77.5946, 90.0, 130.0)
        v102_lat, v102_lon = destination_point(v102_lat, v102_lon, 0.0, 1.0)
        client.post(
            "/api/vehicles/register",
            json={
                "vehicle_id": "V102",
                "latitude": v102_lat,
                "longitude": v102_lon,
                "heading": 90.0,
                "speed_kmh": 30.0,
            },
        )

        with client.websocket_connect("/ws/emergency/AMB001") as ws_emg, \
             client.websocket_connect("/ws/driver/V102") as ws_v102, \
             client.websocket_connect("/ws/driver/V999") as ws_v999:

            assert ws_emg.receive_json()["event"] == "CONNECTION_ACK"
            assert ws_v102.receive_json()["event"] == "CONNECTION_ACK"
            assert ws_v999.receive_json()["event"] == "CONNECTION_ACK"

            # Heartbeat ping/pong
            ws_emg.send_json({"type": "PING", "client_timestamp": "2026-01-01T00:00:00Z"})
            pong = ws_emg.receive_json()
            assert pong["event"] == "PONG"

            # Start emergency
            client.post(
                "/api/emergency/start",
                json={
                    "emergency_id": "AMB001",
                    "latitude": 12.9716,
                    "longitude": 77.5946,
                    "heading": 90.0,
                    "speed_kmh": 54.0,
                },
            )

            # Driver V102 receives MISSION_STARTED and targeted alert
            v102_events = [ws_v102.receive_json(), ws_v102.receive_json()]
            assert any(ev["event"] == "TARGETED_ALERT" and ev["vehicle_id"] == "V102" for ev in v102_events)

            # V999 (uninvolved/not registered nearby) receives MISSION_STARTED, NOT V102's TARGETED_ALERT
            v999_ev = ws_v999.receive_json()
            assert v999_ev["event"] == "MISSION_STARTED"

            # Emergency dashboard receives CORRIDOR_UPDATE
            emg_events = [ws_emg.receive_json(), ws_emg.receive_json()]
            assert any(ev["event"] == "CORRIDOR_UPDATE" for ev in emg_events)


@pytest.mark.asyncio
@pytest.mark.parametrize("emergency_type", ["AMBULANCE", "FIRE", "POLICE"])
async def test_fcm_token_endpoint_and_high_priority_dispatch_metrics(isolated_db, monkeypatch, emergency_type):
    from app.services.corridor_service import corridor_service
    from firebase_admin import messaging

    sent_messages = []

    def fake_send(msg):
        sent_messages.append(msg)
        return "projects/elms-test/messages/msg-1"

    monkeypatch.setattr(messaging, "send", fake_send)
    monkeypatch.setattr(corridor_service.notifier.settings, "ENABLE_FCM", True)
    corridor_service.notifier.fcm_initialized = True

    try:
        with TestClient(app) as client:
            v_lat, v_lon = destination_point(12.9716, 77.5946, 90.0, 125.0)
            reg = client.post(
                "/api/vehicles/register",
                json={
                    "vehicle_id": "V102",
                    "fcm_token": "initial-token-123",
                    "latitude": v_lat,
                    "longitude": v_lon,
                    "heading": 90.0,
                    "speed_kmh": 30.0,
                },
            )
            assert reg.status_code == 200
            assert "fcm_token" not in reg.json()["vehicle"]
            assert "device_token" not in reg.json()["vehicle"]

            tok_resp = client.post(
                "/api/vehicles/V102/fcm-token",
                json={"fcm_token": "refreshed-fcm-token-xyz"},
            )
            assert tok_resp.status_code == 200
            assert tok_resp.json()["fcm_token_registered"] is True

            doc = await isolated_db.db.vehicles.find_one({"vehicle_id": "V102"})
            assert doc["fcm_token"] == "refreshed-fcm-token-xyz"

            start = client.post(
                "/api/emergency/start",
                json={
                    "emergency_id": "AMB001",
                    "emergency_type": emergency_type,
                    "latitude": 12.9716,
                    "longitude": 77.5946,
                    "heading": 90.0,
                    "speed_kmh": 54.0,
                },
            )
            assert start.status_code == 200
            assert len(sent_messages) == 1

            dispatched = sent_messages[0]
            assert dispatched.token == "refreshed-fcm-token-xyz"
            assert dispatched.android.priority == "high"
            assert 0 < dispatched.android.ttl.total_seconds() <= 15
            assert dispatched.data["guidance_valid_until"].endswith("Z")
            assert dispatched.notification is None and dispatched.android.notification is None
            assert dispatched.data["emergency_type"] == emergency_type
            assert dispatched.data["source_direction"] == "BEHIND"
            assert dispatched.data["emergency_id"] == "AMB001"
            assert dispatched.data["action"] in {"MOVE_LEFT_WHEN_SAFE", "MOVE_RIGHT_WHEN_SAFE"}
            assert "distance_m" in dispatched.data
            assert "eta_s" in dispatched.data
            assert "obstruction_score" in dispatched.data

            # Unchanged action on next update must NOT send duplicate FCM push
            upd_lat, upd_lon = destination_point(12.9716, 77.5946, 90.0, 4.0)
            upd = client.post(
                "/api/emergency/AMB001/update",
                json={
                    "latitude": upd_lat,
                    "longitude": upd_lon,
                    "speed_kmh": 54.0,
                    "heading": 90.0,
                },
            )
            assert upd.status_code == 200
            assert len(sent_messages) == 1

            summary = client.get("/api/metrics/summary")
            assert summary.status_code == 200
            fcm_stats = summary.json()["fcm_dispatch_latency"]
            assert fcm_stats["mean_ms"] is not None
            assert fcm_stats["mean_ms"] >= 0.0
    finally:
        corridor_service.notifier.fcm_initialized = False


@pytest.mark.asyncio
async def test_vehicle_tokens_are_not_exposed_by_public_response_payloads(isolated_db):
    """Internal device push credentials are never included in vehicle responses."""
    with TestClient(app) as client:
        reg = client.post('/api/vehicles/register', json={
            'vehicle_id': 'TOKEN_TEST', 'latitude': 12.9716, 'longitude': 77.5946,
            'fcm_token': 'synthetic-test-token', 'location_sharing': True,
        })
        assert reg.status_code == 200
        assert 'synthetic-test-token' not in reg.text
        nearby = client.get('/api/vehicles/nearby', params={
            'latitude': 12.9716, 'longitude': 77.5946, 'radius_m': 500,
        })
        assert nearby.status_code == 200
        assert 'synthetic-test-token' not in nearby.text
        updated = client.post('/api/vehicles/TOKEN_TEST/location', json={
            'latitude': 12.9716, 'longitude': 77.5946,
        })
        assert updated.status_code == 200
        assert 'synthetic-test-token' not in updated.text
        mission = client.post('/api/emergency/start', json={
            'emergency_id': 'TOKEN_AUDIT', 'latitude': 12.9716, 'longitude': 77.5946,
        })
        assert mission.status_code == 200
        corridor = client.get('/api/emergency/TOKEN_AUDIT/corridor')
        assert corridor.status_code == 200
        assert 'synthetic-test-token' not in corridor.text
        stored = await isolated_db.db.vehicles.find_one({'vehicle_id': 'TOKEN_TEST'})
        assert stored['fcm_token'] == 'synthetic-test-token'


@pytest.mark.asyncio
async def test_simulation_cannot_overwrite_live_mission_or_vehicle(isolated_db):
    with TestClient(app) as client:
        real_position = {"latitude": 12.9716, "longitude": 77.5946}
        assert client.post("/api/vehicles/register", json={
            "vehicle_id": "V102", **real_position, "fcm_token": "test-live-token",
        }).status_code == 200
        assert client.post("/api/emergency/start", json={
            "emergency_id": "AMB001", **real_position, "heading": 90.0,
        }).status_code == 200
        rejected = client.post("/api/sim/scenario", json={"emergency_id": "AMB001"})
        assert rejected.status_code == 409
        assert (await isolated_db.db.emergencies.find_one({"emergency_id": "AMB001"}))["status"] == "ACTIVE"
        real_vehicle = await isolated_db.db.vehicles.find_one({"vehicle_id": "V102"})
        assert real_vehicle["is_simulated"] is False
        assert real_vehicle["fcm_token"] == "test-live-token"
        assert client.post("/api/emergency/stop", json={"emergency_id": "AMB001"}).status_code == 200
        # Even after mission stop the canonical live vehicle cannot be overwritten.
        assert client.post("/api/sim/scenario", json={"emergency_id": "SIM_TEST"}).status_code == 409
        assert client.post("/api/vehicles/register", json={
            "vehicle_id": "V102", **real_position, "is_simulated": True,
        }).status_code == 400
        assert client.post("/api/vehicles/V102/location", json={
            **real_position, "is_simulated": True,
        }).status_code == 400
        assert (await isolated_db.db.vehicles.find_one({"vehicle_id": "V102"}))["is_simulated"] is False


@pytest.mark.asyncio
async def test_simulation_scoring_and_cleanup_exclude_real_vehicles(isolated_db):
    with TestClient(app) as client:
        lat, lon = destination_point(12.9716, 77.5946, 90.0, 80.0)
        assert client.post("/api/vehicles/register", json={
            "vehicle_id": "REAL_OUTSIDE_DEMO", "latitude": lat, "longitude": lon,
            "heading": 90.0, "speed_kmh": 30.0,
        }).status_code == 200
        # Deliberately retain a distinct real-only state; simulation must never reset it.
        await isolated_db.db.vehicles.update_one({"vehicle_id": "REAL_OUTSIDE_DEMO"}, {
            "$set": {"last_dispatched_action": "GENERAL_WARNING"},
        })
        sim = client.post("/api/sim/scenario", json={"emergency_id": "SIM_MISSION", "auto_drive": False})
        assert sim.status_code == 200
        assert {e["vehicle_id"] for e in sim.json()["initial_evaluation"]} == {"V101", "V102", "V103", "V104"}
        result = client.get("/api/emergency/SIM_MISSION/corridor")
        assert "REAL_OUTSIDE_DEMO" not in {v["vehicle_id"] for v in result.json()["nearby_vehicles"]}
        live = client.post("/api/emergency/start", json={
            "emergency_id": "REAL_MISSION", "latitude": 12.9716, "longitude": 77.5946,
            "heading": 90.0,
        })
        assert live.status_code == 409
        assert client.post("/api/emergency/SIM_MISSION/update", json={
            "latitude": 12.9716, "longitude": 77.5946, "heading": 90.0,
        }).status_code == 400
        assert client.post("/api/sim/stop").status_code == 200
        real = await isolated_db.db.vehicles.find_one({"vehicle_id": "REAL_OUTSIDE_DEMO"})
        assert real["last_dispatched_action"] == "GENERAL_WARNING"
        assert real["is_simulated"] is False


@pytest.mark.asyncio
async def test_stale_vehicle_excluded_from_new_alerts_and_nearby(isolated_db):
    from datetime import timedelta
    from app.utils.time_utils import utc_iso, utc_now

    with TestClient(app) as client:
        lat, lon = destination_point(12.9716, 77.5946, 90.0, 120.0)
        position = {"latitude": lat, "longitude": lon, "heading": 90.0, "speed_kmh": 30.0}
        assert client.post("/api/vehicles/register", json={"vehicle_id": "STALE", **position}).status_code == 200
        await isolated_db.db.vehicles.update_one({"vehicle_id": "STALE"}, {
            "$set": {"last_seen": utc_iso(utc_now() - timedelta(minutes=5))},
        })
        # A fresh push token must not make an old GPS observation fresh.
        assert client.post("/api/vehicles/STALE/fcm-token", json={"fcm_token": "synthetic-token"}).status_code == 200
        nearby = client.get("/api/vehicles/nearby", params={"latitude": lat, "longitude": lon})
        assert nearby.json()["count"] == 0
        mission = client.post("/api/emergency/start", json={
            "emergency_id": "FRESHNESS_TEST", "latitude": 12.9716, "longitude": 77.5946,
            "heading": 90.0, "speed_kmh": 54.0,
        })
        assert mission.status_code == 200
        assert await isolated_db.db.alerts.count_documents({"vehicle_id": "STALE"}) == 0
        # A new valid location restores eligibility.
        assert client.post("/api/vehicles/STALE/location", json=position).status_code == 200
        assert client.post("/api/emergency/FRESHNESS_TEST/update", json={
            "latitude": 12.9716, "longitude": 77.5946, "heading": 90.0, "speed_kmh": 54.0,
        }).status_code == 200
        assert await isolated_db.db.alerts.count_documents({"vehicle_id": "STALE"}) == 1


@pytest.mark.asyncio
async def test_delayed_and_future_telemetry_is_rejected(isolated_db):
    from datetime import timedelta
    from app.utils.time_utils import utc_iso, utc_now

    position = {"latitude": 12.9716, "longitude": 77.5946, "heading": 90.0, "speed_kmh": 54.0}
    with TestClient(app) as client:
        assert client.post("/api/vehicles/register", json={"vehicle_id": "CLOCK", **position}).status_code == 200
        assert client.post("/api/emergency/start", json={"emergency_id": "CLOCK_MISSION", **position}).status_code == 200
        previous = await isolated_db.db.vehicles.find_one({"vehicle_id": "CLOCK"})
        for timestamp in (utc_iso(utc_now() - timedelta(minutes=5)), utc_iso(utc_now() + timedelta(minutes=5)), "invalid"):
            payload = {**position, "client_timestamp": timestamp}
            assert client.post("/api/vehicles/CLOCK/location", json=payload).status_code == 400
            assert client.post("/api/emergency/CLOCK_MISSION/update", json=payload).status_code == 400
        after = await isolated_db.db.vehicles.find_one({"vehicle_id": "CLOCK"})
        assert previous["last_seen"] == after["last_seen"]
        assert previous["location"] == after["location"]
        valid = {**position, "client_timestamp": utc_iso()}
        assert client.post("/api/vehicles/CLOCK/location", json=valid).status_code == 200
        assert client.post("/api/emergency/CLOCK_MISSION/update", json=valid).status_code == 200


@pytest.mark.asyncio
async def test_recent_receipt_does_not_hide_stale_observation(isolated_db):
    from datetime import timedelta
    from app.utils.time_utils import utc_iso, utc_now

    with TestClient(app) as client:
        position = {"latitude": 12.9716, "longitude": 77.5946, "heading": 90.0}
        registration = client.post("/api/vehicles/register", json={
            "vehicle_id": "OLD_FIX", **position, "client_timestamp": utc_iso(utc_now() - timedelta(seconds=10)),
        })
        assert registration.status_code == 200
        assert registration.json()["vehicle"]["location_observed_at"] < registration.json()["vehicle"]["last_seen"]
        await isolated_db.db.vehicles.update_one({"vehicle_id": "OLD_FIX"}, {
            "$set": {"location_observed_at": utc_iso(utc_now() - timedelta(minutes=1))},
        })
        nearby = client.get("/api/vehicles/nearby", params={"latitude": 12.9716, "longitude": 77.5946})
        assert nearby.json()["count"] == 0


@pytest.mark.asyncio
async def test_alert_expiry_keeps_history_and_reissues_after_fresh_evaluation(isolated_db):
    from datetime import timedelta
    from app.utils.time_utils import utc_iso, utc_now

    with TestClient(app) as client:
        lat, lon = destination_point(12.9716, 77.5946, 90.0, 120.0)
        lat, lon = destination_point(lat, lon, 0.0, 1.0)
        driver = {"latitude": lat, "longitude": lon, "heading": 90.0, "speed_kmh": 30.0}
        mission = {"latitude": 12.9716, "longitude": 77.5946, "heading": 90.0, "speed_kmh": 54.0}
        assert client.post("/api/vehicles/register", json={"vehicle_id": "EXPIRY", **driver}).status_code == 200
        assert client.post("/api/emergency/start", json={"emergency_id": "EXPIRY_MISSION", **mission}).status_code == 200
        first = client.get("/api/alerts/EXPIRY").json()
        assert first["current_action"] == "MOVE_LEFT_WHEN_SAFE"
        assert first["guidance_status"] == "ACTIVE"
        assert first["active_alert"] is not None
        first_id = first["active_alert"]["alert_id"]
        assert client.post("/api/alerts/EXPIRY/acknowledge", json={"alert_id": first_id}).status_code == 200
        acknowledged = client.get("/api/alerts/EXPIRY").json()
        assert acknowledged["guidance_status"] == "ACTIVE"
        assert acknowledged["active_alert"]["acknowledged"] is True
        await isolated_db.db.vehicles.update_one({"vehicle_id": "EXPIRY"}, {
            "$set": {"guidance_valid_until": utc_iso(utc_now() - timedelta(seconds=1))},
        })
        expired = client.get("/api/alerts/EXPIRY").json()
        assert expired["current_action"] == "NO_ALERT"
        assert expired["guidance_status"] == "STALE"
        assert expired["active_alert"] is None
        assert expired["history"][0]["alert_id"] == first_id
        # Expired guidance must not suppress an otherwise identical fresh alert.
        assert client.post("/api/vehicles/EXPIRY/location", json=driver).status_code == 200
        update = client.post("/api/emergency/EXPIRY_MISSION/update", json=mission)
        assert update.status_code == 200
        assert len(update.json()["dispatched_alerts"]) == 1
        fresh = client.get("/api/alerts/EXPIRY").json()
        assert fresh["guidance_status"] == "ACTIVE"
        assert fresh["active_alert"]["alert_id"] != first_id
        assert client.post("/api/emergency/stop", json={"emergency_id": "EXPIRY_MISSION"}).status_code == 200
        stopped = client.get("/api/alerts/EXPIRY").json()
        assert stopped["current_action"] == "NO_ALERT"
        assert stopped["active_alert"] is None
        assert len(stopped["history"]) == 2


@pytest.mark.asyncio
async def test_guidance_deadline_is_bounded_by_older_gps_observation(isolated_db):
    from datetime import timedelta
    from app.utils.time_utils import parse_utc, utc_iso, utc_now
    with TestClient(app) as client:
        lat, lon = destination_point(12.9716, 77.5946, 90.0, 120.0)
        origin = {"latitude": 12.9716, "longitude": 77.5946, "heading": 90.0, "speed_kmh": 54.0}
        older_gps = utc_now() - timedelta(seconds=8)
        driver = {"latitude": lat, "longitude": lon, "heading": 90.0, "speed_kmh": 30.0}
        assert client.post("/api/vehicles/register", json={
            "vehicle_id": "DEADLINE", **driver, "client_timestamp": utc_iso(older_gps),
        }).status_code == 200
        assert client.post("/api/emergency/start", json={"emergency_id": "DEADLINE_MISSION", **origin}).status_code == 200
        current = client.get("/api/alerts/DEADLINE").json()
        assert current["guidance_status"] == "ACTIVE"
        expected = older_gps + timedelta(seconds=15)
        assert parse_utc(current["guidance_valid_until"]) == expected
        # Identical fresh emergency updates cannot extend old driver observation's validity.
        assert client.post("/api/emergency/DEADLINE_MISSION/update", json=origin).status_code == 200
        assert parse_utc(client.get("/api/alerts/DEADLINE").json()["guidance_valid_until"]) == expected


@pytest.mark.asyncio
async def test_disjoint_missions_preserve_each_others_guidance_and_dedup(isolated_db):
    with TestClient(app) as client:
        lat, lon = destination_point(12.9716, 77.5946, 90.0, 120.0)
        lat, lon = destination_point(lat, lon, 0.0, 1.0)
        assert client.post("/api/vehicles/register", json={
            "vehicle_id": "A_DRIVER", "latitude": lat, "longitude": lon, "heading": 90.0, "speed_kmh": 30.0,
        }).status_code == 200
        a = {"emergency_id": "AMB_A", "latitude": 12.9716, "longitude": 77.5946, "heading": 90.0, "speed_kmh": 54.0}
        b = {"emergency_id": "AMB_B", "latitude": 13.0, "longitude": 77.7, "heading": 90.0, "speed_kmh": 54.0}
        assert client.post("/api/emergency/start", json=a).status_code == 200
        initial = client.get("/api/alerts/A_DRIVER").json()
        assert initial["current_action"] == "MOVE_LEFT_WHEN_SAFE"
        alert_id = initial["active_alert"]["alert_id"]

        assert client.post("/api/emergency/start", json=b).status_code == 200
        after_start = client.get("/api/alerts/A_DRIVER").json()
        assert after_start["active_alert"]["alert_id"] == alert_id
        assert after_start["guidance_emergency_ids"] == ["AMB_A"]
        assert client.post("/api/emergency/stop", json={"emergency_id": "AMB_B"}).status_code == 200
        after_stop = client.get("/api/alerts/A_DRIVER").json()
        assert after_stop["active_alert"]["alert_id"] == alert_id
        assert client.post("/api/emergency/AMB_A/update", json=a).json()["dispatched_alerts"] == []


@pytest.mark.asyncio
async def test_overlapping_missions_use_nondirectional_advisory_and_restore_remaining(isolated_db):
    with TestClient(app) as client:
        lat, lon = destination_point(12.9716, 77.5946, 90.0, 120.0)
        lat, lon = destination_point(lat, lon, 0.0, 1.0)
        assert client.post("/api/vehicles/register", json={
            "vehicle_id": "OVERLAP", "latitude": lat, "longitude": lon, "heading": 90.0, "speed_kmh": 30.0,
        }).status_code == 200
        a = {"emergency_id": "AMB_A", "latitude": 12.9716, "longitude": 77.5946, "heading": 90.0, "speed_kmh": 54.0}
        b_lat, b_lon = destination_point(12.9716, 77.5946, 90.0, 20.0)
        b = {**a, "emergency_id": "AMB_B", "latitude": b_lat, "longitude": b_lon}
        with client.websocket_connect("/ws/driver/OVERLAP") as ws:
            assert ws.receive_json()["event"] == "CONNECTION_ACK"
            assert client.post("/api/emergency/start", json=a).status_code == 200
            assert ws.receive_json()["event"] == "MISSION_STARTED"
            first = ws.receive_json()
            assert first["payload"]["action"] == "MOVE_LEFT_WHEN_SAFE"
            assert client.post("/api/emergency/start", json=b).status_code == 200
            assert ws.receive_json()["event"] == "MISSION_STARTED"
            conflict_event = ws.receive_json()
            assert conflict_event["payload"]["action"] == "GENERAL_WARNING"
            assert conflict_event["payload"]["guidance_emergency_ids"] == ["AMB_A", "AMB_B"]
            assert conflict_event["payload"]["corridor_polygon"] is None
            assert conflict_event["payload"]["predicted_path"] == []
            assert conflict_event["payload"]["safer_side"] is None

            conflict = client.get("/api/alerts/OVERLAP").json()
            assert conflict["current_action"] == "GENERAL_WARNING"
            assert conflict["guidance_emergency_ids"] == ["AMB_A", "AMB_B"]
            assert conflict["active_alert"]["safety_status"] == "MULTIPLE_EMERGENCIES"
            assert client.post("/api/emergency/AMB_A/update", json=a).json()["dispatched_alerts"] == []
            assert ws.receive_json()["event"] == "DRIVER_TELEMETRY_UPDATE"
            assert client.post("/api/emergency/stop", json={"emergency_id": "AMB_B"}).status_code == 200
            assert ws.receive_json()["event"] == "MISSION_STOPPED"
            restored_event = ws.receive_json()
            assert restored_event["payload"]["action"] == "MOVE_LEFT_WHEN_SAFE"
            assert restored_event["emergency_id"] == "AMB_A"
            restored = client.get("/api/alerts/OVERLAP").json()
            assert restored["current_action"] == "MOVE_LEFT_WHEN_SAFE"
            assert restored["guidance_emergency_ids"] == ["AMB_A"]


@pytest.mark.asyncio
async def test_overlapping_no_alert_mission_does_not_suppress_active_guidance(isolated_db):
    with TestClient(app) as client:
        lat, lon = destination_point(12.9716, 77.5946, 90.0, 120.0)
        lat, lon = destination_point(lat, lon, 0.0, 1.0)
        assert client.post("/api/vehicles/register", json={
            "vehicle_id": "KEEP", "latitude": lat, "longitude": lon, "heading": 90.0, "speed_kmh": 30.0,
        }).status_code == 200
        a = {"emergency_id": "AMB_A", "latitude": 12.9716, "longitude": 77.5946, "heading": 90.0, "speed_kmh": 54.0}
        # A mission ahead of this driver should produce no directional advisory.
        b_lat, b_lon = destination_point(12.9716, 77.5946, 90.0, 200.0)
        b = {**a, "emergency_id": "AMB_B", "latitude": b_lat, "longitude": b_lon}
        assert client.post("/api/emergency/start", json=a).status_code == 200
        first = client.get("/api/alerts/KEEP").json()
        assert client.post("/api/emergency/start", json=b).status_code == 200
        b_decision = await isolated_db.db.guidance_decisions.find_one({"vehicle_id": "KEEP", "emergency_id": "AMB_B"})
        assert b_decision["payload"]["action"] == "NO_ALERT"
        after = client.get("/api/alerts/KEEP").json()
        assert after["current_action"] == "MOVE_LEFT_WHEN_SAFE"
        assert after["active_alert"]["alert_id"] == first["active_alert"]["alert_id"]


@pytest.mark.asyncio
async def test_single_worker_serializes_duplicate_start_and_stop_update(isolated_db):
    import asyncio
    from app.models import EmergencyStartRequest, EmergencyUpdateRequest
    from app.services.emergency_service import emergency_service
    from app.services.corridor_service import corridor_service

    position = {"latitude": 12.9716, "longitude": 77.5946, "heading": 90.0, "speed_kmh": 54.0}
    req = EmergencyStartRequest(emergency_id="RACE", **position)
    starts = await asyncio.gather(
        emergency_service.start_emergency(req),
        emergency_service.start_emergency(req),
        return_exceptions=True,
    )
    assert sum(isinstance(result, dict) for result in starts) == 1
    assert sum(isinstance(result, ValueError) for result in starts) == 1
    results = await asyncio.gather(
        emergency_service.stop_emergency("RACE"),
        corridor_service.process_emergency_update("RACE", EmergencyUpdateRequest(**position)),
        return_exceptions=True,
    )
    assert results[0]["status"] == "STOPPED"
    assert isinstance(results[1], ValueError)
    saved = await isolated_db.db.emergencies.find_one({"emergency_id": "RACE"})
    assert saved["status"] == "STOPPED"
    assert saved["predicted_path"] == []


def test_arbitration_is_conservative_deterministic_and_excludes_expired_decisions():
    from datetime import timedelta
    from app.services.guidance_service import resolve_decisions
    from app.utils.time_utils import utc_iso, utc_now

    now = utc_now()
    a = {"emergency_id": "A", "valid_until": utc_iso(now + timedelta(seconds=12)),
         "payload": {"action": "MOVE_LEFT_WHEN_SAFE", "distance_m": 130, "eta_seconds": 8}}
    b = {"emergency_id": "B", "valid_until": utc_iso(now + timedelta(seconds=9)),
         "payload": {"action": "MOVE_RIGHT_WHEN_SAFE", "distance_m": 80, "eta_seconds": 5}}
    expired = {"emergency_id": "C", "valid_until": utc_iso(now - timedelta(seconds=1)),
               "payload": {"action": "SLOW_DOWN_AND_KEEP_CLEAR", "distance_m": 15, "eta_seconds": 1}}
    result = resolve_decisions([b, expired, a], now)
    assert result["payload"]["action"] == "GENERAL_WARNING"
    assert result["ids"] == ["A", "B"]
    assert result["emergency_id"] == "A"
    assert result["payload"]["distance_m"] == 80
    assert result["payload"]["eta_seconds"] == 5
    assert result["valid_until"] == now + timedelta(seconds=9)
    restored = resolve_decisions([b, expired, a], now + timedelta(seconds=10))
    assert restored["payload"]["action"] == "MOVE_LEFT_WHEN_SAFE"
    assert restored["ids"] == ["A"]

@pytest.mark.asyncio
async def test_emergency_start_rejects_stale_fix_and_preserves_observation(isolated_db):
    from datetime import datetime, timezone, timedelta

    now = datetime.now(timezone.utc)
    body = {
        "emergency_id": "AMB_TIMESTAMP",
        "latitude": 12.9716,
        "longitude": 77.5946,
        "heading": 90,
        "speed_kmh": 35,
    }
    with TestClient(app) as client:
        stale = client.post("/api/emergency/start", json={
            **body, "client_timestamp": (now - timedelta(seconds=60)).isoformat(),
        })
        assert stale.status_code == 409
        assert await isolated_db.db.emergencies.find_one({"emergency_id": "AMB_TIMESTAMP"}) is None
        fix = (now - timedelta(seconds=2)).isoformat()
        fresh = client.post("/api/emergency/start", json={**body, "client_timestamp": fix})
        assert fresh.status_code == 200
        saved = await isolated_db.db.emergencies.find_one({"emergency_id": "AMB_TIMESTAMP"})
        assert datetime.fromisoformat(saved["location_observed_at"].replace("Z", "+00:00")) == datetime.fromisoformat(fix)

@pytest.mark.asyncio
async def test_optional_destination_is_preserved_and_limits_real_prediction(isolated_db):
    from app.utils.time_utils import utc_iso, utc_now
    from datetime import timedelta
    with TestClient(app) as client:
        lat,lon=12.9716,77.5946
        dlat,dlon=destination_point(lat,lon,90,90)
        payload={"emergency_id":"DEST_TEST","latitude":lat,"longitude":lon,"heading":90,"speed_kmh":54,
                 "destination":{"latitude":dlat,"longitude":dlon},
                 "client_timestamp":utc_iso(utc_now()-timedelta(seconds=1))}
        result=client.post("/api/emergency/start",json=payload)
        assert result.status_code == 200
        assert result.json()["corridor"]["prediction_distance_m"] == pytest.approx(90,abs=0.5)
        assert result.json()["destination"]["coordinates"] == [dlon,dlat]
        snapshot=client.get("/api/emergency/DEST_TEST/corridor").json()
        assert snapshot["destination"]["coordinates"] == [dlon,dlat]
        update=client.post("/api/emergency/DEST_TEST/update",json={"latitude":lat,"longitude":lon,"heading":90,
            "speed_kmh":54,"client_timestamp":utc_iso()})
        assert update.status_code == 200
        assert update.json()["corridor"]["prediction_distance_m"] == pytest.approx(90,abs=0.5)
        assert client.post("/api/emergency/stop",json={"emergency_id":"DEST_TEST"}).status_code == 200
        wrong={**payload,"emergency_id":"INVALID_DEST","destination":{"latitude":91,"longitude":0},
               "client_timestamp":utc_iso()}
        assert client.post("/api/emergency/start",json=wrong).status_code == 422
