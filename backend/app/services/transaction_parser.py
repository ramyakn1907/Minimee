import re
from datetime import datetime, timezone
from typing import Optional, Dict, Any, List
from app.models.transaction import Transaction
from app.utils.logging import logger

# Regex patterns for amounts
AMOUNT_PATTERNS = [
    re.compile(r'(?:INR|Rs\.?|₹)\s*([\d,]+(?:\.\d{1,2})?)', re.IGNORECASE),
    re.compile(r'(?:debited|spent|paid|credited|charged|transferred)\s*(?:by|of|with)?\s*(?:INR|Rs\.?|₹)?\s*([\d,]+(?:\.\d{1,2})?)', re.IGNORECASE),
    re.compile(r'([\d,]+(?:\.\d{1,2})?)\s*(?:INR|Rs\.?|₹)', re.IGNORECASE),
    re.compile(r'\$\s*([\d,]+(?:\.\d{1,2})?)'),
]

# Regex patterns for account balance mentioned in email
BALANCE_PATTERNS = [
    re.compile(r'(?:Avl\.?\s*Bal(?:ance)?|Available\s*Bal(?:ance)?|Closing\s*Bal(?:ance)?|Curr(?:ent)?\s*Bal(?:ance)?|Updated\s*Bal(?:ance)?|Bal(?:ance)?)\s*(?:is|:|of)?\s*(?:INR|Rs\.?|₹)?\s*([\d,]+(?:\.\d{1,2})?)', re.IGNORECASE),
]

# Patterns for transaction types
EXPENSE_KEYWORDS = [
    "debited", "spent", "paid to", "transferred to", "purchase",
    "withdrawn", "deducted", "charged", "sent to", "txn of inr", "sent from"
]
INCOME_KEYWORDS = [
    "credited", "received from", "refund", "deposited", "salary",
    "cashback", "inward transfer"
]

INTER_BANK_KEYWORDS = [
    "self transfer",
    "own account",
    "own bank",
    "between your accounts",
    "internal transfer",
    "transfer to self",
]

SENSITIVE_AUTH_PATTERN = re.compile(
    r'\b(?:otp|one[\s\-]*time[\s\-]*password|password)\b',
    re.IGNORECASE,
)


def contains_sensitive_auth_keywords(text: str) -> bool:
    """Returns True if text contains OTP, one-time password, or password keywords."""
    if not text:
        return False
    return bool(SENSITIVE_AUTH_PATTERN.search(text))

# --- Transaction-content gate -------------------------------------------------
# Only messages that actually report money moving (debit / credit) may be
# notified about, stored, or sent to the LLM. Promotions, bill reminders,
# balance-only alerts, requests, etc. are dropped before any LLM call.
_MONEY_PATTERN = re.compile(
    r'(?:INR|Rs\.?|₹)\s*[\d,]+(?:\.\d{1,2})?|[\d,]+(?:\.\d{1,2})?\s*(?:INR|Rs\.?|₹)',
    re.IGNORECASE,
)
_MONEY_MOVED_PATTERN = re.compile(
    r'\b(?:debited|credited|spent|paid|received|withdrawn|withdrawal|deducted|transferred|'
    r'sent|purchased?|refund(?:ed)?|deposited|reversed|reversal|payment of|txn of|'
    r'transaction of)\b',
    re.IGNORECASE,
)
_FUTURE_OR_REQUEST_PATTERN = re.compile(
    r'(?:will be|to be|shall be|may be|would be|scheduled to be)\s+(?:auto[\s\-]*)?(?:debited|credited|deducted|charged)'
    r'|requested\s+(?:you\s+)?(?:money|rs|inr|₹|payment)|collect\s+request'
    r'|pay\s+(?:now|before|by)|bill\s+(?:is\s+)?due|due\s+(?:on|by|date)'
    r'|pre[\s\-]*approved|apply\s+now|click\s+(?:here|on|the)|limited\s+(?:time|period)'
    r'|avail\s+(?:now|offer)|upto\s+(?:rs|inr|₹)|earn\s+(?:rs|inr|₹)|win\s+(?:rs|inr|₹)|reminder',
    re.IGNORECASE,
)
# A completed debit/credit still present after removing future/request phrases.
_STRONG_DONE_PATTERN = re.compile(
    r'\b(?:debited|credited)\b|\b(?:spent|paid|received|withdrawn|sent)\b',
    re.IGNORECASE,
)


def is_transaction_message(text: str) -> bool:
    """
    True only if `text` reports a completed money movement (credit or debit):
    contains a currency amount + a completed-transaction verb, is not an OTP /
    password message, and is not a reminder, request, or promotion.
    """
    if not text or contains_sensitive_auth_keywords(text):
        return False
    if not _MONEY_PATTERN.search(text):
        return False
    if not _MONEY_MOVED_PATTERN.search(text):
        return False
    if _FUTURE_OR_REQUEST_PATTERN.search(text):
        remaining = _FUTURE_OR_REQUEST_PATTERN.sub(" ", text)
        if not _STRONG_DONE_PATTERN.search(remaining):
            return False
    return True

# Payment method keywords
PAYMENT_METHODS = {
    "UPI": [r'upi', r'vpa', r'gpay', r'phonepe', r'paytm', r'@okhdfcbank', r'@okaxis', r'@icici'],
    "Credit Card": [r'credit card', r'ending with \d{4}', r'card ending', r'hdfc cc', r'sbi card'],
    "Debit Card": [r'debit card', r'atm withdrawal', r'pos txn'],
    "Net Banking": [r'net banking', r'internet banking', r'neft', r'rtgs', r'imps'],
}

# Known merchant keywords (only used for clean merchant name extraction, NOT forcing categories when user has none)
MERCHANT_KEYWORDS = [
    "zomato", "swiggy", "starbucks", "mcdonalds", "kfc", "dominos", "blinkit", "zepto", "bigbasket", "instamart",
    "amazon", "flipkart", "myntra", "meesho", "zara", "ajio", "nykaa", "croma",
    "airtel", "jio", "vodafone", "bescom", "tata power", "act fibernet",
    "uber", "ola", "rapido", "makemytrip", "irctc", "indigo", "air india", "redbus",
    "netflix", "spotify", "bookmyshow", "prime video", "hotstar", "pvr", "inox",
    "apollo", "pharmeasy", "1mg", "practo", "medplus",
    "zerodha", "groww", "upstox", "etmoney",
]

# Reference patterns (UTR, UPI Ref, Txn ID)
REF_PATTERNS = [
    re.compile(r'(?:UPI\s*Ref(?:\s*No)?|Ref\s*No|UTR|Txn\s*ID)[:\s]+([a-zA-Z0-9]{6,22})', re.IGNORECASE),
    re.compile(r'(?:Ref\s*#)[:\s]+([a-zA-Z0-9]{6,22})', re.IGNORECASE),
]


class TransactionParser:
    """
    Deterministic transaction parser for bank and merchant emails.
    Extracts bank name (from sender mapping or text), amount, credit/debit,
    available balance if present, counterparty, inter-bank transfer detection, and ref IDs.
    """

    @classmethod
    def parse(cls, text: str, subject: str = "") -> Optional[Dict[str, Any]]:
        combined = f"{subject}\n{text}"
        res = cls.parse_email_text(combined)
        if not res:
            return None
        return res.to_dict()

    @staticmethod
    def parse_email_text(
        text: str,
        sender_email: Optional[str] = None,
        message_id: Optional[str] = None,
        mapped_bank_name: Optional[str] = None,
        user_bank_accounts: Optional[List[Dict[str, Any]]] = None,
    ) -> Optional[Transaction]:
        if not text or contains_sensitive_auth_keywords(text):
            return None

        clean_text = text.replace("\r", " ").replace("\n", " ")

        # 1. Detect Amount
        amount = None
        currency = "INR"
        for pattern in AMOUNT_PATTERNS:
            match = pattern.search(clean_text)
            if match:
                raw_amt = match.group(1).replace(",", "")
                try:
                    amt_val = float(raw_amt)
                    if amt_val > 0:
                        amount = amt_val
                        if "$" in match.group(0):
                            currency = "USD"
                        break
                except ValueError:
                    continue

        if amount is None:
            return None

        # 2. Detect Account Balance if mentioned
        account_balance_after = None
        for bpat in BALANCE_PATTERNS:
            bmatch = bpat.search(clean_text)
            if bmatch:
                try:
                    bal_val = float(bmatch.group(1).replace(",", ""))
                    account_balance_after = round(bal_val, 2)
                    break
                except ValueError:
                    continue

        # 3. Detect Transaction Type (Income vs Expense)
        txn_type = "expense"
        lower_text = clean_text.lower()
        income_score = sum(1 for kw in INCOME_KEYWORDS if kw in lower_text)
        expense_score = sum(1 for kw in EXPENSE_KEYWORDS if kw in lower_text)
        if income_score > expense_score:
            txn_type = "income"

        # 4. Detect Merchant / Counterparty
        merchant = TransactionParser._extract_merchant(clean_text, sender_email)

        # 5. Detect Payment Method
        payment_method = "UPI"
        for method, patterns in PAYMENT_METHODS.items():
            if any(re.search(pat, lower_text) for pat in patterns):
                payment_method = method
                break

        # 6. Detect Reference Number
        ref_id = None
        for pattern in REF_PATTERNS:
            match = pattern.search(clean_text)
            if match:
                ref_id = match.group(1).strip()
                break

        # 7. Resolve Bank Account Name & Check Inter-Bank Transfer
        account_name = (mapped_bank_name or "").strip() or None
        is_inter_bank, from_acc, to_acc = TransactionParser.detect_inter_bank_transfer(
            clean_text=clean_text,
            txn_type=txn_type,
            mapped_bank_name=account_name,
            user_bank_accounts=user_bank_accounts or [],
        )

        if is_inter_bank:
            txn_type = "transfer"
            category = "Inter-Bank Transfer"
            merchant = f"{from_acc or 'Bank'} -> {to_acc or 'Bank'}"
            status = "confirmed"
            confidence = 0.95
            missing_fields: List[str] = []
            clarification_q = None
        else:
            category = ""
            status = "pending_clarification"
            confidence = 0.65
            missing_fields = []
            if not merchant or merchant == "Bank Transaction":
                missing_fields.append("counterparty")
            missing_fields.extend(["category", "reason"])
            if account_balance_after is None:
                missing_fields.append("account_balance_after")

            dir_label = "received" if txn_type == "income" else "spent/sent"
            bank_label = account_name or "your bank account"
            who_hint = f" ({'from' if txn_type == 'income' else 'to'} {merchant})" if merchant and merchant != "Bank Transaction" else ""
            bal_hint = f" Avl Bal: ₹{account_balance_after:,.0f}." if account_balance_after is not None else ""
            clarification_q = (
                f"₹{amount:,.0f} was {dir_label} in {bank_label}{who_hint}.{bal_hint} "
                f"Please confirm who this was {'from' if txn_type == 'income' else 'to'}, select/add a category, and share the reason."
            )

        return Transaction(
            date=datetime.now(timezone.utc).strftime("%Y-%m-%d"),
            time=datetime.now(timezone.utc).strftime("%H:%M:%S"),
            amount=amount,
            currency=currency,
            merchant=merchant,
            type=txn_type,
            category=category,
            payment_method=payment_method,
            account_name=account_name,
            account_balance_after=account_balance_after,
            email_sender=sender_email,
            email_message_id=message_id,
            source="gmail" if message_id else "manual",
            source_message_id=message_id,
            transaction_ref_id=ref_id,
            description=clean_text[:140],
            confidence_score=confidence,
            status=status,
            clarification_question=clarification_q,
            suggested_categories=[],
            missing_fields=missing_fields,
            is_inter_bank_transfer=is_inter_bank,
            from_account=from_acc,
            to_account=to_acc,
        )

    @staticmethod
    def detect_inter_bank_transfer(
        clean_text: str,
        txn_type: str,
        mapped_bank_name: Optional[str],
        user_bank_accounts: List[Dict[str, Any]],
    ) -> tuple[bool, Optional[str], Optional[str]]:
        lower = clean_text.lower()
        has_self_kw = any(kw in lower for kw in INTER_BANK_KEYWORDS)

        other_matched_bank = None
        for acc in user_bank_accounts:
            acc_name = (acc.get("name") or "").strip()
            acc_last4 = (acc.get("last4") or "").strip()
            if not acc_name:
                continue
            if mapped_bank_name and acc_name.lower() == mapped_bank_name.lower():
                continue
            # Match by bank name or last4 digits if at least 3 chars
            name_hit = len(acc_name) >= 3 and acc_name.lower() in lower
            last4_hit = len(acc_last4) == 4 and acc_last4 in lower
            if name_hit or last4_hit:
                other_matched_bank = acc_name
                break

        if other_matched_bank and mapped_bank_name:
            if txn_type == "income":
                return True, other_matched_bank, mapped_bank_name
            return True, mapped_bank_name, other_matched_bank

        if has_self_kw:
            if txn_type == "income":
                return True, other_matched_bank or "Own Account", mapped_bank_name
            return True, mapped_bank_name, other_matched_bank or "Own Account"

        return False, None, None

    @staticmethod
    def _extract_merchant(text: str, sender_email: Optional[str]) -> str:
        lower = text.lower()
        for m in MERCHANT_KEYWORDS:
            if m in lower:
                return m.title()

        from_match = re.search(r'(?:received from|from)\s+([A-Za-z0-9\s&.\-]{3,30}?)(?:\s*\(|\s+on|\s+via|\.|\n)', text, re.IGNORECASE)
        if from_match:
            cand = from_match.group(1).strip()
            if not any(stop in cand.lower() for stop in ["your account", "bank", "card", "a/c"]):
                return cand.title()

        vpa_match = re.search(r'(?:to VPA|to info|VPA)\s+([a-zA-Z0-9.\-_@]+)', text, re.IGNORECASE)
        if vpa_match:
            return vpa_match.group(1).split("@")[0].title()

        merchant_match = re.search(r'(?:at|to|info)\s+([A-Za-z0-9\s&.\-]{3,30}?)(?:\s+on|\s+dated|\s+using|\s+via|\.|\n)', text, re.IGNORECASE)
        if merchant_match:
            cand = merchant_match.group(1).strip()
            if not any(stop in cand.lower() for stop in ["your account", "inr", "rs", "bank", "card", "a/c"]):
                return cand.title()

        if sender_email and "@" in sender_email:
            domain_part = sender_email.split("@")[-1].split(".")[0]
            if domain_part not in ["gmail", "yahoo", "outlook", "bank"]:
                return domain_part.title()

        return "Bank Transaction"


transaction_parser = TransactionParser()
