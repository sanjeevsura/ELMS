# ELMS Complete Technical Audit (`ELMS_COMPLETE_TECHNICAL_AUDIT.md`)

**Audit Date:** 2026-12-28  
**Scope:** Complete static + live verification audit of `backend/`, `emergency_app/`, `driver_app/`, root documentation, MongoDB 7.0.15 integration, Firebase wiring, and Android debug builds.  
**Production Code Modified:** **Zero.** All artifacts reside solely under `audit_reports/`.

---

## 1. Development History (Documented vs. Inferred)

Because the workspace is **not a Git repository** (`git status` fails with `fatal: not a git repository`), commit logs do not exist. Development progression is reconstructed from persisted file timestamps, artifact history (`backend/exports/`, `audit_reports/evidence/historical_screenshots/`), and current source/README mismatches:

- **Documented / Evidenced Progression:**
  1. **Core FastAPI + Geospatial Engine (`README.md`, `backend/app/engine.py`):** Built with deterministic constants (`T=30s`, `V_MIN=12.0`, `W=7.0`, `S_TH=35.0`), 6-waypoint prediction, 7 m Shapely corridor polygon, GPS EMA (`alpha=0.35`), and Motor async MongoDB 7.0.15 persistence.
  2. **Deterministic Simulator & Research Exports (`backend/exports/*.csv`, 2026-12-13):** Six historical simulation CSVs (`SIM-0B34C9B3`..`SIM-EB09158E`) show early simulation validation runs.
  3. **ELMS Command HUD Upgrade (`emergency_app/`, 2026-12-13):** Refactored `emergency_app` UI to separate locked vehicle identity (`AMB001`) from `EmergencyType` selection (`AMBULANCE`/`FIRE`/`POLICE`) via `MissionActivationScreen`, `RadarPulse`, `DirectionalCone`, `CorridorOverlay`, `TelemetryPanel` sparkline, and `VehicleInformationPanel`. Historical `new_emg_*.png` screenshots document this phase.
  4. **FCM Integration Layer (`backend/app/notification_service.py`, `driver_app/`, `emergency_app/`):** Added `firebase-admin` in `backend/requirements.txt`, `POST /api/vehicles/{id}/fcm-token`, `fcm_dispatch_latency_ms` tracking, and `firebase_core` / `firebase_messaging` / `flutter_local_notifications` in `driver_app`. However, credential files (`firebase-service-account.json`, both `google-services.json`) were never retained on disk.
- **Inferred / Documentation Drift Bugs:**
  - `emergency_app/README.md` still describes the pre-HUD layout, and `driver_app/README.md` still states `TODO: FIREBASE_FCM_HOOK` despite `PushNotificationService` already importing `firebase_messaging` and `.env` enabling `ENABLE_FCM=true`.
  - `driver_app/build/app/outputs/flutter-apk/app-debug.apk` on disk before this audit dated back to `2026-12-13 02:01` (pre-FCM Gradle build); rebuilt and verified today (`2026-12-28`, `155.89 MB`).

---

## 2. Database & Integration Audit

### MongoDB 7.0.15 (`elms_database`)
Verified live via `LIVE-01` and index inspection (`audit_reports/evidence/live_audit_results.json`):
- **6 Collections / 16 Indexes Initialized:**
  - `emergencies` (`emergencies_location_2dsphere`, `emergencies_id_unique`, `emergencies_status_updated`)
  - `vehicles` (`vehicles_location_2dsphere`, `vehicles_id_unique`, `vehicles_last_seen`, `vehicles_is_simulated`)
  - `alerts` (`alerts_id_unique`, `alerts_vehicle_created`, `alerts_emergency_created`)
  - `metrics` (`metrics_run_cycle`, `metrics_timestamp`)
  - `acknowledgements` (`ack_alert_unique`, `ack_vehicle_time`)
  - `simulation_runs` (`sim_run_unique`)
- **Verified Issues:**
  - **Startup Hang on DB Failure (`DB-DOWN` FAIL):** When pointed at unreachable port `27099`, Uvicorn blocked in `Waiting for application startup` past 8 s (waiting on Motor's default 30 s `serverSelectionTimeoutMS`).
  - **Silent `$nearSphere` Exception Fallback (`vehicle_service.py:122`):** Catches generic `Exception` and falls back to full-collection Python Haversine filtering (needed for `mongomock_motor`, dangerous if hiding production index outages).
  - **Stale Vehicle Accumulation:** Leftover `LOAD00..LOAD19` vehicles from `LIVE-09` persisted in `db.vehicles` and were evaluated during subsequent `SIM-C21DB116` simulation run (`task-666`). Zero TTL or inactive cleanup exists.
  - **Backup / Recovery / Security:** No automated snapshots (`mongodump`), no SCRAM auth, no TLS.

### External Service Integrations
| Service | Integration State | Verification Evidence | Blocking Gap |
|---|---|---|---|
| **MongoDB 7.0.15 (Local)** | **Fully Integrated (Local Dev)** | `LIVE-01`..`LIVE-09` on live server | No TLS/auth/backups; startup hang on unreachable URI |
| **WebSockets (`/ws/*`)** | **Fully Integrated** | `LIVE-05` targeted routing + `0.39–1.02 ms` PING/PONG | No auth; held in single-worker process RAM |
| **Firebase Cloud Messaging (FCM)** | **Partially Integrated / Blocked at Runtime** | `pytest` passes with monkeypatched `messaging.send`; live `/health` reports `fcm_initialized: false` | `firebase-service-account.json` & both `google-services.json` absent; `Message.token` deprecation warning |
| **OpenStreetMap Tile Server** | **Partially Integrated** | `flutter_map` configured in both apps | `tile.openstreetmap.org` returned HTTP `400` during Flutter tests; violates bulk OSM tile policy at scale |
| **Android TTS & Vibration** | **Implemented, Unverified Live** | Code inspected in `AudioHapticService`; mocked in `driver_app/test/` | Physical/GUI test blocked by headless emulator ANR |

---

## 3. UI/UX Audit

### Emergency App (`emergency_app/`)
- **Strengths:** Cohesive `#090D16` automotive HUD theme (`hud_theme.dart`), clean separation between locked vehicle ID (`AMB001`) and mission classification (`MissionActivationScreen`), expandable GPS chip, interactive `VehicleInformationPanel`, and responsive layout verified cleanly on standard and compact viewports (`flutter test`: `5/5 PASS`, `flutter analyze`: `0 issues`).
- **Gaps:** Lacks destination selector UI (`destination` field in corridor engine is unused from the app); hardcodes Bengaluru fallback start coordinate `(12.9716, 77.5946)` when GPS is off; live touch/map interaction could not be visually verified today due to `Pixel_8` headless SystemUI ANR (`BLOCKED`).

### Driver App (`driver_app/`)
- **Strengths:** Calm, distraction-minimized safety hierarchy keeping `LaneGuidancePainter`, `ActionBanner`, `ACKNOWLEDGE & CLEAR LANE`, `ObstructionGauge`, and `Target Action` pill immediately visible without scrolling (`flutter test`: `3/3 PASS`, `flutter analyze`: `0 issues`). Avoids TTS/vibration spam via `lastSpokenAction` check.
- **Gaps:** No Android foreground location service notification when minimized; `widget_test.dart` leaks `LateInitializationError` from unmocked `flutter_local_notifications`; live HUD/TTS/vibration/FCM runtime behavior on `Pixel_8` blocked today by headless SystemUI ANR.

---

## 4. Evidence-Based Completion Assessment

**Scoring Methodology:** `Verified Completion (%) = (VERIFIED WORKING / Total Applicable Features) × 100`. Features classified `PARTIALLY IMPLEMENTED`, `IMPLEMENTED BUT UNVERIFIED`, `MOCK OR SIMULATED`, `BROKEN`, or `MISSING` are **excluded** from the numerator and reported separately. Full line-by-line inventory is in `audit_reports/ELMS_FEATURE_STATUS.csv`.

| Component | Total Applicable Features | Verified Working | Unverified | Partial | Broken | Mock / Sim | Missing | Verified Completion % |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Backend | 11 | 8 | 0 | 2 | 0 | 0 | 1 | **72.7%** |
| Corridor Engine | 6 | 3 | 0 | 2 | 1 | 0 | 0 | **50.0%** |
| Database | 1 | 1 | 0 | 0 | 0 | 0 | 0 | **100.0%** |
| Emergency App | 5 | 0 | 2 | 3 | 0 | 0 | 0 | **0.0%** |
| Driver App | 4 | 1 | 2 | 1 | 0 | 0 | 0 | **25.0%** |
| Notifications | 3 | 0 | 1 | 0 | 0 | 2 | 0 | **0.0%** |
| Security | 3 | 0 | 0 | 0 | 1 | 0 | 2 | **0.0%** |
| UI/UX | 2 | 2 | 0 | 0 | 0 | 0 | 0 | **100.0%** |
| Testing | 2 | 1 | 0 | 1 | 0 | 0 | 0 | **50.0%** |
| Deployment | 2 | 0 | 0 | 0 | 1 | 0 | 1 | **0.0%** |
| Documentation | 1 | 0 | 0 | 1 | 0 | 0 | 0 | **0.0%** |
| Research Readiness | 1 | 0 | 0 | 1 | 0 | 0 | 0 | **0.0%** |
| **TOTAL** | **41** | **16** | **5** | **11** | **3** | **2** | **4** | **39.02%** |

> **Honest Interpretation:** Code-level implementation breadth is high (~`78%` of features exist in code as `VERIFIED` + `UNVERIFIED` + `PARTIAL` = `32 / 41`), **but strictly verified end-to-end functionality stands at `39.02%` (`16 / 41`)** because of two live algorithmic failures (`LIVE-06`, `LIVE-07`), missing Firebase credentials blocking live FCM testing, missing security/auth controls, and headless Android emulator SystemUI ANR blocking live mobile UI interaction during this audit.
