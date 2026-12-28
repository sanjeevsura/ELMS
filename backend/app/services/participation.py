"""Explicit, revocable participation for authenticated driver sessions."""
from app.security import auth_enabled


class ParticipationError(ValueError):
    """Session is absent, revoked or has been superseded."""


def requires_consent(is_simulated: bool = False) -> bool:
    return auth_enabled() and not is_simulated


def participating(vehicle: dict) -> bool:
    # Legacy indoor demo records remain eligible; authenticated real records
    # must have both explicit participation and the matching session generation.
    if vehicle.get("participation_active") is False:
        return False
    return not requires_consent(bool(vehicle.get("is_simulated"))) or (
        vehicle.get("participation_active") is True and bool(vehicle.get("participation_id"))
    )


def check_session(vehicle: dict, session_id: str | None) -> None:
    if not participating(vehicle):
        raise ParticipationError("Participation has ended. Explicitly join again.")
    if requires_consent(bool(vehicle.get("is_simulated"))) and (
        not session_id or session_id != vehicle.get("participation_id")
    ):
        raise ParticipationError("Participation session is not current. Explicitly join again.")
