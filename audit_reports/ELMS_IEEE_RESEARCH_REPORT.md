# ELMS IEEE Research Validation Report

**Seed:** `42` · **Algorithm Versions:** `radius_baseline` (radial 500 m), `baseline_v1` (IEEE baseline + ahead/perpendicular filters), `road_aware_v2` (polyline corridor), `uncertainty_aware_v3` (adaptive corridor width).

## 1. Preserved Mathematical Baseline
- Prediction horizon `T = 30.0 s`, `V_MIN = 12.0 m/s`, `W = 7.0 m` (`HALF_WIDTH = 3.5 m`, `ADJ_BUFFER = 3.0 m`), `WAYPOINT_COUNT = 6`, circular weighted heading (`0.7 * gyro + 0.3 * dest` when `speed > 5 km/h`), radii `500 / 250 / 200 / 400 m`, `S_TH = 35.0`, `ETA_CAP = 45.0 s`, weights `0.35 * S_p + 0.45 * S_o + 0.20 * S_eta`.

## 2. All 18 Research Scenarios (`N = 20`, 3 ticks, `baseline_v1`, Live Verifier Run)

| # | Scenario ID | Precision | Recall | F1 Score | Mean Engine (ms) |
|---:|---|---:|---:|---:|---:|
| 1 | `ahead_corridor` | `1.0000` | `0.9583` | `0.9787` | `2.301` |
| 2 | `behind_emergency` | `1.0000` | `1.0000` | `1.0000` | `1.841` |
| 3 | `opposite_direction` | `1.0000` | `1.0000` | `1.0000` | `2.268` |
| 4 | `adjacent_road` | `1.0000` | `1.0000` | `1.0000` | `2.797` |
| 5 | `crossing_vehicle` | `1.0000` | `1.0000` | `1.0000` | `2.048` |
| 6 | `stationary_vehicle` | `1.0000` | `1.0000` | `1.0000` | `1.001` |
| 7 | `curved_road` | `1.0000` | `0.9583` | `0.9787` | `0.862` |
| 8 | `junction_turn` | `1.0000` | `0.9583` | `0.9787` | `0.938` |
| 9 | `gps_noise` | `1.0000` | `0.9583` | `0.9787` | `2.652` |
| 10 | `gps_jump` | `1.0000` | `0.9583` | `0.9787` | `2.515` |
| 11 | `stale_location` | `1.0000` | `0.9167` | `0.9565` | `2.505` |
| 12 | `two_concurrent` | `1.0000` | `0.9583` | `0.9787` | `2.947` |
| 13 | `conflicting_corridors` | `1.0000` | `0.9583` | `0.9787` | `2.749` |
| 14 | `emergency_cancel` | `1.0000` | `0.9583` | `0.9787` | `2.704` |
| 15 | `network_outage` | `1.0000` | `0.9583` | `0.9787` | `4.397` |
| 16 | `db_outage_degraded` | `1.0000` | `0.9583` | `0.9787` | `2.864` |
| 17 | `notification_failure` | `1.0000` | `0.9583` | `0.9787` | `2.790` |
| 18 | `consent_withdrawal` | `0.9828` | `1.0000` | `0.9913` | `2.532` |

## 3. Research Limitations
- Synthetic scenarios evaluate algorithmic eligibility & latency in isolated simulation (`simulation_only: true`).
- Results do **not** establish real-world emergency response time savings, traffic-flow speedups, or physical road clearance; ELMS remains an advisory software system requiring supervised road trials before operational deployment claims.
