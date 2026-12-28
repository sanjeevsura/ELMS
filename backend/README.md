# ELMS Backend — FastAPI, Motor (MongoDB), Mathematical Engine & Simulator

The **ELMS Backend** is the single source of truth for the Smart Emergency Lane Management System. All GPS smoothing, 30-second trajectory prediction, 7m corridor polygon generation, obstruction scoring, minimum-intervention decisions, alert deduplication, WebSocket routing, deterministic traffic simulation, and research metrics run here.

## Directory Structure

```text
backend/
├── app/
│   ├── main.py                  # FastAPI entrypoint, lifespan, CORS, /health
│   ├── config.py                # Authoritative mathematical constants & env settings
│   ├── models.py                # Pydantic v2 schemas & WebSocket event envelopes
│   ├── database.py              # Motor async MongoDB + 2dsphere index initialization
│   ├── engine.py                # EMA GPS filter, 7m corridor, scoring & decision engine
│   ├── simulator.py             # Deterministic 4-vehicle + AMB001 traffic simulator
│   ├── metrics.py               # Cycle telemetry, CSV exporter, P95/P99 & alert reduction
│   ├── notification_service.py  # WebSocket dispatcher + TODO: FIREBASE_FCM_HOOK
│   ├── websocket_manager.py     # Targeted driver & emergency dashboard WS routing
│   ├── services/                # Business logic orchestration
│   ├── routes/                  # FastAPI REST & WS routers
│   └── utils/                   # Geodesic math, ENU projection, UTC time, validators
├── tests/                       # Pytest unit & integration tests
├── exports/                     # Auto-generated CSV research datasets
├── logs/                        # Runtime logs
├── .env.example
└── requirements.txt
```

## Setup & Startup

```bash
cd backend
python -m pip install -r requirements.txt
cp .env.example .env
uvicorn app.main:app --host 0.0.0.0 --port 8000
```

> Ensure MongoDB is running at `MONGODB_URI` (default `mongodb://localhost:27017`). `ENABLE_FCM` defaults to `false` so no Firebase credentials are required initially.

## Mathematical Model Summary

- **Effective speed:** $v_{\text{eff}} = \max(\text{speed\_kmh} / 3.6, 12.0)$
- **Effective heading:** Circular weighted mean $0.7 \cdot \text{heading} + 0.3 \cdot \text{bearing\_to\_dest}$ when $\text{speed} > 5\text{ km/h}$ and destination exists.
- **Corridor:** $D_p = \min(v_{\text{eff}} \cdot 30, d_{\text{dest}})$, 6 evenly spaced waypoints, 7m ($3.5\text{m}$ half-width) metric ENU polygon via Shapely.
- **Obstruction score:** $S_{\text{obs}} = \text{round}(0.35 S_p + 0.45 S_o + 0.20 S_{\text{ETA}}, 2)$
- **Corridor containment assumption:** Active obstruction intervention (`Rule 2`) applies when $S_{\text{obs}} \ge 35$, $d \le 250\text{m}$, and the vehicle lies inside the 7m corridor ($\text{lateral\_offset} \le 3.5\text{m}$). Vehicles in the $3.5\text{m}–6.5\text{m}$ adjacent zone within $200\text{m}$ receive `STAY_IN_LANE` (`Rule 3`) to preserve minimum intervention.

## Running Tests

```bash
cd backend
python -m pytest -v
```

### Authenticated operation (staging safety gate)

The legacy ID-only workflow remains available **only for private local development/demo**. Do not publicly expose a development server.

To stage the authenticated backend, set these environment values through a private deployment configuration (never commit credentials):

- `APP_ENV=production` and `AUTH_REQUIRED=true`. Startup rejects production with authentication disabled, missing/invalid credential digests, or wildcard CORS.
- `CORS_ORIGINS` must be explicit (comma-separated browser origins) or empty for native-only access.
- `AUTH_CREDENTIAL_HASHES` is a JSON object with role keys `driver`, `emergency`, and `operator`, each mapping an assigned ID to a unique 64-character SHA-256 digest. Generate an independent cryptographically random device token (at least 32 random bytes), retain its digest server-side, and deliver the token only through a secure provisioning channel. Do not reuse tokens or put plaintext tokens in Git, URLs, or logs.
- Terminate HTTPS/WSS using a properly configured trusted TLS proxy or TLS-enabled server. Do not use real credentials over plain HTTP/WS. Rotate or revoke credentials through private configuration and restart the server to close existing sessions.

Send an HTTP `Authorization: Bearer <token>` header. Driver tokens can only register/update their own ID and read/acknowledge their own alerts; emergency tokens can only start, update, read or stop their own mission; operator tokens can view fleet proximity/research metrics and control private demo simulation (simulation is disabled in production, including direct mode flags).

For a native WS client, pass the same Authorization header to `/ws/driver/{vehicle_id}` or `/ws/emergency/{emergency_id}`. Browser-compatible clients may send a first `{"type":"AUTH","token":"<token>"}` message within five seconds of upgrade, **before** receiving a connection acknowledgment or any telemetry. The `/ws/live` observer is operator-only. In authenticated mode, mission lifecycle events are scoped to the owning command/operator and affected drivers rather than global driver broadcasts.

### Pairing the Flutter clients

Open Settings in either app, choose **Secure**, enter the HTTPS server URL, assigned role-specific vehicle ID, and its issued token. Save & connect, then wait for the secure connection indicator and enable live GPS. On the driver app, explicitly turn on Share GPS and Live GPS, then Join the paired ID; the initial secure state is opted out. On the emergency app, choose a mission type and activate only after the live GPS fix. The token is memory-only; re-enter it after process restart. The public health check confirms server availability and whether authentication is required, not token validity. A matched WebSocket acknowledgment confirms the authenticated role and identity.

For indoor demonstration only, choose **Demo** and use a private network/loopback address. No real credentials are sent to demo servers. Do not expose a development backend publicly or operate demo guidance on a road.

Important: this is an authenticated staging candidate, not a production deployment. Secure persistent credential storage, actual Android/device tests, a properly configured TLS endpoint, real MongoDB, real push receipt, and field testing are still pending.


### Explicit driver participation and privacy

Authenticated non-simulated registrations require affirmative `participation_consent: true`, a fresh client GPS timestamp and a random 32-character hexadecimal `participation_id`. Updates and FCM token refreshes must carry the matching session ID. This is a non-secret generation identifier, not the bearer credential. A genuinely consenting limited-sharing API client may set `location_sharing: false`; its received location is rounded before persistence, and the engine only gives a non-directional general warning where appropriate. This is **not** full opt-out. The current secure driver UI uses precise opt-in or full opt-out.

POST `/api/vehicles/{vehicle_id}/leave` with the participation ID and no coordinates. Revocation is idempotent: the current generation loses its GPS data, FCM token and live guidance, and an old generation cannot be reactivated by delayed requests or revoke a newer generation. Alert dispatch history remains available for research/receipt audit. Secure push messages are data-only and generation-scoped; the client checks the active local consent marker before presentation. Offline opt-out immediately clears local guidance, stops sending positions and suppresses local presentation; a persisted pending revocation is retried after connectivity/pairing. Previously delivered notifications cannot be guaranteed to be recalled. Actual device/background behavior is still an explicit release gate.

### Mission telemetry validity and pause/resume

Mission lifecycle and live corridor availability are distinct. A mission can remain `ACTIVE` while `telemetry_status` is `PAUSED` or `STALE`. The corridor response carries `corridor_valid_until` derived from the actual GPS observation, not receipt or token activity. A stale/paused read returns no live path, polygon or nearby participants. Secure mission start/update require a GPS observation timestamp. An authenticated emergency unit can POST `/api/emergency/{id}/pause`; the server removes that mission's decisions and re-evaluates other fresh missions instead of stopping them. To explicitly resume a paused mission, submit a fresh fix with the returned `resume_generation` through the normal update endpoint. An old generation or unconfirmed pause cannot silently reopen live telemetry. STOP remains a distinct lifecycle action.

The command app restores its mission state from the backend after authenticated reconnect, suppresses expired geometry and metrics, and leaves STOP accessible even when telemetry is paused. Both apps handle map-tile errors independently from guidance state. A missing map must not be treated as a navigable route, and an absent advisory is not a lane-clearance guarantee.

### Optional destination and stationary GPS

The emergency activation screen supports an optional destination chosen while parked. Enter valid latitude/longitude or pin a map point; omit it to use heading-only prediction. It is forwarded to the existing engine, which blends heading with destination bearing at the specified speed threshold and caps prediction distance at the remaining distance to that destination. This is a geometric prediction, not routing or road navigation. A vehicle beyond the finite predicted endpoint is never assigned a lateral maneuver on the basis of an extrapolated corridor; it may receive a non-specific caution inside the general-warning radius. Actual clearance is never guaranteed.

Both clients request zero movement-filter active GPS updates (Android requests an approximately one-second interval). A short quiet-stream watchdog requests a new device fix. Old/duplicate/future-skewed observations are rejected, honest observation timestamps retained, and at most one location sync is in flight. A stationary device can therefore contribute fresh observations if the OS provides them. This is not a guarantee of background access or stationary heading accuracy; if no fresh fix is available, existing advisory validity expires rather than inventing a heartbeat.

### Repeatable Android test builds

The draft Android build workflow validates both Flutter apps and produces arm64 release-mode **debug-signed test APKs** on standard GitHub-hosted runners for same-repository pull requests. It checks package identity and signing and retains artifacts for one day; it does not deploy or publish a store release. Flutter SDK and Gradle distribution are checksum-pinned; AGP 9.1.1 matches the selected Flutter SDK's minimum. Actual production signing, release configuration, device permission and background tests, and field validation remain separate gates.

### Offline research benchmark

Reproduce the engine's decision-count and CPU scaling measurements without MongoDB, a device, network push, or real locations:

```bash
cd backend
python -m scripts.benchmark_engine --seed 20261228 --sizes 4 25 100 250 --repeats 30 --output-dir exports/benchmark
```

The command checks 11 explicitly expected synthetic scenarios, warms up the engine, then measures full prediction plus evaluation for 30 identical-input runs at each population size. It exports `summary.json` (scenario results, seed, dependency versions, source hashes, median/P95/P99/max, initial targeted count versus broadcast baseline, and unchanged-scene deduplication) and `cycles.csv` (one row per timed cycle). No elapsed-time target is asserted by tests because timing is environment-dependent. The fixed traffic mix is not representative of real road prevalence: the reduction percentage is relative to notifying every synthetic fixture within the 500 m scoring radius. Deduplication measures repeated decisions, not actual network deliveries. Real-world GPS accuracy, network/FCM/phone latency, alert response and safety require separate controlled device and field validation. Do not present these figures as deployed performance.

### Real local MongoDB / socket smoke test

The default suite uses isolated mongomock data. To validate actual MongoDB geospatial indexing, HTTP authorization, targeted WebSocket notifications, receipt deduplication, pause/resume and revocation, start a **disposable, loopback-bound** MongoDB instance on a nonprivileged port (for example 27019) and run:

```bash
cd backend
ELMS_TEST_LOCAL_MONGO_PORT=27019 python -m pytest -q tests/test_local_mongo_e2e.py
```

The test creates an unpredictable uniquely named database and an actual single-worker Uvicorn process on 127.0.0.1 with ephemeral synthetic credentials. It only deletes its own test database. Do not point the test at a production or shared server. FCM is disabled, and credentials are synthetic; loopback HTTP/WS is intentionally not a TLS or mobile-device test. The dedicated backend workflow downloads a checksum-verified MongoDB release on the standard Ubuntu runner, executes the mock suite and real smoke, and runs the benchmark. No deploy or existing remote database access occurs.

### Phase 17: verified emergency category and citizen participation

- In secure deployment set `AUTH_EMERGENCY_TYPES` to a JSON object mapping each provisioned emergency ID to `AMBULANCE`, `FIRE`, or `POLICE`. All emergency IDs in the production credential index must have exactly one category. The authenticated `GET /api/emergency/{id}/profile` exposes only the requesting unit's assigned category; starts and updates reject category mismatches. Private indoor demo still permits selecting a category.
- Driver and citizen mode are separate opt-in participation generations. Register with `participant_mode: "CITIZEN"` for pedestrians/passengers. Citizen awareness is a bounded forward-path proximity filter, not part of the paper's vehicle-obstruction scoring, not a safe lane claim, and excludes individual citizen locations from the nearby vehicle listing and corridor dashboard. Leave and explicitly rejoin to change mode.
- Direction is coarse, approximate context, not a steering or lane-change instruction. Multi-emergency conflicts suppress individual direction/type. The app speaks plain warnings and asks people to give way only when they have independently confirmed it is safe. The original IEEE baseline engine actions remain in research/diagnostic tests.
- FCM is data-only and requires valid session consent and a fresh advisory before showing a background notification. Android's OS audio focus and selected output determine whether speech is available; no direct SMS to unknown phones, no promise of Bluetooth/car/glasses delivery until hardware validation, and no voice if Android denies focus. Foreground GPS location service is explicit opt-in, Android notification visible, and stops on withdrawal.
