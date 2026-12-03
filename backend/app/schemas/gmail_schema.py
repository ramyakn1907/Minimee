from typing import Any, Dict, List, Optional
from pydantic import BaseModel, EmailStr, Field
from app.models.user_settings import AllowedSender


class AddSenderRequest(BaseModel):
    email: EmailStr
    display_name: Optional[str] = None
    bank_account_name: Optional[str] = None


class UpdateSenderRequest(BaseModel):
    display_name: Optional[str] = None
    bank_account_name: Optional[str] = None
    enabled: Optional[bool] = None


class ToggleSenderRequest(BaseModel):
    enabled: bool


class SenderListResponse(BaseModel):
    gmail_connected: bool
    allowed_senders: List[AllowedSender]
    safe_query: str


class SyncGmailRequest(BaseModel):
    max_results: int = Field(default=30, ge=1, le=100)
    lookback_days: int = Field(default=14, ge=1, le=90)
    after_timestamp_ms: Optional[int] = None
    only_unread: bool = False
    allowed_senders: Optional[List[str]] = Field(default=None, max_length=10)
    sender_bank_map: Optional[Dict[str, str]] = None
    user_bank_accounts: Optional[List[Dict[str, Any]]] = None
    user_categories: Optional[List[str]] = None
    pending_returns: Optional[List[Dict[str, Any]]] = None
    groq_api_key: Optional[str] = None
    existing_transactions: Optional[List[Dict[str, Any]]] = None


class SyncGmailResult(BaseModel):
    messages_found: int
    emails_processed: int
    transactions_extracted: int
    transactions_confirmed: int
    transactions_pending_clarification: int
    duplicates_skipped: int
    inter_bank_transfers_count: int = 0
    inter_bank_transfers: List[Dict[str, Any]] = Field(default_factory=list)
    notifications: List[str] = Field(default_factory=list)
    transactions: List[Dict[str, Any]] = Field(default_factory=list)
    audit_logs: List[Dict[str, Any]] = Field(default_factory=list)
    errors: List[str] = Field(default_factory=list)


class TestSenderRequest(BaseModel):
    sender_email: EmailStr
    sample_size: int = Field(default=3, ge=1, le=10)


class TestSenderResult(BaseModel):
    sender: str
    messages_found: int
    has_transaction_keywords: bool
    sample_subjects: List[str]
    sample_preview: Optional[str] = None
