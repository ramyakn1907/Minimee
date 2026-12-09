from datetime import datetime, timezone, timedelta
from typing import Dict, Any, List, Optional
from app.services.drive_storage_service import drive_storage_service
from app.services.return_service import return_service
from app.models.transaction import Transaction
from app.utils.logging import logger


class FinanceService:
    """
    Coordinates financial calculations, bank balance tracking, return settlements,
    dashboard aggregation, and confirmation workflows on the user's Drive database.
    """

    def apply_transaction_balance_effect(self, user_email: str, txn: Dict[str, Any]) -> Dict[str, Optional[float]]:
        """
        Updates the user's bank account balance(s) based on a confirmed transaction.
        If txn specifies an explicit account_balance_after, sets that account's balance directly;
        otherwise adjusts by +amount (income) or -amount (expense).
        For inter-bank transfers, debits from_account and credits to_account.
        Returns {'account_balance_after': ..., 'total_balance_after': ...}.
        """
        if txn.get("status") != "confirmed":
            return {
                "account_balance_after": txn.get("account_balance_after"),
                "total_balance_after": drive_storage_service.get_total_balance(user_email),
            }

        amount = float(txn.get("amount", 0.0) or 0.0)
        txn_type = (txn.get("type") or "expense").lower()
        explicit_bal = txn.get("account_balance_after")

        if txn.get("is_inter_bank_transfer") or txn_type == "transfer":
            from_acc = (txn.get("from_account") or txn.get("account_name") or "").strip()
            to_acc = (txn.get("to_account") or "").strip()
            acc_bal = explicit_bal
            if from_acc:
                acc = drive_storage_service.ensure_account_exists(user_email, from_acc)
                new_bal = float(explicit_bal) if explicit_bal is not None else round(float(acc.get("balance", 0.0)) - amount, 2)
                drive_storage_service.upsert_account(user_email, from_acc, balance=new_bal, account_id=acc.get("id"))
                acc_bal = new_bal
            if to_acc and to_acc.lower() != "own account":
                dest = drive_storage_service.ensure_account_exists(user_email, to_acc)
                dest_bal = round(float(dest.get("balance", 0.0)) + amount, 2)
                drive_storage_service.upsert_account(user_email, to_acc, balance=dest_bal, account_id=dest.get("id"))
            total_bal = drive_storage_service.get_total_balance(user_email)
            return {"account_balance_after": acc_bal, "total_balance_after": total_bal}

        bank_name = (txn.get("account_name") or "").strip()
        if not bank_name:
            total_bal = drive_storage_service.get_total_balance(user_email)
            return {"account_balance_after": explicit_bal, "total_balance_after": total_bal}

        acc = drive_storage_service.ensure_account_exists(user_email, bank_name)
        if explicit_bal is not None:
            new_bal = round(float(explicit_bal), 2)
        else:
            delta = amount if txn_type == "income" else -amount
            new_bal = round(float(acc.get("balance", 0.0)) + delta, 2)
        drive_storage_service.upsert_account(user_email, bank_name, balance=new_bal, account_id=acc.get("id"))
        total_bal = drive_storage_service.get_total_balance(user_email)
        return {"account_balance_after": new_bal, "total_balance_after": total_bal}

    def get_dashboard_data(self, user_email: str) -> Dict[str, Any]:
        now = datetime.now(timezone.utc)
        current_month = now.strftime("%Y-%m")

        transactions = drive_storage_service.get_transactions(user_email)
        budgets = drive_storage_service.get_budgets(user_email)
        recurring = drive_storage_service.get_recurring_payments(user_email)
        accounts = drive_storage_service.get_accounts(user_email)
        categories = drive_storage_service.get_categories(user_email)
        pending_returns = return_service.split_pending_returns(transactions)

        total_income = 0.0
        total_expense = 0.0
        category_spending: Dict[str, float] = {}
        daily_spending: Dict[str, float] = {}
        pending_clarifications = []

        sorted_txns = sorted(
            transactions,
            key=lambda x: (x.get("date", ""), x.get("time", "")),
            reverse=True,
        )

        for txn in sorted_txns:
            if txn.get("status") == "pending_clarification":
                pending_clarifications.append(txn)

            txn_date = txn.get("date", "")
            amount = float(txn.get("amount", 0.0) or 0.0)
            txn_type = (txn.get("type") or "expense").lower()
            category = txn.get("category") or "Uncategorized"

            if txn_date.startswith(current_month) and txn.get("status") == "confirmed":
                if txn_type == "transfer" or txn.get("is_inter_bank_transfer"):
                    continue
                if txn_type == "income":
                    total_income += amount
                else:
                    total_expense += amount
                    category_spending[category] = round(category_spending.get(category, 0.0) + amount, 2)
                    daily_spending[txn_date] = round(daily_spending.get(txn_date, 0.0) + amount, 2)

        spending_chart = []
        for i in range(6, -1, -1):
            day_str = (now - timedelta(days=i)).strftime("%Y-%m-%d")
            spending_chart.append({
                "date": day_str,
                "amount": daily_spending.get(day_str, 0.0),
            })

        upcoming_commitments = [item for item in recurring if item.get("is_active", True)]

        updated_budgets = []
        for b in budgets:
            b_cat = b.get("category", "")
            spent = category_spending.get(b_cat, 0.0)
            limit = float(b.get("monthly_limit", 1.0))
            ratio = spent / limit if limit > 0 else 0.0
            updated_budgets.append({
                **b,
                "spent_amount": spent,
                "utilization_percentage": round(ratio * 100, 1),
                "is_approaching": ratio >= b.get("alert_threshold", 0.8),
                "is_exceeded": spent > limit,
            })

        total_bank_balance = round(sum(float(a.get("balance", 0.0) or 0.0) for a in accounts), 2)
        remaining_balance = round(total_income - total_expense, 2)

        return {
            "current_month": current_month,
            "currency": "INR",
            "total_income": round(total_income, 2),
            "total_expense": round(total_expense, 2),
            "total_expenses": round(total_expense, 2),
            "remaining_balance": remaining_balance,
            "total_bank_balance": total_bank_balance,
            "bank_accounts": accounts,
            "categories": categories,
            "pending_returns": pending_returns,
            "category_spending": category_spending,
            "spending_chart": spending_chart,
            "recent_transactions": sorted_txns[:10],
            "pending_clarifications": pending_clarifications,
            "pending_count": len(pending_clarifications),
            "budgets": updated_budgets,
            "upcoming_commitments": upcoming_commitments,
        }

    def resolve_transaction_clarification(
        self,
        user_email: str,
        transaction_id: str,
        selected_category: str = "",
        custom_merchant: Optional[str] = None,
        txn_type: Optional[str] = None,
        account_name: Optional[str] = None,
        account_balance_after: Optional[float] = None,
        reason: Optional[str] = None,
        notes: Optional[str] = None,
        return_direction: Optional[str] = None,
        confirm_return_for_txn_id: Optional[str] = None,
        settled_amount: Optional[float] = None,
        action: str = "confirm",
    ) -> Optional[Dict[str, Any]]:
        transactions = drive_storage_service.get_transactions(user_email)
        found_idx = -1
        for idx, item in enumerate(transactions):
            if item.get("id") == transaction_id:
                found_idx = idx
                break

        if found_idx == -1:
            return None

        item = transactions[found_idx]
        now_iso = datetime.now(timezone.utc).isoformat()

        if action == "reject":
            item["status"] = "rejected"
            item["updated_at"] = now_iso
            transactions[found_idx] = item
            drive_storage_service.save_transactions(user_email, transactions)
            return item

        clean_cat = (selected_category or "").strip()
        if clean_cat:
            item["category"] = clean_cat
            drive_storage_service.add_category(user_email, clean_cat)
        if custom_merchant and custom_merchant.strip():
            item["merchant"] = custom_merchant.strip()
        if txn_type in ("income", "expense", "transfer"):
            item["type"] = txn_type
        if account_name and account_name.strip():
            item["account_name"] = account_name.strip()
        if account_balance_after is not None:
            item["account_balance_after"] = round(float(account_balance_after), 2)
        if reason is not None:
            item["reason"] = reason.strip()
        if notes is not None:
            item["notes"] = notes
            if not item.get("reason"):
                item["reason"] = notes
        if return_direction in ("none", "to_receive", "to_return"):
            item["return_direction"] = return_direction
            if return_direction == "none":
                item["return_status"] = "none"
            else:
                item["return_status"] = "pending"
                item["return_counterparty"] = item.get("merchant")

        item["status"] = "confirmed"
        item["confidence_score"] = 1.0
        item["clarification_question"] = None
        item["suggested_categories"] = []
        item["missing_fields"] = []
        item["suggested_return_match"] = None
        item["updated_at"] = now_iso

        bals = self.apply_transaction_balance_effect(user_email, item)
        item["account_balance_after"] = bals["account_balance_after"]
        item["total_balance_after"] = bals["total_balance_after"]
        transactions[found_idx] = item

        # Link repayment if user confirmed a return match
        if confirm_return_for_txn_id:
            amt_to_apply = float(settled_amount) if settled_amount is not None else float(item.get("amount", 0.0))
            return_service.apply_return_settlement(
                transactions=transactions,
                target_txn_id=confirm_return_for_txn_id,
                settled_amount=amt_to_apply,
                repayment_txn_id=transaction_id,
            )

        drive_storage_service.save_transactions(user_email, transactions)
        return transactions[found_idx]

    def add_manual_transaction(self, user_email: str, txn_data: Dict[str, Any]) -> Dict[str, Any]:
        transactions = drive_storage_service.get_transactions(user_email)
        clean_cat = (txn_data.get("category") or "").strip()
        if clean_cat and clean_cat.lower() != "inter-bank transfer":
            drive_storage_service.add_category(user_email, clean_cat)

        is_transfer = bool(txn_data.get("is_inter_bank_transfer")) or txn_data.get("type") == "transfer"
        ret_dir = txn_data.get("return_direction") or "none"
        ret_status = "pending" if ret_dir in ("to_receive", "to_return") else "none"

        new_txn = Transaction(
            date=txn_data.get("date") or datetime.now(timezone.utc).strftime("%Y-%m-%d"),
            time=txn_data.get("time") or datetime.now(timezone.utc).strftime("%H:%M:%S"),
            amount=txn_data["amount"],
            currency=txn_data.get("currency", "INR"),
            merchant=txn_data["merchant"],
            type="transfer" if is_transfer else txn_data.get("type", "expense"),
            category="Inter-Bank Transfer" if is_transfer else clean_cat,
            payment_method=txn_data.get("payment_method", "UPI"),
            account_name=txn_data.get("account_name") or txn_data.get("from_account"),
            account_balance_after=txn_data.get("account_balance_after"),
            reason=txn_data.get("reason"),
            description=txn_data.get("description"),
            transaction_ref_id=txn_data.get("transaction_ref_id"),
            source=txn_data.get("source", "manual"),
            confidence_score=1.0,
            status="confirmed",
            is_inter_bank_transfer=is_transfer,
            from_account=txn_data.get("from_account"),
            to_account=txn_data.get("to_account"),
            return_direction=ret_dir,
            return_status=ret_status,
            return_counterparty=txn_data.get("return_counterparty") or txn_data["merchant"],
            repayment_for_txn_id=txn_data.get("repayment_for_txn_id"),
        )
        txn_dict = new_txn.to_dict()
        bals = self.apply_transaction_balance_effect(user_email, txn_dict)
        txn_dict["account_balance_after"] = bals["account_balance_after"]
        txn_dict["total_balance_after"] = bals["total_balance_after"]
        transactions.append(txn_dict)

        if txn_data.get("repayment_for_txn_id"):
            amt_to_apply = float(txn_data.get("settled_amount") or txn_dict["amount"])
            return_service.apply_return_settlement(
                transactions=transactions,
                target_txn_id=txn_data["repayment_for_txn_id"],
                settled_amount=amt_to_apply,
                repayment_txn_id=txn_dict["id"],
            )

        drive_storage_service.save_transactions(user_email, transactions)
        return txn_dict

    def update_transaction(self, user_email: str, transaction_id: str, updates: Dict[str, Any]) -> Optional[Dict[str, Any]]:
        transactions = drive_storage_service.get_transactions(user_email)
        for idx, item in enumerate(transactions):
            if item.get("id") == transaction_id:
                old_txn = dict(item)
                was_confirmed = (old_txn.get("status") or "confirmed") == "confirmed"
                balance_relevant = any(
                    k in updates for k in ("amount", "type", "status", "account_name", "from_account", "to_account", "is_inter_bank_transfer")
                )
                explicit_bal = updates.get("account_balance_after") is not None

                if was_confirmed and balance_relevant and not explicit_bal:
                    rev = dict(old_txn)
                    rev["account_balance_after"] = None
                    old_type = (old_txn.get("type") or "expense").lower()
                    if old_txn.get("is_inter_bank_transfer") or old_type == "transfer":
                        rev["from_account"] = old_txn.get("to_account")
                        rev["to_account"] = old_txn.get("from_account") or old_txn.get("account_name")
                        rev["account_name"] = old_txn.get("to_account")
                    else:
                        rev["type"] = "expense" if old_type == "income" else "income"
                    self.apply_transaction_balance_effect(user_email, rev)

                for k, v in updates.items():
                    if v is not None:
                        item[k] = v
                if updates.get("category") and str(updates["category"]).strip():
                    drive_storage_service.add_category(user_email, str(updates["category"]).strip())
                if updates.get("account_name") and str(updates["account_name"]).strip():
                    drive_storage_service.ensure_account_exists(user_email, str(updates["account_name"]).strip())

                is_now_confirmed = (item.get("status") or "confirmed") == "confirmed"
                if explicit_bal and item.get("account_name"):
                    drive_storage_service.upsert_account(
                        user_email,
                        item["account_name"],
                        balance=float(updates["account_balance_after"]),
                    )
                    item["total_balance_after"] = drive_storage_service.get_total_balance(user_email)
                elif is_now_confirmed and (balance_relevant or not was_confirmed):
                    new_for_bal = dict(item)
                    new_for_bal["account_balance_after"] = None
                    bals = self.apply_transaction_balance_effect(user_email, new_for_bal)
                    item["account_balance_after"] = bals.get("account_balance_after")
                    item["total_balance_after"] = bals.get("total_balance_after")
                if updates.get("return_direction") in ("to_receive", "to_return"):
                    if item.get("return_status", "none") == "none":
                        item["return_status"] = "pending"
                    if not item.get("return_counterparty"):
                        item["return_counterparty"] = item.get("merchant")
                elif updates.get("return_direction") == "none":
                    item["return_status"] = "none"
                    item["returned_amount"] = 0.0
                item["updated_at"] = datetime.now(timezone.utc).isoformat()
                transactions[idx] = item
                drive_storage_service.save_transactions(user_email, transactions)
                return item
        return None

    def delete_transaction(self, user_email: str, transaction_id: str) -> bool:
        transactions = drive_storage_service.get_transactions(user_email)
        target = next((t for t in transactions if t.get("id") == transaction_id), None)
        if not target:
            return False
        if (target.get("status") or "confirmed") == "confirmed":
            rev = dict(target)
            rev["account_balance_after"] = None
            old_type = (target.get("type") or "expense").lower()
            if target.get("is_inter_bank_transfer") or old_type == "transfer":
                rev["from_account"] = target.get("to_account")
                rev["to_account"] = target.get("from_account") or target.get("account_name")
                rev["account_name"] = target.get("to_account")
            else:
                rev["type"] = "expense" if old_type == "income" else "income"
            self.apply_transaction_balance_effect(user_email, rev)
        filtered = [t for t in transactions if t.get("id") != transaction_id]
        drive_storage_service.save_transactions(user_email, filtered)
        return True


finance_service = FinanceService()
