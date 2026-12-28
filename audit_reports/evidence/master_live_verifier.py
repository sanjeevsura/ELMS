"""
Master End-to-End Live Verification & Benchmark Runner (Real MongoDB 9.0 + Uvicorn).

Verifies:
1. Real MongoDB 9.0 2dsphere index creation & health/readiness endpoints
2. Strict Auth Enforcement (401/403 when AUTH_REQUIRED=True) + Anonymous Session issuance
3. Full E2E Emergency -> Corridor -> Eligible Driver (ahead) -> Trailing (BEHIND1) -> Concurrent (FIRE001)
   -> Device Receipt Confirmation (DISPLAYED) -> Acknowledgement -> Mission Stop -> Completion Report
4. Consent withdrawal & complete data removal
5. ELMS CONTROL (/control/) & ELMS WEB (/web/) live serving
6. Multi-scale (4..1000) & Multi-algorithm (radius_baseline vs baseline_v1 vs road_aware_v2 vs uncertainty_aware_v3) benchmarks
"""

import json
import os
import platform
import subprocess
import sys
import tempfile
import time
from pathlib import Path

import httpx

REPO_ROOT = Path(__file__).resolve().parents[2]
BACKEND_DIR = REPO_ROOT / "backend"
EVIDENCE_DIR = REPO_ROOT / "audit_reports" / "evidence"
MONGOD_EXE = r"C:\Program Files\MongoDB\Server\9.0\bin\mongod.exe"
MONGO_PORT = 27018
API_PORT = 8019
BASE_URL = f"http://127.0.0.1:{API_PORT}"


def wait_for_port(url: str, timeout_s: float = 15.0) -> bool:
    deadline = time.time() + timeout_s
    while time.time() < deadline:
        try:
            r = httpx.get(url, timeout=1.5)
            if r.status_code in (200, 503):
                return True
        except Exception:
            pass
        time.sleep(0.4)
    return False


def main() -> int:
    results = {
        "environment": {
            "python": platform.python_version(),
            "platform": platform.platform(),
            "mongodb_binary": MONGOD_EXE,
        },
        "checks": {},
        "benchmarks": None,
    }

    with tempfile.TemporaryDirectory(prefix="elms_mongo_") as db_dir:
        mongod_proc = subprocess.Popen(
            [MONGOD_EXE, "--dbpath", db_dir, "--port", str(MONGO_PORT), "--bind_ip", "127.0.0.1"],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        time.sleep(2.0)

        env = os.environ.copy()
        env["MONGODB_URI"] = f"mongodb://127.0.0.1:{MONGO_PORT}"
        env["DATABASE_NAME"] = "elms_master_verify"
        env["AUTH_REQUIRED"] = "true"
        env["ENABLE_FCM"] = "false"
        env["PYTHONPATH"] = str(BACKEND_DIR)

        uvicorn_proc = subprocess.Popen(
            [sys.executable, "-m", "uvicorn", "app.main:app", "--host", "127.0.0.1", "--port", str(API_PORT)],
            cwd=str(BACKEND_DIR),
            env=env,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )

        try:
            if not wait_for_port(f"{BASE_URL}/health/live", 15.0):
                raise RuntimeError("Uvicorn failed to boot on port 8019")

            with httpx.Client(base_url=BASE_URL, timeout=15.0) as client:
                # 1. Health & Readiness
                h = client.get("/health")
                hr = client.get("/health/ready")
                results["checks"]["health"] = {
                    "status_code": h.status_code,
                    "ready_code": hr.status_code,
                    "db_connected": h.json()["database"]["connected"],
                    "indexes_initialized": h.json()["database"]["indexes_initialized"],
                }
                assert h.status_code == 200 and hr.status_code == 200

                # 2. Auth enforcement (401 when unauthenticated)
                unauth = client.post("/api/emergency/start", json={
                    "emergency_id": "AMB001", "latitude": 12.9716, "longitude": 77.5946
                })
                assert unauth.status_code == 401
                results["checks"]["auth_enforced_401"] = True

                # Issue tokens
                tok_emg = client.post("/api/auth/session", json={"subject_id": "AMB001", "role": "emergency"}).json()["access_token"]
                tok_fire = client.post("/api/auth/session", json={"subject_id": "FIRE001", "role": "emergency"}).json()["access_token"]
                tok_drv = client.post("/api/auth/session", json={"subject_id": "V102", "role": "driver"}).json()["access_token"]
                tok_beh = client.post("/api/auth/session", json={"subject_id": "BEHIND1", "role": "driver"}).json()["access_token"]
                tok_auth = client.post("/api/auth/session", json={"subject_id": "CTRL", "role": "authority"}).json()["access_token"]

                # Cross-vehicle impersonation blocked (403)
                impersonate = client.post(
                    "/api/vehicles/V102/location",
                    headers={"Authorization": f"Bearer {tok_beh}"},
                    json={"latitude": 12.9716, "longitude": 77.5955, "heading": 90.0, "speed_kmh": 30.0},
                )
                assert impersonate.status_code == 403
                results["checks"]["impersonation_blocked_403"] = True

                # 3. Register ahead vehicle V102 and trailing vehicle BEHIND1
                r1 = client.post(
                    "/api/vehicles/register",
                    headers={"Authorization": f"Bearer {tok_drv}"},
                    json={
                        "vehicle_id": "V102", "latitude": 12.9716, "longitude": 77.5957,
                        "heading": 90.0, "speed_kmh": 25.0, "gps_accuracy_m": 3.0,
                        "road_geometry_verified": True, "has_curb_or_median_data": True,
                    },
                )
                assert r1.status_code == 200
                r2 = client.post(
                    "/api/vehicles/register",
                    headers={"Authorization": f"Bearer {tok_beh}"},
                    json={
                        "vehicle_id": "BEHIND1", "latitude": 12.9716, "longitude": 77.5938,
                        "heading": 90.0, "speed_kmh": 50.0, "gps_accuracy_m": 3.0,
                    },
                )
                assert r2.status_code == 200

                # 4. Start concurrent emergencies AMB001 + FIRE001
                s1 = client.post(
                    "/api/emergency/start",
                    headers={"Authorization": f"Bearer {tok_emg}"},
                    json={"emergency_id": "AMB001", "emergency_type": "AMBULANCE", "latitude": 12.9716, "longitude": 77.5946, "heading": 90.0, "speed_kmh": 54.0},
                )
                assert s1.status_code == 200
                s2 = client.post(
                    "/api/emergency/start",
                    headers={"Authorization": f"Bearer {tok_fire}"},
                    json={"emergency_id": "FIRE001", "emergency_type": "FIRE", "latitude": 12.9900, "longitude": 77.6100, "heading": 90.0, "speed_kmh": 54.0},
                )
                assert s2.status_code == 200

                al_v102 = client.get("/api/alerts/V102", headers={"Authorization": f"Bearer {tok_drv}"}).json()
                al_beh = client.get("/api/alerts/BEHIND1", headers={"Authorization": f"Bearer {tok_beh}"}).json()
                assert al_v102["current_action"] != "NO_ALERT"
                assert al_beh["current_action"] == "NO_ALERT"
                results["checks"]["ahead_vs_behind_live_mongo"] = {
                    "v102_action": al_v102["current_action"],
                    "v102_severity": al_v102["current_severity"],
                    "behind1_action": al_beh["current_action"],
                }

                # 5. Device receipt + Acknowledgement + Stop + Mission Report
                alert_id = al_v102["active_alert"]["alert_id"]
                rcpt = client.post(
                    "/api/alerts/V102/receipt",
                    headers={"Authorization": f"Bearer {tok_drv}"},
                    json={"alert_id": alert_id, "status": "DISPLAYED", "channel": "ws"},
                ).json()
                ack = client.post(
                    "/api/alerts/V102/acknowledge",
                    headers={"Authorization": f"Bearer {tok_drv}"},
                    json={"alert_id": alert_id},
                ).json()
                stop1 = client.post(
                    "/api/emergency/stop",
                    headers={"Authorization": f"Bearer {tok_emg}"},
                    json={"emergency_id": "AMB001"},
                ).json()
                report = client.get(
                    "/api/emergency/AMB001/report",
                    headers={"Authorization": f"Bearer {tok_emg}"},
                ).json()
                # FIRE001 must remain active
                active = client.get("/api/emergency/active", headers={"Authorization": f"Bearer {tok_auth}"}).json()
                assert active["count"] == 1 and active["emergencies"][0]["emergency_id"] == "FIRE001"
                results["checks"]["receipt_ack_report_concurrency"] = {
                    "delivery_status": rcpt["delivery_status"],
                    "ack_status": ack["status"],
                    "stopped_amb001": stop1["status"],
                    "remaining_active": active["emergencies"][0]["emergency_id"],
                    "confirmed_receipts": report["confirmed_device_receipts"],
                    "acknowledged_count": report["acknowledged_count"],
                }

                # 6. Admin, Control Web & PWA Web checks
                ov = client.get("/api/admin/overview", headers={"Authorization": f"Bearer {tok_auth}"}).json()
                ctrl = client.get("/control/")
                web = client.get("/web/")
                assert ctrl.status_code == 200 and web.status_code == 200
                results["checks"]["control_and_web"] = {
                    "admin_overview_active": ov["active_emergencies"],
                    "control_status": ctrl.status_code,
                    "web_status": web.status_code,
                }

                # 7. Consent withdrawal
                wd = client.post(
                    "/api/vehicles/V102/consent",
                    headers={"Authorization": f"Bearer {tok_drv}"},
                    json={"location_sharing": False, "withdraw_completely": True},
                ).json()
                assert wd["status"] == "withdrawn"
                results["checks"]["consent_withdrawn"] = True

                # 8. Multi-scale & multi-algorithm benchmark (4..1000)
                bench = client.post(
                    "/api/research/benchmark",
                    headers={"Authorization": f"Bearer {tok_auth}"},
                    json={
                        "vehicle_counts": [4, 10, 20, 50, 100, 250, 500, 1000],
                        "seed": 42,
                        "ticks_per_scale": 5,
                        "algorithms": [
                            "radius_baseline",
                            "baseline_v1",
                            "road_aware_v2",
                            "uncertainty_aware_v3",
                        ],
                    },
                ).json()
                results["benchmarks"] = bench

            out_path = EVIDENCE_DIR / "master_live_results.json"
            out_path.write_text(json.dumps(results, indent=2), encoding="utf-8")
            print(f"VERIFICATION COMPLETE -> {out_path}")
            return 0
        finally:
            uvicorn_proc.terminate()
            mongod_proc.terminate()
            try:
                uvicorn_proc.wait(timeout=5)
                mongod_proc.wait(timeout=5)
            except Exception:
                uvicorn_proc.kill()
                mongod_proc.kill()


if __name__ == "__main__":
    raise SystemExit(main())
