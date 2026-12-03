import hmac
import time
import uuid
from typing import Optional
from fastapi import APIRouter, HTTPException, Depends, Query, status
from pydantic import BaseModel, EmailStr, Field
from app.services.google_auth_service import google_auth_service
from app.services.drive_storage_service import drive_storage_service
from app.services.mongo_service import (
    AccountAlreadyExistsError,
    AccountAlreadyLoggedInError,
    AccountAuthError,
    MongoUnavailableError,
    mongo_user_service,
)
from app.security.credential_encryption import credential_cipher
from app.security.token_manager import token_manager, get_current_user
from app.utils.logging import logger

router = APIRouter(prefix="/api/auth", tags=["Authentication & Google Connection"])

# Short-lived in-memory store for mobile OAuth polling (session_id -> result)
_PENDING_OAUTH_RESULTS: dict = {}


class AuthCallbackRequest(BaseModel):
    code: str
    state: Optional[str] = None


class DevLoginRequest(BaseModel):
    email: EmailStr = "user@example.com"
    name: str = "Demo User"


class AccountRegisterRequest(BaseModel):
    user_id: str = Field(..., min_length=3, max_length=100)
    password: str = Field(..., min_length=4, max_length=128)
    name: str = Field(..., min_length=1, max_length=100)
    device_id: str = Field(default="", max_length=128)


class AccountLoginRequest(BaseModel):
    user_id: str = Field(..., min_length=3, max_length=100)
    password: str = Field(..., min_length=1, max_length=128)
    device_id: str = Field(default="", max_length=128)
    force_login: bool = False


class AccountLogoutRequest(BaseModel):
    user_id: str = Field(..., min_length=1, max_length=100)
    device_id: str = Field(default="", max_length=128)


def _verify_encrypted_password(plain_password: str, encrypted_password: str) -> bool:
    if not encrypted_password:
        return False
    try:
        decrypted = credential_cipher.decrypt(encrypted_password)
        return hmac.compare_digest(decrypted, plain_password)
    except Exception:
        return False


@router.post("/register")
async def register_account(request: AccountRegisterRequest):
    """Create a new User ID + encrypted password account in MongoDB and mark logged in."""
    try:
        encrypted_pw = credential_cipher.encrypt(request.password)
        account = await mongo_user_service.register_account(
            user_id=request.user_id,
            encrypted_password=encrypted_pw,
            name=request.name,
            device_id=request.device_id,
        )
        jwt_token = token_manager.create_access_token(
            subject=account["user_id"],
            claims={
                "email": account["user_id"],
                "name": account["name"],
                "sub": account["user_id"],
                "session_id": account.get("session_id", ""),
            },
        )
        return {
            "status": "success",
            "access_token": jwt_token,
            "token_type": "bearer",
            "user": account,
        }
    except AccountAlreadyExistsError as e:
        raise HTTPException(status_code=status.HTTP_409_CONFLICT, detail=str(e))
    except MongoUnavailableError as e:
        raise HTTPException(status_code=status.HTTP_503_SERVICE_UNAVAILABLE, detail=str(e))


@router.post("/login")
async def login_account(request: AccountLoginRequest):
    """Authenticate User ID + password against MongoDB and block concurrent logins."""
    try:
        account = await mongo_user_service.login_account(
            user_id=request.user_id,
            password=request.password,
            device_id=request.device_id,
            verify_password_fn=_verify_encrypted_password,
            force_login=request.force_login,
        )
        jwt_token = token_manager.create_access_token(
            subject=account["user_id"],
            claims={
                "email": account["user_id"],
                "name": account["name"],
                "sub": account["user_id"],
                "session_id": account.get("session_id", ""),
            },
        )
        return {
            "status": "success",
            "access_token": jwt_token,
            "token_type": "bearer",
            "user": account,
        }
    except AccountAuthError as e:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail=str(e))
    except AccountAlreadyLoggedInError as e:
        raise HTTPException(status_code=status.HTTP_409_CONFLICT, detail=str(e))
    except MongoUnavailableError as e:
        raise HTTPException(status_code=status.HTTP_503_SERVICE_UNAVAILABLE, detail=str(e))


@router.post("/logout")
async def logout_account(request: AccountLogoutRequest):
    """Mark User ID as logged out in MongoDB so they can log in elsewhere. Requires internet."""
    try:
        await mongo_user_service.logout_account(
            user_id=request.user_id,
            device_id=request.device_id,
        )
        return {"status": "success", "is_logged_in": False}
    except MongoUnavailableError as e:
        raise HTTPException(status_code=status.HTTP_503_SERVICE_UNAVAILABLE, detail=str(e))


@router.get("/google/url")
def get_google_auth_url(
    state: Optional[str] = Query(None),
    purpose: str = Query("general"),
    return_url: Optional[str] = Query(None),
    login_hint: Optional[str] = Query(None),
):
    """Returns Google OAuth 2.0 authorization URL requesting Drive & Gmail minimal scopes."""
    import base64
    import json
    encoded_state = state
    session_id = uuid.uuid4().hex
    if not encoded_state:
        payload = {
            "purpose": purpose,
            "return_url": return_url or "http://localhost:3000",
            "session_id": session_id,
        }
        encoded_state = base64.urlsafe_b64encode(json.dumps(payload).encode()).decode()
    res = google_auth_service.get_authorization_url(encoded_state, login_hint=login_hint)
    res["session_id"] = session_id
    return res


@router.get("/google/poll")
def poll_google_oauth_result(session_id: str = Query(...)):
    """Allows mobile clients to poll for completed browser OAuth results."""
    now = time.time()
    # Prune stale entries older than 10 minutes
    stale = [k for k, v in _PENDING_OAUTH_RESULTS.items() if now - v.get("ts", 0) > 600]
    for k in stale:
        _PENDING_OAUTH_RESULTS.pop(k, None)

    result = _PENDING_OAUTH_RESULTS.pop(session_id, None)
    if not result:
        return {"status": "pending"}
    return {"status": "completed", **result}


@router.get("/google/callback")
async def handle_google_callback_get(code: str = Query(...), state: Optional[str] = Query(None)):
    """Handles browser GET redirect from Google OAuth consent flow."""
    try:
        import base64
        import json
        import urllib.parse
        from fastapi.responses import HTMLResponse

        purpose = "general"
        return_url = "http://localhost:3000"
        session_id = ""
        if state and state not in ("oauth_state", "dev"):
            try:
                decoded = json.loads(base64.urlsafe_b64decode(state.encode()).decode())
                purpose = decoded.get("purpose", "general")
                return_url = decoded.get("return_url", "http://localhost:3000")
                session_id = decoded.get("session_id", "")
            except Exception:
                pass

        token_info = google_auth_service.exchange_code_for_tokens(code)
        profile = token_info["user_info"]
        email = profile["email"]
        name = profile.get("name", "User")
        await mongo_user_service.record_user_login(profile, auth_method="google_oauth_get")
        folder_id = ""
        if purpose in ("drive_backup", "drive_restore", "drive_diary", "general"):
            folder_id = drive_storage_service.get_or_create_finance_folder(email)

        jwt_token = token_manager.create_access_token(
            subject=email,
            claims={"email": email, "name": name, "sub": profile.get("id", email)}
        )

        if session_id:
            _PENDING_OAUTH_RESULTS[session_id] = {
                "token": jwt_token,
                "email": email,
                "name": name,
                "folder_id": str(folder_id or ""),
                "purpose": purpose,
                "ts": time.time(),
            }

        separator = "&" if "?" in return_url else "?"
        params = urllib.parse.urlencode({
            "token": jwt_token,
            "email": email,
            "name": name,
            "folder_id": str(folder_id or ""),
            "oauth_purpose": purpose,
        })
        app_url = f"{return_url.rstrip('/')}/{separator}{params}"

        purpose_label = (
            "Gmail Sync account connected"
            if purpose == "gmail_sync"
            else (
                "Google Drive connected for Memories Diary"
                if purpose == "drive_diary"
                else "Google Drive backup account connected"
            )
        )

        if return_url == "mobile_app":
            action_html = '<p>You can now switch back to the <strong>Minimee</strong> app — your account is ready!</p>'
        else:
            action_html = f'''<p>Returning you back to <strong>Minimee</strong> cleanly...</p>
    <a href="{app_url}" id="return-btn" class="btn">Return to Minimee</a>
  <script>
    setTimeout(function() {{
      window.location.href = "{app_url}";
    }}, 800);
  </script>'''

        html_content = f"""<!DOCTYPE html>
<html>
<head>
  <title>Account Connected - Minimee</title>
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <style>
    body {{ font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif; display: flex; align-items: center; justify-content: center; height: 100vh; margin: 0; background-color: #FAF9FE; color: #1e293b; }}
    .card {{ background: white; padding: 2rem 2.5rem; border-radius: 1.5rem; box-shadow: 0 12px 30px -5px rgba(91,79,233,0.12); max-width: 460px; width: 90%; text-align: center; border: 1px solid #ece9fa; }}
    .icon {{ width: 64px; height: 64px; background: #ecfdf5; color: #059669; border-radius: 50%; display: flex; align-items: center; justify-content: center; margin: 0 auto 1.25rem; font-size: 32px; }}
    h1 {{ font-size: 1.4rem; margin-bottom: 0.5rem; color: #0f172a; }}
    p {{ color: #64748b; font-size: 0.95rem; line-height: 1.5; margin-bottom: 1.5rem; }}
    .user-pill {{ display: inline-flex; align-items: center; gap: 8px; background: #f3f0ff; color: #5b4fe9; padding: 6px 14px; border-radius: 9999px; font-weight: 600; font-size: 0.9rem; margin-bottom: 1.25rem; }}
    .btn {{ display: block; width: 100%; padding: 0.85rem; background: #5B4FE9; color: white; text-decoration: none; border-radius: 0.75rem; font-weight: 600; box-sizing: border-box; transition: background 0.2s; }}
    .btn:hover {{ background: #483cd4; }}
  </style>
</head>
<body>
  <div class="card">
    <div class="icon">✓</div>
    <h1>{purpose_label}!</h1>
    <div class="user-pill">{name} ({email})</div>
    {action_html}
  </div>
</body>
</html>"""
        return HTMLResponse(content=html_content)
    except Exception as e:
        logger.error("OAuth browser callback failed: %s", str(e))
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Google authentication failed: {str(e)}"
        )


@router.post("/google/callback")
async def handle_google_callback(request: AuthCallbackRequest):
    """
    Exchanges OAuth authorization code for Google access/refresh tokens.
    Initializes user session, sets up Drive folder, and returns JWT session token.
    """
    try:
        token_info = google_auth_service.exchange_code_for_tokens(request.code)
        profile = token_info["user_info"]
        email = profile["email"]

        await mongo_user_service.record_user_login(profile, auth_method="google_oauth_post")

        # Initialize dedicated Drive folder and JSON files
        drive_storage_service.initialize_user_storage(email, profile)

        # Generate JWT Bearer token for mobile frontend
        jwt_token = token_manager.create_access_token(
            subject=email,
            claims={"email": email, "name": profile.get("name", "User"), "sub": profile.get("id", email)}
        )

        return {
            "status": "success",
            "access_token": jwt_token,
            "token_type": "bearer",
            "user": profile,
            "drive_connected": True,
        }
    except Exception as e:
        logger.error("OAuth callback processing failed: %s", str(e))
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Google authentication failed: {str(e)}"
        )


@router.post("/dev-login")
def dev_login(request: DevLoginRequest):
    """
    Convenience endpoint for local frontend/testing environments.
    Seeds user session, initializes dedicated JSON workspace, and returns JWT token.
    """
    email = request.email.strip().lower()
    profile = {
        "id": f"dev_usr_{email.replace('@', '_').replace('.', '_')}",
        "email": email,
        "name": request.name,
        "picture": "https://api.dicebear.com/7.x/avataaars/svg?seed=finance",
    }

    # Store simulated credentials
    google_auth_service.store_user_tokens(
        email=email,
        access_token="mock_dev_access_token",
        refresh_token="mock_dev_refresh_token",
        profile=profile,
    )

    # Initialize dedicated Drive database files
    init_res = drive_storage_service.initialize_user_storage(email, profile)
    mongo_user_service.record_user_login_sync(profile, auth_method="dev_login")

    jwt_token = token_manager.create_access_token(
        subject=email,
        claims={"email": email, "name": profile["name"], "sub": profile["id"]}
    )

    return {
        "status": "success",
        "access_token": jwt_token,
        "token_type": "bearer",
        "user": profile,
        "drive_folder_id": init_res.get("folder_id"),
        "drive_connected": True,
        "message": "Connected to personal finance workspace",
    }


@router.get("/session")
async def verify_active_session(current_user=Depends(get_current_user)):
    """Lightweight endpoint to confirm the caller's session is still active."""
    return {"status": "active", "user_id": current_user.user_id}


@router.get("/me")
def get_current_user_profile(user_email: str = Depends(get_current_user)):
    """Returns authenticated user's profile and active connection statuses."""
    status_data = google_auth_service.get_user_status(user_email)
    settings_obj = drive_storage_service.get_user_settings(user_email)
    return {
        **status_data,
        "settings": settings_obj.model_dump(),
    }
