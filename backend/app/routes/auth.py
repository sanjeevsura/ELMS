"""Anonymous session authentication routes (no PII/phone/email required)."""

from __future__ import annotations

from typing import Optional

from fastapi import APIRouter, Header, HTTPException

from app.models import AuthSessionRequest
from app.security import (
    extract_bearer_token,
    issue_session_token,
    revoke_session_token,
    verify_session_token,
)

router = APIRouter(prefix="/api/auth", tags=["Auth"])


@router.post("/session")
async def create_anonymous_session(req: AuthSessionRequest) -> dict:
    """Issue a scoped HMAC-SHA256 bearer token for a vehicle or emergency operator without PII."""
    return issue_session_token(subject_id=req.subject_id, role=req.role)


@router.get("/me")
async def inspect_session(authorization: Optional[str] = Header(default=None)) -> dict:
    """Validate and inspect the caller's anonymous session token."""
    token = extract_bearer_token(authorization)
    if not token:
        raise HTTPException(status_code=401, detail="Missing Bearer token.")
    try:
        claims = verify_session_token(token)
        return {"valid": True, "claims": claims}
    except Exception as exc:
        raise HTTPException(status_code=401, detail=f"Invalid token: {exc}") from exc


@router.post("/revoke")
async def revoke_session(authorization: Optional[str] = Header(default=None)) -> dict:
    """Revoke the caller's current session token."""
    token = extract_bearer_token(authorization)
    if not token:
        raise HTTPException(status_code=401, detail="Missing Bearer token to revoke.")
    try:
        jti = revoke_session_token(token)
        return {"revoked": True, "jti": jti}
    except Exception as exc:
        raise HTTPException(status_code=401, detail=f"Invalid token: {exc}") from exc
