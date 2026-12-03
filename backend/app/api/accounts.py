from typing import Optional
from fastapi import APIRouter, Depends, HTTPException, status
from pydantic import BaseModel, Field
from app.services.drive_storage_service import drive_storage_service
from app.security.token_manager import get_current_user

router = APIRouter(prefix="/api/accounts", tags=["Bank Accounts & Balances"])


class BankAccountCreate(BaseModel):
    name: str = Field(min_length=1, max_length=80)
    balance: float = 0.0
    account_type: str = "Savings"
    last4: Optional[str] = Field(default=None, max_length=8)


class BankAccountUpdate(BaseModel):
    name: Optional[str] = Field(default=None, min_length=1, max_length=80)
    balance: Optional[float] = None
    account_type: Optional[str] = None
    last4: Optional[str] = Field(default=None, max_length=8)


@router.get("")
def list_bank_accounts(user_email: str = Depends(get_current_user)):
    accounts = drive_storage_service.get_accounts(user_email)
    total_balance = drive_storage_service.get_total_balance(user_email)
    return {
        "accounts": accounts,
        "total_balance": total_balance,
        "count": len(accounts),
    }


@router.post("", status_code=status.HTTP_201_CREATED)
def create_bank_account(payload: BankAccountCreate, user_email: str = Depends(get_current_user)):
    acc = drive_storage_service.upsert_account(
        user_email=user_email,
        name=payload.name,
        balance=payload.balance,
        account_type=payload.account_type,
        last4=payload.last4,
    )
    return {
        "status": "saved",
        "account": acc,
        "total_balance": drive_storage_service.get_total_balance(user_email),
    }


@router.put("/{account_id}")
def update_bank_account(
    account_id: str,
    payload: BankAccountUpdate,
    user_email: str = Depends(get_current_user),
):
    accounts = drive_storage_service.get_accounts(user_email)
    target = next(
        (a for a in accounts if a.get("id") == account_id or a.get("name", "").lower() == account_id.lower()),
        None,
    )
    if not target:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Bank account not found.")

    acc = drive_storage_service.upsert_account(
        user_email=user_email,
        name=payload.name or target["name"],
        balance=payload.balance,
        account_type=payload.account_type,
        last4=payload.last4,
        account_id=target["id"],
    )
    return {
        "status": "updated",
        "account": acc,
        "total_balance": drive_storage_service.get_total_balance(user_email),
    }


@router.delete("/{account_id}")
def delete_bank_account(account_id: str, user_email: str = Depends(get_current_user)):
    deleted = drive_storage_service.delete_account(user_email, account_id)
    if not deleted:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Bank account not found.")
    return {
        "status": "deleted",
        "id": account_id,
        "total_balance": drive_storage_service.get_total_balance(user_email),
    }
