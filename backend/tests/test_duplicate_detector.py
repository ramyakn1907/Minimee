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
