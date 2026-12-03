from typing import Any, Dict, List, Optional
from fastapi import APIRouter, Depends, Query
from pydantic import BaseModel, Field
from app.services.drive_storage_service import drive_storage_service
from app.security.token_manager import get_current_user

router = APIRouter(prefix="/api/logs", tags=["Ingestion & LLM Audit Logs"])


class AppendLogsRequest(BaseModel):
    entries: List[Dict[str, Any]] = Field(default_factory=list)


@router.get("")
def get_ingestion_logs(
    source: Optional[str] = Query(None),
    limit: int = Query(500, ge=1, le=500),
    user_email: str = Depends(get_current_user),
):
    """Returns up to 500 recent Email/SMS read & LLM audit log entries."""
    source = source if isinstance(source, str) else None
    limit = limit if isinstance(limit, int) else 500
    logs = drive_storage_service.get_ingestion_logs(user_email)
    if source:
        logs = [l for l in logs if (l.get("source") or "").lower() == source.lower()]
    return {
        "total": len(logs),
        "max_capacity": drive_storage_service.MAX_INGESTION_LOGS,
        "logs": logs[:limit],
    }


@router.post("")
def append_ingestion_logs(
    payload: AppendLogsRequest,
    user_email: str = Depends(get_current_user),
):
    logs = drive_storage_service.append_ingestion_logs(user_email, payload.entries)
    return {"total": len(logs), "max_capacity": drive_storage_service.MAX_INGESTION_LOGS}


@router.delete("")
def clear_ingestion_logs(user_email: str = Depends(get_current_user)):
    drive_storage_service.clear_ingestion_logs(user_email)
    return {"status": "cleared", "total": 0}
