"""Role- and vehicle-scoped credentials for authenticated ELMS operation.

Only high-entropy device/operator tokens are accepted (provisioned separately).
The backend stores SHA-256 digests, never plaintext access tokens. Development
compatibility is explicit; a production configuration must not permit ID-only
access. TLS and secure client provisioning are separate deployment requirements.
"""
from __future__ import annotations

import hashlib
import json
import re
from dataclasses import dataclass
from functools import lru_cache
from typing import Annotated
from urllib.parse import parse_qs, urlsplit

from fastapi import Header, HTTPException

from app.config import get_settings
from app.models import EmergencyType

ROLES = {"driver", "emergency", "operator"}
DIGEST = re.compile(r"^[a-fA-F0-9]{64}$")
SUBJECT = re.compile(r"^[a-zA-Z0-9_-]{1,64}$")


@dataclass(frozen=True)
class Principal:
    role: str
    subject: str


def auth_enabled() -> bool:
    settings = get_settings()
    # Fail closed even if a production process bypasses lifespan initialization.
    return settings.AUTH_REQUIRED or settings.APP_ENV in {"staging", "production"}


def credential_index() -> dict[str, Principal]:
    """Validate deployment-provided credential digests without exposing values."""
    return _parse_credential_index(get_settings().AUTH_CREDENTIAL_HASHES.get_secret_value())


@lru_cache(maxsize=4)
def _parse_credential_index(config: str) -> dict[str, Principal]:
    try:
        raw = json.loads(config)
        if not isinstance(raw, dict) or not raw or not set(raw).issubset(ROLES):
            raise ValueError
        index: dict[str, Principal] = {}
        for role, subjects in raw.items():
            if not isinstance(subjects, dict) or not subjects:
                raise ValueError
            for subject, digest in subjects.items():
                if not SUBJECT.fullmatch(subject) or not isinstance(digest, str) or not DIGEST.fullmatch(digest):
                    raise ValueError
                canonical = digest.lower()
                if canonical in index:
                    raise ValueError
                index[canonical] = Principal(role, subject)
        return index
    except (TypeError, ValueError, AttributeError) as exc:
        raise RuntimeError("ELMS authentication credentials are invalid or missing.") from exc


def emergency_type_index() -> dict[str, EmergencyType]:
    try:
        raw = json.loads(get_settings().AUTH_EMERGENCY_TYPES)
        if not isinstance(raw, dict) or any(not SUBJECT.fullmatch(k) for k in raw):
            raise ValueError
        return {k: EmergencyType(v) for k, v in raw.items()}
    except (ValueError, TypeError) as exc:
        raise RuntimeError("AUTH_EMERGENCY_TYPES must map authorized IDs to AMBULANCE, FIRE or POLICE.") from exc


def assigned_emergency_type(subject: str) -> EmergencyType | None:
    return emergency_type_index().get(subject)


def authorize_emergency_type(subject: str, requested: EmergencyType | None) -> None:
    if not auth_enabled():
        return
    assigned = assigned_emergency_type(subject)
    if assigned is None and get_settings().APP_ENV in {"staging", "production"}:
        raise HTTPException(status_code=403, detail="Emergency vehicle category has not been provisioned.")
    if assigned is not None and requested is not None and requested != assigned:
        raise HTTPException(status_code=403, detail="Emergency vehicle category does not match your assigned ID.")


def validate_security_configuration() -> None:
    settings = get_settings()
    if settings.APP_ENV in {"staging", "production"}:
        if not settings.AUTH_REQUIRED:
            raise RuntimeError("Hosted ELMS requires AUTH_REQUIRED=true.")
        if "*" in settings.cors_origins_list:
            raise RuntimeError("Hosted ELMS requires explicit CORS origins.")
    if settings.APP_ENV == "staging":
        # The cloud demo must use its own database and synthetic identifiers,
        # never a production database or the local ID-only demo database.
        if not re.fullmatch(r"elms_staging(?:_[a-z0-9_-]+)?", settings.DATABASE_NAME):
            raise RuntimeError("Staging requires an isolated elms_staging database.")
        try:
            uri = urlsplit(settings.MONGODB_URI)
            if (uri.scheme != "mongodb+srv" or not uri.hostname
                    or not uri.hostname.endswith(".mongodb.net")
                    or not uri.username or not uri.password):
                raise ValueError
            options = {key.casefold(): values for key, values in parse_qs(uri.query).items()}
            for key in ("tls", "ssl"):
                if any(value.casefold() != "true" for value in options.get(key, [])):
                    raise ValueError
            for key in ("tlsinsecure", "tlsallowinvalidcertificates", "tlsallowinvalidhostnames"):
                if any(value.casefold() != "false" for value in options.get(key, [])):
                    raise ValueError
        except (ValueError, TypeError):
            raise RuntimeError("Staging requires an authenticated TLS MongoDB Atlas connection.") from None
    if auth_enabled():
        index = credential_index()
        if settings.APP_ENV == "staging" and any(
                not p.subject.startswith("STG_") for p in index.values()):
            raise RuntimeError("Staging credentials must use STG_ test identities.")
        types = emergency_type_index()
        emergency_ids = {p.subject for p in index.values() if p.role == "emergency"}
        if not set(types).issubset(emergency_ids) or (settings.APP_ENV in {"staging", "production"} and set(types) != emergency_ids):
            raise RuntimeError("AUTH_EMERGENCY_TYPES must cover the provisioned emergency vehicle IDs.")


def authenticate_token(token: str | None) -> Principal:
    if not isinstance(token, str) or not 32 <= len(token) <= 512 or not token.isascii() or any(c.isspace() for c in token):
        raise HTTPException(status_code=401, detail="Authentication required.", headers={"WWW-Authenticate": "Bearer"})
    try:
        index = credential_index()
    except RuntimeError as exc:
        raise HTTPException(status_code=503, detail="Authentication is not configured.") from exc
    principal = index.get(hashlib.sha256(token.encode("ascii")).hexdigest())
    if principal is None:
        raise HTTPException(status_code=401, detail="Invalid credentials.", headers={"WWW-Authenticate": "Bearer"})
    return principal


def bearer_token(authorization: str | None) -> str | None:
    if not authorization:
        return None
    scheme, separator, token = authorization.partition(" ")
    return token if separator and scheme.lower() == "bearer" else None


async def require_principal(authorization: Annotated[str | None, Header()] = None) -> Principal | None:
    if not auth_enabled():
        return None
    return authenticate_token(bearer_token(authorization))


def authorize(principal: Principal | None, role: str, subject: str | None = None) -> None:
    if not auth_enabled():
        return
    if principal is None:
        raise HTTPException(status_code=401, detail="Authentication required.", headers={"WWW-Authenticate": "Bearer"})
    if principal.role != role or (subject is not None and principal.subject != subject):
        raise HTTPException(status_code=403, detail="Not authorized for this vehicle or operation.")


def guard_simulation(is_simulated: bool = True) -> None:
    if is_simulated and get_settings().APP_ENV in {"staging", "production"}:
        raise HTTPException(status_code=403, detail="Simulation is disabled in authenticated hosted environments.")
