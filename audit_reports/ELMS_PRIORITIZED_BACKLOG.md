# ELMS Prioritized Improvement Backlog (`ELMS_PRIORITIZED_BACKLOG.md`)

**Generated:** 2026-12-28 from audited codebase + live runtime testing (`LIVE-01`–`LIVE-09`).  
**Note:** No items below have been implemented during this read-only audit phase.

---

## P0 — Critical Blockers

| Issue ID | Description | Severity | Root Cause | Affected Files | Recommended Solution | Dependencies | Effort | Acceptance Criteria |
|---|---|---|---|---|---|---|---|---|
| **ELMS-001** | **Trailing vehicles receive false positive obstructing alerts** | CRITICAL | `CorridorDecisionEngine.evaluate_vehicles` computes `long_m` (`< 0` behind origin) but never filters `long_m < 0` before scoring/decisioning (`LIVE-06`: `BEHIND1` at `-80m` got score `92.03` & `MOVE_RIGHT_WHEN_SAFE`). | `backend/app/engine.py:321,355-461`, `backend/app/utils/geo_utils.py:157-161` | Treat `long_m < 0` as behind emergency vehicle -> score `0.0`, action `NO_ALERT` (with optional brief grace band `[-5m, 0)` only if GPS jitter requires, documented in config); add unit test in `test_engine.py`. | None | 0.5 day | Vehicle at `long_m = -80m` returns `obstruction_score = 0.0`, `assigned_action = NO_ALERT`, `safety_status = BEHIND_EMERGENCY`. |
| **ELMS-002** | **Concurrent emergencies wipe each other's driver alert states** | CRITICAL | `vehicles.last_dispatched_action` is a single global scalar reset via `db.vehicles.update_many({}, ...)` on `start_emergency` & `stop_emergency` (`LIVE-07` FAIL). | `backend/app/services/emergency_service.py:84-87,144-147`, `backend/app/services/corridor_service.py`, `backend/app/models.py` | Key `last_dispatched_actions` per `emergency_id` (dict on `vehicles` or separate `(emergency_id, vehicle_id)` state collection) and clear only matching `emergency_id` on stop. | None | 1 day | `LIVE-07` passes: stopping `AMB001` preserves `FIRE001`'s active driver action state. |
| **ELMS-003** | **FCM credentials missing (`ENABLE_FCM=true` fails startup init) & unignored filename** | CRITICAL | `backend/.env` sets `ENABLE_FCM=true` & `FIREBASE_CREDENTIALS_PATH=firebase-service-account.json` (absent on disk), and `google-services.json` absent in both apps; `backend/.gitignore` omits `firebase-service-account.json`. | `backend/.env`, `backend/.gitignore`, missing root `.gitignore`, `emergency_app/android/app/`, `driver_app/android/app/` | Add root `.gitignore` ignoring all `*service-account*.json`, `google-services.json`, `.env`; supply credentials locally in dev or set `ENABLE_FCM=false` explicitly when offline; run live device FCM test. | Firebase project access | 0.5 day | Git status excludes all secrets cleanly; either real push delivers on Android or `ENABLE_FCM=false` runs cleanly without init errors. |

---

## P1 — Essential Functionality

| Issue ID | Description | Severity | Root Cause | Affected Files | Recommended Solution | Dependencies | Effort | Acceptance Criteria |
|---|---|---|---|---|---|---|---|---|
| **ELMS-004** | **Straight-line corridor diverges from curved roads & lacks destination picker UI** | HIGH | `engine.py` projects constant `H_eff` ray without road-network snapping; `emergency_app` never sends `destination`. | `backend/app/engine.py`, `emergency_app/lib/screens/` | Add optional OSRM/Valhalla road-snapping polyline option & destination selector in `emergency_app` Mission Activation screen. | Map routing API or local OSM graph | 3–5 days | Curved urban path snaps waypoints to road segments; destination selectable in `emergency_app`. |
| **ELMS-005** | **Self-vehicle evaluation & silent `$nearSphere` fallback masking errors** | HIGH | `corridor_service.py` does not exclude `emergency.vehicle_id`; `vehicle_service.py:122` catches all `Exception` and silently falls back to Python scan. | `backend/app/services/corridor_service.py:78-108`, `backend/app/services/vehicle_service.py:122` | Exclude `vehicle_id != emergency_id` in query; restrict Haversine fallback strictly to explicit test-driver flag (`APP_ENV=test`) so real Mongo errors surface loudly. | None | 0.5 day | Self-vehicle ignored; real DB index errors raise explicit HTTP 500/log alerts. |
| **ELMS-006** | **Driver background GPS tracking when minimized** | HIGH | `driver_app` `DriverLocationService` uses foreground stream without Android foreground service notification (`ACCESS_BACKGROUND_LOCATION`). | `driver_app/android/app/src/main/AndroidManifest.xml`, `driver_app/lib/services/driver_location_service.dart` | Add `flutter_background_service` or Android foreground location notification when Live GPS is active. | Android permission flow | 1.5 days | Minimized `driver_app` continues sending 1.5 s GPS updates on Android emulator/device. |
| **ELMS-007** | **Low-speed stationary heading jitter (`< 5 km/h`) & position-only EMA lag bias (`~27.5 m` at `54 km/h`)** | HIGH | `engine.py` uses pure positional EMA ($\alpha=0.35$) without velocity feed-forward (`27.51 m` lag observed in `SIM-C9D16858`) and drops destination blending `< 5 km/h`. | `backend/app/engine.py:101-125,254-262` | Retain last valid moving `H_eff` when speed `< 5 km/h`; add velocity-compensated prediction step (`p_pred = p_prev + v*dt`) before EMA fusion to eliminate moving-vehicle lag. | None | 1 day | Stationary heading jitter eliminated; moving vehicle EMA lag reduced `< 3 m` at constant velocity. |

---

## P2 — Reliability & Security

| Issue ID | Description | Severity | Root Cause | Affected Files | Recommended Solution | Dependencies | Effort | Acceptance Criteria |
|---|---|---|---|---|---|---|---|---|
| **ELMS-008** | **Zero authentication / RBAC across REST & WebSockets (`SEC-01`, `SEC-02`, `SEC-09`)** | CRITICAL | All routes open anonymously; any client can spoof `AMB001`, stop missions, or monitor `/ws/live`. | `backend/app/routes/*.py`, `backend/app/main.py` | Add JWT / API-key middleware verifying caller identity and `vehicle_id` / role (`emergency`, `driver`, `observer`). | Auth strategy decision | 2–3 days | Unauthenticated mutation & driver WS connections return `401`/`403` (or WS close `1008`). |
| **ELMS-009** | **Cleartext HTTP/WS traffic (`SEC-03`) & permissive CORS (`SEC-07`)** | CRITICAL | Apps connect over `http://`/`ws://` with `usesCleartextTraffic="true"`; backend sets `CORS_ORIGINS="*"` + `allow_credentials=True`. | `AndroidManifest.xml` (both apps), `backend/app/main.py:46-52`, `.env.example` | Enforce HTTPS/WSS in production flavor, configure domain-specific CORS allowlist (`allow_credentials=False`). | TLS cert / reverse proxy | 1 day | Release APKs disallow cleartext traffic; CORS rejects unapproved origins. |
| **ELMS-010** | **Rate limiting & DB startup timeout resilience (`SEC-06`)** | HIGH | Missing rate limits; Motor `serverSelectionTimeoutMS` hangs startup ~30s when Mongo is down (`mongo_down_test.log`). | `backend/app/database.py`, `backend/app/main.py`, `backend/app/routes/` | Set `serverSelectionTimeoutMS=3000`, add graceful degraded mode or fast fail log, and add `slowapi` per-IP/vehicle rate limits. | None | 1 day | Backend responds/fails deterministically within 3s on DB outage; `/location` flood throttled with `429`. |

---

## P3 — Performance & Optimization

| Issue ID | Description | Severity | Root Cause | Affected Files | Recommended Solution | Dependencies | Effort | Acceptance Criteria |
|---|---|---|---|---|---|---|---|---|
| **ELMS-011** | **Single-process RAM state blocks multi-worker Uvicorn scaling** | MEDIUM | `GpsEmaFilter._states`, `ConnectionManager`, `SimulationController`, and `_in_memory_cache` reside in local process memory. | `engine.py`, `websocket_manager.py`, `simulator.py`, `metrics.py` | Move EMA states, simulation ticker lock, and WS fan-out to Redis pub/sub when scaling >1 worker. | Redis | 2–3 days | Backend runs with `--workers 4` with consistent EMA smoothing and targeted WS delivery. |
| **ELMS-012** | **File logging & MongoDB TTL retention** | LOW | `backend/logs/` is empty (console-only logger); unbounded growth of `metrics` and `alerts`. | `backend/app/main.py`, `backend/app/database.py` | Add rotating file handler in `logs/` and configurable MongoDB TTL index on ephemeral telemetry. | None | 0.5 day | `backend/logs/elms.log` populated cleanly; old test telemetry pruned automatically. |

---

## P4 — UI/UX & Client Quality

| Issue ID | Description | Severity | Root Cause | Affected Files | Recommended Solution | Dependencies | Effort | Acceptance Criteria |
|---|---|---|---|---|---|---|---|---|
| **ELMS-013** | **Authorized OSM/commercial tile provider + User-Agent header** | MEDIUM | Direct `tile.openstreetmap.org` requests return HTTP 400 in headless test runs and violate OSM bulk policy. | `emergency_app/lib/widgets/emergency_map.dart`, `driver_app/lib/screens/driver_dashboard_screen.dart` | Configure custom `userAgentPackageName` / commercial tile URL via settings/env with dark offline fallback grid. | Tile key | 0.5 day | Map tiles load cleanly without 400 errors and comply with provider TOS. |
| **ELMS-014** | **Expand Flutter integration & push service tests** | MEDIUM | Widget tests mock WS/audio (`FakeEmergencyWsService`, `FakeAudioHapticService`) and log `LateInitializationError` on `flutter_local_notifications`. | `emergency_app/test/`, `driver_app/test/` | Mock `FlutterLocalNotificationsPlatform` cleanly in tests; add tests for `SettingsScreen`, `MissionActivationScreen`, active corridor overlay, and reconnect state transitions. | None | 1 day | Zero test warnings; >80% widget/controller branch coverage. |
| **ELMS-015** | **Replace deprecated `firebase_admin.messaging.Message.token` usage** | LOW | `notification_service.py:196` raises `DeprecationWarning` in `firebase-admin==7.8.0`. | `backend/app/notification_service.py:196` | Check `firebase-admin` 7.8.0 FCM v1 API signature (`token` vs `fid` migration note) and silence/update cleanly. | None | 0.25 day | Zero deprecation warnings in `pytest`. |

---

## P5 — Deployment, Repo Hygiene & Research Documentation

| Issue ID | Description | Severity | Root Cause | Affected Files | Recommended Solution | Dependencies | Effort | Acceptance Criteria |
|---|---|---|---|---|---|---|---|---|
| **ELMS-016** | **Initialize Git repository, clean artifacts, & update stale app READMEs** | HIGH | No `.git` repo; no root `.gitignore`; `driver_app/README.md` & `emergency_app/README.md` predate HUD/FCM updates; 6 old Dec 13 CSVs sit in `backend/exports/`. | Root `.gitignore`, `driver_app/README.md`, `emergency_app/README.md`, `backend/exports/` | Create root `.gitignore`, refresh both app READMEs to match actual code, exclude `build/` (currently >4 GB across both Flutter apps!) and old CSV exports, and push verified clean repo. | User confirmation | 0.5 day | `git status` clean of secrets/`build/` caches; docs match 100% of implemented files. |
| **ELMS-017** | **Android Release Signing Configuration (`SEC-12`)** | MEDIUM | Both apps sign `release` build type with debug keystore. | `emergency_app/android/app/build.gradle.kts`, `driver_app/android/app/build.gradle.kts` | Configure `key.properties`-backed release signing config outside Git. | Keystore | 0.25 day | `flutter build apk --release` produces signed release APK cleanly. |
| **ELMS-018** | **Multi-Scenario Field / Large-Scale Simulation Experiments** | MEDIUM | Current experiments use synthetic straight-road `V101`–`V104` loop + 20-vehicle load burst; lacks `N=50/100` scaling curves and intersection turning baselines for paper. | `backend/app/simulator.py`, research scripts | Add multi-density benchmark scenarios (after fixing `ELMS-001` and `ELMS-002`) and capture real-device / emulator end-to-end RTT distributions. | `ELMS-001`, `ELMS-002` | 2 days | Reproducible CSV tables across `N=4, 10, 25, 50` vehicles ready for IEEE paper. |

---

## Features to Remove / Refactor vs. High-Value Additions

- **Consider Removing / Cleaning Up:**
  - `backend/app/notifications.py`: 5-line compatibility wrapper around `notification_service.py` (consolidate after updating tests/imports).
  - Pre-existing historical `backend/exports/elms_metrics_SIM-*.csv` files from Dec 13 before archiving research datasets cleanly into an explicit `experiments/` tag.
- **High-Value Additions:**
  - **Road-snapped trajectory matching** (OSRM / map-matching) so curved roads generate realistic corridors.
  - **Explicit driver-side "Cannot Safely Yield" feedback action** alongside "Acknowledge & Clear Lane" for richer research compliance telemetry.
