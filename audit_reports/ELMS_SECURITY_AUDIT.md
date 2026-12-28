# ELMS Security & Privacy Audit (`ELMS_SECURITY_AUDIT.md`)

**Audit Method:** Static pattern scan (`audit_reports/evidence/static_security_scan.log`), file-on-disk credential audit, manifest/Gradle inspection, and live endpoint probes (`LIVE-01`–`LIVE-09`).  
**Secret Exposure Check:** Verified zero real Firebase private keys or production API keys are stored on disk or included in this report.

---

## 1. Credential & Repository Secret Hygiene Check

| Expected Credential Artifact | Path Checked | Present on Disk? | Gitignore Status |
|---|---|---|---|
| Backend Firebase Service Account (dotenv default) | `backend/firebase-service-account.json` | **NO** | **NOT ignored** in `backend/.gitignore`! |
| Backend Firebase Service Account (legacy path) | `backend/firebase/service_account.json` | **NO** | Ignored in `backend/.gitignore` |
| Emergency App Firebase Config | `emergency_app/android/app/google-services.json` | **NO** | Not listed in `emergency_app/.gitignore` |
| Driver App Firebase Config | `driver_app/android/app/google-services.json` | **NO** | Not listed in `driver_app/.gitignore` |
| Backend `.env` | `backend/.env` | **YES** (local dev config, no secrets; `ENABLE_FCM=true`) | Ignored in `backend/.gitignore` |
| Root `.gitignore` | `.gitignore` | **NO (Missing)** | N/A |

**Hardcoded Credentials / Personal Information Scan:**
- No private keys (`BEGIN PRIVATE KEY`), Google API keys (`AIza...`), or passwords exist in `backend/app/`, `emergency_app/lib/`, or `driver_app/lib/`.
- Default development addresses (`10.0.2.2:8000`, `127.0.0.1:8000`, `mongodb://localhost:27017`) are correctly treated as configurable defaults (`SharedPreferences` / `.env`).
- **Minor privacy observation:** `backend/app/engine.py` uses Bengaluru default coordinates (`12.9716, 77.5946`) in `emergency_app/lib/models/elms_models.dart:146` and `driver_app/lib/models/driver_models.dart` + `simulator.py` fixtures; these are synthetic test coordinates, not real user PII.

---

## 2. Security & Privacy Findings Register

### CRITICAL Findings

| ID | Finding | Exact Location | Evidence / Risk | Remediation |
|---|---|---|---|---|
| **SEC-01** | **Unauthenticated Emergency Mission & Simulation Control** | `backend/app/routes/emergency.py`, `backend/app/routes/simulation.py`, `backend/app/routes/vehicles.py`, `backend/app/routes/alerts.py` | Zero authentication (`Depends(...)` auth/JWT/API key absent on every route). Any anonymous LAN/internet client can `POST /api/emergency/start` or `/stop` (`AMB001`), spoof arbitrary `vehicle_id` locations, or trigger `POST /api/sim/scenario`. | Implement signed JWT / OAuth2 bearer auth with role claims (`dispatcher`, `driver`, `admin`); verify caller `vehicle_id` ownership against token subject. |
| **SEC-02** | **Unauthenticated WebSockets & Arbitrary Vehicle Impersonation / Snooping** | `backend/app/routes/websocket.py:13-73` | `/ws/{client_type}/{client_id}` accepts any `client_id` without token verification. An attacker can connect as `/ws/driver/V102` or `/ws/live` to intercept real-time GPS trajectories and targeted alerts for any vehicle. | Require short-lived auth token in WS handshake header/query, validate `client_type`/`client_id` authorization, and restrict `/ws/live` to privileged roles. |
| **SEC-03** | **Cleartext Transport Enforced (`HTTP` / `WS` / `usesCleartextTraffic="true"`)** | `emergency_app/android/app/src/main/AndroidManifest.xml:9`, `driver_app/android/app/src/main/AndroidManifest.xml:10`, `emergency_app/lib/services/api_client.dart`, `driver_app/lib/services/driver_api_client.dart` | Real-time driver/ambulance GPS coordinates, FCM tokens, and emergency routes traverse plaintext HTTP/WebSockets (`ws://`, `http://`), vulnerable to MITM tampering and passive tracking on mobile networks. | Terminate TLS at reverse proxy (`https://` / `wss://`), remove `usesCleartextTraffic="true"` from release manifests, or restrict cleartext strictly to debug network security config. |

### HIGH Findings

| ID | Finding | Exact Location | Evidence / Risk | Remediation |
|---|---|---|---|---|
| **SEC-04** | **MongoDB Unauthenticated Default Connection (`mongodb://localhost:27017`)** | `backend/.env:7`, `backend/.env.example:7`, `backend/app/database.py` | No TLS, SCRAM auth user/password, or connection URI restrictions configured for production deployment. | Enforce MongoDB SCRAM-SHA-256 auth + TLS + IP allowlisting for non-local environments. |
| **SEC-05** | **Gitignore Coverage Gap for `firebase-service-account.json` & `google-services.json`** | `backend/.gitignore:1-12`, missing root `.gitignore` | `.env` uses `FIREBASE_CREDENTIALS_PATH=firebase-service-account.json`, which is **not matched** by `backend/.gitignore` (`firebase/service_account.json` only). Placing real Firebase credentials before `git push` risks leaking service account keys into Git history. | Create comprehensive root `.gitignore` excluding `**/firebase-service-account.json`, `**/*service-account*.json`, `**/google-services.json`, `.env`, `exports/`, `logs/`, and `build/`. |
| **SEC-06** | **Absent API Rate Limiting & Connection Flood Protection** | `backend/app/main.py`, all `backend/app/routes/*.py` | Zero throttling on `/location`, `/update`, `/emergency/start`, `/ws/*`, or `/metrics/export.csv` exposes the server to MongoDB write exhaustion and WebSocket fan-out DoS. | Add `slowapi` / Redis token-bucket rate limits per IP & `vehicle_id`, plus max WebSocket connections and payload size caps. |

### MEDIUM Findings

| ID | Finding | Exact Location | Evidence / Risk | Remediation |
|---|---|---|---|---|
| **SEC-07** | **Overly Permissive CORS With Credentials Enabled** | `backend/app/main.py:46-52`, `backend/.env:18` | `CORS_ORIGINS="*"` paired with `allow_credentials=True` violates browser credentialed CORS best practices and permits cross-origin script requests from any origin. | Explicitly whitelist allowed origins via `.env` and set `allow_credentials=False` unless cookie auth is required. |
| **SEC-08** | **Over-Permissive Cross-Vehicle Read Endpoints** | `backend/app/routes/vehicles.py:70-81`, `backend/app/routes/alerts.py:13-22` | `GET /api/vehicles/nearby` returns coordinates, headings, speeds, and alerts of surrounding vehicles without anonymization or role checks; `GET /api/alerts/{vehicle_id}` exposes alert history to unauthenticated callers. | Restrict `nearby` spatial telemetry to authorized emergency/ops roles and scope `alerts/{vehicle_id}` to the authenticated driver. |
| **SEC-09** | **FCM Token Overwrite & Enumeration via `vehicle_id`** | `backend/app/routes/vehicles.py:41-50` | Any caller can replace any registered vehicle's `fcm_token` via `POST /api/vehicles/{vehicle_id}/fcm-token`, hijacking push alerts or probing vehicle registration (`404` vs `200`). | Bind token registration to authenticated `vehicle_id` token claims. |
| **SEC-10** | **Continuous High-Precision Location Privacy & Unbounded Retention** | `backend/app/database.py`, `backend/exports/*.csv`, `driver_app` | Raw GPS coordinates are persisted indefinitely in `alerts`, `metrics`, `vehicles`, and exported CSV files without TTL indexes or retention pruning. | Add MongoDB TTL indexes on ephemeral location/metric records (or anonymize vehicle IDs for exported research CSVs) and implement privacy-mode purge jobs. |

### LOW Findings

| ID | Finding | Exact Location | Evidence / Risk | Remediation |
|---|---|---|---|---|
| **SEC-11** | **Public Health Payload Exposes Internal Runtime & File Paths** | `backend/app/main.py:67-86` (`GET /health`) | Returns `credentials_path`, exact filesystem error text, database name, and live simulation state to unauthenticated callers. | Keep detailed diagnostics behind an authenticated `/admin/health` endpoint; return minimal `status` publicly. |
| **SEC-12** | **Debug Signing Configured for Release Builds** | `emergency_app/android/app/build.gradle.kts:35`, `driver_app/android/app/build.gradle.kts:37` | `buildTypes { release { signingConfig = signingConfigs.getByName("debug") } }` uses the standard Android debug keystore. | Configure dedicated release keystore via external `key.properties` (never committed). |
| **SEC-13** | **Dependency Audit Status** | `backend/requirements.txt` + `pip list` | `firebase-admin==7.8.0` triggers `DeprecationWarning: Message.token is deprecated` during mocked FCM test; `pip-audit` is not installed (`audit` not verified via CVE database). | Install and run `pip-audit` and `dart pub outdated` inside CI before release. |
