"""
Read-only retrieval tools for the Minimee chat agents.

Flow: a cheap "router" LLM call sees only a compact catalogue of what data exists plus the
tool specs, and replies with the tool calls it needs. We execute those tools over the FULL
dataset and hand only the retrieved rows to the answering LLM. This keeps every request small
(important for free Groq keys) while still letting the assistant answer about *any* data.
"""
from __future__ import annotations

from collections import defaultdict
from datetime import date, datetime, timedelta
from typing import Any, Callable, Dict, List, Optional

MAX_ROWS = 40

MONEY_TOOL_SPECS = """Tools (read-only). Reply {"tool_calls":[{"tool":"<name>","args":{...}}]} using only what the question needs; use [] if no data is needed.
- search_transactions {query?, type?: income|expense|transfer, category?, account?, status?: confirmed|pending_clarification|rejected, min_amount?, max_amount?, date_from?: YYYY-MM-DD, date_to?: YYYY-MM-DD, sort?: date_desc|date_asc|amount_desc|amount_asc, limit?: int<=40}
- summarize_transactions {group_by: category|merchant|account|month|day|type, type?, category?, account?, date_from?, date_to?, top?: int}
- get_balances {}
- list_categories {}
- get_pending_clarifications {}
- get_pending_returns {}
- get_transaction {id}
- list_mail_accounts {}"""

TODO_TOOL_SPECS = """Tools (read-only). Reply {"tool_calls":[{"tool":"<name>","args":{...}}]} using only what the question needs; use [] if no data is needed.
- list_sections {}
- list_routines {section_id?, query?, day?: monday..sunday}
- list_dated_todos {query?, section_id?, date_from?: YYYY-MM-DD, date_to?: YYYY-MM-DD, date?: YYYY-MM-DD}
- get_day_plan {date?: YYYY-MM-DD}  (routines for that weekday + dated to-dos active that day)"""


def _f(v: Any, default: float = 0.0) -> float:
    try:
        return float(v)
    except (TypeError, ValueError):
        return default


def _d(v: Any) -> Optional[str]:
    s = str(v or "").strip()
    return s[:10] if len(s) >= 10 else (s or None)


def _slim_txn(t: Dict[str, Any]) -> Dict[str, Any]:
    keys = (
        "id", "date", "time", "amount", "type", "merchant", "category", "reason",
        "account_name", "status", "return_direction", "remaining_amount",
        "account_balance_after", "source",
    )
    return {k: t.get(k) for k in keys if t.get(k) not in (None, "")}


# ---------------------------------------------------------------- money tools
def _filter_txns(txns: List[Dict[str, Any]], a: Dict[str, Any]) -> List[Dict[str, Any]]:
    q = str(a.get("query") or "").strip().lower()
    typ = str(a.get("type") or "").strip().lower()
    cat = str(a.get("category") or "").strip().lower()
    acc = str(a.get("account") or "").strip().lower()
    status = str(a.get("status") or "").strip().lower()
    lo, hi = a.get("min_amount"), a.get("max_amount")
    d_from, d_to = _d(a.get("date_from")), _d(a.get("date_to"))
    out = []
    for t in txns:
        if not status and t.get("status") == "rejected":
            continue
        if status and str(t.get("status") or "").lower() != status:
            continue
        if typ and str(t.get("type") or "").lower() != typ:
            continue
        if cat and cat not in str(t.get("category") or "").lower() and cat not in " ".join(
            str(c).lower() for c in (t.get("categories") or [])
        ):
            continue
        if acc and acc not in str(t.get("account_name") or "").lower():
            continue
        amt = _f(t.get("amount"))
        if lo is not None and amt < _f(lo):
            continue
        if hi is not None and amt > _f(hi):
            continue
        dt = _d(t.get("date"))
        if d_from and dt and dt < d_from:
            continue
        if d_to and dt and dt > d_to:
            continue
        if q:
            hay = " ".join(str(t.get(k) or "") for k in ("merchant", "reason", "category", "description", "account_name")).lower()
            if q not in hay:
                continue
        out.append(t)
    return out


def search_transactions(data: Dict[str, Any], a: Dict[str, Any]) -> Dict[str, Any]:
    rows = _filter_txns(data.get("transactions", []), a)
    sort = str(a.get("sort") or "date_desc")
    if sort.startswith("amount"):
        rows.sort(key=lambda t: _f(t.get("amount")), reverse=sort.endswith("desc"))
    else:
        rows.sort(key=lambda t: f"{t.get('date') or ''} {t.get('time') or ''}", reverse=sort != "date_asc")
    try:
        limit = max(1, min(int(a.get("limit") or 15), MAX_ROWS))
    except (TypeError, ValueError):
        limit = 15
    return {
        "total_matches": len(rows),
        "total_income": round(sum(_f(t.get("amount")) for t in rows if t.get("type") == "income"), 2),
        "total_expense": round(sum(_f(t.get("amount")) for t in rows if t.get("type") == "expense"), 2),
        "rows": [_slim_txn(t) for t in rows[:limit]],
    }


def summarize_transactions(data: Dict[str, Any], a: Dict[str, Any]) -> Dict[str, Any]:
    rows = _filter_txns(data.get("transactions", []), a)
    group = str(a.get("group_by") or "category").lower()

    def key(t: Dict[str, Any]) -> str:
        if group == "merchant":
            return str(t.get("merchant") or "Unknown")
        if group == "account":
            return str(t.get("account_name") or "Unknown")
        if group == "month":
            return (_d(t.get("date")) or "????-??")[:7]
        if group == "day":
            return _d(t.get("date")) or "unknown"
        if group == "type":
            return str(t.get("type") or "unknown")
        return str(t.get("category") or "Uncategorized")

    agg: Dict[str, Dict[str, float]] = defaultdict(lambda: {"count": 0, "income": 0.0, "expense": 0.0})
    for t in rows:
        g = agg[key(t)]
        g["count"] += 1
        if t.get("type") == "income":
            g["income"] += _f(t.get("amount"))
        elif t.get("type") == "expense":
            g["expense"] += _f(t.get("amount"))
    items = [{"group": k, **{m: round(v, 2) if m != "count" else int(v) for m, v in g.items()}} for k, g in agg.items()]
    items.sort(key=lambda x: x["expense"] + x["income"], reverse=True)
    try:
        top = max(1, min(int(a.get("top") or 15), MAX_ROWS))
    except (TypeError, ValueError):
        top = 15
    return {"group_by": group, "transactions_considered": len(rows), "groups": items[:top]}


def get_balances(data: Dict[str, Any], a: Dict[str, Any]) -> Dict[str, Any]:
    accs = data.get("bank_accounts", [])
    return {
        "accounts": [{"name": x.get("name"), "balance": x.get("balance"), "last4": x.get("last4")} for x in accs],
        "total_balance": round(sum(_f(x.get("balance")) for x in accs), 2),
    }


def list_categories(data: Dict[str, Any], a: Dict[str, Any]) -> Dict[str, Any]:
    return {"categories": data.get("categories", [])}


def get_pending_clarifications(data: Dict[str, Any], a: Dict[str, Any]) -> Dict[str, Any]:
    rows = [t for t in data.get("transactions", []) if t.get("status") == "pending_clarification"]
    return {"count": len(rows), "rows": [_slim_txn(t) for t in rows[:MAX_ROWS]]}


def get_pending_returns(data: Dict[str, Any], a: Dict[str, Any]) -> Dict[str, Any]:
    return data.get("pending_returns") or {"to_receive": [], "to_return": []}


def get_transaction(data: Dict[str, Any], a: Dict[str, Any]) -> Dict[str, Any]:
    tid = str(a.get("id") or "")
    t = next((x for x in data.get("transactions", []) if str(x.get("id")) == tid), None)
    return _slim_txn(t) if t else {"error": f"transaction {tid} not found"}


def list_mail_accounts(data: Dict[str, Any], a: Dict[str, Any]) -> Dict[str, Any]:
    out = []
    for m in data.get("mail_accounts", []) or []:
        out.append({
            "email": m.get("email"),
            "enabled": m.get("enabled"),
            "senders": [
                {"email": s.get("email"), "bank": s.get("bank_account_name"), "enabled": s.get("enabled")}
                for s in (m.get("senders") or [])
            ],
        })
    return {"mail_accounts": out}


MONEY_TOOLS: Dict[str, Callable[[Dict[str, Any], Dict[str, Any]], Dict[str, Any]]] = {
    "search_transactions": search_transactions,
    "summarize_transactions": summarize_transactions,
    "get_balances": get_balances,
    "list_categories": list_categories,
    "get_pending_clarifications": get_pending_clarifications,
    "get_pending_returns": get_pending_returns,
    "get_transaction": get_transaction,
    "list_mail_accounts": list_mail_accounts,
}


def money_catalog(data: Dict[str, Any]) -> Dict[str, Any]:
    txns = [t for t in data.get("transactions", []) if t.get("status") != "rejected"]
    dates = sorted(d for d in (_d(t.get("date")) for t in txns) if d)
    return {
        "transaction_count": len(txns),
        "date_range": [dates[0], dates[-1]] if dates else None,
        "pending_clarification_count": sum(1 for t in txns if t.get("status") == "pending_clarification"),
        "bank_accounts": [x.get("name") for x in data.get("bank_accounts", [])],
        "categories": data.get("categories", []),
    }


# ----------------------------------------------------------------- todo tools
_DAYS = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]


def _slim_routine(r: Dict[str, Any]) -> Dict[str, Any]:
    keys = ("id", "section_id", "category", "icon", "notify_enabled", "notify_time", "schedule")
    return {k: r.get(k) for k in keys if r.get(k) not in (None, "")}


def list_sections(data: Dict[str, Any], a: Dict[str, Any]) -> Dict[str, Any]:
    return {"sections": data.get("sections", [])}


def list_routines(data: Dict[str, Any], a: Dict[str, Any]) -> Dict[str, Any]:
    sec = str(a.get("section_id") or "")
    q = str(a.get("query") or "").lower()
    day = str(a.get("day") or "").lower()
    rows = []
    for r in data.get("routines", []):
        if sec and str(r.get("section_id") or r.get("sectionId") or "") != sec:
            continue
        if q and q not in str(r).lower():
            continue
        if day and isinstance(r.get("schedule"), dict) and day not in r["schedule"]:
            continue
        rows.append(_slim_routine(r))
    return {"count": len(rows), "routines": rows[:MAX_ROWS]}


def _todo_active_on(t: Dict[str, Any], day: str) -> bool:
    s = _d(t.get("start_date") or t.get("startDate")) or ""
    e = _d(t.get("end_date") or t.get("endDate")) or s
    return bool(s) and s <= day <= (e or s)


def list_dated_todos(data: Dict[str, Any], a: Dict[str, Any]) -> Dict[str, Any]:
    sec = str(a.get("section_id") or "")
    q = str(a.get("query") or "").lower()
    d_from, d_to, on = _d(a.get("date_from")), _d(a.get("date_to")), _d(a.get("date"))
    rows = []
    for t in data.get("dated_todos", []):
        if sec and str(t.get("section_id") or t.get("sectionId") or "") != sec:
            continue
        if q and q not in str(t).lower():
            continue
        s = _d(t.get("start_date") or t.get("startDate")) or ""
        e = _d(t.get("end_date") or t.get("endDate")) or s
        if on and not (s <= on <= e):
            continue
        if d_from and e < d_from:
            continue
        if d_to and s > d_to:
            continue
        rows.append(t)
    return {"count": len(rows), "todos": rows[:MAX_ROWS]}


def get_day_plan(data: Dict[str, Any], a: Dict[str, Any]) -> Dict[str, Any]:
    day = _d(a.get("date")) or data.get("selected_date") or data.get("today_date") or date.today().isoformat()
    try:
        weekday = _DAYS[datetime.strptime(day, "%Y-%m-%d").weekday()]
    except ValueError:
        weekday = data.get("current_day") or "monday"
    routines = []
    for r in data.get("routines", []):
        sched = r.get("schedule") if isinstance(r.get("schedule"), dict) else {}
        entry = sched.get(weekday)
        if isinstance(entry, dict) and entry.get("isOff"):
            continue
        routines.append({**_slim_routine(r), "today": entry})
    todos = [t for t in data.get("dated_todos", []) if _todo_active_on(t, day)]
    return {"date": day, "weekday": weekday, "routines": routines[:MAX_ROWS], "dated_todos": todos[:MAX_ROWS]}


TODO_TOOLS: Dict[str, Callable[[Dict[str, Any], Dict[str, Any]], Dict[str, Any]]] = {
    "list_sections": list_sections,
    "list_routines": list_routines,
    "list_dated_todos": list_dated_todos,
    "get_day_plan": get_day_plan,
}


def todo_catalog(data: Dict[str, Any]) -> Dict[str, Any]:
    return {
        "today": data.get("today_date"),
        "selected_date": data.get("selected_date"),
        "current_day": data.get("current_day"),
        "sections": [{"id": s.get("id"), "name": s.get("name")} for s in data.get("sections", [])],
        "routine_count": len(data.get("routines", [])),
        "dated_todo_count": len(data.get("dated_todos", [])),
    }


def run_tool_calls(
    tools: Dict[str, Callable[[Dict[str, Any], Dict[str, Any]], Dict[str, Any]]],
    calls: Any,
    data: Dict[str, Any],
    max_calls: int = 4,
) -> Dict[str, Any]:
    """Executes validated tool calls; unknown tools/bad args are reported, never raised."""
    results: Dict[str, Any] = {}
    if not isinstance(calls, list):
        return results
    for i, c in enumerate(calls[:max_calls]):
        if not isinstance(c, dict):
            continue
        name = str(c.get("tool") or "")
        args = c.get("args") if isinstance(c.get("args"), dict) else {}
        fn = tools.get(name)
        key = f"{name}#{i + 1}"
        if fn is None:
            results[key] = {"error": f"unknown tool {name}"}
            continue
        try:
            results[key] = fn(data, args)
        except Exception as exc:  # defensive: a bad LLM arg must not break chat
            results[key] = {"error": str(exc)}
    return results
