# ELMS Emergency Vehicle Dispatch App (`AMB001`)

Standalone Flutter application for emergency vehicle operators (`AMBULANCE`, `FIRE`, `POLICE`).

## Features

- Dark automotive HUD (`#090D16`) with live measured WebSocket ping latency (`ONLINE · <ms>`).
- Configurable backend host (`10.0.2.2:8000` emulator default or LAN IP) persisted in `shared_preferences` with live `/health` connection testing.
- Dark-tinted OpenStreetMap (`flutter_map`) displaying:
  - `AMB001` pulsing radar ring & directional heading cone.
  - Authoritative 30-second predicted trajectory & 7m corridor polygon from backend.
  - Color-coded surrounding vehicle markers (Crimson = Obstructing, Amber = Adjacent Stay, Slate = Ignored/Opposite).
- Real GPS streaming via `geolocator` and one-tap `Demo Traffic Sim` calling `POST /api/sim/scenario`.
- Live telemetry deck (`Speed`, `Engine Calc (ms)`, `Alert Reduction (%)`) and animated KPI counters (`Nearby`, `Obstructing`, `Instructed`).

## Setup & Verification

```bash
cd emergency_app
flutter pub get
flutter analyze
flutter test
flutter run
```
