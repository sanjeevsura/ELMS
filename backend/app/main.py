"""FastAPI application entrypoint for Smart Emergency Lane Management System (ELMS)."""

from __future__ import annotations

import logging
from contextlib import asynccontextmanager
from logging.handlers import RotatingFileHandler
from pathlib import Path

from fastapi import FastAPI, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse
from fastapi.staticfiles import StaticFiles

from app.config import get_settings
from app.database import db_manager
from app.routes import admin, alerts, auth, emergency, facilities, metrics, research, simulation, vehicles, websocket
from app.security import rate_limiter
from app.services.corridor_service import corridor_service
from app.simulator import sim_controller
from app.utils.time_utils import utc_iso
from app.websocket_manager import ws_manager

settings = get_settings()

log_dir = Path(settings.LOG_DIR)
log_dir.mkdir(parents=True, exist_ok=True)
log_file = log_dir / "elms_backend.log"

handlers = [
    logging.StreamHandler(),
    RotatingFileHandler(str(log_file), maxBytes=5 * 1024 * 1024, backupCount=3, encoding="utf-8"),
]
logging.basicConfig(
    level=getattr(logging, settings.LOG_LEVEL.upper(), logging.INFO),
    format="%(asctime)s | %(levelname)s | %(name)s | %(message)s",
    handlers=handlers,
    force=True,
)
logger = logging.getLogger("elms.main")


@asynccontextmanager
async def lifespan(app: FastAPI):
    """Initialize MongoDB connection (bounded timeout) & FCM cleanly; graceful shutdown."""
    if not db_manager.connected:
        ok = await db_manager.connect()
        if not ok:
            logger.critical(
                "Startup proceeded in UNAVAILABLE state because MongoDB is unreachable: %s",
                db_manager.last_error,
            )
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


@app.middleware("http")
async def rate_limit_middleware(request: Request, call_next):
    client_ip = request.client.host if request.client else "unknown"
    if not rate_limiter.check(client_ip):
        return JSONResponse(
            status_code=429,
            content={"detail": "Rate limit exceeded. Please slow down telemetry requests."},
        )
    return await call_next(request)


cors_origins = settings.cors_origins_list
app.add_middleware(
    CORSMiddleware,
    allow_origins=cors_origins,
    allow_credentials=(cors_origins != ["*"]),
    allow_methods=["*"],
    allow_headers=["*"],
)

app.include_router(auth.router)
app.include_router(emergency.router)
app.include_router(facilities.router)
app.include_router(vehicles.router)
app.include_router(alerts.router)
app.include_router(metrics.router)
app.include_router(simulation.router)
app.include_router(admin.router)
app.include_router(research.router)
app.include_router(websocket.router)

# Serve optional ELMS CONTROL and ELMS WEB modules from the authoritative backend
_repo_root = Path(__file__).resolve().parents[2]
_control_dir = _repo_root / "elms_control"
_web_dir = _repo_root / "elms_web"
if _control_dir.exists():
    app.mount("/control", StaticFiles(directory=str(_control_dir), html=True), name="elms_control")
if _web_dir.exists():
    app.mount("/web", StaticFiles(directory=str(_web_dir), html=True), name="elms_web")


@app.get("/health/live", tags=["Health"])
async def health_live() -> dict:
    """Process liveness endpoint (returns 200 if FastAPI event loop is responsive)."""
    return {
        "status": "alive",
        "alive": True,
        "app": settings.APP_NAME,
        "version": settings.APP_VERSION,
        "timestamp": utc_iso(),
    }


@app.get("/health/ready", tags=["Health"])
async def health_ready() -> JSONResponse:
    """Readiness probe (returns 503 whenever required MongoDB services are unavailable)."""
    db_ok = await db_manager.ping()
    ready = db_ok and db_manager.indexes_initialized
    payload = {
        "status": "ready" if ready else "unhealthy",
        "ready": ready,
        "timestamp": utc_iso(),
        "database": {
            "connected": db_ok,
            "indexes_initialized": db_manager.indexes_initialized,
            "error": db_manager.last_error if not db_ok else None,
        },
    }
    return JSONResponse(status_code=200 if ready else 503, content=payload)


@app.get("/health", tags=["Health"])
async def health_check() -> JSONResponse:
    """Comprehensive health status; strictly returns 503 unhealthy if MongoDB is down."""
    db_ok = await db_manager.ping()
    healthy = db_ok and db_manager.indexes_initialized
    payload = {
        "status": "ok" if healthy else "unhealthy",
        "app": settings.APP_NAME,
        "version": settings.APP_VERSION,
        "schema_version": settings.SCHEMA_VERSION,
        "timestamp": utc_iso(),
        "database": {
            "connected": db_ok,
            "database_name": settings.DATABASE_NAME,
            "indexes_initialized": db_manager.indexes_initialized,
            "error": db_manager.last_error if not db_ok else None,
        },
        "notifications": {
            **corridor_service.notifier.status(),
            "websocket_active": ws_manager.active_counts(),
        },
        "simulation": sim_controller.status(),
    }
    return JSONResponse(status_code=200 if healthy else 503, content=payload)


if __name__ == "__main__":
    import uvicorn

    uvicorn.run(
        "app.main:app",
        host=settings.HOST,
        port=settings.PORT,
        reload=False,
    )
