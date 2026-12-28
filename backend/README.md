# ELMS Backend — FastAPI, Motor (MongoDB), Mathematical Engine & Simulator

The **ELMS Backend** is the single source of truth for the Smart Emergency Lane Management System. All GPS smoothing, 30-second trajectory prediction, 7m corridor polygon generation, obstruction scoring, minimum-intervention decisions, alert deduplication, WebSocket routing, deterministic traffic simulation, and research metrics run here.

## Directory Structure

```text
backend/
├── app/
│   ├── main.py                  # FastAPI entrypoint, lifespan, CORS, /health
│   ├── config.py                # Authoritative mathematical constants & env settings
│   ├── models.py                # Pydantic v2 schemas & WebSocket event envelopes
│   ├── database.py              # Motor async MongoDB + 2dsphere index initialization
│   ├── engine.py                # EMA GPS filter, 7m corridor, scoring & decision engine
│   ├── simulator.py             # Deterministic 4-vehicle + AMB001 traffic simulator
│   ├── metrics.py               # Cycle telemetry, CSV exporter, P95/P99 & alert reduction
│   ├── notification_service.py  # WebSocket dispatcher + TODO: FIREBASE_FCM_HOOK
│   ├── websocket_manager.py     # Targeted driver & emergency dashboard WS routing
│   ├── services/                # Business logic orchestration
│   ├── routes/                  # FastAPI REST & WS routers
│   └── utils/                   # Geodesic math, ENU projection, UTC time, validators
├── tests/                       # Pytest unit & integration tests
├── exports/                     # Auto-generated CSV research datasets
├── logs/                        # Runtime logs
├── .env.example
└── requirements.txt
```

## Setup & Startup

```bash
cd backend
python -m pip install -r requirements.txt
cp .env.example .env
uvicorn app.main:app --host 0.0.0.0 --port 8000
```

> Ensure MongoDB is running at `MONGODB_URI` (default `mongodb://localhost:27017`). `ENABLE_FCM` defaults to `false` so no Firebase credentials are required initially.

## Mathematical Model Summary

- **Effective speed:** $v_{\text{eff}} = \max(\text{speed\_kmh} / 3.6, 12.0)$
- **Effective heading:** Circular weighted mean $0.7 \cdot \text{heading} + 0.3 \cdot \text{bearing\_to\_dest}$ when $\text{speed} > 5\text{ km/h}$ and destination exists.
- **Corridor:** $D_p = \min(v_{\text{eff}} \cdot 30, d_{\text{dest}})$, 6 evenly spaced waypoints, 7m ($3.5\text{m}$ half-width) metric ENU polygon via Shapely.
- **Obstruction score:** $S_{\text{obs}} = \text{round}(0.35 S_p + 0.45 S_o + 0.20 S_{\text{ETA}}, 2)$
- **Corridor containment assumption:** Active obstruction intervention (`Rule 2`) applies when $S_{\text{obs}} \ge 35$, $d \le 250\text{m}$, and the vehicle lies inside the 7m corridor ($\text{lateral\_offset} \le 3.5\text{m}$). Vehicles in the $3.5\text{m}–6.5\text{m}$ adjacent zone within $200\text{m}$ receive `STAY_IN_LANE` (`Rule 3`) to preserve minimum intervention.

## Running Tests

```bash
cd backend
python -m pytest -v
```
