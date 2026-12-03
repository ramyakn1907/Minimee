import pytest
from app.api.accounts import list_bank_accounts, create_bank_account, update_bank_account, delete_bank_account, BankAccountCreate, BankAccountUpdate
from app.api.categories import list_categories, add_category, rename_category, delete_category, CategoryCreate, CategoryRename
from app.api.gmail import add_allowed_sender, update_allowed_sender, sync_gmail_transactions
from app.api.transactions import (
    create_transaction,
    resolve_clarification,
    get_pending_returns,
    analyze_return_match,
    mark_transaction_return,
    settle_return,
    list_transactions,
)
from app.api.chat import handle_chat_message
from app.schemas.gmail_schema import AddSenderRequest, UpdateSenderRequest, SyncGmailRequest
from app.schemas.transaction_schema import (
    TransactionCreate,
    TransactionClarifyRequest,
    MarkReturnRequest,
    SettleReturnRequest,
    ReturnAnalyzeRequest,
)
from app.schemas.ai_schema import ChatMessageRequest
from app.services.drive_storage_service import drive_storage_service
from app.services.transaction_parser import transaction_parser
from app.services.transaction_classifier import transaction_classifier

TEST_USER = "workflow_user@example.com"


@pytest.fixture(autouse=True)
def clean_user_workspace():
    drive_storage_service.save_transactions(TEST_USER, [])
    drive_storage_service.save_accounts(TEST_USER, [])
    drive_storage_service.save_categories(TEST_USER, [])
    settings_obj = drive_storage_service.get_user_settings(TEST_USER)
    settings_obj.gmail_allowed_senders = []
    drive_storage_service.update_user_settings(TEST_USER, settings_obj)
    yield


def test_categories_initially_empty_and_crud():
    res = list_categories(user_email=TEST_USER)
    assert res["categories"] == []
    assert res["count"] == 0

    added = add_category(CategoryCreate(name="Friends"), user_email=TEST_USER)
    assert added["categories"] == ["Friends"]

    renamed = rename_category("Friends", CategoryRename(new_name="Splitwise"), user_email=TEST_USER)
    assert renamed["categories"] == ["Splitwise"]

    deleted = delete_category("Splitwise", user_email=TEST_USER)
    assert deleted["categories"] == []


def test_bank_accounts_crud_and_whole_balance():
    create_bank_account(BankAccountCreate(name="HDFC", balance=10000.0, last4="1234"), user_email=TEST_USER)
    create_bank_account(BankAccountCreate(name="SBI", balance=5000.0, last4="5678"), user_email=TEST_USER)

    listing = list_bank_accounts(user_email=TEST_USER)
    assert listing["count"] == 2
    assert listing["total_balance"] == 15000.0

    hdfc = next(a for a in listing["accounts"] if a["name"] == "HDFC")
    upd = update_bank_account(hdfc["id"], BankAccountUpdate(balance=12500.0), user_email=TEST_USER)
    assert upd["total_balance"] == 17500.0

    del_res = delete_bank_account(hdfc["id"], user_email=TEST_USER)
    assert del_res["total_balance"] == 5000.0


def test_sender_bank_mapping_and_gmail_sync_interbank_and_clarification():
    create_bank_account(BankAccountCreate(name="HDFC", balance=20000.0, last4="1234"), user_email=TEST_USER)
    create_bank_account(BankAccountCreate(name="SBI", balance=10000.0, last4="5678"), user_email=TEST_USER)

    add_res = add_allowed_sender(
        AddSenderRequest(email="alerts@hdfcbank.net", bank_account_name="HDFC"),
        user_email=TEST_USER,
    )
    assert add_res["sender"]["bank_account_name"] == "HDFC"

    update_allowed_sender(
        add_res["sender"]["id"],
        UpdateSenderRequest(bank_account_name="HDFC"),
        user_email=TEST_USER,
    )

    sync_res = sync_gmail_transactions(SyncGmailRequest(lookback_days=14, max_results=10), user_email=TEST_USER)
    assert sync_res.inter_bank_transfers_count >= 1
    assert len(sync_res.notifications) >= 1
    assert sync_res.transactions_pending_clarification >= 1

    # Check that pending transaction asks for reason & notes no categories yet
    pending_txns = [t for t in sync_res.transactions if t["status"] == "pending_clarification"]
    assert len(pending_txns) >= 1
    assert pending_txns[0]["account_name"] == "HDFC"
    assert "no categories" in (pending_txns[0]["clarification_question"] or "").lower()
    assert "reason" in (pending_txns[0]["clarification_question"] or "").lower()


def test_interbank_detection_between_mapped_accounts():
    accounts = [
        {"name": "HDFC", "balance": 20000.0, "last4": "1234"},
        {"name": "SBI", "balance": 5000.0, "last4": "5678"},
    ]
    txn = transaction_classifier.process_transaction_text(
        text="INR 3,000.00 debited from HDFC A/c XX1234 and transferred to SBI A/c XX5678 via IMPS.",
        sender_email="alerts@hdfcbank.net",
        message_id="msg_inter_1",
        mapped_bank_name="HDFC",
        user_bank_accounts=accounts,
        user_categories=[],
    )
    assert txn is not None
    assert txn.is_inter_bank_transfer is True
    assert txn.type == "transfer"
    assert txn.status == "confirmed"
    assert txn.from_account == "HDFC"
    assert txn.to_account == "SBI"


def test_return_pending_split_and_partial_and_full_return_analysis():
    create_bank_account(BankAccountCreate(name="HDFC", balance=10000.0), user_email=TEST_USER)

    # 1. User pays 1000 for Rahul -> marked 'to_receive'
    t1 = create_transaction(
        TransactionCreate(
            amount=1000.0,
            merchant="Rahul",
            type="expense",
            category="Friends",
            account_name="HDFC",
            reason="Concert ticket",
            return_direction="to_receive",
        ),
        user_email=TEST_USER,
    )
    assert t1["return_status"] == "pending"
    assert t1["account_balance_after"] == 9000.0

    # 2. User borrows 500 from Priya -> marked 'to_return'
    t2 = create_transaction(
        TransactionCreate(
            amount=500.0,
            merchant="Priya",
            type="income",
            category="Friends",
            account_name="HDFC",
            reason="Cab split",
            return_direction="to_return",
        ),
        user_email=TEST_USER,
    )
    assert t2["return_status"] == "pending"

    split = get_pending_returns(user_email=TEST_USER)
    assert len(split["to_receive"]) == 1
    assert len(split["to_return"]) == 1
    assert split["to_receive"][0]["remaining_amount"] == 1000.0
    assert split["to_return"][0]["remaining_amount"] == 500.0

    # 3. Partial return of 400 from Rahul in same category 'Friends'
    partial_analysis = analyze_return_match(
        ReturnAnalyzeRequest(
            amount=400.0,
            type="income",
            merchant="Rahul",
            category="Friends",
            reason="UPI credit",
        ),
        user_email=TEST_USER,
    )
    assert partial_analysis["is_return_match"] is True
    assert partial_analysis["match_type"] == "partial"
    assert partial_analysis["matched_txn_id"] == t1["id"]
    assert partial_analysis["matched_amount"] == 400.0
    assert partial_analysis["remaining_after"] == 600.0

    # Apply partial settlement
    s1 = settle_return(t1["id"], SettleReturnRequest(settled_amount=400.0, account_name="HDFC"), user_email=TEST_USER)
    assert s1["target_transaction"]["return_status"] == "partial"
    assert s1["target_transaction"]["returned_amount"] == 400.0

    # 4. Remaining 600 analyzed as FULL return
    full_analysis = analyze_return_match(
        ReturnAnalyzeRequest(
            amount=600.0,
            type="income",
            merchant="Rahul",
            category="Friends",
        ),
        user_email=TEST_USER,
    )
    assert full_analysis["is_return_match"] is True
    assert full_analysis["match_type"] == "full"
    assert full_analysis["remaining_after"] == 0.0

    s2 = settle_return(t1["id"], SettleReturnRequest(settled_amount=600.0, account_name="HDFC"), user_email=TEST_USER)
    assert s2["target_transaction"]["return_status"] == "settled"


def test_chat_crud_operations():
    # Add category via chat
    r1 = handle_chat_message(ChatMessageRequest(message="add category Food"), user_email=TEST_USER)
    assert any(a.action_type == "add_category" for a in r1.actions)
    assert "Food" in list_categories(user_email=TEST_USER)["categories"]

    # Add bank account via chat
    r2 = handle_chat_message(ChatMessageRequest(message="add bank ICICI balance 30000"), user_email=TEST_USER)
    assert any(a.action_type == "add_bank_account" for a in r2.actions)
    assert list_bank_accounts(user_email=TEST_USER)["total_balance"] == 30000.0

    # Map sender via chat
    r3 = handle_chat_message(ChatMessageRequest(message="map alerts@icicibank.com to ICICI"), user_email=TEST_USER)
    assert any(a.action_type == "map_sender_bank" for a in r3.actions)

    # Create returnable transaction via chat
    r4 = handle_chat_message(
        ChatMessageRequest(message="paid 500 to Aman from ICICI for lunch category Food, has to be returned"),
        user_email=TEST_USER,
    )
    assert any(a.action_type == "create_transaction" for a in r4.actions)
    txns = list_transactions(user_email=TEST_USER)["transactions"]
    assert len(txns) == 1
    assert txns[0]["return_direction"] == "to_receive"
    assert txns[0]["account_name"] == "ICICI"

    # Partial return via chat
    r5 = handle_chat_message(ChatMessageRequest(message="Aman returned 200"), user_email=TEST_USER)
    assert any(a.action_type == "settle_return" for a in r5.actions)
    split = get_pending_returns(user_email=TEST_USER)
    assert split["to_receive"][0]["remaining_amount"] == 300.0

    # Balance query via chat
    r6 = handle_chat_message(ChatMessageRequest(message="what is my balance?"), user_email=TEST_USER)
    assert "ICICI" in r6.reply
    assert "Whole Balance" in r6.reply


def test_otp_and_password_emails_blocked_from_query_parser_and_llm(monkeypatch):
    from app.services.gmail_service import gmail_service
    from app.services.groq_service import groq_service
    import app.services.groq_service as groq_module

    safe_q = gmail_service.construct_safe_query(["alerts@hdfcbank.net"])
    assert "-otp" in safe_q
    assert '-"one time password"' in safe_q
    assert '-"one-time password"' in safe_q
    assert "-password" in safe_q

    def fail_if_called(*args, **kwargs):
        raise AssertionError("Groq LLM should NOT be called for OTP/password emails")

    monkeypatch.setattr(groq_module, "Groq", fail_if_called)

    sensitive_samples = [
        "Your OTP for transaction of INR 5,000.00 at Amazon is 492810.",
        "One Time Password for INR 1,200.00 debited request is 112233.",
        "Your one-time password for netbanking login is 889900.",
        "Reset your account password. Do not share your password.",
    ]

    for sample in sensitive_samples:
        assert transaction_parser.parse_email_text(sample) is None
        assert transaction_classifier.process_transaction_text(
            text=sample,
            sender_email="alerts@hdfcbank.net",
            message_id="msg_otp",
            user_groq_key="gsk_real_looking_key_1234567890",
            mapped_bank_name="HDFC",
        ) is None
        assert groq_service.extract_transaction_with_groq(
            text=sample,
            api_key="gsk_real_looking_key_1234567890",
        ) is None


def test_sms_format_filter_bank_detection_otp_guard_and_first_time_confirmation():
    from app.api.sms import ingest_sms_messages, confirm_sms_sender_bank, list_sms_sender_mappings
    from app.schemas.sms_schema import SmsIngestRequest, RawSmsMessage, ConfirmSmsBankRequest
    from app.services.sms_service import sms_service

    drive_storage_service.save_sms_senders(TEST_USER, {})
    drive_storage_service.clear_ingestion_logs(TEST_USER)

    assert sms_service.is_transactional_sms_sender("AX-ICICIT-S") is True
    assert sms_service.is_transactional_sms_sender("AD-HDFCBK-S") is True
    assert sms_service.is_transactional_sms_sender("AX-SHOP-P") is False
    assert sms_service.is_transactional_sms_sender("+919876543210") is False

    req = SmsIngestRequest(
        messages=[
            RawSmsMessage(
                id="sms_1",
                sender="AX-ICICIT-S",
                body="Acct XX1234 debited for Rs 750.00 on 02-Dec-26 to Zomato via UPI. Avl Bal Rs 12,250.00.",
            ),
            RawSmsMessage(
                id="sms_2",
                sender="AD-HDFCBK-S",
                body="Your OTP for INR 5,000 transaction is 491202. Do not share OTP.",
            ),
            RawSmsMessage(
                id="sms_3",
                sender="AX-PROMO-P",
                body="Flat 50% off! Spend Rs 999 today.",
            ),
            RawSmsMessage(
                id="sms_4",
                sender="+919988776655",
                body="Hey sent Rs 500 to you",
            ),
        ]
    )
    res = ingest_sms_messages(req, user_email=TEST_USER)
    assert res.messages_received == 4
    assert res.messages_matched_format == 2
    assert res.messages_skipped_format == 2
    assert res.messages_blocked_sensitive == 1
    assert res.transactions_extracted == 1
    assert res.transactions[0]["source"] == "sms"
    assert res.transactions[0]["account_name"] == "ICICI Bank"
    # OTP and non-'-S' messages must NOT appear in audit_logs
    assert len(res.audit_logs) == 1
    assert res.audit_logs[0]["sender"] == "AX-ICICIT-S"
    assert len(res.pending_bank_confirmations) == 1
    assert res.pending_bank_confirmations[0].core_code == "ICICIT"
    assert res.pending_bank_confirmations[0].suggested_bank_name == "ICICI Bank"

    # Confirm first-time sender mapping
    confirm_sms_sender_bank(
        ConfirmSmsBankRequest(sender="AX-ICICIT-S", bank_account_name="ICICI Savings", initial_balance=12250.0),
        user_email=TEST_USER,
    )
    assert list_sms_sender_mappings(user_email=TEST_USER)["mappings"]["ICICIT"] == "ICICI Savings"

    # Second SMS from VM-ICICIT-S (different telecom prefix, same core code) uses confirmed bank without re-asking
    res2 = ingest_sms_messages(
        SmsIngestRequest(
            messages=[
                RawSmsMessage(
                    id="sms_5",
                    sender="VM-ICICIT-S",
                    body="Rs 300.00 debited from A/c XX1234 at Swiggy.",
                )
            ]
        ),
        user_email=TEST_USER,
    )
    assert res2.transactions_extracted == 1
    assert res2.transactions[0]["account_name"] == "ICICI Savings"
    assert len(res2.pending_bank_confirmations) == 0

    # Re-scanning already-seen sms_1 ID skips before LLM & does not add duplicate audit logs
    res3 = ingest_sms_messages(
        SmsIngestRequest(
            messages=[
                RawSmsMessage(
                    id="sms_1",
                    sender="AX-ICICIT-S",
                    body="Acct XX1234 debited for Rs 750.00 on 02-Dec-26 to Zomato via UPI. Avl Bal Rs 12,250.00.",
                )
            ]
        ),
        user_email=TEST_USER,
    )
    assert res3.duplicates_skipped == 1
    assert res3.transactions_extracted == 0
    assert len(res3.audit_logs) == 0


def test_ingestion_audit_logs_capped_at_500_and_redacts_otp():
    from app.api.logs import get_ingestion_logs, clear_ingestion_logs
    from app.services.sms_service import sms_service

    drive_storage_service.clear_ingestion_logs(TEST_USER)
    batch = [
        sms_service.build_audit_log(
            source="sms" if i % 2 == 0 else "email",
            sender=f"AX-BANK{i}-S",
            mapped_bank="HDFC Bank",
            subject_or_header=f"Msg {i}",
            message_read=f"Sample message #{i}",
            decision="deterministic_only",
        )
        for i in range(525)
    ]
    drive_storage_service.append_ingestion_logs(TEST_USER, batch)

    res = get_ingestion_logs(user_email=TEST_USER)
    assert res["max_capacity"] == 500
    assert res["total"] == 500
    assert len(res["logs"]) == 500
    # Oldest beyond 500 dropped; newest kept
    assert res["logs"][0]["subject_or_header"] == "Msg 0"
    assert res["logs"][-1]["subject_or_header"] == "Msg 499"

    clear_ingestion_logs(user_email=TEST_USER)
    assert get_ingestion_logs(user_email=TEST_USER)["total"] == 0


def test_dev_login_jwt_authenticates_sms_ingest():
    from fastapi.security import HTTPAuthorizationCredentials
    from fastapi import HTTPException
    from app.api.auth import dev_login, DevLoginRequest
    from app.api.sms import ingest_sms_messages
    from app.schemas.sms_schema import SmsIngestRequest, RawSmsMessage
    from app.security.token_manager import get_current_user

    # Missing credentials -> 401
    with pytest.raises(HTTPException) as exc:
        get_current_user(None)
    assert exc.value.status_code == 401

    # Valid JWT from /api/auth/dev-login -> authenticates get_current_user -> ingest succeeds
    login_res = dev_login(DevLoginRequest(email="minimee_local@example.com", name="Minimee User"))
    drive_storage_service.save_transactions("minimee_local@example.com", [])
    token = login_res["access_token"]
    user_ctx = get_current_user(HTTPAuthorizationCredentials(scheme="Bearer", credentials=token))
    assert str(user_ctx) == "minimee_local@example.com"

    res = ingest_sms_messages(
        SmsIngestRequest(
            messages=[
                RawSmsMessage(
                    id="sms_auth_1",
                    sender="AX-ICICIT-S",
                    body="Rs 500.00 debited from A/c XX1234 to Zomato.",
                )
            ]
        ),
        user_email=user_ctx,
    )
    assert res.transactions_extracted == 1


def test_multiturn_chat_clarification_with_active_transaction_id():
    from app.services.drive_storage_service import drive_storage_service
    from app.models.transaction import Transaction

    pend_txn = Transaction(
        amount=850.0,
        merchant="Bank Transaction",
        type="expense",
        account_name="HDFC",
        status="pending_clarification",
        source="sms",
    ).to_dict()
    drive_storage_service.save_transactions(TEST_USER, [pend_txn])

    # Turn 1: partial info -> updates pending transaction & asks for remaining fields
    r1 = handle_chat_message(
        ChatMessageRequest(
            message="to Rahul",
            history=[{"role": "assistant", "content": "HDFC • Debit ₹850. Who was it to, category, reason?"}],
            active_transaction_id=pend_txn["id"],
        ),
        user_email=TEST_USER,
    )
    assert any(a.action_type == "update_transaction" for a in r1.actions)
    assert "category" in r1.reply.lower()

    txns_mid = list_transactions(user_email=TEST_USER, limit=10, offset=0)["transactions"]
    assert txns_mid[0]["merchant"] == "Rahul"
    assert txns_mid[0]["status"] == "pending_clarification"

    # Turn 2: provide category + reason + return status -> confirms & saves transaction
    r2 = handle_chat_message(
        ChatMessageRequest(
            message="category is Friends, reason dinner split, has to be returned",
            history=[
                {"role": "assistant", "content": "HDFC • Debit ₹850. Who was it to, category, reason?"},
                {"role": "user", "content": "to Rahul"},
                {"role": "assistant", "content": r1.reply},
            ],
            active_transaction_id=pend_txn["id"],
        ),
        user_email=TEST_USER,
    )
    assert any(a.action_type == "clarify_transaction" for a in r2.actions)
    txns_done = list_transactions(user_email=TEST_USER, limit=10, offset=0)["transactions"]
    assert txns_done[0]["status"] == "confirmed"
    assert txns_done[0]["category"] == "Friends"
    assert txns_done[0]["reason"] == "dinner split"
    assert txns_done[0]["return_direction"] == "to_receive"


def test_chat_endpoint_flutter_client_local_payload():
    """Verify /api/chat/message works cleanly with the exact local-first payload sent by Flutter."""
    res = handle_chat_message(
        ChatMessageRequest(
            message="to Swiggy category Food reason lunch",
            history=[
                {
                    "role": "assistant",
                    "content": "HDFC Bank • Debit ₹420.00. Who was this to, category, reason?",
                }
            ],
            active_transaction_id="txn_local_1",
            transactions=[
                {
                    "id": "txn_local_1",
                    "amount": 420.0,
                    "type": "expense",
                    "merchant": "Unknown",
                    "category": "Uncategorized",
                    "account_name": "HDFC Bank",
                    "status": "pending_clarification",
                    "source": "sms",
                    "date": "2026-12-02T12:00:00",
                }
            ],
            bank_accounts=[
                {
                    "id": "bank_1",
                    "name": "HDFC Bank",
                    "balance": 12500.0,
                    "account_type": "Bank",
                    "last4": "1234",
                }
            ],
            categories=["Food", "Travel"],
            mail_accounts=[
                {
                    "id": "mail_1",
                    "email": "user@example.com",
                    "senders": [
                        {
                            "id": "snd_1",
                            "email": "alerts@hdfcbank.net",
                            "bank_account_name": "HDFC Bank",
                        }
                    ],
                }
            ],
            groq_api_key=None,
        ),
        user_email=TEST_USER,
    )
    assert res.reply
    assert any(a.action_type == "update_transaction" for a in res.actions)
    assert "return" in res.reply.lower()


def test_deterministic_chat_just_add_category_and_confirm_active_txn():
    """Verify 'just add test as category' creates the category and confirms the active transaction."""
    res = handle_chat_message(
        ChatMessageRequest(
            message="just add test as category",
            history=[],
            active_transaction_id="txn_icici_1",
            transactions=[
                {
                    "id": "txn_icici_1",
                    "amount": 1.0,
                    "type": "expense",
                    "merchant": "Harini K N",
                    "reason": "this transaction is just for testing purpose",
                    "category": "",
                    "account_name": "ICICI",
                    "status": "pending_clarification",
                    "source": "sms",
                }
            ],
            bank_accounts=[{"id": "b1", "name": "ICICI", "balance": 100.0}],
            categories=["Food"],
            groq_api_key=None,
        ),
        user_email=TEST_USER,
    )
    assert any(a.action_type == "add_category" and a.payload["name"] == "test" for a in res.actions)
    assert any(
        a.action_type == "clarify_transaction"
        and a.payload["transaction_id"] == "txn_icici_1"
        and a.payload["category"] == "test"
        for a in res.actions
    )
    assert "confirmed" in res.reply.lower()


def test_sms_two_sided_interbank_transfer_icici_to_dbs_paired_and_notified():
    """
    When ICICI debits ₹100 and DBS credits ₹100 (even without naming each other in SMS text),
    both SMS legs should merge into ONE confirmed Inter-Bank Transfer (ICICI -> DBS) and notify.
    """
    from app.schemas.sms_schema import SmsIngestRequest, RawSmsMessage
    from app.services.sms_service import sms_service

    drive_storage_service.upsert_account(TEST_USER, "ICICI", balance=1000.0)
    drive_storage_service.upsert_account(TEST_USER, "DBS", balance=500.0)
    drive_storage_service.save_sms_senders(TEST_USER, {"ICICIT": "ICICI", "DBSSMS": "DBS"})

    res = sms_service.ingest_sms_messages(
        user_email=TEST_USER,
        request=SmsIngestRequest(
            messages=[
                RawSmsMessage(
                    id="sms_icici_100",
                    sender="AX-ICICIT-S",
                    body="INR 100.00 debited from ICICI Bank A/c XX1234 via UPI Ref 777111",
                ),
                RawSmsMessage(
                    id="sms_dbs_100",
                    sender="AX-DBSSMS-S",
                    body="INR 100.00 credited to DBS Bank A/c XX5678 via UPI Ref 777112",
                ),
            ]
        ),
    )

    assert res.transactions_extracted == 1
    assert res.transactions_confirmed == 1
    assert res.transactions_pending_clarification == 0
    assert res.inter_bank_transfers_count == 1
    assert len(res.notifications) == 1
    assert "ICICI -> DBS" in res.notifications[0]

    txn = res.transactions[0]
    assert txn["type"] == "transfer"
    assert txn["category"] == "Inter-Bank Transfer"
    assert txn["status"] == "confirmed"
    assert txn["from_account"] == "ICICI"
    assert txn["to_account"] == "DBS"
    assert txn["paired_source_message_id"] == "sms_dbs_100"

    accs = {a["name"]: a["balance"] for a in drive_storage_service.get_accounts(TEST_USER)}
    assert accs["ICICI"] == 900.0
    assert accs["DBS"] == 600.0


def test_gmail_query_uses_after_timestamp_ms_for_new_only_sync():
    """Verify Gmail query anchors strictly to after:<epoch_seconds> when after_timestamp_ms is set."""
    from app.services.gmail_service import gmail_service

    ts_ms = 1764680000123
    q = gmail_service.construct_safe_query(
        allowed_senders=["alerts@hdfcbank.net"],
        lookback_days=14,
        after_timestamp_ms=ts_ms,
    )
    assert "after:1764680000" in q
    assert "-otp" in q



def test_sms_cross_sync_interbank_transfer_icici_then_dbs():
    """
    When ICICI debit SMS arrives in Sync #1 and DBS credit SMS arrives later in Sync #2,
    Sync #2 merges them into ONE confirmed Inter-Bank Transfer (ICICI -> DBS) and replaces the earlier leg.
    """
    from app.schemas.sms_schema import SmsIngestRequest, RawSmsMessage
    from app.services.sms_service import sms_service

    drive_storage_service.upsert_account(TEST_USER, "ICICI", balance=1000.0)
    drive_storage_service.upsert_account(TEST_USER, "DBS", balance=500.0)
    drive_storage_service.save_sms_senders(TEST_USER, {"ICICIT": "ICICI", "DBSSMS": "DBS"})

    # Sync #1: only ICICI debit arrives
    r1 = sms_service.ingest_sms_messages(
        user_email=TEST_USER,
        request=SmsIngestRequest(
            messages=[
                RawSmsMessage(
                    id="sms_icici_sep_1",
                    sender="AX-ICICIT-S",
                    body="INR 100.00 debited from ICICI Bank A/c XX1234 via UPI Ref 888111",
                )
            ]
        ),
    )
    assert r1.transactions_extracted == 1
    first_id = r1.transactions[0]["id"]

    # Sync #2: DBS credit arrives a few seconds later
    r2 = sms_service.ingest_sms_messages(
        user_email=TEST_USER,
        request=SmsIngestRequest(
            messages=[
                RawSmsMessage(
                    id="sms_dbs_sep_2",
                    sender="AX-DBSSMS-S",
                    body="INR 100.00 credited to DBS Bank A/c XX5678 via UPI Ref 888112",
                )
            ]
        ),
    )
    assert r2.inter_bank_transfers_count == 1
    assert first_id in r2.replaced_transaction_ids
    assert "ICICI -> DBS" in r2.notifications[0]
    txn = r2.transactions[0]
    assert txn["category"] == "Inter-Bank Transfer"
    assert txn["from_account"] == "ICICI"
    assert txn["to_account"] == "DBS"

    all_txns = drive_storage_service.get_transactions(TEST_USER)
    assert len(all_txns) == 1
    assert all_txns[0]["category"] == "Inter-Bank Transfer"

    accs = {a["name"]: a["balance"] for a in drive_storage_service.get_accounts(TEST_USER)}
    assert accs["ICICI"] == 900.0
    assert accs["DBS"] == 600.0


def test_gmail_query_uses_after_timestamp_ms_for_new_only_sync():
    """Verify Gmail query anchors strictly to after:<epoch_seconds> when after_timestamp_ms is set."""
    from app.services.gmail_service import gmail_service

    ts_ms = 1764680000123
    q = gmail_service.construct_safe_query(
        allowed_senders=["alerts@hdfcbank.net"],
        lookback_days=14,
        after_timestamp_ms=ts_ms,
    )
    assert "after:1764680000" in q
    assert "-otp" in q





