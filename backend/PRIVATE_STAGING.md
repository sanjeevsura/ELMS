# ELMS private cloud staging (not for road use)

This is a consent-based indoor test environment, not an emergency dispatch service. It uses the reviewed branch, a separate MongoDB database, HTTPS/WSS, ID-scoped authorization and one backend worker. Never enroll actual ambulance, police, fire dispatch identities or use live-road trials here.

## Cloud setup

1. On MongoDB Atlas use a **new isolated project and Free M0 cluster**, preferably in a nearby region. Do not modify, resume, or overwrite an unrelated existing cluster. Create a database user with `readWrite` on **elms_staging only**. Allow the specific Render service's documented outbound IP ranges, not arbitrary internet addresses. Keep the Atlas URI in the host's secret environment settings.
2. Generate the device pairing credentials locally with `python tools/provision-elms-staging.py --output-dir /your/private/elms-staging-keys` from the repository root. Do not commit either file. Store the plaintext pairing file securely and share individual test tokens only with authorized testers. Use the contents of `credential-hashes.json` for the host's `AUTH_CREDENTIAL_HASHES`.
3. Create a Render free web service (test only) using the repository's `render.yaml` and branch `ultron/elms-phase-19-private-staging`. Select the Free instance; automatic deployments are off. Supply `MONGODB_URI` and `AUTH_CREDENTIAL_HASHES` in the Environment panel. The database URI must be authenticated `mongodb+srv://` with TLS verification; no test secrets belong in Git. Check that the deployment uses one worker and the exact `elms_staging` database. No paid plan or production merge is needed.
4. Confirm `GET /ready` returns HTTP 200 and `/health` says `deployment_mode=staging`, `authentication_required=true` and `road_use_validated=false`. Confirm requests to emergency/vehicle data without a token return 401. Never send a token in a URL or screenshot.

Render free web services sleep after inactivity and may need about a minute to start; warm the service and wait for readiness before pairing phones. **Not suitable for emergency production.** WebSockets use WSS. Existing devices must be paired manually via Settings: server HTTPS URL, assigned test ID, individual token. Use STG_AMB001 / STG_FIRE001 / STG_POL001 in COMMAND and STG_DRIVER001 or STG_CITIZEN001 in DRIVE. FCM is off until separate Firebase credentials and permission tests are approved.

## Device test (stationary, controlled)

Use only test identities, explicit participant opt-in and a stationary indoor or otherwise controlled area. Turn live GPS on with consent, confirm server/GPS readiness and agency profile, then activate a test mission; start/stop and acknowledgement must reflect actual server state. Test offline and expiry without assuming a lane is clear. Test actual voice/audio routes separately with the phone parked. Stop the test mission, withdraw participation and disconnect when finished; avoid recording unnecessary precise location data. No public emergency alerts, sirens, or unaffiliated devices. Clean up the staging database and revoke test tokens once validation is finished (not unrelated data).
