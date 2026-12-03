from datetime import datetime, timezone
from typing import Optional
from pydantic import BaseModel, Field
import uuid


class BankAccount(BaseModel):
    id: str = Field(default_factory=lambda: f"bank_{uuid.uuid4().hex[:10]}")
    name: str
    balance: float = 0.0
    currency: str = "INR"
    account_type: str = "Savings"
    last4: Optional[str] = None
    created_at: str = Field(default_factory=lambda: datetime.now(timezone.utc).isoformat())
    updated_at: str = Field(default_factory=lambda: datetime.now(timezone.utc).isoformat())

    def to_dict(self) -> dict:
        return self.model_dump()
