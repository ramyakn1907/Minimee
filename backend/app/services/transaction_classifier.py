from datetime import datetime, timezone
from typing import Optional, Dict, Any, List
from app.models.transaction import Transaction
from app.services.transaction_parser import transaction_parser, contains_sensitive_auth_keywords, is_transaction_message
from app.services.groq_service import groq_service
from app.services.return_service import return_service
from app.schemas.ai_schema import AIExtractedTransaction
from app.utils.logging import logger


class TransactionClassifier:
    """
    Hybrid extraction & clarification engine:
    1. Resolves bank account name from the mapped sender mail ID.
    2. Detects inter-bank transfers -> stores directly as confirmed and notifies user.
    3. For other transactions, extracts available fields (bank, amount, credit/debit, balance if any)
       and passes to Groq LLM (or structured fallback) to generate a clarification question
       asking for counterparty (to/from), reason, category (from user's list, initially empty),
       balance (if missing), and returnability.
    4. Checks pending return transactions (split into to_receive / to_return) for full or partial return matches.
    """

    @staticmethod
    def process_transaction_text(
        text: str,
        sender_email: Optional[str] = None,
        message_id: Optional[str] = None,
        user_groq_key: Optional[str] = None,
        groq_model: Optional[str] = None,
        auto_confirm_threshold: float = 0.85,
        mapped_bank_name: Optional[str] = None,
        user_bank_accounts: Optional[List[Dict[str, Any]]] = None,
        user_categories: Optional[List[str]] = None,
        pending_returns_split: Optional[Dict[str, List[Dict[str, Any]]]] = None,
        source: str = "gmail",
        trace_out: Optional[Dict[str, Any]] = None,
    ) -> Optional[Transaction]:
        categories = [c.strip() for c in (user_categories or []) if c and c.strip()]
        bank_accounts = user_bank_accounts or []
        pending_split = pending_returns_split or {"to_receive": [], "to_return": []}

        # Hard guard: never process or pass OTP / password emails to LLM
        if contains_sensitive_auth_keywords(text):
            logger.info("Skipping email containing OTP / password keywords.")
            return None

        # Hard guard: only real debit/credit messages are ever parsed or sent to the LLM.
        if not is_transaction_message(text):
            logger.info("Skipping message that is not a debit/credit transaction (not sent to LLM).")
            if trace_out is not None:
                trace_out["skipped_reason"] = "not_a_transaction"
            return None

        # Step 1: Deterministic Parsing
        det_txn = transaction_parser.parse_email_text(
            text=text,
            sender_email=sender_email,
            message_id=message_id,
            mapped_bank_name=mapped_bank_name,
            user_bank_accounts=bank_accounts,
        )

        # If deterministic parser found nothing and no Groq key, return None
        if not det_txn and not user_groq_key:
            return None

        # Step 2: Inter-bank transfer detected deterministically -> store directly & notify user
        if det_txn and det_txn.is_inter_bank_transfer:
            det_txn.status = "confirmed"
            det_txn.type = "transfer"
            det_txn.category = "Inter-Bank Transfer"
            det_txn.source = source
            return det_txn

        # Step 3: Pass extracted context to Groq LLM if configured
        candidate_txn: Optional[Transaction] = None
        ai_used = False
        if user_groq_key and not user_groq_key.startswith("test_") and not user_groq_key.startswith("mock_"):
            logger.info("Using Groq AI for transaction extraction & question generation.")
            ai_res, llm_payload, llm_raw_res = groq_service.extract_transaction_with_trace(
                text=text,
                api_key=user_groq_key,
                model=groq_model,
                mapped_bank_name=mapped_bank_name or (det_txn.account_name if det_txn else None),
                user_bank_accounts=bank_accounts,
                user_categories=categories,
            )
            if trace_out is not None and llm_payload is not None:
                trace_out["llm_used"] = True
                trace_out["llm_payload_sent"] = llm_payload
                trace_out["llm_response"] = llm_raw_res

            if ai_res and ai_res.is_financial_transaction and ai_res.amount:
                if ai_res.is_inter_bank_transfer or ai_res.type == "transfer":
                    from_acc = ai_res.from_account or mapped_bank_name or ai_res.account_name
                    to_acc = ai_res.to_account or "Own Account"
                    return Transaction(
                        date=ai_res.date or datetime.now(timezone.utc).strftime("%Y-%m-%d"),
                        time=ai_res.time or datetime.now(timezone.utc).strftime("%H:%M:%S"),
                        amount=ai_res.amount,
                        currency=ai_res.currency or "INR",
                        merchant=f"{from_acc or 'Bank'} -> {to_acc}",
                        type="transfer",
                        category="Inter-Bank Transfer",
                        payment_method=ai_res.payment_method or "Net Banking",
                        account_name=mapped_bank_name or ai_res.account_name or from_acc,
                        account_balance_after=ai_res.account_balance_after if ai_res.account_balance_after is not None else (det_txn.account_balance_after if det_txn else None),
                        reason=ai_res.reason or "Inter-bank transfer",
                        email_sender=sender_email,
                        email_message_id=message_id,
                        source=source if message_id else "manual",
                        source_message_id=message_id,
                        transaction_ref_id=ai_res.transaction_ref_id or (det_txn.transaction_ref_id if det_txn else None),
                        description=text[:140],
                        confidence_score=ai_res.confidence_score,
                        status="confirmed",
                        is_inter_bank_transfer=True,
                        from_account=from_acc,
                        to_account=to_acc,
                    )

                # Only keep category if it exists in user's categories
                chosen_cat = ""
                if ai_res.category and any(c.lower() == ai_res.category.strip().lower() for c in categories):
                    chosen_cat = next(c for c in categories if c.lower() == ai_res.category.strip().lower())

                ai_used = True
                candidate_txn = Transaction(
                    date=ai_res.date or datetime.now(timezone.utc).strftime("%Y-%m-%d"),
                    time=ai_res.time or datetime.now(timezone.utc).strftime("%H:%M:%S"),
                    amount=ai_res.amount,
                    currency=ai_res.currency or "INR",
                    merchant=ai_res.merchant or (det_txn.merchant if det_txn else "Bank Transaction"),
                    type=ai_res.type if ai_res.type in ["income", "expense"] else (det_txn.type if det_txn else "expense"),
                    category=chosen_cat,
                    payment_method=ai_res.payment_method or (det_txn.payment_method if det_txn else "UPI"),
                    account_name=mapped_bank_name or ai_res.account_name or (det_txn.account_name if det_txn else None),
                    account_balance_after=ai_res.account_balance_after if ai_res.account_balance_after is not None else (det_txn.account_balance_after if det_txn else None),
                    reason=ai_res.reason,
                    email_sender=sender_email,
                    email_message_id=message_id,
                    source=source if message_id else "manual",
                    source_message_id=message_id,
                    transaction_ref_id=ai_res.transaction_ref_id or (det_txn.transaction_ref_id if det_txn else None),
                    description=text[:140],
                    confidence_score=ai_res.confidence_score,
                    status="pending_clarification",
                    clarification_question=ai_res.clarification_question,
                    suggested_categories=categories,
                    missing_fields=ai_res.missing_fields or ["category", "reason"],
                )

        if candidate_txn is None:
            candidate_txn = det_txn

        if candidate_txn is None:
            return None

        # Step 4: Ensure non-inter-bank email/SMS transaction asks user for remaining details
        candidate_txn.source = source if message_id else "manual"
        candidate_txn.status = "pending_clarification"
        candidate_txn.suggested_categories = categories
        if mapped_bank_name and not candidate_txn.account_name:
            candidate_txn.account_name = mapped_bank_name

        # Build helpful question listing categories (or noting none exist yet) and asking reason
        if not ai_used:
            candidate_txn.clarification_question = TransactionClassifier._build_clarification_question(
                candidate_txn, categories
            )
        elif not candidate_txn.clarification_question:
            candidate_txn.clarification_question = TransactionClassifier._build_clarification_question(
                candidate_txn, categories
            )
        elif not categories and "categor" not in candidate_txn.clarification_question.lower():
            candidate_txn.clarification_question += " You have no categories yet — please add one."

        # Step 5: Analyze against pending return transactions (split by to_receive / to_return)
        if pending_split.get("to_receive") or pending_split.get("to_return"):
            ret_match = return_service.analyze_return_match(
                candidate=candidate_txn.to_dict(),
                pending_or_transactions=pending_split,
                user_groq_key=user_groq_key,
                groq_model=groq_model,
            )
            if ret_match.get("is_return_match"):
                candidate_txn.suggested_return_match = ret_match
                q_extra = ret_match.get("confirmation_question")
                if q_extra:
                    candidate_txn.clarification_question = f"{candidate_txn.clarification_question}\n\nReturn Check: {q_extra}"

        return candidate_txn

    @staticmethod
    def _build_clarification_question(txn: Transaction, categories: List[str]) -> str:
        dir_word = "credited (received)" if txn.type == "income" else "debited (spent)"
        bank_label = txn.account_name or "your bank account"
        bal_part = (
            f" Account balance: ₹{txn.account_balance_after:,.2f}."
            if txn.account_balance_after is not None
            else " Please also enter the updated account balance if needed."
        )
        who_part = (
            f" ({'From' if txn.type == 'income' else 'To'}: {txn.merchant})."
            if txn.merchant and txn.merchant != "Bank Transaction"
            else f" Please specify {'who sent it' if txn.type == 'income' else 'to whom it was paid'}."
        )
        if categories:
            cat_part = f" Available categories: {', '.join(categories)} (or add a new category)."
        else:
            cat_part = " You have no categories yet — please add a category."
        return (
            f"₹{txn.amount:,.2f} was {dir_word} in {bank_label}.{who_part}{bal_part}"
            f"{cat_part} What is the reason, and does this amount have to be returned?"
        )


transaction_classifier = TransactionClassifier()
