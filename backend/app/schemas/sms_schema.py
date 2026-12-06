from typing import Any, Dict, List, Optional
from pydantic import BaseModel, Field


class RawSmsMessage(BaseModel):
    id: str
    sender: str
    body: str
    timestamp: Optional[str] = None


class SmsIngestRequest(BaseModel):
    messages: List[RawSmsMessage] = Field(default_factory=list)
    sms_sender_map: Optional[Dict[str, str]] = None  # core_code or sender -> confirmed bank name
    user_bank_accounts: Optional[List[Dict[str, Any]]] = None
    user_categories: Optional[List[str]] = None
    pending_returns: Optional[List[Dict[str, Any]]] = None
    groq_api_key: Optional[str] = None
    existing_transactions: Optional[List[Dict[str, Any]]] = None


class PendingSmsBankConfirmation(BaseModel):
    sender: str
    core_code: str
    suggested_bank_name: Optional[str] = None
    matched_existing_bank: Optional[str] = None
    sample_preview: str = ""
    transaction_ids: List[str] = Field(default_factory=list)


class SmsIngestResult(BaseModel):
    messages_received: int
    messages_matched_format: int
    messages_skipped_format: int
    messages_blocked_sensitive: int
    messages_skipped_non_transaction: int = 0
    transactions_extracted: int
    transactions_confirmed: int
    transactions_pending_clarification: int
    duplicates_skipped: int
    inter_bank_transfers_count: int = 0
    inter_bank_transfers: List[Dict[str, Any]] = Field(default_factory=list)
    notifications: List[str] = Field(default_factory=list)
    pending_bank_confirmations: List[PendingSmsBankConfirmation] = Field(default_factory=list)
    transactions: List[Dict[str, Any]] = Field(default_factory=list)
    replaced_transaction_ids: List[str] = Field(default_factory=list)
    audit_logs: List[Dict[str, Any]] = Field(default_factory=list)


class ConfirmSmsBankRequest(BaseModel):
    sender: str
    core_code: Optional[str] = None
    bank_account_name: str = Field(min_length=1, max_length=80)
    initial_balance: Optional[float] = None
