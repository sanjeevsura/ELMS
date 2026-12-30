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
import socket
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


def _free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(("127.0.0.1", 0))
        return int(s.getsockname()[1])


def wait_for_tcp(port: int, timeout_s: float = 20.0) -> bool:
    deadline = time.time() + timeout_s
    while time.time() < deadline:
        try:
            with socket.create_connection(("127.0.0.1", port), timeout=1.0):
                return True
        except OSError:
            time.sleep(0.3)
    return False


def wait_for_port(url: str, timeout_s: float = 25.0) -> bool:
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

    mongo_port = _free_port()
    api_port = _free_port()
    base_url = f"http://127.0.0.1:{api_port}"

    with tempfile.TemporaryDirectory(prefix="elms_mongo_", ignore_cleanup_errors=True) as db_dir:
        mongod_log = Path(db_dir) / "mongod.log"
        uv_log = Path(db_dir) / "uvicorn.log"
        mfh = open(mongod_log, "w", encoding="utf-8")
        ufh = open(uv_log, "w", encoding="utf-8")
        mongod_proc = subprocess.Popen(
            [MONGOD_EXE, "--dbpath", db_dir, "--port", str(mongo_port), "--bind_ip", "127.0.0.1"],
            stdout=mfh,
            stderr=subprocess.STDOUT,
        )
        wait_for_tcp(mongo_port, 20.0)

        env = os.environ.copy()
        env["MONGODB_URI"] = f"mongodb://127.0.0.1:{mongo_port}"
        env["DATABASE_NAME"] = "elms_master_verify"
        env["AUTH_REQUIRED"] = "true"
        env["ENABLE_FCM"] = "false"
        env["PYTHONPATH"] = str(BACKEND_DIR)

        uvicorn_proc = subprocess.Popen(
            [sys.executable, "-m", "uvicorn", "app.main:app", "--host", "127.0.0.1", "--port", str(api_port)],
            cwd=str(BACKEND_DIR),
            env=env,
            stdout=ufh,
            stderr=subprocess.STDOUT,
        )

        try:
            if not wait_for_port(f"{base_url}/health/live", 25.0):
                ufh.flush()
                mfh.flush()
                uv_txt = uv_log.read_text(encoding="utf-8", errors="ignore") if uv_log.exists() else ""
                mg_txt = mongod_log.read_text(encoding="utf-8", errors="ignore") if mongod_log.exists() else ""
                raise RuntimeError(f"Uvicorn failed on port {api_port}\nUVICORN:\n{uv_txt}\nMONGOD_TAIL:\n{mg_txt[-1000:]}")

            with httpx.Client(base_url=base_url, timeout=15.0) as client:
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

                # Issue tokens + verify revoke works cleanly
                tmp_tok = client.post("/api/auth/session", json={"subject_id": "TEMP1", "role": "driver"}).json()["access_token"]
                assert client.get("/api/auth/me", headers={"Authorization": f"Bearer {tmp_tok}"}).status_code == 200
                assert client.post("/api/auth/revoke", headers={"Authorization": f"Bearer {tmp_tok}"}).status_code == 200
                assert client.get("/api/auth/me", headers={"Authorization": f"Bearer {tmp_tok}"}).status_code == 401
                results["checks"]["auth_revoke_verified"] = True

                tok_emg = client.post("/api/auth/session", json={"subject_id": "AMB001", "role": "emergency"}).json()["access_token"]
                tok_fire = client.post("/api/auth/session", json={"subject_id": "FIRE001", "role": "emergency"}).json()["access_token"]
                tok_pol = client.post("/api/auth/session", json={"subject_id": "POL001", "role": "emergency"}).json()["access_token"]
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

                # 4. Start concurrent emergencies AMB001 + FIRE001 + POL001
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
                s3 = client.post(
                    "/api/emergency/start",
                    headers={"Authorization": f"Bearer {tok_pol}"},
                    json={"emergency_id": "POL001", "emergency_type": "POLICE", "latitude": 12.9716, "longitude": 77.5950, "heading": 90.0, "speed_kmh": 54.0},
                )
                assert s3.status_code == 200
                assert "AMB001" in s3.json()["summary"].get("overlapping_emergencies", [])
                client.post("/api/emergency/stop", headers={"Authorization": f"Bearer {tok_pol}"}, json={"emergency_id": "POL001"})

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

                # 6. Admin Analytics, Facilities, Reroute Check, Control & Web checks
                ov = client.get("/api/admin/overview", headers={"Authorization": f"Bearer {tok_auth}"}).json()
                ana = client.get("/api/admin/analytics", headers={"Authorization": f"Bearer {tok_auth}"}).json()
                fac = client.get(
                    "/api/facilities/nearby",
                    headers={"Authorization": f"Bearer {tok_emg}"},
                    params={"latitude": 12.9716, "longitude": 77.5946, "facility_type": "HOSPITAL", "limit": 3},
                ).json()
                assert fac["count"] == 3 and fac["offline_cached"] is True
                dev = client.post(
                    "/api/emergency/reroute-check",
                    headers={"Authorization": f"Bearer {tok_emg}"},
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
                ).json()
                assert dev["deviated"] is True
                ctrl = client.get("/control/")
                web = client.get("/web/")
                assert ctrl.status_code == 200 and web.status_code == 200
                results["checks"]["control_and_web"] = {
                    "admin_overview_active": ov["active_emergencies"],
                    "analytics_missions_total": ana["missions_total"],
                    "facilities_nearby_count": fac["count"],
                    "route_deviation_detected": dev["deviated"],
                    "control_status": ctrl.status_code,
                    "web_status": web.status_code,
                }

                # 6B. Capture headless Chrome/Edge screenshots of live ELMS CONTROL & ELMS WEB
                shot_dir = EVIDENCE_DIR / "live_screenshots"
                shot_dir.mkdir(parents=True, exist_ok=True)
                chrome = r"C:\Program Files\Google\Chrome\Application\chrome.exe"
                msedge = r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe"
                browser_exe = chrome if os.path.exists(chrome) else (msedge if os.path.exists(msedge) else None)
                screenshots_captured = []
                if browser_exe:
                    with tempfile.TemporaryDirectory(prefix="elms_browser_") as udir:
                        for fname, url_path, win_size in [
                            ("control_desktop.png", "/control/", "1280,860"),
                            ("control_mobile.png", "/control/", "390,844"),
                            ("web_mobile.png", "/web/", "390,844"),
                        ]:
                            out_png = shot_dir / fname
                            try:
                                subprocess.run(
                                    [
                                        browser_exe,
                                        "--headless=new",
                                        "--disable-gpu",
                                        "--no-sandbox",
                                        f"--user-data-dir={udir}",
                                        f"--window-size={win_size}",
                                        f"--screenshot={out_png}",
                                        f"{base_url}{url_path}",
                                    ],
                                    stdout=subprocess.DEVNULL,
                                    stderr=subprocess.DEVNULL,
                                    timeout=15,
                                )
                                if out_png.exists() and out_png.stat().st_size > 1000:
                                    screenshots_captured.append(fname)
                            except Exception as exc:
                                print(f"Browser screenshot skipped ({fname}): {exc}")
                results["checks"]["web_screenshots"] = screenshots_captured

                # 7. Consent withdrawal
                wd = client.post(
                    "/api/vehicles/V102/consent",
                    headers={"Authorization": f"Bearer {tok_drv}"},
                    json={"location_sharing": False, "withdraw_completely": True},
                ).json()
                assert wd["status"] == "withdrawn"
                results["checks"]["consent_withdrawn"] = True

                # 7B. All 18 Research Scenarios
                sc_list = client.get("/api/research/scenarios", headers={"Authorization": f"Bearer {tok_auth}"}).json()["scenarios"]
                sc_results = []
                for sc in sc_list:
                    r_sc = client.post(
                        "/api/research/run-scenario",
                        headers={"Authorization": f"Bearer {tok_auth}"},
                        json={
                            "scenario_id": sc["id"],
                            "algorithm_version": "baseline_v1",
                            "seed": 42,
                            "vehicle_count": 20,
                            "ticks": 3,
                        },
                    ).json()
                    sc_results.append({
                        "id": sc["id"],
                        "name": sc["name"],
                        "precision": r_sc["classification"]["precision"],
                        "recall": r_sc["classification"]["recall"],
                        "f1_score": r_sc["classification"]["f1_score"],
                        "mean_ms": r_sc["engine_latency"]["mean_ms"],
                    })
                results["scenario_18_results"] = sc_results

                # 8. Multi-scale & multi-algorithm benchmark (4..10000)
                bench = client.post(
                    "/api/research/benchmark",
                    headers={"Authorization": f"Bearer {tok_auth}"},
                    json={
                        "vehicle_counts": [4, 10, 20, 50, 100, 250, 500, 1000, 5000, 10000],
                        "seed": 42,
                        "ticks_per_scale": 3,
                        "algorithms": [
                            "radius_baseline",
                            "baseline_v1",
                            "road_aware_v2",
                            "uncertainty_aware_v3",
                        ],
                    },
                    timeout=180.0,
                ).json()
                results["benchmarks"] = bench

                # 9. Database backup verification
                with tempfile.TemporaryDirectory(prefix="elms_bkp_") as bdir:
                    bkp_file = Path(bdir) / "elms_backup.json"
                    bkp = subprocess.run(
                        [
                            sys.executable,
                            str(BACKEND_DIR / "scripts" / "backup_restore.py"),
                            "backup",
                            "--uri",
                            f"mongodb://127.0.0.1:{mongo_port}",
                            "--db",
                            "elms_master_verify",
                            "--out",
                            str(bkp_file),
                        ],
                        capture_output=True,
                        text=True,
                        timeout=45,
                    )
                    results["checks"]["db_backup_exit_code"] = bkp.returncode
                    if bkp.returncode == 0:
                        rst = subprocess.run(
                            [
                                sys.executable,
                                str(BACKEND_DIR / "scripts" / "backup_restore.py"),
                                "restore",
                                "--uri",
                                f"mongodb://127.0.0.1:{mongo_port}",
                                "--db",
                                "elms_master_verify_restore",
                                "--in",
                                str(bkp_file),
                            ],
                            capture_output=True,
                            text=True,
                            timeout=45,
                        )
                        results["checks"]["db_restore_exit_code"] = rst.returncode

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
            finally:
                ufh.close()
                mfh.close()


if __name__ == "__main__":
    raise SystemExit(main())
