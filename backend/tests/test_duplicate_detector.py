import pytest
from app.services.duplicate_detector import duplicate_detector


def test_detect_duplicate_by_message_id():
    existing = [
        {
            "id": "txn_1",
            "source_message_id": "msg_abc_123",
            "amount": 500.0,
            "merchant": "Swiggy",
            "date": "2026-11-28",
            "type": "expense",
        }
    ]
    candidate = {
        "source_message_id": "msg_abc_123",
        "amount": 500.0,
        "merchant": "Swiggy",
        "date": "2026-11-28",
    }
    is_dup, reason = duplicate_detector.is_duplicate(candidate, existing)
    assert is_dup is True
    assert "Message ID" in reason


def test_detect_duplicate_by_ref_id():
    existing = [
        {
            "id": "txn_1",
            "source_message_id": "msg_111",
            "transaction_ref_id": "UTR88776655",
            "amount": 750.0,
            "merchant": "Flipkart",
            "date": "2026-11-28",
            "type": "expense",
        }
    ]
    candidate = {
        "source_message_id": "msg_222",  # Different message ID
        "transaction_ref_id": "UTR88776655",  # Same bank UTR
        "amount": 750.0,
        "merchant": "Flipkart",
        "date": "2026-11-28",
    }
    is_dup, reason = duplicate_detector.is_duplicate(candidate, existing)
    assert is_dup is True
    assert "Bank Reference ID" in reason


def test_not_duplicate():
    existing = [
        {
            "id": "txn_1",
            "source_message_id": "msg_111",
            "transaction_ref_id": "UTR88776655",
            "amount": 750.0,
            "merchant": "Flipkart",
            "date": "2026-11-28",
            "type": "expense",
        }
    ]
    candidate = {
        "source_message_id": "msg_999",
        "transaction_ref_id": "UTR12345678",
        "amount": 120.0,
        "merchant": "Chai Point",
        "date": "2026-11-28",
    }
    is_dup, reason = duplicate_detector.is_duplicate(candidate, existing)
    assert is_dup is False
    assert reason is None


def test_two_same_amount_sms_same_day_are_not_duplicates():
    existing = [
        {
            "id": "txn_1",
            "source_message_id": "sms_101",
            "transaction_ref_id": "UTR111",
            "amount": 1.0,
            "merchant": "UPI",
            "date": "2026-12-03",
            "type": "expense",
        }
    ]
    # Different UTR
    cand_diff_utr = {
        "source_message_id": "sms_102",
        "transaction_ref_id": "UTR222",
        "amount": 1.0,
        "merchant": "UPI",
        "date": "2026-12-03",
        "type": "expense",
    }
    assert duplicate_detector.is_duplicate(cand_diff_utr, existing) == (False, None)

    # Even without UTR, two distinct SMS messages are separate transactions
    cand_no_utr = {
        "source_message_id": "sms_103",
        "amount": 1.0,
        "merchant": "UPI",
        "date": "2026-12-03",
        "type": "expense",
    }
    assert duplicate_detector.is_duplicate(cand_no_utr, existing) == (False, None)


def test_cross_channel_email_and_sms_fuzzy_duplicate_still_detected():
    existing = [
        {
            "id": "txn_1",
            "source_message_id": "sms_101",
            "amount": 250.0,
            "merchant": "Swiggy",
            "date": "2026-12-03",
            "type": "expense",
        }
    ]
    email_cand = {
        "source_message_id": "gmail_msg_555",
        "amount": 250.0,
        "merchant": "Swiggy",
        "date": "2026-12-03",
        "type": "expense",
    }
    is_dup, reason = duplicate_detector.is_duplicate(email_cand, existing)
    assert is_dup is True
    assert "Fuzzy duplicate" in reason
