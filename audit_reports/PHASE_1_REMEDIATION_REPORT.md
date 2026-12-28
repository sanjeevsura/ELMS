# Phase 1 Engineering Remediation Report (`PHASE_1_REMEDIATION_REPORT.md`)

**Completion Date:** 2026-12-28  
**Baseline Verified Completion (Pre-Phase 1):** `39.02%` (`16 / 41`)  
**Updated Verified Completion (Post-Phase 1):** **`60.98%` (`25 / 41` features `VERIFIED WORKING`)**  
*(Backend + Engine + Database + Security foundation verified; Mobile UI overhaul & device tests continue in Generations 2–6.)*

---

## 1. Problems Reproduced & Fixed

1. **`ELMS-001` (Trailing, Self, Horizon & Stale Vehicles):** Reproduced `BEHIND1` (`-80 m`) scoring `92.03` (`MOVE_RIGHT_WHEN_SAFE`) in both `LIVE-06` and `phase1_pre_fix_repro.log`. Fixed via forward-only corridor checks (`long_m < 0.0 -> BEHIND_EMERGENCY`, `long_m > D_p + HALF_WIDTH -> BEYOND_CORRIDOR`), self-vehicle ID exclusion (`SELF_EXCLUDED`), parallel road exclusion (`abs_lat_m > 6.5m -> ADJACENT_ROAD`), and stale GPS exclusion (`> TELEMETRY_TTL_SEC = 30s -> STALE_TELEMETRY`). Also fixed `geo_utils.py:project_point_onto_path` clamping past the 6th waypoint.
2. **`ELMS-002` (Concurrent Emergency State Contamination):** Reproduced `AMB001` wiping `FIRE001`'s active `V_FIRE` state via `db.vehicles.update_many({}, ...)`. Replaced with a dedicated indexed `vehicle_emergency_states` collection keyed by `(emergency_id, vehicle_id)` storing `alert_stage`, `route_version`, `timestamp`, `last_alert_id`, and `acknowledged`. Stopping an emergency clears only its own states, emits `CORRIDOR_CLEARED` to its drivers, and preserves all concurrent emergencies. Added deterministic opposite-move conflict resolution (`CONFLICTING_CORRIDORS -> GENERAL_WARNING`).
3. **GPS EMA Trailing Lag (`27.51 m` @ `54 km/h`):** Upgraded `GpsEmaFilter` to velocity-compensated forward dead-reckoning + GPS-accuracy-weighted `alpha` (`0.20–0.65`) + stationary heading hold (`< 5 km/h`) + out-of-order timestamp rejection.
4. **Unsafe Directional Maneuver Assumption:** Gated `MOVE_LEFT_WHEN_SAFE` and `MOVE_RIGHT_WHEN_SAFE` strictly on verified lane/curb geometry AND `gps_accuracy_m <= 8.0 m`. Real GPS-only traffic safely receives `GENERAL_WARNING` (`"Emergency vehicle approaching. Give way when safe."`), and `CorridorPrediction` carries `corridor_classification = "PREDICTED_ALERT_REGION"` + disclaimer.
5. **Stale Vehicle & Simulation Leakage:** Added `last_seen_epoch`, configurable `TELEMETRY_TTL_SEC`, strict `is_simulated` + `simulation_run_id` namespace isolation in `vehicle_service` / `corridor_service` / `simulator`, and ephemeral cleanup on `sim_controller.stop()`. Added `DELETE /api/vehicles/{vehicle_id}` for consent withdrawal.
6. **Database Outage Startup & Health Semantics:** Bounded Motor timeouts (`DB_TIMEOUT_MS=1500`), added cooldown-throttled reconnect in `db_manager.ping()`, separated `/health/live` (`200`), `/health/ready` (`503` when DB disconnected), and `/health` (`503 unhealthy` when DB unavailable).
7. **Auth, Rate Limiting, Logging & Repository Hygiene:** Added anonymous HMAC-SHA256 `/api/auth/session`, role/subject guards on REST & WebSocket routes (`AUTH_REQUIRED` toggle), sliding-window IP rate limiting (`429`), strict CORS credential rule, rotating file logs in `backend/logs/elms_backend.log`, comprehensive root `.gitignore`, updated `backend/.gitignore` & `.env.example`, and confirmed zero secrets on disk.

---

## 2. Modified & Created Files

| File | Summary of Change |
|---|---|
| `.gitignore` (root) & `backend/.gitignore` | Exclude `build/`, APKs, Python caches, `.env`, `*service-account*.json`, `google-services.json`, keystores, logs, and CSV exports |
| `backend/.env.example` | Document `DB_TIMEOUT_MS`, `DB_RECONNECT_COOLDOWN_SEC`, `GPS_MAX_DIRECTIONAL_ACCURACY_M`, `TELEMETRY_TTL_SEC` |
| `backend/app/config.py` | Centralize safety gate, TTL, DB timeout, rate limit, and auth settings |
| `backend/app/models.py` | Add safety/provenance fields, `ID_PATTERN`, `SafetyStatus` categories, `AuthSessionRequest`, `simulation_run_id`, and disclaimer metadata |
| `backend/app/security.py` | New anonymous HMAC-SHA256 session tokens, `require_session`, and `SlidingWindowRateLimiter` |
| `backend/app/database.py` | Bounded timeouts, cooldown reconnect, `vehicle_emergency_states` indexes, `last_seen_epoch` & `vehicles_sim_namespace` indexes |
| `backend/app/utils/geo_utils.py` & `validators.py` | Unclamped projection beyond final corridor endpoint; GPS accuracy validator |
| `backend/app/engine.py` | Velocity-compensated GPS filter, `LegacyPositionOnlyGpsEmaFilter`, `ELMS-001` forward filters, safety-gated directional moves |
| `backend/app/services/{vehicle_service,emergency_service,corridor_service,alert_service}.py` | Mission-scoped state ledger, conflict resolution, TTL filtering, sim namespace isolation, strict `$nearSphere` error raising |
| `backend/app/simulator.py` | Multi-scale `N=4..100`, synthetic lane verification on `V101`/`V102`, run cleanup |
| `backend/app/main.py` & `backend/app/routes/{auth,emergency,vehicles,alerts,simulation,websocket}.py` | Rotating file logging, rate limiter middleware, `/health/live`, `/health/ready`, `/health` 503, auth dependencies, `DELETE /api/vehicles/{id}` |
| `backend/tests/{test_engine,test_api_and_simulation,test_phase1_remediations}.py` | Pre-fix repros + 20 full-coverage unit/API/concurrency/security/DB tests |

---

## 3. Newly Discovered Issues During Phase 1

1. **Adjacent-Space $O(N^2)$ Latency Growth:** `engine_mean_ms` rose from `7.73 ms` (`N=100`) to `218.51 ms` (`N=1000`) due to `_check_adjacent_space` nested scanning; spatial bucketing recommended in optimization phase.
2. **Legacy Baseline `closing_speed` Regression Caught in TDD:** Attempting to change ETA from `d / v_eff` to closing speed shifted `V101` (`60 m`, `22 km/h`) ETA from `4.0 s` to `6.75 s`, breaking `< 5s` critical proximity parity. Reverted immediately to exact baseline `eta_sec = dist_m / v_eff`.
3. **Conflicting-Corridor Persistence Gap:** Caught in `test_three_concurrent_emergencies`: persisting downgraded `GENERAL_WARNING` needed `safety_status = CONFLICTING_CORRIDORS` in `vehicle_emergency_states` so `GET /api/alerts/{id}` wouldn't promote the non-downgraded emergency's lateral move. Fixed and verified.

---

## 4. Recommended Next Phase

Proceed immediately to **Generations 2–6**:
- Update `emergency_app/` and `driver_app/` to a calm light/charcoal-slate shared design system (**no black or dark-blue backgrounds**), wire `/api/auth/session` + new safety advisories + English/Telugu/Tamil localization + readiness/setup/research views, run full `flutter analyze`, `flutter test`, APK builds, and end-to-end verification.
