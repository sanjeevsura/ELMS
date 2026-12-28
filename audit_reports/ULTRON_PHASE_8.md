# Phase 8 — secure mobile pairing and overlapping guidance

## Changes
- Both Flutter apps keep an explicit secure (HTTPS/WSS) or private indoor demonstration mode. Only private IPv4/loopback addresses can use cleartext HTTP/WS.
- Vehicle ID and server address are saved; the masked high-entropy token is held only in memory. A secure server must report authentication enabled before the app connects. The token is scoped to its exact HTTPS origin, excluded from health requests and URLs, and HTTP redirects are disabled.
- WebSocket sends AUTH first; waits for the correct role/ID acknowledgement before reporting connected, delivering advisory events or sending a ping. Policy rejection stops reconnects and removes the in-memory credential. Re-pair after restart.
- Secure mission start and driver registration need a recent real GPS observation; start request propagates that timestamp and backend validates/preserves it. Legacy demo API still accepts missing observation time.
- Overlapping mission warning shows multiple emergency vehicles rather than a directional arrow or single mission marker.
- Demo simulation is disabled on a secure mobile session. Secure driver pause stops new location updates and invalidates local guidance; a server-side opt-out and push revocation protocol still need implementation.

## Validation
- Backend isolated MongoDB/FCM tests: 31 passed. Includes stale starting fix rejection before mission creation and observation preservation, previous concurrent mission, auth, freshness, expiry and API integration.
- Flutter 3.50.4 / Dart 3.14.4: 12 driver + 10 emergency app tests passed, plus a temporary actual Flutter render capture; analyzer produced no errors or warnings (informational material import deprecations and braces lints only). Verified endpoint checks, origin-bound credential and no redirects, AUTH-before-PING with matching acknowledgment, policy-close handling, secret-free preferences, compact layout, multi-emergency warning/geometry removal, recovery to fresh directional advice, and expiry. Flutter test framework intentionally returned HTTP 400 for external map tiles; live map connectivity is not verified.
- Not verified on physical devices: genuine GPS, Firebase push/tray dismissal, HTTPS reverse proxy provisioning, production MongoDB, road behavior, secure persistent credential storage. Token issuance must be done by an authorized operator and never committed. Private demo is not road-safe.
