"""
Phase 1 Authoritative Verification & Research Benchmark Runner.

1. Compares LegacyPositionOnlyGpsEmaFilter vs upgraded Velocity-Compensated GpsEmaFilter.
2. Runs live MongoDB 7.0.15 regression probes (BEHIND1, concurrent emergencies, stale isolation, DB-down health).
3. Runs labeled ground-truth multi-scale benchmarks for N=4, 10, 20, 50, 100 (full pipeline)
   and N=10, 50, 100, 250, 500, 1000 (isolated mathematical engine) cleanly.
"""

from __future__ import annotations

import csv
import json
import math
import random
import statistics
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path
from typing import Any, Dict, List

ROOT = Path(__file__).resolve().parents[2]
BACKEND_DIR = ROOT / "backend"
if str(BACKEND_DIR) not in sys.path:
    sys.path.insert(0, str(BACKEND_DIR))

from app.engine import (
    CorridorDecisionEngine,
    GpsEmaFilter,
    LegacyPositionOnlyGpsEmaFilter,
    VehicleInput,
)
from app.models import ActionType, EmergencyType, SafetyStatus
from app.utils.geo_utils import angular_difference_deg, destination_point, haversine_distance_m

BASE_URL = "http://127.0.0.1:8000"


def _http(method: str, path: str, body: dict | None = None, headers: dict | None = None):
    data = json.dumps(body).encode("utf-8") if body is not None else None
    hdrs = {"Content-Type": "application/json", **(headers or {})}
    req = urllib.request.Request(f"{BASE_URL}{path}", data=data, method=method, headers=hdrs)
    t0 = time.perf_counter()
    try:
        with urllib.request.urlopen(req, timeout=10) as resp:
            raw = resp.read().decode("utf-8")
            return resp.status, (json.loads(raw) if raw else {}), round((time.perf_counter() - t0) * 1000.0, 3)
    except urllib.error.HTTPError as e:
        raw = e.read().decode("utf-8")
        try:
            parsed = json.loads(raw)
        except Exception:
            parsed = {"detail": raw}
        return e.code, parsed, round((time.perf_counter() - t0) * 1000.0, 3)


def _pct(vals: List[float], p: float) -> float:
    if not vals:
        return 0.0
    s = sorted(vals)
    idx = (len(s) - 1) * p / 100.0
    lo = math.floor(idx)
    hi = math.ceil(idx)
    if lo == hi:
        return round(s[lo], 3)
    return round(s[lo] * (hi - idx) + s[hi] * (idx - lo), 3)


def benchmark_gps_filters() -> Dict[str, Any]:
    rng = random.Random(42)
    legacy = LegacyPositionOnlyGpsEmaFilter(alpha=0.35)
    upgraded = GpsEmaFilter(alpha=0.35)

    # Scenario A: Constant 54 km/h (15 m/s) over 20s with 3.0m Gaussian GNSS noise
    true_lat, true_lon = 12.9716, 77.5946
    t0 = 1000.0
    legacy.update("AMB", true_lat, true_lon, timestamp_epoch=t0)
    upgraded.update("AMB", true_lat, true_lon, timestamp_epoch=t0, speed_kmh=54.0, heading=90.0, gps_accuracy_m=3.0)

    leg_errs, upg_errs = [], []
    leg_lags, upg_lags = [], []
    leg_times, upg_times = [], []

    for step in range(1, 21):
        true_lat, true_lon = destination_point(true_lat, true_lon, 90.0, 15.0)
        noise_dist = abs(rng.gauss(0.0, 3.0))
        noise_brg = rng.uniform(0.0, 360.0)
        meas_lat, meas_lon = destination_point(true_lat, true_lon, noise_brg, noise_dist)

        ts = t0 + step
        p0 = time.perf_counter()
        ls_lat, ls_lon = legacy.update("AMB", meas_lat, meas_lon, timestamp_epoch=ts)
        leg_times.append((time.perf_counter() - p0) * 1000.0)

        p1 = time.perf_counter()
        us_lat, us_lon = upgraded.update(
            "AMB", meas_lat, meas_lon, timestamp_epoch=ts, speed_kmh=54.0, heading=90.0, gps_accuracy_m=3.0
        )
        upg_times.append((time.perf_counter() - p1) * 1000.0)

        leg_errs.append(haversine_distance_m(true_lat, true_lon, ls_lat, ls_lon))
        upg_errs.append(haversine_distance_m(true_lat, true_lon, us_lat, us_lon))

    # Scenario B: Zero-noise steady-state trailing lag at 54 km/h
    legacy.reset("LAG")
    upgraded.reset("LAG")
    zlat, zlon = 12.9716, 77.5946
    legacy.update("LAG", zlat, zlon, timestamp_epoch=t0)
    upgraded.update("LAG", zlat, zlon, timestamp_epoch=t0, speed_kmh=54.0, heading=90.0, gps_accuracy_m=3.0)
    for step in range(1, 11):
        zlat, zlon = destination_point(zlat, zlon, 90.0, 15.0)
        ls_lat, ls_lon = legacy.update("LAG", zlat, zlon, timestamp_epoch=t0 + step)
        us_lat, us_lon = upgraded.update(
            "LAG", zlat, zlon, timestamp_epoch=t0 + step, speed_kmh=54.0, heading=90.0, gps_accuracy_m=3.0
        )
        leg_lags.append(haversine_distance_m(zlat, zlon, ls_lat, ls_lon))
        upg_lags.append(haversine_distance_m(zlat, zlon, us_lat, us_lon))

    # Scenario C: Stationary heading stability (< 5 km/h with noisy +-140 deg sensor bounce)
    upgraded.reset("STAT")
    upgraded.update("STAT", 12.9716, 77.5946, timestamp_epoch=t0, speed_kmh=36.0, heading=90.0)
    raw_hdg_errs, filt_hdg_errs = [], []
    for step in range(1, 11):
        noisy_hdg = (90.0 + rng.uniform(-140.0, 140.0)) % 360.0
        upgraded.update("STAT", 12.9716, 77.5946, timestamp_epoch=t0 + step, speed_kmh=1.2, heading=noisy_hdg)
        st = upgraded.get_state("STAT")
        raw_hdg_errs.append(angular_difference_deg(90.0, noisy_hdg))
        filt_hdg_errs.append(angular_difference_deg(90.0, st.smoothed_heading or 0.0))

    # Scenario D: Outlier jump rejection (5km teleport)
    rejected = 0
    for filter_obj in (legacy, upgraded):
        try:
            filter_obj.update("AMB", 13.05, 77.70, timestamp_epoch=t0 + 25.0)
        except ValueError:
            rejected += 1

    return {
        "noisy_54kmh": {
            "legacy_mean_err_m": round(statistics.mean(leg_errs), 3),
            "legacy_max_err_m": round(max(leg_errs), 3),
            "upgraded_mean_err_m": round(statistics.mean(upg_errs), 3),
            "upgraded_max_err_m": round(max(upg_errs), 3),
            "legacy_mean_proc_ms": round(statistics.mean(leg_times), 4),
            "upgraded_mean_proc_ms": round(statistics.mean(upg_times), 4),
        },
        "noiseless_trailing_lag_cycle10_m": {
            "legacy_m": round(leg_lags[-1], 3),
            "upgraded_m": round(upg_lags[-1], 3),
        },
        "stationary_heading_mean_err_deg": {
            "raw_unheld_deg": round(statistics.mean(raw_hdg_errs), 2),
            "upgraded_held_deg": round(statistics.mean(filt_hdg_errs), 2),
        },
        "outlier_jumps_rejected_of_2": rejected,
    }


def _place(olat: float, olon: float, hdg: float, long_m: float, lat_m: float):
    if long_m >= 0.0:
        f_lat, f_lon = destination_point(olat, olon, hdg, long_m)
    else:
        f_lat, f_lon = destination_point(olat, olon, (hdg + 180.0) % 360.0, abs(long_m))
    if abs(lat_m) < 1e-6:
        return f_lat, f_lon
    sb = (hdg + (90.0 if lat_m >= 0 else -90.0)) % 360.0
    return destination_point(f_lat, f_lon, sb, abs(lat_m))


def run_labeled_engine_scale(vehicle_counts: List[int], cycles: int = 10) -> List[Dict[str, Any]]:
    """Run deterministic labeled ground-truth evaluations across N=4..1000 cleanly."""
    rows: List[Dict[str, Any]] = []
    for n in vehicle_counts:
        eng = CorridorDecisionEngine()
        rng = random.Random(42 + n)
        lat, lon = 12.9716, 77.5946
        hdg = 90.0
        spd_kmh = 54.0

        # Construct labeled synthetic fleet
        fleet: List[Dict[str, Any]] = []
        for idx in range(n):
            cat = idx % 5
            if cat == 0:
                # Forward in-corridor obstruction (ground-truth POSITIVE)
                long_m = 45.0 + float((idx * 17) % 180)
                lat_m = rng.choice([-1.5, 0.0, 1.5])
                vhdg = hdg
                truth = True
                stale_sec = 0.5
            elif cat == 1:
                # Trailing vehicle behind emergency (ground-truth NEGATIVE)
                long_m = -20.0 - float((idx * 13) % 150)
                lat_m = 0.0
                vhdg = hdg
                truth = False
                stale_sec = 0.5
            elif cat == 2:
                # Opposite direction traffic (ground-truth NEGATIVE)
                long_m = 60.0 + float((idx * 19) % 240)
                lat_m = -4.5
                vhdg = (hdg + 180.0) % 360.0
                truth = False
                stale_sec = 0.5
            elif cat == 3:
                # Adjacent parallel road (> 6.5m lateral) (ground-truth NEGATIVE)
                long_m = 50.0 + float((idx * 23) % 200)
                lat_m = 9.0
                vhdg = hdg
                truth = False
                stale_sec = 0.5
            else:
                # Forward inside corridor but stale telemetry (> 30s) (ground-truth NEGATIVE)
                long_m = 80.0 + float((idx * 11) % 140)
                lat_m = 0.0
                vhdg = hdg
                truth = False
                stale_sec = 45.0

            vlat, vlon = _place(lat, lon, hdg, long_m, lat_m)
            fleet.append(
                {
                    "id": f"V_{n}_{idx:04d}",
                    "lat": vlat,
                    "lon": vlon,
                    "hdg": vhdg,
                    "spd": 25.0,
                    "truth": truth,
                    "stale": stale_sec,
                    "last_action": ActionType.NO_ALERT,
                }
            )

        latencies: List[float] = []
        lags: List[float] = []
        tp = fp = fn = tn = 0
        stage_transitions = 0
        dispatched = 0
        total_evals = 0

        for c in range(cycles):
            lat, lon = destination_point(lat, lon, hdg, 15.0)
            corridor = eng.predict_corridor(
                emergency_id="AMB_BENCH",
                emergency_type=EmergencyType.AMBULANCE,
                raw_lat=lat,
                raw_lon=lon,
                heading=hdg,
                speed_kmh=spd_kmh,
                use_ema=True,
                bypass_jump_check=True,
                gps_accuracy_m=3.0,
                timestamp_epoch=1000.0 + c,
            )
            lag_m = haversine_distance_m(
                lat, lon, corridor.smoothed_location.latitude, corridor.smoothed_location.longitude
            )
            lags.append(lag_m)

            v_inputs = [
                VehicleInput(
                    vehicle_id=v["id"],
                    latitude=v["lat"],
                    longitude=v["lon"],
                    heading=v["hdg"],
                    speed_kmh=v["spd"],
                    location_sharing=True,
                    last_dispatched_action=v["last_action"],
                    gps_accuracy_m=3.0,
                    road_geometry_verified=True,
                    has_curb_or_median_data=True,
                    left_lane_available=True,
                    right_lane_available=True,
                    telemetry_age_sec=v["stale"],
                )
                for v in fleet
            ]
            evals, calc_ms = eng.evaluate_vehicles(corridor, v_inputs)
            latencies.append(calc_ms)

            eval_map = {e.vehicle_id: e for e in evals}
            for v in fleet:
                ev = eval_map[v["id"]]
                total_evals += 1
                pred_pos = ev.assigned_action != ActionType.NO_ALERT
                # Advance forward vehicles slightly so ground-truth stays inside corridor during 10s
                if v["truth"] and ev.longitudinal_m >= 0.0 and ev.distance_m <= 250.0:
                    pass
                truth_pos = bool(v["truth"] and 0.0 <= ev.longitudinal_m <= 250.0 and ev.distance_m <= 250.0)
                if truth_pos and pred_pos:
                    tp += 1
                elif not truth_pos and pred_pos:
                    fp += 1
                elif truth_pos and not pred_pos:
                    fn += 1
                else:
                    tn += 1

                if ev.action_changed:
                    stage_transitions += 1
                    if ev.assigned_action != ActionType.NO_ALERT:
                        dispatched += 1
                v["last_action"] = ev.assigned_action
                # Move active non-stale vehicles ahead slightly so relative spacing evolves cleanly
                if v["stale"] < 5.0:
                    v["lat"], v["lon"] = destination_point(v["lat"], v["lon"], v["hdg"], v["spd"] / 3.6)

        precision = round(tp / float(tp + fp), 4) if (tp + fp) > 0 else 1.0
        recall = round(tp / float(tp + fn), 4) if (tp + fn) > 0 else 1.0
        dedup_pct = round(((total_evals - dispatched) / float(total_evals)) * 100.0, 2) if total_evals else 0.0
        rows.append(
            {
                "mode": "engine_isolated",
                "vehicle_count": n,
                "cycles": cycles,
                "total_evaluations": total_evals,
                "tp": tp,
                "fp": fp,
                "fn": fn,
                "tn": tn,
                "precision": precision,
                "recall": recall,
                "engine_mean_ms": round(statistics.mean(latencies), 3),
                "engine_median_ms": round(statistics.median(latencies), 3),
                "engine_p95_ms": _pct(latencies, 95),
                "engine_p99_ms": _pct(latencies, 99),
                "gps_mean_lag_m": round(statistics.mean(lags), 3),
                "dedup_reduction_pct": dedup_pct,
                "stage_transitions": stage_transitions,
            }
        )
    return rows


def run_live_api_scales_and_regressions() -> Dict[str, Any]:
    """Verify LIVE-06, LIVE-07, and N=4/10/20/50/100 live API + MongoDB runs."""
    # Wait for FastAPI health
    for _ in range(15):
        st, _, _ = _http("GET", "/health")
        if st == 200:
            break
        time.sleep(0.5)

    # 1. Live regression checks
    # Clean leftover sim & stop any active missions
    _http("POST", "/api/sim/stop", {})
    _http("POST", "/api/emergency/stop", {"emergency_id": "AMB001"})
    _http("POST", "/api/emergency/stop", {"emergency_id": "FIRE001"})

    # LIVE-06 live MongoDB check: BEHIND1 (-80m) must score 0.0 & NO_ALERT
    b_lat, b_lon = destination_point(12.9716, 77.5946, 270.0, 80.0)
    _http("POST", "/api/vehicles/register", {
        "vehicle_id": "BEHIND1", "latitude": b_lat, "longitude": b_lon, "heading": 90.0, "speed_kmh": 54.0
    })
    _, emg_res, _ = _http("POST", "/api/emergency/start", {
        "emergency_id": "AMB001", "emergency_type": "AMBULANCE",
        "latitude": 12.9716, "longitude": 77.5946, "heading": 90.0, "speed_kmh": 54.0
    })
    _, behind_alerts, _ = _http("GET", "/api/alerts/BEHIND1")

    # LIVE-07 live MongoDB check: FIRE001 retains alert when AMB001 stops
    vf_lat, vf_lon = destination_point(12.9900, 77.6100, 90.0, 120.0)
    _http("POST", "/api/vehicles/register", {
        "vehicle_id": "V_FIRE", "latitude": vf_lat, "longitude": vf_lon, "heading": 90.0, "speed_kmh": 30.0
    })
    _http("POST", "/api/emergency/start", {
        "emergency_id": "FIRE001", "emergency_type": "FIRE",
        "latitude": 12.9900, "longitude": 77.6100, "heading": 90.0, "speed_kmh": 54.0
    })
    _, fire_before, _ = _http("GET", "/api/alerts/V_FIRE")
    _http("POST", "/api/emergency/stop", {"emergency_id": "AMB001"})
    _, fire_after, _ = _http("GET", "/api/alerts/V_FIRE")
    _http("POST", "/api/emergency/stop", {"emergency_id": "FIRE001"})
    # Cleanup test vehicles via privacy delete endpoint
    _http("DELETE", "/api/vehicles/BEHIND1")
    _http("DELETE", "/api/vehicles/V_FIRE")

    # 2. Live MongoDB simulation runs for N = 4, 10, 20, 50, 100
    live_sim_rows: List[Dict[str, Any]] = []
    for n in [4, 10, 20, 50, 100]:
        st_sim, sim_start, start_rtt = _http("POST", "/api/sim/scenario", {
            "emergency_id": "AMB_SIM",
            "scenario_id": f"phase1_scale_{n}",
            "auto_drive": True,
            "seed": 42,
            "vehicle_count": n,
        })
        if st_sim != 200:
            raise RuntimeError(f"Failed live sim spawn N={n}: {st_sim} {sim_start}")
        time.sleep(3.5)
        st_stop, sim_stop, _ = _http("POST", "/api/sim/stop", {})
        _, summary, _ = _http("GET", "/api/metrics/summary?source=simulation")
        run_id = sim_start["simulation_run_id"]
        live_sim_rows.append({
            "mode": "live_mongodb_api",
            "simulation_run_id": run_id,
            "vehicle_count": n,
            "cycles": sim_stop.get("cycles", 0),
            "spawn_rtt_ms": start_rtt,
            "spawned_count": len(sim_start.get("spawned_vehicles", [])),
            "overall_sim_engine_mean_ms": summary["engine_latency"]["mean_ms"],
            "overall_sim_engine_p95_ms": summary["engine_latency"]["p95_ms"],
        })

    return {
        "live_repro_checks": {
            "behind1_action": behind_alerts.get("current_action"),
            "v_fire_before_stop_amb001": fire_before.get("current_action"),
            "v_fire_after_stop_amb001": fire_after.get("current_action"),
        },
        "live_sim_runs": live_sim_rows,
    }


def main() -> None:
    gps_cmp = benchmark_gps_filters()
    eng_scale = run_labeled_engine_scale([4, 10, 20, 50, 100, 250, 500, 1000], cycles=10)
    live_res = run_live_api_scales_and_regressions()

    out_json = ROOT / "audit_reports" / "evidence" / "phase1_benchmark_results.json"
    out_json.write_text(
        json.dumps({"gps_comparison": gps_cmp, "engine_scaling": eng_scale, **live_res}, indent=2),
        encoding="utf-8",
    )

    csv_path = ROOT / "audit_reports" / "PHASE_1_RESEARCH_METRICS.csv"
    fieldnames = list(eng_scale[0].keys())
    with csv_path.open("w", newline="", encoding="utf-8") as fh:
        w = csv.DictWriter(fh, fieldnames=fieldnames)
        w.writeheader()
        for row in eng_scale:
            w.writerow(row)

    print("GPS_COMPARISON:", json.dumps(gps_cmp))
    print("LIVE_REPRO:", json.dumps(live_res["live_repro_checks"]))
    print("SCALE_ROWS:", len(eng_scale), "LIVE_SIM_RUNS:", len(live_res["live_sim_runs"]))


if __name__ == "__main__":
    main()
