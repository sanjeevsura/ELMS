"""Authenticated capability and scoped real-time delivery regression tests."""
import hashlib
import json

import pytest
from fastapi.testclient import TestClient
from pydantic import SecretStr
from starlette.websockets import WebSocketDisconnect

from app.config import get_settings
from app.main import app
from app.security import validate_security_configuration
from app.utils.geo_utils import destination_point
from app.utils.time_utils import utc_iso

# Deterministic synthetic credentials for isolated tests only. Production keys
# must be independently generated high-entropy device credentials.
TOKENS = {
    "driver": {"V_A": "test-a-" + "a" * 40, "V_B": "test-b-" + "b" * 40},
    "emergency": {"AMB_A": "test-c-" + "c" * 40, "AMB_B": "test-d-" + "d" * 40},
    "operator": {"OPS": "test-e-" + "e" * 40},
}
HASHES = {role: {subject: hashlib.sha256(token.encode()).hexdigest()
                 for subject, token in identities.items()} for role, identities in TOKENS.items()}


def headers(role, subject):
    return {"Authorization": f"Bearer {TOKENS[role][subject]}"}


@pytest.fixture
def secure_settings(monkeypatch):
    config = get_settings()
    monkeypatch.setattr(config, "AUTH_REQUIRED", True)
    monkeypatch.setattr(config, "AUTH_CREDENTIAL_HASHES", SecretStr(json.dumps(HASHES)))
    return config


POSITION = {"latitude": 12.9716, "longitude": 77.5946, "heading": 90.0, "speed_kmh": 54.0}
SESSION = "a" * 32

def join_data(vehicle_id, **position):
    return {"vehicle_id": vehicle_id, "participation_consent": True,
            "participation_id": SESSION, "client_timestamp": utc_iso(), **position}



@pytest.mark.asyncio
async def test_role_and_vehicle_scope_prevents_impersonation_and_private_reads(isolated_db, secure_settings):
    with TestClient(app) as client:
        reg = join_data("V_A", **POSITION)
        assert client.post("/api/vehicles/register", json=reg).status_code == 401
        assert client.post("/api/vehicles/register", json=reg, headers={"Authorization": "Bearer wrong"}).status_code == 401
        assert client.post("/api/vehicles/register", json=reg, headers=headers("driver", "V_B")).status_code == 403
        assert client.post("/api/vehicles/register", json=reg, headers=headers("driver", "V_A")).status_code == 200

        assert client.post("/api/vehicles/V_A/location", json=POSITION, headers=headers("driver", "V_B")).status_code == 403
        assert client.post("/api/vehicles/V_A/location", json={**POSITION, "participation_id": SESSION, "client_timestamp": utc_iso()}, headers=headers("driver", "V_A")).status_code == 200
        assert client.post("/api/vehicles/V_A/fcm-token", json={"fcm_token": "synthetic"}, headers=headers("driver", "V_B")).status_code == 403
        assert client.post("/api/vehicles/V_A/fcm-token", json={"fcm_token": "synthetic", "participation_id": SESSION}, headers=headers("driver", "V_A")).status_code == 200
        assert client.get("/api/alerts/V_A", headers=headers("driver", "V_B")).status_code == 403
        assert client.get("/api/alerts/V_A", headers=headers("driver", "V_A")).status_code == 200
        assert client.post("/api/alerts/V_A/acknowledge", headers=headers("driver", "V_B")).status_code == 403

        nearby = "/api/vehicles/nearby?latitude=12.9716&longitude=77.5946"
        assert client.get(nearby, headers=headers("driver", "V_A")).status_code == 403
        assert client.get(nearby, headers=headers("operator", "OPS")).status_code == 200
        assert client.get("/api/metrics/summary", headers=headers("driver", "V_A")).status_code == 403
        assert client.get("/api/metrics/summary", headers=headers("operator", "OPS")).status_code == 200
        assert client.get("/api/sim/status", headers=headers("driver", "V_A")).status_code == 403
        assert client.get("/api/sim/status", headers=headers("operator", "OPS")).status_code == 200

        mission = {"emergency_id": "AMB_A", **POSITION, "client_timestamp": utc_iso()}
        assert client.post("/api/emergency/start", json=mission, headers=headers("driver", "V_A")).status_code == 403
        assert client.post("/api/emergency/start", json=mission, headers=headers("emergency", "AMB_B")).status_code == 403
        assert client.post("/api/emergency/start", json={**mission, "vehicle_id": "AMB_B"}, headers=headers("emergency", "AMB_A")).status_code == 403
        assert client.post("/api/emergency/start", json=mission, headers=headers("emergency", "AMB_A")).status_code == 200
        assert client.get("/api/emergency/AMB_A/corridor", headers=headers("emergency", "AMB_B")).status_code == 403
        assert client.get("/api/emergency/AMB_A/corridor", headers=headers("emergency", "AMB_A")).status_code == 200
        assert client.post("/api/emergency/AMB_A/update", json={**POSITION,"client_timestamp":utc_iso()}, headers=headers("emergency", "AMB_B")).status_code == 403
        assert client.post("/api/emergency/stop", json={"emergency_id": "AMB_A"}, headers=headers("emergency", "AMB_B")).status_code == 403
        assert client.post("/api/emergency/stop", json={"emergency_id": "AMB_A"}, headers=headers("emergency", "AMB_A")).status_code == 200
        health = client.get("/health").json()
        assert health["authentication_required"] is True
        assert "database_name" not in health["database"]
        assert "notifications" not in health
        assert "simulation" not in health


@pytest.mark.asyncio
async def test_websocket_requires_matching_credential_and_does_not_broadcast_unrelated_missions(isolated_db, secure_settings):
    with TestClient(app) as client:
        lat, lon = destination_point(12.9716, 77.5946, 90, 120)
        driver = join_data("V_A", latitude=lat, longitude=lon, heading=90, speed_kmh=30)
        assert client.post("/api/vehicles/register", json=driver, headers=headers("driver", "V_A")).status_code == 200
        with pytest.raises(WebSocketDisconnect):
            with client.websocket_connect("/ws/driver/V_A", headers=headers("driver", "V_B")):
                pass
        with pytest.raises(WebSocketDisconnect):
            with client.websocket_connect("/ws/live", headers=headers("driver", "V_A")):
                pass
        # First message is the browser-compatible authentication handshake.
        with client.websocket_connect("/ws/driver/V_A") as unauthenticated:
            unauthenticated.send_json({"type": "PING"})
            with pytest.raises(WebSocketDisconnect):
                unauthenticated.receive_json()
        with client.websocket_connect("/ws/driver/V_A") as target, \
             client.websocket_connect("/ws/driver/V_B", headers=headers("driver", "V_B")) as other:
            target.send_json({"type": "AUTH", "token": TOKENS["driver"]["V_A"]})
            assert target.receive_json()["event"] == "CONNECTION_ACK"
            assert other.receive_json()["event"] == "CONNECTION_ACK"
            assert client.post("/api/emergency/start", json={"emergency_id": "AMB_A", **POSITION, "client_timestamp":utc_iso()}, headers=headers("emergency", "AMB_A")).status_code == 200
            event = target.receive_json()
            assert event["event"] == "TARGETED_ALERT"
            assert event["vehicle_id"] == "V_A"
            other.send_json({"type": "PING"})
            assert other.receive_json()["event"] == "PONG"  # No global start or target event.
            assert client.post("/api/emergency/stop", json={"emergency_id": "AMB_A"}, headers=headers("emergency", "AMB_A")).status_code == 200
            assert target.receive_json()["event"] == "MISSION_STOPPED"
            other.send_json({"type": "PING"})
            assert other.receive_json()["event"] == "PONG"


def test_production_config_fails_closed_and_rejects_bad_credentials(monkeypatch):
    settings = get_settings()
    monkeypatch.setattr(settings, "APP_ENV", "production")
    monkeypatch.setattr(settings, "AUTH_REQUIRED", False)
    with pytest.raises(RuntimeError, match="AUTH_REQUIRED"):
        validate_security_configuration()
    monkeypatch.setattr(settings, "AUTH_REQUIRED", True)
    monkeypatch.setattr(settings, "CORS_ORIGINS", "*")
    with pytest.raises(RuntimeError, match="CORS"):
        validate_security_configuration()
    monkeypatch.setattr(settings, "CORS_ORIGINS", "https://example.invalid")
    monkeypatch.setattr(settings, "AUTH_CREDENTIAL_HASHES", SecretStr("{}"))
    with pytest.raises(RuntimeError, match="invalid or missing"):
        validate_security_configuration()
    duplicate = {"driver": {"V_A": HASHES["driver"]["V_A"], "V_B": HASHES["driver"]["V_A"]}}
    monkeypatch.setattr(settings, "AUTH_CREDENTIAL_HASHES", SecretStr(json.dumps(duplicate)))
    with pytest.raises(RuntimeError, match="invalid or missing"):
        validate_security_configuration()
    monkeypatch.setattr(settings, "AUTH_CREDENTIAL_HASHES", SecretStr(json.dumps(HASHES)))
    monkeypatch.setattr(settings, "AUTH_EMERGENCY_TYPES", json.dumps({k: "AMBULANCE" for k in HASHES["emergency"]}))
    validate_security_configuration()


@pytest.mark.asyncio
async def test_production_blocks_simulation_routes_and_mode_flags(isolated_db, secure_settings, monkeypatch):
    monkeypatch.setattr(secure_settings, "APP_ENV", "production")
    monkeypatch.setattr(secure_settings, "CORS_ORIGINS", "https://example.invalid")
    monkeypatch.setattr(secure_settings, "AUTH_EMERGENCY_TYPES", json.dumps({k: "AMBULANCE" for k in HASHES["emergency"]}))
    with TestClient(app) as client:
        assert client.get("/api/sim/status", headers=headers("operator", "OPS")).status_code == 403
        assert client.post("/api/sim/scenario", headers=headers("operator", "OPS")).status_code == 403
        assert client.post("/api/vehicles/register", json={"vehicle_id": "V_A", "is_simulated": True, **POSITION}, headers=headers("driver", "V_A")).status_code == 403
        assert client.post("/api/emergency/start", json={"emergency_id": "AMB_A", "is_simulated": True, **POSITION}, headers=headers("emergency", "AMB_A")).status_code == 403
        assert client.post("/api/emergency/start", json={"emergency_id": "AMB_A", **POSITION, "client_timestamp":utc_iso()}, headers=headers("emergency", "AMB_A")).status_code == 200

@pytest.mark.asyncio
async def test_opt_in_revocation_removes_location_and_push_and_blocks_delayed_requests(isolated_db, secure_settings):
    """Opt-out is scoped, idempotent, and cannot be undone by an old GPS packet."""
    from datetime import timedelta
    from app.utils.time_utils import utc_now

    auth = headers("driver", "V_A")
    with TestClient(app) as client:
        lat, lon = destination_point(12.9716, 77.5946, 90, 120)
        pos = {"latitude": lat, "longitude": lon, "heading": 90, "speed_kmh": 30}
        # No affirmative participation, no registration or stored position.
        assert client.post("/api/vehicles/register", json={"vehicle_id":"V_A", **pos}, headers=auth).status_code == 400
        assert await isolated_db.db.vehicles.find_one({"vehicle_id":"V_A"}) is None

        body = {**join_data("V_A", **pos), "fcm_token": "test-push"}
        assert client.post("/api/vehicles/register", json=body, headers=auth).status_code == 200
        mission = {"emergency_id":"AMB_A", **POSITION, "client_timestamp":utc_iso()}
        assert client.post("/api/emergency/start", json=mission, headers=headers("emergency","AMB_A")).status_code == 200
        assert client.get("/api/alerts/V_A", headers=auth).json()["guidance_status"] == "ACTIVE"
        assert client.post("/api/vehicles/V_A/leave", json={"participation_id": SESSION}, headers=headers("driver","V_B")).status_code == 403
        assert client.post("/api/vehicles/V_A/leave", json={"participation_id": SESSION}, headers=auth).status_code == 200
        saved = await isolated_db.db.vehicles.find_one({"vehicle_id":"V_A"})
        assert saved["participation_active"] is False
        assert "location" not in saved and "raw_location" not in saved
        assert "device_token" not in saved and "fcm_token" not in saved
        assert await isolated_db.db.guidance_decisions.count_documents({"vehicle_id":"V_A"}) == 0
        alerts = client.get("/api/alerts/V_A", headers=auth).json()
        assert alerts["guidance_status"] == "OPTED_OUT" and alerts["active_alert"] is None
        assert alerts["count"] == 1  # preserve dispatch audit, not a live instruction
        assert client.post("/api/vehicles/V_A/location", json={**pos,"participation_id":SESSION,"client_timestamp":utc_iso()}, headers=auth).status_code == 409
        assert client.post("/api/vehicles/V_A/fcm-token", json={"fcm_token":"late","participation_id":SESSION}, headers=auth).status_code == 409
        assert client.post("/api/vehicles/register", json={**body,"client_timestamp":utc_iso()}, headers=auth).status_code == 400
        assert client.post("/api/emergency/AMB_A/update", json={**POSITION,"client_timestamp":utc_iso()}, headers=headers("emergency","AMB_A")).status_code == 200
        assert client.get("/api/alerts/V_A", headers=auth).json()["count"] == 1

        # A fresh, explicit generation can join again. A late old stop cannot revoke it.
        new_session = "b" * 32
        assert client.post("/api/vehicles/register", json={**body,"participation_id":new_session,"client_timestamp":utc_iso()}, headers=auth).status_code == 200
        assert client.post("/api/vehicles/V_A/leave", json={"participation_id": SESSION}, headers=auth).status_code == 200
        assert (await isolated_db.db.vehicles.find_one({"vehicle_id":"V_A"}))["participation_active"] is True
        assert client.post("/api/vehicles/V_A/location", json={**pos,"participation_id":SESSION,"client_timestamp":utc_iso()}, headers=auth).status_code == 409
        assert client.post("/api/vehicles/V_A/location", json={**pos,"participation_id":new_session,"client_timestamp":utc_iso(utc_now()-timedelta(seconds=1))}, headers=auth).status_code == 400
        assert client.post("/api/vehicles/V_A/location", json={**pos,"participation_id":new_session,"client_timestamp":utc_iso()}, headers=auth).status_code == 200

@pytest.mark.asyncio
async def test_revocation_before_registration_and_coarse_participation(isolated_db, secure_settings):
    auth = headers("driver", "V_A")
    with TestClient(app) as client:
        assert client.post("/api/vehicles/V_A/leave", json={"participation_id":SESSION}, headers=auth).status_code == 200
        body = join_data("V_A", **POSITION)
        assert client.post("/api/vehicles/register", json=body, headers=auth).status_code == 400
        fresh = {**body,"participation_id":"b"*32,"location_sharing":False,"client_timestamp":utc_iso()}
        assert client.post("/api/vehicles/register", json=fresh, headers=auth).status_code == 200
        stored = await isolated_db.db.vehicles.find_one({"vehicle_id":"V_A"})
        assert stored["raw_location"]["coordinates"] == [round(POSITION["longitude"],3),round(POSITION["latitude"],3)]
        assert client.post("/api/vehicles/V_A/location", json={**POSITION,"participation_id":"b"*32,"client_timestamp":utc_iso(),"location_sharing":True}, headers=auth).status_code == 400

@pytest.mark.asyncio
async def test_secure_push_is_session_scoped_data_only_and_stops_after_revoke(isolated_db, secure_settings, monkeypatch):
    from firebase_admin import messaging
    from app.services.corridor_service import corridor_service
    sent = []
    monkeypatch.setattr(secure_settings, "ENABLE_FCM", True)
    monkeypatch.setattr(corridor_service.notifier, "fcm_initialized", True)
    monkeypatch.setattr(messaging, "send", lambda msg: sent.append(msg) or "mock-message")
    auth = headers("driver","V_A")
    with TestClient(app) as client:
        lat, lon = destination_point(12.9716,77.5946,90,120)
        assert client.post("/api/vehicles/register", json={**join_data("V_A", latitude=lat, longitude=lon, heading=90, speed_kmh=30), "fcm_token":"synthetic-only"}, headers=auth).status_code == 200
        with client.websocket_connect("/ws/driver/V_A", headers=auth) as ws:
            assert ws.receive_json()["event"] == "CONNECTION_ACK"
            assert client.post("/api/emergency/start", json={"emergency_id":"AMB_A",**POSITION,"client_timestamp":utc_iso()}, headers=headers("emergency","AMB_A")).status_code == 200
            assert ws.receive_json()["payload"]["participation_id"] == SESSION
            assert len(sent) == 1
            assert sent[0].data["participation_id"] == SESSION
            assert sent[0].notification is None
            assert sent[0].android.notification is None
            assert sent[0].android.priority == "high"
            assert 0 < sent[0].android.ttl.total_seconds() <= 15
            assert client.post("/api/vehicles/V_A/leave",json={"participation_id":SESSION},headers=auth).status_code == 200
            revoked = ws.receive_json()
            assert revoked["event"] == "PARTICIPATION_ENDED"
            assert revoked["payload"]["participation_id"] == SESSION
            assert client.post("/api/emergency/AMB_A/update",json={**POSITION,"client_timestamp":utc_iso()},headers=headers("emergency","AMB_A")).status_code == 200
            ws.send_json({"type":"PING"})
            assert ws.receive_json()["event"] == "PONG"
            assert len(sent) == 1


@pytest.mark.asyncio
async def test_emergency_older_gps_cannot_overwrite_newer_fix(isolated_db, secure_settings):
    from datetime import timedelta
    from app.utils.time_utils import utc_now
    auth = headers("emergency","AMB_A")
    with TestClient(app) as client:
        now = utc_now()
        fix = utc_iso(now - timedelta(seconds=1))
        assert client.post("/api/emergency/start",json={"emergency_id":"AMB_A",**POSITION,"client_timestamp":fix},headers=auth).status_code == 200
        old = {**POSITION,"longitude":77.596,"client_timestamp":utc_iso(now-timedelta(seconds=2))}
        assert client.post("/api/emergency/AMB_A/update",json=old,headers=auth).status_code == 400
        stored = await isolated_db.db.emergencies.find_one({"emergency_id":"AMB_A"})
        assert stored["location_observed_at"] == fix
        assert stored["raw_location"]["coordinates"] == [POSITION["longitude"],POSITION["latitude"]]

@pytest.mark.asyncio
async def test_pause_invalidates_guidance_and_requires_explicit_current_resume(isolated_db, secure_settings):
    from datetime import timedelta
    from app.utils.time_utils import utc_now

    auth = headers("emergency","AMB_A")
    with TestClient(app) as client:
        lat, lon = destination_point(12.9716,77.5946,90,120)
        assert client.post("/api/vehicles/register",json=join_data("V_A",latitude=lat,longitude=lon,heading=90,speed_kmh=30),headers=headers("driver","V_A")).status_code == 200
        assert client.post("/api/emergency/start",json={"emergency_id":"AMB_A",**POSITION},headers=auth).status_code == 409
        fix = utc_iso(utc_now()-timedelta(seconds=1))
        assert client.post("/api/emergency/start",json={"emergency_id":"AMB_A",**POSITION,"client_timestamp":fix},headers=auth).status_code == 200
        assert client.post("/api/emergency/AMB_A/update",json=POSITION,headers=auth).status_code == 400
        assert client.get("/api/alerts/V_A",headers=headers("driver","V_A")).json()["guidance_status"] == "ACTIVE"
        # Command view expires independently of mission lifecycle.
        await isolated_db.db.emergencies.update_one({"emergency_id":"AMB_A"},{"$set":{"location_observed_at":utc_iso(utc_now()-timedelta(seconds=30))}})
        stale = client.get("/api/emergency/AMB_A/corridor",headers=auth).json()
        assert stale["status"] == "ACTIVE"
        assert stale["telemetry_status"] == "STALE"
        assert stale["corridor_valid_until"] is None
        assert stale["predicted_path"] == [] and stale["corridor_polygon"] is None and stale["nearby_vehicles"] == []
        assert client.post("/api/emergency/AMB_A/pause",headers=headers("emergency","AMB_B")).status_code == 403
        with client.websocket_connect("/ws/driver/V_A", headers=headers("driver","V_A")) as ws:
            assert ws.receive_json()["event"] == "CONNECTION_ACK"
            paused = client.post("/api/emergency/AMB_A/pause",headers=auth)
            assert paused.status_code == 200
            data = paused.json()
            assert data["status"] == "ACTIVE" and data["telemetry_status"] == "PAUSED"
            generation = data["pause_generation"]
            assert ws.receive_json()["event"] == "MISSION_PAUSED"
            assert client.post("/api/emergency/AMB_A/pause",headers=auth).json()["pause_generation"] == generation
            assert await isolated_db.db.guidance_decisions.count_documents({"emergency_id":"AMB_A"}) == 0
            alert = client.get("/api/alerts/V_A",headers=headers("driver","V_A")).json()
            assert alert["active_alert"] is None and alert["current_action"] == "NO_ALERT"
            assert client.post("/api/emergency/AMB_A/update",json={**POSITION,"client_timestamp":utc_iso()},headers=auth).status_code == 400
            assert client.post("/api/emergency/AMB_A/update",json={**POSITION,"client_timestamp":utc_iso(),"resume_generation":"a"*32},headers=auth).status_code == 400
            resumed = client.post("/api/emergency/AMB_A/update",json={**POSITION,"client_timestamp":utc_iso(),"resume_generation":generation},headers=auth)
            assert resumed.status_code == 200
            assert resumed.json()["telemetry_status"] == "FRESH"
            assert resumed.json()["corridor_valid_until"] is not None
            assert ws.receive_json()["event"] == "TARGETED_ALERT"
            assert client.post("/api/emergency/AMB_A/update",json={**POSITION,"client_timestamp":utc_iso(),"resume_generation":generation},headers=auth).status_code == 400
            assert client.post("/api/emergency/stop",json={"emergency_id":"AMB_A"},headers=auth).status_code == 200
            assert ws.receive_json()["event"] == "MISSION_STOPPED"


@pytest.mark.asyncio
async def test_pausing_one_mission_preserves_other_fresh_decision(isolated_db, secure_settings):
    with TestClient(app) as client:
        lat, lon = destination_point(12.9716,77.5946,90,120)
        assert client.post("/api/vehicles/register",json=join_data("V_A",latitude=lat,longitude=lon,heading=90,speed_kmh=30),headers=headers("driver","V_A")).status_code == 200
        for mid in ("AMB_A","AMB_B"):
            assert client.post("/api/emergency/start",json={"emergency_id":mid,**POSITION,"client_timestamp":utc_iso()},headers=headers("emergency",mid)).status_code == 200
        a = client.get("/api/alerts/V_A",headers=headers("driver","V_A")).json()
        assert a["current_action"] == "GENERAL_WARNING" and len(a["guidance_emergency_ids"]) == 2
        assert client.post("/api/emergency/AMB_A/pause",headers=headers("emergency","AMB_A")).status_code == 200
        remaining = client.get("/api/alerts/V_A",headers=headers("driver","V_A")).json()
        assert remaining["guidance_status"] == "ACTIVE"
        assert remaining["guidance_emergency_ids"] == ["AMB_B"]
        assert await isolated_db.db.guidance_decisions.count_documents({"emergency_id":"AMB_A"}) == 0


@pytest.mark.asyncio
async def test_emergency_category_bound_to_authenticated_id(isolated_db, secure_settings, monkeypatch):
    monkeypatch.setattr(secure_settings, "AUTH_EMERGENCY_TYPES", json.dumps({"AMB_A": "FIRE", "AMB_B": "POLICE"}))
    with TestClient(app) as client:
        auth = headers("emergency", "AMB_A")
        assert client.get("/api/emergency/AMB_A/profile", headers=auth).json()["emergency_type"] == "FIRE"
        assert client.get("/api/emergency/AMB_B/profile", headers=auth).status_code == 403
        assert client.post("/api/emergency/start", json={"emergency_id": "AMB_A", "emergency_type": "POLICE", **POSITION, "client_timestamp": utc_iso()}, headers=auth).status_code == 403
        assert client.post("/api/emergency/start", json={"emergency_id": "AMB_A", "emergency_type": "FIRE", **POSITION, "client_timestamp": utc_iso()}, headers=auth).status_code == 200
        assert client.post("/api/emergency/AMB_A/update", json={"emergency_type": "POLICE", **POSITION, "client_timestamp": utc_iso()}, headers=auth).status_code == 403
