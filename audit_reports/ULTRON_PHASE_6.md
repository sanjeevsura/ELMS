# Phase 6: mission-scoped concurrent emergency safeguards

## Implemented and tested
- Each vehicle/mission pair now has a separate fresh guidance decision. Starting, stopping, or evaluating an unrelated emergency no longer globally resets another's guidance.
- Driver delivery arbitrates fresh decisions across active missions of the same mode. Multiple actionable emergencies produce a conservative GENERAL_WARNING, omit conflicting corridor geometry and directional side guidance, and carry the list of relevant emergency IDs. An unrelated NO_ALERT cannot suppress a valid advisory.
- Selection is deterministic; repeated identical composite guidance is deduplicated. Stopping one mission restores still-fresh guidance for the remaining one. Expired decisions are filtered and pruned.
- REST and FCM include mission IDs; multi-emergency push title/body avoid suggesting a directional maneuver. The existing driver client can receive the existing GENERAL_WARNING action without a new enum.
- Lifecycle, registration and evaluation writes are serialized within a single server event loop to prevent duplicate starts and stop/update races in the supported single-worker development configuration.

## Verification
26/26 backend tests passed with isolated mocked MongoDB and mock FCM. Five regressions cover disjoint missions, overlapping actionable missions (including targeted WebSocket events, deduplication and remaining mission recovery), overlapping NO_ALERT, duplicate start/stop-update races, and deterministic expiration/conflict arbitration. Existing safety, GPS expiry, simulation isolation and FCM TTL tests pass. Two dependency deprecation warnings remain.

## Boundaries
- Not a distributed transaction or production multi-worker guarantee. A real MongoDB replica set, load testing, per-vehicle dispatch optimization and multi-worker design remain necessary. Serializing dispatches for correctness can add contention at load.
- Stored decisions are bounded by GPS freshness; multi-emergency arbitration does not establish lane-level road safety or guarantee a corridor is clear. A stale or disconnected emergency is not assumed safe.
- Flutter code is unchanged since Phase 5 (12/12 Flutter tests then). Current cloud instance was reprovisioned and the installed Flutter SDK was not retained; no new Flutter/device verification is claimed. A dedicated multi-emergency badge, use of all relevant mission IDs, and explicit composite-map behavior still need client integration and testing.
- No merge, deployment, or field safety claim.
