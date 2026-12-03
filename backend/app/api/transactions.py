from typing import Optional
from fastapi import APIRouter, Depends, HTTPException, Query, status
from app.schemas.transaction_schema import (
    TransactionCreate,
    TransactionUpdate,
    TransactionClarifyRequest,
    MarkReturnRequest,
    SettleReturnRequest,
    ReturnAnalyzeRequest,
)
from app.services.finance_service import finance_service
from app.services.drive_storage_service import drive_storage_service
from app.services.return_service import return_service
from app.security.credential_encryption import credential_cipher
from app.security.token_manager import get_current_user

router = APIRouter(prefix="/api/transactions", tags=["Transactions"])


@router.get("")
def list_transactions(
    start_date: Optional[str] = Query(None),
    end_date: Optional[str] = Query(None),
    category: Optional[str] = Query(None),
    type: Optional[str] = Query(None),
    payment_method: Optional[str] = Query(None),
    source: Optional[str] = Query(None),
    status_filter: Optional[str] = Query(None, alias="status"),
    return_direction: Optional[str] = Query(None),
    query: Optional[str] = Query(None),
    limit: int = Query(100, ge=1, le=500),
    offset: int = Query(0, ge=0),
    user_email: str = Depends(get_current_user),
):
    start_date = start_date if isinstance(start_date, str) else None
    end_date = end_date if isinstance(end_date, str) else None
    category = category if isinstance(category, str) else None
    type = type if isinstance(type, str) else None
    payment_method = payment_method if isinstance(payment_method, str) else None
    source = source if isinstance(source, str) else None
    status_filter = status_filter if isinstance(status_filter, str) else None
    return_direction = return_direction if isinstance(return_direction, str) else None
    query = query if isinstance(query, str) else None
    limit = limit if isinstance(limit, int) else 100
    offset = offset if isinstance(offset, int) else 0

    all_txns = drive_storage_service.get_transactions(user_email)

    filtered = []
    for t in all_txns:
        if start_date and t.get("date", "") < start_date:
            continue
        if end_date and t.get("date", "") > end_date:
            continue
        if category and (t.get("category") or "").lower() != category.lower():
            continue
        if type and (t.get("type") or "").lower() != type.lower():
            continue
        if payment_method and (t.get("payment_method") or "").lower() != payment_method.lower():
            continue
        if source and (t.get("source") or "").lower() != source.lower():
            continue
        if status_filter and (t.get("status") or "").lower() != status_filter.lower():
            continue
        if return_direction and (t.get("return_direction") or "none").lower() != return_direction.lower():
            continue
        if query:
            q_lower = query.lower()
            merchant_match = q_lower in (t.get("merchant") or "").lower()
            desc_match = q_lower in (t.get("description") or "").lower()
            reason_match = q_lower in (t.get("reason") or "").lower()
            bank_match = q_lower in (t.get("account_name") or "").lower()
            if not (merchant_match or desc_match or reason_match or bank_match):
                continue
        filtered.append(t)

    filtered.sort(key=lambda x: (x.get("date", ""), x.get("time", "")), reverse=True)
    total_count = len(filtered)
    paginated = filtered[offset : offset + limit]

    return {
        "total": total_count,
        "offset": offset,
        "limit": limit,
        "transactions": paginated,
    }


@router.get("/returns/pending")
def get_pending_returns(user_email: str = Depends(get_current_user)):
    """Returns pending/partial return transactions split into 'to_receive' and 'to_return'."""
    all_txns = drive_storage_service.get_transactions(user_email)
    return return_service.split_pending_returns(all_txns)


@router.post("/analyze-return")
def analyze_return_match(
    payload: ReturnAnalyzeRequest,
    user_email: str = Depends(get_current_user),
):
    """
    Analyzes whether a transaction (full or partial) matches any pending return
    transaction (split into to_receive / to_return), prioritizing the same category.
    """
    settings_data = drive_storage_service.get_settings(user_email)
    user_groq_key = payload.groq_api_key.strip() if payload.groq_api_key and payload.groq_api_key.strip() else None
    if not user_groq_key and settings_data.get("groq_api_key_encrypted"):
        try:
            user_groq_key = credential_cipher.decrypt(settings_data["groq_api_key_encrypted"])
        except Exception:
            pass

    pending_source = (
        payload.pending_returns
        if payload.pending_returns is not None
        else drive_storage_service.get_transactions(user_email)
    )
    candidate = {
        "id": payload.transaction_id,
        "amount": payload.amount,
        "type": payload.type,
        "merchant": payload.merchant,
        "category": payload.category,
        "reason": payload.reason,
        "description": payload.description,
    }
    return return_service.analyze_return_match(
        candidate=candidate,
        pending_or_transactions=pending_source,
        user_groq_key=user_groq_key,
        groq_model=settings_data.get("groq_model"),
    )


@router.post("", status_code=status.HTTP_201_CREATED)
def create_transaction(
    payload: TransactionCreate,
    user_email: str = Depends(get_current_user),
):
    return finance_service.add_manual_transaction(user_email, payload.model_dump())


@router.get("/{transaction_id}")
def get_transaction_by_id(
    transaction_id: str,
    user_email: str = Depends(get_current_user),
):
    all_txns = drive_storage_service.get_transactions(user_email)
    for t in all_txns:
        if t.get("id") == transaction_id:
            return t
    raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Transaction not found.")


@router.put("/{transaction_id}")
def update_transaction(
    transaction_id: str,
    payload: TransactionUpdate,
    user_email: str = Depends(get_current_user),
):
    updated = finance_service.update_transaction(
        user_email=user_email,
        transaction_id=transaction_id,
        updates=payload.model_dump(exclude_unset=True),
    )
    if not updated:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Transaction not found.")
    return updated


@router.delete("/{transaction_id}")
def delete_transaction(
    transaction_id: str,
    user_email: str = Depends(get_current_user),
):
    success = finance_service.delete_transaction(user_email, transaction_id)
    if not success:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Transaction not found.")
    return {"status": "deleted", "id": transaction_id}


@router.post("/clarify")
def resolve_clarification(
    payload: TransactionClarifyRequest,
    user_email: str = Depends(get_current_user),
):
    result = finance_service.resolve_transaction_clarification(
        user_email=user_email,
        transaction_id=payload.transaction_id,
        selected_category=payload.selected_category,
        custom_merchant=payload.custom_merchant,
        txn_type=payload.type,
        account_name=payload.account_name,
        account_balance_after=payload.account_balance_after,
        reason=payload.reason,
        notes=payload.notes,
        return_direction=payload.return_direction,
        confirm_return_for_txn_id=payload.confirm_return_for_txn_id,
        settled_amount=payload.settled_amount,
        action=payload.action,
    )
    if not result:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Transaction not found.")
    return result


@router.post("/{transaction_id}/mark-return")
def mark_transaction_return(
    transaction_id: str,
    payload: MarkReturnRequest,
    user_email: str = Depends(get_current_user),
):
    txns = drive_storage_service.get_transactions(user_email)
    updated = return_service.mark_transaction_returnable(
        transactions=txns,
        txn_id=transaction_id,
        direction=payload.return_direction,
        counterparty=payload.return_counterparty,
    )
    if not updated:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Transaction not found.")
    drive_storage_service.save_transactions(user_email, txns)
    return updated


@router.post("/{transaction_id}/settle-return")
def settle_return(
    transaction_id: str,
    payload: SettleReturnRequest,
    user_email: str = Depends(get_current_user),
):
    txns = drive_storage_service.get_transactions(user_email)
    target = next((t for t in txns if t.get("id") == transaction_id), None)
    if not target:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Transaction not found.")

    repayment_txn = None
    if payload.create_settlement_transaction:
        repay_type = "income" if target.get("return_direction") == "to_receive" else "expense"
        repayment_txn = finance_service.add_manual_transaction(
            user_email,
            {
                "amount": payload.settled_amount,
                "merchant": target.get("return_counterparty") or target.get("merchant") or "Return",
                "type": repay_type,
                "category": target.get("category") or "",
                "reason": payload.reason or f"Return for {target.get('reason') or target.get('merchant')}",
                "account_name": payload.account_name or target.get("account_name"),
                "date": payload.date,
                "repayment_for_txn_id": transaction_id,
                "settled_amount": payload.settled_amount,
                "source": "manual",
            },
        )
        # Re-read updated target
        txns = drive_storage_service.get_transactions(user_email)
        target = next((t for t in txns if t.get("id") == transaction_id), target)
    else:
        target, repayment_txn = return_service.apply_return_settlement(
            transactions=txns,
            target_txn_id=transaction_id,
            settled_amount=payload.settled_amount,
            repayment_txn_id=payload.repayment_txn_id,
        )
        drive_storage_service.save_transactions(user_email, txns)

    return {
        "target_transaction": target,
        "repayment_transaction": repayment_txn,
    }
