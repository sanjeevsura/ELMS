"""FastAPI application entrypoint for Smart Emergency Lane Management System (ELMS)."""

from __future__ import annotations

import logging
from contextlib import asynccontextmanager
from pathlib import Path

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

from app.config import get_settings
from app.database import db_manager
from app.routes import alerts, emergency, metrics, simulation, vehicles, websocket
from app.services.corridor_service import corridor_service
from app.simulator import sim_controller
from app.utils.time_utils import utc_iso
from app.websocket_manager import ws_manager

settings = get_settings()

Path(settings.LOG_DIR).mkdir(parents=True, exist_ok=True)
logging.basicConfig(
    level=getattr(logging, settings.LOG_LEVEL.upper(), logging.INFO),
    format="%(asctime)s | %(levelname)s | %(name)s | %(message)s",
)
logger = logging.getLogger("elms.main")


@asynccontextmanager
async def lifespan(app: FastAPI):
    """Initialize MongoDB connection and geospatial indexes on startup; clean shutdown."""
    if not db_manager.connected:
        await db_manager.connect()
    corridor_service.notifier.initialize_fcm()
    yield
    await sim_controller.stop()
    await db_manager.disconnect()


app = FastAPI(
    title=settings.APP_NAME,
    version=settings.APP_VERSION,
    description="Real-Time Emergency Corridor Allocation and Minimum-Intervention Driver Guidance Platform",
    lifespan=lifespan,
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=settings.cors_origins_list,
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

app.include_router(emergency.router)
app.include_router(vehicles.router)
app.include_router(alerts.router)
app.include_router(metrics.router)
app.include_router(simulation.router)
app.include_router(websocket.router)


@app.get("/health", tags=["Health"])
async def health_check() -> dict:
    """Report application, MongoDB connectivity, index initialization, and WebSocket status."""
    db_ok = await db_manager.ping()
    return {
        "status": "ok" if db_ok else "degraded",
        "app": settings.APP_NAME,
        "version": settings.APP_VERSION,
        "schema_version": settings.SCHEMA_VERSION,
        "timestamp": utc_iso(),
        "database": {
            "connected": db_ok,
            "database_name": settings.DATABASE_NAME,
            "indexes_initialized": db_manager.indexes_initialized,
            "error": db_manager.last_error,
        },
        "notifications": {
            **corridor_service.notifier.status(),
            "websocket_active": ws_manager.active_counts(),
        },
        "simulation": sim_controller.status(),
    }


if __name__ == "__main__":
    import uvicorn

    uvicorn.run(
        "app.main:app",
        host=settings.HOST,
        port=settings.PORT,
        reload=False,
    )
