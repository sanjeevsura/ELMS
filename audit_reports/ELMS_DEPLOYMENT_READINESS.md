# ELMS Deployment Readiness Assessment (`ELMS_DEPLOYMENT_READINESS.md`)

**Assessment Date:** 2026-12-28  
**Summary Verdict:** **NOT READY FOR PRODUCTION DEPLOYMENT** (Functional for local / LAN / emulator research demonstrations only; critical security, TLS, Firebase credential, signing, and multi-worker scaling blockers remain).

---

## 1. Deployment Matrix

| Area | Current State | Readiness | Blocking Issues |
|---|---|---|---|
| **Cloud Backend Hosting** | Uvicorn single-process (`0.0.0.0:8000`), CORS `*`, no Dockerfile / reverse proxy / TLS / worker state externalization | **BLOCKED** | Single-process RAM (`_states`, `ws_manager`, `_task`); no auth/rate limiting; Uvicorn hangs/fails if MongoDB is unreachable during startup |
| **Production Database Hosting** | Local unauthenticated MongoDB 7.0.15 (`mongodb://localhost:27017`), `2dsphere` + 10 secondary indexes initialized cleanly | **PARTIAL / BLOCKED FOR PROD** | No SCRAM auth, TLS, replica set, automated backups (`mongodump`/Atlas snapshot), or TTL data retention policies |
| **Secure API & WS Communication** | Plain HTTP (`http://`) and WS (`ws://`) with `usesCleartextTraffic="true"` in both Android manifests | **BLOCKED** | Zero HTTPS/WSS termination, zero JWT/bearer authentication, arbitrary WebSocket impersonation |
| **Firebase Cloud Messaging (FCM)** | Backend `firebase-admin` code + Flutter `firebase_core`/`firebase_messaging`/`flutter_local_notifications` implemented cleanly in code; mocked unit test passes | **BLOCKED** | `backend/firebase-service-account.json`, `emergency_app/android/app/google-services.json`, and `driver_app/android/app/google-services.json` are missing on disk (`ENABLE_FCM=true` fails initialization at startup) |
| **Android APK Build & Signing** | Both apps configured with `signingConfig = signingConfigs.getByName("debug")` in `buildTypes.release` | **BLOCKED FOR STORE / PROD** | Missing release keystore / `key.properties`; `google-services.json` missing (conditional Gradle bypass disables FCM plugin cleanly in dev builds) |
| **Environment Variable Config** | `.env` and `.env.example` implemented via `pydantic-settings` | **PARTIAL** | `backend/.gitignore` does not ignore `firebase-service-account.json`; `.env` currently ships `ENABLE_FCM=true` without credentials |
| **CI/CD Automation** | None (no GitHub Actions, no Git repo initialized, no pre-commit secret scanning) | **MISSING** | No `.github/workflows`, no automated lint/pytest/flutter test gates |
| **Monitoring & Error Reporting** | FastAPI `logging.StreamHandler` to console + `GET /health` + `metrics.py` CSV/MongoDB | **PARTIAL** | `backend/logs/` is empty (`0` log files written); no Sentry/Crashlytics, OpenTelemetry, or Prometheus alerts |
| **Database Backup & Recovery** | None configured | **MISSING** | No automated snapshot/backup scripts or PITR recovery drills |
| **App Updates & Lifecycle** | Manual APK sideloading | **MISSING** | No Play Store track / Firebase App Distribution / backend API compatibility versioning beyond `schema_version="1.0"` |

---

## 2. Production Deployment Blockers (Must Resolve Before Release)

1. **Authentication & Authorization (`SEC-01`, `SEC-02`, `SEC-09`):** Protect all HTTP/WebSocket routes with signed tokens and verify caller ownership of `vehicle_id` / `emergency_id`.
2. **TLS Encryption (`SEC-03`):** Deploy behind Nginx/Caddy/Cloud Load Balancer enforcing HTTPS + WSS; remove `android:usesCleartextTraffic="true"` from release manifests.
3. **Firebase Credentials (`FCM`):** Provision Firebase project, generate non-committed `firebase-service-account.json` and both `google-services.json` files, and validate real device background push notifications end-to-end.
4. **Release Signing (`SEC-12`):** Configure release Android keystore (`upload-keystore.jks` + `key.properties` excluded from Git).
5. **Non-Blocking DB Resilience:** Configure bounded `serverSelectionTimeoutMS` and resilient health/reconnect handling so transient database blips do not deadlock app startup.
6. **Externalized State for Multi-Worker Scaling:** Move `GpsEmaFilter` state, deduplication flags (scoped by `emergency_id`), and WebSocket pub/sub out of process RAM (e.g., Redis + MongoDB) before scaling beyond 1 Uvicorn worker.

---

## 3. Operational Safety Disclaimer (Advisory vs. Safety-Critical Systems)

Technical deployment readiness is strictly separate from **real-world road-safety certification**:
- ELMS is an **experimental advisory V2N prototype** depending on consumer GPS accuracy (typically 3–15 m), cellular network latency, and participating driver adoption.
- The 7 m corridor is an idealized straight-line kinematic projection—**not verified road-lane boundaries**, and the system has no perception of non-participating vehicles, pedestrians, medians, or road curvature.
- Real-world deployment on emergency fleets would require field safety trials, human-factors distraction testing, and regulatory clearance.

---

## 4. Infrastructure & Cost Considerations (Research / Pilot Tier)

For an academic pilot or controlled testbed (`~50–200` concurrent vehicles):
- **Compute:** Single-instance container/VM (2 vCPU, 2–4 GB RAM) suffices cleanly given measured `~4.8 ms` engine cycles at 20 vehicles.
- **Database:** Managed MongoDB Atlas (`M0` free sandbox for offline/lab evaluation; `M10` dedicated tier recommended for SLA, automated backups, TLS, and low-latency `2dsphere` queries).
- **Notifications:** Firebase Cloud Messaging is free at pilot/production volume (`Spark` / `Blaze` plan).
- **Map Tiles:** Direct `https://tile.openstreetmap.org/{z}/{x}/{y}.png` requests violate OSM tile usage policy at scale (and failed with HTTP 400 in headless test environment due to missing/blocked user-agent or offline limits); production/pilot deployment requires an authorized tile provider (e.g., MapTiler, Stadia Maps, or self-hosted tile server) with a valid API key/User-Agent.
