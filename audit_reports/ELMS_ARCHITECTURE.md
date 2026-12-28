# ELMS System Architecture Audit (`ELMS_ARCHITECTURE.md`)

**Audit Date:** 2026-12-28
**Workspace Root:** `c:\Users\sanje\Desktop\PROJECTS\ieee project 2`
**Audit Scope:** Static + runtime architectural inspection of `backend/`, `emergency_app/`, `driver_app/`, and root documentation (zero production code modifications).

---

## 1. Repository & Three-Project Topology

The workspace is **not initialized as a Git repository** (`git status` returns `fatal: not a git repository`). It contains three independent application directories plus documentation and historical/live data artifacts:

| Project / Directory | Role | Technology Stack | Size on Disk (Measured) | Version Control Config |
|---|---|---|---|---|
| `backend/` | Authoritative REST + WebSocket + Geospatial Corridor Engine + Simulator + Metrics | Python 3.14.4, FastAPI 0.139.0, Uvicorn 0.51.0, Motor 3.7.1, MongoDB 7.0.15, Pydantic 2.13.4, Shapely 2.2.0, NumPy 2.5.1, `firebase-admin` 7.8.0 | `0.81 MB` | `backend/.gitignore` present (gaps noted in Security Audit) |
| `emergency_app/` | Standalone Emergency Vehicle Dispatch HUD (`AMB001`) | Flutter 3.47.6 / Dart 3.13.5, `flutter_map`, `geolocator`, `web_socket_channel`, `http`, `shared_preferences`, `firebase_core`, `firebase_messaging` | `2004.88 MB` (incl. `build/`) | `emergency_app/.gitignore` present |
| `driver_app/` | Standalone Driver Co-Pilot Safety HUD (`V102`) | Flutter 3.47.6 / Dart 3.13.5, `flutter_map`, `geolocator`, `flutter_tts`, `vibration`, `web_socket_channel`, `http`, `shared_preferences`, `firebase_core`, `firebase_messaging`, `flutter_local_notifications` | `2022.36 MB` (incl. `build/`) | `driver_app/.gitignore` present |
| `README.md` | Root architecture, API, math, and setup documentation | Markdown + Mermaid | `7,680 B` | No root `.gitignore` present |
| `backend/exports/` | CSV telemetry exports (`elms_metrics_live.csv`, 7 `SIM-*.csv` datasets) | CSV | `~477 KB` (6 pre-existing Dec 13 + 2 Dec 28) | Excluded by `backend/.gitignore` (`exports/*.csv`) |
| `backend/logs/` | Intended log directory | Empty (`0` files; file logging handler not configured) | `0 B` | Excluded by `backend/.gitignore` (`logs/*.log`) |

---

## 2. Authoritative Component Architecture

```mermaid
flowchart TB
    subgraph EMG_APP["emergency_app (AMB001 - Flutter Android)"]
        E_UI["EmergencyDashboardScreen\nMissionActivationScreen\nSettingsScreen"]
        E_CTRL["EmergencyController\n(ChangeNotifier)"]
        E_GPS["LocationService\n(Geolocator 1Hz)"]
        E_NET["ApiClient + EmergencyWsService"]
        E_UI --> E_CTRL
        E_GPS --> E_CTRL
        E_CTRL --> E_NET
    end

    subgraph DRV_APP["driver_app (V102 - Flutter Android)"]
        D_UI["DriverDashboardScreen\nLaneGuidancePainter + ActionBanner\nObstructionGauge + AlertHistorySheet"]
        D_CTRL["DriverController\n(ChangeNotifier)"]
        D_GPS["DriverLocationService\n(Geolocator 1.5s interval)"]
        D_NET["DriverApiClient + DriverWsService"]
        D_PUSH["FcmPushNotificationService\n+ FlutterLocalNotifications\n+ AudioHapticService (TTS/Vibration)"]
        D_UI --> D_CTRL
        D_GPS --> D_CTRL
        D_CTRL --> D_NET
        D_CTRL --> D_PUSH
    end

    subgraph BACKEND["backend (FastAPI + Uvicorn - Single Source of Truth)"]
        API["REST Routes\nemergency, vehicles, alerts,\nmetrics, simulation"]
        WS_MGR["ConnectionManager\n(/ws/emergency/{id},\n/ws/driver/{id}, /ws/live)"]
        SVC["Services\nemergency_service, vehicle_service,\ncorridor_service, alert_service"]
        ENG["CorridorDecisionEngine\n+ GpsEmaFilter"]
        SIM["SimulationController\n(V101-V104 + AMB001 1Hz tick)"]
        NOTIF["NotificationService\n(WS + Firebase Admin FCM Hook)"]
        MET["MetricsCollector\n(MongoDB + CSV Export)"]
        API --> SVC
        SVC --> ENG
        SVC --> NOTIF
        SVC --> MET
        SIM -->|"Uses real production pipeline"| SVC
        NOTIF --> WS_MGR
    end

    subgraph DATA["Persistence & External Services"]
        MONGO[("MongoDB 7.0.15\nelms_database\n6 Collections + 2dsphere")]
        FCM["Firebase Cloud Messaging\n(BLOCKED: credentials missing)"]
        OSM["OpenStreetMap Tile Server\n(tile.openstreetmap.org)"]
    end

    E_NET <-->|"HTTP + WS"| API
    E_NET <-->|"WS"| WS_MGR
    D_NET <-->|"HTTP + WS"| API
    D_NET <-->|"WS"| WS_MGR
    SVC <-->|"Motor Async"| MONGO
    MET -->|"Async Write"| MONGO
    NOTIF -.->|"High-priority push\n(disabled at runtime)"| FCM
    FCM -.->|"Background push"| D_PUSH
    E_UI --> OSM
    D_UI --> OSM
```

---

## 3. End-to-End Real-Time Data Flow

```mermaid
sequenceDiagram
    autonumber
    participant E as Emergency App (AMB001)
    participant API as FastAPI REST / WS
    participant ENG as GpsEmaFilter + CorridorEngine
    participant DB as MongoDB (elms_database)
    participant N as NotificationService + WSManager
    participant D as Driver App (V102)

    E->>API: POST /api/emergency/start (vehicle_id, emergency_type, lat, lon, heading, speed)
    API->>DB: Insert/Check emergencies (prevent duplicate ACTIVE)
    API->>DB: Reset vehicles.last_dispatched_action = NO_ALERT (global defect!)
    API->>ENG: Process initial GPS + generate 6 waypoints & 7m corridor polygon
    ENG->>DB: Query vehicles ($nearSphere <= 1000m or Python Haversine fallback)
    ENG-->>API: CorridorResult + VehicleEvaluations[] + calc_time_ms
    API->>DB: Persist alerts (when action changes & != NO_ALERT) + metrics cycle
    API->>N: Dispatch TARGETED_ALERT per driver + CORRIDOR_UPDATE to emergency/live
    N->>D: WS /ws/driver/V102 (TARGETED_ALERT JSON envelope + trace timestamps)
    N->>D: (Attempt FCM high-priority push if enabled & credentials present)
    N->>E: WS /ws/emergency/AMB001 (CORRIDOR_UPDATE + evaluated vehicles)
    D->>D: Trigger TTS + Vibration ONLY when assigned_action != previousAction
    D->>API: POST /api/alerts/V102/acknowledge (alert_id, client_ack_at)
    API->>DB: Update alert acknowledged=true, insert acknowledgements record
    API->>N: Notify emergency/live WS clients (ALERT_ACKNOWLEDGED)
```

---

## 4. Backend Module Inventory (`backend/app/`)

- **`main.py`**: Lifespan manager initializes MongoDB (`db_manager.connect()`) and FCM (`corridor_service.notifier.initialize_fcm()`), configures `CORSMiddleware` (`CORS_ORIGINS`), exposes `GET /health`, and mounts 6 routers (`emergency`, `vehicles`, `alerts`, `metrics`, `simulation`, `websocket`).
- **`config.py`**: Loads `.env` via `pydantic-settings` and centralizes immutable mathematical parameters (`T=30.0`, `V_MIN=12.0`, `W=7.0`, `HALF_WIDTH=3.5`, `ADJ_BUFFER=3.0`, `ADJ_BOUNDARY=6.5`, `D_SCORE=500.0`, `D_REL=250.0`, `D_STAY=200.0`, `D_GEN=400.0`, `S_TH=35.0`, `ETA_CAP=45.0`, `ETA_CRITICAL_SEC=5.0`, `WAYPOINT_COUNT=6`, `OPPOSITE_HEADING_DEG=135.0`, weights `0.35 / 0.45 / 0.20`).
- **`database.py`**: Async Motor connection manager targeting `elms_database` with 6 collections (`emergencies`, `vehicles`, `alerts`, `metrics`, `acknowledgements`, `simulation_runs`) and 16 indexes (including `2dsphere` on `emergencies.location` and `vehicles.location`).
- **`engine.py` & `utils/geo_utils.py`, `validators.py`, `time_utils.py`**: `GpsEmaFilter` (per-entity dict held in process RAM) and `CorridorDecisionEngine` (WGS84 geodesic forward/inverse projection, Shapely polygon buffering with `join_style=2`, fallback `Polygon.buffer(0)` self-intersection repair, component scoring, lane-blocking checks, deduplication).
- **`services/`**:
  - `emergency_service.py`: Starts/stops/updates emergencies and fetches latest corridor.
  - `vehicle_service.py`: Registers vehicles (`POST /api/vehicles/register`), updates telemetry (`POST /api/vehicles/{id}/location`), updates FCM tokens (`POST /api/vehicles/{id}/fcm-token`), and runs geospatial queries (`get_nearby_vehicles` with silent Python Haversine fallback).
  - `corridor_service.py`: Orchestrates engine run, writes corridor state, alerts, metrics, and triggers `NotificationService`.
  - `alert_service.py`: Queries alert history and records acknowledgements with `ack_roundtrip_ms`.
- **`notification_service.py` & `notifications.py`**: Dual WebSocket + Firebase Admin SDK FCM sender. `notifications.py` is a 5-line re-export shim for backward compatibility.
- **`simulator.py`**: Deterministic 1Hz `asyncio.Task` driving `AMB001` and 4 test vehicles (`V101`–`V104`) through `corridor_service` and `emergency_service`.
- **`websocket_manager.py`**: Maintains three in-memory WebSocket registries (`emergency_connections`, `driver_connections`, `live_connections`), dispatches standardized `WebSocketEnvelope` (`schema_version="1.0"`, `trace` timing), and responds to client `"PING"` with `"PONG"`.
- **`metrics.py`**: Collects per-cycle records into `db.metrics`, in-memory bounded cache (`5000` cycles), and per-run/live CSV files in `backend/exports/`.

---

## 5. Mobile Client Architecture (`emergency_app/` & `driver_app/`)

### `emergency_app` (`lib/`)
- Strictly thin HUD: does NOT compute corridors or obstruction scores.
- **State owner:** `EmergencyController` holds `EmergencyDashboardState`, `Timer` for WebSocket ping RTT (2s cadence), GPS stream (`Geolocator`, 1s interval, high accuracy), and API calls (`ApiClient`).
- **Screens:**
  - `EmergencyDashboardScreen`: Zone A `CommandHeader`, Zone B `EmergencyMap` (`flutter_map` + OSM + `RadarPulse` + `DirectionalCone` + `CorridorOverlay` + `AnimatedVehicleMarker` + floating map controls + expandable GPS telemetry chip + tappable `VehicleInformationPanel`), Zone C/D `MissionCommandDeck` + `TelemetryPanel` (Nearby / Obstructing / Instructed + Speed / Engine ms / Alert Reduction % + sparkline from live backend observations).
  - `MissionActivationScreen`: Locks registered Vehicle ID (`AMB001`) read-only while selecting `EmergencyType` (`AMBULANCE`, `FIRE`, `POLICE`) and confirming start.
  - `SettingsScreen`: Persists backend `host:port` via `SharedPreferences` (`defaultHost = '10.0.2.2:8000'`), runs real `/health` connection probe, shows GPS permission state.

### `driver_app` (`lib/`)
- Strictly thin driver co-pilot HUD: all action decisions, scores, distances, and ETAs originate from backend WebSocket/REST payloads.
- **State owner:** `DriverController` manages WebSocket (`/ws/driver/{vehicleId}`), GPS stream (1.5s cadence), `Share Location` toggle (updates backend `location_sharing`), settings persistence, local alert history (`SharedPreferences` + sync from `GET /api/alerts/{vehicleId}`), `AudioHapticService` (`flutter_tts` + `vibration`), and `FcmPushNotificationService`.
- **UI hierarchy:** Compact header (`DriverConnectionBadge`), upper dark-tinted `flutter_map` showing driver + ambulance + 7m corridor polygon, `LaneGuidancePainter` custom 2-lane vector visualizer + `ActionBanner` with `ACKNOWLEDGE & CLEAR LANE` button, 3-tile telemetry deck (Speed, animated `ObstructionGauge`, Target Action pill) + inline `Vehicle ID`, `Connect`, `Live GPS`, and `Share Location` controls, and expandable `AlertHistorySheet`.

---

## 6. Architectural Gaps & Coupling Issues

1. **Single-Process In-Memory State (Scaling Blocker):**
   - `GpsEmaFilter._states`, `ConnectionManager` active sockets, `SimulationController._task`, and `MetricsCollector._in_memory_cache` live in single-worker process RAM (`backend/app/engine.py`, `websocket_manager.py`, `simulator.py`, `metrics.py`). Multi-worker Uvicorn (`--workers > 1`) or horizontal replicas would split EMA filters, WebSocket delivery, and simulation state.
2. **Global Non-Scoped Deduplication State (`vehicles.last_dispatched_action`):**
   - Stored as a single scalar string on `vehicles` rather than a per-emergency map or `(emergency_id, vehicle_id)` ledger. `start_emergency` and `stop_emergency` run `update_many({}, {"$set": {"last_dispatched_action": "NO_ALERT"}})`, clobbering concurrent emergency sessions (verified FAIL in `LIVE-07`).
3. **Self-Query Risk & Silent Geospatial Fallback (`vehicle_service.py`):**
   - `corridor_service.py` queries all vehicles within 1000m without filtering `vehicle_id != emergency.vehicle_id`. Additionally, `vehicle_service.py:122` catches `Exception` around MongoDB `$nearSphere` and falls back to full-collection Python Haversine scan—necessary for `mongomock_motor` tests, but risky in production where real index/query failures would be silently masked as slow full scans.
4. **Blocking Database Startup (`database.py` + `main.py`):**
   - When MongoDB is unreachable, Uvicorn hangs during FastAPI lifespan waiting on PyMongo's default 30s server selection timeout before failing startup, preventing `/health` from reporting `database.connected: false` (observed in `mongo_down_test.log`).
5. **Firebase Initialization Coupling & Outdated Docs:**
   - `driver_app/README.md` and `emergency_app/README.md` describe pre-FCM / pre-HUD versions and contradict `backend/.env` (`ENABLE_FCM=true`) and `driver_app/lib/services/push_notification_service.dart` (real `firebase_messaging` + `flutter_local_notifications` wiring with `google-services.json` absent on disk).
6. **Repository Hygiene:**
   - Workspace root is not a Git repository and has no root `.gitignore`. `backend/.gitignore` omits `firebase-service-account.json`.
