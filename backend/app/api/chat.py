from typing import Any, Dict, List
from fastapi import APIRouter, Depends
from app.schemas.ai_schema import ChatMessageRequest, ChatMessageResponse, ChatAction
from app.services.drive_storage_service import drive_storage_service
from app.services.finance_service import finance_service
from app.services.groq_service import groq_service
from app.services.return_service import return_service
from app.models.user_settings import AllowedSender
from app.security.credential_encryption import credential_cipher
from app.security.token_manager import get_current_user

router = APIRouter(prefix="/api/chat", tags=["Conversational Finance Assistant"])


@router.post("/message", response_model=ChatMessageResponse)
def handle_chat_message(
    payload: ChatMessageRequest,
    user_email: str = Depends(get_current_user),
):
    """
    Conversational assistant supporting ALL CRUD operations via chat:
    - Resolving pending email clarifications (counterparty, category, reason, balance, return status)
    - Adding/editing/deleting transactions & inter-bank transfers
    - Adding/renaming/deleting/listing categories
    - Adding/updating/deleting bank accounts & balances
    - Mapping sender mail IDs to bank accounts
    - Marking/settling full or partial returns & querying summaries
    """
    is_client_local_mode = (
        payload.transactions is not None
        or payload.bank_accounts is not None
        or payload.categories is not None
    )

    txns = payload.transactions if payload.transactions is not None else drive_storage_service.get_transactions(user_email)
    accounts = payload.bank_accounts if payload.bank_accounts is not None else drive_storage_service.get_accounts(user_email)
    categories = payload.categories if payload.categories is not None else drive_storage_service.get_categories(user_email)

    settings_data = drive_storage_service.get_settings(user_email)
    user_groq_key = payload.groq_api_key.strip() if payload.groq_api_key and payload.groq_api_key.strip() else None
    if not user_groq_key and settings_data.get("groq_api_key_encrypted"):
        try:
            user_groq_key = credential_cipher.decrypt(settings_data["groq_api_key_encrypted"])
        except Exception:
            pass
    groq_model = settings_data.get("groq_model", "openai/gpt-oss-20b")

    pending_clarifications = [t for t in txns if t.get("status") == "pending_clarification"]
    pending_returns = return_service.split_pending_returns(txns)
    active_txn = None
    if payload.active_transaction_id:
        active_txn = next((t for t in txns if t.get("id") == payload.active_transaction_id), None)
    if active_txn is None and pending_clarifications:
        active_txn = pending_clarifications[0]

    context = {
        "active_transaction_id": active_txn.get("id") if active_txn else None,
        "active_transaction": active_txn,
        "bank_accounts": accounts,
        "total_bank_balance": round(sum(float(a.get("balance", 0.0) or 0.0) for a in accounts), 2),
        "categories": categories,
        "pending_clarifications": pending_clarifications[:10],
        "pending_returns": pending_returns,
        "recent_transactions": [t for t in txns if t.get("status") != "rejected"][:15],
        "mail_accounts": payload.mail_accounts if payload.mail_accounts is not None else settings_data.get("gmail_allowed_senders", []),
    }
    # Full dataset for the agent's read-only retrieval tools (never sent to the LLM wholesale).
    context["_data"] = {
        "transactions": txns,
        "bank_accounts": accounts,
        "categories": categories,
        "pending_returns": pending_returns,
        "mail_accounts": context["mail_accounts"],
    }

    response = groq_service.chat_with_assistant(
        message=payload.message,
        history=payload.history,
        context=context,
        api_key=user_groq_key,
        model=groq_model,
    )

    # If using server-side storage (no local-first overrides), execute actions directly
    if not is_client_local_mode and response.actions:
        _execute_actions_server_side(user_email, response.actions)

    return response


def _execute_actions_server_side(user_email: str, actions: List[ChatAction]):
    for act in actions:
        atype = act.action_type
        p = act.payload or {}

        if atype == "add_category" and p.get("name"):
            drive_storage_service.add_category(user_email, str(p["name"]))
        elif atype == "rename_category" and p.get("old_name") and p.get("new_name"):
            drive_storage_service.rename_category(user_email, str(p["old_name"]), str(p["new_name"]))
        elif atype == "delete_category" and p.get("name"):
            drive_storage_service.delete_category(user_email, str(p["name"]))
        elif atype == "add_bank_account" and p.get("name"):
            drive_storage_service.upsert_account(
                user_email,
                name=str(p["name"]),
                balance=float(p.get("balance", 0.0) or 0.0),
                account_type=p.get("account_type", "Savings"),
                last4=p.get("last4"),
            )
        elif atype == "update_bank_account" and p.get("account_id_or_name"):
            accounts = drive_storage_service.get_accounts(user_email)
            key = str(p["account_id_or_name"]).lower().strip()
            target = next((a for a in accounts if a.get("id", "").lower() == key or a.get("name", "").lower() == key), None)
            if target:
                drive_storage_service.upsert_account(
                    user_email,
                    name=p.get("name") or target["name"],
                    balance=p.get("balance"),
                    last4=p.get("last4"),
                    account_id=target["id"],
                )
        elif atype == "delete_bank_account" and p.get("account_id_or_name"):
            drive_storage_service.delete_account(user_email, str(p["account_id_or_name"]))
        elif atype == "map_sender_bank" and p.get("sender_email") and p.get("bank_account_name"):
            settings_obj = drive_storage_service.get_user_settings(user_email)
            semail = str(p["sender_email"]).strip().lower()
            bname = str(p["bank_account_name"]).strip()
            drive_storage_service.ensure_account_exists(user_email, bname)
            existing = next((s for s in settings_obj.gmail_allowed_senders if s.email.lower() == semail), None)
            if existing:
                existing.bank_account_name = bname
                existing.display_name = bname
            else:
                settings_obj.gmail_allowed_senders.append(
                    AllowedSender(email=semail, display_name=bname, bank_account_name=bname, enabled=True)
                )
            drive_storage_service.update_user_settings(user_email, settings_obj)
        elif atype == "clarify_transaction" and p.get("transaction_id"):
            finance_service.resolve_transaction_clarification(
                user_email=user_email,
                transaction_id=str(p["transaction_id"]),
                selected_category=str(p.get("category") or ""),
                custom_merchant=p.get("merchant"),
                txn_type=p.get("type"),
                account_name=p.get("account_name"),
                account_balance_after=p.get("account_balance_after"),
                reason=p.get("reason"),
                return_direction=p.get("return_direction"),
                confirm_return_for_txn_id=p.get("confirm_return_for_txn_id"),
                settled_amount=p.get("settled_amount"),
                action=str(p.get("action") or "confirm"),
            )
        elif atype == "create_transaction" and p.get("amount"):
            finance_service.add_manual_transaction(
                user_email,
                {
                    "amount": float(p["amount"]),
                    "merchant": p.get("merchant") or "Transaction",
                    "type": p.get("type") or "expense",
                    "category": p.get("category") or "",
                    "reason": p.get("reason"),
                    "account_name": p.get("account_name"),
                    "account_balance_after": p.get("account_balance_after"),
                    "from_account": p.get("from_account"),
                    "to_account": p.get("to_account"),
                    "is_inter_bank_transfer": bool(p.get("is_inter_bank_transfer")),
                    "return_direction": p.get("return_direction") or "none",
                    "date": p.get("date"),
                    "splits": p.get("splits") or [],
                    "source": "chat",
                },
            )
        elif atype == "split_transaction" and isinstance(p.get("splits"), list) and p["splits"]:
            splits = []
            cats = []
            people = []
            total_amt = 0.0
            for sp in p["splits"]:
                if not isinstance(sp, dict):
                    continue
                amt = float(sp.get("amount", 0.0) or 0.0)
                total_amt += amt
                cat = str(sp.get("category") or "").strip()
                person = str(sp.get("person") or "Unknown").strip()
                rdir = str(sp.get("return_direction") or "none").lower()
                if cat:
                    drive_storage_service.add_category(user_email, cat)
                    if cat not in cats:
                        cats.append(cat)
                if person and person not in people:
                    people.append(person)
                splits.append({
                    "person": person,
                    "amount": amt,
                    "category": cat,
                    "reason": sp.get("reason") or sp.get("note") or "",
                    "return_direction": rdir,
                    "return_status": "pending" if rdir in ("to_receive", "to_return") else "none",
                    "returned_amount": 0.0,
                })
            tid = p.get("transaction_id")
            if tid:
                finance_service.update_transaction(
                    user_email,
                    str(tid),
                    {
                        "splits": splits,
                        "category": cats[0] if cats else "",
                        "categories": cats,
                        "merchant": p.get("merchant") or (", ".join(people) if people else "Split Transaction"),
                        "status": "confirmed",
                    },
                )
            else:
                finance_service.add_manual_transaction(
                    user_email,
                    {
                        "amount": float(p.get("amount") or total_amt),
                        "merchant": p.get("merchant") or (", ".join(people) if people else "Split Transaction"),
                        "type": p.get("type") or "income",
                        "category": cats[0] if cats else "",
                        "categories": cats,
                        "account_name": p.get("account_name"),
                        "date": p.get("date"),
                        "splits": splits,
                        "source": "chat",
                    },
                )
        elif atype == "update_transaction" and p.get("transaction_id") and isinstance(p.get("updates"), dict):
            finance_service.update_transaction(user_email, str(p["transaction_id"]), p["updates"])
        elif atype == "delete_transaction" and p.get("transaction_id"):
            finance_service.delete_transaction(user_email, str(p["transaction_id"]))
        elif atype == "mark_return" and p.get("transaction_id") and p.get("return_direction"):
            txns = drive_storage_service.get_transactions(user_email)
            updated = return_service.mark_transaction_returnable(
                txns, str(p["transaction_id"]), str(p["return_direction"]), p.get("return_counterparty")
            )
            if updated:
                drive_storage_service.save_transactions(user_email, txns)
        elif atype == "settle_return" and p.get("target_txn_id") and p.get("settled_amount"):
            txns = drive_storage_service.get_transactions(user_email)
            settled_amt = float(p["settled_amount"])
            target = next((t for t in txns if t.get("id") == p["target_txn_id"]), None)
            repay_id = None
            if target and p.get("create_settlement_transaction", True):
                repay_type = "income" if target.get("return_direction") == "to_receive" else "expense"
                created = finance_service.add_manual_transaction(
                    user_email,
                    {
                        "amount": settled_amt,
                        "merchant": target.get("return_counterparty") or target.get("merchant") or "Return",
                        "type": repay_type,
                        "category": target.get("category") or "",
                        "reason": p.get("reason") or f"Return for {target.get('reason') or target.get('merchant')}",
                        "account_name": p.get("account_name") or target.get("account_name"),
                        "repayment_for_txn_id": target["id"],
                        "settled_amount": settled_amt,
                        "source": "chat",
                    },
                )
                repay_id = created["id"]
            else:
                return_service.apply_return_settlement(txns, str(p["target_txn_id"]), settled_amt, repay_id)
                drive_storage_service.save_transactions(user_email, txns)
