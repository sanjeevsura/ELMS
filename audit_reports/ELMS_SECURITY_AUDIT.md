# ELMS Security & Privacy Audit Report

## Security Controls Verified
1. **Authentication & RBAC (`backend/app/security.py`, `backend/app/routes/auth.py`)**:
   - Anonymous HMAC-SHA256 bearer tokens (`HS256`, `jti`, `iat`, `exp`, `sub`, `role`) avoid requiring phone numbers or emails.
   - Roles enforced across REST & WebSocket (`driver`, `emergency`, `researcher`, `authority`), blocking cross-vehicle impersonation (`403`) and unauthenticated calls (`401`) when `AUTH_REQUIRED=true`.
   - Token revocation (`POST /api/auth/revoke`) + inspection (`GET /api/auth/me`) verified in both pytest and live MongoDB tests.
2. **Unit Authorization Gate (`backend/app/services/emergency_service.py`)**:
   - Checks `db.emergency_vehicles`; revoked units (`authorized: false`) receive HTTP `403` on `/api/emergency/start`. `ENFORCE_EMERGENCY_UNIT_REGISTRY=true` enforces strict pre-enrollment in production configs.
3. **Token Redaction & Privacy Withdrawal (`backend/app/routes/admin.py`, `backend/app/services/vehicle_service.py`)**:
   - `/api/vehicles/nearby` and `/api/admin/vehicles` explicitly omit `fcm_token` and `device_token`.
   - `withdraw_completely=true` immediately deletes the vehicle record, emergency states, consent preferences, and web push subscriptions cleanly (`CONSENT_WITHDRAWN_VEHICLE_DELETED` audit event logged).
4. **Abuse & Secret Hygiene**:
   - Sliding-window rate limiter (`SlidingWindowRateLimiter`, HTTP `429`), strict Pydantic coordinate/heading/ID regex bounds (`^[A-Za-z0-9_-]{2,64}$`), and `.gitignore` blocking `.env`, `firebase-service-account.json`, `google-services.json`, `*.jks`, and `key.properties`.

## Open Security / Production Blockers
- Cleartext `http://`/`ws://` enabled only for local emulator/dev builds (`usesCleartextTraffic="true"` in manifests); production must terminate TLS/WSS at `deploy/nginx.conf`.
- External secret provisioning (`AUTH_SECRET_KEY`, MongoDB SCRAM credentials, Firebase Admin JSON, Android release keystore) remains external to Git.
