"""
Research-grade performance measurement, CSV logging, and MongoDB metrics aggregation.

Keeps simulation measurements strictly tagged separately from real-device measurements.
"""

from __future__ import annotations

import csv
import logging
from pathlib import Path
from typing import Any, Dict, List, Optional

import numpy as np

from app.config import D_SCORE, get_settings
from app.database import db_manager
from app.models import ActionType, VehicleEvaluation
from app.utils.time_utils import utc_iso

logger = logging.getLogger(__name__)


class MetricsCollector:
    """Records per-cycle engine telemetry, acknowledgement round-trips, and exports CSV."""

    def __init__(self) -> None:
        settings = get_settings()
        self.export_dir = Path(settings.EXPORT_DIR)
        self.export_dir.mkdir(parents=True, exist_ok=True)
        self._cycle_counter: int = 0
        self._in_memory_cache: List[Dict[str, Any]] = []
        self._ack_cache: List[Dict[str, Any]] = []

    def next_cycle_id(self) -> int:
        self._cycle_counter += 1
        return self._cycle_counter

    async def record_cycle(
        self,
        emergency_id: str,
        evaluations: List[VehicleEvaluation],
        calc_time_ms: float,
        gps_raw: Dict[str, float],
        gps_smoothed: Dict[str, float],
        websocket_dispatch_latency_ms: float,
        fcm_dispatch_latency_ms: Optional[float] = None,
        simulation_run_id: Optional[str] = None,
        scenario_id: Optional[str] = None,
        source: str = "live",
    ) -> Dict[str, Any]:
        """Record one evaluation cycle to memory cache, CSV, and MongoDB."""
        cycle_id = self.next_cycle_id()
        now_iso = utc_iso()

        # Fair broadcast baseline: participating vehicles within D_SCORE (500m)
        eligible_in_zone = [e for e in evaluations if e.distance_m <= D_SCORE]
        broadcast_baseline_count = len(eligible_in_zone)
        targeted_alert_count = sum(
            1 for e in eligible_in_zone if e.assigned_action != ActionType.NO_ALERT
        )
        dispatched_alert_count = sum(
            1 for e in eligible_in_zone if e.action_changed and e.assigned_action != ActionType.NO_ALERT
        )

        if broadcast_baseline_count > 0:
            alert_reduction_pct = round(
                ((broadcast_baseline_count - targeted_alert_count) / float(broadcast_baseline_count)) * 100.0,
                2,
            )
            dedup_reduction_pct = round(
                ((broadcast_baseline_count - dispatched_alert_count) / float(broadcast_baseline_count)) * 100.0,
                2,
            )
        else:
            alert_reduction_pct = 0.0
            dedup_reduction_pct = 0.0

        cycle_summary = {
            "simulation_run_id": simulation_run_id or "live",
            "scenario_id": scenario_id or "live",
            "source": source,
            "cycle_id": cycle_id,
            "timestamp": now_iso,
            "emergency_id": emergency_id,
            "calc_time_ms": calc_time_ms,
            "broadcast_baseline_count": broadcast_baseline_count,
            "targeted_alert_count": targeted_alert_count,
            "dispatched_alert_count": dispatched_alert_count,
            "alert_reduction_pct": alert_reduction_pct,
            "dedup_reduction_pct": dedup_reduction_pct,
            "websocket_dispatch_latency_ms": round(websocket_dispatch_latency_ms, 3),
            "fcm_dispatch_latency_ms": (
                round(fcm_dispatch_latency_ms, 3) if fcm_dispatch_latency_ms is not None else None
            ),
            "gps_raw": gps_raw,
            "gps_smoothed": gps_smoothed,
            "vehicle_records": [
                {
                    "vehicle_id": e.vehicle_id,
                    "distance_m": e.distance_m,
                    "eta_sec": e.eta_sec,
                    "obstruction_score": e.obstruction_score,
                    "assigned_action": e.assigned_action.value,
                    "previous_action": e.previous_action.value,
                    "action_changed": e.action_changed,
                }
                for e in evaluations
            ],
        }

        self._in_memory_cache.append(cycle_summary)
        if len(self._in_memory_cache) > 5000:
            self._in_memory_cache = self._in_memory_cache[-5000:]

        # Write per-vehicle rows to CSV for reproducible academic datasets
        self._append_csv_rows(cycle_summary)

        if db_manager.connected and db_manager.db is not None:
            try:
                await db_manager.db.metrics.insert_one(dict(cycle_summary))
            except Exception as exc:
                logger.warning("Failed to persist cycle metrics to MongoDB: %s", exc)

        return cycle_summary

    def record_ack(
        self,
        alert_id: str,
        vehicle_id: str,
        emergency_id: str,
        ack_roundtrip_ms: float,
        source: str = "live",
    ) -> None:
        """Cache acknowledgement round-trip latency."""
        self._ack_cache.append(
            {
                "alert_id": alert_id,
                "vehicle_id": vehicle_id,
                "emergency_id": emergency_id,
                "ack_roundtrip_ms": round(ack_roundtrip_ms, 3),
                "source": source,
                "timestamp": utc_iso(),
            }
        )

    def _append_csv_rows(self, cycle_summary: Dict[str, Any]) -> None:
        run_tag = cycle_summary["simulation_run_id"]
        csv_path = self.export_dir / f"elms_metrics_{run_tag}.csv"
        file_exists = csv_path.exists()

        fieldnames = [
            "simulation_run_id",
            "scenario_id",
            "source",
            "cycle_id",
            "timestamp",
            "emergency_id",
            "vehicle_id",
            "distance_m",
            "eta_sec",
            "obstruction_score",
            "assigned_action",
            "previous_action",
            "action_changed",
            "calc_time_ms",
            "broadcast_baseline_count",
            "targeted_alert_count",
            "dispatched_alert_count",
            "alert_reduction_pct",
            "websocket_dispatch_latency_ms",
            "fcm_dispatch_latency_ms",
            "gps_raw_lat",
            "gps_raw_lon",
            "gps_smoothed_lat",
            "gps_smoothed_lon",
        ]

        try:
            with csv_path.open("a", newline="", encoding="utf-8") as fh:
                writer = csv.DictWriter(fh, fieldnames=fieldnames)
                if not file_exists:
                    writer.writeheader()
                rows = cycle_summary.get("vehicle_records") or [
                    {
                        "vehicle_id": "NONE",
                        "distance_m": 0.0,
                        "eta_sec": 0.0,
                        "obstruction_score": 0.0,
                        "assigned_action": "NO_ALERT",
                        "previous_action": "NO_ALERT",
                        "action_changed": False,
                    }
                ]
                for vr in rows:
                    writer.writerow(
                        {
                            "simulation_run_id": cycle_summary["simulation_run_id"],
                            "scenario_id": cycle_summary["scenario_id"],
                            "source": cycle_summary["source"],
                            "cycle_id": cycle_summary["cycle_id"],
                            "timestamp": cycle_summary["timestamp"],
                            "emergency_id": cycle_summary["emergency_id"],
                            "vehicle_id": vr["vehicle_id"],
                            "distance_m": vr["distance_m"],
                            "eta_sec": vr["eta_sec"],
                            "obstruction_score": vr["obstruction_score"],
                            "assigned_action": vr["assigned_action"],
                            "previous_action": vr["previous_action"],
                            "action_changed": vr["action_changed"],
                            "calc_time_ms": cycle_summary["calc_time_ms"],
                            "broadcast_baseline_count": cycle_summary["broadcast_baseline_count"],
                            "targeted_alert_count": cycle_summary["targeted_alert_count"],
                            "dispatched_alert_count": cycle_summary["dispatched_alert_count"],
                            "alert_reduction_pct": cycle_summary["alert_reduction_pct"],
                            "websocket_dispatch_latency_ms": cycle_summary["websocket_dispatch_latency_ms"],
                            "fcm_dispatch_latency_ms": cycle_summary.get("fcm_dispatch_latency_ms", ""),
                            "gps_raw_lat": cycle_summary["gps_raw"]["latitude"],
                            "gps_raw_lon": cycle_summary["gps_raw"]["longitude"],
                            "gps_smoothed_lat": cycle_summary["gps_smoothed"]["latitude"],
                            "gps_smoothed_lon": cycle_summary["gps_smoothed"]["longitude"],
                        }
                    )
        except Exception as exc:
            logger.warning("Failed to append CSV metrics row: %s", exc)

    @staticmethod
    def _latency_stats(values: List[float]) -> Dict[str, Optional[float]]:
        if not values:
            return {
                "mean_ms": None,
                "median_ms": None,
                "p95_ms": None,
                "p99_ms": None,
                "min_ms": None,
                "max_ms": None,
            }
        arr = np.array(values, dtype=float)
        return {
            "mean_ms": round(float(np.mean(arr)), 3),
            "median_ms": round(float(np.median(arr)), 3),
            "p95_ms": round(float(np.percentile(arr, 95)), 3),
            "p99_ms": round(float(np.percentile(arr, 99)), 3),
            "min_ms": round(float(np.min(arr)), 3),
            "max_ms": round(float(np.max(arr)), 3),
        }

    async def get_summary(self, source: Optional[str] = None) -> Dict[str, Any]:
        """Compute aggregate engine, alert-reduction, and acknowledgement metrics."""
        records: List[Dict[str, Any]] = []
        ack_records: List[Dict[str, Any]] = []
        total_alerts_created = 0
        unacknowledged_count = 0

        if db_manager.connected and db_manager.db is not None:
            query: Dict[str, Any] = {}
            if source:
                query["source"] = source
            records = await db_manager.db.metrics.find(query, {"_id": 0}).sort("cycle_id", 1).to_list(length=5000)
            ack_records = await db_manager.db.acknowledgements.find({}, {"_id": 0}).to_list(length=5000)
            total_alerts_created = await db_manager.db.alerts.count_documents({})
            unacknowledged_count = await db_manager.db.alerts.count_documents({"acknowledged": False})
        else:
            records = [r for r in self._in_memory_cache if source is None or r["source"] == source]
            ack_records = list(self._ack_cache)

        calc_times = [float(r["calc_time_ms"]) for r in records if r.get("calc_time_ms") is not None]
        ws_latencies = [
            float(r["websocket_dispatch_latency_ms"])
            for r in records
            if r.get("websocket_dispatch_latency_ms") is not None
        ]
        fcm_latencies = [
            float(r["fcm_dispatch_latency_ms"])
            for r in records
            if r.get("fcm_dispatch_latency_ms") is not None
        ]
        ack_times = [
            float(a["ack_roundtrip_ms"])
            for a in ack_records
            if a.get("ack_roundtrip_ms") is not None
        ]

        total_baseline = sum(int(r.get("broadcast_baseline_count", 0)) for r in records)
        total_targeted = sum(int(r.get("targeted_alert_count", 0)) for r in records)
        total_dispatched = sum(int(r.get("dispatched_alert_count", 0)) for r in records)
        total_evaluated = sum(len(r.get("vehicle_records", [])) for r in records)
        action_changes = sum(
            1
            for r in records
            for vr in r.get("vehicle_records", [])
            if vr.get("action_changed")
        )

        alert_reduction_pct = (
            round(((total_baseline - total_targeted) / float(total_baseline)) * 100.0, 2)
            if total_baseline > 0
            else 0.0
        )
        dedup_reduction_pct = (
            round(((total_baseline - total_dispatched) / float(total_baseline)) * 100.0, 2)
            if total_baseline > 0
            else 0.0
        )

        ack_total = len(ack_records)
        ack_success_rate = (
            round((ack_total / float(total_alerts_created)) * 100.0, 2)
            if total_alerts_created > 0
            else (100.0 if ack_total > 0 else 0.0)
        )

        # Scenario-wise breakdown
        scenario_map: Dict[str, List[Dict[str, Any]]] = {}
        for r in records:
            key = f"{r.get('source', 'live')}:{r.get('scenario_id', 'live')}"
            scenario_map.setdefault(key, []).append(r)

        scenario_summary: Dict[str, Any] = {}
        for key, items in scenario_map.items():
            s_base = sum(int(i.get("broadcast_baseline_count", 0)) for i in items)
            s_targ = sum(int(i.get("targeted_alert_count", 0)) for i in items)
            s_red = round(((s_base - s_targ) / float(s_base)) * 100.0, 2) if s_base > 0 else 0.0
            scenario_summary[key] = {
                "cycles": len(items),
                "engine_latency": self._latency_stats([float(i["calc_time_ms"]) for i in items]),
                "broadcast_baseline_count": s_base,
                "targeted_alert_count": s_targ,
                "alert_reduction_pct": s_red,
            }

        return {
            "source_filter": source or "all",
            "total_cycles": len(records),
            "total_evaluated_vehicles": total_evaluated,
            "total_baseline_alerts": total_baseline,
            "total_targeted_alerts": total_targeted,
            "total_dispatched_notifications": total_dispatched,
            "alert_reduction_pct": alert_reduction_pct,
            "deduplicated_alert_reduction_pct": dedup_reduction_pct,
            "action_changes": action_changes,
            "engine_latency": self._latency_stats(calc_times),
            "websocket_dispatch_latency": self._latency_stats(ws_latencies),
            "fcm_dispatch_latency": self._latency_stats(fcm_latencies),
            "acknowledgements": {
                "acknowledged_count": ack_total,
                "unacknowledged_count": unacknowledged_count,
                "ack_success_rate_pct": ack_success_rate,
                "roundtrip_latency": self._latency_stats(ack_times),
            },
            "scenarios": scenario_summary,
            "csv_exports": sorted(p.name for p in self.export_dir.glob("*.csv")),
        }


metrics_collector = MetricsCollector()
