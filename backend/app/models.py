"""Pydantic v2 models and schemas for ELMS REST APIs, database documents, and WebSocket events."""

from __future__ import annotations

from datetime import datetime
from enum import Enum
from typing import Literal, Any, Dict, List, Optional
from uuid import uuid4

from pydantic import BaseModel, Field, field_validator, model_validator

from app.utils.time_utils import utc_iso


class EmergencyType(str, Enum):
    AMBULANCE = "AMBULANCE"
    FIRE = "FIRE"
    POLICE = "POLICE"


class EmergencyStatus(str, Enum):
    ACTIVE = "ACTIVE"
    STOPPED = "STOPPED"


class ActionType(str, Enum):
    NO_ALERT = "NO_ALERT"
    GENERAL_WARNING = "GENERAL_WARNING"
    STAY_IN_LANE = "STAY_IN_LANE"
    MOVE_LEFT_WHEN_SAFE = "MOVE_LEFT_WHEN_SAFE"
    MOVE_RIGHT_WHEN_SAFE = "MOVE_RIGHT_WHEN_SAFE"
    SLOW_DOWN_AND_KEEP_CLEAR = "SLOW_DOWN_AND_KEEP_CLEAR"


class SafetyStatus(str, Enum):
    CLEAR = "CLEAR"
    OPPOSITE_DIRECTION = "OPPOSITE_DIRECTION"
    OUT_OF_RANGE = "OUT_OF_RANGE"
    ADJACENT_SAFE = "ADJACENT_SAFE"
    PRIVACY_FALLBACK = "PRIVACY_FALLBACK"
    CITIZEN_AWARENESS = "CITIZEN_AWARENESS"
    BEYOND_PREDICTION = "BEYOND_PREDICTION"
    OBSTRUCTING = "OBSTRUCTING"
    CRITICAL_PROXIMITY = "CRITICAL_PROXIMITY"


class GeoJSONPoint(BaseModel):
    type: str = "Point"
    coordinates: List[float] = Field(..., min_length=2, max_length=2)

    @field_validator("coordinates")
    @classmethod
    def check_coords(cls, v: List[float]) -> List[float]:
        lon, lat = v[0], v[1]
        if not (-180.0 <= lon <= 180.0 and -90.0 <= lat <= 90.0):
            raise ValueError("GeoJSON Point coordinates [lon, lat] out of bounds.")
        return v


class GeoJSONPolygon(BaseModel):
    type: str = "Polygon"
    coordinates: List[List[List[float]]]


class LatLonPoint(BaseModel):
    latitude: float = Field(..., ge=-90.0, le=90.0)
    longitude: float = Field(..., ge=-180.0, le=180.0)


class Waypoint(BaseModel):
    latitude: float
    longitude: float
    distance_m: float
    predicted_timestamp: str


class ComponentScores(BaseModel):
    proximity_score: float = Field(..., description="S_p (0-100)")
    spatial_score: float = Field(..., description="S_o (0-100)")
    eta_score: float = Field(..., description="S_eta (0-100)")


class VehicleEvaluation(BaseModel):
    vehicle_id: str
    emergency_id: str
    latitude: float
    longitude: float
    heading: float
    speed_kmh: float
    location_sharing: bool
    is_simulated: bool = False

    distance_m: float
    longitudinal_m: float
    signed_lateral_offset_m: float
    lateral_offset_m: float
    heading_diff_deg: float
    eta_sec: float

    component_scores: ComponentScores
    obstruction_score: float

    assigned_action: ActionType
    previous_action: ActionType
    action_changed: bool
    safety_status: SafetyStatus
    safer_side: Optional[str] = None
    reason: str
    evaluated_at: str


class CorridorPrediction(BaseModel):
    emergency_id: str
    emergency_type: EmergencyType
    raw_location: LatLonPoint
    smoothed_location: LatLonPoint
    effective_speed_mps: float
    speed_kmh: float
    raw_heading: float
    effective_heading: float
    prediction_distance_m: float
    waypoints: List[Waypoint]
    corridor_polygon: GeoJSONPolygon
    predicted_at: str


# =============================================================================
# REST Request / Response Schemas
# =============================================================================

class EmergencyStartRequest(BaseModel):
    emergency_id: str = Field(default="AMB001", min_length=1, max_length=64)
    vehicle_id: Optional[str] = Field(default=None, max_length=64)
    emergency_type: EmergencyType = EmergencyType.AMBULANCE
    latitude: float = Field(..., ge=-90.0, le=90.0)
    longitude: float = Field(..., ge=-180.0, le=180.0)
    heading: float = Field(default=0.0, ge=0.0, lt=360.0)
    speed_kmh: float = Field(default=0.0, ge=0.0)
    destination: Optional[LatLonPoint] = None
    destination_lat: Optional[float] = Field(default=None, ge=-90.0, le=90.0)
    destination_lon: Optional[float] = Field(default=None, ge=-180.0, le=180.0)
    is_simulated: bool = False
    client_timestamp: Optional[str] = None

    @model_validator(mode="after")
    def resolve_destination(self) -> "EmergencyStartRequest":
        if self.destination is None and self.destination_lat is not None and self.destination_lon is not None:
            self.destination = LatLonPoint(latitude=self.destination_lat, longitude=self.destination_lon)
        if self.vehicle_id is None:
            self.vehicle_id = self.emergency_id
        return self


class EmergencyStopRequest(BaseModel):
    emergency_id: str = Field(default="AMB001", min_length=1, max_length=64)


class EmergencyUpdateRequest(BaseModel):
    resume_generation: Optional[str] = Field(default=None, pattern=r"^[a-f0-9]{32}$")
    latitude: float = Field(..., ge=-90.0, le=90.0)
    longitude: float = Field(..., ge=-180.0, le=180.0)
    speed_kmh: float = Field(default=0.0, ge=0.0)
    heading: float = Field(default=0.0)
    emergency_type: Optional[EmergencyType] = None
    destination: Optional[LatLonPoint] = None
    destination_lat: Optional[float] = Field(default=None, ge=-90.0, le=90.0)
    destination_lon: Optional[float] = Field(default=None, ge=-180.0, le=180.0)
    client_timestamp: Optional[str] = None
    is_simulated: bool = False

    @field_validator("heading")
    @classmethod
    def wrap_heading(cls, v: float) -> float:
        return float(v % 360.0)

    @model_validator(mode="after")
    def resolve_destination(self) -> "EmergencyUpdateRequest":
        if self.destination is None and self.destination_lat is not None and self.destination_lon is not None:
            self.destination = LatLonPoint(latitude=self.destination_lat, longitude=self.destination_lon)
        return self


class VehicleRegisterRequest(BaseModel):
    vehicle_id: str = Field(..., min_length=1, max_length=64)
    device_token: Optional[str] = None
    fcm_token: Optional[str] = None
    latitude: float = Field(..., ge=-90.0, le=90.0)
    longitude: float = Field(..., ge=-180.0, le=180.0)
    heading: float = Field(default=0.0)
    speed_kmh: float = Field(default=0.0, ge=0.0)
    vehicle_type: str = Field(default="CAR", max_length=32)
    participant_mode: Literal["DRIVER", "CITIZEN"] = "DRIVER"
    client_timestamp: Optional[str] = None
    location_sharing: bool = True
    participation_consent: Optional[bool] = None
    participation_id: Optional[str] = Field(default=None, pattern=r"^[a-f0-9]{32}$")
    is_simulated: bool = False

    @model_validator(mode="after")
    def sync_tokens(self) -> "VehicleRegisterRequest":
        token = self.fcm_token or self.device_token
        self.fcm_token = token
        self.device_token = token
        return self

    @field_validator("heading")
    @classmethod
    def wrap_heading(cls, v: float) -> float:
        return float(v % 360.0)


class VehicleFcmTokenRequest(BaseModel):
    participation_id: Optional[str] = Field(default=None, pattern=r"^[a-f0-9]{32}$")
    fcm_token: Optional[str] = Field(default=None, min_length=1, max_length=4096)
    device_token: Optional[str] = Field(default=None, min_length=1, max_length=4096)

    @model_validator(mode="after")
    def ensure_token(self) -> "VehicleFcmTokenRequest":
        token = (self.fcm_token or self.device_token or "").strip()
        if not token:
            raise ValueError("fcm_token (or device_token) must be a non-empty string.")
        self.fcm_token = token
        self.device_token = token
        return self


class VehicleLocationUpdateRequest(BaseModel):
    latitude: float = Field(..., ge=-90.0, le=90.0)
    longitude: float = Field(..., ge=-180.0, le=180.0)
    heading: float = Field(default=0.0)
    speed_kmh: float = Field(default=0.0, ge=0.0)
    location_sharing: Optional[bool] = None
    participation_id: Optional[str] = Field(default=None, pattern=r"^[a-f0-9]{32}$")
    client_timestamp: Optional[str] = None
    is_simulated: bool = False

    @field_validator("heading")
    @classmethod
    def wrap_heading(cls, v: float) -> float:
        return float(v % 360.0)


class VehicleLeaveRequest(BaseModel):
    participation_id: Optional[str] = Field(default=None, pattern=r"^[a-f0-9]{32}$")


class AlertAcknowledgeRequest(BaseModel):
    alert_id: Optional[str] = None
    emergency_id: Optional[str] = None
    client_acknowledged_at: Optional[str] = None


class SimulationScenarioRequest(BaseModel):
    emergency_id: str = Field(default="AMB001", min_length=1, max_length=64)
    emergency_type: EmergencyType = EmergencyType.AMBULANCE
    scenario_id: str = Field(default="default_4_vehicle", max_length=64)
    auto_drive: bool = True
    seed: Optional[int] = None
    origin_lat: float = Field(default=12.9716, ge=-90.0, le=90.0)
    origin_lon: float = Field(default=77.5946, ge=-180.0, le=180.0)
    heading: float = Field(default=90.0)
    speed_kmh: float = Field(default=54.0, ge=0.0)

    @field_validator("heading")
    @classmethod
    def wrap_heading(cls, v: float) -> float:
        return float(v % 360.0)


class TelemetryTiming(BaseModel):
    request_received_at: str
    calculation_started_at: str
    calculation_completed_at: str
    notification_dispatched_at: Optional[str] = None
    calc_time_ms: float
    total_processing_time_ms: float


class WebSocketTrace(BaseModel):
    server_received_at: str
    engine_completed_at: str
    dispatched_at: str


class WebSocketEnvelope(BaseModel):
    schema_version: str = "1.0"
    event: str
    event_id: str = Field(default_factory=lambda: str(uuid4()))
    timestamp: str = Field(default_factory=utc_iso)
    emergency_id: Optional[str] = None
    vehicle_id: Optional[str] = None
    payload: Dict[str, Any] = Field(default_factory=dict)
    trace: Optional[WebSocketTrace] = None
