"""Research metrics summary and CSV export routes."""

from __future__ import annotations

from pathlib import Path
from typing import Optional

from fastapi import APIRouter, Depends, HTTPException, Query
from fastapi.responses import FileResponse

from app.metrics import metrics_collector
from app.security import Principal, authorize, require_principal

router = APIRouter(prefix="/api/metrics", tags=["Metrics"])


@router.get("/summary")
async def get_metrics_summary(source: Optional[str] = Query(default=None), principal: Principal | None = Depends(require_principal)) -> dict:
    authorize(principal, "operator")
    return await metrics_collector.get_summary(source=source)


@router.get("/export/{filename}")
async def download_metrics_csv(filename: str, principal: Principal | None = Depends(require_principal)) -> FileResponse:
    authorize(principal, "operator")
    safe_name = Path(filename).name
    target = metrics_collector.export_dir / safe_name
    if not target.exists() or target.suffix.lower() != ".csv":
        raise HTTPException(status_code=404, detail=f"CSV export '{safe_name}' not found.")
    return FileResponse(path=str(target), media_type="text/csv", filename=safe_name)
