import pytest

from app.schemas.ai_schema import AIExtractedTransaction
from app.schemas.sms_schema import RawSmsMessage, SmsIngestRequest
from app.services import agent_tools
from app.services.groq_service import groq_service
from app.services.sms_service import sms_service
from app.services.transaction_parser import is_transaction_message


@pytest.mark.parametrize("text", [
    "Rs.500.00 debited from A/c XX1234 on 05-12-26 to VPA abc@okhdfc. UPI Ref 123456789012. Avl Bal Rs.2000",
    "INR 1,200.00 credited to your a/c XX9988 on 05-Dec. Info: UPI/rahul",
    "You have received Rs.300 from Ramesh via UPI",
    "Spent Rs.99 on Netflix using card XX1111",
])
def test_real_transactions_pass_gate(text):
    assert is_transaction_message(text)


@pytest.mark.parametrize("text", [
    "Your OTP is 123456 for Rs 500 payment",
    "Get pre-approved loan up to Rs 5,00,000. Apply now!",
    "Your credit card bill of Rs 5,000 is due on 10-Dec. Pay now",
    "Rs 2000 will be debited from your a/c on 10th for EMI",
    "Your A/c balance is Rs 5000.",
    "Hi, how are you",
])
def test_non_transactions_blocked_by_gate(text):
    assert not is_transaction_message(text)


def test_ai_schema_accepts_null_payment_method():
    t = AIExtractedTransaction.model_validate_json(
        '{"is_financial_transaction": true, "amount": 10, "payment_method": null, '
        '"category": null, "currency": null, "type": null, "suggested_categories": null}'
    )
    assert t.payment_method == "UPI" and t.category == "" and t.currency == "INR" and t.suggested_categories == []


def test_promo_sms_never_reaches_llm(monkeypatch):
    called = []
    monkeypatch.setattr(
        "app.services.groq_service.groq_service.extract_transaction_with_trace",
        lambda *a, **k: called.append(1) or (None, None, None),
    )
    req = SmsIngestRequest(
        messages=[
            RawSmsMessage(id="sms_1", sender="AX-HDFCBK-S", body="Get pre-approved loan up to Rs 5,00,000. Apply now!"),
            RawSmsMessage(id="sms_2", sender="AX-HDFCBK-S", body="Dear customer, enjoy 50% off on all brands"),
        ],
        existing_transactions=[], user_bank_accounts=[], user_categories=[], pending_returns=[],
        groq_api_key="gsk_realish_key_123456789",
    )
    res = sms_service.ingest_sms_messages("t@example.com", req)
    assert called == []
    assert res.messages_skipped_non_transaction == 2 and res.transactions_extracted == 0


def test_identical_sms_with_balance_is_treated_as_repeat():
    body = "Rs.500.00 debited from A/c XX1234 to VPA abc@okhdfc. Avl Bal Rs.2000.00"

    def run(existing, mid):
        return sms_service.ingest_sms_messages("t@example.com", SmsIngestRequest(
            messages=[RawSmsMessage(id=mid, sender="AX-HDFCBK-S", body=body)],
            existing_transactions=existing, user_bank_accounts=[], user_categories=[], pending_returns=[],
            sms_sender_map={"HDFCBK": "HDFC Bank"},
        ))

    first = run([], "sms_a")
    assert first.transactions_extracted == 1
    second = run(first.transactions, "sms_b")
    assert second.transactions_extracted == 0 and second.duplicates_skipped == 1


DATA = {
    "transactions": [
        {"id": "1", "amount": 200, "type": "expense", "merchant": "Zomato", "category": "Food", "date": "2026-11-03", "status": "confirmed"},
        {"id": "2", "amount": 300, "type": "expense", "merchant": "Swiggy", "category": "Food", "date": "2026-11-20", "status": "confirmed"},
        {"id": "3", "amount": 5000, "type": "income", "merchant": "Acme", "category": "Salary", "date": "2026-11-30", "status": "confirmed"},
        {"id": "4", "amount": 99, "type": "expense", "merchant": "Netflix", "category": "", "date": "2026-12-01", "status": "pending_clarification"},
        {"id": "5", "amount": 1, "type": "expense", "merchant": "x", "date": "2026-12-02", "status": "rejected"},
    ],
    "bank_accounts": [{"name": "HDFC", "balance": 1000}, {"name": "SBI", "balance": 500}],
    "categories": ["Food", "Salary"],
}


def test_agent_tools_search_and_summarize():
    res = agent_tools.run_tool_calls(agent_tools.MONEY_TOOLS, [
        {"tool": "search_transactions", "args": {"category": "food", "date_from": "2026-11-01", "date_to": "2026-11-30"}},
        {"tool": "summarize_transactions", "args": {"group_by": "category", "type": "expense"}},
        {"tool": "get_balances", "args": {}},
        {"tool": "drop_database", "args": {}},
    ], DATA)
    s = res["search_transactions#1"]
    assert s["total_matches"] == 2 and s["total_expense"] == 500
    groups = {g["group"]: g for g in res["summarize_transactions#2"]["groups"]}
    assert groups["Food"]["expense"] == 500 and "Uncategorized" in groups
    assert res["get_balances#3"]["total_balance"] == 1500
    assert "error" in res["drop_database#4"]  # unknown tools are rejected, not executed


def test_chat_router_failure_falls_back(monkeypatch):
    class Boom:
        class chat:
            class completions:
                @staticmethod
                def create(**k):
                    raise RuntimeError("rate limited")

    monkeypatch.setattr("app.services.groq_service.Groq", lambda api_key: Boom)
    ctx = {"categories": ["Food"], "bank_accounts": [{"name": "HDFC", "balance": 10}], "_data": DATA}
    res = groq_service.chat_with_assistant("list categories", [], ctx, api_key="gsk_realish_key_123456789")
    assert "Food" in res.reply  # deterministic fallback still answers
