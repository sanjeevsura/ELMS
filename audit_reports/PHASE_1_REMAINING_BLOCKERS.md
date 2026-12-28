# Phase 1 Remaining Blockers (`PHASE_1_REMAINING_BLOCKERS.md`)

**Status after Phase 1 Remediation:** Core mathematical, concurrency, GPS lag, staleness, DB outage, logging, and repository protection defects are resolved and verified. The blockers below remain intentionally outside Phase 1 (scheduled for Generations 2–6 / external dependencies):

1. **Firebase Credentials Absent (`BLOCKED` — External Config):**
   - `backend/firebase-service-account.json`, `emergency_app/android/app/google-services.json`, and `driver_app/android/app/google-services.json` are missing on disk (`GET /health` reports `fcm_initialized: false`). Real device push notifications cannot be verified without provisioning Firebase project credentials outside Git.
2. **Client-Side Auth Session Wiring & UI Overhaul (`PENDING` — Generations 2–4):**
   - `AUTH_REQUIRED` defaults to `False` in `backend/app/config.py` during client transition so existing Flutter apps stay functional until `emergency_app` and `driver_app` call `POST /api/auth/session` and display the new calm/accessible light+night *ELMS COMMAND* / *ELMS DRIVE* UX.
3. **Curved-Road Map Matching (`PENDING` — Generation 3/5 Research Extension):**
   - Path prediction still projects straight geodesic waypoints along `H_eff`; road-network curvature matching (experimental OSRM/OSM routing module) remains a separate documented research upgrade.
4. **Live Android Device / GPU Emulator Verification (`BLOCKED` on Headless AVD — Generation 6):**
   - Headless `-no-window` `Pixel_8` API 37 emulator previously experienced `System UI isn't responding` ANR; physical Android devices or GPU-accelerated emulator testing is needed for final UI/GPS/TTS/haptic sign-off.
5. **Transport TLS (`HTTPS`/`WSS`) & Release Signing (`PENDING` — Deployment):**
   - Production reverse-proxy TLS termination, SCRAM-authenticated hosted MongoDB, and Android release keystores (`key.properties`) are required before public deployment.
