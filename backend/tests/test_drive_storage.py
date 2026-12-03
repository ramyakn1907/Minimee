import pytest
from app.services.drive_storage_service import drive_storage_service
from app.models.transaction import Transaction
from app.models.budget import Budget
from app.models.recurring_payment import RecurringPayment


def test_drive_storage_crud():
    user = "crud_test_user@example.com"
    init_res = drive_storage_service.initialize_user_storage(user)
    assert init_res["status"] == "success"

    # Add transaction
    txn = Transaction(
        amount=650.0,
        merchant="Starbucks",
        category="Food",
        type="expense",
        payment_method="UPI",
        status="confirmed",
    )
    saved = drive_storage_service.add_transaction(user, txn)
    assert saved.id is not None
    assert saved.merchant == "Starbucks"

    # Read transactions
    all_txns = drive_storage_service.get_all_transactions(user)
    assert len(all_txns) >= 1
    assert any(t["id"] == saved.id for t in all_txns)

    # Update transaction
    updated = drive_storage_service.update_transaction(user, saved.id, {"category": "Entertainment"})
    assert updated is not None
    assert updated["category"] == "Entertainment"

    # Delete transaction
    deleted = drive_storage_service.delete_transaction(user, saved.id)
    assert deleted is True

    remaining = drive_storage_service.get_all_transactions(user)
    assert not any(t["id"] == saved.id for t in remaining)


def test_drive_budget_and_recurring():
    user = "budget_user@example.com"
    drive_storage_service.initialize_user_storage(user)

    # Save budget
    b = Budget(category="Food", monthly_limit=12000.0, alert_threshold=0.85)
    saved_b = drive_storage_service.save_budget(user, b)
    assert saved_b.monthly_limit == 12000.0

    all_b = drive_storage_service.get_all_budgets(user)
    assert any(item["category"] == "Food" and item["monthly_limit"] == 12000.0 for item in all_b)

    # Save recurring payment
    rec = RecurringPayment(
        name="Netflix Premium",
        amount=649.0,
        category="Subscription",
        frequency="monthly",
        due_day=15,
        next_due_date="2026-12-15",
    )
    saved_r = drive_storage_service.save_recurring(user, rec)
    assert saved_r.name == "Netflix Premium"

    all_r = drive_storage_service.get_all_recurring(user)
    assert any(item["name"] == "Netflix Premium" for item in all_r)
