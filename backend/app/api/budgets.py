from typing import List, Optional
from fastapi import APIRouter, Depends, HTTPException, status
from pydantic import BaseModel, Field
from app.models.budget import Budget
from app.services.drive_storage_service import drive_storage_service
from app.services.finance_service import finance_service
from app.security.token_manager import get_current_user
from datetime import datetime, timezone

router = APIRouter(prefix="/api/budgets", tags=["Budgets"])


class BudgetCreateOrUpdate(BaseModel):
    category: str
    monthly_limit: float = Field(gt=0)
    month: Optional[str] = None
    alert_threshold: float = Field(default=0.8, ge=0.5, le=1.0)


@router.get("")
def list_budgets(user_email: str = Depends(get_current_user)):
    """Lists all configured monthly budgets with current spending utilization."""
    dashboard_data = finance_service.get_dashboard_data(user_email)
    return {
        "budgets": dashboard_data["budgets"],
        "current_month": dashboard_data["current_month"],
    }


@router.post("", status_code=status.HTTP_201_CREATED)
def create_or_update_budget(
    payload: BudgetCreateOrUpdate,
    user_email: str = Depends(get_current_user)
):
    """Creates or updates a monthly budget for a specific category in Google Drive."""
    budgets = drive_storage_service.get_budgets(user_email)
    current_month = payload.month or datetime.now(timezone.utc).strftime("%Y-%m")

    # Check if budget already exists for this category and month
    found_idx = None
    for idx, b in enumerate(budgets):
        if b.get("category", "").lower() == payload.category.lower() and b.get("month") == current_month:
            found_idx = idx
            break

    if found_idx is not None:
        budgets[found_idx]["monthly_limit"] = payload.monthly_limit
        budgets[found_idx]["alert_threshold"] = payload.alert_threshold
        budget_obj = budgets[found_idx]
    else:
        new_b = Budget(
            category=payload.category,
            monthly_limit=payload.monthly_limit,
            month=current_month,
            alert_threshold=payload.alert_threshold
        )
        budget_obj = new_b.model_dump()
        budgets.append(budget_obj)

    drive_storage_service.save_budgets(user_email, budgets)
    return budget_obj


@router.delete("/{budget_id}")
def delete_budget(
    budget_id: str,
    user_email: str = Depends(get_current_user)
):
    """Deletes a budget from the user's Drive database."""
    budgets = drive_storage_service.get_budgets(user_email)
    orig_len = len(budgets)
    filtered = [b for b in budgets if b.get("id") != budget_id]
    if len(filtered) < orig_len:
        drive_storage_service.save_budgets(user_email, filtered)
        return {"status": "deleted", "id": budget_id}
    raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Budget not found.")
