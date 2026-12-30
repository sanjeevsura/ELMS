# ELMS System Architecture Report

## 1. Unified Authoritative Architecture

ELMS enforces a strict **single-authoritative-backend** architecture so mobile and web clients never duplicate or diverge on geospatial or safety logic:

- **ELMS CORE (`backend/`)**: FastAPI + Motor (async MongoDB) + Shapely ENU geometry + WebSocket broker + FCM adapter + Research Lab.
- **ELMS COMMAND (`emergency_app/`)**: Flutter emergency unit console (`ReadinessHubScreen`, `MissionActivationScreen`, `EmergencyDashboardScreen`, `MissionHistoryScreen`, `MissionReportScreen`, `FacilityRepository`, `CommandVoiceAssistant`).
- **ELMS DRIVE (`driver_app/`)**: Flutter co-pilot app (`DriverDashboardScreen`, `ActionBanner`, `DriverSettingsModal`, `AlertHistorySheet`, `OfflineSyncQueue`, `AudioHapticService`).
- **ELMS CONTROL (`elms_control/`)**: Responsive authority operations & research portal mounted at `/control/`.
- **ELMS WEB (`elms_web/`)**: Lightweight installable PWA co-pilot mounted at `/web/`.

```
Emergency App / GPS ──▶ FastAPI REST + WS ──▶ GpsEmaFilter ──▶ predict_corridor() ──▶ MongoDB 2dsphere
                                                                      │
Driver App / Web PWA ◀── Targeted WS + FCM ◀── CorridorService ◀── evaluate_vehicles()
                                                   │
Authority Control UI ◀── RBAC REST Analytics ◀── MongoDB Collections + Isolated Research Lab
```

## 2. Database & State Isolation

1. **`emergencies`**: Active/stopped missions keyed by `emergency_id` with `2dsphere` location, waypoints, corridor GeoJSON, `is_simulated`, `route_version`.
2. **`vehicle_emergency_states`**: Strictly scoped per `(emergency_id, vehicle_id)` to preserve `ELMS-002` multi-emergency isolation.
3. **`vehicles`**: Driver telemetry & consent state (`2dsphere` indexed; tokens excluded in all public/admin responses).
4. **`alerts` & `notification_receipts` & `acknowledgements`**: End-to-end delivery lifecycle (`CREATED` → `SUBMITTED_TO_PROVIDER`/`PROVIDER_ACCEPTED` → `DEVICE_RECEIPT_CONFIRMED` → `DISPLAYED` → `ACKNOWLEDGED`).
5. **`audit_events`, `emergency_vehicles`, `user_consent`, `research_experiments`**: Compliance audit trail, enrolled emergency units, consent preferences, and isolated research runs.
