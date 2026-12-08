import os
import base64
from typing import List
from pydantic_settings import BaseSettings, SettingsConfigDict
from pydantic import Field

_ENV_FILE = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), ".env")


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=_ENV_FILE, env_file_encoding="utf-8", extra="ignore")

    APP_NAME: str = "MoneyAssistant"
    APP_VERSION: str = "1.0.0"
    APP_ENV: str = "development"
    DEBUG: bool = True
    PORT: int = 8000
    HOST: str = "0.0.0.0"

    ALLOWED_ORIGINS: List[str] = [
        "http://localhost:3000",
        "http://127.0.0.1:3000",
        "http://localhost:8080",
        "http://10.0.2.2:8000",
        "*"
    ]
    CORS_ORIGINS: List[str] = [
        "http://localhost:3000",
        "http://127.0.0.1:3000",
        "http://localhost:8080",
        "http://10.0.2.2:8000",
        "*"
    ]

    ENCRYPTION_KEY: str = Field(
        default="BpFkqx2QpyixKLnKEp3WByDne8qpKjEzlyUb7vuLkWA=",
        description="Fernet 32-byte urlsafe base64 key for encrypting credentials"
    )
    SECRET_KEY: str = "dev-secret-jwt-key-min-32-characters-long-12345"
    JWT_SECRET_KEY: str = "dev-secret-jwt-key-min-32-characters-long-12345"
    JWT_ALGORITHM: str = "HS256"
    ACCESS_TOKEN_EXPIRE_MINUTES: int = 60 * 24 * 30  # 30 days

    # Google OAuth
    GOOGLE_CLIENT_ID: str = ""
    GOOGLE_CLIENT_SECRET: str = ""
    GOOGLE_REDIRECT_URI: str = "http://localhost:8000/api/auth/google/callback"

    # Drive settings
    DRIVE_FOLDER_NAME: str = "MoneyAssistant"

    # Scopes
    GOOGLE_DRIVE_SCOPE: str = "https://www.googleapis.com/auth/drive.file"
    GMAIL_READONLY_SCOPE: str = "https://www.googleapis.com/auth/gmail.readonly"
    USERINFO_EMAIL_SCOPE: str = "https://www.googleapis.com/auth/userinfo.email"
    USERINFO_PROFILE_SCOPE: str = "https://www.googleapis.com/auth/userinfo.profile"

    # Groq defaults
    GROQ_API_KEY: str = ""
    DEFAULT_GROQ_MODEL: str = "openai/gpt-oss-20b"
    FALLBACK_GROQ_MODEL: str = "openai/gpt-oss-120b"  # used when the chosen model is rate limited

    # MongoDB (optional - used to track logged-in users)
    MONGODB_URI: str = ""
    MONGODB_DB_NAME: str = "money_assistant"


settings = Settings()
