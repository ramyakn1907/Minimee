from datetime import datetime, timezone
from typing import List, Optional
from pydantic import BaseModel, Field
import uuid


class AllowedSender(BaseModel):
    id: str = Field(default_factory=lambda: f"snd_{uuid.uuid4().hex[:8]}")
    email: str
    display_name: str
    bank_account_name: str = ""  # Mapped bank account name for this sender mail ID
    enabled: bool = True
    added_at: str = Field(default_factory=lambda: datetime.now(timezone.utc).isoformat())


class UserSettings(BaseModel):
    user_email: str
    currency: str = "INR"
    drive_folder_id: Optional[str] = None
    drive_connected: bool = False
    gmail_connected: bool = False
    gmail_allowed_senders: List[AllowedSender] = Field(default_factory=list)
    groq_api_key_encrypted: Optional[str] = None
    groq_model: str = "openai/gpt-oss-20b"
    auto_confirm_high_confidence: bool = True
    high_confidence_threshold: float = 0.85
    last_synced_at: Optional[str] = None
    updated_at: str = Field(default_factory=lambda: datetime.now(timezone.utc).isoformat())
