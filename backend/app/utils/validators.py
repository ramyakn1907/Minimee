import re
from typing import Optional


def validate_email(email: str) -> bool:
    """Validate standard RFC email format."""
    if not email or len(email) > 254:
        return False
    pattern = re.compile(r"^[a-zA-Z0-9_.+-]+@[a-zA-Z0-9-]+\.[a-zA-Z0-9-.]+$")
    return bool(pattern.match(email.strip()))


def sanitize_merchant_name(raw_name: str) -> str:
    """Clean and standardize merchant name."""
    if not raw_name:
        return "Unknown Merchant"
    cleaned = raw_name.strip()
    # Remove common transaction noise like 'VPA', 'Pvt Ltd', 'POS', 'TXN ID'
    cleaned = re.sub(r'(?i)\b(pvt ltd|ltd|inc|corporation|llc|retail|store|pos txn|upi|vpa)\b', '', cleaned)
    cleaned = re.sub(r'[^a-zA-Z0-9\s&.\'-]', '', cleaned)
    cleaned = re.sub(r'\s+', ' ', cleaned).strip()
    return cleaned.title() if cleaned else raw_name.strip()


def validate_currency(currency: Optional[str]) -> str:
    """Normalize currency symbol or 3-letter ISO code."""
    if not currency:
        return "INR"
    c = currency.strip().upper()
    currency_map = {
        "₹": "INR",
        "RS": "INR",
        "RS.": "INR",
        "$": "USD",
        "€": "EUR",
        "£": "GBP",
        "¥": "JPY",
    }
    return currency_map.get(c, c if len(c) == 3 else "INR")
