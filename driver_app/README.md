# ELMS Driver Co-Pilot App (`V102`)

Standalone Flutter driver safety application for surrounding vehicles.

## Features

- Distraction-free 3-state automotive safety HUD (`NO_ALERT` Emerald, `STAY_IN_LANE` Amber, Urgent Maneuvers Pulsing Crimson).
- Custom `LaneGuidancePainter` 2-lane maneuver visualizer with animated directional arrows.
- Dark-tinted OpenStreetMap (`flutter_map`) displaying driver location, approaching emergency vehicle, predicted path, and active 7m emergency corridor.
- Prominent `ACKNOWLEDGE & CLEAR LANE` button recording server acknowledgement round-trip latency (`ack_roundtrip_ms`).
- Real-time `ObstructionGauge` (`0%–100%` synced from backend `S_obs`), `Speed (km/h)`, and `Target Action` telemetry cards.
- `Live GPS` (`geolocator`) and `Share Location` switches (supporting the 400m `GENERAL_WARNING` privacy fallback).
- Spoken instructions (`flutter_tts`) and haptic vibration patterns (`vibration`) triggered only on action change.
- Clean `PushNotificationService` interface with `// TODO: FIREBASE_FCM_HOOK`.

## Setup & Verification

```bash
cd driver_app
flutter pub get
flutter analyze
flutter test
flutter run
```
