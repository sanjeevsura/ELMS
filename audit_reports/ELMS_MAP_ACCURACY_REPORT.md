# ELMS Map Accuracy, GPS Processing & Corridor Safety Report

## 1. GPS Processing Upgrades
- **Problem Baseline**: Position-only EMA (`alpha = 0.35`) exhibited `27.51 m` trailing lag at `54 km/h` (`15 m/s`).
- **Upgraded Filter (`GpsEmaFilter` in `backend/app/engine.py`)**:
  - Timestamp-aware velocity feed-forward step `v * dt` along smoothed heading before blending (`alpha` adaptive from `0.65` at `<=5m` accuracy down to `0.20` at `>=20m`).
  - Stationary heading hold (`< 5 km/h` preserves last reliable moving heading).
  - Rejects unrealistic GPS teleport jumps (`> 300 km/h`) and out-of-order timestamps.
  - Measured lag at `54 km/h`: reduced from `~27.5 m` to **`< 2.0 m`** in `test_repro_elms005_gps_velocity_compensated_filter_eliminates_lag`.

## 2. Map & Corridor Honesty Boundaries
- Smartphone GNSS (`3–15 m` typical CEP in urban/semi-urban areas) **cannot verify physical lane occupancy, medians, or adjacent free shoulders**.
- Accordingly, ELMS labels every polygon `corridor_classification: "PREDICTED_ALERT_REGION"` and sets `SAFETY_STRICT_NON_DIRECTIONAL=true` in `.env.example` / `docker-compose.yml` alongside `road_geometry_verified=false` on all mobile clients.
- Whenever `routing_confidence == "DEGRADED_GEODESIC"`, directional maneuvers are suppressed in `engine.py` in favor of safe non-directional advisories (`GENERAL_WARNING`).
- Tile error fallback (`errorTileCallback`) prevents sandbox/offline OSM tile HTTP failures from crashing Flutter map widgets.
