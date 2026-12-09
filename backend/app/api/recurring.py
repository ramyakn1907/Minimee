from datetime import datetime, timezone
from typing import Optional, List
from fastapi import APIRouter, Depends, HTTPException, status
from pydantic import BaseModel, Field
from app.models.recurring_payment import RecurringPayment
from app.services.drive_storage_service import drive_storage_service
from app.security.token_manager import get_current_user

router = APIRouter(prefix="/api/recurring", tags=["Recurring Payments & EMIs"])


class RecurringCreateOrUpdate(BaseModel):
    name: str
    amount: float = Field(default=0.0, ge=0)
    category: str = "Bills"
    frequency: str = "monthly"
    due_day_of_month: int = Field(ge=1, le=31)
    type: str = "Subscription"  # EMI, Subscription, Rent, Bill, Credit Card, Other
    payment_method: Optional[str] = "UPI"
    reminder_days_before: int = Field(default=3, ge=1, le=14)
    is_active: bool = True
    notes: Optional[str] = None


@router.get("")
def list_recurring_payments(user_email: str = Depends(get_current_user)):
    """Lists all tracked recurring commitments (EMIs, Subscriptions, Rent, Bills)."""
    items = drive_storage_service.get_recurring_payments(user_email)
    return {"recurring_payments": items}


@router.post("", status_code=status.HTTP_201_CREATED)
def create_recurring_payment(
    payload: RecurringCreateOrUpdate,
    user_email: str = Depends(get_current_user)
):
    """Creates a new recurring payment in the user's Drive database."""
    items = drive_storage_service.get_recurring_payments(user_email)
    due_day = getattr(payload, "due_day_of_month", getattr(payload, "due_day", 1))
    next_due = getattr(
        payload,
        "next_due_date",
        f"{datetime.now(timezone.utc).strftime('%Y-%m')}-{min(due_day, 28):02d}"
    )
    new_item = RecurringPayment(
        name=payload.name,
        category=payload.category,
        amount=payload.amount,
        frequency=payload.frequency,
        due_day=due_day,
        next_due_date=next_due,
        is_active=payload.is_active,
        notes=payload.notes,
    )
    items.append(new_item.model_dump())
    drive_storage_service.save_recurring_payments(user_email, items)
    return new_item.model_dump()


@router.delete("/{item_id}")
def delete_recurring_payment(
    item_id: str,
    user_email: str = Depends(get_current_user)
):
    """Deletes a recurring payment from Google Drive."""
    items = drive_storage_service.get_recurring_payments(user_email)
    orig_len = len(items)
    filtered = [r for r in items if r.get("id") != item_id]
    if len(filtered) < orig_len:
        drive_storage_service.save_recurring_payments(user_email, filtered)
        return {"status": "deleted", "id": item_id}
    raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Recurring payment not found.")
