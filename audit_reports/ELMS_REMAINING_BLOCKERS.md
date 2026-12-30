# ELMS Remaining Blockers

Only external credentials, signing keys, hosting authorization, and physical hardware remain blocked outside the repository:

1. **Firebase Credentials (`BLOCKED — External Credentials`)**:
   - Missing files: `backend/firebase-service-account.json`, `emergency_app/android/app/google-services.json`, `driver_app/android/app/google-services.json`.
   - Impact: Backend FCM push integration & background Android wake notifications remain unverified on real FCM servers (`mock` tests pass).
2. **Android Release Signing (`BLOCKED — Signing Keystore`)**:
   - Missing files: `emergency_app/android/key.properties`, `driver_app/android/key.properties`, and `.jks` keystore.
   - Impact: Signed universal `ELMS_COMMAND_RELEASE.apk` and `ELMS_DRIVE_RELEASE.apk` cannot be produced without silently falling back to debug keys (disallowed).
3. **Physical Two-Device Field & Accessibility Trial (`BLOCKED — Hardware Unavailable`)**:
   - Impact: Real smartphone GPS lag/drift in motion, battery optimization behavior, and physical Android EN/TE/TA TTS & haptic hardware checks cannot execute inside an automated test sandbox.
4. **Public Cloud Hosting Deployment (`BLOCKED — Hosting Credentials & Approval`)**:
   - Impact: Live public `https://` / `wss://` endpoint verification awaits hosting selection, DNS/TLS certs, and secrets provisioning.
5. **Infrastructure Note**:
   - Dedicated production OSRM routing server & Redis pub/sub store are optional next-step infra upgrades when scaling beyond single-instance prototype trials.
