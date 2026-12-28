"""Command-side corridor validity is derived from the actual GPS observation."""
from datetime import timedelta
from app.config import get_settings
from app.utils.time_utils import parse_utc, utc_iso, utc_now


def mission_telemetry(doc: dict, now=None) -> dict:
    current = now or utc_now()
    observed = parse_utc(doc.get("location_observed_at"))
    deadline = observed + timedelta(seconds=get_settings().GPS_MAX_TELEMETRY_AGE_SEC) if observed else None
    if doc.get("status") != "ACTIVE":
        state = "INACTIVE"
    elif doc.get("telemetry_paused"):
        state = "PAUSED"
    elif deadline is None or deadline <= current:
        state = "STALE"
    else:
        state = "FRESH"
    return {
        "telemetry_status": state,
        "corridor_valid_until": utc_iso(deadline) if state == "FRESH" else None,
        "location_observed_at": doc.get("location_observed_at"),
        "mission_updated_at": doc.get("updated_at"),
        "mission_started_at": doc.get("mission_started_at"),
        "pause_generation": doc.get("pause_generation") if state == "PAUSED" else None,
    }
