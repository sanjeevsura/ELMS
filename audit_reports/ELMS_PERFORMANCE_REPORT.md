# ELMS Performance & Research Metrics Audit (`ELMS_PERFORMANCE_REPORT.md`)

**Test Environment (2026-12-28 Live Audit):**
- **Host OS:** Windows (Python 3.14.4, Flutter 3.47.6 / Dart 3.13.5)
- **Database:** Local MongoDB 7.0.15 (`127.0.0.1:27017`, single instance, `elms_database`)
- **Backend Server:** FastAPI 0.139.0 + Uvicorn 0.51.0 (single worker on `0.0.0.0:8000`, `ENABLE_FCM=true` without credentials)
- **Emulator Target:** `Pixel_8` AVD (`sdk_gphone16k_x86_64`, API 37, headless `-no-window`, 4096 MB RAM)
- **Sample Artifacts:** `audit_reports/evidence/live_audit_results.json`, `backend/exports/elms_metrics_SIM-C9D16858.csv`, `backend/exports/elms_metrics_live.csv`

---

## 1. Measured Backend & Algorithmic Latency

### A. 4-Vehicle Deterministic Simulation (`LIVE-08`, 10s run, 11 cycles, MongoDB 7.0.15)
- **Engine Calculation Time (`calc_time_ms`):**
  - Min: `0.212 ms`
  - Mean: `0.312 ms`
  - Median: `0.272 ms`
  - P95: `0.509 ms`
  - P99: `0.620 ms`
  - Max: `0.648 ms`
- **WebSocket Dispatch Latency (`websocket_dispatch_latency_ms`):**
  - Min: `0.296 ms`
  - Mean: `2.848 ms`
  - Median: `0.493 ms`
  - P95: `10.099 ms`
  - P99: `10.271 ms`
  - Max: `10.314 ms`
- **WebSocket PING/PONG RTT (`LIVE-05`, 5 samples over loopback):** `[1.017, 0.561, 0.441, 0.392, 0.388] ms` (mean `0.560 ms`).
- **Health Endpoint HTTP RTT (`LIVE-01`):** `7.63 ms`.

### B. 20-Vehicle Live MongoDB Load Benchmark (`LIVE-09`, 20 vehicles x 20 cycles = 400 evaluations)
- **Engine Calculation Time (`calc_time_ms`):** Mean `4.817 ms`, Max `19.359 ms`.
- **Server Total Processing (`POST /api/emergency/{id}/update`):** Mean `36.585 ms`.
- **End-to-End Client HTTP API RTT:** Mean `66.391 ms`, P95 `112.595 ms`.
- **Live CSV Dataset (`backend/exports/elms_metrics_live.csv`, 460 rows / 33 cycles):**
  - `calc_time_ms` min/mean/max: `0.039 / 4.278 / 19.359 ms`
  - `websocket_dispatch_latency_ms` min/mean/max: `0.145 / 10.465 / 53.454 ms`

### C. Acknowledgement Round-Trip & FCM Latency
- **Alert Acknowledgement RTT (`LIVE-05`, loopback WebSocket -> HTTP POST ack):** `640.377 ms` (includes test script event wait + HTTP round-trip; `GET /api/metrics/summary` aggregates ack latency when recorded).
- **FCM Dispatch Latency (`fcm_dispatch_latency_ms`):** **Unmeasured in production (`NULL`)** due to missing Firebase credentials; verified only with monkeypatched `firebase_admin.messaging.send` in `pytest` (`test_fcm_token_endpoint_and_high_priority_dispatch_metrics`).

---

## 2. Alert Reduction & Deduplication Effectiveness (Research Metrics)

Measured in `LIVE-08` (`SIM-C9D16858`, 11 ticks, 4 deterministic vehicles `V101`–`V104` on `AMB001` corridor):
- **Total Broadcast Baseline Alerts:** `44` (`4` participating vehicles $\times$ `11` evaluation cycles).
- **Total Targeted (Non-`NO_ALERT`) Vehicle-Cycles:** `33` (`V104` opposite heading suppressed all 11 ticks).
- **Per-Cycle Corridor Relevance Reduction:** `25.0%` (`(44 - 33) / 44 * 100`).
- **Action-Change Deduplication Reduction:** `84.09%` (`dispatched_alert_count` only emitted when `assigned_action != previous_action` and `!= NO_ALERT`).

### Critical Methodological Caveats Found in Audit
1. **False Positive Trailing Vehicle Skew (`DEFECT-ALG-01`):** Because `longitudinal_m < 0` is not filtered (`LIVE-06`: `BEHIND1` at `-80 m` got `92.03`), any vehicle following behind the ambulance increases `targeted_alert_count` and degrades precision (`FP` inflation).
2. **Stale Vehicle Accumulation Leak:** During `task-666` (`SIM-C21DB116`), the 20 leftover `LOAD00..LOAD19` documents from `LIVE-09` remained active in `db.vehicles` and were scored during `SIM-C21DB116`, demonstrating missing run/session scoping or stale-vehicle expiry (`last_seen` TTL).
3. **Baseline Definition:** `broadcast_baseline_count` counts all vehicles within the 1000 m `$nearSphere` query window (`metrics.py` / `corridor_service.py`). While fair for local participating vehicles inside 1 km, it assumes 100% app adoption inside that window and does not distinguish vehicles outside road topology bounds.

---

## 3. GPS EMA Stability vs. Kinematic Lag

From `backend/exports/elms_metrics_SIM-C9D16858.csv` (`AMB001`, constant `54 km/h` = `15.0 m/s`, `1 Hz` updates, `alpha = 0.35`):
- **Measured Raw-vs-Smoothed Position Lag (m) over Cycles 1–10:**
  `[9.761, 16.106, 20.230, 22.910, 24.653, 25.785, 26.521, 27.000, 27.311, 27.511]`
- **Diagnostic Conclusion:** Position-only EMA without velocity compensation converges to $\frac{1-\alpha}{\alpha} v \Delta t \approx 27.86\text{ m}$ trailing offset behind true `AMB001` coordinates at `54 km/h`.

---

## 4. Resource Usage, APK Sizes & Client Runtime Telemetry

| Target | Metric | Measured Value | Condition / Notes |
|---|---|---|---|
| `uvicorn` (`backend`) | Process Working Set RSS | `20.64 MB` | Idle + post-load live server (`PID 17780`) |
| `mongod` (`7.0.15`) | Process Working Set RSS | `33.87 MB` | `elms_database` live indexes loaded (`PID 25256`) |
| `emergency_app` | Debug APK Size | `157,932,013 B` (`150.62 MB`) | Built 2026-12-28 (`flutter build apk --debug`) |
| `driver_app` | Debug APK Size | `163,463,124 B` (`155.89 MB`) | Built 2026-12-28 (`flutter build apk --debug`) |
| `emergency_app` | Emulator Runtime RAM | `223,778 KB` PSS (`336,720 KB` RSS) | `Pixel_8` API 37 debug build (`dumpsys meminfo`) |
| `driver_app` | Emulator Runtime RAM | `156,842 KB` PSS (`272,468 KB` RSS) | `Pixel_8` API 37 debug build (`dumpsys meminfo`) |
| Emulator Cold Activity Start | `am start -W` `WaitTime` | `35,211 ms` (EMG) / `39,066 ms` (DRV) | Degraded by Android SystemUI ANR under `-no-window` software rendering |
| Network Reconnect Time | Measured recovery RTT | Not yet benchmarked on device | Configured in Dart clients (`2s`–`5s` timer); unverified live after ANR |
| `N >= 50` Scale / Concurrent Load | Throughput ceiling | Not benchmarked (`N <= 20` tested) | Extrapolation intentionally omitted |
