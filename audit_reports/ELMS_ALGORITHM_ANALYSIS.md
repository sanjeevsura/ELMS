# ELMS Mathematical Engine & Algorithm Audit (`ELMS_ALGORITHM_ANALYSIS.md`)

**Audit Scope:** `backend/app/config.py`, `backend/app/engine.py`, `backend/app/utils/geo_utils.py`, `backend/app/utils/validators.py`, `backend/app/services/corridor_service.py`  
**Verification Evidence:** Unit tests (`backend/tests/test_engine.py`, 6/6 passed), live server probes (`LIVE-06`, `LIVE-07`, `LIVE-08`, `LIVE-09` on MongoDB 7.0.15 + FastAPI).

---

## 1. Specified vs. Implemented Constants (`backend/app/config.py`)

| Symbol | Master Spec | Implemented (`config.py`) | Status |
|---|---|---|---|
| `T` (Prediction horizon) | `30` s | `30.0` (`L42`) | Exact match |
| `V_MIN` (Minimum effective speed) | `12.0` m/s | `12.0` (`L43`) | Exact match |
| `W` / `HALF_WIDTH` | `7` m / `3.5` m | `7.0` / `3.5` (`L44–L45`) | Exact match |
| `ADJ_BUFFER` / `ADJ_BOUNDARY` | `3.0` m / `6.5` m | `3.0` / `6.5` (`L46–L47`) | Exact match |
| `D_SCORE` / `D_REL` / `D_STAY` / `D_GEN` | `500` / `250` / `200` / `400` m | `500.0` / `250.0` / `200.0` / `400.0` (`L48–L51`) | Exact match |
| `S_TH` (Obstruction threshold) | `35` | `35.0` (`L52`) | Exact match |
| `ETA_CAP` / `ETA_CRITICAL_SEC` | `45` s / `5` s | `45.0` / `5.0` (`L53–L54`) | Exact match |
| `WAYPOINT_COUNT` | `6` | `6` (`L55`) | Exact match |
| `OPPOSITE_HEADING_DEG` | `135°` | `135.0` (`L56`) | Exact match |
| Weights (`S_p`, `S_o`, `S_eta`) | `0.35`, `0.45`, `0.20` | `0.35`, `0.45`, `0.20` (`L57–L59`) | Exact match |
| Extra thresholds (`CRITICAL_DISTANCE_M`, `ADJACENT_LONGITUDINAL_CHECK_M`, `MAX_GPS_JUMP_SPEED_MPS`, `MIN_HEADING_SPEED_KMH`) | Not fixed in spec | `35.0` m, `25.0` m, `120.0` m/s, `5.0` km/h | Implemented extensions |

---

## 2. Module-by-Module Technical Examination

### 2.1 GPS Validation & Exponential Moving Average (`GpsEmaFilter`)
- **Validation (`validators.py`):** Rejects `NaN`/`Inf`, latitude outside `[-90, 90]`, longitude outside `[-180, 180]`, speed `< 0`, heading outside `[0, 360]`, and `vehicle_id` not matching `^[A-Za-z0-9_-]{2,32}$` (`422` / `400`).
- **GPS Jump Rejection (`engine.py:86-98`):** Rejects updates whose implied speed exceeds `MAX_GPS_JUMP_SPEED_MPS = 120.0` m/s (`432 km/h`) over elapsed `dt >= 0.05` s (`ValueError` -> HTTP `400`). Verified live in `LIVE-03`.
- **Smoothing (`engine.py:101-125`):**
  - Position uses EMA with `alpha = 0.35`: $\mathbf{p}_t = \alpha \mathbf{p}_{\text{raw},t} + (1 - \alpha)\mathbf{p}_{t-1}$.
  - Heading uses circular EMA (`circular_weighted_mean`) across the `0°/360°` boundary (verified in `test_circular_heading_wraparound`).
  - Chronological out-of-order updates (`timestamp < prev.timestamp`) are rejected (`ValueError`) rather than corrupting state.
- **Identified Gaps:**
  1. Filter state (`_states`) is process-local RAM—lost on backend restart or multi-worker deployment.
  2. When GPS speed drops `< 5 km/h` (stationary/slow emergency unit), `H_eff` uses raw sensor heading without enforcing heading retention from prior motion, exposing low-speed stationary GPS jitter.
  3. **Measured Kinematic Trailing Lag Bias (Empirical Proof):** Pure position-only EMA ($\alpha = 0.35$) without velocity feed-forward introduces steady-state lag $\frac{1-\alpha}{\alpha} v \Delta t$. In live 1 Hz simulation `SIM-C9D16858` ($v = 15\text{ m/s}$ / $54\text{ km/h}$), measured raw-vs-smoothed displacement on `AMB001` grew monotonically from `9.761 m` (cycle 1) to `27.511 m` (cycle 10), approaching the theoretical `27.86 m` limit. At `81 km/h`, positional lag would reach `~41.8 m`, shifting the corridor origin ~28–42 m behind actual vehicle position.

### 2.2 Emergency Path Prediction & Corridor Polygon Generation
- **Effective Velocity (`engine.py:249`):** $v_{\text{eff}} = \max(\text{speed\_kmh} / 3.6,\ 12.0)$.
- **Effective Heading (`engine.py:254-262`):** If `destination` exists and `speed_kmh > 5.0`, computes `circular_weighted_mean(heading, 0.7, bearing_to_dest, 0.3)`; else uses `heading`.
- **Projection & Waypoints (`engine.py:264-275`):** $D_p = \min(v_{\text{eff}} \times 30.0,\ \text{dist\_to\_dest})$. Generates `6` equally spaced geodesic waypoints (`D_p * i / 6` for `i = 1..6`) using local-tangent metric projection (`geo_utils.py:destination_point`) rather than treating raw degrees as metres.
- **Corridor Polygon (`engine.py:277-305`, `geo_utils.py:173-218`):**
  - Projects `[origin] + waypoints` into local metric ENU coordinates centered at origin `(lon, lat)` (`cos(lat)` longitude scaling).
  - Buffers `LineString` by `3.5` m (`join_style=2`, mitered) to build a 7 m wide rectangle/corridor, checks `poly.is_valid`, applies `.buffer(0)` repair if invalid, and transforms back to GeoJSON `[lon, lat]` exterior ring.
- **Identified Gaps:**
  1. **Straight-line kinematic assumption:** `project_waypoints` projects along a single constant `H_eff` vector. It has **zero road-network map-matching**—on curved roads or turns/intersections, the corridor shoots off the road geometry in a straight ray.
  2. **Local tangent scaling:** Accuracy degrades slightly only over very long corridors (>50 km); negligible at 30 s (`~360–900 m`), where error is `<0.1%`.

### 2.3 Obstruction Scoring Model (`compute_obstruction_score`)
Evaluated per nearby vehicle within `D_SCORE = 500 m`:
- **Direction Filter (`engine.py:364-373`):** `angular_difference_deg(emergency_heading, veh.heading) > 135°` -> `score = 0.0`, `action = NO_ALERT`, `safety_status = OPPOSITE_DIRECTION`. Verified in `LIVE-06` (`OPP1`).
- **Proximity ($S_p$):** $\text{clamp}(100 \cdot (1 - d / 500),\ 0,\ 100)$.
- **Spatial ($S_o$):** Computed from exact lateral distance `abs_lat_m` to the predicted centerline:
  - `abs_lat_m <= 3.5 m`: $100 \cdot (1 - \text{abs\_lat\_m}/3.5)$
  - `3.5 m < abs_lat_m <= 6.5 m`: `30.0`
  - `> 6.5 m`: `0.0`
- **ETA ($S_{\eta}$):** $\text{ETA} = d / v_{\text{rel}}$ where $v_{\text{rel}} = v_{\text{emg}} - v_{\text{veh}} \cos(\Delta\theta)$.
  - Note: If $v_{\text{rel}} \le 0$ (target vehicle moving away faster than ambulance), ETA falls back to `d / v_emg` (`engine.py:338-341`), preventing divide-by-zero or negative ETA, then capped: $S_{\eta} = \max(0,\ 100 \cdot (1 - \min(\text{ETA}, 45) / 45))$.
- **Composite Score:** $S_{\text{obs}} = \text{round}(0.35 S_p + 0.45 S_o + 0.20 S_{\eta},\ 2)$. Confirmed exact to 2 decimals in `test_obstruction_scoring_exact_formula` and `LIVE-06`.

### 2.4 Minimum-Intervention Decision Hierarchy & Verified Defects

| Tier | Condition in Code (`engine.py:364-456`) | Output Action | Audit Finding |
|---|---|---|---|
| 1 | `heading_diff > 135°` | `NO_ALERT` (`OPPOSITE_DIRECTION`) | Working (`OPP1` in `LIVE-06`) |
| 2 | `not veh.location_sharing and dist_m <= 400.0` | `GENERAL_WARNING` (`PRIVACY_FALLBACK`) | Working (`PRIV1` in `LIVE-06`), **but fires even for trailing vehicles** |
| 3 | `s_obs >= 35.0 and dist_m <= 250.0 and abs_lat_m <= 3.5`: if `eta < 5.0 or dist_m < 35.0 or (left_blocked and right_blocked)` | `SLOW_DOWN_AND_KEEP_CLEAR` | Works when ahead; **fires erroneously for trailing vehicles** |
| 4 | Same as Tier 3 when not blocked: picks safer side (`MOVE_LEFT_WHEN_SAFE` vs `MOVE_RIGHT_WHEN_SAFE`) | `MOVE_LEFT_WHEN_SAFE` / `MOVE_RIGHT_WHEN_SAFE` | Checks adjacent lateral band `[3.5, 9.0] m` within `±25 m` of target `long_m`. Does NOT consider static curbs/walls/medians (map-blind). |
| 5 | `dist_m <= 200.0 and abs_lat_m <= 6.5` (not Tier 3/4) | `STAY_IN_LANE` | Working (`V103` in `LIVE-08`) |
| 6 | Fallback | `NO_ALERT` | Working |

---

## 3. Critical Algorithmic Defects Identified

### DEFECT-ALG-01 (HIGH): Missing Ahead-of-Path Check — Trailing Vehicles Alerted as Obstructions
- **Code Evidence (`backend/app/engine.py:321,355-461`):** Line 321 computes `long_m, signed_lat_m, abs_lat_m = project_point_onto_path(...)`, where `geo_utils.py:161` explicitly defines `longitudinal_m < 0` when a point lies **behind** the corridor origin. However, `evaluate_vehicles` **never tests `long_m < 0`**.
- **Live Verification (`LIVE-06`):** Vehicle `BEHIND1`, positioned **80 m directly behind** `AMB001` (`longitudinal_m = -80.0`, `lateral_offset_m = 0.0`, same heading), received:
  - `obstruction_score = 92.03`
  - `assigned_action = "MOVE_RIGHT_WHEN_SAFE"`
  - `safety_status = "OBSTRUCTING"`
- **Impact:** Any vehicle following closely behind the ambulance triggers false positive obstructing alerts, degrading alert-reduction efficiency and creating driver confusion after the emergency vehicle passes (until distance exceeds `250 m` / `200 m`). Also inflates `obstruction_score` because `project_point_onto_path` computes `abs_lat_m = 0.0` relative to the backward extension of segment `(origin -> waypoint_1)` (`t_clamped = 0` vs orthogonal offset!). Wait—to be exact: `geo_utils.py:157` projects onto infinite segment line for `signed_lat`, so `abs_lat_m` stays small even behind the ambulance!

### DEFECT-ALG-02 (HIGH): Global Non-Scoped Action Deduplication & Cross-Emergency Interference
- **Code Evidence (`backend/app/services/emergency_service.py:84-87, 144-147`):** Starting or stopping any emergency resets `last_dispatched_action = "NO_ALERT"` across **every vehicle in MongoDB** (`db.vehicles.update_many({}, ...)`).
- **Live Verification (`LIVE-07` - FAIL):** Active `FIRE001` had instructed `V_FIRE` with `MOVE_RIGHT_WHEN_SAFE`. Stopping an unrelated `AMB001` mission wiped `V_FIRE`'s `last_dispatched_action` to `NO_ALERT`, causing duplicate notification re-dispatch on the next `FIRE001` cycle and losing per-emergency tracking.

### DEFECT-ALG-03 (MEDIUM): Straight-Line Projection Without Road Topology or Multi-Lane Map Data
- Because ELMS uses pure WGS84 kinematics without OpenStreetMap road-network snapping or lane counts, curved roads generate chord-cutting corridors, and `MOVE_LEFT_WHEN_SAFE` / `MOVE_RIGHT_WHEN_SAFE` checks only whether *participating* vehicles occupy `[3.5 m, 9.0 m]` laterally—it cannot detect non-participating cars, medians, barriers, or shoulders.

### DEFECT-ALG-04 (LOW/MEDIUM): Low-Speed Emergency Heading Instability & Self-Vehicle Risk
- At `< 5 km/h` (stuck in gridlock), `H_eff` stops blending toward `destination` and reverts purely to raw GPS heading, which can oscillate arbitrarily when stationary.
- `corridor_service.py:78-108` does not exclude `emergency.vehicle_id` from `get_nearby_vehicles`; if an emergency device ID were also registered in `vehicles`, it could evaluate itself.

---

## 4. Suitability for Research Publication

- **Technically Sound Core?** **Yes, with one mandatory pre-publication fix (`DEFECT-ALG-01`).** The geodesic tangent-plane math, circular heading wraparound, Shapely corridor buffering, component scoring (`S_p`, `S_o`, `S_eta`), and deterministic simulator architecture cleanly separate engine math from client UI and enable reproducible latency and alert-reduction experiments.
- **Current Research Blocker:** False positives on trailing vehicles (`longitudinal_m < 0`) violate Section 2.7/5 ("ahead-of-path / corridor relevance") and would skew precision/false-positive metrics in peer review. Multi-emergency isolation (`DEFECT-ALG-02`) must also be fixed before claiming multi-agent / multi-emergency support.
- **Novelty vs. Scope Framing:** The work is strongest framed as an **advisory V2N/IoT minimum-intervention corridor allocation architecture** evaluated for algorithmic latency and notification suppression—NOT as verified lane-level control or autonomous pathing.
