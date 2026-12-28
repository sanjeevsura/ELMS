"""
Core ELMS Mathematical Corridor Prediction, Obstruction Scoring, and
Minimum-Intervention Decision Engine.

All thresholds and weights are imported from `app.config`.
"""

from __future__ import annotations

import time
from dataclasses import dataclass
from datetime import timedelta
from typing import Dict, List, Optional, Sequence, Tuple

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
    S_TH,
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
    angular_difference_deg,
    build_corridor_polygon_geojson,
    circular_weighted_mean_deg,
    destination_point,
    haversine_distance_m,
    initial_bearing_deg,
    project_point_onto_path,
)
from app.utils.time_utils import utc_iso, utc_now
from app.utils.validators import is_unrealistic_gps_jump, normalize_heading, validate_coordinates, validate_speed


@dataclass
class GpsFilterState:
    raw_lat: float
    raw_lon: float
    smoothed_lat: float
    smoothed_lon: float
    last_ts_epoch: float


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


class GpsEmaFilter:
    """Per-entity Exponential Moving Average (EMA) filter for noisy GPS coordinates."""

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

    def update(
        self,
        entity_id: str,
        raw_lat: float,
        raw_lon: float,
        timestamp_epoch: Optional[float] = None,
        bypass_jump_check: bool = False,
    ) -> Tuple[float, float]:
        """Validate coordinates, reject implausible jumps, and return smoothed (lat, lon)."""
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
            raise ValueError(
                f"Rejected unrealistic GPS jump for entity '{entity_id}' "
                f"exceeding {self.max_jump_speed_kmh} km/h."
            )

        smoothed_lat = self.alpha * raw_lat + (1.0 - self.alpha) * prev.smoothed_lat
        smoothed_lon = self.alpha * raw_lon + (1.0 - self.alpha) * prev.smoothed_lon
        self._states[entity_id] = GpsFilterState(
            raw_lat=raw_lat,
            raw_lon=raw_lon,
            smoothed_lat=smoothed_lat,
            smoothed_lon=smoothed_lon,
            last_ts_epoch=max(now_epoch, prev.last_ts_epoch),
        )
        return smoothed_lat, smoothed_lon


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
    ) -> CorridorPrediction:
        """Predict 30s trajectory, 6 waypoints, and closed 7m GeoJSON corridor polygon."""
        validate_coordinates(raw_lat, raw_lon)
        norm_heading = normalize_heading(heading)
        validated_speed = validate_speed(speed_kmh)

        if use_ema:
            s_lat, s_lon = self.gps_filter.update(
                emergency_id,
                raw_lat,
                raw_lon,
                bypass_jump_check=bypass_jump_check,
            )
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

        polygon_dict = build_corridor_polygon_geojson(path_points, half_width_m=HALF_WIDTH)

        return CorridorPrediction(
            emergency_id=emergency_id,
            emergency_type=emergency_type,
            raw_location=LatLonPoint(latitude=raw_lat, longitude=raw_lon),
            smoothed_location=LatLonPoint(latitude=s_lat, longitude=s_lon),
            effective_speed_mps=round(v_eff, 3),
            speed_kmh=round(validated_speed, 2),
            raw_heading=round(norm_heading, 2),
            effective_heading=round(h_eff, 2),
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
            ComponentScores(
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
    ) -> Tuple[List[VehicleEvaluation], float]:
        """
        Evaluate all surrounding vehicles against the predicted corridor.

        Returns:
            (list of VehicleEvaluation, calc_time_ms)
        """
        t_start = time.perf_counter()
        emg_lat = corridor.smoothed_location.latitude
        emg_lon = corridor.smoothed_location.longitude
        h_eff = corridor.effective_heading
        v_eff = corridor.effective_speed_mps

        path_points: List[Tuple[float, float]] = [(emg_lat, emg_lon)] + [
            (wp.latitude, wp.longitude) for wp in corridor.waypoints
        ]

        # Precompute geometry for every vehicle so adjacent-lane safety checks have full spatial context
        precomputed = []
        for veh in vehicles:
            validate_coordinates(veh.latitude, veh.longitude)
            v_heading = normalize_heading(veh.heading)
            dist_m = haversine_distance_m(emg_lat, emg_lon, veh.latitude, veh.longitude)
            long_m, signed_lat_m, abs_lat_m = project_point_onto_path(
                veh.latitude,
                veh.longitude,
                path_points,
                fallback_heading_deg=h_eff,
            )
            heading_diff = angular_difference_deg(v_heading, h_eff)
            eta_sec = max(0.0, dist_m / v_eff)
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

            # Filter 1: Outside 500m scoring radius
            if dist_m > D_SCORE:
                scores = ComponentScores(proximity_score=0.0, spatial_score=0.0, eta_score=0.0)
                s_obs = 0.0
                action = ActionType.NO_ALERT
                safety_status = SafetyStatus.OUT_OF_RANGE
                reason = f"Vehicle distance ({dist_m:.1f}m) exceeds {D_SCORE:.0f}m scoring radius."

            # Filter 2: Opposite direction (> 135 deg)
            elif heading_diff > OPPOSITE_HEADING_DEG:
                scores = ComponentScores(proximity_score=0.0, spatial_score=0.0, eta_score=0.0)
                s_obs = 0.0
                action = ActionType.NO_ALERT
                safety_status = SafetyStatus.OPPOSITE_DIRECTION
                reason = (
                    f"Opposite heading filtered (diff={heading_diff:.1f} deg > "
                    f"{OPPOSITE_HEADING_DEG:.0f} deg)."
                )

            # Vehicles behind the projected path origin are not obstructions ahead.
            # Clear previous guidance after the emergency vehicle has passed them.
            elif long_m < 0.0:
                scores = ComponentScores(proximity_score=0.0, spatial_score=0.0, eta_score=0.0)
                s_obs = 0.0
                action = ActionType.NO_ALERT
                safety_status = SafetyStatus.CLEAR
                reason = "Vehicle is behind the predicted corridor origin; no forward obstruction advisory."

            # A prediction ending at the destination is finite. Do not
            # direct a vehicle to change lanes beyond its endpoint.
            elif corridor.prediction_distance_m <= 1.0 or long_m > corridor.prediction_distance_m + 1.0:
                scores = ComponentScores(proximity_score=0.0, spatial_score=0.0, eta_score=0.0)
                s_obs = 0.0
                if dist_m <= D_GEN:
                    action = ActionType.GENERAL_WARNING
                    safety_status = SafetyStatus.BEYOND_PREDICTION
                    reason = "Nearby emergency vehicle; outside the finite predicted path. Check surroundings."
                else:
                    action = ActionType.NO_ALERT
                    safety_status = SafetyStatus.OUT_OF_RANGE
                    reason = "Outside the predicted path and general warning radius."

            # Filter 3: Privacy fallback (consenting limited-sharing participant within 400m)
            elif not veh.location_sharing and dist_m <= D_GEN:
                scores, s_obs = self.compute_component_scores(dist_m, abs_lat_m, eta_sec)
                action = ActionType.GENERAL_WARNING
                safety_status = SafetyStatus.PRIVACY_FALLBACK
                reason = (
                    f"Limited-sharing participant within {D_GEN:.0f}m ({dist_m:.1f}m); "
                    "issuing non-specific GENERAL_WARNING."
                )

            elif not veh.location_sharing:
                scores = ComponentScores(proximity_score=0.0, spatial_score=0.0, eta_score=0.0)
                s_obs = 0.0
                action = ActionType.NO_ALERT
                safety_status = SafetyStatus.OUT_OF_RANGE
                reason = f"Limited-sharing participant and distance ({dist_m:.1f}m) > {D_GEN:.0f}m."

            else:
                # Full scoring within 500m
                scores, s_obs = self.compute_component_scores(dist_m, abs_lat_m, eta_sec)

                # Decision Rule 2: Critical / Relevant Obstruction
                # A vehicle obstructs the emergency corridor when S_obs >= S_TH,
                # distance <= D_REL (250m), AND it lies inside the 7m corridor
                # (lateral_offset_m <= HALF_WIDTH = 3.5m). Vehicles in the 3.5m-6.5m
                # adjacent zone receive S_o = 30 for scoring telemetry but fall
                # through to minimum-intervention STAY_IN_LANE (Rule 3).
                if s_obs >= S_TH and dist_m <= D_REL and abs_lat_m <= HALF_WIDTH:
                    safety_status = (
                        SafetyStatus.CRITICAL_PROXIMITY
                        if (eta_sec < ETA_CRITICAL_SEC or dist_m < CRITICAL_DISTANCE_M)
                        else SafetyStatus.OBSTRUCTING
                    )

                    # Evaluate adjacent lateral space availability using neighboring participating vehicles
                    left_blocked, right_blocked = self._check_adjacent_space(
                        target_item=item,
                        all_items=precomputed,
                    )
                    safer_side = self._select_safer_side(
                        signed_lat_m=signed_lat_m,
                        left_blocked=left_blocked,
                        right_blocked=right_blocked,
                    )

                    if eta_sec < ETA_CRITICAL_SEC or dist_m < CRITICAL_DISTANCE_M:
                        action = ActionType.SLOW_DOWN_AND_KEEP_CLEAR
                        reason = (
                            f"Critical proximity (ETA={eta_sec:.1f}s < {ETA_CRITICAL_SEC:.0f}s or "
                            f"dist={dist_m:.1f}m < {CRITICAL_DISTANCE_M:.0f}m); slow down and keep clear."
                        )
                    elif safer_side == "LEFT":
                        action = ActionType.MOVE_LEFT_WHEN_SAFE
                        reason = (
                            f"Obstruction S_obs={s_obs:.1f} >= {S_TH:.0f} within {dist_m:.1f}m; "
                            "left side appears unoccupied by participating vehicles; move only when safe."
                        )
                    elif safer_side == "RIGHT":
                        action = ActionType.MOVE_RIGHT_WHEN_SAFE
                        reason = (
                            f"Obstruction S_obs={s_obs:.1f} >= {S_TH:.0f} within {dist_m:.1f}m; "
                            "right side appears unoccupied by participating vehicles; move only when safe."
                        )
                    else:
                        action = ActionType.SLOW_DOWN_AND_KEEP_CLEAR
                        reason = (
                            f"Obstruction S_obs={s_obs:.1f} >= {S_TH:.0f} and both adjacent lateral "
                            "spaces appear occupied; slow down and keep clear."
                        )

                # Decision Rule 3: Adjacent passing / non-obstructing inside 200m & 6.5m
                elif dist_m <= D_STAY and abs_lat_m <= ADJ_BOUNDARY:
                    action = ActionType.STAY_IN_LANE
                    safety_status = SafetyStatus.ADJACENT_SAFE
                    reason = (
                        f"Within {D_STAY:.0f}m ({dist_m:.1f}m) and lateral offset {abs_lat_m:.1f}m "
                        f"<= {ADJ_BOUNDARY:.1f}m with S_obs={s_obs:.1f} < {S_TH:.0f}; hold lane."
                    )

                # Decision Rule 4: Default
                else:
                    action = ActionType.NO_ALERT
                    safety_status = SafetyStatus.CLEAR
                    reason = (
                        f"Non-obstructing (dist={dist_m:.1f}m, lateral={abs_lat_m:.1f}m, "
                        f"S_obs={s_obs:.1f}); no directional advisory indicated."
                    )

            action_changed = action != veh.last_dispatched_action
            evaluations.append(
                VehicleEvaluation(
                    vehicle_id=veh.vehicle_id,
                    emergency_id=corridor.emergency_id,
                    latitude=veh.latitude,
                    longitude=veh.longitude,
                    heading=round(normalize_heading(veh.heading), 2),
                    speed_kmh=round(veh.speed_kmh, 2),
                    location_sharing=veh.location_sharing,
                    is_simulated=veh.is_simulated,
                    distance_m=round(dist_m, 2),
                    longitudinal_m=round(long_m, 2),
                    signed_lateral_offset_m=round(signed_lat_m, 2),
                    lateral_offset_m=round(abs_lat_m, 2),
                    heading_diff_deg=round(heading_diff, 2),
                    eta_sec=round(eta_sec, 2),
                    component_scores=scores,
                    obstruction_score=s_obs,
                    assigned_action=action,
                    previous_action=veh.last_dispatched_action,
                    action_changed=action_changed,
                    safety_status=safety_status,
                    safer_side=safer_side,
                    reason=reason,
                    evaluated_at=now_iso,
                )
            )

        calc_time_ms = round((time.perf_counter() - t_start) * 1000.0, 3)
        return evaluations, calc_time_ms

    @staticmethod
    def _check_adjacent_space(
        target_item: dict,
        all_items: list[dict],
    ) -> Tuple[bool, bool]:
        """
        Determine whether left or right adjacent lateral spaces are blocked by
        another participating vehicle within +/- 25m longitudinally.
        """
        target_id = target_item["veh"].vehicle_id
        target_long = target_item["long_m"]
        target_lat = target_item["signed_lat_m"]

        left_blocked = False
        right_blocked = False

        for other in all_items:
            other_veh: VehicleInput = other["veh"]
            if other_veh.vehicle_id == target_id or not other_veh.location_sharing:
                continue
            if abs(other["long_m"] - target_long) > ADJACENT_LONGITUDINAL_CHECK_M:
                continue

            delta_lat = other["signed_lat_m"] - target_lat
            # A vehicle 1.5m to 6.0m to the left blocks a left shift
            if -6.0 <= delta_lat <= -1.5:
                left_blocked = True
            # A vehicle 1.5m to 6.0m to the right blocks a right shift
            if 1.5 <= delta_lat <= 6.0:
                right_blocked = True

        return left_blocked, right_blocked

    @staticmethod
    def _select_safer_side(
        signed_lat_m: float,
        left_blocked: bool,
        right_blocked: bool,
    ) -> Optional[str]:
        """
        Choose minimum-intervention lateral exit direction without crossing the
        corridor centerline unnecessarily or steering into a blocked side.
        """
        if left_blocked and right_blocked:
            return None
        if left_blocked:
            return "RIGHT"
        if right_blocked:
            return "LEFT"

        # Both sides free: pick the side requiring smaller displacement to exit [-3.5, +3.5]
        if signed_lat_m < 0.0:
            return "LEFT"
        return "RIGHT"


engine = CorridorDecisionEngine()
