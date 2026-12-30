# ELMS Offline Architecture & Resilience Verification Report

## Verified Offline & Degraded Capabilities
1. **Bundled Regional Facilities Dataset (`backend/app/data/facilities_in.json` & `emergency_app/assets/facilities_in.json`)**:
   - Works 100% offline in both backend API (`/api/facilities/*`) and Flutter `FacilityRepository` (`getNearbyOffline`).
   - Verified `21` curated municipal/regional Indian Hospitals, Fire Stations, and Police Stations with `capabilitiesVerified == false`, `bedAvailabilityKnown == false`, source metadata, and timestamp.
2. **Driver Offline Sync Queue & Exponential Backoff (`driver_app/lib/services/offline_sync_queue.dart`)**:
   - Queues failed acknowledgements, consent updates, and latest location updates locally in `SharedPreferences` (`elms_driver_offline_sync_queue`), deduplicating idempotent records by `(kind, id)`.
   - Flushes automatically on WebSocket reconnect or connectivity recovery using exponential backoff (`2s -> 4s -> 8s -> 16s -> 30s`).
3. **Geodesic Fallback & Degraded Routing State (`backend/app/routing.py`, `backend/app/engine.py`)**:
   - When OSRM is disabled or unreachable, `RoadRoutingService` sets `road_matched=false`, `routing_confidence="DEGRADED_GEODESIC"`, and `CorridorDecisionEngine` blocks directional `MOVE_LEFT/RIGHT_WHEN_SAFE` claims.
4. **Honest Stale & Disconnected Handling**:
   - `driver_app` switches headline to `"Connection unavailable"` / `"EXPIRED"` when WebSocket drops or advisory expires (`expires_at`), never showing a false reassuring clear state.
   - `elms_web/sw.js` caches the offline PWA shell (`/web/*`), while `elms_web/app.js` discloses that live alerts require active server connectivity.
5. **Automated Test Evidence**: `OfflineSyncQueue` test PASS (`driver_app`); `FacilityRepository` offline load test PASS (`emergency_app`); `/health/ready` `503` outage test PASS (`backend`).
