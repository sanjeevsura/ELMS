"""Sanitized operational audit logging service (never records raw credentials or tokens)."""

from __future__ import annotations

import logging
from typing import Any, Dict, Optional
from uuid import uuid4

from app.database import db_manager
from app.utils.time_utils import utc_iso

logger = logging.getLogger("elms.audit")


class AuditService:
    """Persists mission, security, consent, and configuration audit trails."""

    async def record_event(
        self,
        action: str,
        entity_type: str,
        entity_id: str,
        actor_id: Optional[str] = None,
        actor_role: Optional[str] = None,
        details: Optional[Dict[str, Any]] = None,
    ) -> None:
        safe_details = dict(details or {})
        for secret_key in ("fcm_token", "device_token", "access_token", "token", "subscription"):
            safe_details.pop(secret_key, None)

        doc = {
            "audit_id": f"AUD-{uuid4().hex[:12].upper()}",
            "action": action,
            "entity_type": entity_type,
            "entity_id": entity_id,
            "actor_id": actor_id or "system",
            "actor_role": actor_role or "system",
            "details": safe_details,
            "created_at": utc_iso(),
        }
        logger.info("AUDIT %s %s=%s actor=%s", action, entity_type, entity_id, doc["actor_id"])
        if db_manager.connected and db_manager.db is not None:
            try:
                await db_manager.db.audit_events.insert_one(doc)
            except Exception as exc:
                logger.warning("Audit event insert skipped: %s", exc)


audit_service = AuditService()
