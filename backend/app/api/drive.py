from datetime import datetime, timezone
from typing import Any, Dict
from fastapi import APIRouter, Depends, HTTPException, status
from pydantic import BaseModel
from app.services.drive_storage_service import drive_storage_service
from app.services.google_auth_service import google_auth_service
from app.security.token_manager import get_current_user
from app.utils.logging import logger

router = APIRouter(prefix="/api/drive", tags=["Google Drive Storage"])


class BackupPayload(BaseModel):
    backup_data: Dict[str, Any]
    folder_name: str = "Minimee"


@router.get("/status")
def get_drive_status(user_email: str = Depends(get_current_user)):
    """Returns Google Drive dedicated folder status, ID, and initialized JSON database files."""
    folder_id = google_auth_service.get_drive_folder_id(user_email)
    all_txns = drive_storage_service.get_all_transactions(user_email)
    budgets = drive_storage_service.get_all_budgets(user_email)

    return {
        "connected": bool(folder_id),
        "folder_name": drive_storage_service.folder_name,
        "folder_id": folder_id,
        "files": [
            {"filename": "profile.json", "status": "synced"},
            {"filename": "transactions.json", "status": "synced", "records_count": len(all_txns)},
            {"filename": "budgets.json", "status": "synced", "records_count": len(budgets)},
            {"filename": "recurring_payments.json", "status": "synced"},
            {"filename": "accounts.json", "status": "synced"},
            {"filename": "categories.json", "status": "synced"},
            {"filename": "settings.json", "status": "synced"},
        ],
    }


@router.post("/connect")
def connect_drive(user_email: str = Depends(get_current_user)):
    """Initializes or re-verifies the user's dedicated Google Drive folder."""
    result = drive_storage_service.initialize_user_storage(user_email)
    return {
        "status": "connected",
        **result,
    }


@router.post("/disconnect")
def disconnect_drive(user_email: str = Depends(get_current_user)):
    """
    Safely disconnects Google Drive. The application ceases accessing the user's data.
    Preserves the user's Drive folder and data intact.
    """
    google_auth_service.disconnect_drive(user_email)
    return {
        "status": "disconnected",
        "message": "Google Drive disconnected. Your financial files in Google Drive were preserved.",
    }


@router.post("/reset")
def reset_workspace(user_email: str = Depends(get_current_user)):
    """Recreates/resets user's finance workspace files to default structure."""
    res = drive_storage_service.reset_workspace(user_email)
    return {
        "status": "reset_completed",
        **res,
    }


@router.post("/backup")
def backup_local_database(payload: BackupPayload, user_email: str = Depends(get_current_user)):
    """
    Uploads the full local Minimee database snapshot (Profile, To-Dos, Money Tracker,
    Budgets, Recurring, Mail configs, Settings) to the user's personal Google Drive.
    """
    folder_id = drive_storage_service.get_or_create_finance_folder(user_email)
    envelope = {
        "app": "Minimee",
        "version": 1,
        "backed_up_at": datetime.now(timezone.utc).isoformat(),
        "account_email": user_email,
        "data": payload.backup_data,
    }
    ok = drive_storage_service.write_json_file(user_email, "minimee_backup.json", envelope)
    if not ok:
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail="Failed to write backup snapshot to Google Drive."
        )
    return {
        "status": "backed_up",
        "account_email": user_email,
        "folder_id": folder_id,
        "backed_up_at": envelope["backed_up_at"],
        "is_cloud_synced": not str(folder_id).startswith("local_folder_"),
    }


@router.get("/restore")
def restore_from_drive(user_email: str = Depends(get_current_user)):
    """
    Downloads the user's Minimee backup snapshot from Google Drive so a fresh
    installation can restore all local data seamlessly.
    """
    snapshot = drive_storage_service.read_json_file(user_email, "minimee_backup.json")
    if not snapshot or not isinstance(snapshot, dict) or "data" not in snapshot:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="No Minimee backup found in this Google Drive account yet."
        )
    return {
        "status": "restored",
        "account_email": user_email,
        "backed_up_at": snapshot.get("backed_up_at"),
        "backup_data": snapshot["data"],
    }
