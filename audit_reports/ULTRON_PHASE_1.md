# ELMS Phase 1 audit and regression fixes

Scope: initial repository commit `c6fd7eb`, FastAPI backend, two Flutter client service layers, historical audit evidence and test sources. This is an advisory research prototype; no public-road or production readiness is claimed.

## Independently reproduced and fixed

| Finding | Evidence | Resolution |
| --- | --- | --- |
| A same-heading vehicle behind the emergency vehicle received a move-aside advisory | Historical LIVE-06 and new failing engine regression | Negative longitudinal position now produces `NO_ALERT` and zero obstruction score; regression verifies that an old advisory is cleared. |
| Vehicle API responses exposed FCM/device delivery tokens | New regression failed against register response before the fix | Registration, location update, nearby search and corridor retrieval exclude delivery tokens while internal notification delivery retains them. |

## Verification

- Python 3.12 with dependencies resolved from `backend/requirements.txt` in a fresh environment.
- Before fixes: 12 existing tests passed; both new regressions failed.
- After fixes: 14 passed, with dependency deprecation warnings (not test failures).
- Backend integration tests use isolated mock MongoDB and mocked FCM. They do not establish real MongoDB geospatial behavior, real push delivery, physical-device behavior or production performance.
- Historical repository logs show 12 backend, 5 emergency-app and 3 driver-app tests passed in the preceding local audit; map tile HTTP errors were present in widget-test logs. Flutter SDK and MongoDB binaries are not installed in this audit environment, so Flutter analysis/tests and real MongoDB checks were not independently rerun in this phase.

## Remaining deployment blockers and next work

1. **Mission isolation:** Historical LIVE-07 shows that stopping one emergency clears another emergency's vehicle action. Backend global state resets and single per-vehicle action fields cannot correctly represent overlapping missions; the client also clears on mission-stop events. Design a mission-scoped state model with deterministic advisory arbitration and tests for overlapping and separated emergencies.
2. **Authentication and authorization:** REST and WebSocket entry points use vehicle IDs without identity verification or role-based permissions. Before deployment, protect mutation and telemetry endpoints, isolate simulation administration, apply origin restrictions, use TLS, and avoid returning backend connection details in public health responses.
3. **Consent and freshness:** The location-sharing toggle still transmits GPS and internal location data. Define transparent opt-in semantics and retention, avoid disclosing non-consenting vehicle coordinates, enforce telemetry expiry and stale-alert clearing. Do not imply a privacy mode that does not exist.
4. **Simulation isolation:** Simulator uses canonical vehicle IDs and may stop an existing emergency with the same ID. Use isolated test data and environments; prevent simulation records from modifying live sessions.
5. **Release reproducibility:** Provide pinned dependency environments, CI, independent real MongoDB integration checks, secure HTTPS/WSS support, and physical-device/network-loss validation. Verify real FCM delivery with authorized test credentials only.
6. **Research rigor:** Keep measured versus simulated observations distinct; validate ahead/behind, stale GPS, crossing roads, curved paths, multiple missions, missing network, alert deduplication, acknowledgements, and throughput. Assess road safety only in controlled simulations or authorized supervised testing, not from these unit tests alone.

No main-branch merge or deployment is part of this phase.
