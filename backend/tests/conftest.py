"""Pytest fixtures providing an isolated mock MongoDB database for ELMS backend tests."""

import sys
from pathlib import Path

import pytest
import pytest_asyncio
from mongomock_motor import AsyncMongoMockClient

# Ensure backend root is importable
BACKEND_ROOT = Path(__file__).resolve().parents[1]
if str(BACKEND_ROOT) not in sys.path:
    sys.path.insert(0, str(BACKEND_ROOT))

from app.database import db_manager
from app.engine import engine
from app.metrics import metrics_collector
from app.simulator import sim_controller


@pytest_asyncio.fixture
async def isolated_db(tmp_path):
    """Provide a fresh isolated mock MongoDB database and clean global state per test."""
    metrics_collector.export_dir = tmp_path / "exports"
    metrics_collector.export_dir.mkdir(parents=True, exist_ok=True)
    metrics_collector._in_memory_cache.clear()
    metrics_collector._ack_cache.clear()
    metrics_collector._cycle_counter = 0
    engine.gps_filter.reset()

    mock_client = AsyncMongoMockClient()
    await db_manager.connect(db_name="elms_test_db", client_override=mock_client)
    yield db_manager
    await sim_controller.stop()
    await db_manager.disconnect()
