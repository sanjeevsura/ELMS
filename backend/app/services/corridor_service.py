"""
Corridor orchestration service:
Runs the authoritative engine, updates MongoDB, deduplicates notifications,
routes targeted driver WebSocket/FCM alerts, and logs telemetry.
"""

from __future__ import annotations

import logging
import time
from typing import Any, Dict, List, Optional
from uuid import uuid4

from app.database import db_manager
from app.engine import VehicleInput, engine
from app.metrics import metrics_collector
from app.models import (
    ActionType,
    EmergencyStatus,
    EmergencyType,
    EmergencyUpdateRequest,
    LatLonPoint,
    VehicleEvaluation,
)
from app.notification_service import NotificationService
from app.services.vehicle_service import vehicle_service
from app.utils.time_utils import accepted_telemetry_time, elapsed_ms, guidance_expiry, parse_utc, utc_iso, utc_now
from app.websocket_manager import ws_manager

logger = logging.getLogger(__name__)


class CorridorService:
    """Coordinates real-time corridor calculation and targeted alert distribution."""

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
        received_at = utc_now()
        req_received_iso = utc_iso(received_at)
        observed_at = utc_iso(accepted_telemetry_time(req.client_timestamp, received_at))

        emergency_doc = await db.emergencies.find_one({"emergency_id": emergency_id})
        if not emergency_doc:
            raise KeyError(f"Emergency '{emergency_id}' not found. Start mission first.")
        if emergency_doc.get("status") != EmergencyStatus.ACTIVE.value:
            raise ValueError(f"Emergency '{emergency_id}' is not ACTIVE.")
        if bool(emergency_doc.get("is_simulated", False)) != req.is_simulated:
            raise ValueError("Emergency update does not match the mission operating mode.")

        emg_type = req.emergency_type or EmergencyType(emergency_doc.get("emergency_type", "AMBULANCE"))
        destination = req.destination
        if destination is None and emergency_doc.get("destination"):
            dest_coords = emergency_doc["destination"].get("coordinates")
            if dest_coords and len(dest_coords) == 2:
                destination = LatLonPoint(latitude=dest_coords[1], longitude=dest_coords[0])

        calc_started_iso = utc_iso()
        corridor = engine.predict_corridor(
            emergency_id=emergency_id,
            emergency_type=emg_type,
            raw_lat=req.latitude,
            raw_lon=req.longitude,
            heading=req.heading,
            speed_kmh=req.speed_kmh,
            destination=destination,
            use_ema=True,
            bypass_jump_check=bypass_jump_check or req.is_simulated,
        )

        # Retrieve vehicles within 1000m so vehicles exiting the 500m zone also reset cleanly
        nearby_docs = await vehicle_service.get_nearby_vehicles(
            latitude=corridor.smoothed_location.latitude,
            longitude=corridor.smoothed_location.longitude,
            radius_m=1000.0,
            limit=200,
            is_simulated=req.is_simulated,
        )

        vehicle_inputs: List[VehicleInput] = []
        token_map: Dict[str, Optional[str]] = {}
        guidance_deadlines = {}
        previous_alert_ids = {}
        for v in nearby_docs:
            deadline = guidance_expiry(v, observed_at)
            if deadline is None or deadline <= utc_now():
                continue
            coords = v.get("location", {}).get("coordinates", [0.0, 0.0])
            raw_action = v.get("last_dispatched_action", ActionType.NO_ALERT.value)
            try:
                prev_action = ActionType(raw_action)
            except ValueError:
                prev_action = ActionType.NO_ALERT

            vid = v["vehicle_id"]
            previous_deadline = parse_utc(v.get("guidance_valid_until"))
            if (previous_deadline is None or previous_deadline <= utc_now()
                    or v.get("guidance_emergency_id") != emergency_id):
                prev_action = ActionType.NO_ALERT
            else:
                previous_alert_ids[vid] = v.get("guidance_alert_id")
            guidance_deadlines[vid] = deadline
            token_map[vid] = v.get("fcm_token") or v.get("device_token")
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
                )
            )

        evaluations, calc_time_ms = engine.evaluate_vehicles(corridor, vehicle_inputs)
        calc_completed_iso = utc_iso()

        # Persist updated corridor state on emergency document
        update_emg: Dict[str, Any] = {
            "emergency_type": emg_type.value,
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
            "predicted_path": [wp.model_dump() for wp in corridor.waypoints],
            "corridor_polygon": corridor.corridor_polygon.model_dump(),
            "updated_at": calc_completed_iso,
            "last_calculation_at": calc_completed_iso,
            "location_observed_at": observed_at,
        }
        if destination is not None:
            update_emg["destination"] = {
                "type": "Point",
                "coordinates": [destination.longitude, destination.latitude],
            }

        await db.emergencies.update_one({"emergency_id": emergency_id}, {"$set": update_emg})

        # Deduplicate alerts and route targeted instructions
        ws_dispatch_start = time.perf_counter()
        dispatched_alerts: List[Dict[str, Any]] = []
        fcm_latencies_ms: List[float] = []

        for ev in evaluations:
            deadline = guidance_deadlines[ev.vehicle_id]
            if deadline <= utc_now():
                continue
            valid_until = utc_iso(deadline)
            alert_id: Optional[str] = None
            if ev.action_changed:
                dispatched_at = utc_iso()
                if ev.assigned_action != ActionType.NO_ALERT:
                    alert_id = f"ALT-{uuid4().hex[:12].upper()}"
                    alert_doc = {
                        "alert_id": alert_id,
                        "emergency_id": emergency_id,
                        "vehicle_id": ev.vehicle_id,
                        "assigned_action": ev.assigned_action.value,
                        "previous_action": ev.previous_action.value,
                        "reason": ev.reason,
                        "obstruction_score": ev.obstruction_score,
                        "distance_m": ev.distance_m,
                        "lateral_offset_m": ev.lateral_offset_m,
                        "eta_seconds": ev.eta_sec,
                        "safety_status": ev.safety_status.value,
                        "acknowledged": False,
                        "is_simulated": ev.is_simulated,
                        "created_at": dispatched_at,
                        "guidance_valid_until": valid_until,
                        "dispatched_at": dispatched_at,
                        "acknowledged_at": None,
                    }
                    await db.alerts.insert_one(alert_doc)

                targeted_event = ws_manager.build_event(
                    event="TARGETED_ALERT",
                    emergency_id=emergency_id,
                    vehicle_id=ev.vehicle_id,
                    server_received_at=req_received_iso,
                    engine_completed_at=calc_completed_iso,
                    payload={
                        "alert_id": alert_id,
                        "emergency_type": emg_type.value,
                        "action": ev.assigned_action.value,
                        "previous_action": ev.previous_action.value,
                        "action_changed": True,
                        "guidance_valid_until": valid_until,
                        "obstruction_score": ev.obstruction_score,
                        "component_scores": ev.component_scores.model_dump(),
                        "distance_m": ev.distance_m,
                        "lateral_offset_m": ev.lateral_offset_m,
                        "signed_lateral_offset_m": ev.signed_lateral_offset_m,
                        "eta_seconds": ev.eta_sec,
                        "safety_status": ev.safety_status.value,
                        "safer_side": ev.safer_side,
                        "reason": ev.reason,
                        "is_simulated": ev.is_simulated,
                        "vehicle_location": {
                            "latitude": ev.latitude,
                            "longitude": ev.longitude,
                        },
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
                if delivery.get("fcm_dispatch_latency_ms") is not None:
                    fcm_latencies_ms.append(float(delivery["fcm_dispatch_latency_ms"]))
                if delivery["success"]:
                    await db.vehicles.update_one(
                        {"vehicle_id": ev.vehicle_id},
                        {"$set": {
                            "last_dispatched_action": ev.assigned_action.value,
                            "guidance_emergency_id": emergency_id,
                            "guidance_valid_until": valid_until,
                            "guidance_alert_id": alert_id,
                            "updated_at": dispatched_at,
                        }},
                    )
                if alert_id:
                    dispatched_alerts.append(
                        {
                            "alert_id": alert_id,
                            "vehicle_id": ev.vehicle_id,
                            "action": ev.assigned_action.value,
                            "delivery": delivery,
                        }
                    )
            else:
                # Send silent map/telemetry sync to connected driver without re-triggering TTS/FCM
                telemetry_event = ws_manager.build_event(
                    event="DRIVER_TELEMETRY_UPDATE",
                    emergency_id=emergency_id,
                    vehicle_id=ev.vehicle_id,
                    server_received_at=req_received_iso,
                    engine_completed_at=calc_completed_iso,
                    payload={
                        "emergency_type": emg_type.value,
                        "action": ev.assigned_action.value,
                        "action_changed": False,
                        "guidance_valid_until": valid_until,
                        "alert_id": previous_alert_ids.get(ev.vehicle_id),
                        "obstruction_score": ev.obstruction_score,
                        "component_scores": ev.component_scores.model_dump(),
                        "distance_m": ev.distance_m,
                        "lateral_offset_m": ev.lateral_offset_m,
                        "signed_lateral_offset_m": ev.signed_lateral_offset_m,
                        "eta_seconds": ev.eta_sec,
                        "safety_status": ev.safety_status.value,
                        "safer_side": ev.safer_side,
                        "reason": ev.reason,
                        "is_simulated": ev.is_simulated,
                        "vehicle_location": {
                            "latitude": ev.latitude,
                            "longitude": ev.longitude,
                        },
                        "vehicle_speed_kmh": ev.speed_kmh,
                        "vehicle_heading": ev.heading,
                        "emergency_location": corridor.smoothed_location.model_dump(),
                        "emergency_heading": corridor.effective_heading,
                        "corridor_polygon": corridor.corridor_polygon.model_dump(),
                        "predicted_path": [wp.model_dump() for wp in corridor.waypoints],
                    },
                )
                await ws_manager.send_to_driver(ev.vehicle_id, telemetry_event)
                await db.vehicles.update_one(
                    {"vehicle_id": ev.vehicle_id},
                    {"$set": {
                        "last_dispatched_action": ev.assigned_action.value,
                        "guidance_emergency_id": emergency_id,
                        "guidance_valid_until": valid_until,
                        "guidance_alert_id": previous_alert_ids.get(ev.vehicle_id) if ev.assigned_action != ActionType.NO_ALERT else None,
                    }},
                )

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

        # Broadcast corridor and vehicle summary to Emergency Dashboard & live observers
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
                },
                "is_simulated": req.is_simulated or bool(simulation_run_id),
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
            simulation_run_id=simulation_run_id,
            scenario_id=scenario_id,
            source="simulation" if (req.is_simulated or simulation_run_id) else "live",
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
