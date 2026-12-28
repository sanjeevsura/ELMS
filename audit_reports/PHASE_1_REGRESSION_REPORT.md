# Phase 1 Regression Report (`PHASE_1_REGRESSION_REPORT.md`)

**Execution Workflow Followed (TDD / Zero-Skip Policy):**
1. **Baseline Defect Reproduction (`audit_reports/evidence/phase1_pre_fix_repro.log`):** Executed `pytest tests/test_phase1_remediations.py -v` before changing application code -> **4/4 expected failures recorded** proving `ELMS-001`, `ELMS-002`, GPS EMA lag, and unsafe directional commands.
2. **Engine / Services / DB Remediation:** Applied surgical fixes across `backend/app/`.
3. **Full Regression Validation (`audit_reports/evidence/phase1_pytest_after.log`):** All **`20 / 20` unit & API integration tests PASS** in `4.39 s` (`exit code 0`), plus live MongoDB 7.0.15 verification (`P1-LIVE-BEHIND`, `P1-LIVE-CONC`, `P1-DB-OUTAGE`, `P1-SCALE-4..100`).

---

## Intentional Baseline Test Updates (With Justification per Section 10/13)

Three legacy assertions in `test_engine.py` and `test_api_and_simulation.py` originally encoded an **unsafe assumption**: they registered `V102` / `V106` with **raw GPS only** (`road_geometry_verified=False`, `has_curb_or_median_data=False`, `gps_accuracy_m=None`) and expected `MOVE_LEFT_WHEN_SAFE`.

- **Why this was technically incorrect:** Issuing lateral shift maneuvers solely from unverified smartphone GPS risks instructing a driver into a curb, median, shoulder, or unmodeled obstacle.
- **Correction Applied:**
  - `engine.py` now gates `MOVE_LEFT_WHEN_SAFE` / `MOVE_RIGHT_WHEN_SAFE` on `road_geometry_verified == True`, `has_curb_or_median_data == True`, and `gps_accuracy_m <= 8.0 m`. Unverified GPS-only obstructions fall back to safe `GENERAL_WARNING` (`"Emergency vehicle approaching. Give way when safe."`).
  - `test_engine.py` and `test_api_and_simulation.py` were updated so the `V102` directional shift test cases supply synthetic verified lane/accuracy metadata, while new dedicated test `test_repro_unsafe_directional_fallback_without_verified_geometry` explicitly enforces the unverified GPS-only `GENERAL_WARNING` safety gate!

---

## Regression Matrix

| Suite / Check | Before Fixes | After Phase 1 Fixes | Evidence Log |
|---|---:|---:|---|
| `tests/test_phase1_remediations.py` | `0 / 4 PASS` (`4 FAIL`) | `8 / 8 PASS` | `phase1_pre_fix_repro.log` -> `phase1_pytest_after.log` |
| `tests/test_engine.py` | `6 / 6 PASS` | `6 / 6 PASS` | `phase1_pytest_after.log` |
| `tests/test_api_and_simulation.py` | `6 / 6 PASS` | `6 / 6 PASS` | `phase1_pytest_after.log` |
| Live MongoDB `BEHIND1` (`-80 m`) | `FAIL` (`92.03` / `MOVE_RIGHT`) | `PASS` (`0.0` / `NO_ALERT`) | `phase1_benchmark_results.json` |
| Live MongoDB Concurrent `AMB001`+`FIRE001` | `FAIL` (wiped to `NO_ALERT`) | `PASS` (`GENERAL_WARNING` retained) | `phase1_benchmark_results.json` |
| Live MongoDB Outage `/health` & `/health/ready` | `FAIL` (hung past 8 s / 200 degraded) | `PASS` (`503 unhealthy / ready:false`) | `phase1_db_down_verify.log` |
