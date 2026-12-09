from datetime import datetime, timezone
from typing import Any, Dict, List, Optional, Tuple
from app.utils.logging import logger


class ReturnService:
    """
    Manages returnable transactions:
    - 'to_receive': amount has to be returned TO the user (waiting for credit)
    - 'to_return': user has to return this amount TO someone (waiting for debit)
    Splits pending returns by direction and analyzes full or partial return matches.
    """

    @staticmethod
    def split_pending_returns(transactions: List[Dict[str, Any]]) -> Dict[str, List[Dict[str, Any]]]:
        """Splits pending/partial return transactions into 'to_receive' (from) and 'to_return' (to)."""
        to_receive: List[Dict[str, Any]] = []
        to_return: List[Dict[str, Any]] = []

        for t in transactions:
            if t.get("status") == "rejected":
                continue
            splits = t.get("splits") or []
            if isinstance(splits, list) and splits:
                for idx, sp in enumerate(splits):
                    if not isinstance(sp, dict):
                        continue
                    sp_dir = (sp.get("return_direction") or "none").lower()
                    sp_status = (sp.get("return_status") or ("pending" if sp_dir in ("to_receive", "to_return") else "none")).lower()
                    if sp_dir not in ("to_receive", "to_return") or sp_status not in ("pending", "partial"):
                        continue
                    sp_amt = float(sp.get("amount", 0.0) or 0.0)
                    sp_ret = float(sp.get("returned_amount", 0.0) or 0.0)
                    sp_rem = round(max(0.0, sp_amt - sp_ret), 2)
                    if sp_rem <= 0:
                        continue
                    summary = {
                        "id": f"{t.get('id')}::split::{idx}",
                        "parent_txn_id": t.get("id"),
                        "split_index": idx,
                        "date": t.get("date"),
                        "amount": sp_amt,
                        "returned_amount": sp_ret,
                        "remaining_amount": sp_rem,
                        "counterparty": sp.get("person") or t.get("merchant") or "Unknown",
                        "category": sp.get("category") or t.get("category") or "",
                        "reason": sp.get("reason") or sp.get("note") or t.get("reason") or "",
                        "account_name": t.get("account_name") or "",
                        "return_direction": sp_dir,
                        "return_status": sp_status,
                    }
                    if sp_dir == "to_receive":
                        to_receive.append(summary)
                    else:
                        to_return.append(summary)

            direction = (t.get("return_direction") or "none").lower()
            ret_status = (t.get("return_status") or "none").lower()
            if direction not in ("to_receive", "to_return"):
                continue
            if ret_status not in ("pending", "partial"):
                continue

            total_amt = float(t.get("amount", 0.0) or 0.0)
            returned_amt = float(t.get("returned_amount", 0.0) or 0.0)
            remaining = round(max(0.0, total_amt - returned_amt), 2)
            if remaining <= 0:
                continue

            summary = {
                "id": t.get("id"),
                "date": t.get("date"),
                "amount": total_amt,
                "returned_amount": returned_amt,
                "remaining_amount": remaining,
                "counterparty": t.get("return_counterparty") or t.get("merchant") or "Unknown",
                "category": t.get("category") or "",
                "reason": t.get("reason") or t.get("description") or "",
                "account_name": t.get("account_name") or "",
                "return_direction": direction,
                "return_status": ret_status,
            }
            if direction == "to_receive":
                to_receive.append(summary)
            else:
                to_return.append(summary)

        return {"to_receive": to_receive, "to_return": to_return}

    @staticmethod
    def filter_pending_for_category(
        pending_split: Dict[str, List[Dict[str, Any]]],
        category: Optional[str] = None,
    ) -> Dict[str, List[Dict[str, Any]]]:
        if not category or not category.strip():
            return pending_split
        cat_lower = category.strip().lower()
        return {
            "to_receive": [
                item for item in pending_split.get("to_receive", [])
                if (item.get("category") or "").strip().lower() == cat_lower
            ],
            "to_return": [
                item for item in pending_split.get("to_return", [])
                if (item.get("category") or "").strip().lower() == cat_lower
            ],
        }

    def analyze_return_match(
        self,
        candidate: Dict[str, Any],
        pending_or_transactions: Any,
        user_groq_key: Optional[str] = None,
        groq_model: Optional[str] = None,
        same_category_only: bool = False,
    ) -> Dict[str, Any]:
        """
        Analyzes whether a candidate transaction (full or partial) returns a pending return amount.
        Accepts either a full list of transactions or an already-split dict {'to_receive': ..., 'to_return': ...}.
        """
        if isinstance(pending_or_transactions, dict) and "to_receive" in pending_or_transactions:
            pending_split = pending_or_transactions
        elif isinstance(pending_or_transactions, list):
            pending_split = self.split_pending_returns(pending_or_transactions)
        else:
            pending_split = {"to_receive": [], "to_return": []}

        cand_cat = (candidate.get("category") or "").strip()
        cand_type = (candidate.get("type") or "expense").lower()
        cand_amount = float(candidate.get("amount", 0.0) or 0.0)

        if cand_amount <= 0 or cand_type == "transfer":
            return {"is_return_match": False, "match_type": "none", "matched_direction": "none"}

        # If category is specified, check same-category pending returns first
        if cand_cat:
            same_cat_split = self.filter_pending_for_category(pending_split, cand_cat)
            has_same_cat = bool(same_cat_split["to_receive"] or same_cat_split["to_return"])
            target_split = same_cat_split if (has_same_cat or same_category_only) else pending_split
        else:
            target_split = pending_split

        # Filter to the opposite cashflow direction:
        # Credit ('income') can settle 'to_receive' (someone returning to user)
        # Debit ('expense') can settle 'to_return' (user returning to someone)
        relevant_direction = "to_receive" if cand_type == "income" else "to_return"
        relevant_list = target_split.get(relevant_direction, [])
        if not relevant_list:
            return {"is_return_match": False, "match_type": "none", "matched_direction": "none"}

        # Use Groq LLM if user key is configured
        if user_groq_key:
            from app.services.groq_service import groq_service
            llm_res = groq_service.analyze_return_with_groq(
                candidate=candidate,
                pending_split=target_split,
                api_key=user_groq_key,
                model=groq_model,
            )
            if llm_res is not None:
                res_dict = llm_res.model_dump()
                if res_dict.get("is_return_match") and res_dict.get("matched_txn_id"):
                    return res_dict

        # Deterministic smart fallback matching (also handles full & partial)
        return self._deterministic_match(candidate, relevant_list, relevant_direction)

    @staticmethod
    def _deterministic_match(
        candidate: Dict[str, Any],
        relevant_list: List[Dict[str, Any]],
        relevant_direction: str,
    ) -> Dict[str, Any]:
        cand_amt = round(float(candidate.get("amount", 0.0) or 0.0), 2)
        cand_merchant = (candidate.get("merchant") or "").strip().lower()
        cand_cat = (candidate.get("category") or "").strip().lower()
        cand_reason = (candidate.get("reason") or candidate.get("description") or "").strip().lower()

        best_item = None
        best_score = -1.0

        for item in relevant_list:
            score = 0.0
            rem = round(float(item.get("remaining_amount", 0.0) or 0.0), 2)
            cp = (item.get("counterparty") or "").strip().lower()
            item_cat = (item.get("category") or "").strip().lower()
            item_reason = (item.get("reason") or "").strip().lower()

            if cand_cat and item_cat and cand_cat == item_cat:
                score += 0.4
            if cp and cp != "unknown" and (cp in cand_merchant or cand_merchant in cp):
                score += 0.45
            if abs(cand_amt - rem) < 0.01:
                score += 0.35
            elif 0 < cand_amt < rem:
                score += 0.2
            if cand_reason and item_reason and any(w in cand_reason for w in item_reason.split() if len(w) > 3):
                score += 0.15

            if score > best_score:
                best_score = score
                best_item = item

        # Require at least a category or counterparty or strong amount match
        if not best_item or best_score < 0.35:
            return {"is_return_match": False, "match_type": "none", "matched_direction": "none"}

        rem = round(float(best_item.get("remaining_amount", 0.0) or 0.0), 2)
        matched_amt = round(min(cand_amt, rem), 2)
        remaining_after = round(max(0.0, rem - matched_amt), 2)
        match_type = "full" if remaining_after <= 0.01 else "partial"

        cp_label = best_item.get("counterparty") or "Unknown"
        cat_label = best_item.get("category") or "Uncategorized"
        reason_label = best_item.get("reason") or ""
        reason_suffix = f" ({reason_label})" if reason_label else ""

        if relevant_direction == "to_receive":
            action_phrase = f"returning money owed to you by {cp_label}"
        else:
            action_phrase = f"you returning money owed to {cp_label}"

        if match_type == "full":
            q = (
                f"This ₹{cand_amt:.0f} transaction looks like a FULL return for your pending ₹{rem:.0f} "
                f"in '{cat_label}'{reason_suffix} ({action_phrase}). Confirm to mark it settled?"
            )
        else:
            q = (
                f"This ₹{cand_amt:.0f} transaction looks like a PARTIAL return for your pending ₹{rem:.0f} "
                f"in '{cat_label}'{reason_suffix} ({action_phrase}). "
                f"Confirm to apply ₹{matched_amt:.0f}? (₹{remaining_after:.0f} will remain pending)"
            )

        return {
            "is_return_match": True,
            "match_type": match_type,
            "matched_direction": relevant_direction,
            "matched_txn_id": best_item.get("id"),
            "matched_amount": matched_amt,
            "remaining_after": remaining_after,
            "confidence": round(min(best_score, 0.99), 2),
            "confirmation_question": q,
            "counterparty": cp_label,
            "category": cat_label,
        }

    @staticmethod
    def mark_transaction_returnable(
        transactions: List[Dict[str, Any]],
        txn_id: str,
        direction: str,
        counterparty: Optional[str] = None,
    ) -> Optional[Dict[str, Any]]:
        now_iso = datetime.now(timezone.utc).isoformat()
        for idx, t in enumerate(transactions):
            if t.get("id") == txn_id:
                if direction == "none":
                    t["return_direction"] = "none"
                    t["return_status"] = "none"
                    t["returned_amount"] = 0.0
                else:
                    t["return_direction"] = direction
                    total = float(t.get("amount", 0.0) or 0.0)
                    ret = float(t.get("returned_amount", 0.0) or 0.0)
                    if ret >= total and total > 0:
                        t["return_status"] = "settled"
                    elif ret > 0:
                        t["return_status"] = "partial"
                    else:
                        t["return_status"] = "pending"
                    if counterparty:
                        t["return_counterparty"] = counterparty
                    elif not t.get("return_counterparty"):
                        t["return_counterparty"] = t.get("merchant")
                t["updated_at"] = now_iso
                transactions[idx] = t
                return t
        return None

    @staticmethod
    def apply_return_settlement(
        transactions: List[Dict[str, Any]],
        target_txn_id: str,
        settled_amount: float,
        repayment_txn_id: Optional[str] = None,
    ) -> Tuple[Optional[Dict[str, Any]], Optional[Dict[str, Any]]]:
        """Applies a full or partial settlement onto target_txn_id and links repayment_txn_id."""
        now_iso = datetime.now(timezone.utc).isoformat()
        target_txn = None
        repayment_txn = None

        for idx, t in enumerate(transactions):
            if t.get("id") == target_txn_id:
                total = float(t.get("amount", 0.0) or 0.0)
                prev_ret = float(t.get("returned_amount", 0.0) or 0.0)
                new_ret = round(min(total, prev_ret + float(settled_amount)), 2)
                t["returned_amount"] = new_ret
                if new_ret >= total - 0.01:
                    t["returned_amount"] = total
                    t["return_status"] = "settled"
                else:
                    t["return_status"] = "partial"

                if t.get("return_direction", "none") == "none":
                    t["return_direction"] = "to_receive" if t.get("type") == "expense" else "to_return"

                linked = list(t.get("linked_return_txn_ids") or [])
                if repayment_txn_id and repayment_txn_id not in linked:
                    linked.append(repayment_txn_id)
                t["linked_return_txn_ids"] = linked
                t["updated_at"] = now_iso
                transactions[idx] = t
                target_txn = t
                break

        if target_txn and repayment_txn_id:
            for idx, t in enumerate(transactions):
                if t.get("id") == repayment_txn_id:
                    t["repayment_for_txn_id"] = target_txn_id
                    allocs = list(t.get("repayment_allocations") or [])
                    allocs.append({"txn_id": target_txn_id, "amount": round(float(settled_amount), 2)})
                    t["repayment_allocations"] = allocs
                    t["suggested_return_match"] = None
                    t["updated_at"] = now_iso
                    transactions[idx] = t
                    repayment_txn = t
                    break

        return target_txn, repayment_txn


return_service = ReturnService()
