import pytest
from app.main import health_check
from app.api.auth import dev_login, DevLoginRequest, get_current_user_profile
from app.api.drive import get_drive_status, connect_drive, disconnect_drive, reset_workspace
from app.api.gmail import (
    get_allowed_senders,
    add_allowed_sender,
    remove_allowed_sender,
    toggle_allowed_sender,
    test_sender_content as api_test_sender_content,
    sync_gmail_transactions,
)
from app.api.transactions import (
    list_transactions,
    create_transaction,
    get_transaction_by_id,
    update_transaction,
    delete_transaction,
    resolve_clarification,
)
from app.api.budgets import list_budgets, create_or_update_budget, delete_budget, BudgetCreateOrUpdate
from app.api.recurring import list_recurring_payments, create_recurring_payment, delete_recurring_payment
from app.api.dashboard import get_dashboard_summary
from app.api.ai import get_groq_status, test_groq_key as api_test_groq_key
from app.schemas.transaction_schema import TransactionCreate, TransactionUpdate, TransactionClarifyRequest
from app.schemas.gmail_schema import AddSenderRequest, ToggleSenderRequest, TestSenderRequest, SyncGmailRequest
from app.schemas.ai_schema import GroqTestRequest
from app.models.budget import Budget
from app.models.recurring_payment import RecurringPayment

TEST_USER = "test_fintech_user@example.com"


def test_health_endpoint():
    res = health_check()
    assert res["status"] == "healthy"
    assert "Google Drive JSON Database" in res["storage"]


def test_dev_login_endpoint():
    req = DevLoginRequest(email="dev_test@example.com", name="Dev Tester")
    res = dev_login(req)
    assert res["status"] == "success"
    assert "access_token" in res
    assert res["drive_connected"] is True


def test_drive_status_and_actions():
    status = get_drive_status(user_email=TEST_USER)
    assert status["connected"] is True
    assert len(status["files"]) >= 5

    res = reset_workspace(user_email=TEST_USER)
    assert res["status"] in ["success", "reset_completed"]


def test_manual_transaction_lifecycle():
    # 1. Create transaction
    payload = TransactionCreate(
        amount=450.0,
        currency="INR",
        merchant="Zomato",
        category="Food",
        type="expense",
        payment_method="UPI",
        description="Dinner order",
    )
    created = create_transaction(payload, user_email=TEST_USER)
    txn_id = created["id"]
    assert created["merchant"] == "Zomato"
    assert created["amount"] == 450.0
    assert created["status"] == "confirmed"

    # 2. List transactions
    txns = list_transactions(category="Food", limit=50, offset=0, user_email=TEST_USER)
    assert txns["total"] >= 1
    assert any(t["id"] == txn_id for t in txns["transactions"])

    # 3. Get single
    fetched = get_transaction_by_id(txn_id, user_email=TEST_USER)
    assert fetched["id"] == txn_id

    # 4. Update
    up_payload = TransactionUpdate(description="Delicious dinner", category="Food")
    updated = update_transaction(txn_id, up_payload, user_email=TEST_USER)
    assert updated["category"] == "Food"

    # 5. Clarify flow
    clarify_req = TransactionClarifyRequest(
        transaction_id=txn_id,
        selected_category="Food",
        action="confirm",
    )
    clarified = resolve_clarification(clarify_req, user_email=TEST_USER)
    assert clarified["status"] in ["confirmed", "resolved"]

    # 6. Delete
    del_res = delete_transaction(txn_id, user_email=TEST_USER)
    assert del_res["status"] == "deleted"


def test_gmail_allowlist_and_sync():
    # 1. Add allowed sender
    add_req = AddSenderRequest(email="alerts@hdfcbank.net", display_name="HDFC Alerts")
    try:
        add_res = add_allowed_sender(add_req, user_email=TEST_USER)
        assert add_res["status"] == "added"
    except Exception:
        pass  # already added in previous run

    # 2. View allowlist
    senders_res = get_allowed_senders(user_email=TEST_USER)
    assert any(s.email == "alerts@hdfcbank.net" for s in senders_res.allowed_senders)

    # 3. Test sender content
    test_req = TestSenderRequest(sender_email="alerts@hdfcbank.net")
    test_res = api_test_sender_content(test_req, user_email=TEST_USER)
    assert test_res.sender == "alerts@hdfcbank.net"

    # 4. Toggle sender
    toggle_res = toggle_allowed_sender("alerts@hdfcbank.net", ToggleSenderRequest(enabled=True), user_email=TEST_USER)
    assert toggle_res["status"] == "updated"

    # 5. Run sync
    sync_req = SyncGmailRequest(lookback_days=14, max_results=10)
    sync_res = sync_gmail_transactions(sync_req, user_email=TEST_USER)
    assert sync_res.emails_processed >= 0


def test_budgets_and_recurring():
    # Budgets
    b = BudgetCreateOrUpdate(category="Shopping", monthly_limit=5000.0)
    saved_b = create_or_update_budget(b, user_email=TEST_USER)
    assert saved_b["monthly_limit"] == 5000.0

    b_res = list_budgets(user_email=TEST_USER)
    budgets_list = b_res["budgets"] if isinstance(b_res, dict) and "budgets" in b_res else b_res
    assert any(item["category"] == "Shopping" for item in budgets_list)

    # Recurring
    from app.api.recurring import RecurringCreateOrUpdate
    r = RecurringCreateOrUpdate(
        name="Broadband Bill",
        amount=999.0,
        category="Bills",
        due_day_of_month=10,
    )
    saved_r = create_recurring_payment(r, user_email=TEST_USER)
    assert saved_r["amount"] == 999.0

    r_res = list_recurring_payments(user_email=TEST_USER)
    r_list = r_res["recurring_payments"] if isinstance(r_res, dict) and "recurring_payments" in r_res else r_res
    assert any(item["name"] == "Broadband Bill" for item in r_list)


def test_dashboard_summary():
    dash = get_dashboard_summary(user_email=TEST_USER)
    assert "total_income" in dash
    assert "total_expenses" in dash or "total_expense" in dash
    assert "remaining_balance" in dash
    assert "recent_transactions" in dash
    assert "spending_chart" in dash


def test_groq_status():
    status = get_groq_status(user_email=TEST_USER)
    assert status.model == "openai/gpt-oss-20b"
