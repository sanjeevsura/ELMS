# ELMS — Staging review candidate

**28 December 2026 | Draft only | Software advisory, not road-authorized**

The two Flutter apps and FastAPI/MongoDB backend have been improved in stacked, unmerged review branches. Main is unchanged. The design uses a warm daylight interface with prominent, plain-language live advisory states; lower-priority interactions are limited to parked/review workflows. This is an indoor/staging candidate, not a production or safety-certified release.

## Implemented and verified

| Area | Evidence |
| --- | --- |
| 30-second prediction, 6 waypoints, 7 m corridor; minimum speed 12 m/s, circular .7/.3 heading blend; 500/250/200/400 m thresholds, score threshold 35, adjacent buffer 3 m, ETA cap 45 s, .35/.45/.20 components | Authoritative backend constants, model/formula tests, synthetic scenario benchmark |
| Heading and behind-origin filtering, finite destination stop, adjacent and critical minimum-intervention guidance | Engine regression and synthetic scenarios; no claim of physical lane clearance |
| Explicit optional destination (pin or validated coordinates), GPS freshness and stationary fix handling | Both clients' mobile tests and actual controlled Flutter renders |
| Targeted alerts, deduplication, acknowledgement receipt, multiple emergency mission arbitration, pause/resume, expiry and reconnect | Backend regressions, real MongoDB + HTTP/WebSocket integration |
| Unique assigned vehicle identity, role authorization, opt-in, revoke/delete raw location/token, reject delayed sessions/observations | Backend and mobile tests; real authenticated socket and MongoDB gate |
| Daylight driver/emergency interfaces, clear live vs expired/offline/map-unavailable, audio/haptic dedup, searchable archive with copy confirmation and parked gate | Flutter widget tests at narrow and standard sizes; real UI renders using synthetic inputs |
| FCM high-priority data-only, session-scoped validation | Mocked dispatch and local generation-gate tests only; real delivery pending |
| Research benchmark, CSV/JSON provenance and P50/P95/P99 | 120 synthetic cycles + 11 rule scenarios; 48–50% fewer initial positive advisory decisions vs synthetic broadcast baseline; no repeated positive decisions for identical scenes |

## Verification snapshot

- Backend: 44 regression tests passed, plus **1 actual MongoDB 8.0.40, localhost HTTP and real WebSocket integration test passed**. [Backend CI](https://github.com/sanjeevsura/ELMS/actions/runs/52293591933) verified indexed nearby queries, target-only delivery, role checks, receipt deduplication, pause/resume and revocation. The first CI attempt reached real MongoDB but exposed an incompatible test helper; the corrected run passed.
- Flutter: 24 driver +18 emergency tests passed; **87 total distinct automated tests** including real backend smoke.
- [Android CI](https://github.com/sanjeevsura/ELMS/actions/runs/52292090312): both updated arm64 release-mode test packages built, id/signature/checksum verified, downloaded and delivered. The phase-12 app source remains unchanged in subsequent backend/report passes.
- Driver package `com.elms.driver_app`, SHA256 `c10a4d6aba23eb6c081a8f753d66cc07f97511a0fbb3fa3f5a4ac742010fdfdd`; emergency `com.elms.emergency_app`, SHA256 `0d50b69ffa7e06ac1d551c07efe25017499b753ed8df9330b0b4b34bbf2d2549`. Test signatures are per-build and differ from earlier builds; do not delete existing app data to install an incompatible test version. Use a fresh emulator or isolated device.
- [Synthetic benchmark method and raw-data generation](../backend/README.md); initial cloud 250-vehicle median engine time 16.066 ms, P95 29.237 ms. Independent CI repeat median 7.911 ms, P95 8.790 ms, same decision counts. Environment-dependent CPU-only measurements, not network or physical-world accuracy.

## Review walkthrough (indoor only)

1. Review the cumulative changes and approve or request revisions. Use the separately provided test APKs on a fresh arm64 Android test device/emulator. No install or merge is automatic.
2. Use an isolated local demo backend and disposable database for synthetic scenarios; keep simulation disabled in production and do not use real credentials for demo. See the backend README.
3. To review authenticated staging, provision synthetic role-specific tokens privately and configure trusted HTTPS/WSS, MongoDB and a single backend worker. Never send real credentials over unsecured endpoints.
4. Emergency unit: pair assigned ID, enter optional destination, verify the preview/manual fallback, activate only with a fresh fix; inspect fresh, paused and stale states; stop cleanly.
5. Driver: explicitly opt in then join, verify fresh guidance and neutral states, acknowledge receipt; after parking, search/filter archive, copy real alert reference, verify opt-out stops receipt and cached guidance. Use synthetic fixtures in controlled indoor setup.
6. Check offline, reconnect, map unavailable, denied GPS/notification permissions, process restart, background limits, sound/haptic once-per-alert, expired data, and unauthorized attempts. Record actual device model, OS, timestamps and results.

## Remaining approval and launch gates

- **Not yet device-validated:** real Android GPS accuracy/heading, battery/background sampling, actual installation and permission handling, real FCM delivery/latency, TTS/haptic behavior, intermittent network recovery. Controlled device validation is essential.
- **Not yet production-configured:** proper trusted TLS, secure credential provisioning/storage and revocation/rotation, release signing, separated database with backup/retention, observability and service health. Tokens are deliberately memory-only now. Consent/retention policies and regulatory review should be defined before deployment. A single in-process worker is intentionally used; distributed locks/state require separate design before scaling.
- **No road approval:** independent controlled validation is needed for false negatives/positives, GPS/map mismatch, variable traffic and human factors. No alerts go to non-opted-in phones; no lane claim, no siren/IoT/traffic-signal control and no guarantee of safe movement.
- **Main and deployment remain unmodified.** Approve the staging candidate and controlled-device review before creating any production release or exposing a public endpoint.
