"""Reproducible offline ELMS engine benchmark, using synthetic scenes only.

Run from backend/: python -m scripts.benchmark_engine --output-dir exports/benchmark
No database, WebSocket, Firebase, GPS device, or external map is used.
"""
from __future__ import annotations

import argparse
import csv
import hashlib
import json
import platform
import random
import statistics
from collections import Counter
from dataclasses import replace
from importlib.metadata import version
from pathlib import Path
from time import perf_counter_ns

from app.config import D_SCORE, D_GEN
from app.engine import CorridorDecisionEngine, VehicleInput
from app.models import ActionType, EmergencyType, LatLonPoint
from app.utils.geo_utils import destination_point

# An arbitrary synthetic origin; not an observed road, vehicle or user location.
LAT, LON, HEADING = 10.0, 78.0, 90.0
SEED = 20261228


def point(forward_m: float, lateral_m: float = 0.0) -> tuple[float, float]:
    lat, lon = destination_point(
        LAT, LON, HEADING if forward_m >= 0 else (HEADING + 180) % 360, abs(forward_m)
    )
    return destination_point(
        lat, lon, (HEADING + (90 if lateral_m >= 0 else -90)) % 360, abs(lateral_m)
    )


def vehicle(name, forward_m, lateral_m=0.0, heading=HEADING, sharing=True):
    lat, lon = point(forward_m, lateral_m)
    return VehicleInput(
        name, lat, lon, heading, 30.0, location_sharing=sharing, is_simulated=True
    )


def predict(engine, destination_m=None):
    destination = None
    if destination_m is not None:
        lat, lon = point(destination_m)
        destination = LatLonPoint(latitude=lat, longitude=lon)
    return engine.predict_corridor(
        emergency_id="SYNTHETIC_AMB",
        emergency_type=EmergencyType.AMBULANCE,
        raw_lat=LAT,
        raw_lon=LON,
        heading=HEADING,
        speed_kmh=54.0,
        destination=destination,
    )


def scenario_checks():
    """Independent, explicit rule expectations; not a road-safety accuracy metric."""
    scenarios = [
        ("critical_ahead", None, vehicle("V_CRIT", 50), ActionType.SLOW_DOWN_AND_KEEP_CLEAR),
        ("left_offset_ahead", None, vehicle("V_LEFT", 130, -1), ActionType.MOVE_LEFT_WHEN_SAFE),
        ("right_offset_ahead", None, vehicle("V_RIGHT", 130, 1), ActionType.MOVE_RIGHT_WHEN_SAFE),
        ("adjacent", None, vehicle("V_ADJ", 90, 4.8), ActionType.STAY_IN_LANE),
        ("opposite_heading", None, vehicle("V_OPP", 150, heading=270), ActionType.NO_ALERT),
        ("behind_origin", None, vehicle("V_BEHIND", -80), ActionType.NO_ALERT),
        ("outside_score_radius", None, vehicle("V_FAR", D_SCORE + 50), ActionType.NO_ALERT),
        ("consenting_limited_share", None, vehicle("V_LIMITED", 220, sharing=False), ActionType.GENERAL_WARNING),
        ("limited_share_outside_warning", None, vehicle("V_LIMITED_FAR", D_GEN + 20, sharing=False), ActionType.NO_ALERT),
        ("beyond_finite_destination", 100, vehicle("V_BEYOND", 140), ActionType.GENERAL_WARNING),
        ("off_corridor", None, vehicle("V_SIDE", 100, 30), ActionType.NO_ALERT),
    ]
    rows = []
    for name, dest, candidate, expected in scenarios:
        engine = CorridorDecisionEngine()
        path = predict(engine, dest)
        results, _ = engine.evaluate_vehicles(path, [candidate])
        actual = results[0].assigned_action
        rows.append({
            "case": name,
            "expected": expected.value,
            "actual": actual.value,
            "passed": actual == expected,
            "safety_status": results[0].safety_status.value,
        })
    return rows


def make_scene(size: int, seed: int) -> list[VehicleInput]:
    """A balanced synthetic mix; not representative of real traffic prevalence."""
    rng = random.Random(seed)
    result = []
    for i in range(size):
        category = i % 6
        name = f"SYN_{i:05d}"
        if category == 0:
            result.append(vehicle(name, rng.uniform(45, 245), rng.uniform(-3.0, 3.0)))
        elif category == 1:
            result.append(vehicle(name, rng.uniform(-200, -30), rng.uniform(-6, 6)))
        elif category == 2:
            result.append(vehicle(name, rng.uniform(30, 350), rng.uniform(-5, 5), heading=270))
        elif category == 3:
            result.append(vehicle(name, rng.uniform(30, 190), rng.choice([-1, 1]) * rng.uniform(4, 6)))
        elif category == 4:
            result.append(vehicle(name, rng.uniform(40, 390), rng.choice([-1, 1]) * rng.uniform(15, 40)))
        else:
            result.append(vehicle(name, rng.uniform(40, 350), sharing=False))
    return result


def counts(evaluations):
    eligible = [e for e in evaluations if e.distance_m <= D_SCORE]
    targeted = [e for e in eligible if e.assigned_action != ActionType.NO_ALERT]
    return {
        "baseline": len(eligible),
        "targeted": len(targeted),
        "new_advisories": sum(e.action_changed for e in targeted),
        "alert_reduction_pct": round(100 * (len(eligible) - len(targeted)) / len(eligible), 2) if eligible else None,
        "actions": dict(sorted(Counter(e.assigned_action.value for e in evaluations).items())),
    }


def percentile(values, p):
    ordered = sorted(values)
    rank = (len(ordered) - 1) * p
    low = int(rank)
    high = min(low + 1, len(ordered) - 1)
    return ordered[low] + (ordered[high] - ordered[low]) * (rank - low)


def measure(seed: int, sizes: list[int], repeats: int):
    raw = []
    summaries = []
    for size in sizes:
        scene = make_scene(size, seed)
        eng = CorridorDecisionEngine()
        corridor = predict(eng)
        initial, _ = eng.evaluate_vehicles(corridor, scene)  # warm-up excluded
        base_counts = counts(initial)
        previous = {e.vehicle_id: e.assigned_action for e in initial}
        steady_scene = [
            replace(v, last_dispatched_action=previous[v.vehicle_id]) for v in scene
        ]
        steady, _ = eng.evaluate_vehicles(corridor, steady_scene)
        steady_counts = counts(steady)
        assert steady_counts["new_advisories"] == 0, "Identical scene generated repeated advisories"
        assert steady_counts["actions"] == base_counts["actions"], "Scene changed on identical input"
        for iteration in range(repeats):
            start = perf_counter_ns()
            path = predict(eng)
            prediction_done = perf_counter_ns()
            measured, _ = eng.evaluate_vehicles(path, scene)
            end = perf_counter_ns()
            if counts(measured) != base_counts:
                raise AssertionError("Non-repeatable decision counts")
            raw.append({
                "source": "synthetic_engine_only", "seed": seed, "vehicles": size,
                "iteration": iteration + 1,
                "prediction_ms": round((prediction_done - start) / 1e6, 6),
                "evaluation_ms": round((end - prediction_done) / 1e6, 6),
                "total_ms": round((end - start) / 1e6, 6),
                "baseline": base_counts["baseline"],
                "targeted": base_counts["targeted"],
                "new_advisories": base_counts["new_advisories"],
                "unchanged_scene_new_advisories": steady_counts["new_advisories"],
            })
        samples = [row["total_ms"] for row in raw if row["vehicles"] == size]
        summaries.append({
            "vehicles": size,
            **base_counts,
            "unchanged_scene_new_advisories": steady_counts["new_advisories"],
            "dedup_reduction_vs_broadcast_pct": round(100 * (base_counts["baseline"] - steady_counts["new_advisories"]) / base_counts["baseline"], 2) if base_counts["baseline"] else None,
            "total_ms_median": round(statistics.median(samples), 3),
            "total_ms_p95": round(percentile(samples, .95), 3),
            "total_ms_p99": round(percentile(samples, .99), 3),
            "total_ms_max": round(max(samples), 3),
        })
    return raw, summaries


def write_report(output: Path, seed: int, sizes: list[int], repeats: int):
    checks = scenario_checks()
    if not all(row["passed"] for row in checks):
        raise AssertionError([row for row in checks if not row["passed"]])
    raw, summaries = measure(seed, sizes, repeats)
    output.mkdir(parents=True, exist_ok=True)
    backend = Path(__file__).resolve().parents[1]
    files = ["app/engine.py", "app/config.py", "app/utils/geo_utils.py", "scripts/benchmark_engine.py"]
    report = {
        "source": "synthetic_engine_only",
        "limitations": [
            "Simulated input distribution; reduction is relative to broadcast to every fixture within 500 m.",
            "Identical-scene dedup measures decision changes, not actual notification deliveries.",
            "Engine prediction and evaluation CPU wall-clock only; excludes GPS, database, WebSocket, FCM, and user reaction.",
            "Scenario rules are regression checks, not a statistical real-road safety or accuracy estimate.",
        ],
        "seed": seed,
        "repeats_per_size": repeats,
        "warmup_cycles_per_size": 2,
        "environment": {
            "python": platform.python_version(), "system": platform.system(),
            "architecture": platform.machine(), "shapely": version("shapely"),
            "pydantic": version("pydantic"),
        },
        "source_sha256": {file: hashlib.sha256((backend / file).read_bytes()).hexdigest() for file in files},
        "scenario_checks": checks,
        "scaling": summaries,
    }
    with (output / "cycles.csv").open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=list(raw[0]))
        writer.writeheader()
        writer.writerows(raw)
    (output / "summary.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output-dir", type=Path, default=Path("exports/benchmark"))
    parser.add_argument("--seed", type=int, default=SEED)
    parser.add_argument("--sizes", type=int, nargs="+", default=[4, 25, 100, 250])
    parser.add_argument("--repeats", type=int, default=30)
    args = parser.parse_args()
    if not 1 <= args.repeats <= 500 or len(set(args.sizes)) != len(args.sizes) or any(not 1 <= size <= 1000 for size in args.sizes):
        parser.error("Provide unique sizes between 1 and 1000, and repeats between 1 and 500.")
    report = write_report(args.output_dir, args.seed, args.sizes, args.repeats)
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
