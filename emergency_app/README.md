# ELMS COMMAND — Emergency Operations Console (`emergency_app`)

Standalone Flutter application for authorized emergency vehicle operators (`AMBULANCE`, `FIRE`, `POLICE`).

> **Advisory Notice:** ELMS predicts a 7 m advisory alert corridor from telemetry. It does not control traffic signals, verify lane availability, or guarantee physical clearance.

## Key Capabilities

- **Calm High-Contrast Design System:** Warm Ivory (`#F7F8F2`), Porcelain (`#FFFFFF`), and Pale Sage (`#E8EFE6`) default day theme with an optional Low-Light Olive theme (`#1D2420` — no pure black or dark blue) and reduced-motion support.
- **Anonymous Session Auth & Readiness Hub (`ReadinessHubScreen`):** Authenticates unit identity via `POST /api/auth/session` and displays live readiness for Backend API, MongoDB geospatial store, WebSocket latency, GPS permission/accuracy, and backend FCM initialization.
- **Mission Setup & Route Preview (`MissionActivationScreen`):** Separates unit ID (`AMB001`) from optional dispatch classification, offers one-tap preset destinations (zero typing while moving), previews OSRM/geodesic routes via `POST /api/emergency/route-preview`, switches cleanly between **Live Prototype** and **Isolated Research Simulation**, and validates preflight readiness.
- **Live Operations Map (`EmergencyMap`):** Displays unit position with GPS uncertainty halo (`CircleLayer`), directional heading cone, 6 predicted waypoints, 7 m corridor polygon, route preview, and tappable pseudonymous vehicle markers.
- **Mission Closure & Completion Report (`MissionReportScreen`):** Stops only the active mission (`POST /api/emergency/stop`), preserves concurrent missions, fetches `GET /api/emergency/{id}/report` (duration, unique instructed vehicles, provider accepted vs. confirmed device receipts, acknowledgements, RTT), and supports JSON report export.

## Setup & Verification

```bash
cd emergency_app
flutter pub get
flutter analyze
flutter test
flutter build apk --debug
```
