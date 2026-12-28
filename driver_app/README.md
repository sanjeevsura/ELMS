# ELMS DRIVE — Driver Advisory Co-Pilot (`driver_app`)

Standalone Flutter driver safety co-pilot for participating road users.

> **Advisory Notice:** ELMS DRIVE is an advisory awareness aid only. It cannot detect non-participating vehicles or verify whether an adjacent lane is physically clear. Drivers must always obey local traffic laws and check mirrors directly.

## Key Capabilities

- **Anonymous Consent & Registration:** Requires only an anonymous vehicle/session ID (never phone number, email, or personal documents) backed by `POST /api/auth/session`, `POST /api/vehicles/register`, and `POST /api/vehicles/{id}/consent` (with complete data withdrawal).
- **Calm Day / Low-Light Design & Movement-Aware Drive Mode:** Warm Ivory/Porcelain/Sage day theme and subdued Low-Light Olive theme. Above `8 km/h`, hides charts and parked controls to keep only the dominant `ActionBanner` visible at a glance.
- **Freshness, Expiry & Server-Authoritative Resolution:** Shows `"No active advisory"` only when WebSocket/sync data is fresh (`<= 30 s`); displays `"Connection unavailable"` when disconnected, auto-expires stale alerts, and transitions immediately to `"Emergency advisory ended"` on `CORRIDOR_CLEARED` / `MISSION_STOPPED`.
- **Severity & Localization (EN / TE / TA):** Separates severity (`CRITICAL`, `URGENT`, `WARNING`, `CLEARED`, `EXPIRED`) from server actions and speaks/displays reviewed phrases in **English**, **Telugu**, and **Tamil** (`flutter_tts` + `vibration`).
- **Device Receipt & Safe Acknowledgement:** Confirms actual UI display via `POST /api/alerts/{id}/receipt` and records optional acknowledgement via `POST /api/alerts/{id}/acknowledge` (explicitly labeled as advisory acknowledgement, never physical lane clearance).
- **Parked Diagnostics:** Alert history with `"Why this advisory?"` factor breakdown, voice/haptic test preview, language selection, and consent withdrawal.

## Setup & Verification

```bash
cd driver_app
flutter pub get
flutter analyze
flutter test
flutter build apk --debug
```
