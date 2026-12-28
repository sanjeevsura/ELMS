# Phase 5: first Flutter UI and client-side freshness pass

## Implemented
- Both Flutter apps now share a warm off-white, deep teal, amber and crimson daytime design system. Command defaults to daylight OSM while preserving existing map-layer choices. Drive uses the normal daylight map.
- Drive has a new custom, steady, high-contrast guidance component with clear directional advisory, ETA, distance and receipt acknowledgement. It no longer claims a road or lane is clear. No active alert is not evidence of a clear road.
- Driver guidance expires locally at the server deadline; unavailable/offline/stale/inactive states are distinct. Expiry clears the old map corridor and action, disables acknowledgement, and stops ongoing audio/haptics. Unrelated mission-stop events do not clear the current mission. Late/out-of-order events cannot restore old guidance.
- Incoming and local push advisories are checked against their expiration; locally generated Android notifications receive a timeout. Foreground WS/FCM presentation is deduplicated by alert identity. An additional 30-second client cap fails closed for implausibly future deadlines.
- Driver GPS registration when a real fix is available and driver/emergency streamed updates preserve the location sensor's acquisition timestamp rather than substituting HTTP request time.
- Existing functionality remains in place; four SDK-pinned transitive dependency updates in each lockfile reflect testing under Flutter 3.50.4 / Dart 3.14.4, not a broad dependency upgrade.

## Verification
- Backend: 21/21 tests passed (mock MongoDB and mocked FCM).
- Command: 6/6 Flutter tests passed, including sensor-time API serialization and compact-size screen/activation tests.
- Drive: 6/6 Flutter tests passed, including timestamp serialization, valid deadline checks, narrow-screen active guidance, expiry, old packet rejection, offline state, and unrelated mission stop.
- Flutter analyzer reported no errors or warnings. Legacy Material imports generate informational SDK migration notices (the Flutter 3.50 material library deprecation); existing imports retained for compatibility. Three introduced brace lint notices were fixed.
- Actual Flutter widget renders produced privately for Sanjeev: Command mission activation, Drive active and expired guidance. Screenshots use controlled test fixtures, not real incidents.

## Remaining
- Flutter widget tests use a controlled HTTP test environment; map tile retrieval reports HTTP 400 there. Live map connectivity, real Android APK install, real GPS quality/permission lifecycle and native FCM/TTS delivery are not field-verified.
- Android OS-rendered FCM notification payloads already delivered may remain visible despite local notification timeout. Native background delivery/dismissal must be tested; data-only design needs a device verification plan.
- Emergency mission start still uses the initial receipt-time compatibility flow; future work must preserve actual start acquisition time without partially starting a mission on rejected telemetry.
- Concurrent mission arbitration remains unresolved on the server despite client stop scoping. Full dashboard polish, consent/mode onboarding, authentication, transport/security, and research benchmarking remain.
- No merge, deployment, or production/field safety claim.
