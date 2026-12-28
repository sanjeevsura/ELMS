# Phase 4 increment: server-side guidance expiry

## Changes
- Every new or refreshed driver guidance evaluation now carries a deadline bounded by the older of the emergency and driver GPS observation times, using the configurable freshness interval.
- The alert retrieval endpoint no longer returns old unacknowledged history as current guidance. It distinguishes ACTIVE, STALE, INACTIVE, NO_ALERT and UNAVAILABLE; history is preserved. An acknowledgement records receipt, not clearance.
- Expired guidance cannot suppress a new otherwise-identical actionable alert when fresh evaluation resumes.
- WebSocket payloads carry guidance_valid_until. FCM data includes the same timestamp and uses a remaining-lifetime TTL; already-expired messages are not submitted to FCM.
- Registration and new mission start clear prior guidance metadata.

## Validation
21 backend tests pass using isolated mocked MongoDB. Added regressions for expiry, acknowledgement, stop/history and repeat alert recovery, and bounded deadlines. Existing mocked FCM test verifies positive TTL no greater than the freshness interval. Two dependency deprecation warnings.

## Remaining work
Flutter clients do not yet consume guidance_valid_until, so already delivered or displayed messages can persist; current Android notification dismissal, offline/resume behavior and actual GPS fix timestamp support remain to be implemented and device-tested. Server expiry is not a claim that the road is clear. Same-mode concurrent emergency arbitration and atomic multi-worker state transitions remain unresolved. Extra database writes on unchanged evaluation need performance profiling against real MongoDB. No production deployment or field safety claim.
