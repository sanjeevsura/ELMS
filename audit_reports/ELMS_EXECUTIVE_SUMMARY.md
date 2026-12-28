# ELMS Executive Audit Summary (`ELMS_EXECUTIVE_SUMMARY.md`)

**Date:** 2026-12-28  
**Project Condition:** **Functional Research Prototype with Verified Backend Core, Unverified Live Mobile Runtime, and Critical Pre-Publication / Security Blockers.**  
**Overall Strictly Verified Completion:** **`39.02%` (`16 / 41` features `VERIFIED WORKING`)** — with `11` partially implemented, `5` implemented but unverified, `2` mocked/simulated (FCM), `3` broken, and `4` missing.

---

## What Works Today (Verified by Live Tests)
1. **MongoDB 7.0.15 + Geospatial Schema:** All 6 collections and 16 indexes (including `2dsphere`) initialized cleanly; `GET /health` responds in `7.63 ms`.
2. **Core Corridor & Scoring Engine (Ahead Traffic):** Exact mathematical constants, 6-waypoint prediction, valid 7 m Shapely corridor polygon, circular heading averaging, and `0.35/0.45/0.20` obstruction score operate at **`0.312 ms` mean (`0.509 ms` P95)** for 4 vehicles and **`4.817 ms` mean** for 20 vehicles on live MongoDB.
3. **Targeted WebSocket Routing & Simulator:** `/ws/driver/{vehicle_id}` sends targeted alerts strictly to affected drivers (`LIVE-05`), `PING/PONG` averages `< 1 ms`, `default_4_vehicle` deterministic simulation produces reproducible `SIM-*.csv` exports (`25.0%` per-cycle suppression, `84.09%` deduplicated alert reduction), and all `12` `pytest` cases pass (`3.73 s`).
4. **Flutter Static Builds & Layouts:** Both `emergency_app` (`5/5` widget tests, `0` analyzer issues, fresh `150.62 MB` debug APK) and `driver_app` (`3/3` widget tests, `0` analyzer issues, fresh `155.89 MB` debug APK) compile cleanly.

## Critical Failures & Blockers Discovered Live
1. **Trailing-Vehicle Algorithmic Bug (`LIVE-06` FAIL / `ELMS-001`):** `engine.py` calculates `longitudinal_m` (`< 0` behind emergency) but **never filters negative longitudinal offsets**. Live test vehicle `BEHIND1` (`80 m` behind `AMB001`) scored **`92.03`** and received **`MOVE_RIGHT_WHEN_SAFE`**.
2. **Concurrent Emergency State Wipe (`LIVE-07` FAIL / `ELMS-002`):** Starting or stopping any mission runs `db.vehicles.update_many({}, ...)` on a global scalar `last_dispatched_action`. Stopping `AMB001` wiped active `FIRE001` alert state from `MOVE_RIGHT_WHEN_SAFE` to `NO_ALERT`.
3. **GPS EMA Kinematic Lag (`SIM-C9D16858`):** Position-only EMA (`alpha = 0.35`) exhibits **`27.51 m`** steady-state trailing lag behind true `AMB001` position at `54 km/h`.
4. **Zero Security Controls (`SEC-01`, `SEC-02`, `SEC-03`):** Zero authentication/RBAC, zero rate limiting, plaintext HTTP/WS, `CORS_ORIGINS=*` + credentials, and `backend/.gitignore` fails to exclude `firebase-service-account.json` (plus no root `.gitignore` or Git repo).
5. **FCM & Interactive Mobile Runtime Blocked (`EMU-BOOT`, `EMU-FCM`):** Missing `firebase-service-account.json` and `google-services.json` leave FCM `MOCK OR SIMULATED` (`fcm_initialized=false`). Headless `Pixel_8` API 37 emulator hit `System UI isn't responding` ANR, blocking live Android GUI, GPS, and TTS/vibration verification today.

---

## Immediate Recommended Next Phase
**Phase A (Critical Fixes Before Research Benchmarks or Git Push):**
1. Fix `long_m < 0` trailing-vehicle filtering in `engine.py` and scope `last_dispatched_action` per `emergency_id`.
2. Add root `.gitignore` (excluding `*service-account*.json`, `google-services.json`, `.env`, `build/`, `exports/*.csv`) and configure clean `MongoDB` timeout handling before initializing Git.
3. Obtain real Android hardware or GPU-enabled emulator verification (plus local Firebase config if testing push) before running final IEEE paper datasets.
