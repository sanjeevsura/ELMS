"""Anonymous session authentication routes (no PII/phone/email required)."""

from __future__ import annotations

from fastapi import APIRouter

from app.models import AuthSessionRequest
from app.security import issue_session_token

router = APIRouter(prefix="/api/auth", tags=["Auth"])


@router.post("/session")
async def create_anonymous_session(req: AuthSessionRequest) -> dict:
    """Issue a scoped HMAC-SHA256 bearer token for a vehicle or emergency operator without PII."""
    return issue_session_token(subject_id=req.subject_id, role=req.role)
