from datetime import datetime, timezone
from typing import Optional, Literal
from pydantic import BaseModel, Field
import uuid


class RecurringPayment(BaseModel):
    id: str = Field(default_factory=lambda: f"rec_{uuid.uuid4().hex[:10]}")
    name: str
    category: Literal["EMI", "Subscription", "Rent", "Bills", "Credit Card", "Insurance", "Investment", "Other"] = "Bills"
    amount: float = Field(default=0.0, ge=0)
    currency: str = "INR"
    frequency: Literal["weekly", "monthly", "quarterly", "yearly"] = "monthly"
    due_day: int = Field(ge=1, le=31)
    next_due_date: str
    auto_paid: bool = False
    is_active: bool = True
    account_name: Optional[str] = None
    notes: Optional[str] = None
    last_paid_date: Optional[str] = None
    created_at: str = Field(default_factory=lambda: datetime.now(timezone.utc).isoformat())
    updated_at: str = Field(default_factory=lambda: datetime.now(timezone.utc).isoformat())
