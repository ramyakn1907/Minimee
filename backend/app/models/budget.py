from datetime import datetime, timezone
from typing import Optional
from pydantic import BaseModel, Field
import uuid


class Budget(BaseModel):
    id: str = Field(default_factory=lambda: f"bgt_{uuid.uuid4().hex[:10]}")
    category: str
    monthly_limit: float = Field(gt=0)
    month: str = Field(default_factory=lambda: datetime.now(timezone.utc).strftime("%Y-%m"))
    spent_amount: float = 0.0
    alert_threshold: float = Field(default=0.8, ge=0.1, le=1.0)  # Alert at 80%
    created_at: str = Field(default_factory=lambda: datetime.now(timezone.utc).isoformat())
    updated_at: str = Field(default_factory=lambda: datetime.now(timezone.utc).isoformat())

    @property
    def utilization_percentage(self) -> float:
        if self.monthly_limit <= 0:
            return 0.0
        return round((self.spent_amount / self.monthly_limit) * 100, 1)

    @property
    def is_exceeded(self) -> bool:
        return self.spent_amount > self.monthly_limit

    @property
    def is_warning(self) -> bool:
        return self.spent_amount >= (self.monthly_limit * self.alert_threshold) and not self.is_exceeded
