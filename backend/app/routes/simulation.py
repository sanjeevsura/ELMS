"""Deterministic traffic simulation control routes."""

from __future__ import annotations

from typing import Optional

from fastapi import APIRouter, Body, Depends, HTTPException

from app.models import SimulationScenarioRequest
from app.simulator import sim_controller
from app.security import Principal, authorize, guard_simulation, require_principal

async def authorize_simulation(principal: Principal | None = Depends(require_principal)) -> None:
    authorize(principal, "operator")
    guard_simulation()


router = APIRouter(prefix="/api/sim", tags=["Simulation"], dependencies=[Depends(authorize_simulation)])


@router.post("/scenario")
async def start_simulation_scenario(
    req: Optional[SimulationScenarioRequest] = Body(default=None),
) -> dict:
    try:
        return await sim_controller.start(req or SimulationScenarioRequest())
    except ValueError as exc:
        raise HTTPException(status_code=409, detail=str(exc)) from exc
    except RuntimeError as exc:
        raise HTTPException(status_code=503, detail=str(exc)) from exc


@router.post("/spawn")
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


@router.post("/stop")
async def stop_simulation() -> dict:
    return await sim_controller.stop()


@router.post("/pause")
async def pause_simulation() -> dict:
    try:
        return sim_controller.pause()
    except ValueError as exc:
        raise HTTPException(status_code=409, detail=str(exc)) from exc


@router.post("/resume")
async def resume_simulation() -> dict:
    try:
        return sim_controller.resume()
    except ValueError as exc:
        raise HTTPException(status_code=409, detail=str(exc)) from exc


@router.get("/status")
async def get_simulation_status() -> dict:
    return sim_controller.status()
