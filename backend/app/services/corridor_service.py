"""
Corridor orchestration service:
Runs the authoritative engine, isolates emergency state & simulation namespaces,
resolves concurrent corridor conflicts, deduplicates alerts per (emergency_id, vehicle_id),
and streams telemetry.
"""

from __future__ import annotations

import logging
import time
from datetime import timedelta
from typing import Any, Dict, List, Optional
from uuid import uuid4

from app.config import get_settings
from app.database import db_manager
from app.engine import VehicleInput, engine
from app.metrics import metrics_collector
from app.models import (
    ActionType,
    AlertSeverity,
    DeliveryStatus,
    EmergencyStatus,
    EmergencyType,
    EmergencyUpdateRequest,
    LatLonPoint,
    SafetyStatus,
)
from app.notification_service import NotificationService
from app.services.vehicle_service import vehicle_service
from app.utils.time_utils import elapsed_ms, utc_iso, utc_now
from app.websocket_manager import ws_manager

logger = logging.getLogger(__name__)


class CorridorService:
    """Coordinates real-time corridor calculation, conflict resolution, and targeted alerts."""

    def __init__(self) -> None:
        self.notifier = NotificationService(ws_manager=ws_manager)

    async def process_emergency_update(
        self,
        emergency_id: str,
        req: EmergencyUpdateRequest,
        simulation_run_id: Optional[str] = None,
        scenario_id: Optional[str] = None,
        bypass_jump_check: bool = False,
    ) -> Dict[str, Any]:
        db = db_manager.require_db()
        req_received_perf = time.perf_counter()
        req_received_iso = utc_iso()

        emergency_doc = await db.emergencies.find_one({"emergency_id": emergency_id})
        if not emergency_doc:
            raise KeyError(f"Emergency '{emergency_id}' not found. Start mission first.")
        if emergency_doc.get("status") != EmergencyStatus.ACTIVE.value:
            raise ValueError(f"Emergency '{emergency_id}' is not ACTIVE.")

        emg_type = req.emergency_type or EmergencyType(emergency_doc.get("emergency_type", "AMBULANCE"))
        emg_vehicle_id = emergency_doc.get("vehicle_id") or emergency_id
        route_version = int(emergency_doc.get("route_version", 0)) + 1
        is_sim = bool(req.is_simulated or emergency_doc.get("is_simulated", False) or simulation_run_id)
        eff_sim_run_id = simulation_run_id or req.simulation_run_id or emergency_doc.get("simulation_run_id")

        destination = req.destination
        if destination is None and emergency_doc.get("destination"):
            dest_coords = emergency_doc["destination"].get("coordinates")
            if dest_coords and len(dest_coords) == 2:
                destination = LatLonPoint(latitude=dest_coords[1], longitude=dest_coords[0])

        calc_started_iso = utc_iso()
        corridor = engine.predict_corridor(
            emergency_id=emergency_id,
            vehicle_id=emg_vehicle_id,
            emergency_type=emg_type,
            route_version=route_version,
            raw_lat=req.latitude,
            raw_lon=req.longitude,
            heading=req.heading,
            speed_kmh=req.speed_kmh,
            destination=destination,
            use_ema=True,
            bypass_jump_check=bypass_jump_check or is_sim,
            gps_accuracy_m=req.gps_accuracy_m,
        )

        # Namespace-isolated, non-stale, self-excluded geospatial query
        nearby_docs = await vehicle_service.get_nearby_vehicles(
            latitude=corridor.smoothed_location.latitude,
            longitude=corridor.smoothed_location.longitude,
            radius_m=1000.0,
            limit=300,
            is_simulated=is_sim,
            simulation_run_id=eff_sim_run_id if is_sim else None,
            exclude_vehicle_ids={emergency_id, emg_vehicle_id},
            include_stale=False,
        )

        # Fetch previous alert state strictly scoped to THIS emergency_id (ELMS-002)
        existing_states_docs = await db.vehicle_emergency_states.find(
            {"emergency_id": emergency_id}, {"_id": 0}
        ).to_list(length=1000)
        state_map: Dict[str, Dict[str, Any]] = {s["vehicle_id"]: s for s in existing_states_docs}

        # Read push tokens directly only for dispatch (not exposed in REST responses)
        token_docs = await db.vehicles.find(
            {"vehicle_id": {"$in": [v["vehicle_id"] for v in nearby_docs]}},
            {"_id": 0, "vehicle_id": 1, "fcm_token": 1, "device_token": 1},
        ).to_list(length=300)
        token_map: Dict[str, Optional[str]] = {
            t["vehicle_id"]: (t.get("fcm_token") or t.get("device_token")) for t in token_docs
        }

        vehicle_inputs: List[VehicleInput] = []
        for v in nearby_docs:
            vid = v["vehicle_id"]
            coords = v.get("location", {}).get("coordinates", [0.0, 0.0])
            st = state_map.get(vid, {})
            raw_action = st.get("assigned_action", ActionType.NO_ALERT.value)
            try:
                prev_action = ActionType(raw_action)
            except ValueError:
                prev_action = ActionType.NO_ALERT

            vehicle_inputs.append(
                VehicleInput(
                    vehicle_id=vid,
                    latitude=float(coords[1]),
                    longitude=float(coords[0]),
                    heading=float(v.get("heading", 0.0)),
                    speed_kmh=float(v.get("speed_kmh", 0.0)),
                    location_sharing=bool(v.get("location_sharing", True)),
                    last_dispatched_action=prev_action,
                    is_simulated=bool(v.get("is_simulated", False)),
                    gps_accuracy_m=v.get("gps_accuracy_m"),
                    road_geometry_verified=bool(v.get("road_geometry_verified", False)),
                    has_curb_or_median_data=bool(v.get("has_curb_or_median_data", False)),
                    left_lane_available=v.get("left_lane_available"),
                    right_lane_available=v.get("right_lane_available"),
                    telemetry_age_sec=v.get("telemetry_age_sec"),
                    last_seen_iso=v.get("last_seen"),
                )
            )

        evaluations, calc_time_ms = engine.evaluate_vehicles(corridor, vehicle_inputs)
        calc_completed_iso = utc_iso()

        update_emg: Dict[str, Any] = {
            "emergency_type": emg_type.value,
            "route_version": route_version,
            "location": {
                "type": "Point",
                "coordinates": [corridor.smoothed_location.longitude, corridor.smoothed_location.latitude],
            },
            "raw_location": {
                "type": "Point",
                "coordinates": [corridor.raw_location.longitude, corridor.raw_location.latitude],
            },
            "heading": corridor.effective_heading,
            "raw_heading": corridor.raw_heading,
            "speed_kmh": corridor.speed_kmh,
            "gps_accuracy_m": req.gps_accuracy_m,
            "predicted_path": [wp.model_dump() for wp in corridor.waypoints],
            "corridor_polygon": corridor.corridor_polygon.model_dump(),
            "updated_at": calc_completed_iso,
            "last_calculation_at": calc_completed_iso,
        }
        if destination is not None:
            update_emg["destination"] = {
                "type": "Point",
                "coordinates": [destination.longitude, destination.latitude],
            }
        await db.emergencies.update_one({"emergency_id": emergency_id}, {"$set": update_emg})

        # Fetch other active emergencies to detect corridor overlap and lateral conflicts cleanly
        other_active_emgs = await db.emergencies.find(
            {"status": EmergencyStatus.ACTIVE.value, "emergency_id": {"$ne": emergency_id}},
            {"_id": 0, "emergency_id": 1, "corridor_polygon": 1},
        ).to_list(length=50)
        active_other_ids = {e["emergency_id"] for e in other_active_emgs}
        overlapping_emergencies: List[str] = []
        try:
            from shapely.geometry import Polygon as ShapelyPolygon

            cur_coords = (corridor.corridor_polygon.coordinates or [[]])[0]
            if len(cur_coords) >= 4:
                cur_poly = ShapelyPolygon(cur_coords)
                for other_emg in other_active_emgs:
                    other_ring = ((other_emg.get("corridor_polygon") or {}).get("coordinates") or [[]])[0]
                    if len(other_ring) >= 4 and cur_poly.intersects(ShapelyPolygon(other_ring)):
                        overlapping_emergencies.append(other_emg["emergency_id"])
        except Exception:
            overlapping_emergencies = []

        cooldown_sec = get_settings().ALERT_COOLDOWN_SEC
        now_epoch = time.time()

        ws_dispatch_start = time.perf_counter()
        dispatched_alerts: List[Dict[str, Any]] = []
        fcm_latencies_ms: List[float] = []

        for ev in evaluations:
            prev_st = state_map.get(ev.vehicle_id, {})
            existing_ack = bool(prev_st.get("acknowledged", False))
            existing_ack_at = prev_st.get("acknowledged_at")
            alert_id: Optional[str] = prev_st.get("last_alert_id")

            eff_action = ev.assigned_action
            eff_safety = ev.safety_status
            eff_advisory = ev.advisory_message
            eff_reason = ev.reason

            # Multi-emergency lateral conflict check: never issue contradictory MOVE_LEFT vs MOVE_RIGHT
            if active_other_ids and eff_action in (
                ActionType.MOVE_LEFT_WHEN_SAFE,
                ActionType.MOVE_RIGHT_WHEN_SAFE,
            ):
                other_states = await db.vehicle_emergency_states.find(
                    {
                        "vehicle_id": ev.vehicle_id,
                        "emergency_id": {"$in": list(active_other_ids)},
                    },
                    {"_id": 0},
                ).to_list(length=10)
                opposite_move = (
                    ActionType.MOVE_RIGHT_WHEN_SAFE.value
                    if eff_action == ActionType.MOVE_LEFT_WHEN_SAFE
                    else ActionType.MOVE_LEFT_WHEN_SAFE.value
                )
                if any(o.get("assigned_action") == opposite_move for o in other_states):
                    eff_action = ActionType.GENERAL_WARNING
                    eff_safety = SafetyStatus.CONFLICTING_CORRIDORS
                    eff_advisory = "Multiple emergency corridors approaching. Slow down and yield when safe."
                    eff_reason = (
                        f"Resolved directional conflict with concurrent emergency against {ev.assigned_action.value}; "
                        "downgraded to safe non-directional GENERAL_WARNING."
                    )
                    ev.assigned_action = eff_action
                    ev.safety_status = eff_safety
                    ev.advisory_message = eff_advisory
                    ev.reason = eff_reason
                    ev.action_changed = eff_action != ev.previous_action

            # Cooldown guard: prevent rapid oscillation between non-critical states within ALERT_COOLDOWN_SEC
            # Never delay escalation to CRITICAL (SLOW_DOWN_AND_KEEP_CLEAR) or clearance to NO_ALERT
            if (
                not is_sim
                and cooldown_sec > 0.0
                and ev.action_changed
                and eff_action not in (ActionType.SLOW_DOWN_AND_KEEP_CLEAR, ActionType.NO_ALERT)
                and ev.previous_action != ActionType.NO_ALERT
                and prev_st.get("dispatched_epoch") is not None
                and (now_epoch - float(prev_st["dispatched_epoch"])) < cooldown_sec
            ):
                eff_action = ev.previous_action
                ev.assigned_action = eff_action
                ev.action_changed = False

            if ev.action_changed:
                dispatched_dt = utc_now()
                dispatched_at = utc_iso(dispatched_dt)
                expires_at = utc_iso(dispatched_dt + timedelta(seconds=get_settings().ALERT_EXPIRY_SEC))
                existing_ack = False
                existing_ack_at = None
                if eff_action != ActionType.NO_ALERT:
                    alert_id = f"ALT-{uuid4().hex[:12].upper()}"
                    alert_doc = {
                        "alert_id": alert_id,
                        "emergency_id": emergency_id,
                        "vehicle_id": ev.vehicle_id,
                        "assigned_action": eff_action.value,
                        "previous_action": ev.previous_action.value,
                        "alert_stage": ev.alert_stage,
                        "alert_severity": ev.alert_severity.value,
                        "route_version": route_version,
                        "algorithm_version": ev.algorithm_version,
                        "reason": eff_reason,
                        "advisory_message": eff_advisory,
                        "why_advisory": ev.why_advisory,
                        "obstruction_score": ev.obstruction_score,
                        "distance_m": ev.distance_m,
                        "lateral_offset_m": ev.lateral_offset_m,
                        "eta_seconds": ev.eta_sec,
                        "safety_status": eff_safety.value,
                        "delivery_status": DeliveryStatus.CREATED.value,
                        "acknowledged": False,
                        "is_simulated": ev.is_simulated,
                        "simulation_run_id": eff_sim_run_id if is_sim else None,
                        "created_at": dispatched_at,
                        "dispatched_at": dispatched_at,
                        "expires_at": expires_at,
                        "acknowledged_at": None,
                    }
                    await db.alerts.insert_one(alert_doc)
                else:
                    alert_id = None

                targeted_event = ws_manager.build_event(
                    event="TARGETED_ALERT",
                    emergency_id=emergency_id,
                    vehicle_id=ev.vehicle_id,
                    server_received_at=req_received_iso,
                    engine_completed_at=calc_completed_iso,
                    payload={
                        "alert_id": alert_id,
                        "emergency_type": emg_type.value,
                        "route_version": route_version,
                        "algorithm_version": ev.algorithm_version,
                        "action": eff_action.value,
                        "previous_action": ev.previous_action.value,
                        "alert_stage": ev.alert_stage,
                        "alert_severity": ev.alert_severity.value,
                        "expires_at": expires_at,
                        "action_changed": True,
                        "obstruction_score": ev.obstruction_score,
                        "component_scores": ev.component_scores.model_dump(),
                        "distance_m": ev.distance_m,
                        "lateral_offset_m": ev.lateral_offset_m,
                        "signed_lateral_offset_m": ev.signed_lateral_offset_m,
                        "eta_seconds": ev.eta_sec,
                        "safety_status": eff_safety.value,
                        "safer_side": ev.safer_side,
                        "reason": eff_reason,
                        "advisory_message": eff_advisory,
                        "why_advisory": ev.why_advisory,
                        "gps_accuracy_m": ev.gps_accuracy_m,
                        "directional_guidance_permitted": ev.directional_guidance_permitted,
                        "is_simulated": ev.is_simulated,
                        "vehicle_location": {"latitude": ev.latitude, "longitude": ev.longitude},
                        "vehicle_speed_kmh": ev.speed_kmh,
                        "vehicle_heading": ev.heading,
                        "emergency_location": corridor.smoothed_location.model_dump(),
                        "emergency_heading": corridor.effective_heading,
                        "corridor_polygon": corridor.corridor_polygon.model_dump(),
                        "predicted_path": [wp.model_dump() for wp in corridor.waypoints],
                    },
                )
                delivery = await self.notifier.send_notification(
                    vehicle_id=ev.vehicle_id,
                    payload=targeted_event,
                    device_token=token_map.get(ev.vehicle_id),
                )
                if alert_id:
                    provider_status = (
                        DeliveryStatus.PROVIDER_ACCEPTED.value
                        if delivery.get("fcm_sent")
                        else (DeliveryStatus.SUBMITTED_TO_PROVIDER.value if delivery.get("ws_sent") else DeliveryStatus.QUEUED.value)
                    )
                    await db.alerts.update_one(
                        {"alert_id": alert_id},
                        {"$set": {"delivery_status": provider_status, "event_id": targeted_event["event_id"]}},
                    )
                    await db.notification_receipts.update_one(
                        {"alert_id": alert_id},
                        {
                            "$set": {
                                "alert_id": alert_id,
                                "event_id": targeted_event["event_id"],
                                "emergency_id": emergency_id,
                                "vehicle_id": ev.vehicle_id,
                                "status": provider_status,
                                "ws_sent": bool(delivery.get("ws_sent")),
                                "fcm_provider_accepted": bool(delivery.get("fcm_sent")),
                                "fcm_dispatch_latency_ms": delivery.get("fcm_dispatch_latency_ms"),
                                "device_receipt_confirmed": False,
                                "displayed": False,
                                "acknowledged": False,
                                "created_at": dispatched_at,
                                "updated_at": dispatched_at,
                            }
                        },
                        upsert=True,
                    )
                if delivery.get("fcm_dispatch_latency_ms") is not None:
                    fcm_latencies_ms.append(float(delivery["fcm_dispatch_latency_ms"]))
                if delivery["success"]:
                    await db.vehicle_emergency_states.update_one(
                        {"emergency_id": emergency_id, "vehicle_id": ev.vehicle_id},
                        {
                            "$set": {
                                "emergency_id": emergency_id,
                                "vehicle_id": ev.vehicle_id,
                                "assigned_action": eff_action.value,
                                "safety_status": eff_safety.value,
                                "alert_stage": ev.alert_stage,
                                "alert_severity": ev.alert_severity.value,
                                "route_version": route_version,
                                "obstruction_score": ev.obstruction_score,
                                "eta_sec": ev.eta_sec,
                                "distance_m": ev.distance_m,
                                "advisory_message": eff_advisory,
                                "reason": eff_reason,
                                "why_advisory": ev.why_advisory,
                                "last_alert_id": alert_id,
                                "expires_at": expires_at,
                                "acknowledged": existing_ack,
                                "acknowledged_at": existing_ack_at,
                                "is_simulated": is_sim,
                                "simulation_run_id": eff_sim_run_id if is_sim else None,
                                "timestamp": dispatched_at,
                                "dispatched_epoch": now_epoch,
                                "updated_at": dispatched_at,
                            }
                        },
                        upsert=True,
                    )
                if alert_id:
                    dispatched_alerts.append(
                        {
                            "alert_id": alert_id,
                            "vehicle_id": ev.vehicle_id,
                            "action": eff_action.value,
                            "delivery": delivery,
                        }
                    )
            else:
                # Update state route_version/score silently and sync foreground telemetry
                await db.vehicle_emergency_states.update_one(
                    {"emergency_id": emergency_id, "vehicle_id": ev.vehicle_id},
                    {
                        "$set": {
                            "emergency_id": emergency_id,
                            "vehicle_id": ev.vehicle_id,
                            "assigned_action": eff_action.value,
                            "safety_status": eff_safety.value,
                            "alert_stage": ev.alert_stage,
                            "alert_severity": ev.alert_severity.value,
                            "route_version": route_version,
                            "obstruction_score": ev.obstruction_score,
                            "eta_sec": ev.eta_sec,
                            "distance_m": ev.distance_m,
                            "advisory_message": eff_advisory,
                            "reason": eff_reason,
                            "why_advisory": ev.why_advisory,
                            "last_alert_id": alert_id,
                            "acknowledged": existing_ack,
                            "acknowledged_at": existing_ack_at,
                            "is_simulated": is_sim,
                            "simulation_run_id": eff_sim_run_id if is_sim else None,
                            "timestamp": calc_completed_iso,
                            "updated_at": calc_completed_iso,
                        }
                    },
                    upsert=True,
                )
                telemetry_event = ws_manager.build_event(
                    event="DRIVER_TELEMETRY_UPDATE",
                    emergency_id=emergency_id,
                    vehicle_id=ev.vehicle_id,
                    server_received_at=req_received_iso,
                    engine_completed_at=calc_completed_iso,
                    payload={
                        "emergency_type": emg_type.value,
                        "route_version": route_version,
                        "algorithm_version": ev.algorithm_version,
                        "action": eff_action.value,
                        "alert_stage": ev.alert_stage,
                        "alert_severity": ev.alert_severity.value,
                        "action_changed": False,
                        "obstruction_score": ev.obstruction_score,
                        "component_scores": ev.component_scores.model_dump(),
                        "distance_m": ev.distance_m,
                        "lateral_offset_m": ev.lateral_offset_m,
                        "signed_lateral_offset_m": ev.signed_lateral_offset_m,
                        "eta_seconds": ev.eta_sec,
                        "safety_status": eff_safety.value,
                        "safer_side": ev.safer_side,
                        "reason": eff_reason,
                        "advisory_message": eff_advisory,
                        "why_advisory": ev.why_advisory,
                        "gps_accuracy_m": ev.gps_accuracy_m,
                        "directional_guidance_permitted": ev.directional_guidance_permitted,
                        "is_simulated": ev.is_simulated,
                        "vehicle_location": {"latitude": ev.latitude, "longitude": ev.longitude},
                        "vehicle_speed_kmh": ev.speed_kmh,
                        "vehicle_heading": ev.heading,
                        "emergency_location": corridor.smoothed_location.model_dump(),
                        "emergency_heading": corridor.effective_heading,
                        "corridor_polygon": corridor.corridor_polygon.model_dump(),
                        "predicted_path": [wp.model_dump() for wp in corridor.waypoints],
                    },
                )
                await ws_manager.send_to_driver(ev.vehicle_id, telemetry_event)

        obstructing_count = sum(
            1
            for e in evaluations
            if e.assigned_action
            in {
                ActionType.MOVE_LEFT_WHEN_SAFE,
                ActionType.MOVE_RIGHT_WHEN_SAFE,
                ActionType.SLOW_DOWN_AND_KEEP_CLEAR,
            }
        )
        instructed_count = sum(1 for e in evaluations if e.assigned_action != ActionType.NO_ALERT)
        nearby_count = sum(1 for e in evaluations if e.distance_m <= 500.0)
        alert_reduction_pct = (
            round(((nearby_count - instructed_count) / float(nearby_count)) * 100.0, 2)
            if nearby_count > 0
            else 0.0
        )

        corridor_event = ws_manager.build_event(
            event="CORRIDOR_UPDATE",
            emergency_id=emergency_id,
            server_received_at=req_received_iso,
            engine_completed_at=calc_completed_iso,
            payload={
                "status": EmergencyStatus.ACTIVE.value,
                "corridor": corridor.model_dump(),
                "vehicles": [e.model_dump() for e in evaluations],
                "summary": {
                    "nearby_count": nearby_count,
                    "obstructing_count": obstructing_count,
                    "instructed_count": instructed_count,
                    "alert_reduction_pct": alert_reduction_pct,
                    "calc_time_ms": calc_time_ms,
                    "overlapping_emergencies": overlapping_emergencies,
                },
                "is_simulated": is_sim,
            },
        )
        await ws_manager.broadcast_to_emergency(emergency_id, corridor_event)

        ws_dispatch_latency_ms = elapsed_ms(ws_dispatch_start, time.perf_counter())
        total_processing_ms = elapsed_ms(req_received_perf, time.perf_counter())
        cycle_fcm_latency_ms = (
            round(sum(fcm_latencies_ms) / len(fcm_latencies_ms), 3) if fcm_latencies_ms else None
        )

        cycle_metrics = await metrics_collector.record_cycle(
            emergency_id=emergency_id,
            evaluations=evaluations,
            calc_time_ms=calc_time_ms,
            gps_raw={
                "latitude": corridor.raw_location.latitude,
                "longitude": corridor.raw_location.longitude,
            },
            gps_smoothed={
                "latitude": corridor.smoothed_location.latitude,
                "longitude": corridor.smoothed_location.longitude,
            },
            websocket_dispatch_latency_ms=ws_dispatch_latency_ms,
            fcm_dispatch_latency_ms=cycle_fcm_latency_ms,
            simulation_run_id=eff_sim_run_id if is_sim else simulation_run_id,
            scenario_id=scenario_id,
            source="simulation" if is_sim else "live",
        )

        return {
            "emergency_id": emergency_id,
            "corridor": corridor.model_dump(),
            "evaluations": [e.model_dump() for e in evaluations],
            "dispatched_alerts": dispatched_alerts,
            "summary": {
                "nearby_count": nearby_count,
                "obstructing_count": obstructing_count,
                "instructed_count": instructed_count,
                "alert_reduction_pct": alert_reduction_pct,
                "overlapping_emergencies": overlapping_emergencies,
            },
            "timing": {
                "request_received_at": req_received_iso,
                "calculation_started_at": calc_started_iso,
                "calculation_completed_at": calc_completed_iso,
                "notification_dispatched_at": utc_iso(),
                "calc_time_ms": calc_time_ms,
                "websocket_dispatch_latency_ms": ws_dispatch_latency_ms,
                "total_processing_time_ms": total_processing_ms,
            },
            "cycle_id": cycle_metrics["cycle_id"],
        }


corridor_service = CorridorService()
