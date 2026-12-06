from typing import Optional, List, Literal, Dict, Any
from pydantic import BaseModel, Field, field_validator


class GroqConfigureRequest(BaseModel):
    api_key: str = Field(min_length=15, description="User's personal Groq API key")
    model: Optional[str] = Field(default="openai/gpt-oss-20b")


class GroqStatusResponse(BaseModel):
    is_configured: bool
    model: str
    key_preview: Optional[str] = None  # e.g. "gsk_...9aB2" - never full key!
    tested_working: bool = False
    message: str


class GroqTestRequest(BaseModel):
    api_key: Optional[str] = None  # If not passed, tests the stored encrypted key


class GroqTestResponse(BaseModel):
    success: bool
    latency_ms: Optional[float] = None
    model: Optional[str] = None
    error_message: Optional[str] = None


class AIExtractedTransaction(BaseModel):
    """Structured Pydantic schema returned by Groq AI for transaction parsing."""
    is_financial_transaction: bool = Field(
        description="True if the text represents an actual monetary transaction (debit, credit, bill, order, refund, transfer)"
    )
    date: Optional[str] = Field(default=None, description="Date in YYYY-MM-DD format")
    time: Optional[str] = Field(default=None, description="Time in HH:MM:SS format")
    amount: Optional[float] = Field(default=None, description="Monetary amount in numbers")
    currency: Optional[str] = Field(default="INR", description="Currency symbol or 3-letter code")
    merchant: Optional[str] = Field(default=None, description="To whom or received from whom")
    type: Literal["income", "expense", "transfer", "unknown"] = Field(
        default="expense", description="'income' for credit/received, 'expense' for debit/paid, 'transfer' for inter-bank self-transfer"
    )
    category: str = Field(
        default="",
        description="Category chosen from user's category list, or empty string if user has none or needs to choose/add"
    )
    payment_method: Optional[str] = Field(
        default="UPI", description="UPI, Credit Card, Debit Card, Net Banking, Wallet, Cash, etc."
    )
    account_name: Optional[str] = Field(
        default=None, description="Bank or card name"
    )
    account_balance_after: Optional[float] = Field(
        default=None, description="Available/closing account balance mentioned in the email, if any"
    )
    reason: Optional[str] = Field(
        default=None, description="Short reason or purpose if explicitly stated in email"
    )
    is_inter_bank_transfer: bool = Field(
        default=False, description="True if this is an inter-bank transfer between the user's own bank accounts"
    )
    from_account: Optional[str] = Field(default=None, description="Source bank name for inter-bank transfer")
    to_account: Optional[str] = Field(default=None, description="Destination bank name for inter-bank transfer")
    transaction_ref_id: Optional[str] = Field(
        default=None, description="UTR, UPI Ref, or transaction reference number if found"
    )
    confidence_score: float = Field(
        default=0.7, ge=0.0, le=1.0, description="Model's confidence in extraction accuracy (0.0 to 1.0)"
    )
    is_ambiguous: bool = Field(
        default=True, description="True if user needs to supply/confirm counterparty, category, reason, or balance"
    )
    clarification_question: Optional[str] = Field(
        default=None, description="Conversational question asking the user for missing details (to/from, category, reason, balance, return status)"
    )
    suggested_categories: List[str] = Field(
        default_factory=list, description="Categories from the user's existing category list"
    )
    missing_fields: List[str] = Field(
        default_factory=list, description="Fields still needed from the user, e.g. counterparty, category, reason, account_balance_after"
    )

    # LLMs (esp. free-tier models) frequently emit explicit nulls for fields that
    # have non-Optional defaults. Coerce them to defaults instead of failing.
    @field_validator("payment_method", mode="after")
    @classmethod
    def _default_payment_method(cls, v):
        return v if v else "UPI"

    @field_validator("category", mode="before")
    @classmethod
    def _null_category(cls, v):
        return "" if v is None else v

    @field_validator("currency", mode="before")
    @classmethod
    def _null_currency(cls, v):
        return v or "INR"

    @field_validator("type", mode="before")
    @classmethod
    def _norm_type(cls, v):
        v = (v or "expense")
        v = str(v).strip().lower()
        return v if v in ("income", "expense", "transfer", "unknown") else "unknown"

    @field_validator("confidence_score", mode="before")
    @classmethod
    def _norm_conf(cls, v):
        try:
            return min(1.0, max(0.0, float(v)))
        except (TypeError, ValueError):
            return 0.7

    @field_validator("is_ambiguous", "is_inter_bank_transfer", mode="before")
    @classmethod
    def _null_bool(cls, v):
        return bool(v) if v is not None else False

    @field_validator("suggested_categories", "missing_fields", mode="before")
    @classmethod
    def _null_list(cls, v):
        return [] if v is None else v


class AIReturnMatchResult(BaseModel):
    """Structured result from LLM analyzing whether a transaction returns a pending return amount."""
    is_return_match: bool = False
    match_type: Literal["full", "partial", "none"] = "none"
    matched_direction: Literal["to_receive", "to_return", "none"] = "none"
    matched_txn_id: Optional[str] = None
    matched_amount: float = 0.0
    remaining_after: float = 0.0
    confidence: float = 0.0
    confirmation_question: Optional[str] = None
    reasoning: Optional[str] = None


class ChatMessageRequest(BaseModel):
    message: str = Field(min_length=1)
    history: List[Dict[str, str]] = Field(default_factory=list)
    active_transaction_id: Optional[str] = None
    # Optional client-side state for local-first mode
    transactions: Optional[List[Dict[str, Any]]] = None
    bank_accounts: Optional[List[Dict[str, Any]]] = None
    categories: Optional[List[str]] = None
    mail_accounts: Optional[List[Dict[str, Any]]] = None
    groq_api_key: Optional[str] = None


class ChatAction(BaseModel):
    action_type: str
    payload: Dict[str, Any] = Field(default_factory=dict)


class ChatMessageResponse(BaseModel):
    reply: str
    actions: List[ChatAction] = Field(default_factory=list)
    used_llm: bool = False
    data: Optional[Dict[str, Any]] = None
