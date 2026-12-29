"""Cloud staging policy: fail closed without touching real emergency data."""
import hashlib
import json

import pytest
from fastapi.testclient import TestClient
from pydantic import SecretStr

from app.config import get_settings
from app.main import app
from app.security import auth_enabled, validate_security_configuration
from app.utils.time_utils import utc_iso

TEST_TOKEN = "staging-test-only-" + "x" * 40
TEST_DRIVER_TOKEN = "staging-driver-only-" + "y" * 40
TEST_HASHES = {"emergency": {"STG_FIRE001": hashlib.sha256(TEST_TOKEN.encode()).hexdigest()},
               "driver": {"STG_DRIVER001": hashlib.sha256(TEST_DRIVER_TOKEN.encode()).hexdigest()}}


@pytest.fixture
def staging(monkeypatch):
    cfg = get_settings()
    changes = {
        "APP_ENV": "staging", "AUTH_REQUIRED": True,
        "AUTH_CREDENTIAL_HASHES": SecretStr(json.dumps(TEST_HASHES)),
        "AUTH_EMERGENCY_TYPES": '{"STG_FIRE001":"FIRE"}',
        "DATABASE_NAME": "elms_staging",
        # Never resolved; isolated_db is an in-process mock.
        "MONGODB_URI": "mongodb+srv://staging:synthetic-only@example.mongodb.net/?tls=true",
        "CORS_ORIGINS": "https://elms-staging.invalid",
    }
    for key, value in changes.items():
        monkeypatch.setattr(cfg, key, value)
    return cfg


@pytest.mark.parametrize("name,value,message", [
    ("AUTH_REQUIRED", False, "AUTH_REQUIRED"),
    ("CORS_ORIGINS", "*", "CORS"),
    ("DATABASE_NAME", "elms_database", "isolated elms_staging"),
    ("MONGODB_URI", "mongodb://127.0.0.1:27017", "TLS MongoDB Atlas"),
    ("MONGODB_URI", "mongodb+srv://u:p@x.mongodb.net/?tls=false", "TLS MongoDB Atlas"),
    ("MONGODB_URI", "mongodb+srv://u:p@x.mongodb.net/?tlsAllowInvalidCertificates=true", "TLS MongoDB Atlas"),
    ("AUTH_EMERGENCY_TYPES", "{}", "cover"),
    ("AUTH_CREDENTIAL_HASHES", SecretStr('{"driver":{"V102":"' + 'a'*64 + '"}}'), "STG_"),
])
def test_hosted_staging_configuration_refuses_unsafe_inputs(staging, monkeypatch, name, value, message):
    assert auth_enabled()
    validate_security_configuration()
    monkeypatch.setattr(staging, name, value)
    assert auth_enabled()
    with pytest.raises(RuntimeError, match=message):
        validate_security_configuration()


@pytest.mark.asyncio
async def test_staging_readiness_authentication_and_assigned_agency(isolated_db, staging):
    bearer = {"Authorization": f"Bearer {TEST_TOKEN}"}
    driver = {"Authorization": f"Bearer {TEST_DRIVER_TOKEN}"}
    mission = {"emergency_id":"STG_FIRE001", "latitude":12.9716, "longitude":77.5946,
               "heading":90, "speed_kmh":0, "client_timestamp":utc_iso(), "emergency_type":"FIRE"}
    with TestClient(app) as client:
        assert client.get("/ready").status_code == 200
        health = client.get("/health").json()
        assert health["deployment_mode"] == "staging"
        assert health["road_use_validated"] is False
        assert health["authentication_required"] is True
        assert "database_name" not in health["database"]
        assert client.post("/api/emergency/start", json=mission).status_code == 401
        assert client.post("/api/emergency/start", json=mission, headers=driver).status_code == 403
        assert client.post("/api/emergency/start", json={**mission, "emergency_type":"POLICE"}, headers=bearer).status_code == 403
        assert client.post("/api/emergency/start", json={**mission, "is_simulated":True}, headers=bearer).status_code == 403
        assert client.post("/api/emergency/start", json=mission, headers=bearer).status_code == 200
        assert client.post("/api/emergency/stop", json={"emergency_id":"STG_FIRE001"}, headers=bearer).status_code == 200
        isolated_db.indexes_initialized = False
        assert client.get("/ready").status_code == 503
        assert client.get("/ready").json() == {"status":"not_ready"}
