from fastapi import APIRouter, Depends, HTTPException, status
from app.schemas.ai_schema import (
    GroqConfigureRequest,
    GroqStatusResponse,
    GroqTestRequest,
    GroqTestResponse,
)
from app.services.groq_service import groq_service
from app.services.drive_storage_service import drive_storage_service
from app.security.credential_encryption import credential_cipher
from app.security.token_manager import get_current_user
from app.utils.logging import logger

router = APIRouter(prefix="/api/ai", tags=["AI Configuration (Groq BYOK)"])


@router.get("/status", response_model=GroqStatusResponse)
def get_groq_status(user_email: str = Depends(get_current_user)):
    """
    Returns AI configuration status.
    Privacy guarantee: Never returns the plain API key, only a masked preview.
    """
    settings_data = drive_storage_service.get_settings(user_email)
    encrypted_key = settings_data.get("groq_api_key_encrypted")
    model = settings_data.get("groq_model", "openai/gpt-oss-20b")

    if not encrypted_key:
        return GroqStatusResponse(
            is_configured=False,
            model=model,
            key_preview=None,
            tested_working=False,
            message="No Groq key configured. Deterministic parsing and manual categorization active."
        )

    try:
        decrypted = credential_cipher.decrypt(encrypted_key)
        # Safe preview: e.g. "gsk_...3f2A"
        preview = f"{decrypted[:4]}...{decrypted[-4:]}" if len(decrypted) > 8 else "***"
        return GroqStatusResponse(
            is_configured=True,
            model=model,
            key_preview=preview,
            tested_working=True,
            message="Groq BYOK is securely configured and active."
        )
    except Exception:
        return GroqStatusResponse(
            is_configured=False,
            model=model,
            key_preview=None,
            tested_working=False,
            message="Stored key could not be decrypted."
        )


@router.post("/configure", response_model=GroqStatusResponse)
def configure_groq_key(
    payload: GroqConfigureRequest,
    user_email: str = Depends(get_current_user)
):
    """
    Saves and tests the user's own Groq API key (Bring Your Own Key).
    The key is encrypted before persisting to the user's dedicated Drive settings.
    """
    raw_key = payload.api_key.strip()
    model = payload.model or "openai/gpt-oss-20b"

    # Step 1: Test key with Groq API
    test_result = groq_service.test_api_key(raw_key, model=model)
    if not test_result.get("valid"):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Groq API key verification failed: {test_result.get('message')}"
        )

    # Step 2: Encrypt key
    encrypted_key = credential_cipher.encrypt(raw_key)

    # Step 3: Save to user's personal Google Drive settings.json
    settings_data = drive_storage_service.get_settings(user_email)
    settings_data["groq_api_key_encrypted"] = encrypted_key
    settings_data["groq_model"] = model
    settings_data["use_groq_ai"] = True
    drive_storage_service.save_settings(user_email, settings_data)

    preview = f"{raw_key[:4]}...{raw_key[-4:]}" if len(raw_key) > 8 else "***"

    return GroqStatusResponse(
        is_configured=True,
        model=model,
        key_preview=preview,
        tested_working=True,
        message="Groq API key verified and stored securely in your private settings."
    )


@router.post("/test", response_model=GroqTestResponse)
def test_groq_key(
    payload: GroqTestRequest,
    user_email: str = Depends(get_current_user)
):
    """Tests the supplied key, or tests the user's stored encrypted key if none provided."""
    target_key = payload.api_key
    if not target_key:
        settings_data = drive_storage_service.get_settings(user_email)
        encrypted_key = settings_data.get("groq_api_key_encrypted")
        if not encrypted_key:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="No key provided and no Groq key configured in your settings."
            )
        try:
            target_key = credential_cipher.decrypt(encrypted_key)
        except Exception:
            raise HTTPException(
                status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
                detail="Failed to decrypt stored Groq key."
            )

    result = groq_service.test_api_key(target_key)
    return GroqTestResponse(
        success=result["valid"],
        model=result.get("model", "openai/gpt-oss-20b"),
        error_message=result.get("message") if not result["valid"] else None
    )


@router.delete("/key")
def remove_groq_key(user_email: str = Depends(get_current_user)):
    """Removes user's Groq key from their private settings."""
    settings_data = drive_storage_service.get_settings(user_email)
    settings_data["groq_api_key_encrypted"] = None
    settings_data["use_groq_ai"] = False
    drive_storage_service.save_settings(user_email, settings_data)
    return {"status": "removed", "message": "Groq API key removed. Falling back to deterministic parsing."}
