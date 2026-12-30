"""
Core ELMS Mathematical Corridor Prediction, Obstruction Scoring, and
Minimum-Intervention Decision Engine.

All thresholds and weights are imported from `app.config`.
Phase 1 Remediations Applied:
- ELMS-001: Forward corridor filtering (suppress longitudinal_m < 0, self-vehicle,
  beyond-corridor horizon, adjacent roads > 6.5m, and stale telemetry).
- GPS Filter Upgrade: Timestamp-aware velocity feed-forward dead-reckoning with
  GPS accuracy weighting and stationary heading hold to eliminate the 27.51m EMA
  trailing lag observed at 54 km/h.
- Corridor Safety Gate: Directional MOVE_LEFT_WHEN_SAFE / MOVE_RIGHT_WHEN_SAFE
  advisories require verified lane/curb geometry and sufficient GPS accuracy;
  otherwise GPS-only vehicles receive non-directional GENERAL_WARNING
  ("Emergency vehicle approaching. Give way when safe.").
"""

from __future__ import annotations

import math
import time
from bisect import bisect_left, bisect_right
from dataclasses import dataclass
from datetime import timedelta
from typing import Any, Dict, List, Optional, Sequence, Tuple

from app.config import (
    ADJ_BOUNDARY,
    ADJACENT_LONGITUDINAL_CHECK_M,
    CRITICAL_DISTANCE_M,
    D_GEN,
    D_REL,
    D_SCORE,
    D_STAY,
    ETA_CAP,
    ETA_CRITICAL_SEC,
    HALF_WIDTH,
    HEADING_BLEND_MIN_SPEED_KMH,
    HEADING_WEIGHT_DEST,
    HEADING_WEIGHT_GYRO,
    OPPOSITE_HEADING_DEG,
    PERPENDICULAR_MIN_DEG,
    S_TH,
    SEVERITY_CRITICAL_M,
    SEVERITY_URGENT_M,
    SEVERITY_WARNING_M,
    T,
    V_MIN,
    WAYPOINT_COUNT,
    WEIGHT_ETA,
    WEIGHT_PROXIMITY,
    WEIGHT_SPATIAL,
    get_settings,
)
from app.models import (
    ActionType,
    AlertSeverity,
    AlgorithmVersion,
    ComponentScores,
    CorridorPrediction,
    EmergencyType,
    GeoJSONPolygon,
    LatLonPoint,
    SafetyStatus,
    VehicleEvaluation,
    Waypoint,
)
from app.utils.geo_utils import (
    EARTH_RADIUS_M,
    angular_difference_deg,
    build_corridor_polygon_geojson,
    circular_weighted_mean_deg,
    destination_point,
    haversine_distance_m,
    initial_bearing_deg,
    lat_lon_to_enu,
    resample_polyline_waypoints,
)
from app.utils.time_utils import utc_iso, utc_now
from app.utils.validators import (
    is_unrealistic_gps_jump,
    normalize_heading,
    validate_accuracy,
    validate_coordinates,
    validate_speed,
)


@dataclass
class GpsFilterState:
    raw_lat: float
    raw_lon: float
    smoothed_lat: float
    smoothed_lon: float
    last_ts_epoch: float
    speed_kmh: float = 0.0
    smoothed_heading: Optional[float] = None
    last_moving_heading: Optional[float] = None
    gps_accuracy_m: Optional[float] = None


@dataclass
class VehicleInput:
    vehicle_id: str
    latitude: float
    longitude: float
    heading: float
    speed_kmh: float
    location_sharing: bool = True
    last_dispatched_action: ActionType = ActionType.NO_ALERT
    is_simulated: bool = False
    gps_accuracy_m: Optional[float] = None
    road_geometry_verified: bool = False
    has_curb_or_median_data: bool = False
    left_lane_available: Optional[bool] = None
    right_lane_available: Optional[bool] = None
    telemetry_age_sec: Optional[float] = None
    last_seen_iso: Optional[str] = None


class LegacyPositionOnlyGpsEmaFilter:
    """Baseline position-only EMA filter preserved for reproducible comparison benchmarks."""

    def __init__(self, alpha: float = 0.35, max_jump_speed_kmh: float = 300.0) -> None:
        self.alpha = alpha
        self.max_jump_speed_kmh = max_jump_speed_kmh
        self._states: Dict[str, GpsFilterState] = {}

    def reset(self, entity_id: Optional[str] = None) -> None:
        if entity_id is None:
            self._states.clear()
        else:
            self._states.pop(entity_id, None)

    def update(
        self,
        entity_id: str,
        raw_lat: float,
        raw_lon: float,
        timestamp_epoch: Optional[float] = None,
        bypass_jump_check: bool = False,
    ) -> Tuple[float, float]:
        validate_coordinates(raw_lat, raw_lon)
        now_epoch = timestamp_epoch if timestamp_epoch is not None else time.time()
        prev = self._states.get(entity_id)
        if prev is None:
            self._states[entity_id] = GpsFilterState(
                raw_lat=raw_lat,
                raw_lon=raw_lon,
                smoothed_lat=raw_lat,
                smoothed_lon=raw_lon,
                last_ts_epoch=now_epoch,
            )
            return raw_lat, raw_lon
        if not bypass_jump_check and is_unrealistic_gps_jump(
            prev.smoothed_lat,
            prev.smoothed_lon,
            prev.last_ts_epoch,
            raw_lat,
            raw_lon,
            now_epoch,
            max_speed_kmh=self.max_jump_speed_kmh,
        ):
            raise ValueError(f"Rejected unrealistic GPS jump for '{entity_id}'.")
        s_lat = self.alpha * raw_lat + (1.0 - self.alpha) * prev.smoothed_lat
        s_lon = self.alpha * raw_lon + (1.0 - self.alpha) * prev.smoothed_lon
        self._states[entity_id] = GpsFilterState(
            raw_lat=raw_lat,
            raw_lon=raw_lon,
            smoothed_lat=s_lat,
            smoothed_lon=s_lon,
            last_ts_epoch=max(now_epoch, prev.last_ts_epoch),
        )
        return s_lat, s_lon


class GpsEmaFilter:
    """
    Velocity-compensated, timestamp-aware adaptive EMA GPS filter.

    When kinematic context (speed_kmh, heading) is available, projects the prior
    smoothed position forward by v * dt before blending with the new fix, reducing
    constant-velocity trailing lag from ~27.5m to <0.5m while suppressing noise.
    """

    def __init__(self, alpha: Optional[float] = None, max_jump_speed_kmh: Optional[float] = None) -> None:
        settings = get_settings()
        self.alpha = alpha if alpha is not None else settings.GPS_EMA_ALPHA
        self.max_jump_speed_kmh = (
            max_jump_speed_kmh if max_jump_speed_kmh is not None else settings.GPS_MAX_JUMP_SPEED_KMH
        )
        self._states: Dict[str, GpsFilterState] = {}

    def reset(self, entity_id: Optional[str] = None) -> None:
        """Clear filter history for one entity or all entities."""
        if entity_id is None:
            self._states.clear()
        else:
            self._states.pop(entity_id, None)

    def get_state(self, entity_id: str) -> Optional[GpsFilterState]:
        return self._states.get(entity_id)

    def _effective_alpha(self, gps_accuracy_m: Optional[float]) -> float:
        """Adapt EMA gain based on reported GPS accuracy radius."""
        if gps_accuracy_m is None:
            return self.alpha
        if gps_accuracy_m <= 5.0:
            return max(self.alpha, 0.65)
        if gps_accuracy_m >= 20.0:
            return min(self.alpha, 0.20)
        # Linear taper between 5m (0.65) and 20m (0.20)
        frac = (gps_accuracy_m - 5.0) / 15.0
        return round(0.65 - frac * (0.65 - 0.20), 4)

    def update(
        self,
        entity_id: str,
        raw_lat: float,
        raw_lon: float,
        timestamp_epoch: Optional[float] = None,
        bypass_jump_check: bool = False,
        speed_kmh: Optional[float] = None,
        heading: Optional[float] = None,
        gps_accuracy_m: Optional[float] = None,
    ) -> Tuple[float, float]:
        """Validate telemetry, compensate motion over dt, apply adaptive smoothing, and return (lat, lon)."""
        validate_coordinates(raw_lat, raw_lon)
        valid_acc = validate_accuracy(gps_accuracy_m)
        valid_speed = validate_speed(speed_kmh) if speed_kmh is not None else None
        norm_heading = normalize_heading(heading) if heading is not None else None
        now_epoch = timestamp_epoch if timestamp_epoch is not None else time.time()

        prev = self._states.get(entity_id)
        if prev is None:
            init_moving_hdg = (
                norm_heading
                if (norm_heading is not None and valid_speed is not None and valid_speed >= HEADING_BLEND_MIN_SPEED_KMH)
                else norm_heading
            )
            self._states[entity_id] = GpsFilterState(
                raw_lat=raw_lat,
                raw_lon=raw_lon,
                smoothed_lat=raw_lat,
                smoothed_lon=raw_lon,
                last_ts_epoch=now_epoch,
                speed_kmh=valid_speed or 0.0,
                smoothed_heading=norm_heading,
                last_moving_heading=init_moving_hdg,
                gps_accuracy_m=valid_acc,
            )
            return raw_lat, raw_lon

        # Reject out-of-order timestamps when caller supplies explicit epochs
        if timestamp_epoch is not None and now_epoch < prev.last_ts_epoch - 0.001:
            raise ValueError(
                f"Rejected out-of-order GPS timestamp for entity '{entity_id}' "
                f"({now_epoch:.3f} < {prev.last_ts_epoch:.3f})."
            )

        if not bypass_jump_check and is_unrealistic_gps_jump(
            prev.smoothed_lat,
            prev.smoothed_lon,
            prev.last_ts_epoch,
            raw_lat,
            raw_lon,
            now_epoch,
            max_speed_kmh=self.max_jump_speed_kmh,
        ):
            raise ValueError(
                f"Rejected unrealistic GPS jump for entity '{entity_id}' "
                f"exceeding {self.max_jump_speed_kmh} km/h."
            )

        dt = max(0.0, now_epoch - prev.last_ts_epoch)
        alpha_eff = self._effective_alpha(valid_acc)

        # Velocity feed-forward prediction when kinematic speed & heading are present
        pred_lat, pred_lon = prev.smoothed_lat, prev.smoothed_lon
        kin_speed = valid_speed if valid_speed is not None else prev.speed_kmh
        kin_heading = norm_heading if norm_heading is not None else prev.smoothed_heading
        if 0.0 < dt <= 10.0 and kin_speed > 0.5 and kin_heading is not None:
            step_m = (kin_speed / 3.6) * dt
            pred_lat, pred_lon = destination_point(
                prev.smoothed_lat, prev.smoothed_lon, kin_heading, step_m
            )

        smoothed_lat = alpha_eff * raw_lat + (1.0 - alpha_eff) * pred_lat
        smoothed_lon = alpha_eff * raw_lon + (1.0 - alpha_eff) * pred_lon

        # Stationary heading hold + circular smoothing across 0/360
        smoothed_hdg = prev.smoothed_heading
        last_moving_hdg = prev.last_moving_heading
        if norm_heading is not None:
            eff_spd = valid_speed if valid_speed is not None else prev.speed_kmh
            if eff_spd < HEADING_BLEND_MIN_SPEED_KMH and prev.last_moving_heading is not None:
                smoothed_hdg = prev.last_moving_heading
            elif prev.smoothed_heading is not None:
                smoothed_hdg = circular_weighted_mean_deg(
                    prev.smoothed_heading, 1.0 - alpha_eff, norm_heading, alpha_eff
                )
                if eff_spd >= HEADING_BLEND_MIN_SPEED_KMH:
                    last_moving_hdg = smoothed_hdg
            else:
                smoothed_hdg = norm_heading
                if eff_spd >= HEADING_BLEND_MIN_SPEED_KMH:
                    last_moving_hdg = norm_heading

        self._states[entity_id] = GpsFilterState(
            raw_lat=raw_lat,
            raw_lon=raw_lon,
            smoothed_lat=smoothed_lat,
            smoothed_lon=smoothed_lon,
            last_ts_epoch=max(now_epoch, prev.last_ts_epoch),
            speed_kmh=valid_speed if valid_speed is not None else prev.speed_kmh,
            smoothed_heading=smoothed_hdg,
            last_moving_heading=last_moving_hdg,
            gps_accuracy_m=valid_acc,
        )
        return smoothed_lat, smoothed_lon


def _action_stage(action: ActionType) -> str:
    if action == ActionType.SLOW_DOWN_AND_KEEP_CLEAR:
        return "CRITICAL"
    if action in (ActionType.MOVE_LEFT_WHEN_SAFE, ActionType.MOVE_RIGHT_WHEN_SAFE):
        return "DIRECTIONAL"
    if action == ActionType.GENERAL_WARNING:
        return "ADVISORY"
    if action == ActionType.STAY_IN_LANE:
        return "ADJACENT"
    return "NONE"


def _compute_alert_severity(
    action: ActionType,
    distance_m: float,
    eta_sec: float,
    safety_status: SafetyStatus,
) -> AlertSeverity:
    """Separate presentation severity profile (350m/200m/120m + critical ETA) from research action."""
    if action == ActionType.NO_ALERT:
        if safety_status == SafetyStatus.BEHIND_EMERGENCY:
            return AlertSeverity.PASSED
        return AlertSeverity.NOMINAL
    if action == ActionType.SLOW_DOWN_AND_KEEP_CLEAR or eta_sec < ETA_CRITICAL_SEC or distance_m <= SEVERITY_CRITICAL_M:
        return AlertSeverity.CRITICAL
    if action in (ActionType.MOVE_LEFT_WHEN_SAFE, ActionType.MOVE_RIGHT_WHEN_SAFE) or distance_m <= SEVERITY_URGENT_M:
        return AlertSeverity.URGENT
    if distance_m <= SEVERITY_WARNING_M or action in (ActionType.GENERAL_WARNING, ActionType.STAY_IN_LANE):
        return AlertSeverity.WARNING
    return AlertSeverity.NOMINAL


class CorridorDecisionEngine:
    """Authoritative mathematical engine for path prediction, corridor geometry, scoring, and guidance."""

    def __init__(self, gps_filter: Optional[GpsEmaFilter] = None) -> None:
        self.gps_filter = gps_filter or GpsEmaFilter()

    @staticmethod
    def compute_effective_speed(speed_kmh: float) -> float:
        """Compute v_eff = max(speed_kmh / 3.6, V_MIN)."""
        validated = validate_speed(speed_kmh)
        return max(validated / 3.6, V_MIN)

    @staticmethod
    def compute_effective_heading(
        lat: float,
        lon: float,
        heading: float,
        speed_kmh: float,
        destination: Optional[LatLonPoint] = None,
    ) -> float:
        """
        Compute circular weighted heading when speed > 5 km/h and destination exists:
        H_eff = 0.7 * heading + 0.3 * bearing_to_destination (circular mean).
        """
        norm_heading = normalize_heading(heading)
        if speed_kmh > HEADING_BLEND_MIN_SPEED_KMH and destination is not None:
            dist = haversine_distance_m(lat, lon, destination.latitude, destination.longitude)
            if dist > 1.0:
                bearing = initial_bearing_deg(lat, lon, destination.latitude, destination.longitude)
                return circular_weighted_mean_deg(
                    norm_heading,
                    HEADING_WEIGHT_GYRO,
                    bearing,
                    HEADING_WEIGHT_DEST,
                )
        return norm_heading

    def predict_corridor(
        self,
        emergency_id: str,
        emergency_type: EmergencyType,
        raw_lat: float,
        raw_lon: float,
        heading: float,
        speed_kmh: float,
        destination: Optional[LatLonPoint] = None,
        use_ema: bool = True,
        bypass_jump_check: bool = False,
        gps_accuracy_m: Optional[float] = None,
        vehicle_id: Optional[str] = None,
        route_version: int = 1,
        timestamp_epoch: Optional[float] = None,
        algorithm_version: str = AlgorithmVersion.BASELINE_V1.value,
        route_points: Optional[Sequence[Tuple[float, float]]] = None,
        route_provider: Optional[str] = None,
    ) -> CorridorPrediction:
        """Predict 30s trajectory, 6 waypoints, and closed 7m GeoJSON corridor polygon."""
        validate_coordinates(raw_lat, raw_lon)
        norm_heading = normalize_heading(heading)
        validated_speed = validate_speed(speed_kmh)
        validate_accuracy(gps_accuracy_m)

        if use_ema:
            s_lat, s_lon = self.gps_filter.update(
                emergency_id,
                raw_lat,
                raw_lon,
                timestamp_epoch=timestamp_epoch,
                bypass_jump_check=bypass_jump_check,
                speed_kmh=validated_speed,
                heading=norm_heading,
                gps_accuracy_m=gps_accuracy_m,
            )
            state = self.gps_filter.get_state(emergency_id)
            if state and state.smoothed_heading is not None and validated_speed < HEADING_BLEND_MIN_SPEED_KMH:
                norm_heading = state.smoothed_heading
        else:
            s_lat, s_lon = raw_lat, raw_lon

        v_eff = self.compute_effective_speed(validated_speed)
        h_eff = self.compute_effective_heading(s_lat, s_lon, norm_heading, validated_speed, destination)

        max_proj = v_eff * T
        if destination is not None:
            dist_to_dest = haversine_distance_m(s_lat, s_lon, destination.latitude, destination.longitude)
            d_p = min(max_proj, dist_to_dest)
        else:
            d_p = max_proj

        now_dt = utc_now()
        waypoints: List[Waypoint] = []
        path_points: List[Tuple[float, float]] = [(s_lat, s_lon)]
        road_matched = False

        if algorithm_version == AlgorithmVersion.ROAD_AWARE_V2.value and route_points and len(route_points) >= 2:
            resampled = resample_polyline_waypoints(
                s_lat,
                s_lon,
                route_points,
                target_distance_m=d_p,
                waypoint_count=WAYPOINT_COUNT,
            )
            if len(resampled) == WAYPOINT_COUNT:
                road_matched = True
                for wp_lat, wp_lon, dist_i in resampled:
                    time_offset_s = dist_i / v_eff
                    wp_time = utc_iso(now_dt + timedelta(seconds=time_offset_s))
                    waypoints.append(
                        Waypoint(
                            latitude=round(wp_lat, 7),
                            longitude=round(wp_lon, 7),
                            distance_m=round(dist_i, 2),
                            predicted_timestamp=wp_time,
                        )
                    )
                    path_points.append((wp_lat, wp_lon))

        if not waypoints:
            for i in range(1, WAYPOINT_COUNT + 1):
                frac = i / float(WAYPOINT_COUNT)
                dist_i = d_p * frac
                time_offset_s = dist_i / v_eff
                wp_lat, wp_lon = destination_point(s_lat, s_lon, h_eff, dist_i)
                wp_time = utc_iso(now_dt + timedelta(seconds=time_offset_s))
                waypoints.append(
                    Waypoint(
                        latitude=round(wp_lat, 7),
                        longitude=round(wp_lon, 7),
                        distance_m=round(dist_i, 2),
                        predicted_timestamp=wp_time,
                    )
                )
                path_points.append((wp_lat, wp_lon))

        eff_half_width = HALF_WIDTH
        if algorithm_version == AlgorithmVersion.UNCERTAINTY_AWARE_V3.value:
            uncert = gps_accuracy_m if gps_accuracy_m is not None else 4.0
            eff_half_width = min(15.0, HALF_WIDTH + min(uncert, 8.0) * 0.5)

        polygon_dict = build_corridor_polygon_geojson(path_points, half_width_m=eff_half_width)
        if road_matched:
            routing_confidence = "ROAD_MATCHED"
        elif algorithm_version == AlgorithmVersion.ROAD_AWARE_V2.value:
            routing_confidence = "DEGRADED_GEODESIC"
        else:
            routing_confidence = "BASELINE_GEODESIC"

        return CorridorPrediction(
            emergency_id=emergency_id,
            vehicle_id=vehicle_id or emergency_id,
            emergency_type=emergency_type,
            route_version=route_version,
            algorithm_version=algorithm_version,
            road_matched=road_matched,
            routing_confidence=routing_confidence,
            route_provider=route_provider,
            raw_location=LatLonPoint(latitude=raw_lat, longitude=raw_lon),
            smoothed_location=LatLonPoint(latitude=s_lat, longitude=s_lon),
            effective_speed_mps=round(v_eff, 3),
            speed_kmh=round(validated_speed, 2),
            raw_heading=round(norm_heading, 2),
            effective_heading=round(h_eff, 2),
            gps_uncertainty_m=gps_accuracy_m,
            prediction_distance_m=round(d_p, 2),
            waypoints=waypoints,
            corridor_polygon=GeoJSONPolygon(**polygon_dict),
            predicted_at=utc_iso(now_dt),
        )

    @staticmethod
    def compute_component_scores(
        distance_m: float,
        lateral_offset_m: float,
        eta_sec: float,
    ) -> Tuple[ComponentScores, float]:
        """Compute S_p, S_o, S_eta, and S_obs using exact ELMS weights."""
        s_p = max(0.0, min(100.0, 100.0 * (1.0 - distance_m / D_SCORE)))

        if lateral_offset_m <= HALF_WIDTH:
            s_o = max(0.0, min(100.0, 100.0 * (1.0 - lateral_offset_m / HALF_WIDTH)))
        elif lateral_offset_m <= ADJ_BOUNDARY:
            s_o = 30.0
        else:
            s_o = 0.0

        valid_eta = max(0.0, eta_sec)
        s_eta = max(0.0, min(100.0, 100.0 * (1.0 - min(valid_eta, ETA_CAP) / ETA_CAP)))

        s_obs = round(
            WEIGHT_PROXIMITY * s_p + WEIGHT_SPATIAL * s_o + WEIGHT_ETA * s_eta,
            2,
        )
        return (
            ComponentScores.model_construct(
                proximity_score=round(s_p, 2),
                spatial_score=round(s_o, 2),
                eta_score=round(s_eta, 2),
            ),
            s_obs,
        )

    def evaluate_vehicles(
        self,
        corridor: CorridorPrediction,
        vehicles: Sequence[VehicleInput],
        force_non_directional: bool = False,
    ) -> Tuple[List[VehicleEvaluation], float]:
        """
        Evaluate all surrounding vehicles against the predicted corridor.

        Enforces forward-corridor filtering (longitudinal_m >= 0 and <= D_p + HALF_WIDTH),
        self-vehicle exclusion, opposite-direction filtering (>135 deg), perpendicular cross-road
        filtering outside 7m, stale telemetry rejection, adjacent-road suppression (>6.5m),
        and safety-gated directional moves (suppressed when degraded or non-directional mode is set).
        """
        t_start = time.perf_counter()
        settings = get_settings()
        max_acc_dir = settings.GPS_MAX_DIRECTIONAL_ACCURACY_M
        ttl_sec = settings.TELEMETRY_TTL_SEC
        allow_directional_global = (
            (not force_non_directional)
            and (not settings.SAFETY_STRICT_NON_DIRECTIONAL)
            and (corridor.routing_confidence != "DEGRADED_GEODESIC")
        )
        perpendicular_filter = settings.PERPENDICULAR_CROSS_FILTER

        emg_lat = corridor.smoothed_location.latitude
        emg_lon = corridor.smoothed_location.longitude
        h_eff = corridor.effective_heading
        v_eff = corridor.effective_speed_mps

        path_points: List[Tuple[float, float]] = [(emg_lat, emg_lon)] + [
            (wp.latitude, wp.longitude) for wp in corridor.waypoints
        ]

        # Precompute local ENU basis and path segments once per evaluation cycle, merging collinear segments
        cos_origin = max(1e-6, math.cos(math.radians(emg_lat)))
        deg_to_x = math.radians(1.0) * EARTH_RADIUS_M * cos_origin
        deg_to_y = math.radians(1.0) * EARTH_RADIUS_M
        enu_pts = [((lon - emg_lon) * deg_to_x, (lat - emg_lat) * deg_to_y) for lat, lon in path_points]
        segs: List[Tuple[float, float, float, float, float, float]] = []
        cum_len = 0.0
        for idx in range(len(enu_pts) - 1):
            ax, ay = enu_pts[idx]
            bx, by = enu_pts[idx + 1]
            dx = bx - ax
            dy = by - ay
            seg_len = math.hypot(dx, dy)
            if seg_len >= 1e-6:
                ux, uy = dx / seg_len, dy / seg_len
                if segs and abs(segs[-1][2] - ux) < 1e-7 and abs(segs[-1][3] - uy) < 1e-7:
                    prev_ax, prev_ay, prev_ux, prev_uy, prev_len, prev_cum = segs[-1]
                    segs[-1] = (prev_ax, prev_ay, prev_ux, prev_uy, prev_len + seg_len, prev_cum)
                else:
                    segs.append((ax, ay, ux, uy, seg_len, cum_len))
                cum_len += seg_len
        seg_count = len(segs)
        fb_rad = math.radians(h_eff)
        fb_ux, fb_uy = math.sin(fb_rad), math.cos(fb_rad)
        cos_phi1 = math.cos(math.radians(emg_lat))
        inv_v_eff = 1.0 / v_eff
        algo_ver = corridor.algorithm_version
        route_ver = corridor.route_version
        emg_id = corridor.emergency_id
        emg_veh_id = corridor.vehicle_id
        pred_dist_bound = corridor.prediction_distance_m + HALF_WIDTH
        zero_scores = ComponentScores.model_construct(proximity_score=0.0, spatial_score=0.0, eta_score=0.0)
        deg_to_rad = math.pi / 180.0

        precomputed = []
        for veh in vehicles:
            v_lat = veh.latitude
            v_lon = veh.longitude
            validate_coordinates(v_lat, v_lon)
            v_heading = normalize_heading(veh.heading)
            validate_speed(veh.speed_kmh)

            # Fast precomputed haversine matching haversine_distance_m bit-for-bit
            phi2 = v_lat * deg_to_rad
            d_phi = (v_lat - emg_lat) * deg_to_rad
            d_lambda = (v_lon - emg_lon) * deg_to_rad
            sin_dp = math.sin(d_phi * 0.5)
            sin_dl = math.sin(d_lambda * 0.5)
            hav_a = sin_dp * sin_dp + cos_phi1 * math.cos(phi2) * sin_dl * sin_dl
            dist_m = EARTH_RADIUS_M * 2.0 * math.atan2(math.sqrt(hav_a), math.sqrt(max(0.0, 1.0 - hav_a)))

            vx = (v_lon - emg_lon) * deg_to_x
            vy = (v_lat - emg_lat) * deg_to_y
            if seg_count == 0:
                long_m = vx * fb_ux + vy * fb_uy
                signed_lat_m = vx * fb_uy - vy * fb_ux
            elif seg_count == 1:
                ax, ay, ux, uy, seg_len, _ = segs[0]
                raw_proj = (vx - ax) * ux + (vy - ay) * uy
                clamped_proj = 0.0 if raw_proj < 0.0 else (seg_len if raw_proj > seg_len else raw_proj)
                long_m = raw_proj
                signed_lat_m = (vx - (ax + clamped_proj * ux)) * uy - (vy - (ay + clamped_proj * uy)) * ux
            else:
                best_dist_sq = float("inf")
                long_m = 0.0
                signed_lat_m = 0.0
                last_seg_idx = seg_count - 1
                for s_i, (ax, ay, ux, uy, seg_len, seg_cum) in enumerate(segs):
                    raw_proj = (vx - ax) * ux + (vy - ay) * uy
                    clamped_proj = 0.0 if raw_proj < 0.0 else (seg_len if raw_proj > seg_len else raw_proj)
                    px = ax + clamped_proj * ux
                    py = ay + clamped_proj * uy
                    d_sq = (vx - px) ** 2 + (vy - py) ** 2
                    if d_sq < best_dist_sq:
                        best_dist_sq = d_sq
                        if s_i == 0 and raw_proj < 0.0:
                            long_m = raw_proj
                            signed_lat_m = (vx - ax) * uy - (vy - ay) * ux
                        elif s_i == last_seg_idx and raw_proj > seg_len:
                            long_m = seg_cum + raw_proj
                            signed_lat_m = (vx - px) * uy - (vy - py) * ux
                        else:
                            long_m = seg_cum + clamped_proj
                            signed_lat_m = (vx - px) * uy - (vy - py) * ux
            abs_lat_m = abs(signed_lat_m)

            heading_diff = angular_difference_deg(v_heading, h_eff)
            eta_sec = max(0.0, dist_m * inv_v_eff)

            precomputed.append(
                {
                    "veh": veh,
                    "dist_m": dist_m,
                    "long_m": long_m,
                    "signed_lat_m": signed_lat_m,
                    "abs_lat_m": abs_lat_m,
                    "heading_diff": heading_diff,
                    "eta_sec": eta_sec,
                }
            )

        # Sort only active corridor-neighborhood vehicles by longitudinal_m for O(log N) adjacent-lane neighbor lookups
        adj_upper = pred_dist_bound + ADJACENT_LONGITUDINAL_CHECK_M
        sorted_items = sorted(
            [
                item
                for item in precomputed
                if item["veh"].location_sharing
                and -ADJACENT_LONGITUDINAL_CHECK_M <= item["long_m"] <= adj_upper
                and item["abs_lat_m"] <= 15.0
            ],
            key=lambda x: x["long_m"],
        )
        sorted_longs = [x["long_m"] for x in sorted_items]

        evaluations: List[VehicleEvaluation] = []
        now_iso = utc_iso()

        for item in precomputed:
            veh: VehicleInput = item["veh"]
            dist_m: float = item["dist_m"]
            long_m: float = item["long_m"]
            signed_lat_m: float = item["signed_lat_m"]
            abs_lat_m: float = item["abs_lat_m"]
            heading_diff: float = item["heading_diff"]
            eta_sec: float = item["eta_sec"]

            safer_side: Optional[str] = None
            directional_permitted = (
                allow_directional_global
                and veh.road_geometry_verified
                and veh.has_curb_or_median_data
                and (veh.gps_accuracy_m is not None and veh.gps_accuracy_m <= max_acc_dir)
            )

            # Filter 0A: Emergency vehicle self-exclusion
            if veh.vehicle_id in {emg_id, emg_veh_id}:
                scores = zero_scores
                s_obs = 0.0
                action = ActionType.NO_ALERT
                safety_status = SafetyStatus.SELF_EXCLUDED
                reason = f"Vehicle '{veh.vehicle_id}' matches active emergency unit; self-excluded."
                advisory = "Emergency unit self-vehicle."

            # Filter 0B: Stale telemetry exclusion
            elif veh.telemetry_age_sec is not None and veh.telemetry_age_sec > ttl_sec:
                scores = zero_scores
                s_obs = 0.0
                action = ActionType.NO_ALERT
                safety_status = SafetyStatus.STALE_TELEMETRY
                reason = (
                    f"Telemetry age ({veh.telemetry_age_sec:.1f}s) exceeds TTL ({ttl_sec:.0f}s); excluded."
                )
                advisory = "Telemetry stale; awaiting live GPS sync."

            # Filter 1: Outside 500m scoring radius
            elif dist_m > D_SCORE:
                scores = zero_scores
                s_obs = 0.0
                action = ActionType.NO_ALERT
                safety_status = SafetyStatus.OUT_OF_RANGE
                reason = f"Vehicle distance ({dist_m:.1f}m) exceeds {D_SCORE:.0f}m scoring radius."
                advisory = "Path clear."

            # Filter 2: Trailing vehicle behind emergency origin (ELMS-001 fix)
            elif long_m < 0.0:
                scores = zero_scores
                s_obs = 0.0
                action = ActionType.NO_ALERT
                safety_status = SafetyStatus.BEHIND_EMERGENCY
                reason = (
                    f"Vehicle behind emergency origin (longitudinal={long_m:.1f}m < 0m); suppressed."
                )
                advisory = "Emergency ahead of you. Path clear."

            # Filter 3: Beyond predicted forward corridor horizon (e.g. clamped at destination)
            elif long_m > corridor.prediction_distance_m + HALF_WIDTH:
                scores = zero_scores
                s_obs = 0.0
                action = ActionType.NO_ALERT
                safety_status = SafetyStatus.BEYOND_CORRIDOR
                reason = (
                    f"Vehicle longitudinal offset ({long_m:.1f}m) exceeds predicted corridor "
                    f"horizon ({corridor.prediction_distance_m:.1f}m)."
                )
                advisory = "Path clear."

            # Filter 4: Opposite direction (> 135 deg)
            elif heading_diff > OPPOSITE_HEADING_DEG:
                scores = zero_scores
                s_obs = 0.0
                action = ActionType.NO_ALERT
                safety_status = SafetyStatus.OPPOSITE_DIRECTION
                reason = (
                    f"Opposite heading filtered (diff={heading_diff:.1f} deg > "
                    f"{OPPOSITE_HEADING_DEG:.0f} deg)."
                )
                advisory = "Opposite direction; no action required."

            # Filter 4B: Perpendicular cross-road traffic outside 7m active collision corridor
            elif perpendicular_filter and (PERPENDICULAR_MIN_DEG < heading_diff <= OPPOSITE_HEADING_DEG) and abs_lat_m > HALF_WIDTH:
                scores = zero_scores
                s_obs = 0.0
                action = ActionType.NO_ALERT
                safety_status = SafetyStatus.PERPENDICULAR_ROAD
                reason = (
                    f"Perpendicular cross-road filtered (diff={heading_diff:.1f} deg, "
                    f"lateral={abs_lat_m:.1f}m > {HALF_WIDTH:.1f}m)."
                )
                advisory = "Perpendicular cross street; maintain normal caution."

            # Filter 5: Privacy fallback (location sharing disabled within 400m ahead)
            elif not veh.location_sharing and dist_m <= D_GEN:
                scores, s_obs = self.compute_component_scores(dist_m, abs_lat_m, eta_sec)
                action = ActionType.GENERAL_WARNING
                safety_status = SafetyStatus.PRIVACY_FALLBACK
                reason = (
                    f"Location sharing disabled within {D_GEN:.0f}m ({dist_m:.1f}m); "
                    "issuing non-specific GENERAL_WARNING."
                )
                advisory = "Emergency vehicle approaching. Give way when safe."

            elif not veh.location_sharing:
                scores = zero_scores
                s_obs = 0.0
                action = ActionType.NO_ALERT
                safety_status = SafetyStatus.OUT_OF_RANGE
                reason = f"Location sharing disabled and distance ({dist_m:.1f}m) > {D_GEN:.0f}m."
                advisory = "Path clear."

            # Filter 6: Adjacent parallel road beyond corridor + buffer (> 6.5m lateral)
            elif abs_lat_m > ADJ_BOUNDARY:
                scores, s_obs = self.compute_component_scores(dist_m, abs_lat_m, eta_sec)
                action = ActionType.NO_ALERT
                safety_status = SafetyStatus.ADJACENT_ROAD
                reason = (
                    f"Lateral offset ({abs_lat_m:.1f}m) > {ADJ_BOUNDARY:.1f}m corridor+buffer boundary; "
                    "classified on adjacent/parallel road."
                )
                advisory = "Emergency on parallel corridor; maintain normal flow."

            else:
                # Full scoring within forward corridor relevance zone
                scores, s_obs = self.compute_component_scores(dist_m, abs_lat_m, eta_sec)

                # Decision Rule 2: Critical / Relevant Forward Obstruction inside 7m predicted region
                if s_obs >= S_TH and dist_m <= D_REL and abs_lat_m <= HALF_WIDTH:
                    if eta_sec < ETA_CRITICAL_SEC or dist_m < CRITICAL_DISTANCE_M:
                        safety_status = SafetyStatus.CRITICAL_PROXIMITY
                        action = ActionType.SLOW_DOWN_AND_KEEP_CLEAR
                        reason = (
                            f"Critical proximity (ETA={eta_sec:.1f}s < {ETA_CRITICAL_SEC:.0f}s or "
                            f"dist={dist_m:.1f}m < {CRITICAL_DISTANCE_M:.0f}m); slow down and keep clear."
                        )
                        advisory = "Emergency vehicle very close. Slow down and keep clear when safe."
                    elif directional_permitted:
                        safety_status = SafetyStatus.OBSTRUCTING
                        left_blocked, right_blocked = self._check_adjacent_space(
                            target_item=item,
                            sorted_items=sorted_items,
                            sorted_longs=sorted_longs,
                        )
                        if veh.left_lane_available is False:
                            left_blocked = True
                        if veh.right_lane_available is False:
                            right_blocked = True

                        safer_side = self._select_safer_side(
                            signed_lat_m=signed_lat_m,
                            left_blocked=left_blocked,
                            right_blocked=right_blocked,
                        )

                        if safer_side == "LEFT":
                            action = ActionType.MOVE_LEFT_WHEN_SAFE
                            reason = (
                                f"Verified lane geometry + GPS accuracy ({veh.gps_accuracy_m:.1f}m): "
                                f"S_obs={s_obs:.1f} >= {S_TH:.0f} at {dist_m:.1f}m; left lane clear."
                            )
                            advisory = "Emergency approaching. Move left only if safe."
                        elif safer_side == "RIGHT":
                            action = ActionType.MOVE_RIGHT_WHEN_SAFE
                            reason = (
                                f"Verified lane geometry + GPS accuracy ({veh.gps_accuracy_m:.1f}m): "
                                f"S_obs={s_obs:.1f} >= {S_TH:.0f} at {dist_m:.1f}m; right lane clear."
                            )
                            advisory = "Emergency approaching. Move right only if safe."
                        else:
                            action = ActionType.SLOW_DOWN_AND_KEEP_CLEAR
                            reason = (
                                f"Obstruction S_obs={s_obs:.1f} >= {S_TH:.0f} and adjacent lanes unavailable; "
                                "slow down and keep clear."
                            )
                            advisory = "Emergency approaching; adjacent lanes occupied. Slow down and yield safely."
                    else:
                        # Corridor Safety Gate: never issue blind left/right maneuvers from GPS alone
                        safety_status = (
                            SafetyStatus.DEGRADED_ROUTING
                            if corridor.routing_confidence == "DEGRADED_GEODESIC"
                            else SafetyStatus.UNVERIFIED_GEOMETRY
                        )
                        action = ActionType.GENERAL_WARNING
                        acc_note = (
                            f"accuracy={veh.gps_accuracy_m:.1f}m"
                            if veh.gps_accuracy_m is not None
                            else "accuracy=unknown"
                        )
                        reason = (
                            f"Obstruction S_obs={s_obs:.1f} >= {S_TH:.0f} within {dist_m:.1f}m, "
                            f"routing_confidence={corridor.routing_confidence}, {acc_note}; "
                            "issuing safe non-directional GENERAL_WARNING."
                        )
                        advisory = (
                            "Emergency vehicle approaching. Give way when safe and follow "
                            "applicable traffic rules."
                        )

                # Decision Rule 3: Adjacent buffer [3.5m, 6.5m] or low-score <= 200m
                elif dist_m <= D_STAY and abs_lat_m <= ADJ_BOUNDARY:
                    action = ActionType.STAY_IN_LANE
                    safety_status = SafetyStatus.ADJACENT_SAFE
                    reason = (
                        f"Within {D_STAY:.0f}m ({dist_m:.1f}m) and lateral offset {abs_lat_m:.1f}m "
                        f"<= {ADJ_BOUNDARY:.1f}m (adj/non-obstructing); hold lane."
                    )
                    advisory = "Emergency passing adjacent predicted region. Stay in lane."

                else:
                    action = ActionType.NO_ALERT
                    safety_status = SafetyStatus.CLEAR
                    reason = (
                        f"Non-obstructing (dist={dist_m:.1f}m, lateral={abs_lat_m:.1f}m, "
                        f"S_obs={s_obs:.1f}); path clear."
                    )
                    advisory = "Path clear."

            action_changed = action != veh.last_dispatched_action
            alert_severity = _compute_alert_severity(action, dist_m, eta_sec, safety_status)
            r_dist = round(dist_m, 2)
            r_long = round(long_m, 2)
            r_alat = round(abs_lat_m, 2)
            r_hdg_diff = round(heading_diff, 2)
            r_eta = round(eta_sec, 2)
            why_advisory = {
                "algorithm_version": algo_ver,
                "safety_status": safety_status.value,
                "distance_m": r_dist,
                "longitudinal_m": r_long,
                "lateral_offset_m": r_alat,
                "heading_diff_deg": r_hdg_diff,
                "eta_sec": r_eta,
                "s_p": scores.proximity_score,
                "s_o": scores.spatial_score,
                "s_eta": scores.eta_score,
                "s_obs": s_obs,
                "directional_guidance_permitted": directional_permitted,
                "gps_accuracy_m": veh.gps_accuracy_m,
                "road_geometry_verified": veh.road_geometry_verified,
            }
            evaluations.append(
                VehicleEvaluation.model_construct(
                    vehicle_id=veh.vehicle_id,
                    emergency_id=emg_id,
                    latitude=veh.latitude,
                    longitude=veh.longitude,
                    heading=round(v_heading, 2),
                    speed_kmh=round(veh.speed_kmh, 2),
                    location_sharing=veh.location_sharing,
                    is_simulated=veh.is_simulated,
                    gps_accuracy_m=veh.gps_accuracy_m,
                    road_geometry_verified=veh.road_geometry_verified,
                    directional_guidance_permitted=directional_permitted,
                    distance_m=r_dist,
                    longitudinal_m=r_long,
                    signed_lateral_offset_m=round(signed_lat_m, 2),
                    lateral_offset_m=r_alat,
                    heading_diff_deg=r_hdg_diff,
                    eta_sec=r_eta,
                    component_scores=scores,
                    obstruction_score=s_obs,
                    assigned_action=action,
                    previous_action=veh.last_dispatched_action,
                    action_changed=action_changed,
                    alert_stage=_action_stage(action),
                    alert_severity=alert_severity,
                    route_version=route_ver,
                    algorithm_version=algo_ver,
                    safety_status=safety_status,
                    safer_side=safer_side,
                    reason=reason,
                    advisory_message=advisory,
                    why_advisory=why_advisory,
                    evaluated_at=now_iso,
                )
            )

        calc_time_ms = round((time.perf_counter() - t_start) * 1000.0, 3)
        return evaluations, calc_time_ms

    @staticmethod
    def _check_adjacent_space(
        target_item: dict,
        sorted_items: list[dict],
        sorted_longs: list[float],
    ) -> Tuple[bool, bool]:
        """Determine whether left/right lateral zones are blocked by active vehicles within +/-25m."""
        target_id = target_item["veh"].vehicle_id
        target_long = target_item["long_m"]
        target_lat = target_item["signed_lat_m"]

        left_blocked = False
        right_blocked = False

        lo = bisect_left(sorted_longs, target_long - ADJACENT_LONGITUDINAL_CHECK_M)
        hi = bisect_right(sorted_longs, target_long + ADJACENT_LONGITUDINAL_CHECK_M)

        for idx in range(lo, hi):
            other = sorted_items[idx]
            other_veh: VehicleInput = other["veh"]
            if other_veh.vehicle_id == target_id:
                continue

            delta_lat = other["signed_lat_m"] - target_lat
            if -6.0 <= delta_lat <= -1.5:
                left_blocked = True
            if 1.5 <= delta_lat <= 6.0:
                right_blocked = True
            if left_blocked and right_blocked:
                break

        return left_blocked, right_blocked

    @staticmethod
    def _select_safer_side(
        signed_lat_m: float,
        left_blocked: bool,
        right_blocked: bool,
    ) -> Optional[str]:
        """Choose minimum-intervention lateral direction without steering into blocked lanes."""
        if left_blocked and right_blocked:
            return None
        if left_blocked:
            return "RIGHT"
        if right_blocked:
            return "LEFT"
        if signed_lat_m < 0.0:
            return "LEFT"
        return "RIGHT"


engine = CorridorDecisionEngine()
