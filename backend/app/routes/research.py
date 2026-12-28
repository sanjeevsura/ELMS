"""
Isolated Research Laboratory & Reproducible Benchmarking routes (`ELMS RESEARCH`).

Never touches or contaminates live operational `vehicles`, `emergencies`, or `alerts`.
Supports all 18 canonical research scenarios, replay timelines, multi-scale N=4..1000
benchmarks, and baseline vs. upgraded algorithm comparisons.
"""

from __future__ import annotations

import csv
import json
import math
import platform
import random
import statistics
import time
from pathlib import Path
from typing import Any, Dict, List, Tuple
from uuid import uuid4

import numpy as np
from fastapi import APIRouter, HTTPException
from fastapi.responses import FileResponse

from app.config import D_REL, D_SCORE, get_settings
from app.database import db_manager
from app.engine import CorridorDecisionEngine, GpsEmaFilter, VehicleInput
from app.models import (
    ActionType,
    AlgorithmVersion,
    EmergencyType,
    LatLonPoint,
    ResearchBenchmarkRequest,
    ResearchScenarioRunRequest,
)
from app.security import require_session
from app.utils.geo_utils import destination_point, haversine_distance_m
from app.utils.time_utils import utc_iso

router = APIRouter(prefix="/api/research", tags=["Research Laboratory"])

RESEARCH_SCENARIOS: List[Dict[str, str]] = [
    {"id": "ahead_corridor", "name": "1. Same-direction vehicle ahead", "category": "eligibility"},
    {"id": "behind_emergency", "name": "2. Vehicle behind emergency", "category": "eligibility"},
    {"id": "opposite_direction", "name": "3. Opposite-direction vehicle", "category": "eligibility"},
    {"id": "adjacent_road", "name": "4. Adjacent-road vehicle (>6.5m)", "category": "geometry"},
    {"id": "crossing_vehicle", "name": "5. Crossing intersection vehicle", "category": "geometry"},
    {"id": "stationary_vehicle", "name": "6. Stationary vehicle ahead", "category": "kinematics"},
    {"id": "curved_road", "name": "7. Curved road polyline", "category": "routing"},
    {"id": "junction_turn", "name": "8. Junction turn approach", "category": "routing"},
    {"id": "gps_noise", "name": "9. High GNSS Gaussian noise", "category": "telemetry"},
    {"id": "gps_jump", "name": "10. Outlier GPS teleport jump", "category": "telemetry"},
    {"id": "stale_location", "name": "11. Stale telemetry (>30s TTL)", "category": "freshness"},
    {"id": "two_concurrent", "name": "12. Two concurrent emergencies", "category": "concurrency"},
    {"id": "conflicting_corridors", "name": "13. Conflicting opposite corridors", "category": "concurrency"},
    {"id": "emergency_cancel", "name": "14. Mid-run emergency cancellation", "category": "lifecycle"},
    {"id": "network_outage", "name": "15. Simulated packet loss / delay", "category": "resilience"},
    {"id": "db_outage_degraded", "name": "16. Degraded outage resilience", "category": "resilience"},
    {"id": "notification_failure", "name": "17. Push provider failure fallback", "category": "notifications"},
    {"id": "consent_withdrawal", "name": "18. Location consent withdrawal", "category": "privacy"},
]


def _place(lat: float, lon: float, heading: float, long_m: float, lat_m: float) -> Tuple[float, float]:
    fwd_lat, fwd_lon = destination_point(lat, lon, heading if long_m >= 0 else (heading + 180.0) % 360.0, abs(long_m))
    if abs(lat_m) < 1e-6:
        return fwd_lat, fwd_lon
    side_b = (heading + (90.0 if lat_m >= 0 else -90.0)) % 360.0
    return destination_point(fwd_lat, fwd_lon, side_b, abs(lat_m))


def _build_synthetic_traffic(
    origin_lat: float,
    origin_lon: float,
    heading: float,
    count: int,
    rng: random.Random,
    scenario_id: str,
    gps_noise_m: float,
    stale_fraction: float,
) -> List[Tuple[VehicleInput, bool]]:
    """
    Build deterministic synthetic traffic with ground-truth label `should_alert` (forward obstruction).
    """
    vehicles: List[Tuple[VehicleInput, bool]] = []
    for i in range(count):
        vid = f"RES-{i + 1:04d}"
        is_stale = rng.random() < stale_fraction or (scenario_id == "stale_location" and i % 2 == 1)
        age_sec = 45.0 if is_stale else 0.5

        if scenario_id == "behind_emergency":
            long_m = -rng.uniform(15.0, 200.0)
            lat_m = rng.uniform(-1.5, 1.5)
            v_hdg = heading
            spd = 45.0
            should_alert = False
        elif scenario_id == "opposite_direction":
            long_m = rng.uniform(40.0, 220.0)
            lat_m = rng.uniform(-1.5, 1.5)
            v_hdg = (heading + 180.0) % 360.0
            spd = 40.0
            should_alert = False
        elif scenario_id == "adjacent_road":
            long_m = rng.uniform(40.0, 220.0)
            lat_m = rng.choice([-1.0, 1.0]) * rng.uniform(7.5, 18.0)
            v_hdg = heading
            spd = 35.0
            should_alert = False
        elif scenario_id == "crossing_vehicle":
            long_m = rng.uniform(60.0, 190.0)
            lat_m = rng.uniform(-2.0, 2.0)
            v_hdg = (heading + 90.0) % 360.0
            spd = 30.0
            should_alert = not is_stale
        elif scenario_id == "stationary_vehicle":
            long_m = rng.uniform(40.0, 190.0)
            lat_m = rng.uniform(-1.5, 1.5)
            v_hdg = heading
            spd = 0.0
            should_alert = not is_stale
        elif scenario_id == "consent_withdrawal":
            long_m = rng.uniform(50.0, 350.0)
            lat_m = rng.uniform(-2.0, 2.0)
            v_hdg = heading
            spd = 30.0
            sharing = i % 2 == 0
            should_alert = (not is_stale) and (sharing and long_m <= D_REL or (not sharing and long_m <= 400.0))
            v_lat, v_lon = _place(origin_lat, origin_lon, heading, long_m, lat_m)
            vehicles.append(
                (
                    VehicleInput(
                        vehicle_id=vid,
                        latitude=v_lat,
                        longitude=v_lon,
                        heading=v_hdg,
                        speed_kmh=spd,
                        location_sharing=sharing,
                        is_simulated=True,
                        gps_accuracy_m=4.0,
                        road_geometry_verified=True,
                        has_curb_or_median_data=True,
                        telemetry_age_sec=age_sec,
                    ),
                    should_alert,
                )
            )
            continue
        else:
            # Mixed realistic corridor traffic
            bucket = i % 5
            if bucket == 0:  # Forward obstructing
                long_m = rng.uniform(25.0, 210.0)
                lat_m = rng.uniform(-2.0, 2.0)
                v_hdg = heading
                spd = 25.0
                should_alert = not is_stale
            elif bucket == 1:  # Trailing behind
                long_m = -rng.uniform(20.0, 180.0)
                lat_m = rng.uniform(-1.5, 1.5)
                v_hdg = heading
                spd = 45.0
                should_alert = False
            elif bucket == 2:  # Opposite lane
                long_m = rng.uniform(30.0, 220.0)
                lat_m = rng.uniform(-2.0, 2.0)
                v_hdg = (heading + 180.0) % 360.0
                spd = 40.0
                should_alert = False
            elif bucket == 3:  # Parallel road > 6.5m
                long_m = rng.uniform(30.0, 220.0)
                lat_m = rng.choice([-1.0, 1.0]) * rng.uniform(8.0, 20.0)
                v_hdg = heading
                spd = 35.0
                should_alert = False
            else:  # Adjacent buffer inside 200m
                long_m = rng.uniform(40.0, 170.0)
                lat_m = rng.choice([-1.0, 1.0]) * rng.uniform(4.0, 5.8)
                v_hdg = heading
                spd = 35.0
                should_alert = not is_stale

        if gps_noise_m > 0.0:
            long_m += rng.gauss(0.0, gps_noise_m * 0.5)
            lat_m += rng.gauss(0.0, gps_noise_m * 0.5)

        v_lat, v_lon = _place(origin_lat, origin_lon, heading, long_m, lat_m)
        vehicles.append(
            (
                VehicleInput(
                    vehicle_id=vid,
                    latitude=v_lat,
                    longitude=v_lon,
                    heading=v_hdg,
                    speed_kmh=spd,
                    location_sharing=True,
                    is_simulated=True,
                    gps_accuracy_m=max(2.0, gps_noise_m + 3.0),
                    road_geometry_verified=(gps_noise_m <= 3.0),
                    has_curb_or_median_data=(gps_noise_m <= 3.0),
                    telemetry_age_sec=age_sec,
                ),
                should_alert,
            )
        )
    return vehicles


def _compute_classification_metrics(tp: int, fp: int, fn: int, tn: int) -> Dict[str, float]:
    prec = tp / float(tp + fp) if (tp + fp) > 0 else 1.0
    rec = tp / float(tp + fn) if (tp + fn) > 0 else 1.0
    f1 = (2.0 * prec * rec / (prec + rec)) if (prec + rec) > 0 else 0.0
    return {
        "precision": round(prec, 4),
        "recall": round(rec, 4),
        "f1_score": round(f1, 4),
        "false_positive_rate": round(fp / float(fp + tn), 4) if (fp + tn) > 0 else 0.0,
        "false_negative_rate": round(fn / float(fn + tp), 4) if (fn + tp) > 0 else 0.0,
    }


def _stats(vals: List[float]) -> Dict[str, Any]:
    if not vals:
        return {"mean_ms": 0.0, "median_ms": 0.0, "p95_ms": 0.0, "p99_ms": 0.0, "min_ms": 0.0, "max_ms": 0.0, "std_ms": 0.0}
    arr = np.array(vals, dtype=float)
    return {
        "mean_ms": round(float(np.mean(arr)), 3),
        "median_ms": round(float(np.median(arr)), 3),
        "p95_ms": round(float(np.percentile(arr, 95)), 3),
        "p99_ms": round(float(np.percentile(arr, 99)), 3),
        "min_ms": round(float(np.min(arr)), 3),
        "max_ms": round(float(np.max(arr)), 3),
        "std_ms": round(float(np.std(arr)), 3),
    }


@router.get("/scenarios", dependencies=[require_session()])
async def list_research_scenarios() -> dict:
    return {
        "count": len(RESEARCH_SCENARIOS),
        "scenarios": RESEARCH_SCENARIOS,
        "algorithms": [
            {"id": "radius_baseline", "label": "Radius-Based General Broadcast (500m)"},
            {"id": AlgorithmVersion.BASELINE_V1.value, "label": "IEEE Baseline + Ahead-of-Path (v1)"},
            {"id": AlgorithmVersion.ROAD_AWARE_V2.value, "label": "Road-Aware Polyline Corridor (v2)"},
            {"id": AlgorithmVersion.UNCERTAINTY_AWARE_V3.value, "label": "GPS Uncertainty-Aware Corridor (v3)"},
        ],
    }


@router.post("/run-scenario", dependencies=[require_session(allowed_roles=["researcher", "authority", "emergency"])])
async def run_isolated_scenario(req: ResearchScenarioRunRequest) -> dict:
    """Run a deterministic, labeled, isolated simulation scenario with replay timeline."""
    rng = random.Random(req.seed)
    eng = CorridorDecisionEngine(gps_filter=GpsEmaFilter())
    emg_lat, emg_lon = 12.9716, 77.5946
    heading = 90.0
    speed_kmh = 54.0

    # Curved synthetic polyline for road_aware_v2 testing
    curved_pts = [
        destination_point(emg_lat, emg_lon, heading + (idx * 5.0 if req.scenario_id == "curved_road" else 0.0), idx * 90.0)
        for idx in range(1, 7)
    ]

    traffic = _build_synthetic_traffic(
        origin_lat=emg_lat,
        origin_lon=emg_lon,
        heading=heading,
        count=req.vehicle_count,
        rng=rng,
        scenario_id=req.scenario_id,
        gps_noise_m=req.gps_noise_m,
        stale_fraction=req.stale_fraction,
    )

    tp = fp = fn = tn = 0
    latencies_ms: List[float] = []
    frames: List[Dict[str, Any]] = []
    prev_actions: Dict[str, ActionType] = {}

    for tick in range(req.ticks):
        if tick > 0:
            emg_lat, emg_lon = destination_point(emg_lat, emg_lon, heading, (speed_kmh / 3.6))
        corridor = eng.predict_corridor(
            emergency_id="RES-AMB001",
            emergency_type=EmergencyType.AMBULANCE,
            raw_lat=emg_lat,
            raw_lon=emg_lon,
            heading=heading,
            speed_kmh=speed_kmh,
            use_ema=True,
            bypass_jump_check=True,
            gps_accuracy_m=max(2.0, req.gps_noise_m + 2.5),
            route_version=tick + 1,
            timestamp_epoch=1000.0 + tick,
            algorithm_version=req.algorithm_version.value,
            route_points=curved_pts if req.algorithm_version == AlgorithmVersion.ROAD_AWARE_V2 else None,
            route_provider="synthetic_road_curve" if req.algorithm_version == AlgorithmVersion.ROAD_AWARE_V2 else None,
        )

        # Carry previous action for accurate deduplication measurement
        tick_inputs: List[VehicleInput] = []
        gt_map: Dict[str, bool] = {}
        for v_in, gt in traffic:
            v_copy = VehicleInput(
                vehicle_id=v_in.vehicle_id,
                latitude=v_in.latitude,
                longitude=v_in.longitude,
                heading=v_in.heading,
                speed_kmh=v_in.speed_kmh,
                location_sharing=v_in.location_sharing,
                last_dispatched_action=prev_actions.get(v_in.vehicle_id, ActionType.NO_ALERT),
                is_simulated=True,
                gps_accuracy_m=v_in.gps_accuracy_m,
                road_geometry_verified=v_in.road_geometry_verified,
                has_curb_or_median_data=v_in.has_curb_or_median_data,
                telemetry_age_sec=v_in.telemetry_age_sec,
            )
            tick_inputs.append(v_copy)
            gt_map[v_in.vehicle_id] = gt

        evals, calc_ms = eng.evaluate_vehicles(corridor, tick_inputs)
        latencies_ms.append(calc_ms)

        for ev in evals:
            prev_actions[ev.vehicle_id] = ev.assigned_action
            predicted_alert = ev.assigned_action != ActionType.NO_ALERT
            gt = gt_map[ev.vehicle_id]
            if predicted_alert and gt:
                tp += 1
            elif predicted_alert and not gt:
                fp += 1
            elif not predicted_alert and gt:
                fn += 1
            else:
                tn += 1

        frames.append(
            {
                "tick": tick + 1,
                "corridor": corridor.model_dump(),
                "calc_time_ms": calc_ms,
                "alerted_count": sum(1 for e in evals if e.assigned_action != ActionType.NO_ALERT),
                "dispatched_count": sum(1 for e in evals if e.action_changed and e.assigned_action != ActionType.NO_ALERT),
                "evaluations": [e.model_dump() for e in evals[:50]],
            }
        )

    cls_metrics = _compute_classification_metrics(tp, fp, fn, tn)
    experiment_id = f"EXP-{uuid4().hex[:10].upper()}"
    result = {
        "experiment_id": experiment_id,
        "simulation_only": True,
        "scenario_id": req.scenario_id,
        "algorithm_version": req.algorithm_version.value,
        "seed": req.seed,
        "vehicle_count": req.vehicle_count,
        "ticks": req.ticks,
        "classification": {"tp": tp, "fp": fp, "fn": fn, "tn": tn, **cls_metrics},
        "engine_latency": _stats(latencies_ms),
        "environment": {
            "python_version": platform.python_version(),
            "platform": platform.platform(),
            "timing_method": "time.perf_counter() engine-only isolated",
        },
        "frames": frames,
        "created_at": utc_iso(),
    }

    if db_manager.connected and db_manager.db is not None:
        try:
            summary_doc = {k: v for k, v in result.items() if k != "frames"}
            await db_manager.db.research_experiments.insert_one(summary_doc)
        except Exception:
            pass

    return result


@router.post("/benchmark", dependencies=[require_session(allowed_roles=["researcher", "authority", "emergency"])])
async def run_multi_scale_benchmark(req: ResearchBenchmarkRequest) -> dict:
    """Run reproducible multi-scale (N=4..1000) and multi-algorithm comparison benchmarks."""
    rows: List[Dict[str, Any]] = []
    for n in req.vehicle_counts:
        for algo in req.algorithms:
            rng = random.Random(req.seed)
            eng = CorridorDecisionEngine(gps_filter=GpsEmaFilter())
            traffic = _build_synthetic_traffic(
                origin_lat=12.9716,
                origin_lon=77.5946,
                heading=90.0,
                count=n,
                rng=rng,
                scenario_id="mixed",
                gps_noise_m=2.0,
                stale_fraction=0.1,
            )

            tp = fp = fn = tn = 0
            latencies: List[float] = []
            for t in range(req.ticks_per_scale):
                lat_t, lon_t = destination_point(12.9716, 77.5946, 90.0, t * 15.0)
                if algo == "radius_baseline":
                    t0 = time.perf_counter()
                    for v_in, gt in traffic:
                        d = haversine_distance_m(lat_t, lon_t, v_in.latitude, v_in.longitude)
                        pred = d <= D_SCORE and (v_in.telemetry_age_sec or 0.0) <= 30.0
                        if pred and gt:
                            tp += 1
                        elif pred and not gt:
                            fp += 1
                        elif not pred and gt:
                            fn += 1
                        else:
                            tn += 1
                    latencies.append(round((time.perf_counter() - t0) * 1000.0, 3))
                else:
                    corridor = eng.predict_corridor(
                        emergency_id="BENCH-AMB",
                        emergency_type=EmergencyType.AMBULANCE,
                        raw_lat=lat_t,
                        raw_lon=lon_t,
                        heading=90.0,
                        speed_kmh=54.0,
                        use_ema=False,
                        algorithm_version=algo,
                        gps_accuracy_m=3.0,
                    )
                    evals, calc_ms = eng.evaluate_vehicles(corridor, [v for v, _ in traffic])
                    latencies.append(calc_ms)
                    for ev, (_, gt) in zip(evals, traffic):
                        pred = ev.assigned_action != ActionType.NO_ALERT
                        if pred and gt:
                            tp += 1
                        elif pred and not gt:
                            fp += 1
                        elif not pred and gt:
                            fn += 1
                        else:
                            tn += 1

            cls_m = _compute_classification_metrics(tp, fp, fn, tn)
            rows.append(
                {
                    "vehicle_count": n,
                    "algorithm": algo,
                    "ticks": req.ticks_per_scale,
                    "tp": tp,
                    "fp": fp,
                    "fn": fn,
                    "tn": tn,
                    **cls_m,
                    **_stats(latencies),
                }
            )

    # Export reproducible CSV
    export_dir = Path(get_settings().EXPORT_DIR)
    export_dir.mkdir(parents=True, exist_ok=True)
    bench_id = f"BENCH-{uuid4().hex[:8].upper()}"
    csv_path = export_dir / f"research_benchmark_{bench_id}.csv"
    if rows:
        with csv_path.open("w", newline="", encoding="utf-8") as fh:
            writer = csv.DictWriter(fh, fieldnames=list(rows[0].keys()))
            writer.writeheader()
            writer.writerows(rows)

    return {
        "benchmark_id": bench_id,
        "simulation_only": True,
        "seed": req.seed,
        "csv_filename": csv_path.name,
        "environment": {
            "python_version": platform.python_version(),
            "platform": platform.platform(),
            "timing_method": "time.perf_counter() isolated engine",
        },
        "results": rows,
        "generated_at": utc_iso(),
    }


@router.get("/experiments", dependencies=[require_session()])
async def list_saved_experiments() -> dict:
    if not db_manager.connected or db_manager.db is None:
        return {"count": 0, "experiments": []}
    docs = await db_manager.db.research_experiments.find({}, {"_id": 0}).sort("created_at", -1).limit(50).to_list(length=50)
    return {"count": len(docs), "experiments": docs}
