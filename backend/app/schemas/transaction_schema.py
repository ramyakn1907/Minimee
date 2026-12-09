from typing import Optional, List, Literal, Dict, Any
from pydantic import BaseModel, Field


class TransactionCreate(BaseModel):
    date: Optional[str] = None
    time: Optional[str] = None
    amount: float = Field(gt=0, description="Transaction monetary amount")
    currency: str = Field(default="INR", description="3-letter currency code")
    merchant: str = Field(min_length=1, max_length=120, description="To whom or received from whom")
    type: Literal["income", "expense", "transfer"] = "expense"
    category: str = ""
    payment_method: str = "UPI"
    account_name: Optional[str] = None
    account_balance_after: Optional[float] = None
    reason: Optional[str] = None
    description: Optional[str] = None
    transaction_ref_id: Optional[str] = None
    is_inter_bank_transfer: bool = False
    from_account: Optional[str] = None
    to_account: Optional[str] = None
    return_direction: Literal["none", "to_receive", "to_return"] = "none"
    return_counterparty: Optional[str] = None
    repayment_for_txn_id: Optional[str] = None
    settled_amount: Optional[float] = None
    splits: List[Dict[str, Any]] = Field(default_factory=list)


class TransactionUpdate(BaseModel):
    date: Optional[str] = None
    time: Optional[str] = None
    amount: Optional[float] = Field(default=None, gt=0)
    currency: Optional[str] = None
    merchant: Optional[str] = None
    type: Optional[Literal["income", "expense", "transfer"]] = None
    category: Optional[str] = None
    payment_method: Optional[str] = None
    account_name: Optional[str] = None
    account_balance_after: Optional[float] = None
    total_balance_after: Optional[float] = None
    reason: Optional[str] = None
    description: Optional[str] = None
    status: Optional[Literal["confirmed", "pending_clarification", "rejected"]] = None
    is_inter_bank_transfer: Optional[bool] = None
    from_account: Optional[str] = None
    to_account: Optional[str] = None
    return_direction: Optional[Literal["none", "to_receive", "to_return"]] = None
    return_status: Optional[Literal["none", "pending", "partial", "settled"]] = None
    returned_amount: Optional[float] = None
    return_counterparty: Optional[str] = None
    repayment_for_txn_id: Optional[str] = None
    splits: Optional[List[Dict[str, Any]]] = None


class TransactionClarifyRequest(BaseModel):
    transaction_id: str
    selected_category: str = ""
    custom_merchant: Optional[str] = None
    type: Optional[Literal["income", "expense", "transfer"]] = None
    account_name: Optional[str] = None
    account_balance_after: Optional[float] = None
    reason: Optional[str] = None
    notes: Optional[str] = None
    return_direction: Optional[Literal["none", "to_receive", "to_return"]] = None
    confirm_return_for_txn_id: Optional[str] = None
    settled_amount: Optional[float] = None
    action: Literal["confirm", "reject", "edit"] = "confirm"


class MarkReturnRequest(BaseModel):
    return_direction: Literal["none", "to_receive", "to_return"]
    return_counterparty: Optional[str] = None


class SettleReturnRequest(BaseModel):
    settled_amount: float = Field(gt=0)
    repayment_txn_id: Optional[str] = None
    create_settlement_transaction: bool = True
    account_name: Optional[str] = None
    reason: Optional[str] = None
    date: Optional[str] = None


class ReturnAnalyzeRequest(BaseModel):
    transaction_id: Optional[str] = None
    amount: float = Field(gt=0)
    type: Literal["income", "expense", "transfer"] = "income"
    merchant: str = ""
    category: str = ""
    reason: Optional[str] = None
    description: Optional[str] = None
    pending_returns: Optional[List[Dict[str, Any]]] = None
    groq_api_key: Optional[str] = None


class TransactionFilter(BaseModel):
    start_date: Optional[str] = None
    end_date: Optional[str] = None
    category: Optional[str] = None
    type: Optional[Literal["income", "expense", "transfer"]] = None
    payment_method: Optional[str] = None
    source: Optional[Literal["gmail", "sms", "manual", "statement", "chat"]] = None
    status: Optional[Literal["confirmed", "pending_clarification", "rejected"]] = None
    return_direction: Optional[Literal["none", "to_receive", "to_return"]] = None
    query: Optional[str] = None
    limit: int = 100
    offset: int = 0


class MonthlySummaryResponse(BaseModel):
    month: str  # YYYY-MM
    total_income: float
    total_expense: float
    net_savings: float
    savings_rate_percentage: float
    category_breakdown: dict  # { category: amount }
    payment_method_breakdown: dict
    transaction_count: int
