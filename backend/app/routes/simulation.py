"""Deterministic traffic simulation control routes."""

from __future__ import annotations

from typing import Optional

from fastapi import APIRouter, Body, HTTPException

from app.models import SimulationScenarioRequest
from app.security import require_session
from app.simulator import sim_controller

router = APIRouter(prefix="/api/sim", tags=["Simulation"])


@router.post("/scenario", dependencies=[require_session(allowed_roles=["emergency", "researcher"])])
async def start_simulation_scenario(
    req: Optional[SimulationScenarioRequest] = Body(default=None),
) -> dict:
    try:
        return await sim_controller.start(req or SimulationScenarioRequest())
    except ValueError as exc:
        raise HTTPException(status_code=409, detail=str(exc)) from exc
    except RuntimeError as exc:
        raise HTTPException(status_code=503, detail=str(exc)) from exc


@router.post("/spawn", dependencies=[require_session(allowed_roles=["emergency", "researcher"])])
async def spawn_simulation_alias(
    req: Optional[SimulationScenarioRequest] = Body(default=None),
) -> dict:
    """Alias for /api/sim/scenario supporting live indoor demo spawn."""
    try:
        return await sim_controller.start(req or SimulationScenarioRequest())
    except ValueError as exc:
        raise HTTPException(status_code=409, detail=str(exc)) from exc
    except RuntimeError as exc:
        raise HTTPException(status_code=503, detail=str(exc)) from exc


@router.post("/stop", dependencies=[require_session(allowed_roles=["emergency", "researcher"])])
async def stop_simulation() -> dict:
    return await sim_controller.stop()


@router.post("/pause", dependencies=[require_session(allowed_roles=["emergency", "researcher"])])
async def pause_simulation() -> dict:
    try:
        return sim_controller.pause()
    except ValueError as exc:
        raise HTTPException(status_code=409, detail=str(exc)) from exc


@router.post("/resume", dependencies=[require_session(allowed_roles=["emergency", "researcher"])])
async def resume_simulation() -> dict:
    try:
        return sim_controller.resume()
    except ValueError as exc:
        raise HTTPException(status_code=409, detail=str(exc)) from exc


@router.get("/status", dependencies=[require_session()])
async def get_simulation_status() -> dict:
    return sim_controller.status()
