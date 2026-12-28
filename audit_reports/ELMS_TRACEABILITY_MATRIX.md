# ELMS Requirements Traceability Matrix (`ELMS_TRACEABILITY_MATRIX.md`)

**Branch:** `feat/elms-master-upgrade`  
**Date:** 2026-12-28  
**Policy:** Every item maps directly to verified source files and observed test/runtime evidence. No mock-only claims are marked as hardware-verified; missing external credentials/devices are marked `BLOCKED`.

---

## 1. IEEE Paper Mathematical & Core Functional Baseline

| Req ID | Requirement | Implementation Files | Test / Verification Evidence | Status |
|---|---|---|---|---|
| **PAPER-01** | 30 s prediction horizon, `v_eff = max(v/3.6, 12.0 m/s)`, 7 m corridor (`HALF_WIDTH=3.5 m`), 6 waypoints | `backend/app/config.py`, `backend/app/engine.py`, `backend/app/utils/geo_utils.py` | `test_effective_speed_minimum_clamp`, `test_path_prediction_six_waypoints_and_7m_valid_corridor` | **PASS** |
| **PAPER-02** | Circular heading blend `0.7*heading + 0.3*dest_bearing` (`speed > 5 km/h`), destination distance cap | `backend/app/engine.py`, `backend/app/utils/geo_utils.py` | `test_circular_heading_wraparound`, `test_path_prediction_six_waypoints_and_7m_valid_corridor` | **PASS** |
| **PAPER-03** | Radii (`D_SCORE=500 m`, `D_REL=250 m`, `D_STAY=200 m`, `D_GEN=400 m`, `ADJ_BUFFER=3 m`), `S_TH=35`, `ETA_CAP=45 s` | `backend/app/config.py`, `backend/app/engine.py` | `test_obstruction_scoring_exact_formula`, `test_minimum_intervention_decisions_and_dedup` | **PASS** |
| **PAPER-04** | Composite score `S_obs = 0.35*S_p + 0.45*S_o + 0.20*S_eta` | `backend/app/engine.py` | `test_obstruction_scoring_exact_formula` | **PASS** |
| **PAPER-05** | Six instruction states + direction (`>135°`), geometry, ahead-of-path filtering & deduplication | `backend/app/engine.py`, `backend/app/services/corridor_service.py` | `test_repro_elms001_trailing_and_self_vehicle_excluded`, `master_live_results.json` (`ahead_vs_behind_live_mongo`) | **PASS** |
| **PAPER-06** | Server-authoritative acknowledgement & CSV research metrics | `backend/app/services/alert_service.py`, `backend/app/metrics.py` | `test_full_emergency_vehicle_alert_ack_lifecycle`, `master_live_results.json` | **PASS** |

---

## 2. Upgraded Safety, Reliability, UX, Ecosystem & Research Features

| Req ID | Requirement | Implementation Files | Test / Verification Evidence | Status |
|---|---|---|---|---|
| **SAFE-01** | Ahead-of-path filtering (`long_m < 0`, `> D_p`, self-ID, stale TTL `30 s`, parallel `> 6.5 m`) | `backend/app/engine.py`, `backend/app/services/vehicle_service.py` | `test_phase1_remediations.py` (`8/8 PASS`), `master_live_results.json` | **PASS** |
| **SAFE-02** | Mission-scoped state (`vehicle_emergency_states`), multi-emergency isolation & conflict resolution | `backend/app/services/corridor_service.py`, `backend/app/services/emergency_service.py`, `backend/app/services/alert_service.py` | `test_repro_elms002_concurrent_emergencies_and_stale_exclusion`, `test_three_concurrent_emergencies_and_overlapping_conflict_resolution`, `master_live_results.json` | **PASS** |
| **SAFE-03** | Safety-gated directional maneuvers (require verified geometry + `gps_accuracy_m <= 8.0 m`; else `GENERAL_WARNING`) | `backend/app/engine.py` | `test_repro_unsafe_directional_fallback_without_verified_geometry` | **PASS** |
| **SAFE-04** | Velocity-compensated GPS EMA filter + stationary heading hold + out-of-order/jump rejection | `backend/app/engine.py`, `backend/app/utils/validators.py` | `test_repro_elms005_gps_velocity_compensated_filter_eliminates_lag`, `test_gps_stationary_heading_hold_and_out_of_order_rejection` | **PASS** |
| **REL-01** | Alert severity separation (`NOMINAL/WARNING/URGENT/CRITICAL/PASSED/CLEARED/EXPIRED`), expiry, & receipt confirmation | `backend/app/models.py`, `backend/app/engine.py`, `backend/app/services/alert_service.py` | `test_receipts_expiry_consent_mission_report_and_snapshot_sync`, `master_live_results.json` | **PASS** |
| **REL-02** | MongoDB bounded timeout (`1500 ms`), `/health/live`, `/health/ready` (503 on DB outage), WS `SNAPSHOT_SYNC` | `backend/app/database.py`, `backend/app/main.py`, `backend/app/routes/websocket.py` | `test_auth_session_enforcement_rate_limit_and_db_health_separation`, `test_receipts_expiry_consent_mission_report_and_snapshot_sync` | **PASS** |
| **SEC-01** | Anonymous HMAC-SHA256 bearer auth (`POST /api/auth/session`), role/subject binding on REST & WS, rate limiter | `backend/app/security.py`, `backend/app/routes/*.py`, `emergency_app/lib/services/api_client.dart`, `driver_app/lib/services/driver_api_client.dart` | `test_auth_session_enforcement_rate_limit_and_db_health_separation`, `master_live_results.json` (`auth_enforced_401`, `impersonation_blocked_403`) | **PASS** |
| **PRIV-01** | Explicit consent & complete withdrawal (`POST /api/vehicles/{id}/consent`, `DELETE /api/vehicles/{id}`), token redaction | `backend/app/services/vehicle_service.py`, `backend/app/routes/admin.py`, `driver_app/lib/screens/driver_dashboard_screen.dart` | `test_receipts_expiry_consent_mission_report_and_snapshot_sync`, `master_live_results.json` (`consent_withdrawn`) | **PASS** |
| **ROUTE-01** | Separate versioned road-aware module (`road_aware_v2`, `uncertainty_aware_v3`) + OSRM/geodesic preview | `backend/app/routing.py`, `backend/app/engine.py`, `backend/app/routes/emergency.py` | `test_road_aware_v2_and_uncertainty_aware_v3_corridors`, `test_route_preview_and_research_endpoints` | **PASS** |
| **UX-01** | Shared Day (Warm Ivory `#F7F8F2` / Porcelain / Sage) & Low-Light Olive themes (zero black/dark blue), `48dp` targets, `320px–768px` responsive | `emergency_app/lib/core/theme/hud_theme.dart`, `emergency_app/lib/core/design/elms_components.dart`, `driver_app/lib/theme/driver_hud_theme.dart`, `driver_app/lib/widgets/elms_components.dart` | `emergency_app` `flutter analyze` (0 issues) & `7/7` widget tests; `driver_app` `flutter analyze` (0 issues) & `4/4` widget tests | **PASS** |
| **CMD-01** | ELMS COMMAND Readiness Hub, Destination Presets, Route Preview, Live/Sim toggle, Uncertainty Halo, Mission Completion Report | `emergency_app/lib/screens/{readiness_hub_screen,mission_activation_screen,emergency_dashboard_screen,mission_report_screen}.dart` | `emergency_app/test/widget_test.dart` (`7/7 PASS`), debug APK build | **PASS** (UI unit/widget; device interactive pending) |
| **DRV-01** | ELMS DRIVE Consent banner, Freshness/Stale invalidation, Movement-aware Drive Mode, EN/TE/TA phrases & TTS, History `"Why this advisory?"` | `driver_app/lib/screens/driver_dashboard_screen.dart`, `driver_app/lib/widgets/{action_banner,alert_history_sheet,driver_settings_modal,elms_components}.dart` | `driver_app/test/widget_test.dart` (`4/4 PASS`) | **PASS** (UI unit/widget; physical audio/GPS pending) |
| **ECO-01** | ELMS CONTROL (`/control/`), ELMS WEB PWA (`/web/`), Isolated Research Console (`18` scenarios, replay, `N=4..1000` benchmark) | `elms_control/*`, `elms_web/*`, `backend/app/routes/{admin,research}.py` | `test_route_preview_and_research_endpoints`, `master_live_results.json` (`control_status=200`, `web_status=200`, `BENCH-1CF96339`) | **PASS** |
| **OPS-01** | Docker, Compose, Nginx TLS/WSS reverse proxy, GitHub Actions CI | `backend/Dockerfile`, `docker-compose.yml`, `deploy/nginx.conf`, `.github/workflows/ci.yml` | Static inspection & YAML/Docker config present | **PASS** (Live cloud deploy not run — awaiting approval) |
| **FCM-01** | Real Android FCM background push delivery | `backend/app/notification_service.py`, `driver_app/lib/services/push_notification_service.dart` | Mocked FCM test PASS; live `fcm_initialized=false` (Firebase JSON credentials absent on disk) | **BLOCKED** |
| **APK-REL** | Signed universal Android release APKs (`ELMS_COMMAND_RELEASE.apk`, `ELMS_DRIVE_RELEASE.apk`) | `emergency_app/android/app/build.gradle.kts`, `driver_app/android/app/build.gradle.kts` | `key.properties` & release keystore absent on disk (debug signing intentionally disabled for release) | **BLOCKED** |
| **HW-01** | Two-device physical Android GPS / TTS / vibration / background tracking verification | Physical Android hardware | Not executed on physical phones in this environment | **BLOCKED** |
