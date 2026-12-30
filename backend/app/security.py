"""
Anonymous session token authentication (HMAC-SHA256) and sliding-window rate limiting.

Designed to avoid requiring personal phone numbers or emails from road users while
binding REST/WebSocket mutations to a verified anonymous session and role.
"""

from __future__ import annotations

import base64
import hashlib
import hmac
import json
import time
from collections import defaultdict, deque
from typing import Deque, Dict, Optional, Sequence
from uuid import uuid4

from fastapi import Depends, Header, HTTPException, Request

from app.config import get_settings


def _b64url_encode(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode("ascii")


def _b64url_decode(raw: str) -> bytes:
    padding = "=" * (-len(raw) % 4)
    return base64.urlsafe_b64decode(raw + padding)


def issue_session_token(subject_id: str, role: str, ttl_sec: Optional[int] = None) -> Dict[str, object]:
    """Issue a signed anonymous HMAC-SHA256 session token scoped to vehicle/operator ID and role."""
    settings = get_settings()
    now = int(time.time())
    exp = now + int(ttl_sec if ttl_sec is not None else settings.AUTH_TOKEN_TTL_SEC)
    jti = uuid4().hex
    payload = {
        "jti": jti,
        "sub": subject_id,
        "role": role,
        "iat": now,
        "exp": exp,
    }
    header_b64 = _b64url_encode(json.dumps({"alg": "HS256", "typ": "ELMS"}, separators=(",", ":")).encode("utf-8"))
    payload_b64 = _b64url_encode(json.dumps(payload, separators=(",", ":")).encode("utf-8"))
    signing_input = f"{header_b64}.{payload_b64}".encode("ascii")
    sig = hmac.new(settings.AUTH_SECRET_KEY.encode("utf-8"), signing_input, hashlib.sha256).digest()
    token = f"{header_b64}.{payload_b64}.{_b64url_encode(sig)}"
    return {
        "access_token": token,
        "token_type": "bearer",
        "jti": jti,
        "subject_id": subject_id,
        "role": role,
        "expires_at": exp,
    }


_revoked_jtis: Dict[str, int] = {}


def revoke_session_token(token: str) -> Optional[str]:
    """Revoke a signed session token until its expiry timestamp."""
    payload = verify_session_token(token)
    jti = str(payload.get("jti") or "")
    exp = int(payload.get("exp") or int(time.time()) + 3600)
    if jti:
        _revoked_jtis[jti] = exp
    return jti or None


def verify_session_token(token: str) -> Dict[str, object]:
    """Validate HMAC-SHA256 signature, revocation state, and expiration."""
    settings = get_settings()
    parts = token.split(".")
    if len(parts) != 3:
        raise ValueError("Malformed token format.")
    header_b64, payload_b64, sig_b64 = parts
    signing_input = f"{header_b64}.{payload_b64}".encode("ascii")
    expected_sig = hmac.new(settings.AUTH_SECRET_KEY.encode("utf-8"), signing_input, hashlib.sha256).digest()
    provided_sig = _b64url_decode(sig_b64)
    if not hmac.compare_digest(expected_sig, provided_sig):
        raise ValueError("Invalid token signature.")
    payload = json.loads(_b64url_decode(payload_b64).decode("utf-8"))
    now = int(time.time())
    if int(payload.get("exp", 0)) < now:
        raise ValueError("Session token expired.")
    jti = str(payload.get("jti") or "")
    if jti and jti in _revoked_jtis:
        if _revoked_jtis[jti] >= now:
            raise ValueError("Session token has been revoked.")
        _revoked_jtis.pop(jti, None)
    return payload


def extract_bearer_token(authorization: Optional[str]) -> Optional[str]:
    if not authorization:
        return None
    parts = authorization.strip().split(" ", 1)
    if len(parts) == 2 and parts[0].lower() == "bearer":
        return parts[1].strip()
    return None


def require_session(
    allowed_roles: Optional[Sequence[str]] = None,
    subject_param: Optional[str] = None,
):
    """FastAPI dependency enforcing bearer auth when AUTH_REQUIRED=True (or if bearer provided)."""

    async def _dependency(
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ) -> Optional[Dict[str, object]]:
        settings = get_settings()
        token = extract_bearer_token(authorization)
        if token is None:
            if settings.AUTH_REQUIRED:
                raise HTTPException(status_code=401, detail="Missing bearer session token.")
            return None

        try:
            claims = verify_session_token(token)
        except ValueError as exc:
            raise HTTPException(status_code=401, detail=str(exc)) from exc

        role = str(claims.get("role", ""))
        if allowed_roles and role not in allowed_roles and role != "authority":
            raise HTTPException(status_code=403, detail=f"Role '{role}' not permitted for this operation.")

        if subject_param and role != "authority":
            path_val = request.path_params.get(subject_param)
            if path_val and claims.get("sub") != path_val:
                raise HTTPException(
                    status_code=403,
                    detail=f"Token subject '{claims.get('sub')}' cannot modify '{path_val}'.",
                )
        return claims

    return Depends(_dependency)


class SlidingWindowRateLimiter:
    """In-process sliding window rate limiter per client key."""

    def __init__(self, limit_per_min: Optional[int] = None) -> None:
        self._limit_override = limit_per_min
        self._buckets: Dict[str, Deque[float]] = defaultdict(deque)

    def reset(self) -> None:
        self._buckets.clear()

    def check(self, key: str) -> bool:
        limit = self._limit_override if self._limit_override is not None else get_settings().RATE_LIMIT_PER_MIN
        if limit <= 0:
            return True
        now = time.monotonic()
        q = self._buckets[key]
        cutoff = now - 60.0
        while q and q[0] < cutoff:
            q.popleft()
        if len(q) >= limit:
            return False
        q.append(now)
        return True


rate_limiter = SlidingWindowRateLimiter()
