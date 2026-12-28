# ELMS Upgrade Verification & Research Report (`ELMS_GENERATIONS_1_6_REPORT.md`)

**Branch:** `feat/elms-master-upgrade` (base `main` untouched at `c6fd7eb`)  
**Verification Date:** 2026-12-28  
**Environment:** Windows 11, Python `3.14.4`, Flutter `3.47.6`, Dart `3.13.5`, MongoDB Server `9.0` (`mongod.exe` on isolated local port `27018`).

---

## 1. Test & Verification Summary

| Suite / Check | Scope | Result | Evidence |
|---|---|---|---|
| Backend Pytest (`C:\Python314\python.exe -m pytest -v`) | Engine math, Phase 1 fixes, receipts, expiry, consent, routing, admin, research, `/control/`, `/web/` | **24 / 24 PASS** (`2.13 s`) | `backend/tests/` |
| Live MongoDB 9.0 + FastAPI (`AUTH_REQUIRED=true`) | Real `$nearSphere` + 16 indexes, `401`/`403` auth, `V102` vs `BEHIND1`, concurrent `AMB001`+`FIRE001`, receipt `DISPLAYED`, ack, mission stop & report, consent withdrawal, `/control/`, `/web/` | **ALL CHECKS PASS** (`exit 0`) | `audit_reports/evidence/master_live_results.json` |
| `emergency_app` Static & Widget Suite | `flutter analyze --no-pub` + `flutter test --no-pub` (`320px`, `390px`, `768px`, Readiness Hub, Mission Report, Palette) | **0 issues, 7 / 7 PASS** | `emergency_app/test/widget_test.dart` |
| `driver_app` Static & Widget Suite | `flutter analyze --no-pub` + `flutter test --no-pub` (`320px`, `390px`, `768px`, EN/TE/TA phrases, ActionBanner, Palette) | **0 issues, 4 / 4 PASS** | `driver_app/test/widget_test.dart` |
| Universal Debug APKs (`assembleDebug`) | `emergency_app` (`176,793,231 B`, SHA-256 `8D763812D277B64F916C56EA5E213FF29C95FEC1080618E818B9CCCF52CE956E`) & `driver_app` (`186,696,835 B`, SHA-256 `A24140C2594666D3AC9203037406CFF09B19010622048C76DA320886A3240215`) | **PASS (Universal Debug APKs)** | `build/app/outputs/flutter-apk/app-debug.apk` |
| Real Firebase FCM Device Push | Live device token & background wake | **BLOCKED** | `firebase-service-account.json` & `google-services.json` absent |
| Signed Production Release APKs | Universal signed `ELMS_COMMAND_RELEASE.apk` & `ELMS_DRIVE_RELEASE.apk` | **BLOCKED** | `android/key.properties` keystore absent |
| Physical Two-Device Road/Trial Test | Hardware GPS, TTS pronunciation (EN/TE/TA), vibration, background location | **BLOCKED** | Physical Android devices unavailable in sandbox |

---

## 2. Multi-Scale & Multi-Algorithm Benchmark (`BENCH-1CF96339`, Seed `42`)

Measured in isolated `time.perf_counter()` engine execution (`5` ticks per scale, mixed traffic with `gps_noise_m=2.0`, `stale_fraction=0.10`):

| N | Algorithm | Precision | Recall | F1 | Mean (ms) | P95 (ms) | P99 (ms) |
|---:|---|---:|---:|---:|---:|---:|---:|
| `10` | `radius_baseline` | `0.4000` | `1.0000` | `0.5714` | `0.034` | `0.040` | `0.042` |
| `10` | `baseline_v1` | `1.0000` | `0.8500` | `0.9189` | `1.392` | `1.643` | `1.695` |
| `100` | `radius_baseline` | `0.3889` | `1.0000` | `0.5600` | `0.250` | `0.359` | `0.364` |
| `100` | `baseline_v1` | `1.0000` | `0.9371` | `0.9676` | `12.392` | `18.328` | `18.927` |
| `250` | `baseline_v1` | `1.0000` | `0.9034` | `0.9493` | `15.447` | `23.795` | `24.897` |
| `500` | `baseline_v1` | `1.0000` | `0.9198` | `0.9582` | `38.587` | `55.621` | `58.087` |
| `500` | `road_aware_v2` | `1.0000` | `0.9198` | `0.9582` | `27.666` | `39.443` | `42.138` |
| `1000` | `baseline_v1` | `1.0000` | `0.9105` | `0.9532` | `93.850` | `148.394` | `158.986` |
| `1000` | `uncertainty_aware_v3` | `1.0000` | `0.9105` | `0.9532` | `79.823` | `137.067` | `144.956` |

- **Bisect Spatial Optimization Impact:** At `N = 1000`, `baseline_v1` mean engine latency dropped from `218.513 ms` (Phase 1 $O(N^2)$ scan) to **`93.850 ms`** (`-57.1%`) using `bisect` on longitudinal projections.
- **Benchmark Note on Recall (`0.85–0.94`):** In the multi-tick benchmark, the emergency moves forward `+15 m/tick` across `5` ticks while ground-truth labels remain fixed from tick `0`; vehicles initially just ahead (`25–60 m`) naturally pass behind the emergency in later ticks and are correctly suppressed (`TN` physically, counted against tick-0 `gt` -> `FN`).

---

## 3. Research Limitations & Deployment Checklist

- **Limitations:** ELMS is an advisory prototype; it cannot observe non-participating vehicles, physical road curbs, or signal states, and smartphone GPS accuracy (`3–15 m`) does not identify physical lanes. Multi-worker Uvicorn scaling (`--workers > 1`) requires externalizing in-process WebSocket/EMA state to Redis.
- **Pre-Production Checklist:**
  1. Provision Firebase credentials (`backend/firebase-service-account.json`, `google-services.json`) outside Git and enable `ENABLE_FCM=true`.
  2. Configure Android release keystores (`emergency_app/android/key.properties` & `driver_app/android/key.properties`) and build signed universal APKs (`flutter build apk --release`).
  3. Deploy behind `deploy/nginx.conf` TLS (`https://` / `wss://`), remove `usesCleartextTraffic="true"` for production flavors, set strong `AUTH_SECRET_KEY`, `AUTH_REQUIRED=true`, restricted `CORS_ORIGINS`, and MongoDB SCRAM auth.
  4. Verify on two physical Android devices in a supervised, authorized stationary/closed-course trial before any road demonstration.
