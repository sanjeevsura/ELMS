"""FastAPI application entrypoint for Smart Emergency Lane Management System (ELMS)."""

from __future__ import annotations

import logging
from contextlib import asynccontextmanager
from pathlib import Path

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse

from app.config import get_settings
from app.database import db_manager
from app.routes import alerts, emergency, metrics, simulation, vehicles, websocket
from app.services.corridor_service import corridor_service
from app.simulator import sim_controller
from app.security import auth_enabled, validate_security_configuration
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
    validate_security_configuration()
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
    # Avoid serving the interactive API explorer on the hosted staging URL.
    docs_url=None if settings.APP_ENV == "staging" else "/docs",
    redoc_url=None if settings.APP_ENV == "staging" else "/redoc",
    openapi_url=None if settings.APP_ENV == "staging" else "/openapi.json",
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
    if auth_enabled():
        # Keep the public readiness endpoint useful without disclosing database
        # names, diagnostic errors, credential paths, or active mission IDs.
        return {
            "status": "ok" if db_ok else "degraded",
            "app": settings.APP_NAME,
            "version": settings.APP_VERSION,
            "schema_version": settings.SCHEMA_VERSION,
            "timestamp": utc_iso(),
            "database": {"connected": db_ok, "indexes_initialized": db_manager.indexes_initialized},
            "authentication_required": True,
            "deployment_mode": settings.APP_ENV,
            "road_use_validated": False,
        }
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


@app.get("/ready", tags=["Health"])
async def readiness() -> JSONResponse:
    """Return only readiness, never database credentials or operational data."""
    ready = await db_manager.ping() and db_manager.indexes_initialized
    return JSONResponse({"status": "ready" if ready else "not_ready"},
                        status_code=200 if ready else 503)


if __name__ == "__main__":
    import uvicorn

    uvicorn.run(
        "app.main:app",
        host=settings.HOST,
        port=settings.PORT,
        reload=False,
    )
