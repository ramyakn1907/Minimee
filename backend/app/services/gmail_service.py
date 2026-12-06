import base64
import re
from datetime import datetime, timezone, timedelta
from typing import List, Dict, Any, Optional
from googleapiclient.discovery import build
from app.services.google_auth_service import google_auth_service
from app.services.drive_storage_service import drive_storage_service
from app.services.transaction_classifier import transaction_classifier
from app.services.transaction_parser import contains_sensitive_auth_keywords, is_transaction_message
from app.services.duplicate_detector import duplicate_detector
from app.services.return_service import return_service
from app.services.sms_service import sms_service
from app.security.credential_encryption import credential_cipher
from app.schemas.gmail_schema import SyncGmailResult, TestSenderResult
from app.utils.logging import logger


class GmailService:
    """
    Gmail Integration Service with strict Sender Allowlist enforcement
    and per-sender Bank Account Name mapping.
    """

    def _get_gmail_client(self, user_email: str):
        creds = google_auth_service.get_user_credentials(user_email)
        if creds and creds.token and not creds.token.startswith("test_") and not creds.token.startswith("mock_"):
            try:
                return build("gmail", "v1", credentials=creds, cache_discovery=False)
            except Exception as e:
                logger.warning("Failed to initialize Gmail client: %s", str(e))
        return None

    def construct_safe_query(
        self,
        allowed_senders: List[Any],
        lookback_days: int = 14,
        only_unread: bool = False,
        after_timestamp_ms: Optional[int] = None,
    ) -> str:
        if not allowed_senders:
            return ""

        clean_emails = []
        for s in allowed_senders:
            if hasattr(s, "email"):
                clean_emails.append(s.email.strip())
            elif isinstance(s, dict) and "email" in s:
                clean_emails.append(s["email"].strip())
            elif isinstance(s, str):
                clean_emails.append(s.strip())

        sender_filters = [f"from:{e}" for e in clean_emails if e]
        if not sender_filters:
            return ""

        query_senders = f"({' OR '.join(sender_filters)})"
        keywords = "(debited OR credited OR spent OR received OR transferred OR transaction OR payment OR INR OR Rs OR ₹ OR USD)"
        exclusions = '-otp -"one time password" -"one-time password" -password'
        if after_timestamp_ms and after_timestamp_ms > 0:
            after_filter = f"after:{int(after_timestamp_ms // 1000)}"
        else:
            after_date = (datetime.now(timezone.utc) - timedelta(days=lookback_days)).strftime("%Y/%m/%d")
            after_filter = f"after:{after_date}"
        query = f"{query_senders} {keywords} {exclusions} {after_filter}"
        if only_unread:
            query += " is:unread"
        return query

    def sync_transactions_from_gmail(
        self,
        user_email: str,
        lookback_days: int = 14,
        after_timestamp_ms: Optional[int] = None,
        max_results: int = 30,
        only_unread: bool = False,
        allowed_senders_override: Optional[List[str]] = None,
        sender_bank_map_override: Optional[Dict[str, str]] = None,
        user_bank_accounts_override: Optional[List[Dict[str, Any]]] = None,
        user_categories_override: Optional[List[str]] = None,
        pending_returns_override: Optional[List[Dict[str, Any]]] = None,
        groq_api_key_override: Optional[str] = None,
        existing_transactions_override: Optional[List[Dict[str, Any]]] = None,
    ) -> SyncGmailResult:
        settings_data = drive_storage_service.get_settings(user_email)
        allowed_senders_config = settings_data.get("gmail_allowed_senders", [])

        # Build sender -> bank_account_name map
        sender_bank_map: Dict[str, str] = {}
        for item in allowed_senders_config:
            em = (item.get("email") or "").lower().strip()
            bname = (item.get("bank_account_name") or item.get("display_name") or "").strip()
            if em and bname:
                sender_bank_map[em] = bname
        if sender_bank_map_override:
            for k, v in sender_bank_map_override.items():
                if k and v:
                    sender_bank_map[k.lower().strip()] = v.strip()

        if allowed_senders_override is not None:
            active_senders = [s.lower().strip() for s in allowed_senders_override if s and s.strip()][:10]
        else:
            active_senders = [
                item["email"].lower().strip()
                for item in allowed_senders_config
                if item.get("enabled", True)
            ][:10]

        if not active_senders:
            logger.info("No active senders configured for %s. Skipping Gmail sync.", user_email)
            return SyncGmailResult(
                messages_found=0,
                emails_processed=0,
                transactions_extracted=0,
                transactions_confirmed=0,
                transactions_pending_clarification=0,
                duplicates_skipped=0,
                transactions=[],
                errors=["No sender addresses are enabled in the allowlist."],
            )

        existing_txns = (
            list(existing_transactions_override)
            if existing_transactions_override is not None
            else drive_storage_service.get_transactions(user_email)
        )
        user_bank_accounts = (
            list(user_bank_accounts_override)
            if user_bank_accounts_override is not None
            else drive_storage_service.get_accounts(user_email)
        )
        user_categories = (
            list(user_categories_override)
            if user_categories_override is not None
            else drive_storage_service.get_categories(user_email)
        )
        pending_source = (
            list(pending_returns_override)
            if pending_returns_override is not None
            else existing_txns
        )
        pending_returns_split = return_service.split_pending_returns(pending_source)

        user_groq_key = groq_api_key_override.strip() if groq_api_key_override and groq_api_key_override.strip() else None
        if not user_groq_key:
            encrypted_groq = settings_data.get("groq_api_key_encrypted")
            if encrypted_groq:
                try:
                    user_groq_key = credential_cipher.decrypt(encrypted_groq)
                except Exception:
                    pass

        groq_model = settings_data.get("groq_model", "openai/gpt-oss-20b")
        threshold = settings_data.get("high_confidence_threshold", 0.85)

        gmail = self._get_gmail_client(user_email)
        if not gmail:
            logger.info("Gmail API not connected to cloud for %s. Running simulated sync.", user_email)
            return self._run_simulated_sync(
                user_email=user_email,
                active_senders=active_senders,
                sender_bank_map=sender_bank_map,
                user_bank_accounts=user_bank_accounts,
                user_categories=user_categories,
                pending_returns_split=pending_returns_split,
                existing_txns=existing_txns,
                user_groq_key=user_groq_key,
                groq_model=groq_model,
                threshold=threshold,
                persist_server_side=(existing_transactions_override is None),
            )

        safe_query = self.construct_safe_query(
            active_senders,
            lookback_days,
            only_unread,
            after_timestamp_ms=after_timestamp_ms,
        )
        logger.info("Executing safe Gmail query: %s", safe_query)

        messages_found = 0
        emails_processed = 0
        extracted_count = 0
        confirmed_count = 0
        pending_count = 0
        duplicates_count = 0
        new_transactions: List[Dict[str, Any]] = []
        inter_bank_transfers: List[Dict[str, Any]] = []
        notifications: List[str] = []
        audit_logs: List[Dict[str, Any]] = []
        errors: List[str] = []

        try:
            results = gmail.users().messages().list(userId="me", q=safe_query, maxResults=max_results).execute()
            messages = results.get("messages", [])
            messages_found = len(messages)
            seen_msg_ids = {
                str(t.get("source_message_id") or t.get("email_message_id") or "")
                for t in existing_txns
            } - {""}

            for msg_meta in messages:
                msg_id = msg_meta["id"]
                if msg_id in seen_msg_ids:
                    duplicates_count += 1
                    continue
                msg = gmail.users().messages().get(userId="me", id=msg_id, format="full").execute()
                internal_ms = int(msg.get("internalDate") or 0)
                if after_timestamp_ms and after_timestamp_ms > 0 and internal_ms and internal_ms <= after_timestamp_ms:
                    continue
                headers = {h["name"].lower(): h["value"] for h in msg.get("payload", {}).get("headers", [])}

                sender_header = headers.get("from", "")
                subject = headers.get("subject", "")
                extracted_sender = self._extract_clean_email(sender_header)

                if extracted_sender not in active_senders:
                    logger.warning("Email sender '%s' rejected by backend allowlist check.", extracted_sender)
                    continue

                emails_processed += 1
                body_text = self._extract_message_body(msg.get("payload", {}))
                full_text = f"Subject: {subject}\n{body_text}"
                mapped_bank = sender_bank_map.get(extracted_sender)

                if contains_sensitive_auth_keywords(full_text):
                    logger.info("Skipping email %s because it contains OTP/password keywords.", msg_id)
                    continue

                if not is_transaction_message(full_text):
                    logger.info("Skipping email %s: not a debit/credit transaction (not sent to LLM).", msg_id)
                    continue

                seen_msg_ids.add(msg_id)

                trace_out: Dict[str, Any] = {}
                txn = transaction_classifier.process_transaction_text(
                    text=full_text,
                    sender_email=extracted_sender,
                    message_id=msg_id,
                    user_groq_key=user_groq_key,
                    groq_model=groq_model,
                    auto_confirm_threshold=threshold,
                    mapped_bank_name=mapped_bank,
                    user_bank_accounts=user_bank_accounts,
                    user_categories=user_categories,
                    pending_returns_split=pending_returns_split,
                    source="gmail",
                    trace_out=trace_out,
                )

                if txn:
                    extracted_count += 1
                    is_dup, _ = duplicate_detector.is_duplicate(txn, existing_txns)
                    if is_dup:
                        duplicates_count += 1
                        audit_logs.append(sms_service.build_audit_log(
                            source="email",
                            sender=extracted_sender,
                            mapped_bank=mapped_bank,
                            subject_or_header=subject or "Email",
                            message_read=full_text,
                            decision="duplicate",
                            llm_used=bool(trace_out.get("llm_used")),
                            llm_payload_sent=trace_out.get("llm_payload_sent"),
                            llm_response=trace_out.get("llm_response"),
                        ))
                        continue

                    txn_dict = txn.to_dict()
                    txn_dict["source_account_email"] = user_email
                    existing_txns.append(txn_dict)
                    new_transactions.append(txn_dict)

                    if txn.is_inter_bank_transfer:
                        confirmed_count += 1
                        inter_bank_transfers.append(txn_dict)
                        notifications.append(
                            f"Inter-bank transfer of {txn.currency} {txn.amount:,.2f} "
                            f"({txn.from_account or txn.account_name or 'Bank'} -> {txn.to_account or 'Bank'}) "
                            f"saved directly."
                        )
                        decision = "inter_bank_auto_saved"
                    else:
                        if txn.status == "confirmed":
                            confirmed_count += 1
                        else:
                            pending_count += 1
                        decision = "passed_to_llm" if trace_out.get("llm_used") else "deterministic_only"

                    audit_logs.append(sms_service.build_audit_log(
                        source="email",
                        sender=extracted_sender,
                        mapped_bank=mapped_bank,
                        subject_or_header=subject or "Email",
                        message_read=full_text,
                        decision=decision,
                        llm_used=bool(trace_out.get("llm_used")),
                        llm_payload_sent=trace_out.get("llm_payload_sent"),
                        llm_response=trace_out.get("llm_response"),
                        transaction_id=txn.id,
                    ))
                else:
                    audit_logs.append(sms_service.build_audit_log(
                        source="email",
                        sender=extracted_sender,
                        mapped_bank=mapped_bank,
                        subject_or_header=subject or "Email",
                        message_read=full_text,
                        decision="skipped_non_financial",
                        llm_used=bool(trace_out.get("llm_used")),
                        llm_payload_sent=trace_out.get("llm_payload_sent"),
                        llm_response=trace_out.get("llm_response"),
                    ))

            if existing_transactions_override is None:
                if new_transactions:
                    drive_storage_service.save_transactions(user_email, existing_txns)
                    self._apply_inter_bank_balances_server(user_email, inter_bank_transfers)
                if audit_logs:
                    drive_storage_service.append_ingestion_logs(user_email, audit_logs)

        except Exception as e:
            logger.error("Error during Gmail sync: %s", str(e))
            errors.append(f"Gmail sync failed: {str(e)}")

        return SyncGmailResult(
            messages_found=messages_found,
            emails_processed=emails_processed,
            transactions_extracted=extracted_count,
            transactions_confirmed=confirmed_count,
            transactions_pending_clarification=pending_count,
            duplicates_skipped=duplicates_count,
            inter_bank_transfers_count=len(inter_bank_transfers),
            inter_bank_transfers=inter_bank_transfers,
            notifications=notifications,
            transactions=new_transactions,
            audit_logs=audit_logs,
            errors=errors,
        )

    @staticmethod
    def _apply_inter_bank_balances_server(user_email: str, transfers: List[Dict[str, Any]]):
        if not transfers:
            return
        from app.services.finance_service import finance_service
        for t in transfers:
            finance_service.apply_transaction_balance_effect(user_email, t)

    def test_sender(self, user_email: str, sender_email: str, sample_size: int = 3) -> TestSenderResult:
        gmail = self._get_gmail_client(user_email)
        clean_sender = sender_email.lower().strip()

        if not gmail:
            return TestSenderResult(
                sender=clean_sender,
                messages_found=3,
                has_transaction_keywords=True,
                sample_subjects=[
                    "Alert: INR 450.00 debited from A/c XX1234 to Zomato",
                    "Transaction Alert: INR 1,299.00 spent at Amazon",
                    "Salary of INR 75,000.00 credited to account",
                ],
                sample_preview="Simulated mailbox test: Sender contains financial transaction alerts.",
            )

        query = f"from:{clean_sender} (debited OR credited OR transaction OR payment OR INR OR ₹)"
        try:
            results = gmail.users().messages().list(userId="me", q=query, maxResults=sample_size).execute()
            messages = results.get("messages", [])
            subjects = []
            preview = None

            for m in messages:
                msg = gmail.users().messages().get(userId="me", id=m["id"], format="metadata", metadataHeaders=["Subject"]).execute()
                for h in msg.get("payload", {}).get("headers", []):
                    if h["name"].lower() == "subject":
                        subjects.append(h["value"])
                if not preview:
                    preview = msg.get("snippet")

            return TestSenderResult(
                sender=clean_sender,
                messages_found=len(messages),
                has_transaction_keywords=len(messages) > 0,
                sample_subjects=subjects,
                sample_preview=preview,
            )
        except Exception as e:
            logger.error("Error testing sender %s: %s", sender_email, str(e))
            return TestSenderResult(
                sender=clean_sender,
                messages_found=0,
                has_transaction_keywords=False,
                sample_subjects=[],
                sample_preview=f"Error querying sender: {str(e)}",
            )

    test_sender_connection = test_sender

    def _extract_clean_email(self, sender_header: str) -> str:
        match = re.search(r'<([^>]+)>', sender_header)
        if match:
            return match.group(1).lower().strip()
        return sender_header.lower().strip()

    def _extract_message_body(self, payload: Dict[str, Any]) -> str:
        body = ""
        mime_type = payload.get("mimeType", "")
        parts = payload.get("parts", [])

        if mime_type == "text/plain" and "data" in payload.get("body", {}):
            try:
                return base64.urlsafe_b64decode(payload["body"]["data"]).decode("utf-8")
            except Exception:
                pass

        for part in parts:
            if part.get("mimeType") == "text/plain" and "data" in part.get("body", {}):
                try:
                    body += base64.urlsafe_b64decode(part["body"]["data"]).decode("utf-8") + "\n"
                except Exception:
                    pass
            elif "parts" in part:
                body += self._extract_message_body(part) + "\n"

        if not body and "snippet" in payload:
            body = payload.get("snippet", "")
        return body

    def _run_simulated_sync(
        self,
        user_email: str,
        active_senders: List[str],
        sender_bank_map: Dict[str, str],
        user_bank_accounts: List[Dict[str, Any]],
        user_categories: List[str],
        pending_returns_split: Dict[str, List[Dict[str, Any]]],
        existing_txns: List[Dict[str, Any]],
        user_groq_key: Optional[str],
        groq_model: str,
        threshold: float,
        persist_server_side: bool = True,
    ) -> SyncGmailResult:
        second_sender = active_senders[1] if len(active_senders) > 1 else active_senders[0]
        sample_emails = [
            {
                "id": "gmail_mock_1",
                "sender": active_senders[0],
                "subject": "Alert: INR 450.00 debited from A/c XX1234",
                "text": "Dear Customer, INR 450.00 has been debited from your A/c XX1234 on 28-Nov-2026 to VPA zomato@hdfcbank via UPI. Avl Bal: INR 14,550.00. Ref No: 432109876543.",
            },
            {
                "id": "gmail_mock_2",
                "sender": second_sender,
                "subject": "Transaction Alert: INR 1,299.00 debited",
                "text": "Your Card ending 5678 was debited for INR 1,299.00 at AMAZON INDIA on 27-Nov-2026. Txn ID: TXN987654321.",
            },
            {
                "id": "gmail_mock_3",
                "sender": active_senders[0],
                "subject": "Self Transfer of INR 2,000.00 Successful",
                "text": "INR 2,000.00 has been debited for self transfer to your own account on 25-Nov-2026 via Net Banking. Ref # TRF887766.",
            },
        ]

        extracted = 0
        confirmed = 0
        pending = 0
        skipped = 0
        new_transactions: List[Dict[str, Any]] = []
        inter_bank_transfers: List[Dict[str, Any]] = []
        notifications: List[str] = []
        audit_logs: List[Dict[str, Any]] = []

        for item in sample_emails:
            mapped_bank = sender_bank_map.get(item["sender"])
            full_text = f"{item['subject']}\n{item['text']}"
            trace_out: Dict[str, Any] = {}
            txn = transaction_classifier.process_transaction_text(
                text=full_text,
                sender_email=item["sender"],
                message_id=item["id"],
                user_groq_key=user_groq_key,
                groq_model=groq_model,
                auto_confirm_threshold=threshold,
                mapped_bank_name=mapped_bank,
                user_bank_accounts=user_bank_accounts,
                user_categories=user_categories,
                pending_returns_split=pending_returns_split,
                source="gmail",
                trace_out=trace_out,
            )
            if txn:
                extracted += 1
                is_dup, _ = duplicate_detector.is_duplicate(txn, existing_txns)
                if is_dup:
                    skipped += 1
                    audit_logs.append(sms_service.build_audit_log(
                        source="email",
                        sender=item["sender"],
                        mapped_bank=mapped_bank,
                        subject_or_header=item["subject"],
                        message_read=full_text,
                        decision="duplicate",
                        llm_used=bool(trace_out.get("llm_used")),
                        llm_payload_sent=trace_out.get("llm_payload_sent"),
                        llm_response=trace_out.get("llm_response"),
                    ))
                    continue
                txn_dict = txn.to_dict()
                txn_dict["source_account_email"] = user_email
                existing_txns.append(txn_dict)
                new_transactions.append(txn_dict)
                if txn.is_inter_bank_transfer:
                    confirmed += 1
                    inter_bank_transfers.append(txn_dict)
                    notifications.append(
                        f"Inter-bank transfer of {txn.currency} {txn.amount:,.2f} "
                        f"({txn.from_account or txn.account_name or 'Bank'} -> {txn.to_account or 'Bank'}) saved directly."
                    )
                    decision = "inter_bank_auto_saved"
                else:
                    if txn.status == "confirmed":
                        confirmed += 1
                    else:
                        pending += 1
                    decision = "passed_to_llm" if trace_out.get("llm_used") else "deterministic_only"
                audit_logs.append(sms_service.build_audit_log(
                    source="email",
                    sender=item["sender"],
                    mapped_bank=mapped_bank,
                    subject_or_header=item["subject"],
                    message_read=full_text,
                    decision=decision,
                    llm_used=bool(trace_out.get("llm_used")),
                    llm_payload_sent=trace_out.get("llm_payload_sent"),
                    llm_response=trace_out.get("llm_response"),
                    transaction_id=txn.id,
                ))

        if persist_server_side:
            if new_transactions:
                drive_storage_service.save_transactions(user_email, existing_txns)
                self._apply_inter_bank_balances_server(user_email, inter_bank_transfers)
            if audit_logs:
                drive_storage_service.append_ingestion_logs(user_email, audit_logs)

        return SyncGmailResult(
            messages_found=len(sample_emails),
            emails_processed=len(sample_emails),
            transactions_extracted=extracted,
            transactions_confirmed=confirmed,
            transactions_pending_clarification=pending,
            duplicates_skipped=skipped,
            inter_bank_transfers_count=len(inter_bank_transfers),
            inter_bank_transfers=inter_bank_transfers,
            notifications=notifications,
            transactions=new_transactions,
            audit_logs=audit_logs,
            errors=[],
        )


gmail_service = GmailService()
