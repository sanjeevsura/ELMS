"""Opt-in real MongoDB + actual localhost HTTP/WS integration smoke test.

Set ELMS_TEST_LOCAL_MONGO_PORT to a disposable loopback MongoDB instance.
Always creates its own randomly named database, never reads existing ones.
No Atlas, production credentials, device, GPS or Firebase calls.
"""
from __future__ import annotations

import hashlib
import json
import os
from pathlib import Path
import secrets
import socket
import subprocess
import sys
import time

import httpx
import pytest
from pymongo import MongoClient
from websockets.sync.client import connect

from app.utils.geo_utils import destination_point
from app.utils.time_utils import utc_iso


def _free_port():
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


def test_real_mongo_socket_receipt_and_privacy_lifecycle(tmp_path):
    port_text = os.environ.get("ELMS_TEST_LOCAL_MONGO_PORT")
    if not port_text:
        pytest.skip("Set ELMS_TEST_LOCAL_MONGO_PORT to run against disposable local MongoDB")
    assert port_text.isdecimal() and 1024 <= int(port_text) <= 65535
    mongo_uri = f"mongodb://127.0.0.1:{int(port_text)}/?directConnection=true"
    db_name = "elms_isolated_test_" + secrets.token_hex(12)
    tokens = {
        "driver": {"V_TEST": secrets.token_urlsafe(32), "V_OTHER": secrets.token_urlsafe(32)},
        "emergency": {"AMB_TEST": secrets.token_urlsafe(32)},
        "operator": {"OPS_TEST": secrets.token_urlsafe(32)},
    }
    digests = {role: {id_: hashlib.sha256(token.encode()).hexdigest()
                      for id_, token in identities.items()} for role, identities in tokens.items()}
    app_port = _free_port()
    backend = Path(__file__).resolve().parents[1]
    env = dict(os.environ, APP_ENV="production", AUTH_REQUIRED="true",
               AUTH_CREDENTIAL_HASHES=json.dumps(digests), AUTH_EMERGENCY_TYPES=json.dumps({"AMB_TEST": "AMBULANCE"}), CORS_ORIGINS="",
               MONGODB_URI=mongo_uri, DATABASE_NAME=db_name, ENABLE_FCM="false",
               EXPORT_DIR=str(tmp_path / "exports"), LOG_DIR=str(tmp_path / "logs"))
    base = f"http://127.0.0.1:{app_port}"
    wsbase = f"ws://127.0.0.1:{app_port}"
    mongo = MongoClient(mongo_uri, serverSelectionTimeoutMS=3000)
    assert mongo.admin.command("ping")["ok"] == 1
    assert not list(mongo.list_databases(filter={"name": db_name}, nameOnly=True))

    def auth(role, id_):
        return {"Authorization": f"Bearer {tokens[role][id_]}"}

    def post(client, path, data, headers, status=200):
        response = client.post(path, json=data, headers=headers)
        assert response.status_code == status, (path, response.status_code, response.text)
        return response.json()

    def get(client, path, headers, status=200, params=None):
        response = client.get(path, headers=headers, params=params)
        assert response.status_code == status, (path, response.status_code, response.text)
        return response.json()

    def recv(peer):
        return json.loads(peer.recv(timeout=5))

    # Use an actual server process, not ASGI TestClient and never an external listener.
    with (tmp_path / "uvicorn.log").open("w+", encoding="utf-8") as logfile:
        proc = subprocess.Popen(
            [sys.executable, "-m", "uvicorn", "app.main:app", "--host", "127.0.0.1",
             "--port", str(app_port), "--workers", "1"],
            cwd=backend, env=env, stdout=logfile, stderr=subprocess.STDOUT,
        )
        try:
            with httpx.Client(base_url=base, timeout=5, trust_env=False) as client:
                deadline = time.monotonic() + 20
                while True:
                    if proc.poll() is not None or time.monotonic() >= deadline:
                        logfile.seek(0)
                        pytest.fail("Local server failed readiness: " + logfile.read()[-4000:])
                    try:
                        health = client.get("/health").json()
                        if health.get("status") == "ok":
                            break
                    except (httpx.HTTPError, ValueError):
                        pass
                    time.sleep(.15)
                assert health["authentication_required"] is True
                assert health["database"] == {"connected": True, "indexes_initialized": True}
                db = mongo[db_name]
                assert db.vehicles.index_information()["vehicles_location_2dsphere"]["key"] == [("location", "2dsphere")]
                driver = auth("driver", "V_TEST")
                other = auth("driver", "V_OTHER")
                mission = auth("emergency", "AMB_TEST")
                operator = auth("operator", "OPS_TEST")

                origin = (10.0, 78.0)  # arbitrary synthetic fixture
                lat, lon = destination_point(*origin, 90, 130)
                lat, lon = destination_point(lat, lon, 0, 1)
                far_lat, far_lon = destination_point(*origin, 90, 1800)
                session = secrets.token_hex(16)
                other_session = secrets.token_hex(16)
                pos = {"latitude": lat, "longitude": lon, "heading": 90, "speed_kmh": 30}
                join = {"vehicle_id": "V_TEST", **pos, "participation_id": session,
                        "participation_consent": True, "client_timestamp": utc_iso()}
                post(client, "/api/vehicles/register", join, other, 403)
                post(client, "/api/vehicles/register", {**join, "participation_consent": False}, driver, 400)
                assert post(client, "/api/vehicles/register", join, driver)["participation_id"] == session
                post(client, "/api/vehicles/register", {
                    **join, "vehicle_id": "V_OTHER", "latitude": far_lat, "longitude": far_lon,
                    "participation_id": other_session, "client_timestamp": utc_iso(),
                }, other)

                params = {"latitude": origin[0], "longitude": origin[1], "radius_m": 500}
                nearby = get(client, "/api/vehicles/nearby", operator, params=params)
                assert [v["vehicle_id"] for v in nearby["vehicles"]] == ["V_TEST"]
                # Actual indexed $nearSphere operation, not mongomock fallback.
                direct = list(db.vehicles.find({"location": {"$nearSphere": {
                    "$geometry": {"type": "Point", "coordinates": [origin[1], origin[0]]},
                    "$maxDistance": 500,
                }}}))
                assert [v["vehicle_id"] for v in direct] == ["V_TEST"]

                with connect(wsbase + "/ws/driver/V_TEST", sock=socket.create_connection(("127.0.0.1", app_port), timeout=5), open_timeout=5) as target, \
                     connect(wsbase + "/ws/driver/V_OTHER", additional_headers=other, sock=socket.create_connection(("127.0.0.1", app_port), timeout=5), open_timeout=5) as unrelated:
                    target.send(json.dumps({"type": "AUTH", "token": tokens["driver"]["V_TEST"]}))
                    assert recv(target)["event"] == "CONNECTION_ACK"
                    assert recv(unrelated)["event"] == "CONNECTION_ACK"
                    mission_pos = {"latitude": origin[0], "longitude": origin[1],
                                   "heading": 90, "speed_kmh": 54}
                    started = post(client, "/api/emergency/start", {
                        **mission_pos, "emergency_id": "AMB_TEST", "client_timestamp": utc_iso(),
                    }, mission)
                    assert started["status"] == "ACTIVE"
                    event = recv(target)
                    assert event["event"] == "TARGETED_ALERT" and event["vehicle_id"] == "V_TEST"
                    assert event["payload"]["action"] == "MOVE_LEFT_WHEN_SAFE"
                    unrelated.send(json.dumps({"type": "PING"}))
                    assert recv(unrelated)["event"] == "PONG"
                    alert_id = event["payload"]["alert_id"]
                    assert db.alerts.count_documents({"vehicle_id": "V_TEST"}) == 1
                    get(client, "/api/alerts/V_TEST", other, 403)
                    receipt = post(client, "/api/alerts/V_TEST/acknowledge", {"alert_id": alert_id}, driver)
                    assert receipt["status"] == "acknowledged" and receipt["alert_id"] == alert_id
                    assert post(client, "/api/alerts/V_TEST/acknowledge", {"alert_id": alert_id}, driver)["already_acknowledged"]
                    assert db.acknowledgements.count_documents({"alert_id": alert_id}) == 1
                    assert get(client, "/api/alerts/V_TEST", driver)["history"][0]["acknowledged"]
                    update = post(client, "/api/emergency/AMB_TEST/update", {
                        **mission_pos, "client_timestamp": utc_iso(),
                    }, mission)
                    assert update["dispatched_alerts"] == []
                    assert db.alerts.count_documents({"vehicle_id": "V_TEST"}) == 1

                    paused = post(client, "/api/emergency/AMB_TEST/pause", {}, mission)
                    assert paused["pause_generation"]
                    corridor = get(client, "/api/emergency/AMB_TEST/corridor", mission)
                    assert corridor["telemetry_status"] == "PAUSED"
                    assert not corridor.get("predicted_path")
                    post(client, "/api/emergency/AMB_TEST/update", {
                        **mission_pos, "client_timestamp": utc_iso(),
                    }, mission, 400)
                    post(client, "/api/emergency/AMB_TEST/update", {
                        **mission_pos, "client_timestamp": utc_iso(),
                        "resume_generation": paused["pause_generation"],
                    }, mission)
                    assert get(client, "/api/emergency/AMB_TEST/corridor", mission)["telemetry_status"] == "FRESH"

                    post(client, "/api/vehicles/V_TEST/leave", {"participation_id": session}, driver)
                    doc = db.vehicles.find_one({"vehicle_id": "V_TEST"})
                    assert doc["participation_active"] is False
                    assert "location" not in doc and "fcm_token" not in doc
                    assert db.guidance_decisions.count_documents({"vehicle_id": "V_TEST"}) == 0
                    post(client, "/api/vehicles/V_TEST/location", {
                        **pos, "participation_id": session, "client_timestamp": utc_iso(),
                    }, driver, 409)
                    assert get(client, "/api/vehicles/nearby", operator, params=params)["count"] == 0
                    assert post(client, "/api/emergency/stop", {"emergency_id": "AMB_TEST"}, mission)["status"] == "STOPPED"
                    assert db.alerts.count_documents({"vehicle_id": "V_TEST"}) >= 1
        finally:
            proc.terminate()
            try:
                proc.wait(timeout=10)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait(timeout=5)
            # Drop exactly this test's random database, not any existing data.
            mongo.drop_database(db_name)
            mongo.close()
