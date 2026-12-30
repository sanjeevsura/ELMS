# ELMS Master Feature Registry (Final Classification)

**Repository:** `sanjeevsura/ELMS`  
**Feature Branch:** `feat/elms-master-upgrade` (base `main` preserved at `c6fd7eb`)  
**Verification Date:** 2026-12-30  
**Levels:** `L0` Missing · `L1` Basic · `L2` Partially Functional · `L3` Integrated & Automated-Tested · `L4` Physical-Device Verified · `L5` Production Validated

| Feature ID | Feature Name | Component | Implementation File(s) | Working Level | Evidence / Gate | Blocker (if any) |
|---|---|---|---|---|---|---|
| `COR-01` | Dynamic emergency corridor allocation | Backend Engine | `backend/app/engine.py` | **L3** | `pytest` 27/27 + `master_live_results.json` | Field GPS trial (`L4`) |
| `COR-02` | IEEE baseline algorithm (`T=30s`, `V_MIN=12`, `W=7m`, 6 wps) | Backend Engine | `backend/app/config.py`, `backend/app/engine.py` | **L3** | `test_engine.py` + `BENCH-434E7EB4` | — |
| `COR-03` | 30-second trajectory prediction & destination clamp | Backend Engine | `backend/app/engine.py` | **L3** | `test_path_prediction_six_waypoints_and_7m_valid_corridor` | — |
| `COR-04` | 7m GeoJSON ENU corridor polygon | Backend Geo | `backend/app/utils/geo_utils.py` | **L3** | Valid shapely closed ring verified | — |
| `COR-05` | Six predictive waypoints with timestamps | Backend Engine | `backend/app/engine.py` | **L3** | `test_engine.py` | — |
| `COR-06` | Obstruction scoring (`0.35 Sp + 0.45 So + 0.20 Seta`) | Backend Engine | `backend/app/engine.py` | **L3** | `test_obstruction_scoring_exact_formula` | — |
| `COR-07` | Circular weighted heading (`0.7 gyro + 0.3 dest >5 km/h`) | Backend Geo | `backend/app/engine.py`, `geo_utils.py` | **L3** | `test_circular_heading_wraparound` | — |
| `COR-08` | ETA-based scoring (`ETA_CAP=45s`, critical `<5s`) | Backend Engine | `backend/app/engine.py` | **L3** | `test_engine.py` | — |
| `COR-09` | ENU segment merge + `bisect` `O(N log N)` optimization | Backend Engine | `backend/app/engine.py` | **L3** | `N=1000` `<150ms`, `N=5000` `<500ms`, `N=10000` benchmarked | — |
| `COR-10` | Longitudinal ahead-of-path filter (`ELMS-001`) | Backend Engine | `backend/app/engine.py` | **L3** | `BEHIND1` suppressed in pytest & live MongoDB | — |
| `COR-11` | Opposite (`>135°`), parallel (`>6.5m`), perpendicular (`45°-135°`) filter | Backend Engine | `backend/app/engine.py` | **L3** | `test_perpendicular_filter_and_strict_safety_gate` | — |
| `COR-12` | Road-aware routing V2 (polyline projection & resampling) | Backend Routing | `backend/app/engine.py`, `routing.py` | **L3** | `test_road_aware_v2_and_uncertainty_aware_v3_corridors` | Live OSRM mirror provisioning |
| `COR-13` | Uncertainty-aware routing V3 (adaptive half-width) | Backend Engine | `backend/app/engine.py` | **L3** | `test_generation1_extensions.py` | — |
| `COR-14` | Degraded geodesic routing confidence gating | Backend Engine/Routing | `backend/app/routing.py`, `engine.py` | **L3** | `routing_confidence=DEGRADED_GEODESIC` blocks directional moves | — |
| `COR-15` | Operational non-directional safety default (`SAFETY_STRICT_NON_DIRECTIONAL`) | Backend Engine/Config | `backend/app/config.py`, `engine.py`, `.env.example` | **L3** | Verified safe advisories in apps & `test_master_completion.py` | — |
| `COR-16` | Route preview, deviation detection (`>35m`) & reroute API | Backend Routing | `backend/app/routes/emergency.py`, `routing.py` | **L3** | `/api/emergency/reroute-check` live Mongo verified | — |
| `COR-17` | Concurrent emergency isolation & polygon overlap (`ELMS-002`) | Backend Services | `backend/app/services/{emergency,corridor}_service.py` | **L3** | `AMB001`+`FIRE001`+`POL001` concurrent & overlap verified | — |
| `COR-18` | `AMBULANCE`, `FIRE`, `POLICE` dispatch types | Backend Models/API | `backend/app/models.py`, `routes/emergency.py` | **L3** | `POL001` tested in pytest & live MongoDB | — |
| `COR-19` | Velocity-compensated GPS EMA filter & jump/stale rejection | Backend Engine | `backend/app/engine.py` | **L3** | `27.51m` lag reduced `<2m`; jumps rejected | — |
| `COR-20` | Alert cooldown hysteresis (`ALERT_COOLDOWN_SEC`) | Backend Services | `backend/app/services/corridor_service.py` | **L3** | Guarded non-critical flapping | — |
| `COR-21` | Live MongoDB 9.0 `$nearSphere` + 16 indexes + backup/restore | Backend DB | `backend/app/database.py`, `scripts/backup_restore.py` | **L3** | `db_backup_exit_code=0`, `db_restore_exit_code=0` | Managed TLS/SCRAM hosting |
| `COR-22` | Anonymous bearer auth, RBAC, token revocation & unit authorization | Backend Security | `backend/app/security.py`, `routes/auth.py` | **L3** | `401`/`403`/`/revoke` verified in pytest & live | — |
| `COR-23` | Offline/cached emergency facilities API (`Hospitals/Fire/Police`) | Backend Facilities | `backend/app/services/facility_service.py`, `routes/facilities.py`, `data/facilities_in.json` | **L3** | `/api/facilities/nearby` & `/search` verified | Regional live dataset sync feed |
| `COR-24` | Operational analytics API (`daily/weekly/monthly`) | Backend Admin | `backend/app/routes/admin.py` | **L3** | `/api/admin/analytics` verified | — |
| `ALT-01` | 8 Severity states + `PASSED`/`CLEARED`/`EXPIRED`/`CONNECTION_UNAVAILABLE` | Backend & Apps | `backend/app/models.py`, `driver_app` | **L3** | Verified expiry + stop transitions | — |
| `ALT-02` | Receipt confirmation (`DEVICE_RECEIPT_CONFIRMED`, `DISPLAYED`) & Ack RTT | Backend Alerts | `backend/app/routes/alerts.py`, `alert_service.py` | **L3** | Live Mongo verified | — |
| `ALT-03` | Targeted WebSocket routing & snapshot reconnect sync | Backend WS | `backend/app/routes/websocket.py`, `websocket_manager.py` | **L3** | `test_generation1_extensions.py` & live E2E | — |
| `ALT-04` | Firebase FCM push notifications & background wake | Notifications | `backend/app/notification_service.py`, `push_notification_service.dart` | **L2 (BLOCKED)** | Mocked pytest PASS; live push **BLOCKED** | Missing Firebase JSON credentials |
| `CMD-01` | Readiness Hub, ID-first unit lookup, Mission Activation & Report export | `emergency_app` | `emergency_app/lib/screens/` | **L3** | `10/10` Flutter tests PASS | Physical phone trial |
| `CMD-02` | Bundled offline facilities, live OSM search, map-pin & recents/saved | `emergency_app` | `facility_repository.dart`, `mission_activation_screen.dart` | **L3** | Verified offline hospital load & UI flow | Live OSRM/Nominatim field test |
| `CMD-03` | Route deviation detection, destination arrival & Mission History search | `emergency_app` | `emergency_controller.dart`, `mission_history_screen.dart` | **L3** | Static + controller integration verified | Live road drive |
| `CMD-04` | Deterministic Command Voice Assistant (EN/TE/TA + confirmation dialog) | `emergency_app` | `voice_assistant_service.dart`, `emergency_dashboard_screen.dart` | **L3** | Intent unit tests PASS | Physical speaker/mic test |
| `CMD-05` | Universal Debug APK & Signed Release APK | `emergency_app` | `android/app/build.gradle.kts` | **L3 / BLOCKED** | Debug APK `176,857,635 B` built; Release **BLOCKED** | Missing `android/key.properties` |
| `DRV-01` | Anonymous registration, consent history, complete withdrawal & purge | `driver_app` | `driver_controller.dart`, `driver_settings_modal.dart` | **L3** | Verified consent withdrawal + audit logs | — |
| `DRV-02` | Movement-aware Drive Mode with speed hysteresis (`>=10` / `<=4 km/h`) | `driver_app` | `driver_models.dart`, `driver_controller.dart` | **L3** | Hysteresis unit test PASS | Field road test |
| `DRV-03` | Offline pending sync queue (`OfflineSyncQueue`) + exponential backoff | `driver_app` | `offline_sync_queue.dart`, `driver_controller.dart` | **L3** | Deduplication & queue unit test PASS | Field cellular drop test |
| `DRV-04` | Localized EN/TE/TA advisories, TTS pitch/rate sliders, deterministic voice | `driver_app` | `audio_haptic_service.dart`, `elms_components.dart` | **L3** | EN/TE/TA & voice command tests PASS | Native TE/TA TTS engine check |
| `DRV-05` | Universal Debug APK & Signed Release APK | `driver_app` | `android/app/build.gradle.kts` | **L3 / BLOCKED** | Debug APK `186,715,977 B` built; Release **BLOCKED** | Missing `android/key.properties` |
| `CTL-01` | ELMS CONTROL console (role auth, live map, analytics CSV/JSON/PDF, facilities, lab) | `elms_control/` | `elms_control/{index.html,styles.css,app.js}` | **L3** | HTTP 200 + live Edge screenshots `control_desktop/mobile.png` | Production auth deployment |
| `WEB-01` | ELMS WEB PWA (no fake GPS fallback, offline shell SW, history, EN/TE/TA) | `elms_web/` | `elms_web/{index.html,app.js,manifest.json,sw.js,icon.svg}` | **L3** | HTTP 200 + headless `web_mobile.png` + CSS fix | Browser geolocation on HTTPS |
| `RES-01` | Isolated Research Lab (18 scenarios + `N=4..10,000` benchmarks) | Backend Research | `backend/app/routes/research.py` | **L3** | `18/18` scenarios + `BENCH-434E7EB4` (`N=4..10,000`) PASS | Field ground-truth dataset |
| `OPS-01` | Dockerfile, Compose, Nginx TLS proxy, GitHub Actions CI, Backup CLI | `deploy/`, `.github/` | `backend/Dockerfile`, `docker-compose.yml`, `deploy/nginx.conf`, `.github/workflows/ci.yml` | **L2 (Deploy BLOCKED)** | Config validated + DB backup CLI exit 0 | No Docker daemon / hosting auth |
