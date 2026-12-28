# Smart Emergency Lane Management System (ELMS)

**Research-Grade Real-Time Emergency Corridor Allocation and Minimum-Intervention Driver Guidance Platform**

ELMS is an advisory real-time emergency corridor management ecosystem built as **three strictly separated projects** communicating over REST and WebSockets through a single authoritative FastAPI + MongoDB backend.

> **Advisory Notice:** ELMS is an advisory driver-assistance prototype. It does not control traffic signals, override vehicle controls, or guarantee collision avoidance or lane-level road precision. All maneuvers remain subject to driver judgment and local traffic laws.

---

## System Architecture

```mermaid
flowchart LR
    AMB[Emergency App\nAMB001 - Flutter] -->|GPS + Speed + Heading\nREST & WS| API[FastAPI Backend\nSingle Source of Truth]
    DRV[Driver Co-Pilot App\nV102 - Flutter] <-->|Location + Ack /\nTargeted Alerts| API
    API --> ENG[Corridor & Decision Engine\nEMA + 30s Path + 7m Polygon]
    API --> DB[(MongoDB\n2dsphere Geospatial)]
    API --> SIM[Deterministic Simulator\n4 Traffic Scenarios]
    API --> MET[Research Metrics\nCSV + P95/P99 + Reduction %]
```

### Event Flow

```mermaid
sequenceDiagram
    participant AMB as Emergency App (AMB001)
    participant BE as FastAPI + Engine
    participant DB as MongoDB (2dsphere)
    participant DRV as Driver App (V102)

    AMB->>BE: POST /api/emergency/start
    BE->>DB: Store emergency + 2dsphere query nearby vehicles
    AMB->>BE: POST /api/emergency/AMB001/update (or Sim Tick)
    BE->>BE: EMA Smooth -> 6 Waypoints -> 7m Polygon -> S_obs -> Decision
    BE-->>AMB: WS CORRIDOR_UPDATE (polygon, waypoints, vehicle scores)
    BE-->>DRV: WS TARGETED_ALERT (only on action_changed)
    DRV->>DRV: TTS + Haptic Vibration + LaneGuidancePainter
    DRV->>BE: POST /api/alerts/V102/acknowledge
    BE->>DB: Record ack_roundtrip_ms & export CSV
```

---

## Three-Project Structure

```text
ieee project 2/
├── backend/          # ELMS CORE: FastAPI + Motor (MongoDB) + Engine + Simulator + Research APIs
├── emergency_app/    # ELMS COMMAND: Standalone Flutter Emergency Operations App (AMB001)
├── driver_app/       # ELMS DRIVE: Standalone Flutter Driver Advisory Co-Pilot App (V102)
├── elms_control/     # ELMS CONTROL + RESEARCH: Responsive Authority & Research Web Console (/control/)
├── elms_web/         # ELMS WEB: Optional Lightweight Browser Participation PWA (/web/)
├── deploy/           # Reverse-proxy TLS/WSS config + Docker Compose deployment
└── audit_reports/    # Baseline audits, Phase 1 remediation, traceability matrix & benchmarks
```

All mathematical calculations occur strictly inside `backend/`. Neither Flutter application duplicates trajectory prediction, corridor polygon generation, obstruction scoring, or maneuver selection.

---

## Mathematical Model (`backend/app/engine.py`)

| Parameter | Value | Description |
|---|---:|---|
| $T$ | `30.0 s` | Prediction horizon |
| $v_{\min}$ | `12.0 m/s` | Minimum effective speed |
| $W$ | `7.0 m` (`3.5 m` half-width) | Emergency corridor width |
| `adj_buffer` | `3.0 m` (`6.5 m` boundary) | Adjacent lane buffer |
| $D_{\text{score}}$ | `500.0 m` | Maximum scoring radius |
| $D_{\text{rel}}$ | `250.0 m` | Intervention distance |
| $D_{\text{stay}}$ | `200.0 m` | Stay-in-lane advisory distance |
| $D_{\text{gen}}$ | `400.0 m` | General warning privacy fallback distance |
| $S_{\text{th}}$ | `35` | Obstruction score threshold |
| $\text{ETA}_{\text{cap}}$ | `45.0 s` | ETA decay normalization cap |

1. **GPS EMA Smoothing:** $\text{smoothed} = \alpha \cdot \text{current} + (1-\alpha)\cdot \text{previous}$ ($\alpha = 0.35$ configurable).
2. **Effective Speed & Heading:** $v_{\text{eff}} = \max(\text{speed\_kmh}/3.6, 12.0)$; circular weighted average $0.7 \cdot \text{heading} + 0.3 \cdot \text{bearing\_to\_dest}$ when speed $> 5\text{ km/h}$ and destination exists.
3. **Path & Corridor:** $D_p = \min(v_{\text{eff}} \cdot 30, d_{\text{dest}})$, 6 geodesic waypoints, 7m metric ENU corridor polygon buffered via Shapely.
4. **Obstruction Score:**
   $$S_{\text{obs}} = \text{round}(0.35 S_p + 0.45 S_o + 0.20 S_{\text{ETA}}, 2)$$
   - Opposite-heading vehicles ($\Delta\theta > 135^\circ$) are filtered to $S_{\text{obs}} = 0$, `NO_ALERT`.
5. **Minimum-Intervention Hierarchy:**
   - `location_sharing == false` & $d \le 400\text{m}$ $\rightarrow$ `GENERAL_WARNING`
   - $S_{\text{obs}} \ge 35$, $d \le 250\text{m}$, inside 7m corridor ($\text{lateral\_offset} \le 3.5\text{m}$):
     - $\text{ETA} < 5\text{s}$ or $d < 35\text{m}$ or both adjacent sides blocked $\rightarrow$ `SLOW_DOWN_AND_KEEP_CLEAR`
     - Otherwise `MOVE_LEFT_WHEN_SAFE` or `MOVE_RIGHT_WHEN_SAFE` based on geometry & adjacent clearance
   - $d \le 200\text{m}$ & $\text{lateral\_offset} \le 6.5\text{m}$ (non-obstructing) $\rightarrow$ `STAY_IN_LANE`
   - Otherwise $\rightarrow$ `NO_ALERT`

---

## Quick Start

### 1. Backend

```bash
cd backend
python -m pip install -r requirements.txt
cp .env.example .env
# Ensure MongoDB is running on localhost:27017 (or update MONGODB_URI in .env)
uvicorn app.main:app --host 0.0.0.0 --port 8000
```

### 2. Emergency App (`AMB001`)

```bash
cd emergency_app
flutter pub get
flutter run
```

### 3. Driver App (`V102`)

```bash
cd driver_app
flutter pub get
flutter run
```

### Host IP Configuration

- **Android Emulator:** `10.0.2.2:8000` (default in both apps)
- **Physical Device:** Open the Settings gear icon in either app and enter `<COMPUTER_LAN_IP>:8000` (e.g., `192.168.1.50:8000`), then press **TEST CONNECTION**.

---

## REST & WebSocket Reference

| Method & Path | Purpose |
|---|---|
| `GET /health` & `/health/live` & `/health/ready` | Backend, MongoDB, index, FCM & readiness checks |
| `POST /api/auth/session` | Issue anonymous HMAC-SHA256 bearer session token |
| `POST /api/emergency/route-preview` | Advisory OSRM/geodesic route preview |
| `GET /api/emergency/active` & `/{id}/report` | Active missions & completion report |
| `POST /api/vehicles/{id}/consent` & `DELETE /api/vehicles/{id}` | Opt-in consent & complete withdrawal |
| `POST /api/alerts/{id}/receipt` | Confirm device receipt / UI display latency |
| `GET /api/admin/*` | Authority overview, redacted vehicles, unit enrollment & audit logs |
| `GET/POST /api/research/*` | 18 isolated scenarios, replay & `N=4..1000` multi-algorithm benchmarks |
| `POST /api/emergency/start` | Start mission & compute initial corridor |
| `POST /api/emergency/stop` | Stop mission & deactivate corridor |
| `POST /api/emergency/{id}/update` | Update emergency GPS, score vehicles, broadcast |
| `GET /api/emergency/{id}/corridor` | Fetch active polygon, path, & nearby vehicles |
| `POST /api/vehicles/register` | Register driver vehicle (`V102`, etc.) |
| `POST /api/vehicles/{id}/location` | Update vehicle GPS & `location_sharing` |
| `GET /api/vehicles/nearby` | MongoDB `2dsphere` geospatial proximity query |
| `GET /api/alerts/{vehicle_id}` | Retrieve active alert & history |
| `POST /api/alerts/{vehicle_id}/acknowledge` | Acknowledge instruction & record `ack_roundtrip_ms` |
| `POST /api/sim/scenario` / `POST /api/sim/spawn` | Spawn deterministic 4-vehicle + `AMB001` scenario |
| `POST /api/sim/stop` / `pause` / `resume` | Simulation lifecycle controls |
| `GET /api/metrics/summary` | Mean/Median/P95/P99 latency, alert reduction %, ack stats |
| `GET /api/metrics/export/{filename}` | Download CSV experiment dataset |
| `WS /ws/{client_type}/{client_id}` & `/ws/live` | Real-time targeted & dashboard event stream |

---

## Research Evaluation & Known Limitations

- **Broadcast Baseline:** Defined fairly as the count of participating vehicles within $D_{\text{score}} = 500\text{m}$ per evaluation cycle. Targeted alerts exclude opposite-direction and clear out-of-corridor vehicles, and action deduplication suppresses redundant repeats.
- **CSV Datasets:** Written per run to `backend/exports/elms_metrics_<run_id>.csv`, tagged separately by `source` (`simulation` vs `live`).
- **Limitations:**
  - The 7m corridor is a geometric projection around predicted motion, not verified map-matched road-lane boundaries.
  - GPS accuracy, mobile network latency, and driver compliance affect real-world outcomes.
  - Push notifications use WebSockets while `ENABLE_FCM=false`; Firebase Cloud Messaging hooks (`TODO: FIREBASE_FCM_HOOK`) are prepared for future background delivery.

---

## Verification Commands

```bash
# Backend
cd backend && python -m pytest -v

# Emergency App
cd emergency_app && flutter pub get && flutter analyze && flutter test

# Driver App
cd driver_app && flutter pub get && flutter analyze && flutter test
```
