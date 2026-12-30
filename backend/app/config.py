"""Centralized configuration and immutable mathematical constants for ELMS."""

from functools import lru_cache
from typing import List

from pydantic_settings import BaseSettings, SettingsConfigDict


# =============================================================================
# Core Mathematical & Corridor Constants (Authoritative - Do Not Modify)
# =============================================================================
T: float = 30.0               # Prediction horizon (seconds)
V_MIN: float = 12.0           # Minimum effective speed (m/s) -> 43.2 km/h
W: float = 7.0                # Corridor total width (metres)
HALF_WIDTH: float = 3.5       # Corridor half-width (metres)
ADJ_BUFFER: float = 3.0       # Adjacent lane buffer outside corridor (metres)
ADJ_BOUNDARY: float = HALF_WIDTH + ADJ_BUFFER  # 6.5 metres

D_SCORE: float = 500.0        # Maximum scoring radius (metres)
D_REL: float = 250.0          # Relevant obstruction intervention distance (metres)
D_STAY: float = 200.0         # Stay-in-lane advisory distance (metres)
D_GEN: float = 400.0          # General warning fallback distance (metres)

S_TH: float = 35.0            # Minimum obstruction score threshold for intervention
ETA_CAP: float = 45.0         # ETA decay cap (seconds)
ETA_CRITICAL_SEC: float = 5.0 # Critical ETA below which slow-down is required

WAYPOINT_COUNT: int = 6       # Six predicted trajectory waypoints
OPPOSITE_HEADING_DEG: float = 135.0
PERPENDICULAR_MIN_DEG: float = 45.0
PERPENDICULAR_MAX_DEG: float = 135.0
HEADING_WEIGHT_GYRO: float = 0.7
HEADING_WEIGHT_DEST: float = 0.3
HEADING_BLEND_MIN_SPEED_KMH: float = 5.0

# Obstruction scoring weights
WEIGHT_PROXIMITY: float = 0.35
WEIGHT_SPATIAL: float = 0.45
WEIGHT_ETA: float = 0.20

# Decision & safety gate thresholds
CRITICAL_DISTANCE_M: float = 35.0
ADJACENT_LONGITUDINAL_CHECK_M: float = 25.0
MAX_DIRECTIONAL_GPS_ACCURACY_M: float = 8.0
DEFAULT_TELEMETRY_TTL_SEC: float = 30.0
MIN_MOVEMENT_CONFIDENCE_KMH: float = 1.5

# Configurable presentation severity profile (does not alter research radii above)
SEVERITY_WARNING_M: float = 350.0
SEVERITY_URGENT_M: float = 200.0
SEVERITY_CRITICAL_M: float = 120.0


class Settings(BaseSettings):
    """Environment-driven application configuration."""

    model_config = SettingsConfigDict(
        env_file=".env",
        env_file_encoding="utf-8",
        extra="ignore",
    )

    APP_NAME: str = "ELMS Backend"
    APP_VERSION: str = "2.0.0"
    SCHEMA_VERSION: str = "2.0"
    HOST: str = "0.0.0.0"
    PORT: int = 8000

    MONGODB_URI: str = "mongodb://localhost:27017"
    DATABASE_NAME: str = "elms_database"
    DB_TIMEOUT_MS: int = 1500
    DB_RECONNECT_COOLDOWN_SEC: float = 5.0
    ALLOW_FALLBACK_GEO_QUERY: bool = False

    ENABLE_FCM: bool = False
    FIREBASE_CREDENTIALS_PATH: str = "firebase-service-account.json"

    GPS_EMA_ALPHA: float = 0.35
    GPS_MAX_JUMP_SPEED_KMH: float = 300.0
    GPS_MAX_DIRECTIONAL_ACCURACY_M: float = MAX_DIRECTIONAL_GPS_ACCURACY_M
    TELEMETRY_TTL_SEC: float = DEFAULT_TELEMETRY_TTL_SEC
    ALERT_EXPIRY_SEC: float = 45.0
    ALERT_COOLDOWN_SEC: float = 5.0
    MISSION_STALE_EXPIRY_SEC: float = 1800.0
    SAFETY_STRICT_NON_DIRECTIONAL: bool = False
    PERPENDICULAR_CROSS_FILTER: bool = True
    ENFORCE_EMERGENCY_UNIT_REGISTRY: bool = False
    SIMULATION_INTERVAL: float = 1.0
    SIMULATION_SEED: int = 42

    # Experimental Road-Aware Routing (disabled by default in operational baseline)
    ENABLE_ROAD_ROUTING: bool = False
    OSRM_BASE_URL: str = "https://router.project-osrm.org"
    ROUTE_DEVIATION_THRESHOLD_M: float = 35.0
    FACILITIES_DATA_PATH: str = "app/data/facilities_in.json"

    AUTH_SECRET_KEY: str = "elms-dev-ephemeral-secret-override-in-env"
    AUTH_TOKEN_TTL_SEC: int = 86400
    AUTH_REQUIRED: bool = False
    RATE_LIMIT_PER_MIN: int = 600

    CORS_ORIGINS: str = "*"
    LOG_LEVEL: str = "INFO"
    EXPORT_DIR: str = "exports"
    LOG_DIR: str = "logs"

    @property
    def cors_origins_list(self) -> List[str]:
        if self.CORS_ORIGINS.strip() == "*":
            return ["*"]
        return [origin.strip() for origin in self.CORS_ORIGINS.split(",") if origin.strip()]


@lru_cache
def get_settings() -> Settings:
    """Return cached application settings."""
    return Settings()
