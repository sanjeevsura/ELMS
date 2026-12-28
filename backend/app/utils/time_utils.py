"""UTC time helpers and high-resolution latency measurement utilities."""

from datetime import datetime, timezone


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


def elapsed_ms(start_perf: float, end_perf: float) -> float:
    """Compute elapsed milliseconds from two perf_counter values."""
    return round(max(0.0, (end_perf - start_perf) * 1000.0), 3)
