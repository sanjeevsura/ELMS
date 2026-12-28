import csv
import json

from scripts.benchmark_engine import SEED, counts, make_scene, measure, scenario_checks, write_report
from app.engine import CorridorDecisionEngine
from scripts.benchmark_engine import predict


def test_synthetic_rule_checks_are_explicit_and_pass():
    checks = scenario_checks()
    assert len(checks) == 11
    assert all(row["passed"] and row["expected"] == row["actual"] for row in checks)
    assert {row["case"] for row in checks} >= {
        "behind_origin", "opposite_heading", "beyond_finite_destination",
        "consenting_limited_share", "critical_ahead",
    }


def test_scene_generation_is_deterministic_and_never_live():
    assert make_scene(25, SEED) == make_scene(25, SEED)
    assert make_scene(25, SEED) != make_scene(25, SEED + 1)
    assert all(v.is_simulated for v in make_scene(25, SEED))
    engine = CorridorDecisionEngine()
    initial, _ = engine.evaluate_vehicles(predict(engine), make_scene(4, SEED))
    assert counts(initial)["baseline"] == 4
    assert counts(initial)["targeted"] == 2
    assert counts(initial)["alert_reduction_pct"] == 50.0


def test_benchmark_writes_provenance_and_all_raw_cycles(tmp_path):
    output = tmp_path / "research"
    report = write_report(output, SEED, [4, 25], repeats=2)
    assert json.loads((output / "summary.json").read_text()) == report
    assert report["source"] == "synthetic_engine_only"
    assert report["seed"] == SEED
    assert len(report["source_sha256"]["app/engine.py"]) == 64
    assert all(row["unchanged_scene_new_advisories"] == 0 for row in report["scaling"])
    assert [row["targeted"] for row in report["scaling"]] == [2, 13]
    with (output / "cycles.csv").open() as handle:
        rows = list(csv.DictReader(handle))
    assert len(rows) == 4
    assert all(row["source"] == "synthetic_engine_only" for row in rows)
    assert all(float(row["total_ms"]) >= 0 for row in rows)


def test_measured_decision_counts_are_reproducible_not_timing():
    _, first = measure(SEED, [4, 25], repeats=2)
    _, second = measure(SEED, [4, 25], repeats=2)
    for a, b in zip(first, second):
        assert {k: v for k, v in a.items() if not k.startswith("total_ms_")} == {
            k: v for k, v in b.items() if not k.startswith("total_ms_")
        }
