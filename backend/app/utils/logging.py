import logging
import re
import sys

# Redaction pattern for credentials, API keys, tokens, and PII
SENSITIVE_PATTERNS = [
    (re.compile(r'gsk_[a-zA-Z0-9]{20,}', re.IGNORECASE), '[REDACTED_GROQ_KEY]'),
    (re.compile(r'ya29\.[a-zA-Z0-9_\-]+', re.IGNORECASE), '[REDACTED_GOOGLE_TOKEN]'),
    (re.compile(r'bearer\s+[a-zA-Z0-9_\-\.]+', re.IGNORECASE), 'Bearer [REDACTED_BEARER_TOKEN]'),
    (re.compile(r'client_secret[=:]["\'\s]*[a-zA-Z0-9_\-]+', re.IGNORECASE), 'client_secret=[REDACTED]'),
    (re.compile(r'\b(?:\d{4}[-\s]?){3}\d{4}\b'), '[REDACTED_CARD_NUMBER]'),
    (re.compile(r'\b(?:\d{6}|\d{4})\b(?=.*(?:otp|one-time|code))', re.IGNORECASE), '[REDACTED_OTP]'),
]


class RedactingFormatter(logging.Formatter):
    """Custom formatter that automatically strips sensitive credentials, tokens, and PII."""
    def format(self, record: logging.LogRecord) -> str:
        orig_msg = super().format(record)
        redacted_msg = orig_msg
        for pattern, replacement in SENSITIVE_PATTERNS:
            redacted_msg = pattern.sub(replacement, redacted_msg)
        return redacted_msg


def setup_logging(debug: bool = False) -> logging.Logger:
    level = logging.DEBUG if debug else logging.INFO
    logger = logging.getLogger("money_assistant")
    logger.setLevel(level)

    # Avoid duplicate handlers on reload
    if not logger.handlers:
        handler = logging.StreamHandler(sys.stdout)
        handler.setLevel(level)
        formatter = RedactingFormatter(
            fmt="%(asctime)s [%(levelname)s] [%(name)s:%(funcName)s:%(lineno)d] - %(message)s",
            datefmt="%Y-%m-%d %H:%M:%S",
        )
        handler.setFormatter(formatter)
        logger.addHandler(handler)

    return logger


logger = setup_logging()
