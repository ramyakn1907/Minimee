from datetime import datetime, timezone
from typing import Optional, List, Literal, Dict, Any
from pydantic import BaseModel, Field
import uuid


class Transaction(BaseModel):
    id: str = Field(default_factory=lambda: f"txn_{uuid.uuid4().hex[:12]}")
    date: str = Field(default_factory=lambda: datetime.now(timezone.utc).strftime("%Y-%m-%d"))
    time: Optional[str] = Field(default_factory=lambda: datetime.now(timezone.utc).strftime("%H:%M:%S"))
    amount: float
    currency: str = "INR"
    merchant: str  # To whom / received from whom
    type: Literal["income", "expense", "transfer"] = "expense"
    category: str = ""
    categories: List[str] = Field(default_factory=list)
    payment_method: str = "UPI"
    account_name: Optional[str] = None  # Bank name in which transaction happens
    account_balance_after: Optional[float] = None  # Balance of that bank account
    total_balance_after: Optional[float] = None  # Whole balance across all bank accounts
    reason: Optional[str] = None  # Reason for the transaction
    email_sender: Optional[str] = None
    email_message_id: Optional[str] = None
    source: Literal["gmail", "sms", "manual", "statement", "chat"] = "manual"
    source_message_id: Optional[str] = None
    transaction_ref_id: Optional[str] = None
    description: Optional[str] = None
    confidence_score: float = Field(default=1.0, ge=0.0, le=1.0)
    status: Literal["confirmed", "pending_clarification", "rejected"] = "confirmed"
    clarification_question: Optional[str] = None
    suggested_categories: List[str] = Field(default_factory=list)
    missing_fields: List[str] = Field(default_factory=list)

    # Inter-bank transfer metadata
    is_inter_bank_transfer: bool = False
    from_account: Optional[str] = None
    to_account: Optional[str] = None

    # Return / Lending / Borrowing tracking
    return_direction: Literal["none", "to_receive", "to_return"] = "none"
    return_status: Literal["none", "pending", "partial", "settled"] = "none"
    returned_amount: float = 0.0
    return_counterparty: Optional[str] = None
    repayment_for_txn_id: Optional[str] = None
    repayment_allocations: List[Dict[str, Any]] = Field(default_factory=list)
    linked_return_txn_ids: List[str] = Field(default_factory=list)
    suggested_return_match: Optional[Dict[str, Any]] = None

    # Split-out allocations (e.g. multiple people/categories/return flags in one txn)
    splits: List[Dict[str, Any]] = Field(default_factory=list)

    created_at: str = Field(default_factory=lambda: datetime.now(timezone.utc).isoformat())
    updated_at: str = Field(default_factory=lambda: datetime.now(timezone.utc).isoformat())

    def to_dict(self) -> dict:
        return self.model_dump()
