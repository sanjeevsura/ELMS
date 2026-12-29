"""Centralized configuration and immutable mathematical constants for ELMS."""

from functools import lru_cache
from typing import List, Literal

from pydantic import Field, SecretStr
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
HEADING_WEIGHT_GYRO: float = 0.7
HEADING_WEIGHT_DEST: float = 0.3
HEADING_BLEND_MIN_SPEED_KMH: float = 5.0

# Obstruction scoring weights
WEIGHT_PROXIMITY: float = 0.35
WEIGHT_SPATIAL: float = 0.45
WEIGHT_ETA: float = 0.20

# Decision thresholds
CRITICAL_DISTANCE_M: float = 35.0
ADJACENT_LONGITUDINAL_CHECK_M: float = 25.0


class Settings(BaseSettings):
    """Environment-driven application configuration."""

    model_config = SettingsConfigDict(
        env_file=".env",
        env_file_encoding="utf-8",
        extra="ignore",
    )

    APP_NAME: str = "ELMS Backend"
    APP_VERSION: str = "1.0.0"
    SCHEMA_VERSION: str = "1.0"
    HOST: str = "0.0.0.0"
    PORT: int = 8000

    # Development compatibility preserves the existing local ID-only demo.
    # A staging or production configuration must explicitly enable authentication.
    APP_ENV: Literal["development", "staging", "production"] = "development"
    AUTH_REQUIRED: bool = False
    AUTH_CREDENTIAL_HASHES: SecretStr = SecretStr("{}")
    AUTH_EMERGENCY_TYPES: str = "{}"

    MONGODB_URI: str = "mongodb://localhost:27017"
    DATABASE_NAME: str = "elms_database"

    ENABLE_FCM: bool = False
    FIREBASE_CREDENTIALS_PATH: str = "firebase-service-account.json"

    GPS_EMA_ALPHA: float = 0.35
    GPS_MAX_JUMP_SPEED_KMH: float = 300.0
    GPS_MAX_TELEMETRY_AGE_SEC: float = Field(default=15.0, gt=0)
    GPS_MAX_FUTURE_SKEW_SEC: float = Field(default=5.0, ge=0)
    SIMULATION_INTERVAL: float = 1.0
    SIMULATION_SEED: int = 42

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
