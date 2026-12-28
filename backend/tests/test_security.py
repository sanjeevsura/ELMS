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


@pytest.mark.asyncio
async def test_role_and_vehicle_scope_prevents_impersonation_and_private_reads(isolated_db, secure_settings):
    with TestClient(app) as client:
        reg = {"vehicle_id": "V_A", **POSITION}
        assert client.post("/api/vehicles/register", json=reg).status_code == 401
        assert client.post("/api/vehicles/register", json=reg, headers={"Authorization": "Bearer wrong"}).status_code == 401
        assert client.post("/api/vehicles/register", json=reg, headers=headers("driver", "V_B")).status_code == 403
        assert client.post("/api/vehicles/register", json=reg, headers=headers("driver", "V_A")).status_code == 200

        assert client.post("/api/vehicles/V_A/location", json=POSITION, headers=headers("driver", "V_B")).status_code == 403
        assert client.post("/api/vehicles/V_A/location", json=POSITION, headers=headers("driver", "V_A")).status_code == 200
        assert client.post("/api/vehicles/V_A/fcm-token", json={"fcm_token": "synthetic"}, headers=headers("driver", "V_B")).status_code == 403
        assert client.post("/api/vehicles/V_A/fcm-token", json={"fcm_token": "synthetic"}, headers=headers("driver", "V_A")).status_code == 200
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

        mission = {"emergency_id": "AMB_A", **POSITION}
        assert client.post("/api/emergency/start", json=mission, headers=headers("driver", "V_A")).status_code == 403
        assert client.post("/api/emergency/start", json=mission, headers=headers("emergency", "AMB_B")).status_code == 403
        assert client.post("/api/emergency/start", json={**mission, "vehicle_id": "AMB_B"}, headers=headers("emergency", "AMB_A")).status_code == 403
        assert client.post("/api/emergency/start", json=mission, headers=headers("emergency", "AMB_A")).status_code == 200
        assert client.get("/api/emergency/AMB_A/corridor", headers=headers("emergency", "AMB_B")).status_code == 403
        assert client.get("/api/emergency/AMB_A/corridor", headers=headers("emergency", "AMB_A")).status_code == 200
        assert client.post("/api/emergency/AMB_A/update", json=POSITION, headers=headers("emergency", "AMB_B")).status_code == 403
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
        driver = {"vehicle_id": "V_A", "latitude": lat, "longitude": lon, "heading": 90, "speed_kmh": 30}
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
            assert client.post("/api/emergency/start", json={"emergency_id": "AMB_A", **POSITION}, headers=headers("emergency", "AMB_A")).status_code == 200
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
    validate_security_configuration()


@pytest.mark.asyncio
async def test_production_blocks_simulation_routes_and_mode_flags(isolated_db, secure_settings, monkeypatch):
    monkeypatch.setattr(secure_settings, "APP_ENV", "production")
    monkeypatch.setattr(secure_settings, "CORS_ORIGINS", "https://example.invalid")
    with TestClient(app) as client:
        assert client.get("/api/sim/status", headers=headers("operator", "OPS")).status_code == 403
        assert client.post("/api/sim/scenario", headers=headers("operator", "OPS")).status_code == 403
        assert client.post("/api/vehicles/register", json={"vehicle_id": "V_A", "is_simulated": True, **POSITION}, headers=headers("driver", "V_A")).status_code == 403
        assert client.post("/api/emergency/start", json={"emergency_id": "AMB_A", "is_simulated": True, **POSITION}, headers=headers("emergency", "AMB_A")).status_code == 403
        assert client.post("/api/emergency/start", json={"emergency_id": "AMB_A", **POSITION}, headers=headers("emergency", "AMB_A")).status_code == 200
