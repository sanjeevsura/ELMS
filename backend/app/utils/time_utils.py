"""UTC time helpers and high-resolution latency measurement utilities."""

from datetime import datetime, timedelta, timezone


def utc_now() -> datetime:
    """Return timezone-aware current UTC datetime."""
    return datetime.now(timezone.utc)


def utc_iso(dt: datetime | None = None) -> str:
    """Return ISO-8601 UTC timestamp string ending in 'Z'."""
    target = dt or utc_now()
    if target.tzinfo is None:
        target = target.replace(tzinfo=timezone.utc)
    else:
        target = target.astimezone(timezone.utc)
    return target.isoformat().replace("+00:00", "Z")


def parse_utc(value: object) -> datetime | None:
    """Parse persisted UTC time, failing closed for missing or malformed values."""
    if not isinstance(value, str):
        return None
    try:
        parsed = datetime.fromisoformat(value.replace("Z", "+00:00"))
        return parsed.astimezone(timezone.utc) if parsed.tzinfo is not None else None
    except (ValueError, OverflowError):
        return None


def guidance_expiry(vehicle: dict, emergency_observed_at: str) -> datetime | None:
    """Deadline based on the older of the two GPS observations."""
    from app.config import get_settings

    receipt = parse_utc(vehicle.get("last_seen"))
    observed = parse_utc(vehicle.get("location_observed_at", vehicle.get("last_seen")))
    emergency = parse_utc(emergency_observed_at)
    if receipt is None or observed is None or emergency is None:
        return None
    return min(receipt, observed, emergency) + timedelta(seconds=get_settings().GPS_MAX_TELEMETRY_AGE_SEC)


def accepted_telemetry_time(client_timestamp: str | None, received_at: datetime) -> datetime:
    """Validate optional client time; legacy clients use receipt time, never a future observation."""
    from app.config import get_settings

    if client_timestamp is None:
        return received_at
    try:
        observed = datetime.fromisoformat(client_timestamp.replace("Z", "+00:00"))
        if observed.tzinfo is None:
            raise ValueError("Missing timezone")
        observed = observed.astimezone(timezone.utc)
    except (ValueError, OverflowError) as exc:
        raise ValueError("client_timestamp must be a timezone-aware ISO-8601 timestamp.") from exc
    age = (received_at - observed).total_seconds()
    settings = get_settings()
    if age > settings.GPS_MAX_TELEMETRY_AGE_SEC:
        raise ValueError("GPS telemetry is too old; acquire a fresh location.")
    if age < -settings.GPS_MAX_FUTURE_SKEW_SEC:
        raise ValueError("GPS telemetry timestamp is too far in the future; check device clock.")
    return min(observed, received_at)


def elapsed_ms(start_perf: float, end_perf: float) -> float:
    """Compute elapsed milliseconds from two perf_counter values."""
    return round(max(0.0, (end_perf - start_perf) * 1000.0), 3)
