from app.services.sms_service import sms_service


def test_five_step_pending_and_missing_transaction_scenario():
    # Step 1: Confirmed bank balance is 20.
    # Step 2: Pending -1 (bal 19), not saved yet.
    # Step 3: Pending +1 (bal 20), not saved yet.
    existing = [
        {
            "id": "sms_2",
            "amount": 1.0,
            "type": "expense",
            "account_name": "HDFC Bank",
            "status": "pending_clarification",
            "account_balance_after": 19.0,
        },
        {
            "id": "sms_3",
            "amount": 1.0,
            "type": "income",
            "account_name": "HDFC Bank",
            "status": "pending_clarification",
            "account_balance_after": 20.0,
        },
    ]
    accounts = [{"name": "HDFC Bank", "balance": 20.0}]

    # Step 4 had no SMS (20 -> 19).
    # Step 5: SMS arrives for +1 income with Bal 20 (implied_before = 19).
    new_txns = [
        {
            "id": "sms_5",
            "amount": 1.0,
            "type": "income",
            "account_name": "HDFC Bank",
            "date": "2026-12-03",
            "status": "pending_clarification",
            "account_balance_after": 20.0,
        }
    ]

    result, replaced_ids, notifs = sms_service._reconcile_balance_gaps(
        new_transactions=new_txns,
        existing_txns=existing,
        user_bank_accounts=accounts,
        already_replaced_ids=[],
    )

    assert replaced_ids == []
    assert len(result) == 2
    gap_txn = result[0]
    assert gap_txn["is_balance_gap_placeholder"] is True
    assert gap_txn["type"] == "expense"
    assert gap_txn["amount"] == 1.0
    assert gap_txn["account_balance_after"] == 19.0
    assert result[1]["id"] == "sms_5"
    assert len(notifs) == 1
    assert "Missing" in notifs[0]


def test_late_arriving_sms_replaces_pending_gap_placeholder():
    existing = [
        {
            "id": "gap_abc123",
            "amount": 1.0,
            "type": "expense",
            "account_name": "HDFC Bank",
            "status": "pending_clarification",
            "is_balance_gap_placeholder": True,
            "account_balance_after": 19.0,
        }
    ]
    accounts = [{"name": "HDFC Bank", "balance": 20.0}]
    late_sms = [
        {
            "id": "sms_late_4",
            "source_message_id": "sms_404",
            "amount": 1.0,
            "type": "expense",
            "merchant": "Chai Shop",
            "account_name": "HDFC Bank",
            "date": "2026-12-03",
            "status": "pending_clarification",
            "account_balance_after": 19.0,
        }
    ]

    result, replaced_ids, notifs = sms_service._reconcile_balance_gaps(
        new_transactions=late_sms,
        existing_txns=existing,
        user_bank_accounts=accounts,
        already_replaced_ids=[],
    )

    assert replaced_ids == ["gap_abc123"]
    assert len(result) == 1
    assert result[0]["id"] == "sms_late_4"
    assert result[0]["merchant"] == "Chai Shop"
    assert notifs == []


def test_late_arriving_sms_preserves_confirmed_gap_category():
    existing = [
        {
            "id": "gap_confirmed_1",
            "amount": 1.0,
            "type": "expense",
            "category": "Snacks",
            "reason": "Tea",
            "account_name": "HDFC Bank",
            "status": "confirmed",
            "is_balance_gap_placeholder": True,
            "account_balance_after": 19.0,
        }
    ]
    accounts = [{"name": "HDFC Bank", "balance": 19.0}]
    late_sms = [
        {
            "id": "sms_late_4",
            "source_message_id": "sms_404",
            "amount": 1.0,
            "type": "expense",
            "merchant": "Chai Shop",
            "account_name": "HDFC Bank",
            "date": "2026-12-03",
            "status": "pending_clarification",
            "account_balance_after": 19.0,
        }
    ]

    result, replaced_ids, notifs = sms_service._reconcile_balance_gaps(
        new_transactions=late_sms,
        existing_txns=existing,
        user_bank_accounts=accounts,
        already_replaced_ids=[],
    )

    assert replaced_ids == ["gap_confirmed_1"]
    assert len(result) == 1
    assert result[0]["status"] == "confirmed"
    assert result[0]["category"] == "Snacks"
    assert result[0]["reason"] == "Tea"
    assert result[0]["needs_clarification"] is False
