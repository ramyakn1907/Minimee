import re
import uuid
from datetime import datetime, timezone
from typing import Any, Dict, List, Optional
from app.schemas.sms_schema import SmsIngestRequest, SmsIngestResult, PendingSmsBankConfirmation
from app.services.drive_storage_service import drive_storage_service
from app.services.transaction_parser import contains_sensitive_auth_keywords, is_transaction_message
from app.services.transaction_classifier import transaction_classifier
from app.services.duplicate_detector import duplicate_detector
from app.services.return_service import return_service
from app.security.credential_encryption import credential_cipher

# Indian DLT transactional/service SMS header pattern ending with -S (e.g. AX-ICICIT-S, AD-HDFCBK-S)
SMS_TRANSACTIONAL_SENDER_PATTERN = re.compile(
    r'^[A-Za-z0-9]{2,3}-([A-Za-z0-9]{2,16})-S$',
    re.IGNORECASE,
)

# Known bank code fragments -> canonical Bank Account Name
KNOWN_SMS_BANK_CODES = {
    "ICICI": "ICICI Bank",
    "HDFC": "HDFC Bank",
    "SBI": "SBI",
    "AXIS": "Axis Bank",
    "KOTAK": "Kotak Bank",
    "BOB": "Bank of Baroda",
    "PNB": "PNB",
    "INDUS": "IndusInd Bank",
    "YESB": "Yes Bank",
    "IDFC": "IDFC First Bank",
    "CANBNK": "Canara Bank",
    "UNION": "Union Bank",
    "FED": "Federal Bank",
    "PAYTM": "Paytm Payments Bank",
    "AMZPAY": "Amazon Pay",
    "AIRTEL": "Airtel Payments Bank",
    "RBL": "RBL Bank",
    "SCBANK": "Standard Chartered",
    "CITI": "Citibank",
    "HSBC": "HSBC",
}


class SmsService:
    """
    Processes transactional SMS messages matching DLT naming format (e.g., AX-ICICIT-S),
    auto-detects bank names from sender headers (confirming first-time senders with the user),
    strictly blocks OTP/password messages from LLM, and records capped audit logs.
    """

    @staticmethod
    def is_transactional_sms_sender(sender: str) -> bool:
        if not sender:
            return False
        return bool(SMS_TRANSACTIONAL_SENDER_PATTERN.match(sender.strip()))

    @staticmethod
    def extract_sms_core_code(sender: str) -> str:
        clean = sender.strip().upper()
        match = SMS_TRANSACTIONAL_SENDER_PATTERN.match(clean)
        if match:
            return match.group(1).upper()
        return clean

    @classmethod
    def guess_bank_from_sms_sender(
        cls,
        sender: str,
        user_bank_accounts: Optional[List[Dict[str, Any]]] = None,
    ) -> tuple[Optional[str], Optional[str]]:
        """
        Extracts suggested bank name from SMS header (e.g. AX-ICICIT-S -> ICICI Bank)
        and checks if it matches an existing user bank account.
        Returns (suggested_bank_name, matched_existing_bank).
        """
        core = cls.extract_sms_core_code(sender)
        accounts = user_bank_accounts or []

        # 1. Check user's existing bank accounts first
        matched_existing = None
        for acc in accounts:
            acc_name = (acc.get("name") or "").strip()
            if not acc_name:
                continue
            token = re.sub(r'[^A-Z0-9]', '', acc_name.upper().split()[0])
            if token and len(token) >= 3 and (token in core or core in token):
                matched_existing = acc_name
                break

        # 2. Match known bank codes
        suggested = matched_existing
        if not suggested:
            for code_key, canonical in KNOWN_SMS_BANK_CODES.items():
                if code_key in core:
                    suggested = canonical
                    break

        if not suggested:
            suggested = core.title()

        return suggested, matched_existing

    @staticmethod
    def _fingerprint(text: str) -> str:
        return re.sub(r"[^a-z0-9]", "", (text or "").lower())[:140]

    @classmethod
    def find_repeat(cls, txn: Any, body: str, existing_txns: List[Dict[str, Any]]) -> Optional[Dict[str, Any]]:
        """
        Finds an earlier transaction created from an IDENTICAL SMS text (same sender, same day).
        Returns {"existing": txn_dict, "certain": bool}. `certain` is True when the text carries a
        balance or reference number, which makes a true resend (not a second payment) near-certain.
        """
        fp = cls._fingerprint(body)
        if not fp:
            return None
        sender = (getattr(txn, "email_sender", None) or "").upper()
        for old in existing_txns:
            if old.get("status") == "rejected" or old.get("id") == getattr(txn, "id", None):
                continue
            if (old.get("email_sender") or "").upper() != sender or old.get("date") != getattr(txn, "date", None):
                continue
            if cls._fingerprint(old.get("description") or "") != fp:
                continue
            certain = bool(
                getattr(txn, "account_balance_after", None) is not None
                or getattr(txn, "transaction_ref_id", None)
            )
            return {"existing": old, "certain": certain}
        return None

    @staticmethod
    def build_audit_log(
        source: str,
        sender: str,
        mapped_bank: Optional[str],
        subject_or_header: str,
        message_read: str,
        decision: str,
        llm_used: bool = False,
        llm_payload_sent: Optional[Dict[str, Any]] = None,
        llm_response: Optional[Dict[str, Any]] = None,
        transaction_id: Optional[str] = None,
    ) -> Dict[str, Any]:
        return {
            "id": f"log_{uuid.uuid4().hex[:10]}",
            "timestamp": datetime.now(timezone.utc).isoformat(),
            "source": source,
            "sender": sender,
            "mapped_bank": mapped_bank,
            "subject_or_header": subject_or_header,
            "message_read": message_read[:400],
            "decision": decision,
            "llm_used": llm_used,
            "llm_payload_sent": llm_payload_sent,
            "llm_response": llm_response,
            "transaction_id": transaction_id,
        }

    def ingest_sms_messages(self, user_email: str, request: SmsIngestRequest) -> SmsIngestResult:
        is_client_local_mode = request.existing_transactions is not None
        settings_data = drive_storage_service.get_settings(user_email)

        existing_txns = (
            list(request.existing_transactions)
            if request.existing_transactions is not None
            else drive_storage_service.get_transactions(user_email)
        )
        user_bank_accounts = (
            list(request.user_bank_accounts)
            if request.user_bank_accounts is not None
            else drive_storage_service.get_accounts(user_email)
        )
        user_categories = (
            list(request.user_categories)
            if request.user_categories is not None
            else drive_storage_service.get_categories(user_email)
        )
        pending_source = (
            list(request.pending_returns)
            if request.pending_returns is not None
            else existing_txns
        )
        pending_returns_split = return_service.split_pending_returns(pending_source)

        confirmed_sms_map: Dict[str, str] = {
            k.upper(): v for k, v in drive_storage_service.get_sms_senders(user_email).items()
        }
        if request.sms_sender_map:
            for k, v in request.sms_sender_map.items():
                if k and v:
                    confirmed_sms_map[k.strip().upper()] = v.strip()

        user_groq_key = request.groq_api_key.strip() if request.groq_api_key and request.groq_api_key.strip() else None
        if not user_groq_key and settings_data.get("groq_api_key_encrypted"):
            try:
                user_groq_key = credential_cipher.decrypt(settings_data["groq_api_key_encrypted"])
            except Exception:
                pass
        groq_model = settings_data.get("groq_model", "openai/gpt-oss-20b")
        threshold = settings_data.get("high_confidence_threshold", 0.85)

        matched_format = 0
        skipped_format = 0
        blocked_sensitive = 0
        skipped_non_txn = 0
        extracted_count = 0
        confirmed_count = 0
        pending_count = 0
        duplicates_count = 0
        new_transactions: List[Dict[str, Any]] = []
        inter_bank_transfers: List[Dict[str, Any]] = []
        notifications: List[str] = []
        audit_logs: List[Dict[str, Any]] = []
        pending_confirm_map: Dict[str, PendingSmsBankConfirmation] = {}
        seen_msg_ids = set()
        for t in existing_txns:
            for k in ("source_message_id", "email_message_id", "paired_source_message_id"):
                v = str(t.get(k) or "").strip()
                if v:
                    seen_msg_ids.add(v)

        for msg in request.messages:
            raw_sender = msg.sender.strip()
            body = msg.body.strip()

            # 1. Strict SMS naming format check (e.g. AX-ICICIT-S ending with -S)
            if not self.is_transactional_sms_sender(raw_sender):
                skipped_format += 1
                continue

            matched_format += 1

            # 2. Strict OTP / Password guard (never store, log, or pass to LLM)
            if contains_sensitive_auth_keywords(f"{raw_sender}\n{body}"):
                blocked_sensitive += 1
                continue

            # 2b. Only real debit/credit messages continue (no promos, reminders, balance
            #     alerts). These are dropped silently and NEVER reach the LLM.
            if not is_transaction_message(body):
                skipped_non_txn += 1
                continue

            # 3. Skip already-processed message IDs BEFORE calling LLM
            if msg.id and msg.id in seen_msg_ids:
                duplicates_count += 1
                continue
            if msg.id:
                seen_msg_ids.add(msg.id)

            # 3. Resolve bank from confirmed SMS map OR detect from header name (first-time confirmation)
            core_code = self.extract_sms_core_code(raw_sender)
            mapped_bank = confirmed_sms_map.get(raw_sender.upper()) or confirmed_sms_map.get(core_code)
            needs_bank_confirm = False

            if not mapped_bank:
                suggested_bank, matched_existing = self.guess_bank_from_sms_sender(raw_sender, user_bank_accounts)
                mapped_bank = matched_existing or suggested_bank
                needs_bank_confirm = True

            # 4. Extract & classify (with LLM trace)
            trace_out: Dict[str, Any] = {}
            txn = transaction_classifier.process_transaction_text(
                text=body,
                sender_email=raw_sender,
                message_id=msg.id,
                user_groq_key=user_groq_key,
                groq_model=groq_model,
                auto_confirm_threshold=threshold,
                mapped_bank_name=mapped_bank,
                user_bank_accounts=user_bank_accounts,
                user_categories=user_categories,
                pending_returns_split=pending_returns_split,
                source="sms",
                trace_out=trace_out,
            )

            if not txn:
                audit_logs.append(self.build_audit_log(
                    source="sms",
                    sender=raw_sender,
                    mapped_bank=mapped_bank,
                    subject_or_header=f"SMS from {raw_sender}",
                    message_read=body,
                    decision="skipped_non_financial",
                    llm_used=bool(trace_out.get("llm_used")),
                    llm_payload_sent=trace_out.get("llm_payload_sent"),
                    llm_response=trace_out.get("llm_response"),
                ))
                continue

            extracted_count += 1
            is_dup, _ = duplicate_detector.is_duplicate(txn, existing_txns)
            repeat = None if is_dup else self.find_repeat(txn, body, existing_txns)
            if repeat and repeat["certain"]:
                is_dup = True  # identical SMS incl. balance/ref => carrier/bank resend
            elif repeat:
                # Identical text but nothing proves it is a resend (e.g. two Rs 20 chai payments).
                prev = repeat["existing"]
                note = (
                    f"\n\n⚠️ This SMS is identical to an earlier one today (₹{float(prev.get('amount') or 0):,.2f}). "
                    "Was this a SEPARATE payment, or a repeated message? Reply 'ignore' if it's a repeat."
                )
                txn.clarification_question = (txn.clarification_question or "") + note
            if is_dup:
                duplicates_count += 1
                audit_logs.append(self.build_audit_log(
                    source="sms",
                    sender=raw_sender,
                    mapped_bank=mapped_bank,
                    subject_or_header=f"SMS from {raw_sender}",
                    message_read=body,
                    decision="duplicate",
                    llm_used=bool(trace_out.get("llm_used")),
                    llm_payload_sent=trace_out.get("llm_payload_sent"),
                    llm_response=trace_out.get("llm_response"),
                ))
                continue

            txn_dict = txn.to_dict()
            existing_txns.append(txn_dict)
            new_transactions.append(txn_dict)

            if needs_bank_confirm:
                suggested_bank, matched_existing = self.guess_bank_from_sms_sender(raw_sender, user_bank_accounts)
                if core_code not in pending_confirm_map:
                    pending_confirm_map[core_code] = PendingSmsBankConfirmation(
                        sender=raw_sender,
                        core_code=core_code,
                        suggested_bank_name=suggested_bank,
                        matched_existing_bank=matched_existing,
                        sample_preview=body[:120],
                        transaction_ids=[txn.id],
                    )
                else:
                    pending_confirm_map[core_code].transaction_ids.append(txn.id)

            if txn.is_inter_bank_transfer:
                confirmed_count += 1
                inter_bank_transfers.append(txn_dict)
                notifications.append(
                    f"Inter-bank transfer of {txn.currency} {txn.amount:,.2f} "
                    f"({txn.from_account or txn.account_name or 'Bank'} -> {txn.to_account or 'Bank'}) saved directly from SMS."
                )
                decision = "inter_bank_auto_saved"
            else:
                if txn.status == "confirmed":
                    confirmed_count += 1
                else:
                    pending_count += 1
                decision = "passed_to_llm" if trace_out.get("llm_used") else "deterministic_only"

            audit_logs.append(self.build_audit_log(
                source="sms",
                sender=raw_sender,
                mapped_bank=mapped_bank,
                subject_or_header=f"SMS from {raw_sender}",
                message_read=body,
                decision=decision,
                llm_used=bool(trace_out.get("llm_used")),
                llm_payload_sent=trace_out.get("llm_payload_sent"),
                llm_response=trace_out.get("llm_response"),
                transaction_id=txn.id,
            ))

        # Pair two-sided inter-bank SMS legs (both same-batch and across separate syncs within 24h)
        new_transactions, replaced_ids, reversed_prior_txns = self._reconcile_inter_bank_pairs(
            new_transactions=new_transactions,
            existing_txns=existing_txns,
            pending_confirm_map=pending_confirm_map,
        )

        # Detect missing transactions via reported bank balance gaps & reconcile late-arriving SMS
        new_transactions, gap_replaced_ids, gap_notifications = self._reconcile_balance_gaps(
            new_transactions=new_transactions,
            existing_txns=existing_txns,
            user_bank_accounts=user_bank_accounts,
            already_replaced_ids=replaced_ids,
        )
        for rid in gap_replaced_ids:
            if rid not in replaced_ids:
                replaced_ids.append(rid)

        # Recompute summary counts, inter_bank_transfers, and notifications cleanly after pairing
        confirmed_count = 0
        pending_count = 0
        inter_bank_transfers = []
        notifications = list(gap_notifications)
        for t in new_transactions:
            if t.get("is_inter_bank_transfer"):
                confirmed_count += 1
                inter_bank_transfers.append(t)
                notifications.append(
                    f"Inter-bank transfer of {t.get('currency', 'INR')} {float(t.get('amount', 0.0)):,.2f} "
                    f"({t.get('from_account') or t.get('account_name') or 'Bank'} -> {t.get('to_account') or 'Bank'}) saved directly from SMS."
                )
            elif t.get("status") == "confirmed":
                confirmed_count += 1
            else:
                pending_count += 1

        if not is_client_local_mode:
            if new_transactions or replaced_ids:
                drive_storage_service.save_transactions(user_email, existing_txns)
                from app.services.finance_service import finance_service
                for old_t in reversed_prior_txns:
                    if old_t.get("status") == "confirmed" or old_t.get("is_inter_bank_transfer"):
                        rev = dict(old_t)
                        rev["type"] = "expense" if old_t.get("type") == "income" else "income"
                        rev["account_balance_after"] = None
                        rev["status"] = "confirmed"
                        finance_service.apply_transaction_balance_effect(user_email, rev)
                for t in inter_bank_transfers:
                    finance_service.apply_transaction_balance_effect(user_email, t)
            if audit_logs:
                drive_storage_service.append_ingestion_logs(user_email, audit_logs)

        return SmsIngestResult(
            messages_received=len(request.messages),
            messages_matched_format=matched_format,
            messages_skipped_format=skipped_format,
            messages_blocked_sensitive=blocked_sensitive,
            messages_skipped_non_transaction=skipped_non_txn,
            transactions_extracted=len(new_transactions),
            transactions_confirmed=confirmed_count,
            transactions_pending_clarification=pending_count,
            duplicates_skipped=duplicates_count,
            inter_bank_transfers_count=len(inter_bank_transfers),
            inter_bank_transfers=inter_bank_transfers,
            notifications=notifications,
            pending_bank_confirmations=list(pending_confirm_map.values()),
            transactions=new_transactions,
            replaced_transaction_ids=replaced_ids,
            audit_logs=audit_logs,
        )

    @staticmethod
    def _reconcile_inter_bank_pairs(
        new_transactions: List[Dict[str, Any]],
        existing_txns: List[Dict[str, Any]],
        pending_confirm_map: Dict[str, PendingSmsBankConfirmation],
    ) -> tuple[List[Dict[str, Any]], List[str], List[Dict[str, Any]]]:
        """
        Pairs two-sided SMS legs (e.g. debit ₹100 from ICICI + credit ₹100 to DBS)
        either in the same sync batch OR across separate syncs within 24 hours,
        merging them into a single confirmed Inter-Bank Transfer transaction.
        """
        if not new_transactions:
            return new_transactions, [], []

        from datetime import datetime, timedelta

        def _bank(t: Dict[str, Any]) -> str:
            return (t.get("account_name") or t.get("from_account") or t.get("to_account") or "").strip()

        def _is_debit_leg(t: Dict[str, Any]) -> bool:
            return (t.get("type") == "expense") or (
                bool(t.get("is_inter_bank_transfer")) and bool(t.get("from_account")) and not t.get("to_account")
            )

        def _is_credit_leg(t: Dict[str, Any]) -> bool:
            return (t.get("type") == "income") or (
                bool(t.get("is_inter_bank_transfer")) and bool(t.get("to_account")) and not t.get("from_account")
            )

        def _parse_dt(t: Dict[str, Any]) -> Optional[datetime]:
            for k in ("date", "created_at"):
                raw = str(t.get(k) or "").strip()
                if raw:
                    try:
                        return datetime.fromisoformat(raw.replace("Z", "+00:00")).replace(tzinfo=None)
                    except Exception:
                        pass
            return None

        def _within_24h(t1: Dict[str, Any], t2: Dict[str, Any]) -> bool:
            d1, d2 = _parse_dt(t1), _parse_dt(t2)
            if d1 is None or d2 is None:
                return True
            return abs(d1 - d2) <= timedelta(hours=24)

        def _merge_pair(t_a: Dict[str, Any], t_b: Dict[str, Any]) -> Dict[str, Any]:
            debit_leg, credit_leg = (t_a, t_b) if _is_debit_leg(t_a) or not _is_debit_leg(t_b) else (t_b, t_a)
            from_bank = (debit_leg.get("from_account") or _bank(debit_leg)).strip()
            to_bank = (credit_leg.get("to_account") or _bank(credit_leg)).strip()
            merged = dict(debit_leg)
            merged["type"] = "transfer"
            merged["category"] = "Inter-Bank Transfer"
            merged["status"] = "confirmed"
            merged["is_inter_bank_transfer"] = True
            merged["account_name"] = from_bank
            merged["from_account"] = from_bank
            merged["to_account"] = to_bank
            merged["merchant"] = f"{from_bank} -> {to_bank}"
            merged["reason"] = f"Inter-bank transfer ({from_bank} to {to_bank})"
            merged["paired_source_message_id"] = credit_leg.get("source_message_id")
            merged["confidence"] = max(
                float(debit_leg.get("confidence", 0.0) or 0.0),
                float(credit_leg.get("confidence", 0.0) or 0.0),
                0.95,
            )
            merged["needs_clarification"] = False
            merged["clarification_question"] = None
            return merged

        new_ids = {t["id"] for t in new_transactions}
        consumed_ids = set()
        replaced_ids: List[str] = []
        reversed_prior_txns: List[Dict[str, Any]] = []
        merged_results: List[Dict[str, Any]] = []

        # 1. Same-batch pairing
        for i, t1 in enumerate(new_transactions):
            if t1["id"] in consumed_ids:
                continue

            amt1 = round(float(t1.get("amount", 0.0) or 0.0), 2)
            bank1 = _bank(t1)
            paired_idx = None

            for j in range(i + 1, len(new_transactions)):
                t2 = new_transactions[j]
                if t2["id"] in consumed_ids:
                    continue
                amt2 = round(float(t2.get("amount", 0.0) or 0.0), 2)
                bank2 = _bank(t2)
                if amt1 <= 0 or amt1 != amt2 or not bank1 or not bank2 or bank1.lower() == bank2.lower():
                    continue
                if not _within_24h(t1, t2):
                    continue

                if (_is_debit_leg(t1) and _is_credit_leg(t2)) or (_is_credit_leg(t1) and _is_debit_leg(t2)):
                    paired_idx = j
                    break
                if t1.get("is_inter_bank_transfer") and (
                    (t1.get("from_account") or "").lower() in (bank1.lower(), bank2.lower())
                    or (t1.get("to_account") or "").lower() in (bank1.lower(), bank2.lower())
                ):
                    paired_idx = j
                    break

            if paired_idx is not None:
                t2 = new_transactions[paired_idx]
                consumed_ids.add(t2["id"])
                merged = _merge_pair(t1, t2)
                merged_results.append(merged)
                existing_txns[:] = [
                    merged if x.get("id") == t1["id"] else x
                    for x in existing_txns
                    if x.get("id") != t2["id"]
                ]
                for conf in pending_confirm_map.values():
                    if t2["id"] in conf.transaction_ids:
                        conf.transaction_ids.remove(t2["id"])
                continue

            # 2. Cross-sync pairing against prior transactions from an earlier sync (within 24h)
            matched_prior = None
            for old_t in existing_txns:
                old_id = old_t.get("id")
                if not old_id or old_id in new_ids or old_id in replaced_ids:
                    continue
                if old_t.get("status") == "rejected":
                    continue
                amt_old = round(float(old_t.get("amount", 0.0) or 0.0), 2)
                bank_old = _bank(old_t)
                if amt1 <= 0 or amt1 != amt_old or not bank1 or not bank_old or bank1.lower() == bank_old.lower():
                    continue
                if not _within_24h(t1, old_t):
                    continue
                # If prior txn was an earlier single-leg expense/income, merge into one transfer
                if not old_t.get("is_inter_bank_transfer") and (
                    (_is_debit_leg(t1) and _is_credit_leg(old_t))
                    or (_is_credit_leg(t1) and _is_debit_leg(old_t))
                ):
                    matched_prior = old_t
                    break

            if matched_prior is not None:
                replaced_ids.append(matched_prior["id"])
                reversed_prior_txns.append(matched_prior)
                merged = _merge_pair(t1, matched_prior)
                merged_results.append(merged)
                existing_txns[:] = [
                    merged if x.get("id") == t1["id"] else x
                    for x in existing_txns
                    if x.get("id") != matched_prior["id"]
                ]
            else:
                merged_results.append(t1)

        return merged_results, replaced_ids, reversed_prior_txns

    @staticmethod
    def _reconcile_balance_gaps(
        new_transactions: List[Dict[str, Any]],
        existing_txns: List[Dict[str, Any]],
        user_bank_accounts: List[Dict[str, Any]],
        already_replaced_ids: List[str],
    ) -> tuple[List[Dict[str, Any]], List[str], List[str]]:
        """
        Detects missing (unnotified) transactions by comparing the bank's reported balance
        against (saved_balance + pending_clarification_txns), and merges late-arriving SMS
        into any matching balance-gap placeholder without double-counting.
        """
        if not new_transactions:
            return new_transactions, [], []

        import uuid

        def _signed(t: Dict[str, Any]) -> float:
            amt = round(float(t.get("amount", 0.0) or 0.0), 2)
            tp = str(t.get("type") or "expense").lower()
            if tp == "income":
                return amt
            if tp == "expense":
                return -amt
            return 0.0

        projected_bal: Dict[str, float] = {}
        for acc in user_bank_accounts:
            name = str(acc.get("name") or "").strip().lower()
            if name and acc.get("balance") is not None:
                projected_bal[name] = round(float(acc.get("balance") or 0.0), 2)

        new_ids = {t.get("id") for t in new_transactions}
        replaced_set = set(already_replaced_ids)
        gap_placeholders: Dict[str, List[Dict[str, Any]]] = {}

        for old_t in existing_txns:
            old_id = old_t.get("id")
            if not old_id or old_id in new_ids or old_id in replaced_set:
                continue
            status = str(old_t.get("status") or "").lower()
            if status == "rejected":
                continue
            bank_key = str(old_t.get("account_name") or "").strip().lower()
            if not bank_key:
                continue

            if old_t.get("is_balance_gap_placeholder") is True:
                gap_placeholders.setdefault(bank_key, []).append(old_t)

            # Include unconfirmed pending_clarification transactions in expected balance
            if status == "pending_clarification" and bank_key in projected_bal:
                projected_bal[bank_key] = round(projected_bal[bank_key] + _signed(old_t), 2)

        ordered_new = sorted(
            new_transactions,
            key=lambda x: f"{x.get('date') or ''} {x.get('time') or ''} {x.get('created_at') or ''}",
        )

        final_txns: List[Dict[str, Any]] = []
        gap_replaced_ids: List[str] = []
        gap_notifications: List[str] = []

        for t in ordered_new:
            bank_name = str(t.get("account_name") or "").strip()
            bank_key = bank_name.lower()
            t_amt = round(float(t.get("amount", 0.0) or 0.0), 2)
            t_type = str(t.get("type") or "expense").lower()
            signed = _signed(t)

            # 1. Late-arrival reconciliation against an existing balance-gap placeholder
            matched_gap = None
            for idx, gp in enumerate(gap_placeholders.get(bank_key, [])):
                gp_amt = round(float(gp.get("amount", 0.0) or 0.0), 2)
                gp_type = str(gp.get("type") or "expense").lower()
                if gp_type == t_type and gp_amt == t_amt:
                    matched_gap = gap_placeholders[bank_key].pop(idx)
                    break

            if matched_gap is not None:
                gap_replaced_ids.append(matched_gap["id"])
                if str(matched_gap.get("status") or "").lower() == "confirmed":
                    # Preserve user's confirmed category/reason while attaching real SMS metadata
                    t["status"] = "confirmed"
                    t["category"] = matched_gap.get("category") or t.get("category") or "Uncategorized"
                    if matched_gap.get("reason"):
                        t["reason"] = matched_gap.get("reason")
                    t["needs_clarification"] = False
                    t["clarification_question"] = None
                final_txns.append(t)
                continue

            # 2. Check reported balance against projected balance before this SMS
            reported_bal = t.get("account_balance_after")
            if reported_bal is not None and bank_key in projected_bal:
                reported_f = round(float(reported_bal), 2)
                expected_before = projected_bal[bank_key]
                implied_before = round(reported_f - signed, 2)
                gap = round(implied_before - expected_before, 2)

                if abs(gap) >= 0.01:
                    gap_type = "income" if gap > 0 else "expense"
                    gap_amt = round(abs(gap), 2)
                    gap_id = f"gap_{uuid.uuid4().hex[:12]}"
                    gap_txn = {
                        "id": gap_id,
                        "amount": gap_amt,
                        "currency": t.get("currency", "INR"),
                        "type": gap_type,
                        "category": "Uncategorized",
                        "categories": [],
                        "merchant": "Missing Transaction (No SMS/Email)",
                        "account_name": bank_name,
                        "date": t.get("date"),
                        "time": t.get("time"),
                        "source": "balance_reconciliation",
                        "status": "pending_clarification",
                        "confidence_score": 0.5,
                        "needs_clarification": True,
                        "is_balance_gap_placeholder": True,
                        "account_balance_after": implied_before,
                        "clarification_question": (
                            f"Balance mismatch on {bank_name}: expected ₹{expected_before:,.2f} before this SMS, "
                            f"but bank reported ₹{implied_before:,.2f} (₹{gap_amt:,.2f} "
                            f"{'received' if gap > 0 else 'spent'} with no SMS/email). What was this for?"
                        ),
                        "suggested_categories": ["Food", "Transport", "Shopping", "Transfer", "Other"],
                    }
                    final_txns.append(gap_txn)
                    existing_txns.append(gap_txn)
                    gap_placeholders.setdefault(bank_key, []).append(gap_txn)
                    gap_notifications.append(
                        f"Missing ₹{gap_amt:,.2f} {gap_type} detected on {bank_name}. Tap Clarify to label it."
                    )

                projected_bal[bank_key] = reported_f
            elif bank_key in projected_bal:
                projected_bal[bank_key] = round(projected_bal[bank_key] + signed, 2)

            final_txns.append(t)

        return final_txns, gap_replaced_ids, gap_notifications


sms_service = SmsService()
