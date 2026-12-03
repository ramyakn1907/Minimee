from typing import List, Dict, Any, Optional, Tuple
from app.utils.logging import logger


class DuplicateDetector:
    """
    Multi-tier duplicate detection to prevent redundant transaction entries in Google Drive:
    Tier 1: Gmail Message ID match (exact email duplication prevention).
    Tier 2: Bank Transaction Reference ID / UTR / RRN match.
    Tier 3: Fuzzy tuple match on (date, amount, normalized merchant, type).
    """

    def is_duplicate(
        self,
        candidate: Any,
        existing_transactions: List[Any]
    ) -> Tuple[bool, Optional[str]]:
        cand_dict = candidate.model_dump() if hasattr(candidate, "model_dump") else (candidate if isinstance(candidate, dict) else getattr(candidate, "__dict__", {}))
        cand_msg_id = cand_dict.get("source_message_id") or cand_dict.get("email_message_id")
        cand_ref = cand_dict.get("transaction_ref_id")
        cand_amount = round(float(cand_dict.get("amount", 0.0)), 2)
        cand_date = str(cand_dict.get("date", "")).strip()
        cand_merchant = str(cand_dict.get("merchant", "")).strip().lower()
        cand_type = str(cand_dict.get("type", "expense")).lower()

        for existing in existing_transactions:
            exist_dict = existing.model_dump() if hasattr(existing, "model_dump") else (existing if isinstance(existing, dict) else getattr(existing, "__dict__", {}))
            exist_msg_id = exist_dict.get("source_message_id") or exist_dict.get("email_message_id")
            if cand_msg_id and exist_msg_id and cand_msg_id == exist_msg_id:
                return True, f"Duplicate Gmail Message ID: {cand_msg_id}"

            exist_ref = exist_dict.get("transaction_ref_id")
            if cand_ref and exist_ref:
                if cand_ref.lower() == exist_ref.lower():
                    return True, f"Duplicate Bank Reference ID: {cand_ref}"
                # Distinct bank reference IDs guarantee two separate transactions.
                continue

            # Two distinct SMS messages are separate bank alerts, not cross-channel duplicates.
            if (
                cand_msg_id
                and exist_msg_id
                and str(cand_msg_id).startswith("sms_")
                and str(exist_msg_id).startswith("sms_")
            ):
                continue

            exist_amount = round(float(exist_dict.get("amount", 0.0)), 2)
            exist_date = str(exist_dict.get("date", "")).strip()
            exist_merchant = str(exist_dict.get("merchant", "")).strip().lower()
            exist_type = str(exist_dict.get("type", "expense")).lower()

            if (
                cand_amount == exist_amount
                and cand_date == exist_date
                and cand_type == exist_type
                and cand_merchant == exist_merchant
                and cand_amount > 0
            ):
                return True, f"Fuzzy duplicate match: {cand_merchant} on {cand_date} for {cand_amount}"

        return False, None


duplicate_detector = DuplicateDetector()
