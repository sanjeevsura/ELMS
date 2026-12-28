# Phase 12 — Parked alert archive and confirmed receipts

## Changes
- Replaced the dense historical log with an explicitly historical, scrollable archive, plain-language advisory labels, receipt-status filters, case-insensitive search, and locally formatted observation timestamps.
- Added a parking confirmation before browsing. Known movement (>= 5 km/h) or active guidance prevents opening and closes an existing archive; vehicle speed is not proof of being safely parked. Live advisory presentation takes priority.
- A valid server-issued ALT reference can be copied, with a check morph only after clipboard success. Local events explicitly lack a server reference. Search expansion and copy animation respect reduced-motion settings.
- Acknowledgement is receipt only, **not** proof of driver compliance, lane clearance or successful emergency passage. A response must explicitly confirm the exact alert ID and report acknowledged/already acknowledged; an empty, mismatched or malformed response cannot mark the receipt.
- Archive sync validates returned vehicle identity and retains newly arrived WebSocket events not represented in the server snapshot. An authenticated empty history is authoritative. A successful demo vehicle identity change clears the previous identity's archive, rather than persisting the ID entered into a failed registration.

## Verification
- Driver Flutter suite: **24 passed** (19 existing + five new tests).
- Narrow viewport (320 x 640), parking gate, search/filter empty state, real-reference copy, new advisory/movement dismissal, acknowledgement validation, and identity-safe empty/mismatched snapshot tests exercised.
- Backend and emergency app unchanged from the previous verified 40 and 18 tests respectively. Combined total: **82 tests**.
- Phase 11 Android build, GitHub Actions run 52289714259, succeeded for both clients; actual APKs were downloaded, artifact ZIP and APK checksums verified, and Android package/signing re-verified. Those binaries represent phase 11 only. This phase creates a separate review draft; a new build is required to include the archive.

## Boundaries
No real road test, live device, FCM latency or deployment claim. Archive screenshots/test observations use synthetic fixtures. Road use and production signing/configuration remain gated on physical-device and controlled validation. Main is untouched.
