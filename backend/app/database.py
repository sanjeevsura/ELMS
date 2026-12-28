"""
Asynchronous MongoDB connection manager using Motor with bounded timeouts,
controlled cooldown reconnection, and strict readiness tracking.
"""

from __future__ import annotations

import logging
import time
from typing import Any, Optional

from motor.motor_asyncio import AsyncIOMotorClient, AsyncIOMotorDatabase
from pymongo import ASCENDING, DESCENDING, GEOSPHERE

from app.config import get_settings

logger = logging.getLogger(__name__)


class DatabaseManager:
    """Manages Motor AsyncIOMotorClient lifecycle, collections, and geospatial indexes."""

    def __init__(self) -> None:
        self.client: Optional[AsyncIOMotorClient] = None
        self.db: Optional[AsyncIOMotorDatabase] = None
        self.connected: bool = False
        self.last_error: Optional[str] = None
        self.indexes_initialized: bool = False
        self.is_mock_client: bool = False
        self._last_reconnect_attempt: float = 0.0
        self._target_uri: Optional[str] = None
        self._target_db: Optional[str] = None

    async def connect(
        self,
        uri: Optional[str] = None,
        db_name: Optional[str] = None,
        client_override: Optional[Any] = None,
    ) -> bool:
        """Connect to MongoDB and initialize required indexes within bounded timeouts."""
        settings = get_settings()
        target_uri = uri or settings.MONGODB_URI
        target_db = db_name or settings.DATABASE_NAME
        self._target_uri = target_uri
        self._target_db = target_db
        self._last_reconnect_attempt = time.monotonic()

        timeout_ms = max(500, int(settings.DB_TIMEOUT_MS))

        try:
            if client_override is not None:
                self.client = client_override
                self.is_mock_client = True
            else:
                self.is_mock_client = False
                self.client = AsyncIOMotorClient(
                    target_uri,
                    serverSelectionTimeoutMS=timeout_ms,
                    connectTimeoutMS=timeout_ms,
                    socketTimeoutMS=max(timeout_ms * 2, 3000),
                    maxPoolSize=50,
                )

            self.db = self.client[target_db]
            await self.db.command("ping")
            self.connected = True
            self.last_error = None
            await self.ensure_indexes()
            logger.info("Connected to MongoDB database '%s' and initialized indexes.", target_db)
            return True
        except Exception as exc:
            self.connected = False
            self.indexes_initialized = False
            self.last_error = str(exc)
            logger.error("MongoDB connection failed (%s): %s", target_uri, exc)
            return False

    async def ensure_indexes(self) -> None:
        """Create 2dsphere geospatial and query indexes across all ELMS collections."""
        if self.db is None:
            raise RuntimeError("Database is not initialized.")

        # Geospatial 2dsphere indexes
        await self.db.vehicles.create_index([("location", GEOSPHERE)], name="vehicles_location_2dsphere")
        await self.db.emergencies.create_index([("location", GEOSPHERE)], name="emergencies_location_2dsphere")

        # Unique & query optimization indexes
        await self.db.emergencies.create_index([("emergency_id", ASCENDING)], unique=True, name="emergencies_id_unique")
        await self.db.emergencies.create_index([("status", ASCENDING), ("updated_at", DESCENDING)], name="emergencies_status_updated")

        await self.db.vehicles.create_index([("vehicle_id", ASCENDING)], unique=True, name="vehicles_id_unique")
        await self.db.vehicles.create_index([("last_seen", DESCENDING)], name="vehicles_last_seen")
        await self.db.vehicles.create_index([("last_seen_epoch", DESCENDING)], name="vehicles_last_seen_epoch")
        await self.db.vehicles.create_index([("is_simulated", ASCENDING), ("simulation_run_id", ASCENDING)], name="vehicles_sim_namespace")

        # Mission-scoped alert state ledger (ELMS-002 fix)
        await self.db.vehicle_emergency_states.create_index(
            [("emergency_id", ASCENDING), ("vehicle_id", ASCENDING)],
            unique=True,
            name="ves_emergency_vehicle_unique",
        )
        await self.db.vehicle_emergency_states.create_index(
            [("vehicle_id", ASCENDING), ("updated_at", DESCENDING)],
            name="ves_vehicle_updated",
        )

        await self.db.alerts.create_index([("alert_id", ASCENDING)], unique=True, name="alerts_id_unique")
        await self.db.alerts.create_index([("vehicle_id", ASCENDING), ("created_at", DESCENDING)], name="alerts_vehicle_created")
        await self.db.alerts.create_index([("emergency_id", ASCENDING), ("created_at", DESCENDING)], name="alerts_emergency_created")
        await self.db.alerts.create_index([("expires_at", ASCENDING)], name="alerts_expires_at")

        await self.db.notification_receipts.create_index([("alert_id", ASCENDING)], unique=True, name="receipts_alert_unique")
        await self.db.notification_receipts.create_index([("emergency_id", ASCENDING), ("updated_at", DESCENDING)], name="receipts_emergency_updated")

        await self.db.emergency_vehicles.create_index([("vehicle_id", ASCENDING)], unique=True, name="emg_vehicles_id_unique")
        await self.db.user_consent.create_index([("vehicle_id", ASCENDING)], unique=True, name="consent_vehicle_unique")
        await self.db.web_push_subscriptions.create_index([("vehicle_id", ASCENDING)], unique=True, name="webpush_vehicle_unique")
        await self.db.audit_events.create_index([("created_at", DESCENDING)], name="audit_created_desc")
        await self.db.audit_events.create_index([("entity_id", ASCENDING), ("created_at", DESCENDING)], name="audit_entity_created")
        await self.db.research_experiments.create_index([("experiment_id", ASCENDING)], unique=True, name="research_exp_unique")

        await self.db.metrics.create_index([("simulation_run_id", ASCENDING), ("cycle_id", ASCENDING)], name="metrics_run_cycle")
        await self.db.metrics.create_index([("timestamp", DESCENDING)], name="metrics_timestamp")

        await self.db.acknowledgements.create_index([("alert_id", ASCENDING)], unique=True, name="ack_alert_unique")
        await self.db.acknowledgements.create_index([("vehicle_id", ASCENDING), ("acknowledged_at", DESCENDING)], name="ack_vehicle_time")

        await self.db.simulation_runs.create_index([("simulation_run_id", ASCENDING)], unique=True, name="sim_run_unique")
        self.indexes_initialized = True

    async def ping(self) -> bool:
        """Verify active MongoDB connectivity and attempt cooldown-throttled recovery if disconnected."""
        settings = get_settings()
        if self.db is None:
            now = time.monotonic()
            if (
                self._target_uri
                and now - self._last_reconnect_attempt >= settings.DB_RECONNECT_COOLDOWN_SEC
            ):
                return await self.connect(uri=self._target_uri, db_name=self._target_db)
            self.connected = False
            return False
        try:
            await self.db.command("ping")
            if not self.indexes_initialized:
                await self.ensure_indexes()
            self.connected = True
            self.last_error = None
            return True
        except Exception as exc:
            self.connected = False
            self.last_error = str(exc)
            now = time.monotonic()
            if (
                not self.is_mock_client
                and now - self._last_reconnect_attempt >= settings.DB_RECONNECT_COOLDOWN_SEC
            ):
                return await self.connect(uri=self._target_uri, db_name=self._target_db)
            return False

    async def disconnect(self) -> None:
        """Close Motor client gracefully."""
        if self.client is not None:
            close_fn = getattr(self.client, "close", None)
            if callable(close_fn):
                close_fn()
        self.client = None
        self.db = None
        self.connected = False
        self.indexes_initialized = False
        self.is_mock_client = False
        logger.info("MongoDB connection closed.")

    def require_db(self) -> AsyncIOMotorDatabase:
        """Return active database or raise RuntimeError if unavailable."""
        if self.db is None or not self.connected:
            raise RuntimeError(
                f"MongoDB is unavailable: {self.last_error or 'not connected'}"
            )
        return self.db


db_manager = DatabaseManager()
