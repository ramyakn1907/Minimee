import json
import os
from typing import Dict, Any, Optional
from google.oauth2.credentials import Credentials
try:
    from google_auth_oauthlib.flow import Flow
except ImportError:
    Flow = None
from google.auth.transport.requests import Request
from googleapiclient.discovery import build
from app.config import settings
from app.security.credential_encryption import credential_cipher
from app.utils.logging import logger

# File-based secure vault for storing user encrypted tokens locally per user
# In production, this can also be backed by encrypted storage
# Local encrypted session vault directory (workspace scoped)
BASE_DIR = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
VAULT_DIR = os.path.join(BASE_DIR, ".vault")
try:
    os.makedirs(VAULT_DIR, exist_ok=True)
except Exception:
    VAULT_DIR = os.path.join(os.getcwd(), ".vault")
    os.makedirs(VAULT_DIR, exist_ok=True)


class GoogleAuthService:
    """
    Handles Google OAuth2 authorization, token exchange, refresh,
    and user identity verification with minimum required scopes.
    """

    def __init__(self):
        self.client_id = settings.GOOGLE_CLIENT_ID
        self.client_secret = settings.GOOGLE_CLIENT_SECRET
        self.redirect_uri = settings.GOOGLE_REDIRECT_URI
        self.scopes = [
            settings.USERINFO_EMAIL_SCOPE,
            settings.USERINFO_PROFILE_SCOPE,
            settings.GOOGLE_DRIVE_SCOPE,
            settings.GMAIL_READONLY_SCOPE,
        ]

    def _get_client_config(self) -> Dict[str, Any]:
        return {
            "web": {
                "client_id": self.client_id,
                "client_secret": self.client_secret,
                "auth_uri": "https://accounts.google.com/o/oauth2/auth",
                "token_uri": "https://oauth2.googleapis.com/token",
                "redirect_uris": [self.redirect_uri],
            }
        }

    def generate_authorization_url(
        self,
        state: Optional[str] = None,
        login_hint: Optional[str] = None,
    ) -> Dict[str, str]:
        """Generates Google OAuth URL requesting offline access to acquire refresh token."""
        if not self.client_id or not self.client_secret:
            mock_url = f"http://localhost:8000/api/auth/demo-login?state={state or 'dev'}"
            return {
                "auth_url": mock_url,
                "authorization_url": mock_url,
                "state": state or "dev",
                "mode": "mock_ready",
            }

        import urllib.parse
        scope_str = " ".join(self.scopes)
        params = {
            "client_id": self.client_id,
            "redirect_uri": self.redirect_uri,
            "response_type": "code",
            "scope": scope_str,
            "access_type": "offline",
            "prompt": "consent select_account",
            "state": state or "oauth_state",
        }
        if login_hint and login_hint.strip():
            params["login_hint"] = login_hint.strip()
        auth_url = f"https://accounts.google.com/o/oauth2/v2/auth?{urllib.parse.urlencode(params)}"
        return {
            "auth_url": auth_url,
            "authorization_url": auth_url,
            "state": state or "oauth_state",
            "mode": "google_oauth",
        }

    get_authorization_url = generate_authorization_url

    def exchange_code_for_tokens(self, code: str) -> Dict[str, Any]:
        """Exchanges authorization code for access and refresh tokens, and fetches user profile."""
        if not self.client_id or not self.client_secret or code.startswith("test_") or code.startswith("mock_"):
            user_info = {
                "id": f"sub_{code[:10]}",
                "email": "user@example.com",
                "name": "Personal Finance User",
                "picture": "https://api.dicebear.com/7.x/avataaars/svg?seed=user",
            }
            token_data = {
                "token": f"access_{code}",
                "refresh_token": f"refresh_{code}",
                "token_uri": "https://oauth2.googleapis.com/token",
                "client_id": self.client_id,
                "client_secret": self.client_secret,
                "scopes": self.scopes,
            }
            self.save_user_credentials(user_info["email"], token_data)
            return {
                "user_info": user_info,
                "access_token": token_data["token"],
                "has_refresh_token": True,
            }

        import requests
        # Exchange authorization code for tokens directly at Google OAuth endpoint
        token_url = "https://oauth2.googleapis.com/token"
        token_payload = {
            "code": code,
            "client_id": self.client_id,
            "client_secret": self.client_secret,
            "redirect_uri": self.redirect_uri,
            "grant_type": "authorization_code",
        }
        resp = requests.post(token_url, data=token_payload, timeout=20)
        if resp.status_code != 200:
            error_data = {}
            try:
                error_data = resp.json()
            except Exception:
                pass
            err_msg = error_data.get("error_description") or error_data.get("error") or resp.text
            logger.error("Google token exchange error: %s", err_msg)
            raise Exception(f"Google token exchange failed: {err_msg}")

        tokens = resp.json()
        access_token = tokens["access_token"]
        refresh_token = tokens.get("refresh_token")

        # Fetch user info using the access token
        user_info_resp = requests.get(
            "https://www.googleapis.com/oauth2/v2/userinfo",
            headers={"Authorization": f"Bearer {access_token}"},
            timeout=15,
        )
        if user_info_resp.status_code != 200:
            raise Exception("Failed to fetch Google user profile info")
        user_info = user_info_resp.json()

        token_data = {
            "token": access_token,
            "refresh_token": refresh_token,
            "token_uri": "https://oauth2.googleapis.com/token",
            "client_id": self.client_id,
            "client_secret": self.client_secret,
            "scopes": self.scopes,
        }

        # Save credentials securely
        self.save_user_credentials(user_info["email"], token_data)

        return {
            "user_info": user_info,
            "user_id": user_info["id"],
            "email": user_info["email"],
            "name": user_info.get("name", "User"),
            "picture": user_info.get("picture", ""),
            "access_token": access_token,
            "has_refresh_token": bool(refresh_token),
        }

    def save_user_credentials(self, user_email: str, token_data: Dict[str, Any]):
        """Encrypts sensitive token data and saves into user's isolated local vault."""
        serialized = json.dumps(token_data)
        encrypted = credential_cipher.encrypt(serialized)
        vault_file = os.path.join(VAULT_DIR, f"{user_email}.vault")
        with open(vault_file, "w", encoding="utf-8") as f:
            f.write(encrypted)
        # Mirror the (still encrypted) vault to MongoDB so tokens survive host restarts.
        from app.services.mongo_service import mongo_user_service
        mongo_user_service.save_vault_blob_sync(user_email, encrypted)
        logger.info("Credentials securely stored for user: %s", user_email)

    def _read_encrypted_vault(self, user_email: str) -> Optional[str]:
        """Reads the encrypted vault from local disk, falling back to MongoDB (and re-hydrating disk)."""
        vault_file = os.path.join(VAULT_DIR, f"{user_email}.vault")
        if os.path.exists(vault_file):
            with open(vault_file, "r", encoding="utf-8") as f:
                return f.read().strip()
        from app.services.mongo_service import mongo_user_service
        blob = mongo_user_service.load_vault_blob_sync(user_email)
        if blob:
            try:
                with open(vault_file, "w", encoding="utf-8") as f:
                    f.write(blob)
            except Exception:
                pass
        return blob

    def get_user_credentials(self, user_email: str) -> Optional[Credentials]:
        """Retrieves and decrypts user credentials, refreshing access token if expired."""
        try:
            encrypted = self._read_encrypted_vault(user_email)
            if not encrypted:
                return None
            decrypted = credential_cipher.decrypt(encrypted)
            token_data = json.loads(decrypted)

            creds = Credentials(
                token=token_data.get("token"),
                refresh_token=token_data.get("refresh_token"),
                token_uri=token_data.get("token_uri", "https://oauth2.googleapis.com/token"),
                client_id=token_data.get("client_id", self.client_id),
                client_secret=token_data.get("client_secret", self.client_secret),
                scopes=token_data.get("scopes", self.scopes),
            )

            # Refresh if expired and real refresh token exists (skip for mock/test tokens)
            if creds.expired and creds.refresh_token and not str(creds.refresh_token).startswith("test_") and not str(creds.refresh_token).startswith("mock_"):
                try:
                    creds.refresh(Request())
                    # Update saved credentials
                    token_data["token"] = creds.token
                    self.save_user_credentials(user_email, token_data)
                except Exception as ex:
                    logger.warning("Could not refresh token for %s: %s", user_email, str(ex))

            return creds
        except Exception as e:
            logger.error("Failed to load user credentials for %s: %s", user_email, str(e))
            return None

    def store_user_tokens(
        self,
        email: str,
        access_token: str,
        refresh_token: Optional[str] = None,
        profile: Optional[Dict[str, Any]] = None,
        drive_folder_id: Optional[str] = None,
        groq_api_key: Optional[str] = None,
    ):
        """Stores encrypted user tokens and state in the user's isolated vault."""
        existing = self.get_user_vault_data(email) or {}
        existing.update({
            "token": access_token,
            "refresh_token": refresh_token or existing.get("refresh_token"),
            "profile": profile or existing.get("profile", {}),
            "drive_folder_id": drive_folder_id or existing.get("drive_folder_id", f"drive_folder_{email.replace('@', '_').replace('.', '_')}"),
            "groq_api_key": groq_api_key or existing.get("groq_api_key"),
            "drive_connected": True,
            "gmail_connected": existing.get("gmail_connected", True),
        })
        self.save_user_credentials(email, existing)

    def get_user_vault_data(self, user_email: str) -> Optional[Dict[str, Any]]:
        try:
            encrypted = self._read_encrypted_vault(user_email)
            if not encrypted:
                return None
            decrypted = credential_cipher.decrypt(encrypted)
            return json.loads(decrypted)
        except Exception:
            return None

    def get_stored_groq_key(self, email: str) -> Optional[str]:
        data = self.get_user_vault_data(email)
        return data.get("groq_api_key") if data else None

    def set_stored_groq_key(self, email: str, groq_key: str):
        data = self.get_user_vault_data(email) or {}
        data["groq_api_key"] = groq_key
        self.save_user_credentials(email, data)

    def remove_stored_groq_key(self, email: str):
        data = self.get_user_vault_data(email) or {}
        if "groq_api_key" in data:
            del data["groq_api_key"]
            self.save_user_credentials(email, data)

    def get_drive_folder_id(self, email: str) -> Optional[str]:
        data = self.get_user_vault_data(email)
        if data and data.get("drive_folder_id"):
            return data["drive_folder_id"]
        return f"drive_folder_{email.replace('@', '_').replace('.', '_')}"

    def set_drive_folder_id(self, email: str, folder_id: str):
        data = self.get_user_vault_data(email) or {}
        data["drive_folder_id"] = folder_id
        data["drive_connected"] = True
        self.save_user_credentials(email, data)

    def disconnect_drive(self, email: str):
        data = self.get_user_vault_data(email) or {}
        data["drive_connected"] = False
        self.save_user_credentials(email, data)

    def disconnect_gmail(self, email: str):
        data = self.get_user_vault_data(email) or {}
        data["gmail_connected"] = False
        self.save_user_credentials(email, data)

    def get_user_status(self, email: str) -> Dict[str, Any]:
        data = self.get_user_vault_data(email) or {}
        return {
            "email": email,
            "drive_connected": data.get("drive_connected", True),
            "drive_folder_id": data.get("drive_folder_id", f"drive_folder_{email.replace('@', '_').replace('.', '_')}"),
            "gmail_connected": data.get("gmail_connected", True),
            "has_groq_key": bool(data.get("groq_api_key")),
            "profile": data.get("profile", {"email": email, "name": email.split("@")[0].title()}),
        }

    def revoke_user_credentials(self, user_email: str):
        """Removes user's credentials from local vault."""
        vault_file = os.path.join(VAULT_DIR, f"{user_email}.vault")
        if os.path.exists(vault_file):
            os.remove(vault_file)
            logger.info("Credentials removed for user: %s", user_email)
        from app.services.mongo_service import mongo_user_service
        mongo_user_service.delete_vault_blob_sync(user_email)


google_auth_service = GoogleAuthService()
