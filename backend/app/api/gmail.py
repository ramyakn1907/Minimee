from fastapi import APIRouter, Depends, HTTPException, status
from app.services.drive_storage_service import drive_storage_service
from app.services.gmail_service import gmail_service
from app.services.google_auth_service import google_auth_service
from app.models.user_settings import AllowedSender
from app.schemas.gmail_schema import (
    AddSenderRequest,
    UpdateSenderRequest,
    ToggleSenderRequest,
    SenderListResponse,
    SyncGmailRequest,
    SyncGmailResult,
    TestSenderRequest,
    TestSenderResult,
)
from app.security.token_manager import get_current_user

router = APIRouter(prefix="/api/gmail", tags=["Gmail Allowlist & Ingestion"])


@router.get("/senders", response_model=SenderListResponse)
def get_allowed_senders(user_email: str = Depends(get_current_user)):
    settings_obj = drive_storage_service.get_user_settings(user_email)
    user_status = google_auth_service.get_user_status(user_email)
    safe_query = gmail_service.construct_safe_query(settings_obj.gmail_allowed_senders)

    return SenderListResponse(
        gmail_connected=user_status.get("gmail_connected", True),
        allowed_senders=settings_obj.gmail_allowed_senders,
        safe_query=safe_query,
    )


@router.post("/senders")
def add_allowed_sender(request: AddSenderRequest, user_email: str = Depends(get_current_user)):
    """Adds a trusted sender email address mapped to a bank account name."""
    settings_obj = drive_storage_service.get_user_settings(user_email)
    clean_email = request.email.strip().lower()

    for s in settings_obj.gmail_allowed_senders:
        if s.email.lower() == clean_email:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=f"Sender '{clean_email}' is already in your allowlist.",
            )

    bank_name = (request.bank_account_name or request.display_name or "").strip()
    if not bank_name:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Each sender mail ID must be mapped with a bank account name.",
        )

    drive_storage_service.ensure_account_exists(user_email, bank_name)

    new_sender = AllowedSender(
        email=clean_email,
        display_name=request.display_name or bank_name,
        bank_account_name=bank_name,
        enabled=True,
    )
    settings_obj.gmail_allowed_senders.append(new_sender)
    drive_storage_service.update_user_settings(user_email, settings_obj)

    return {
        "status": "added",
        "sender": new_sender.model_dump(),
        "total_senders": len(settings_obj.gmail_allowed_senders),
    }


@router.put("/senders/{sender_id}")
def update_allowed_sender(
    sender_id: str,
    request: UpdateSenderRequest,
    user_email: str = Depends(get_current_user),
):
    """Updates sender display name, mapped bank account name, or enabled flag."""
    settings_obj = drive_storage_service.get_user_settings(user_email)
    target = None
    for s in settings_obj.gmail_allowed_senders:
        if s.id == sender_id or s.email.lower() == sender_id.lower():
            if request.bank_account_name is not None:
                clean_bank = request.bank_account_name.strip()
                if not clean_bank:
                    raise HTTPException(
                        status_code=status.HTTP_400_BAD_REQUEST,
                        detail="Bank account name cannot be empty.",
                    )
                s.bank_account_name = clean_bank
                drive_storage_service.ensure_account_exists(user_email, clean_bank)
            if request.display_name is not None and request.display_name.strip():
                s.display_name = request.display_name.strip()
            if request.enabled is not None:
                s.enabled = request.enabled
            target = s
            break

    if not target:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Sender not found.")

    drive_storage_service.update_user_settings(user_email, settings_obj)
    return {"status": "updated", "sender": target.model_dump()}


@router.delete("/senders/{sender_id}")
def remove_allowed_sender(sender_id: str, user_email: str = Depends(get_current_user)):
    settings_obj = drive_storage_service.get_user_settings(user_email)
    orig_count = len(settings_obj.gmail_allowed_senders)

    settings_obj.gmail_allowed_senders = [
        s for s in settings_obj.gmail_allowed_senders
        if s.id != sender_id and s.email.lower() != sender_id.lower()
    ]

    if len(settings_obj.gmail_allowed_senders) == orig_count:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Sender address not found in allowlist.",
        )

    drive_storage_service.update_user_settings(user_email, settings_obj)
    return {"status": "removed", "sender_id": sender_id}


@router.patch("/senders/{sender_id}/toggle")
def toggle_allowed_sender(sender_id: str, request: ToggleSenderRequest, user_email: str = Depends(get_current_user)):
    settings_obj = drive_storage_service.get_user_settings(user_email)
    found = False
    for s in settings_obj.gmail_allowed_senders:
        if s.id == sender_id or s.email.lower() == sender_id.lower():
            s.enabled = request.enabled
            found = True
            break

    if not found:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Sender not found.")

    drive_storage_service.update_user_settings(user_email, settings_obj)
    return {"status": "updated", "sender_id": sender_id, "enabled": request.enabled}


@router.post("/test-sender", response_model=TestSenderResult)
def test_sender_content(request: TestSenderRequest, user_email: str = Depends(get_current_user)):
    return gmail_service.test_sender_connection(
        user_email=user_email,
        sender_email=request.sender_email,
        sample_size=request.sample_size,
    )


@router.post("/sync", response_model=SyncGmailResult)
def sync_gmail_transactions(request: SyncGmailRequest, user_email: str = Depends(get_current_user)):
    return gmail_service.sync_transactions_from_gmail(
        user_email=user_email,
        lookback_days=request.lookback_days,
        after_timestamp_ms=request.after_timestamp_ms,
        max_results=request.max_results,
        only_unread=request.only_unread,
        allowed_senders_override=request.allowed_senders,
        sender_bank_map_override=request.sender_bank_map,
        user_bank_accounts_override=request.user_bank_accounts,
        user_categories_override=request.user_categories,
        pending_returns_override=request.pending_returns,
        groq_api_key_override=request.groq_api_key,
        existing_transactions_override=request.existing_transactions,
    )


@router.post("/disconnect")
def disconnect_gmail(user_email: str = Depends(get_current_user)):
    google_auth_service.disconnect_gmail(user_email)
    return {"status": "disconnected", "message": "Gmail integration disconnected."}
