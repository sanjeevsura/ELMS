# Phase 3 increment: GPS telemetry freshness

## Verified changes
- Nearby vehicle retrieval now excludes GPS observations older than 15 seconds by default, including the indexed geospatial query and test fallback. Non-location writes (including token refresh and mission resets) cannot refresh a position.
- Vehicle registration and location updates validate optional timezone-aware client timestamps. Emergency updates also validate them. Samples older than the configured age, malformed timestamps and excessively future-dated timestamps are rejected before GPS filter/persistence changes.
- Receipt time remains separate from the observation timestamp. Older clients lacking timestamps are still supported using receipt time; future clock skew within tolerance cannot extend freshness.
- Thresholds are configurable via GPS_MAX_TELEMETRY_AGE_SEC and GPS_MAX_FUTURE_SKEW_SEC. These are provisional engineering defaults, not field-validated safety thresholds.

## Validation
Two regressions reproduced before implementation, and three freshness regressions added. All 19 backend tests passed using isolated mocked MongoDB (two dependency deprecation warnings).

## Limitations and next steps
The Flutter clients currently send request time, not the sensor's acquisition timestamp; migrate to actual GPS acquisition time and accuracy. This prevents stale candidates from producing **new** alerts but does not yet expire previously displayed alerts in the client or suspend a disconnected emergency mission. Concurrent mission arbitration, authentication, real MongoDB and device/FCM/field validation remain pending. No deployment or claim of production safety.
