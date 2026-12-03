from fastapi import APIRouter, Depends, HTTPException, status
from app.schemas.sms_schema import SmsIngestRequest, SmsIngestResult, ConfirmSmsBankRequest
from app.services.drive_storage_service import drive_storage_service
from app.services.sms_service import sms_service
from app.security.token_manager import get_current_user

router = APIRouter(prefix="/api/sms", tags=["SMS Transaction Ingestion"])


@router.get("/senders")
def list_sms_sender_mappings(user_email: str = Depends(get_current_user)):
    """Returns confirmed SMS core-code/sender -> bank account mappings."""
    mappings = drive_storage_service.get_sms_senders(user_email)
    return {"mappings": mappings, "count": len(mappings)}


@router.post("/senders/confirm")
def confirm_sms_sender_bank(
    payload: ConfirmSmsBankRequest,
    user_email: str = Depends(get_current_user),
):
    """Confirms first-time SMS sender header -> bank account name mapping."""
    core_code = (payload.core_code or sms_service.extract_sms_core_code(payload.sender)).strip().upper()
    bank_name = payload.bank_account_name.strip()
    if not bank_name:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Bank account name is required.")

    if payload.initial_balance is not None:
        drive_storage_service.upsert_account(user_email, name=bank_name, balance=payload.initial_balance)
    else:
        drive_storage_service.ensure_account_exists(user_email, bank_name)

    mappings = drive_storage_service.upsert_sms_sender(user_email, core_code, bank_name)
    return {
        "status": "confirmed",
        "core_code": core_code,
        "bank_account_name": bank_name,
        "mappings": mappings,
    }


@router.delete("/senders/{sender_code}")
def delete_sms_sender_mapping(sender_code: str, user_email: str = Depends(get_current_user)):
    ok = drive_storage_service.delete_sms_sender(user_email, sender_code)
    if not ok:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="SMS sender mapping not found.")
    return {"status": "deleted", "sender_code": sender_code}


@router.post("/ingest", response_model=SmsIngestResult)
def ingest_sms_messages(
    payload: SmsIngestRequest,
    user_email: str = Depends(get_current_user),
):
    """
    Filters SMS by transactional naming format (e.g. AX-ICICIT-S),
    blocks OTP/password messages from reaching the LLM, detects bank names
    from headers, and extracts transactions + audit logs.
    """
    return sms_service.ingest_sms_messages(user_email, payload)
