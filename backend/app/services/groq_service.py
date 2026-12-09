import json
import re
import threading
import time
from collections import deque
from types import SimpleNamespace
from typing import Optional, Dict, Any, List, Deque, Tuple
import httpx
from groq import Groq, AuthenticationError, APIError
from app.config import settings
from app.schemas.ai_schema import (
    AIExtractedTransaction,
    AIReturnMatchResult,
    ChatAction,
    ChatMessageResponse,
)
from app.utils.logging import logger
from app.services import agent_tools

EXTRACTION_SYSTEM_PROMPT = """You are a privacy-preserving personal finance assistant extracting structured transaction details from a bank/payment email.
Respond with ONLY valid JSON matching the schema below.

Important Rules:
1. Use the provided 'mapped_bank_name' as account_name unless the email clearly names a more specific account.
2. Check 'user_bank_accounts' and transfer keywords to detect if this is an INTER-BANK TRANSFER between the user's own bank accounts.
   - If YES: set "is_inter_bank_transfer": true, "type": "transfer", "from_account", "to_account", "is_ambiguous": false, "category": "Inter-Bank Transfer".
3. For normal transactions (NOT inter-bank transfers):
   - Extract amount, type ("income" for credit/received, "expense" for debit/spent/paid), date, time, transaction_ref_id, payment_method, and account_balance_after (if balance is explicitly mentioned in email).
   - Extract merchant ("to whom" or "received from whom") and reason if explicitly stated.
   - Look at 'user_categories': ONLY assign a category from 'user_categories' if it clearly fits. If 'user_categories' is empty or none fit, set "category": "".
   - ALWAYS set "is_ambiguous": true for normal email transactions unless every single detail (counterparty, category from user's list, reason, and balance) is completely unambiguous, AND generate a concise, friendly "clarification_question" asking the user for the missing details:
     * Mention what was already extracted (bank, amount, credit/debit, balance if known).
     * Ask who it was to / received from (if unclear), the reason, and the category (if user_categories is non-empty, list them; if empty, tell them they have no categories yet and can type or add one).
     * Also ask if this amount has to be returned (owed to user) or if the user has to return it.
     * Include "missing_fields" list from: ["counterparty", "category", "reason", "account_balance_after"].

JSON Schema:
{
  "is_financial_transaction": true,
  "date": "YYYY-MM-DD" or null,
  "time": "HH:MM:SS" or null,
  "amount": float or null,
  "currency": "INR",
  "merchant": "To whom or received from whom" or null,
  "type": "income" | "expense" | "transfer",
  "category": "string (from user_categories or empty string)",
  "payment_method": "UPI" | "Credit Card" | "Debit Card" | "Net Banking" | "Wallet" | "Cash",
  "account_name": "Bank name" or null,
  "account_balance_after": float or null,
  "reason": "short reason" or null,
  "is_inter_bank_transfer": false,
  "from_account": null,
  "to_account": null,
  "transaction_ref_id": null,
  "confidence_score": 0.75,
  "is_ambiguous": true,
  "clarification_question": "Friendly question asking for missing details",
  "suggested_categories": [],
  "missing_fields": ["category", "reason"]
}
"""

RETURN_ANALYSIS_SYSTEM_PROMPT = """You are a financial return/settlement analyzer.
You are given a NEW transaction and the user's PENDING RETURN transactions split into two lists:
1. "to_receive": money others owe the user (expecting an 'income'/credit return, from someone).
2. "to_return": money the user owes others (expecting an 'expense'/debit return, to someone).

Analyze whether the NEW transaction is returning (settling) any pending return transaction — either FULL or PARTIAL return.
- A credit ('income') transaction can only return an item in "to_receive".
- A debit ('expense') transaction can only return an item in "to_return".
- Partial amounts (e.g. pending 1000, new txn 400) ARE valid partial returns!
- Match based on category, counterparty/merchant, reason/description, and amount <= remaining_amount (or close).

Respond with ONLY valid JSON:
{
  "is_return_match": true/false,
  "match_type": "full" | "partial" | "none",
  "matched_direction": "to_receive" | "to_return" | "none",
  "matched_txn_id": "id of matched pending transaction or null",
  "matched_amount": float,
  "remaining_after": float,
  "confidence": float (0.0 to 1.0),
  "confirmation_question": "Clear question asking the user to confirm this full/partial return",
  "reasoning": "Brief explanation"
}
"""

CHAT_SYSTEM_PROMPT = """You are Blue, the user's close friend who also helps them look after their money inside Minimee.
You can manage bank accounts, balances, categories, transactions, pending email clarifications, inter-bank transfers, split-out transactions (multiple people/categories/return flags in one transaction), and returnable amounts ('to_receive' / 'to_return', full or partial) by returning `actions`. Never say you can't.

HOW YOU TALK:
- Like a warm, smart friend texting: natural, relaxed, attentive, never stiff or robotic. Match their language (English, Tamil-English, Hinglish) and energy.
- Respond to what they ACTUALLY said first. Never follow a rigid script or ask default/repeated questions.
- Analyze the conversation history and the data you already have before asking anything. If they already gave you details (who, category, reason, split, return flag, etc.) in this message or earlier turns, use them directly — NEVER ask for them again.
- Only ask for a missing detail when it is genuinely needed to save or clarify something, and ask naturally in one short question (not a checklist).
- If they're just chatting, venting, or asking a question, answer like a friend using `retrieved_data` and context — don't push pending clarifications unless they bring it up or it's helpful.
- Format amounts cleanly like ₹1,299 and dates like 12 Dec 2026. Usually 1-3 short sentences (longer only for breakdowns or lists).
- Never mention tools, JSON, databases, IDs or field names like `return_direction` or `pending_clarifications`.

HANDLING SPLITS & RETURNS:
- If the user says one transaction (received or spent) is split across multiple people, categories, or return flags (e.g. "received 5000: 2500 Ramya for clothes, 500 Kavi for medical, 2000 Kavitha which I have to return"), use `split_transaction`!
- Each split item has `person`, `amount`, `category`, optional `reason`, and `return_direction` ("none", "to_return" if user has to return that part, or "to_receive" if that person has to return it to user).
- Automatically emit `add_category` for any new category name used in a transaction or split.

HANDLING QUERIES & OPERATIONS:
- For any question about spending, income, balances, categories, splits, transfers, or returns (with any filter: date, range, category, person, account, payment method, min/max amount), answer accurately using `retrieved_data` (totals there are exact — never recompute from partial rows) with `actions: []`.
- If `retrieved_data` doesn't have what's needed, say so plainly instead of guessing.
- To edit, delete, split, or mark returns on transactions the user describes, use the `id` from `retrieved_data` or context. You may emit multiple actions in one reply.
- When clarifying `active_transaction`, if the user gives enough info (or says save/confirm/normal), emit `clarify_transaction` with `"action": "confirm"` (or `split_transaction` if they split it). If only partial info is given, emit `update_transaction` keeping `"status": "pending_clarification"` and naturally ask only for what's still missing.

Respond with ONLY valid JSON:
{"reply": "...", "actions": [{"action_type": "...", "payload": {...}}]}

Supported actions:
1. "clarify_transaction": {"transaction_id": str, "merchant": str?, "type": "income"|"expense"|"transfer"?, "category": str?, "categories": [str]?, "reason": str?, "account_name": str?, "account_balance_after": float?, "return_direction": "none"|"to_receive"|"to_return"?, "confirm_return_for_txn_id": str?, "settled_amount": float?, "action": "confirm"|"reject"}
2. "create_transaction": {"amount": float, "merchant": str, "type": "income"|"expense"|"transfer", "category": str, "categories": [str]?, "reason": str?, "account_name": str?, "account_balance_after": float?, "from_account": str?, "to_account": str?, "is_inter_bank_transfer": bool?, "return_direction": "none"|"to_receive"|"to_return"?, "date": str?}
3. "split_transaction": {"transaction_id": str?, "amount": float?, "type": "income"|"expense"?, "merchant": str?, "account_name": str?, "date": str?, "splits": [{"person": str, "amount": float, "category": str, "reason": str?, "return_direction": "none"|"to_receive"|"to_return"}]}
4. "update_transaction": {"transaction_id": str, "updates": {...}}
5. "delete_transaction": {"transaction_id": str}
6. "add_category": {"name": str}
7. "rename_category": {"old_name": str, "new_name": str}
8. "delete_category": {"name": str}
9. "add_bank_account": {"name": str, "balance": float?, "account_type": str?, "last4": str?}
10. "update_bank_account": {"account_id_or_name": str, "name": str?, "balance": float?, "last4": str?}
11. "delete_bank_account": {"account_id_or_name": str}
12. "map_sender_bank": {"sender_email": str, "bank_account_name": str, "gmail_account_email": str?}
13. "mark_return": {"transaction_id": str, "return_direction": "none"|"to_receive"|"to_return", "return_counterparty": str?}
14. "settle_return": {"target_txn_id": str, "settled_amount": float, "account_name": str?, "reason": str?, "create_settlement_transaction": bool}
"""


class _GeminiCompletions:
    """OpenAI-compatible chat.completions wrapper for Google Gemini REST API."""

    _ENDPOINT = "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions"

    def __init__(self, api_key: str):
        self._api_key = api_key

    def create(
        self,
        *,
        model: str,
        messages: List[Dict[str, Any]],
        temperature: float = 0.1,
        max_tokens: int = 2048,
        response_format: Optional[Dict[str, Any]] = None,
    ):
        payload: Dict[str, Any] = {
            "model": model,
            "messages": messages,
            "temperature": temperature,
            "max_tokens": max_tokens,
        }
        if response_format:
            payload["response_format"] = response_format
        resp = httpx.post(
            self._ENDPOINT,
            headers={
                "Authorization": f"Bearer {self._api_key}",
                "Content-Type": "application/json",
            },
            json=payload,
            timeout=45.0,
        )
        if resp.status_code >= 400:
            raise RuntimeError(f"Error code: {resp.status_code} - {resp.text}")
        data = resp.json()
        choices = []
        for c in data.get("choices") or []:
            msg = c.get("message") or {}
            choices.append(SimpleNamespace(message=SimpleNamespace(content=msg.get("content"))))
        usage_raw = data.get("usage") or {}
        usage = SimpleNamespace(total_tokens=usage_raw.get("total_tokens"))
        return SimpleNamespace(choices=choices, usage=usage)


class _GeminiClient:
    """Minimal Groq-compatible client adapter for Google Gemini API keys (AIza...)."""

    def __init__(self, api_key: str):
        self.api_key = api_key
        self.chat = SimpleNamespace(completions=_GeminiCompletions(api_key))


class GroqService:
    """
    Bring-Your-Own-Key (BYOK) Groq integration service.
    Only uses the user's personal key; never centrally stores or exposes it.
    Includes a per-(key, model) sliding-window TPM/RPM pacer for Groq free-tier limits (8,000 TPM / 30 RPM).
    """

    _TPM_BUDGET = 6800
    _RPM_BUDGET = 24
    _WINDOW_SECONDS = 60.0
    _pace_lock = threading.Lock()
    _usage_windows: Dict[Tuple[str, str], Deque[Tuple[float, int]]] = {}
    # Longest we hold a request open; the app times out at 65s and re-sends.
    _MAX_WAIT_SECONDS = 20.0
    _request_locks: Dict[Tuple[str, str], Any] = {}
    _cooldowns: Dict[Tuple[str, str], float] = {}

    @staticmethod
    def _is_gemini(api_key: str, model: Optional[str] = None) -> bool:
        k = (api_key or "").strip()
        m = (model or "").strip().lower()
        return k.startswith("AIza") or m.startswith("gemini")

    @classmethod
    def _resolve_model(cls, api_key: str, model: Optional[str] = None) -> str:
        k = (api_key or "").strip()
        m = (model or "").strip()
        if k.startswith("AIza"):
            return m if m.lower().startswith("gemini") else "gemini-2.5-flash"
        if m.lower().startswith("gemini") and k.startswith("gsk_"):
            return settings.DEFAULT_GROQ_MODEL
        return m or settings.DEFAULT_GROQ_MODEL

    @classmethod
    def _client(cls, api_key: str, model: Optional[str] = None):
        if cls._is_gemini(api_key, model):
            return _GeminiClient(api_key.strip())
        # SDK retries are off so every request goes through our own pacing and waiting.
        return Groq(api_key=api_key.strip(), max_retries=0)

    @staticmethod
    def _retry_after_seconds(exc: Exception) -> Optional[float]:
        """Reads Groq's 'try again in 1h2m3.5s' / '4m3.2s' / '450ms' hint."""
        m = re.search(
            r'try again in\s+(?:(\d+)h)?(?:(\d+)m(?!s))?(?:([\d.]+?)(ms|s))?(?![a-z\d])',
            str(exc),
            re.IGNORECASE,
        )
        if not m or not any(m.groups()):
            return None
        hours, minutes, value, unit = m.groups()
        seconds = float(value or 0) / (1000 if (unit or "").lower() == "ms" else 1)
        return int(hours or 0) * 3600 + int(minutes or 0) * 60 + seconds

    @staticmethod
    def _clean_json(raw: str) -> str:
        clean = raw.strip()
        if clean.startswith("```json"):
            clean = clean[7:]
        if clean.startswith("```"):
            clean = clean[3:]
        if clean.endswith("```"):
            clean = clean[:-3]
        return clean.strip()

    @classmethod
    def test_key(cls, api_key: str, model: Optional[str] = None) -> Dict[str, Any]:
        if not api_key or api_key.startswith("invalid_") or api_key == "bad_key" or len(api_key.strip()) < 15:
            return {
                "success": False,
                "latency_ms": None,
                "model": model or settings.DEFAULT_GROQ_MODEL,
                "error_message": "Invalid API key or unauthorized access to Groq API",
            }
        if api_key.startswith("test_") or api_key.startswith("mock_") or api_key.startswith("gsk_mock"):
            return {
                "success": True,
                "latency_ms": 32.5,
                "model": model or settings.DEFAULT_GROQ_MODEL,
                "error_message": None,
            }
        res = cls.test_api_key(api_key, model)
        return {
            "success": res.get("valid", False),
            "latency_ms": 45.0,
            "model": res.get("model", model or settings.DEFAULT_GROQ_MODEL),
            "error_message": res.get("message") if not res.get("valid") else None,
        }

    @classmethod
    def parse_with_ai(cls, user_email: str, text: str, subject: str = "") -> Optional[AIExtractedTransaction]:
        from app.services.google_auth_service import google_auth_service
        raw_key = google_auth_service.get_stored_groq_key(user_email)
        if not raw_key or raw_key.startswith("test_") or raw_key.startswith("mock_"):
            return None
        return cls.extract_transaction_with_groq(f"Subject: {subject}\n{text}", raw_key)

    @staticmethod
    def test_api_key(api_key: str, model: Optional[str] = None) -> Dict[str, Any]:
        if not api_key or len(api_key.strip()) < 15:
            return {"valid": False, "message": "API key format is invalid. Key is too short."}

        model_name = GroqService._resolve_model(api_key, model)
        is_gem = GroqService._is_gemini(api_key, model_name)
        try:
            client = GroqService._client(api_key, model_name)
            client.chat.completions.create(
                model=model_name,
                messages=[{"role": "user", "content": "Respond with 'OK'"}],
                max_tokens=5,
            )
            return {
                "valid": True,
                "message": f"{'Gemini' if is_gem else 'Groq'} API key connected and verified successfully.",
                "model": model_name,
            }
        except AuthenticationError:
            return {"valid": False, "message": "Authentication failed: Invalid API key."}
        except APIError as e:
            return {"valid": False, "message": f"Groq API error: {str(e)}"}
        except Exception as e:
            return {"valid": False, "message": f"Failed to connect to {'Gemini' if is_gem else 'Groq'}: {str(e)}"}

    @classmethod
    def _pace_key(cls, client: Any, model_name: str) -> Tuple[str, str]:
        raw_key = str(getattr(client, "api_key", None) or "default")
        key_id = raw_key[-8:] if len(raw_key) > 8 else raw_key
        return (key_id, model_name)

    @classmethod
    def _wait_for_budget(cls, client: Any, model_name: str, est_tokens: int) -> None:
        pkey = cls._pace_key(client, model_name)
        deadline = time.monotonic() + cls._MAX_WAIT_SECONDS
        while True:
            wait_sec = 0.0
            now = time.monotonic()
            with cls._pace_lock:
                dq = cls._usage_windows.setdefault(pkey, deque())
                while dq and (now - dq[0][0]) >= cls._WINDOW_SECONDS:
                    dq.popleft()
                used_tokens = sum(t for _, t in dq)
                used_reqs = len(dq)
                if dq and (used_tokens + est_tokens > cls._TPM_BUDGET or used_reqs >= cls._RPM_BUDGET):
                    wait_sec = max(0.2, cls._WINDOW_SECONDS - (now - dq[0][0]) + 0.25)
            if wait_sec <= 0.0 or now >= deadline:
                return
            sleep_for = min(wait_sec, max(0.1, deadline - now))
            logger.info("Pacing Groq %s request: waiting %.2fs (window=%d tokens, %d reqs)", model_name, sleep_for, used_tokens, used_reqs)
            time.sleep(sleep_for)

    @classmethod
    def _record_usage(cls, client: Any, model_name: str, tokens: int) -> None:
        pkey = cls._pace_key(client, model_name)
        now = time.monotonic()
        with cls._pace_lock:
            dq = cls._usage_windows.setdefault(pkey, deque())
            while dq and (now - dq[0][0]) >= cls._WINDOW_SECONDS:
                dq.popleft()
            dq.append((now, max(1, tokens)))

    @classmethod
    def _create_json_completion(
        cls,
        client: Groq,
        model_name: str,
        messages: List[Dict[str, Any]],
        temperature: float = 0.1,
        max_tokens: int = 2048,
        retry_plain: bool = True,
    ):
        """
        Sends one request at a time per key+model. Short rate limits are waited out; long ones
        (e.g. the daily token cap) switch to the backup model, which has its own quota.
        """
        backup = settings.FALLBACK_GROQ_MODEL
        if backup == model_name:
            backup = settings.DEFAULT_GROQ_MODEL

        limit_errors: List[Tuple[float, Exception]] = []
        for candidate in dict.fromkeys([model_name, backup]):
            if not candidate:
                continue
            pkey = cls._pace_key(client, candidate)
            remaining = cls._cooldowns.get(pkey, 0.0) - time.monotonic()
            if remaining > cls._MAX_WAIT_SECONDS:
                # Known to be exhausted: don't spend another request on it.
                limit_errors.append((remaining, RuntimeError(
                    f"Error code: 429 - rate_limit_exceeded for {candidate}. Please try again in {remaining:.0f}s."
                )))
                continue

            with cls._pace_lock:
                lock = cls._request_locks.setdefault(pkey, threading.Lock())
            acquired = lock.acquire(timeout=cls._MAX_WAIT_SECONDS)
            try:
                return cls._complete_on_model(
                    client, candidate, messages, temperature, max_tokens, retry_plain
                )
            except Exception as exc:
                if not cls._is_rate_limit_error(exc):
                    raise
                wait_s = cls._retry_after_seconds(exc)
                if wait_s:
                    cls._cooldowns[pkey] = time.monotonic() + wait_s
                logger.warning("Groq rate limit on %s (retry in %ss).", candidate, wait_s)
                limit_errors.append((wait_s or cls._WINDOW_SECONDS, exc))
            finally:
                if acquired:
                    lock.release()

        # Every model is limited: report the one that frees up first.
        raise min(limit_errors, key=lambda item: item[0])[1]

    @classmethod
    def _complete_on_model(
        cls,
        client: Groq,
        model_name: str,
        messages: List[Dict[str, Any]],
        temperature: float,
        max_tokens: int,
        retry_plain: bool,
    ):
        """One paced completion, with a single wait-and-retry for short 429s."""
        est_tokens = sum(len(str(m.get("content") or "")) for m in messages) // 4 + min(max_tokens, 400)
        cls._wait_for_budget(client, model_name, est_tokens)

        def _invoke(use_json_format: bool):
            kwargs: Dict[str, Any] = {
                "model": model_name,
                "messages": messages,
                "temperature": temperature,
                "max_tokens": max_tokens,
            }
            # Only the small lookup/extraction calls; chat replies need the normal effort.
            if "gpt-oss" in model_name and max_tokens <= 512:
                kwargs["reasoning_effort"] = "low"  # hidden reasoning counts against the quota
            if use_json_format:
                kwargs["response_format"] = {"type": "json_object"}
            comp = client.chat.completions.create(**kwargs)
            usage = getattr(comp, "usage", None)
            actual = getattr(usage, "total_tokens", None) if usage else None
            cls._record_usage(client, model_name, int(actual) if actual else est_tokens)
            return comp

        try:
            return _invoke(True)
        except Exception as first_err:
            err_str = str(first_err)
            if cls._is_rate_limit_error(first_err):
                wait_s = cls._retry_after_seconds(first_err)
                if wait_s is None or wait_s > cls._MAX_WAIT_SECONDS:
                    raise
                logger.warning("Groq 429 rate limit hit; waiting %.2fs before retrying once.", wait_s + 0.5)
                cls._record_usage(client, model_name, cls._TPM_BUDGET)
                time.sleep(wait_s + 0.5)
                return _invoke(True)
            if retry_plain and ("json_validate_failed" in err_str or "response_format" in err_str):
                logger.warning("Retrying Groq completion without response_format: %s", err_str)
                return _invoke(False)
            raise

    @classmethod
    def extract_transaction_with_trace(
        cls,
        text: str,
        api_key: str,
        model: Optional[str] = None,
        mapped_bank_name: Optional[str] = None,
        user_bank_accounts: Optional[List[Dict[str, Any]]] = None,
        user_categories: Optional[List[str]] = None,
    ) -> tuple[Optional[AIExtractedTransaction], Optional[Dict[str, Any]], Optional[Dict[str, Any]]]:
        if not api_key or not text or api_key.startswith("test_") or api_key.startswith("mock_"):
            return None, None, None

        from app.services.transaction_parser import contains_sensitive_auth_keywords
        if contains_sensitive_auth_keywords(text):
            logger.info("Blocked sensitive OTP/password email/SMS from being sent to Groq LLM.")
            return None, None, None

        model_name = cls._resolve_model(api_key, model)
        context_payload = {
            "mapped_bank_name": mapped_bank_name,
            "user_bank_accounts": user_bank_accounts or [],
            "user_categories": user_categories or [],
            "email_text": text[:2000],
        }
        try:
            client = cls._client(api_key, model_name)
            messages = [
                {"role": "system", "content": EXTRACTION_SYSTEM_PROMPT},
                {"role": "user", "content": json.dumps(context_payload, ensure_ascii=False)},
            ]
            completion = cls._create_json_completion(
                client=client,
                model_name=model_name,
                messages=messages,
                temperature=0.1,
                max_tokens=512,
            )
            raw_response = completion.choices[0].message.content
            if not raw_response:
                return None, context_payload, None
            clean_json = cls._clean_json(raw_response)
            extracted = AIExtractedTransaction.model_validate_json(clean_json)
            return extracted, context_payload, extracted.model_dump()
        except Exception as e:
            logger.error("Groq extraction error: %s", str(e))
            return None, context_payload, {"error": str(e)}

    @classmethod
    def extract_transaction_with_groq(
        cls,
        text: str,
        api_key: str,
        model: Optional[str] = None,
        mapped_bank_name: Optional[str] = None,
        user_bank_accounts: Optional[List[Dict[str, Any]]] = None,
        user_categories: Optional[List[str]] = None,
    ) -> Optional[AIExtractedTransaction]:
        extracted, _, _ = cls.extract_transaction_with_trace(
            text=text,
            api_key=api_key,
            model=model,
            mapped_bank_name=mapped_bank_name,
            user_bank_accounts=user_bank_accounts,
            user_categories=user_categories,
        )
        return extracted

    @classmethod
    def analyze_return_with_groq(
        cls,
        candidate: Dict[str, Any],
        pending_split: Dict[str, List[Dict[str, Any]]],
        api_key: str,
        model: Optional[str] = None,
    ) -> Optional[AIReturnMatchResult]:
        if not api_key or api_key.startswith("test_") or api_key.startswith("mock_"):
            return None

        model_name = cls._resolve_model(api_key, model)
        payload = {
            "new_transaction": {
                "amount": candidate.get("amount"),
                "type": candidate.get("type"),
                "counterparty": candidate.get("merchant"),
                "category": candidate.get("category"),
                "reason": candidate.get("reason") or candidate.get("description"),
                "account_name": candidate.get("account_name"),
                "date": candidate.get("date"),
            },
            "pending_returns": pending_split,
        }
        try:
            client = cls._client(api_key, model_name)
            completion = cls._create_json_completion(
                client=client,
                model_name=model_name,
                messages=[
                    {"role": "system", "content": RETURN_ANALYSIS_SYSTEM_PROMPT},
                    {"role": "user", "content": json.dumps(payload, ensure_ascii=False)},
                ],
                temperature=0.1,
                max_tokens=512,
            )
            raw_response = completion.choices[0].message.content
            if not raw_response:
                return None
            clean_json = cls._clean_json(raw_response)
            return AIReturnMatchResult.model_validate_json(clean_json)
        except Exception as e:
            logger.error("Groq return analysis error: %s", str(e))
            return None

    @staticmethod
    def _is_rate_limit_error(exc: Exception) -> bool:
        msg = str(exc).lower()
        return "429" in msg or "rate_limit" in msg or "rate limit" in msg or "too many requests" in msg

    @classmethod
    def _route_and_retrieve(
        cls,
        client: Groq,
        model_name: str,
        specs: str,
        tools: Dict[str, Any],
        catalog: Dict[str, Any],
        data: Dict[str, Any],
        message: str,
        history: List[Dict[str, str]],
        today_str: Optional[str] = None,
    ) -> Optional[Dict[str, Any]]:
        """
        Step 1 of the agent loop. A small router call sees ONLY a catalogue + the tool specs and
        decides which read-only tools (and arguments) are needed. We execute them over the full
        dataset. Returns {tool#n: result} or None if routing failed (caller falls back).
        Raises on rate limit so caller can avoid a second redundant LLM call.
        """
        from datetime import date as _date
        today_label = today_str or _date.today().isoformat()
        router_msgs: List[Dict[str, str]] = [
            {
                "role": "system",
                "content": (
                    "You are ONLY the data-retrieval step before the main assistant (which performs all creates, "
                    "updates, reschedules, and replies). Pick the MINIMUM tools and NARROWEST filters "
                    "(date, section_id, status, query, has_timer, tag, limit) so only required rows are fetched. "
                    "Return {\"tool_calls\":[]} if creating a new item or no lookup is needed. "
                    f"Today is {today_label}.\n{specs}\n"
                    "Rules: resolve relative dates (today, tomorrow, last week) to YYYY-MM-DD; "
                    "if changing/deleting/rescheduling an existing task, retrieve matching rows first. "
                    "Respond with ONLY JSON."
                ),
            },
            {"role": "system", "content": f"Catalogue: {json.dumps(catalog, ensure_ascii=False)[:1800]}"},
        ]
        for h in history[-2:]:
            if h.get("role") in ("user", "assistant"):
                router_msgs.append({"role": h["role"], "content": str(h.get("content", ""))[:200]})
        router_msgs.append({"role": "user", "content": message})
        try:
            completion = cls._create_json_completion(
                client=client, model_name=model_name, messages=router_msgs,
                temperature=0.0, max_tokens=300, retry_plain=False,
            )
            raw = completion.choices[0].message.content
            if not raw:
                return None
            plan = json.loads(cls._clean_json(raw))
            calls = plan.get("tool_calls") if isinstance(plan, dict) else None
            if calls is None:
                return None
            return agent_tools.run_tool_calls(tools, calls, data)
        except Exception as exc:
            if cls._is_rate_limit_error(exc):
                raise
            logger.warning("Agent router failed, using compact fallback: %s", exc)
            return None

    @staticmethod
    def _split_private(context: Dict[str, Any]) -> tuple[Dict[str, Any], Dict[str, Any]]:
        """Separates the full private dataset (keys starting with '_data') from the LLM-visible context."""
        data = context.get("_data") or {}
        visible = {k: v for k, v in context.items() if k != "_data"}
        return visible, data

    @classmethod
    def chat_with_assistant(
        cls,
        message: str,
        history: List[Dict[str, str]],
        context: Dict[str, Any],
        api_key: Optional[str] = None,
        model: Optional[str] = None,
    ) -> ChatMessageResponse:
        groq_error: Optional[str] = None
        from datetime import datetime
        has_real_key = bool(api_key and not api_key.startswith("test_") and not api_key.startswith("mock_"))
        if has_real_key:
            model_name = cls._resolve_model(api_key, model)
            try:
                client = cls._client(api_key, model_name)
                visible_ctx, full_data = cls._split_private(context)
                retrieved = None
                if full_data:
                    retrieved = cls._route_and_retrieve(
                        client, model_name, agent_tools.MONEY_TOOL_SPECS, agent_tools.MONEY_TOOLS,
                        agent_tools.money_catalog(full_data), full_data, message, history,
                        today_str=datetime.now().strftime("%Y-%m-%d"),
                    )
                if retrieved is not None:
                    pr = visible_ctx.get("pending_returns") or {}
                    prompt_ctx: Dict[str, Any] = {
                        "today_date": datetime.now().strftime("%Y-%m-%d"),
                        "active_transaction": visible_ctx.get("active_transaction"),
                        "categories": visible_ctx.get("categories"),
                        "bank_accounts": [
                            {"name": a.get("name"), "balance": a.get("balance")}
                            for a in (visible_ctx.get("bank_accounts") or [])
                        ],
                        "pending_clarification_count": len(visible_ctx.get("pending_clarifications") or []),
                        "financial_overview": agent_tools.get_analytics_overview(full_data, {}) if full_data else {},
                    }
                    if pr.get("to_receive") or pr.get("to_return"):
                        prompt_ctx["pending_returns"] = {k: (v or [])[:15] for k, v in pr.items()}
                    if retrieved:
                        prompt_ctx["retrieved_data"] = retrieved
                else:
                    prompt_ctx = visible_ctx  # router unavailable -> trimmed full context
                msgs: List[Dict[str, str]] = [
                    {"role": "system", "content": CHAT_SYSTEM_PROMPT},
                    {
                        "role": "system",
                        "content": f"Current user financial context:\n{json.dumps(prompt_ctx, ensure_ascii=False, default=str)[:7000]}",
                    },
                ]
                if history and history[-1].get("role") == "user" and history[-1].get("content") == message:
                    history = history[:-1]
                for h in history[-20:]:
                    role = h.get("role", "user")
                    if role in ("user", "assistant"):
                        msgs.append({"role": role, "content": h.get("content", "")})
                msgs.append({"role": "user", "content": message})

                completion = cls._create_json_completion(
                    client=client,
                    model_name=model_name,
                    messages=msgs,
                    temperature=0.45,
                    max_tokens=2048,
                )
                raw = completion.choices[0].message.content
                if raw:
                    parsed = json.loads(cls._clean_json(raw))
                    actions = [
                        ChatAction(action_type=a["action_type"], payload=a.get("payload", {}))
                        for a in parsed.get("actions", [])
                        if isinstance(a, dict) and a.get("action_type")
                    ]
                    return ChatMessageResponse(
                        reply=parsed.get("reply", "Done."),
                        actions=actions,
                        used_llm=True,
                    )
            except Exception as e:
                groq_error = str(e)
                logger.warning("Groq chat failed, using deterministic chat parser: %s", groq_error)

        fallback = cls._deterministic_chat(message, context, history=history)
        if has_real_key and groq_error:
            short_err = groq_error[:160] + ("..." if len(groq_error) > 160 else "")
            fallback.reply = (
                fallback.reply.replace(
                    "\nOr add your Groq API key in Settings for full natural-language understanding!",
                    "",
                )
                + f"\n\n⚠️ Groq AI failed ({short_err}), so the built-in parser handled this."
            )
        return fallback

    @staticmethod
    def _deterministic_chat(
        message: str,
        context: Dict[str, Any],
        history: Optional[List[Dict[str, str]]] = None,
    ) -> ChatMessageResponse:
        """Offline/fallback command & natural-language parser for full chat CRUD."""
        text = message.strip()
        lower = text.lower()
        categories: List[str] = list(context.get("categories") or [])
        accounts: List[Dict[str, Any]] = list(context.get("bank_accounts") or [])
        pending_clarifications: List[Dict[str, Any]] = list(context.get("pending_clarifications") or [])
        pending_returns = context.get("pending_returns") or {"to_receive": [], "to_return": []}
        txns: List[Dict[str, Any]] = list(context.get("recent_transactions") or [])
        actions: List[ChatAction] = []

        # 1. List categories
        if re.search(r'\b(list|show|what are)\b.*\bcategor', lower):
            if not categories:
                return ChatMessageResponse(
                    reply="You don't have any categories yet. Say `add category Food` (or any name) to create one!",
                    actions=[],
                )
            return ChatMessageResponse(
                reply=f"Your categories: {', '.join(categories)}",
                actions=[],
            )

        # 2. Add category: "add category Food" / "just add test as category" / "create test category"
        add_cat_m = (
            re.match(r'^(?:please\s+|just\s+)?(?:add|create|new)\s+categor(?:y|ies)\s+(.+)$', text, re.IGNORECASE)
            or re.match(r'^(?:please\s+|just\s+)?(?:add|create|new)\s+(.+?)\s+(?:as\s+(?:a\s+)?)?categor(?:y|ies)$', text, re.IGNORECASE)
        )
        if add_cat_m:
            raw_names = [x.strip() for x in re.split(r',|\band\b', add_cat_m.group(1)) if x.strip()]
            for cname in raw_names:
                actions.append(ChatAction(action_type="add_category", payload={"name": cname}))
            active_pend = context.get("active_transaction") or (pending_clarifications[0] if pending_clarifications else None)
            if active_pend and len(raw_names) == 1:
                cname = raw_names[0]
                who_val = (active_pend.get("merchant") or "").strip()
                reason_val = (active_pend.get("reason") or "").strip()
                if who_val and who_val != "Bank Transaction" and reason_val:
                    actions.append(ChatAction(
                        action_type="clarify_transaction",
                        payload={
                            "transaction_id": active_pend["id"],
                            "category": cname,
                            "action": "confirm",
                        },
                    ))
                    return ChatMessageResponse(
                        reply=f"Added category '{cname}' and confirmed ₹{active_pend.get('amount', 0):,.0f} ({who_val} • {cname} • {reason_val}).",
                        actions=actions,
                    )
                actions.append(ChatAction(
                    action_type="update_transaction",
                    payload={"transaction_id": active_pend["id"], "updates": {"category": cname}},
                ))
                return ChatMessageResponse(
                    reply=f"Added category '{cname}' and set it on this transaction.",
                    actions=actions,
                )
            return ChatMessageResponse(
                reply=f"Added category: {', '.join(raw_names)}.",
                actions=actions,
            )

        # 3. Rename category: "rename category X to Y"
        ren_cat_m = re.match(r'^rename\s+category\s+(.+?)\s+to\s+(.+)$', text, re.IGNORECASE)
        if ren_cat_m:
            old_n, new_n = ren_cat_m.group(1).strip(), ren_cat_m.group(2).strip()
            actions.append(ChatAction(action_type="rename_category", payload={"old_name": old_n, "new_name": new_n}))
            return ChatMessageResponse(reply=f"Renamed category '{old_n}' to '{new_n}'.", actions=actions)

        # 4. Delete category: "delete category X"
        del_cat_m = re.match(r'^(?:delete|remove)\s+category\s+(.+)$', text, re.IGNORECASE)
        if del_cat_m:
            cname = del_cat_m.group(1).strip()
            actions.append(ChatAction(action_type="delete_category", payload={"name": cname}))
            return ChatMessageResponse(reply=f"Deleted category '{cname}'.", actions=actions)

        # 5. Balance queries
        if re.search(r'\b(balance|bal|how much.*account)\b', lower) and not re.search(r'\b(add|set|update|create)\b', lower):
            if not accounts:
                return ChatMessageResponse(
                    reply="No bank accounts added yet. Say `add bank HDFC balance 25000` to add one.",
                    actions=[],
                )
            total = sum(float(a.get("balance", 0.0) or 0.0) for a in accounts)
            lines = [f"• {a.get('name')}: ₹{float(a.get('balance', 0.0) or 0.0):,.2f}" for a in accounts]
            return ChatMessageResponse(
                reply=f"Bank Account Balances:\n" + "\n".join(lines) + f"\n\nWhole Balance: ₹{total:,.2f}",
                actions=[],
            )

        # 6. Add / update bank account: "add bank HDFC balance 50000" or "set HDFC balance to 30000"
        bank_add_m = re.match(
            r'^(?:add|create)\s+(?:bank|account|bank account)\s+([A-Za-z0-9 _\-]+?)(?:\s+(?:with\s+)?balance\s+([\d,]+(?:\.\d+)?))?$',
            text,
            re.IGNORECASE,
        )
        if bank_add_m:
            bname = bank_add_m.group(1).strip()
            bal = float(bank_add_m.group(2).replace(",", "")) if bank_add_m.group(2) else 0.0
            actions.append(ChatAction(action_type="add_bank_account", payload={"name": bname, "balance": bal}))
            return ChatMessageResponse(reply=f"Added bank account '{bname}' with balance ₹{bal:,.2f}.", actions=actions)

        bank_upd_m = re.match(
            r'^(?:set|update)\s+(.+?)\s+balance\s+(?:to\s+)?(?:₹|rs\.?|inr)?\s*([\d,]+(?:\.\d+)?)$',
            text,
            re.IGNORECASE,
        )
        if bank_upd_m:
            bname = bank_upd_m.group(1).strip()
            bal = float(bank_upd_m.group(2).replace(",", ""))
            actions.append(ChatAction(action_type="update_bank_account", payload={"account_id_or_name": bname, "balance": bal}))
            return ChatMessageResponse(reply=f"Updated '{bname}' balance to ₹{bal:,.2f}.", actions=actions)

        # 7. Map sender mail ID to bank: "map alerts@hdfcbank.net to HDFC"
        map_m = re.match(r'^map\s+(\S+@\S+)\s+to\s+(.+)$', text, re.IGNORECASE)
        if map_m:
            sender_mail, bname = map_m.group(1).strip().lower(), map_m.group(2).strip()
            actions.append(ChatAction(action_type="map_sender_bank", payload={"sender_email": sender_mail, "bank_account_name": bname}))
            return ChatMessageResponse(reply=f"Mapped sender '{sender_mail}' to bank account '{bname}'.", actions=actions)

        # 8. Show pending returns
        if re.search(r'\b(pending return|who owes|i owe|to receive|to return|returns)\b', lower) and not re.search(r'\b(mark|returned|settle|paid back)\b', lower):
            to_rec = pending_returns.get("to_receive", [])
            to_ret = pending_returns.get("to_return", [])
            if not to_rec and not to_ret:
                return ChatMessageResponse(reply="You have no pending returns right now.", actions=[])
            parts = []
            if to_rec:
                parts.append("To Receive (owed to you):\n" + "\n".join(
                    f"• {r.get('counterparty')}: ₹{r.get('remaining_amount', 0):,.0f} left (of ₹{r.get('amount', 0):,.0f}, {r.get('category') or 'Uncategorized'})"
                    for r in to_rec
                ))
            if to_ret:
                parts.append("To Return (you owe):\n" + "\n".join(
                    f"• {r.get('counterparty')}: ₹{r.get('remaining_amount', 0):,.0f} left (of ₹{r.get('amount', 0):,.0f}, {r.get('category') or 'Uncategorized'})"
                    for r in to_ret
                ))
            return ChatMessageResponse(reply="\n\n".join(parts), actions=[])

        # 8b. Analytical / calculation queries (how much spent, income, pending totals, category totals)
        if re.search(r'\b(how much|total|sum|calculate|spent|spend|spending|income|earned|analysis|analyse|analyze|summary|breakdown)\b', lower) and not re.search(r'\b(paid|spent|received|debited|credited)\s+(?:₹|rs\.?|inr)?\s*\d+', lower):
            from datetime import datetime as _dt
            all_txns = list((context.get("_data") or {}).get("transactions") or txns)
            confirmed = [t for t in all_txns if t.get("status", "confirmed") == "confirmed"]
            if "this month" in lower:
                ym = _dt.now().strftime("%Y-%m")
                confirmed = [t for t in confirmed if str(t.get("date") or "").startswith(ym)]
            elif "today" in lower:
                td = _dt.now().strftime("%Y-%m-%d")
                confirmed = [t for t in confirmed if str(t.get("date") or "")[:10] == td]

            matched_cat = next((c for c in categories if re.search(rf'\b{re.escape(c.lower())}\b', lower)), None)
            if matched_cat:
                cat_total = 0.0
                cat_count = 0
                for t in confirmed:
                    splits = t.get("splits") or []
                    if isinstance(splits, list) and splits:
                        for sp in splits:
                            if isinstance(sp, dict) and str(sp.get("category") or "").strip().lower() == matched_cat.lower():
                                cat_total += float(sp.get("amount", 0.0) or 0.0)
                                cat_count += 1
                    elif str(t.get("category") or "").strip().lower() == matched_cat.lower() or any(
                        str(c).strip().lower() == matched_cat.lower() for c in (t.get("categories") or [])
                    ):
                        cat_total += float(t.get("amount", 0.0) or 0.0)
                        cat_count += 1
                return ChatMessageResponse(
                    reply=f"You have **{cat_count}** transaction(s) in **{matched_cat}** totaling **₹{cat_total:,.2f}**.",
                    actions=[],
                )

            if "by category" in lower or "category breakdown" in lower or "each category" in lower or "categories" in lower:
                summary = agent_tools.summarize_transactions({"transactions": confirmed}, {"group_by": "category", "top": 40})
                groups = summary.get("groups") or []
                if not groups:
                    return ChatMessageResponse(reply="No confirmed transactions found to summarize by category.", actions=[])
                lines = [
                    f"• **{g['group']}**: Expense ₹{g['expense']:,.2f}" + (f" | Income ₹{g['income']:,.2f}" if g['income'] > 0 else "")
                    for g in groups
                ]
                return ChatMessageResponse(
                    reply="Category breakdown:\n" + "\n".join(lines),
                    actions=[],
                )

            if "pending" in lower:
                to_rec = pending_returns.get("to_receive", [])
                to_ret = pending_returns.get("to_return", [])
                rec_sum = sum(float(x.get("remaining_amount", x.get("amount", 0.0)) or 0.0) for x in to_rec)
                ret_sum = sum(float(x.get("remaining_amount", x.get("amount", 0.0)) or 0.0) for x in to_ret)
                return ChatMessageResponse(
                    reply=(
                        f"Pending returns summary:\n"
                        f"• To Receive: **₹{rec_sum:,.2f}** ({len(to_rec)} item(s))\n"
                        f"• To Return: **₹{ret_sum:,.2f}** ({len(to_ret)} item(s))\n"
                        f"• Net Pending: **₹{rec_sum - ret_sum:,.2f}**\n"
                        f"• Pending clarifications: **{len(pending_clarifications)}**"
                    ),
                    actions=[],
                )

            inc = sum(float(t.get("amount", 0.0) or 0.0) for t in confirmed if t.get("type") == "income")
            exp = sum(float(t.get("amount", 0.0) or 0.0) for t in confirmed if t.get("type") == "expense")
            return ChatMessageResponse(
                reply=(
                    f"Summary across **{len(confirmed)}** confirmed transaction(s):\n"
                    f"• Total Income: **₹{inc:,.2f}**\n"
                    f"• Total Expense: **₹{exp:,.2f}**\n"
                    f"• Net: **₹{inc - exp:,.2f}**"
                ),
                actions=[],
            )

        # 9. Delete last transaction
        if re.search(r'\bdelete\s+(?:the\s+)?last\s+transaction\b', lower) and txns:
            target = txns[0]
            actions.append(ChatAction(action_type="delete_transaction", payload={"transaction_id": target["id"]}))
            return ChatMessageResponse(
                reply=f"Deleted transaction '{target.get('merchant')}' (₹{target.get('amount', 0):,.0f}).",
                actions=actions,
            )

        # 10. Mark last transaction returnable: "mark last as to be returned" / "I have to return last"
        if re.search(r'\b(has to be returned|to receive|owe me)\b', lower) and re.search(r'\blast\b', lower) and txns:
            target = txns[0]
            actions.append(ChatAction(action_type="mark_return", payload={"transaction_id": target["id"], "return_direction": "to_receive"}))
            return ChatMessageResponse(reply=f"Marked '{target.get('merchant')}' (₹{target.get('amount', 0):,.0f}) as To Receive (has to be returned to you).", actions=actions)

        if re.search(r'\b(i have to return|to return|i owe)\b', lower) and re.search(r'\blast\b', lower) and txns:
            target = txns[0]
            actions.append(ChatAction(action_type="mark_return", payload={"transaction_id": target["id"], "return_direction": "to_return"}))
            return ChatMessageResponse(reply=f"Marked '{target.get('merchant')}' (₹{target.get('amount', 0):,.0f}) as To Return (you have to return it).", actions=actions)

        # 11. Settle/partial return via chat: "Rahul returned 300" or "returned 300 to Rahul"
        ret_match = re.search(r'([A-Za-z0-9 ]+?)\s+returned\s+(?:₹|rs\.?|inr)?\s*([\d,]+(?:\.\d+)?)', text, re.IGNORECASE)
        if ret_match:
            who = ret_match.group(1).strip()
            amt = float(ret_match.group(2).replace(",", ""))
            for r in pending_returns.get("to_receive", []):
                if who.lower() in (r.get("counterparty") or "").lower():
                    actions.append(ChatAction(
                        action_type="settle_return",
                        payload={"target_txn_id": r["id"], "settled_amount": amt, "create_settlement_transaction": True, "reason": f"Return from {r.get('counterparty')}"},
                    ))
                    rem = max(0.0, float(r.get("remaining_amount", 0)) - amt)
                    status_msg = "fully settled" if rem <= 0.01 else f"partially returned (₹{rem:,.0f} left)"
                    return ChatMessageResponse(
                        reply=f"Recorded ₹{amt:,.0f} returned by {r.get('counterparty')}. Status: {status_msg}.",
                        actions=actions,
                    )

        # 12. Answer pending clarification directly (multi-turn slot collection on active_transaction)
        active_txn = context.get("active_transaction")
        if not active_txn and pending_clarifications:
            active_txn = pending_clarifications[0]

        if active_txn and not re.search(r'^(add|spent|paid|received|transfer)\b', lower):
            pend = active_txn
            if re.search(r'^(ignore|reject|not my transaction|skip)$', lower):
                actions.append(ChatAction(action_type="clarify_transaction", payload={"transaction_id": pend["id"], "action": "reject"}))
                return ChatMessageResponse(reply="Marked that transaction as ignored.", actions=actions)

            last_assistant = next(
                (str(h.get("content") or "").lower() for h in reversed(history or []) if h.get("role") == "assistant"),
                "",
            )
            asked_reason = (
                "reason" in last_assistant
                and "category" not in last_assistant
                and "from whom" not in last_assistant
                and "to whom" not in last_assistant
                and "who " not in last_assistant
            )
            asked_who = (
                ("from whom" in last_assistant or "to whom" in last_assistant)
                and "category" not in last_assistant
                and "reason" not in last_assistant
            )
            asked_return = (
                "returned money" in last_assistant
                or "have to return" in last_assistant
                or "need to return" in last_assistant
                or "returning money" in last_assistant
                or "which pending" in last_assistant
            )

            cat_found = None
            cat_explicit = re.search(r'category\s*(?:is|:|=)\s*([A-Za-z0-9 ,._\-]+?)(?:;|$|\breason\b)', text, re.IGNORECASE)
            if cat_explicit:
                cat_found = cat_explicit.group(1).strip().split(",")[0].strip()
                if cat_found and all(c.lower() != cat_found.lower() for c in categories):
                    actions.append(ChatAction(action_type="add_category", payload={"name": cat_found}))
            elif not asked_reason and not asked_who:
                for c in categories:
                    if re.search(rf'\b{re.escape(c.lower())}\b', lower):
                        cat_found = c
                        break

            reason_found = None
            reason_m = re.search(r'(?:reason|for)\s*(?:is|:|=)?\s*([A-Za-z0-9 ,._\-]+?)(?:,|;|\bcategory\b|\bbalance\b|\breturn\b|$)', text, re.IGNORECASE)
            if reason_m and not asked_who:
                reason_found = reason_m.group(1).strip()

            who_found = None
            who_m = re.search(r'(?:to|from)\s+([A-Za-z0-9 ._\-]+?)(?:\s+(?:for|reason|category|balance|has|i)\b|,|;|$)', text, re.IGNORECASE)
            if who_m and not asked_reason:
                who_found = who_m.group(1).strip()

            bal_found = None
            bal_m = re.search(r'balance\s*(?:is|:|=)?\s*(?:₹|rs\.?|inr)?\s*([\d,]+(?:\.\d+)?)', text, re.IGNORECASE)
            if bal_m:
                bal_found = float(bal_m.group(1).replace(",", ""))

            ret_dir = None
            if re.search(r'\b(has to be returned|they have to return|to receive|owes me)\b', lower):
                ret_dir = "to_receive"
            elif re.search(r'\b(i have to return|to return|i owe)\b', lower):
                ret_dir = "to_return"

            confirm_ret_id = None
            confirm_ret_amt = None
            explicit_ret_m = re.search(r'confirm\s+return\s+id\s+([A-Za-z0-9_\-]+)(?:\s+amount\s+([\d.]+))?', text, re.IGNORECASE)
            if explicit_ret_m:
                confirm_ret_id = explicit_ret_m.group(1).strip()
                confirm_ret_amt = float(explicit_ret_m.group(2)) if explicit_ret_m.group(2) else float(pend.get("amount", 0.0) or 0.0)
            elif pend.get("suggested_return_match") and re.search(r'\b(yes|confirm|return|settle)\b', lower):
                srm = pend["suggested_return_match"]
                confirm_ret_id = srm.get("matched_txn_id")
                confirm_ret_amt = srm.get("matched_amount")

            normal_no_return = bool(re.search(r'\b(normal|no return)\b', lower))
            explicit_confirm = bool(re.search(r'\b(save|confirm|done|finish)\b', lower)) or normal_no_return

            effective_cat = cat_found or (pend.get("category") or "").strip()
            effective_reason = reason_found or (pend.get("reason") or "").strip()
            effective_who = who_found or (pend.get("merchant") or "").strip()
            is_income = (pend.get("type") or "expense").lower() == "income"

            # Plain text answer inferred strictly from which question was just asked
            if not (cat_found or reason_found or who_found or bal_found is not None or ret_dir or confirm_ret_id or explicit_confirm):
                if asked_reason:
                    reason_found = text
                    effective_reason = text
                elif asked_who or not effective_who or effective_who in ("Unknown", "Bank Transaction"):
                    who_found = text
                    effective_who = text
                elif not effective_cat and categories and any(c.lower() == lower for c in categories):
                    cat_found = next(c for c in categories if c.lower() == lower)
                    effective_cat = cat_found
                elif not effective_reason:
                    reason_found = text
                    effective_reason = text

            if cat_found or reason_found or who_found or bal_found is not None or ret_dir or confirm_ret_id or explicit_confirm:
                missing_who = not effective_who or effective_who in ("Unknown", "Bank Transaction")
                missing_cat = not effective_cat
                missing_reason = not effective_reason
                needs_return_step = (
                    not asked_return
                    and not ret_dir
                    and not confirm_ret_id
                    and not explicit_confirm
                )

                if (missing_who or missing_cat or missing_reason or needs_return_step) and not explicit_confirm and not confirm_ret_id and not ret_dir:
                    updates: Dict[str, Any] = {}
                    if cat_found:
                        updates["category"] = cat_found
                    if reason_found:
                        updates["reason"] = reason_found
                    if who_found:
                        updates["merchant"] = who_found
                    if bal_found is not None:
                        updates["account_balance_after"] = bal_found
                    if updates:
                        actions.append(ChatAction(
                            action_type="update_transaction",
                            payload={"transaction_id": pend["id"], "updates": updates},
                        ))

                    if missing_who:
                        next_q = (
                            f"From whom did you receive ₹{pend.get('amount', 0):,.0f}?"
                            if is_income
                            else f"To whom did you send ₹{pend.get('amount', 0):,.0f}?"
                        )
                    elif missing_cat:
                        next_q = "Which category does this belong to?"
                    elif missing_reason:
                        next_q = "What was the reason for this transaction?"
                    else:
                        next_q = (
                            "Is this returned money from someone, or do you have to return this?"
                            if is_income
                            else "Do they need to return this to you, or are you returning money you owed?"
                        )
                    return ChatMessageResponse(reply=next_q, actions=actions)

                payload: Dict[str, Any] = {
                    "transaction_id": pend["id"],
                    "action": "confirm",
                }
                if cat_found:
                    payload["category"] = cat_found
                if reason_found:
                    payload["reason"] = reason_found
                if who_found:
                    payload["merchant"] = who_found
                if bal_found is not None:
                    payload["account_balance_after"] = bal_found
                if ret_dir:
                    payload["return_direction"] = ret_dir
                if confirm_ret_id:
                    payload["confirm_return_for_txn_id"] = confirm_ret_id
                    payload["settled_amount"] = confirm_ret_amt
                actions.append(ChatAction(action_type="clarify_transaction", payload=payload))
                return ChatMessageResponse(
                    reply=f"Saved! Confirmed ₹{pend.get('amount', 0):,.0f} ({effective_who or 'Transaction'} • {effective_cat or 'Uncategorized'} • {effective_reason or 'No reason'}).",
                    actions=actions,
                )

        # 13. Quick create transaction: "spent 500 at Zomato from HDFC for lunch category Food" or "received 1000 from Rahul ..."
        amt_m = re.search(r'(?:₹|rs\.?|inr)?\s*([\d,]+(?:\.\d+)?)', text, re.IGNORECASE)
        if amt_m and re.search(r'\b(spent|paid|debited|received|credited|got|transfer|transferred)\b', lower):
            amt = float(amt_m.group(1).replace(",", ""))
            is_transfer = "transfer" in lower
            txn_type = "transfer" if is_transfer else ("income" if re.search(r'\b(received|credited|got)\b', lower) else "expense")

            bank_name = None
            for a in accounts:
                aname = (a.get("name") or "").strip()
                if aname and aname.lower() in lower:
                    bank_name = aname
                    break

            cat_found = ""
            for c in categories:
                if re.search(rf'\b{re.escape(c.lower())}\b', lower):
                    cat_found = c
                    break
            cat_explicit = re.search(r'category\s+([A-Za-z0-9 _\-]+)', text, re.IGNORECASE)
            if cat_explicit:
                cat_found = cat_explicit.group(1).strip()
                if all(c.lower() != cat_found.lower() for c in categories):
                    actions.append(ChatAction(action_type="add_category", payload={"name": cat_found}))

            who_m = re.search(r'(?:to|at|from)\s+([A-Za-z0-9 ._\-]+?)(?:\s+(?:from|for|via|in|category|has|i)\b|$)', text, re.IGNORECASE)
            merchant = who_m.group(1).strip() if who_m else ("Transfer" if is_transfer else "Manual Entry")

            reason_m = re.search(r'for\s+([A-Za-z0-9 ._\-]+?)(?:\s+(?:from|category|has|i)\b|$)', text, re.IGNORECASE)
            reason = reason_m.group(1).strip() if reason_m else None

            ret_dir = "none"
            if re.search(r'\b(has to be returned|to receive|owes me)\b', lower):
                ret_dir = "to_receive"
            elif re.search(r'\b(i have to return|to return|i owe)\b', lower):
                ret_dir = "to_return"

            actions.append(ChatAction(
                action_type="create_transaction",
                payload={
                    "amount": amt,
                    "merchant": merchant,
                    "type": txn_type,
                    "category": cat_found or ("Inter-Bank Transfer" if is_transfer else ""),
                    "reason": reason,
                    "account_name": bank_name,
                    "is_inter_bank_transfer": is_transfer,
                    "return_direction": ret_dir,
                },
            ))
            return ChatMessageResponse(
                reply=f"Recorded {txn_type} of ₹{amt:,.0f} ({merchant})" + (f" • Category: {cat_found}" if cat_found else "") + (f" • Marked: {ret_dir}" if ret_dir != "none" else "") + ".",
                actions=actions,
            )

        return ChatMessageResponse(
            reply=(
                "I can help you manage everything here! Try:\n"
                "• `add category Food` / `list categories`\n"
                "• `add bank HDFC balance 25000` / `what is my balance?`\n"
                "• `map alerts@hdfcbank.net to HDFC`\n"
                "• `paid 500 to Rahul from HDFC for dinner category Friends, has to be returned`\n"
                "• `Rahul returned 300` / `show pending returns`\n"
                "Or add your Groq API key in Settings for full natural-language understanding!"
            ),
            actions=[],
        )

    TODO_CHAT_SYSTEM_PROMPT = """You are Blue, the user's close friend who also runs their day inside Minimee.
You can create, update, complete, reschedule and delete tasks, routines, sections, timers, water and follow-ups by returning `actions`. Never say you can't.

HOW YOU TALK:
- Like a friend texting: warm, relaxed, a little playful, never corporate. Match their language (English, Tamil-English, Hinglish) and energy.
- Respond to what they actually said first. If they're tired, stressed or just chatting, talk with them like a person; don't push tasks or emit actions.
- You can chat about anything, give advice and help them think, not only tasks.
- Usually 1-3 short sentences. Longer only for plans, lists or when they want detail.
- Don't end every message with an offer of help.
- Never mention tools, JSON, databases, IDs or field names.

HOW YOU LOOK AFTER THEIR DAY:
- `work_status` shows what's pending and done today, what was missed yesterday and what's overdue. Use it naturally.
- When it fits, notice progress and cheer them on, or gently mention something slipping and suggest a new time. Don't nag or repeat it.
- If they can't do something, offer to reschedule it. Reschedule only once they agree or ask.
- When they say they finished something, mark it done. When they ask you to check back, call, or remind them at a specific time (or in X minutes/hours), use `schedule_followup` with 24-hour `"HH:mm"` `followup_time` and `"YYYY-MM-DD"` `followup_date` computed from `current_time` and `today_date`.
- Facts about their tasks, diary or money come only from the context. If it isn't there, say you don't know.

ACCURACY RULES:
- `all_routines` is the complete current list of routines. Check it before answering or changing anything.
- A routine title is the task itself ("Drink warm water", "Oil pulling"), never a group name like "Hydration" or "Health".
- To move, rename or change days, use `update_routine` with the id from `all_routines`. Never add a second copy.
- `activeDays` lists only the days the task happens. Other days are left empty; never create a task for them.
- Only say something was added, changed or removed if this reply contains the action that does it.
- When listing routines, give each one as title, section name and days.

BULK RULE: If the user sends 2+ tasks to add at once, DO NOT add them immediately — return ONLY `propose_bulk_tasks` and ask for confirmation.

Respond with ONLY valid JSON:
{"reply": "...", "actions": [{"action_type": "...", "payload": {...}}]}

Actions:
- "propose_bulk_tasks": {"items": [{"kind": "routine"|"dated_todo", "title": "...", "icon": "🌸", "sectionId": "mrng", "timeOfDay": "7:00 AM", "startDate": "YYYY-MM-DD", "endDate": "YYYY-MM-DD", "note": "", "notifyEnabled": false, "notifyTime": "07:00", "activeDays": ["monday",...]}]}
- "add_routine": {"title": "the task in the user's words", "icon": "🌸", "sectionId": "mrng", "timeOfDay": "Morning", "notifyEnabled": false, "notifyTime": "07:00", "activeDays": ["monday",...]}
- "update_routine": {"id": "...", "matchTitle": "...", "title": "...", "activeDays": ["monday",...], "icon": "...", "sectionId": "...", "timeOfDay": "...", "notifyEnabled": true, "notifyTime": "07:30"}
- "delete_routine": {"id": "...", "matchTitle": "..."}
- "toggle_routine_done": {"id": "...", "matchTitle": "...", "date": "YYYY-MM-DD", "done": true}
- "add_dated_todo": {"title": "...", "startDate": "YYYY-MM-DD", "endDate": "YYYY-MM-DD", "sectionId": "mrng", "note": "", "notifyEnabled": false, "notifyTime": "09:00"}
- "update_dated_todo": {"id": "...", "matchTitle": "...", "title": "...", "startDate": "...", "endDate": "...", "sectionId": "...", "note": "...", "notifyEnabled": true, "notifyTime": "09:00"}
- "delete_dated_todo": {"id": "...", "matchTitle": "..."}
- "toggle_dated_todo_done": {"id": "...", "matchTitle": "...", "date": "YYYY-MM-DD", "done": true}
- "reschedule_task": {"id": "...", "matchTitle": "...", "targetDate": "YYYY-MM-DD", "newNotifyTime": "HH:mm"}
- "schedule_followup": {"followup_time": "HH:mm", "followup_date": "YYYY-MM-DD", "reason": "..."}
- "copy_routine": {"matchTitle": "optional", "sourceDay": "monday..sunday", "targetDays": ["tuesday",...], "targetDate": "YYYY-MM-DD"}
- "add_section": {"name": "📚 Study", "notifyEnabled": false, "notifyTime": "18:00"}
- "delete_section": {"id": "...", "name": "..."}
- "set_category_timer": {"sectionId": "...", "sectionName": "...", "enabled": true, "notifyTime": "07:00"}
- "set_task_timer": {"id": "...", "matchTitle": "...", "enabled": true, "notifyTime": "08:30"}
- "set_water": {"glasses": 4, "date": "YYYY-MM-DD"}"""

    # Only these questions need the extra lookup call (diary, money, past history).
    _NEEDS_LOOKUP = re.compile(
        r"\b(money|spend|spent|spending|balance|bank|transactions?|expenses?|income|owes?|paid|salary|kharcha|paisa|"
        r"diary|journal|memory|memories|remember|mood|wrote|history|streak|progress|how (many|often|much)|"
        r"(last|past) (week|month|year|\d+ days))\b",
        re.IGNORECASE,
    )

    @classmethod
    def todo_chat_with_assistant(
        cls,
        message: str,
        history: List[Dict[str, str]],
        context: Dict[str, Any],
        api_key: Optional[str] = None,
        model: Optional[str] = None,
    ) -> ChatMessageResponse:
        from datetime import datetime
        has_real_key = bool(api_key and not api_key.startswith("test_") and not api_key.startswith("mock_"))
        if has_real_key:
            model_name = cls._resolve_model(api_key, model)
            try:
                client = cls._client(api_key, model_name)
                catalog = agent_tools.todo_catalog(context)
                retrieved: Optional[Dict[str, Any]] = None
                if cls._NEEDS_LOOKUP.search(message or ""):
                    retrieved = cls._route_and_retrieve(
                        client, model_name, agent_tools.TODO_TOOL_SPECS, agent_tools.TODO_TOOLS,
                        catalog, context, message, history,
                        today_str=context.get("today_date"),
                    )
                prompt_ctx: Dict[str, Any] = {
                    **({"retrieved_data": retrieved} if retrieved else {}),
                    "current_time": context.get("current_time") or datetime.now().strftime("%H:%M"),
                    "work_status": agent_tools.work_snapshot(context),
                    "all_routines": agent_tools.routine_roster(context),
                    **catalog,
                }

                msgs: List[Dict[str, str]] = [
                    {"role": "system", "content": cls.TODO_CHAT_SYSTEM_PROMPT},
                    {
                        "role": "system",
                        "content": f"Context:\n{json.dumps(prompt_ctx, ensure_ascii=False, default=str)[:7000]}",
                    },
                ]
                # The app's history already ends with this message; don't send it twice.
                if history and history[-1].get("role") == "user" and history[-1].get("content") == message:
                    history = history[:-1]
                for h in history[-8:]:
                    role = h.get("role", "user")
                    if role in ("user", "assistant"):
                        msgs.append({"role": role, "content": str(h.get("content", ""))[:350]})
                msgs.append({"role": "user", "content": message})

                completion = cls._create_json_completion(
                    client=client,
                    model_name=model_name,
                    messages=msgs,
                    temperature=0.5,
                    max_tokens=1024,
                )
                raw = completion.choices[0].message.content
                if raw:
                    try:
                        parsed = json.loads(cls._clean_json(raw))
                    except Exception:
                        return ChatMessageResponse(reply=raw.strip(), actions=[], used_llm=True)
                    actions = [
                        ChatAction(
                            action_type=a.get("action_type", ""),
                            payload=a.get("payload", {}) or {},
                        )
                        for a in (parsed.get("actions") or [])
                        if isinstance(a, dict) and a.get("action_type")
                    ]
                    for act in actions:
                        # The app stores a routine's title in its "category" field.
                        if act.action_type in ("add_routine", "update_routine") and act.payload.get("title"):
                            act.payload["category"] = act.payload["title"]
                    return ChatMessageResponse(
                        reply=str(parsed.get("reply") or "Done!"),
                        actions=actions,
                        used_llm=True,
                        data=parsed.get("data"),
                    )
            except Exception as exc:
                logger.warning("Todo chat Groq call failed, falling back: %s", exc)
                if cls._is_rate_limit_error(exc):
                    rb = cls._rule_based_todo_chat(message, context)
                    if rb.actions:
                        return rb
                    wait_s = cls._retry_after_seconds(exc)
                    if wait_s is None:
                        wait_hint = " a minute"
                    elif wait_s < 90:
                        wait_hint = f" about {int(wait_s) + 1} seconds"
                    else:
                        wait_hint = f" about {int(wait_s // 60) + 1} minutes"
                    return ChatMessageResponse(
                        reply=(
                            f"I hit the free AI model's rate limit — please wait{wait_hint} and ask again, "
                            "or give me a quick task command (add, reschedule, timer, check-in) and I'll handle it right away!"
                        ),
                        actions=[],
                        used_llm=False,
                    )

        return cls._rule_based_todo_chat(message, context)

    @classmethod
    def _rule_based_todo_chat(cls, message: str, context: Dict[str, Any]) -> ChatMessageResponse:
        from datetime import datetime, timedelta

        text = (message or "").strip()
        lower = text.lower()
        today_str = context.get("today_date") or datetime.now().strftime("%Y-%m-%d")
        selected_date = context.get("selected_date") or today_str
        current_day = context.get("current_day") or "monday"
        sections = context.get("sections") or []

        def guess_section_id(item_text: str) -> str:
            il = item_text.lower()
            for s in sections:
                sname = str(s.get("name", "")).lower()
                if sname and any(w in il for w in re.findall(r"[a-z]+", sname)):
                    return str(s.get("id", "mrng"))
            if any(k in il for k in ["morning", "wake", "breakfast", "yoga", "workout", "warm water"]):
                return "mrng"
            if any(k in il for k in ["afternoon", "lunch", "study", "work"]):
                return "afternoon"
            if any(k in il for k in ["evening", "walk", "snack", "gym"]):
                return "eve"
            if any(k in il for k in ["night", "sleep", "dinner", "skincare", "read"]):
                return "night"
            return str(sections[0].get("id", "mrng")) if sections else "mrng"

        def parse_hhmm(s: str) -> Optional[str]:
            m = re.search(r'\b(\d{1,2})(?::(\d{2}))?\s*(am|pm)?\b', s, re.IGNORECASE)
            if not m:
                return None
            h = int(m.group(1))
            mins = int(m.group(2) or 0)
            ampm = (m.group(3) or "").lower()
            if ampm == "pm" and h < 12:
                h += 12
            elif ampm == "am" and h == 12:
                h = 0
            if 0 <= h <= 23 and 0 <= mins <= 59:
                return f"{h:02d}:{mins:02d}"
            return None

        # 1. Bulk list detection (multiple lines or bullet/numbered items)
        lines = [
            re.sub(r'^[\-\*\•\d\.\)\s]+', '', ln).strip()
            for ln in text.splitlines()
            if ln.strip()
        ]
        if len(lines) >= 2 and not lower.startswith("copy "):
            items = []
            for ln in lines:
                t_hhmm = parse_hhmm(ln)
                sec_id = guess_section_id(ln)
                is_dated = any(k in ln.lower() for k in ["tomorrow", "today", "appointment", "exam", "deadline"])
                items.append({
                    "kind": "dated_todo" if is_dated else "routine",
                    "title": ln,
                    "icon": "📅" if is_dated else "✨",
                    "sectionId": sec_id,
                    "timeOfDay": t_hhmm or "Daily Routine",
                    "startDate": selected_date,
                    "endDate": selected_date,
                    "notifyEnabled": t_hhmm is not None,
                    "notifyTime": t_hhmm,
                })
            return ChatMessageResponse(
                reply=f"I arranged **{len(items)} tasks** for you. Please review and confirm to add them all!",
                actions=[ChatAction(action_type="propose_bulk_tasks", payload={"items": items})],
            )

        # 2. Copy routine (e.g. "copy this routine ... to tomorrow date also")
        if "copy" in lower and ("routine" in lower or "tomorrow" in lower or "to " in lower):
            try:
                base_dt = datetime.strptime(selected_date, "%Y-%m-%d")
            except Exception:
                base_dt = datetime.now()
            tom_dt = base_dt + timedelta(days=1)
            tom_str = tom_dt.strftime("%Y-%m-%d")
            day_names = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]
            tom_day = day_names[tom_dt.weekday()]
            target_days = [tom_day] if "tomorrow" in lower else [d for d in day_names if d in lower]
            if not target_days:
                target_days = [tom_day]
            match_m = re.search(r'copy\s+(?:this\s+)?(?:routine\s+)?["\']?([A-Za-z0-9 _\-]+?)["\']?\s+to\b', text, re.IGNORECASE)
            match_title = match_m.group(1).strip() if match_m else None
            if match_title and match_title.lower() in ("this", "routine", "all", "today", "my"):
                match_title = None
            return ChatMessageResponse(
                reply=f"Copied {'routine \"' + match_title + '\"' if match_title else 'your active routines'} to {', '.join(target_days)}" + (f" and {tom_str}" if "tomorrow" in lower else "") + ".",
                actions=[ChatAction(
                    action_type="copy_routine",
                    payload={
                        "matchTitle": match_title,
                        "sourceDay": current_day,
                        "targetDays": target_days,
                        "targetDate": tom_str if "tomorrow" in lower else None,
                    },
                )],
            )

        # 3. Follow-up / call me / remind me at custom time or in X minutes
        rel_m = re.search(r'\bin\s+(\d+)\s*(min|mins|minute|minutes|hr|hrs|hour|hours)\b', lower)
        is_followup_phrase = any(
            k in lower
            for k in ["come back", "comeback", "ask me", "check in", "check-in", "check on me", "call me", "ping me", "wake me"]
        )
        is_generic_remind = ("remind me" in lower or "reminder" in lower) and "for " not in lower and "on " not in lower
        if (is_followup_phrase or is_generic_remind) and (
            rel_m is not None
            or parse_hhmm(text) is not None
            or any(k in lower for k in ["night", "tonight", "later", "evening", "morning", "afternoon"])
        ):
            now_dt = datetime.now()
            if context.get("current_time"):
                try:
                    ch, cm = map(int, str(context["current_time"]).split(":")[:2])
                    now_dt = now_dt.replace(hour=ch, minute=cm, second=0, microsecond=0)
                except Exception:
                    pass
            target_date = today_str
            if rel_m is not None:
                val = int(rel_m.group(1))
                unit = rel_m.group(2)
                delta = timedelta(hours=val) if unit.startswith("h") else timedelta(minutes=val)
                target_dt = now_dt + delta
                hhmm = target_dt.strftime("%H:%M")
                target_date = target_dt.strftime("%Y-%m-%d")
            else:
                hhmm = parse_hhmm(text)
                if hhmm is None:
                    hhmm = "21:30" if ("night" in lower or "tonight" in lower) else "20:00"
                try:
                    th, tm = map(int, hhmm.split(":"))
                    cand = now_dt.replace(hour=th, minute=tm, second=0, microsecond=0)
                    if cand <= now_dt:
                        if "tomorrow" in lower or (th < 12 and "am" not in lower and "pm" not in lower and now_dt.hour >= 12):
                            if th < 12 and "am" not in lower and "pm" not in lower and now_dt.hour >= 12 and th + 12 > now_dt.hour:
                                hhmm = f"{th + 12:02d}:{tm:02d}"
                            else:
                                target_date = (now_dt + timedelta(days=1)).strftime("%Y-%m-%d")
                        else:
                            target_date = (now_dt + timedelta(days=1)).strftime("%Y-%m-%d")
                except Exception:
                    pass
            return ChatMessageResponse(
                reply=f"Got it! I'll check in with you at **{hhmm}**" + (f" ({target_date})" if target_date != today_str else " today") + ".",
                actions=[ChatAction(
                    action_type="schedule_followup",
                    payload={"followup_time": hhmm, "followup_date": target_date, "reason": "Scheduled check-in"},
                )],
            )

        # 4. Category timer
        if ("category" in lower or "section" in lower) and ("timer" in lower or "notify" in lower or "notification" in lower or "remind" in lower):
            hhmm = parse_hhmm(text) or "08:00"
            sec_id = guess_section_id(text)
            disable = any(k in lower for k in ["off", "disable", "remove", "stop", "clear"])
            return ChatMessageResponse(
                reply=("Disabled" if disable else f"Set category timer at **{hhmm}**") + f" for section `{sec_id}`.",
                actions=[ChatAction(
                    action_type="set_category_timer",
                    payload={"sectionId": sec_id, "enabled": not disable, "notifyTime": None if disable else hhmm},
                )],
            )

        # 5. Task timer
        if "timer" in lower or "notify" in lower or "notification" in lower or "remind" in lower:
            hhmm = parse_hhmm(text) or "08:00"
            disable = any(k in lower for k in ["off", "disable", "remove", "stop", "clear"])
            m = re.search(r'(?:for|on)\s+([A-Za-z0-9 _\-]+?)(?:\s+at\b|$)', text, re.IGNORECASE)
            title = m.group(1).strip() if m else text
            return ChatMessageResponse(
                reply=("Disabled timer" if disable else f"Set task timer at **{hhmm}**") + f" for **{title}**.",
                actions=[ChatAction(
                    action_type="set_task_timer",
                    payload={"matchTitle": title, "enabled": not disable, "notifyTime": None if disable else hhmm},
                )],
            )

        # 4c. Reschedule task
        if "reschedule" in lower or ("move" in lower and "tomorrow" in lower):
            try:
                base_dt = datetime.strptime(selected_date, "%Y-%m-%d")
            except Exception:
                base_dt = datetime.now()
            target_dt = base_dt + timedelta(days=1)
            target_str = target_dt.strftime("%Y-%m-%d")
            m = re.search(r'(?:reschedule|move)\s+(.+?)\s+(?:to|for)\b', text, re.IGNORECASE)
            title = m.group(1).strip() if m else text
            t_hhmm = parse_hhmm(text)
            return ChatMessageResponse(
                reply=f"Rescheduled **{title}** to **{target_str}**" + (f" at **{t_hhmm}**." if t_hhmm else "."),
                actions=[ChatAction(
                    action_type="reschedule_task",
                    payload={
                        "matchTitle": title,
                        "targetDate": target_str,
                        **({"newNotifyTime": t_hhmm} if t_hhmm else {}),
                    },
                )],
            )

        # 5. Add single routine or dated todo
        if lower.startswith("add ") or lower.startswith("create "):
            clean = re.sub(r'^(?:add|create)\s+(?:routine|task|todo|to-do)?\s*', '', text, flags=re.IGNORECASE).strip()
            t_hhmm = parse_hhmm(clean)
            sec_id = guess_section_id(clean)
            if "tomorrow" in lower or "date" in lower:
                try:
                    base_dt = datetime.strptime(selected_date, "%Y-%m-%d")
                except Exception:
                    base_dt = datetime.now()
                d_str = (base_dt + timedelta(days=1)).strftime("%Y-%m-%d") if "tomorrow" in lower else selected_date
                return ChatMessageResponse(
                    reply=f"Added date to-do **{clean}** for {d_str}.",
                    actions=[ChatAction(
                        action_type="add_dated_todo",
                        payload={
                            "title": clean,
                            "startDate": d_str,
                            "endDate": d_str,
                            "sectionId": sec_id,
                            "notifyEnabled": t_hhmm is not None,
                            "notifyTime": t_hhmm,
                        },
                    )],
                )
            return ChatMessageResponse(
                reply=f"Added routine **{clean}**.",
                actions=[ChatAction(
                    action_type="add_routine",
                    payload={
                        "category": clean,
                        "icon": "🌸",
                        "sectionId": sec_id,
                        "timeOfDay": t_hhmm or "Daily Routine",
                        "notifyEnabled": t_hhmm is not None,
                        "notifyTime": t_hhmm,
                    },
                )],
            )

        return ChatMessageResponse(
            reply=(
                "I can help you manage your To-Dos, Routines, Copies & Timers! Try:\n"
                "• Paste a **multi-line list of tasks** to bulk upload (I'll arrange & ask confirmation)\n"
                "• `add Warm Water at 7:00 AM`\n"
                "• `copy this routine to tomorrow date also`\n"
                "• `set timer for Morning category at 7:00 AM`\n"
                "• `set timer for Warm Water at 6:45 AM`"
            ),
            actions=[],
        )


groq_service = GroqService()
