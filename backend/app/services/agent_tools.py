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

MONEY_TOOL_SPECS = """Tools (read-only). Reply {"tool_calls":[{"tool":"<name>","args":{...}}]} using only what the question needs; use [] ONLY when creating/greeting with no data question.
- get_analytics_overview {date_from?: YYYY-MM-DD, date_to?: YYYY-MM-DD}  (exact totals: income, expense, net, category breakdown, bank balances, pending returns totals)
- search_transactions {query?, type?: income|expense|transfer, category?, account?, counterparty?, payment_method?, status?: confirmed|pending_clarification|rejected, return_direction?: to_receive|to_return|none, return_status?: pending|partial|settled|none, is_inter_bank_transfer?: bool, has_splits?: bool, split_person?, min_amount?, max_amount?, date?: YYYY-MM-DD, date_from?: YYYY-MM-DD, date_to?: YYYY-MM-DD, sort?: date_desc|date_asc|amount_desc|amount_asc, limit?: int<=40}
- summarize_transactions {group_by: category|merchant|account|month|day|type|payment_method, type?, category?, account?, counterparty?, payment_method?, date?: YYYY-MM-DD, date_from?, date_to?, top?: int}
- get_balances {}
- list_categories {}
- get_pending_clarifications {}
- get_pending_returns {}
- get_transaction {id}
- list_mail_accounts {}"""

TODO_TOOL_SPECS = """Tools (read-only). Reply {"tool_calls":[{"tool":"<name>","args":{...}}]} using the NARROWEST filters possible so minimal data is returned; [] if none needed.
Planner/Assistant:
- get_day_plan {date?: YYYY-MM-DD, section_id?, status?: done|pending|all, query?}
- get_pending_tasks {date?: YYYY-MM-DD, section_id?, query?}
- get_completion_summary {date_from?: YYYY-MM-DD, date_to?: YYYY-MM-DD, section_id?}
- list_sections {}
- list_routines {section_id?, query?, day?: monday..sunday, date?: YYYY-MM-DD, status?: done|pending|all, has_timer?: bool, limit?: int<=20}
- list_dated_todos {query?, section_id?, date?: YYYY-MM-DD, date_from?: YYYY-MM-DD, date_to?: YYYY-MM-DD, status?: done|pending|all, has_timer?: bool, sort?: date_asc|date_desc, limit?: int<=20}
- get_water_status {date?: YYYY-MM-DD}
- get_assistant_status {}  (morning/evening check-in & scheduled follow-up)
Diary & Finance (use only if user asks about memories/diary or money/spending/balances/returns):
- search_diary_entries {query?, date?: YYYY-MM-DD, date_from?: YYYY-MM-DD, date_to?: YYYY-MM-DD, mood?, tag?, limit?: int<=10}
- get_balances {}
- search_transactions {query?, type?: income|expense|transfer, category?, account?, date?: YYYY-MM-DD, date_from?: YYYY-MM-DD, date_to?: YYYY-MM-DD, min_amount?, max_amount?, sort?: date_desc|date_asc|amount_desc|amount_asc, limit?: int<=15}
- summarize_transactions {group_by: category|merchant|account|month|day|type, type?, category?, account?, date?: YYYY-MM-DD, date_from?: YYYY-MM-DD, date_to?: YYYY-MM-DD, top?: int}
- get_pending_returns {}
- get_pending_clarifications {}"""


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
        "id", "date", "time", "amount", "type", "merchant", "category", "categories", "reason",
        "account_name", "from_account", "to_account", "is_inter_bank_transfer", "payment_method",
        "status", "return_direction", "return_status", "return_counterparty", "remaining_amount",
        "account_balance_after", "source", "splits",
    )
    return {k: t.get(k) for k in keys if t.get(k) not in (None, "", [])}


# ---------------------------------------------------------------- money tools
def _filter_txns(txns: List[Dict[str, Any]], a: Dict[str, Any]) -> List[Dict[str, Any]]:
    q = str(a.get("query") or "").strip().lower()
    typ = str(a.get("type") or "").strip().lower()
    cat = str(a.get("category") or "").strip().lower()
    acc = str(a.get("account") or "").strip().lower()
    cp = str(a.get("counterparty") or "").strip().lower()
    pm = str(a.get("payment_method") or "").strip().lower()
    ret_dir = str(a.get("return_direction") or "").strip().lower()
    ret_st = str(a.get("return_status") or "").strip().lower()
    sp_person = str(a.get("split_person") or "").strip().lower()
    has_splits = a.get("has_splits")
    is_ibt = a.get("is_inter_bank_transfer")
    status = str(a.get("status") or "").strip().lower()
    lo, hi = a.get("min_amount"), a.get("max_amount")
    exact_d = _d(a.get("date"))
    d_from = exact_d or _d(a.get("date_from"))
    d_to = exact_d or _d(a.get("date_to"))
    out = []
    for t in txns:
        if not status and t.get("status") == "rejected":
            continue
        if status and str(t.get("status") or "").lower() != status:
            continue
        if typ and str(t.get("type") or "").lower() != typ:
            continue
        splits = t.get("splits") or []
        if has_splits is True and not splits:
            continue
        if has_splits is False and splits:
            continue
        if is_ibt is not None and bool(t.get("is_inter_bank_transfer")) != bool(is_ibt):
            continue
        if cat:
            in_main = cat in str(t.get("category") or "").lower() or cat in " ".join(
                str(c).lower() for c in (t.get("categories") or [])
            )
            in_splits = any(cat in str(sp.get("category") or "").lower() for sp in splits if isinstance(sp, dict))
            if not (in_main or in_splits):
                continue
        if acc:
            acc_hay = " ".join(str(t.get(k) or "") for k in ("account_name", "from_account", "to_account")).lower()
            if acc not in acc_hay:
                continue
        if cp:
            cp_hay = " ".join([
                str(t.get("merchant") or ""),
                str(t.get("return_counterparty") or ""),
                " ".join(str(sp.get("person") or "") for sp in splits if isinstance(sp, dict)),
            ]).lower()
            if cp not in cp_hay:
                continue
        if sp_person and not any(sp_person in str(sp.get("person") or "").lower() for sp in splits if isinstance(sp, dict)):
            continue
        if pm and pm not in str(t.get("payment_method") or "").lower():
            continue
        if ret_dir:
            main_match = str(t.get("return_direction") or "none").lower() == ret_dir
            split_match = any(str(sp.get("return_direction") or "none").lower() == ret_dir for sp in splits if isinstance(sp, dict))
            if not (main_match or split_match):
                continue
        if ret_st:
            main_match = str(t.get("return_status") or "none").lower() == ret_st
            split_match = any(str(sp.get("return_status") or "none").lower() == ret_st for sp in splits if isinstance(sp, dict))
            if not (main_match or split_match):
                continue
        amt = _f(t.get("amount"))
        if lo is not None and amt < _f(lo):
            continue
        if hi is not None and amt > _f(hi):
            continue
        dt = _d(t.get("date"))
        if d_from and (not dt or dt < d_from):
            continue
        if d_to and (not dt or dt > d_to):
            continue
        if q:
            split_hay = " ".join(
                f"{sp.get('person') or ''} {sp.get('category') or ''} {sp.get('reason') or sp.get('note') or ''}"
                for sp in splits if isinstance(sp, dict)
            )
            hay = " ".join([
                str(t.get(k) or "") for k in ("merchant", "reason", "category", "description", "account_name", "from_account", "to_account")
            ] + [split_hay]).lower()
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
        if group == "payment_method":
            return str(t.get("payment_method") or "UPI")
        return str(t.get("category") or "Uncategorized")

    agg: Dict[str, Dict[str, float]] = defaultdict(lambda: {"count": 0, "income": 0.0, "expense": 0.0})
    for t in rows:
        splits = t.get("splits") or []
        if group == "category" and isinstance(splits, list) and splits:
            for sp in splits:
                if not isinstance(sp, dict):
                    continue
                g = agg[str(sp.get("category") or t.get("category") or "Uncategorized")]
                g["count"] += 1
                if t.get("type") == "income":
                    g["income"] += _f(sp.get("amount"))
                elif t.get("type") == "expense":
                    g["expense"] += _f(sp.get("amount"))
            continue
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
    total_income = round(sum(_f(t.get("amount")) for t in rows if t.get("type") == "income"), 2)
    total_expense = round(sum(_f(t.get("amount")) for t in rows if t.get("type") == "expense"), 2)
    total_transfer = round(sum(_f(t.get("amount")) for t in rows if t.get("type") == "transfer" or t.get("is_inter_bank_transfer")), 2)
    return {
        "group_by": group,
        "transactions_considered": len(rows),
        "total_income": total_income,
        "total_expense": total_expense,
        "net": round(total_income - total_expense, 2),
        "total_transfers": total_transfer,
        "groups": items[:top],
    }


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
    pr = data.get("pending_returns") or {"to_receive": [], "to_return": []}
    to_rec = pr.get("to_receive") or []
    to_ret = pr.get("to_return") or []
    rec_total = round(sum(_f(x.get("remaining_amount", x.get("amount"))) for x in to_rec), 2)
    ret_total = round(sum(_f(x.get("remaining_amount", x.get("amount"))) for x in to_ret), 2)
    return {
        "count_to_receive": len(to_rec),
        "total_to_receive": rec_total,
        "count_to_return": len(to_ret),
        "total_to_return": ret_total,
        "net_pending": round(rec_total - ret_total, 2),
        "to_receive": to_rec,
        "to_return": to_ret,
    }


def get_analytics_overview(data: Dict[str, Any], a: Dict[str, Any]) -> Dict[str, Any]:
    rows = _filter_txns(data.get("transactions", []), a)
    confirmed = [t for t in rows if t.get("status", "confirmed") == "confirmed"]
    pending_clar = [t for t in rows if t.get("status") == "pending_clarification"]
    this_month = date.today().strftime("%Y-%m")
    month_rows = [t for t in confirmed if (_d(t.get("date")) or "").startswith(this_month)]

    total_income = round(sum(_f(t.get("amount")) for t in confirmed if t.get("type") == "income"), 2)
    total_expense = round(sum(_f(t.get("amount")) for t in confirmed if t.get("type") == "expense"), 2)
    month_income = round(sum(_f(t.get("amount")) for t in month_rows if t.get("type") == "income"), 2)
    month_expense = round(sum(_f(t.get("amount")) for t in month_rows if t.get("type") == "expense"), 2)

    cat_summary = summarize_transactions(
        {"transactions": confirmed},
        {"group_by": "category", "date_from": a.get("date_from"), "date_to": a.get("date_to"), "top": MAX_ROWS},
    )
    balances = get_balances(data, {})
    returns_info = get_pending_returns(data, {})
    return {
        "confirmed_count": len(confirmed),
        "pending_clarification_count": len(pending_clar),
        "overall": {"income": total_income, "expense": total_expense, "net": round(total_income - total_expense, 2)},
        "this_month": {"month": this_month, "income": month_income, "expense": month_expense, "net": round(month_income - month_expense, 2)},
        "by_category": cat_summary.get("groups", []),
        "bank_balances": balances,
        "pending_returns_summary": {
            "count_to_receive": returns_info["count_to_receive"],
            "total_to_receive": returns_info["total_to_receive"],
            "count_to_return": returns_info["count_to_return"],
            "total_to_return": returns_info["total_to_return"],
            "net_pending": returns_info["net_pending"],
        },
    }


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
    "get_analytics_overview": get_analytics_overview,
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


def _slim_routine(r: Dict[str, Any], include_schedule: bool = True) -> Dict[str, Any]:
    out = {
        "id": r.get("id"),
        "sectionId": r.get("sectionId") or r.get("section_id"),
        "category": r.get("category"),
        "icon": r.get("icon"),
        "notifyEnabled": r.get("notifyEnabled") if "notifyEnabled" in r else r.get("notify_enabled"),
        "notifyTime": r.get("notifyTime") or r.get("notify_time"),
    }
    if include_schedule and r.get("schedule"):
        out["schedule"] = r.get("schedule")
    return {k: v for k, v in out.items() if v not in (None, "")}


def _slim_dated_todo(t: Dict[str, Any]) -> Dict[str, Any]:
    out = {
        "id": t.get("id"),
        "title": t.get("title"),
        "sectionId": t.get("sectionId") or t.get("section_id"),
        "startDate": t.get("startDate") or t.get("start_date"),
        "endDate": t.get("endDate") or t.get("end_date"),
        "note": t.get("note"),
        "notifyEnabled": t.get("notifyEnabled") if "notifyEnabled" in t else t.get("notify_enabled"),
        "notifyTime": t.get("notifyTime") or t.get("notify_time"),
    }
    return {k: v for k, v in out.items() if v not in (None, "")}


def _is_routine_off(entry: Any) -> bool:
    if not isinstance(entry, dict):
        return False
    if entry.get("isOff") or entry.get("status") == "off":
        return True
    txt = str(entry.get("text") or "")
    return "❌" in txt or "—" in txt


def _resolve_day_and_weekday(data: Dict[str, Any], a: Dict[str, Any]) -> tuple[str, str]:
    day = _d(a.get("date")) or data.get("selected_date") or data.get("today_date") or date.today().isoformat()
    try:
        weekday = _DAYS[datetime.strptime(day, "%Y-%m-%d").weekday()]
    except ValueError:
        weekday = data.get("current_day") or "monday"
    return day, weekday


def list_sections(data: Dict[str, Any], a: Dict[str, Any]) -> Dict[str, Any]:
    return {"sections": data.get("sections", [])}


def list_routines(data: Dict[str, Any], a: Dict[str, Any]) -> Dict[str, Any]:
    sec = str(a.get("section_id") or "").strip()
    q = str(a.get("query") or "").strip().lower()
    day = str(a.get("day") or "").strip().lower()
    check_date = _d(a.get("date")) or data.get("selected_date") or data.get("today_date") or date.today().isoformat()
    status = str(a.get("status") or "all").strip().lower()
    has_timer = a.get("has_timer")
    try:
        limit = max(1, min(int(a.get("limit") or 20), 25))
    except (TypeError, ValueError):
        limit = 20
    logs = data.get("logs") or {}
    rows = []
    for r in data.get("routines", []):
        if sec and str(r.get("section_id") or r.get("sectionId") or "") != sec:
            continue
        if q and q not in str(r.get("category") or r.get("title") or "").lower():
            continue
        if has_timer is not None:
            enabled = bool(r.get("notifyEnabled") if "notifyEnabled" in r else r.get("notify_enabled"))
            if enabled != bool(has_timer):
                continue
        if day and isinstance(r.get("schedule"), dict):
            entry = r["schedule"].get(day)
            if entry is not None and _is_routine_off(entry):
                continue
        done = logs.get(f"{check_date}_routine_{r.get('id')}") is True
        if status == "done" and not done:
            continue
        if status == "pending" and done:
            continue
        item = _slim_routine(r, include_schedule=bool(day))
        if status != "all" or a.get("date"):
            item["done"] = done
        rows.append(item)
    return {"count": len(rows), "routines": rows[:limit]}


def _todo_active_on(t: Dict[str, Any], day: str) -> bool:
    s = _d(t.get("start_date") or t.get("startDate")) or ""
    e = _d(t.get("end_date") or t.get("endDate")) or s
    return bool(s) and s <= day <= (e or s)


def list_dated_todos(data: Dict[str, Any], a: Dict[str, Any]) -> Dict[str, Any]:
    sec = str(a.get("section_id") or "").strip()
    q = str(a.get("query") or "").strip().lower()
    d_from, d_to, on = _d(a.get("date_from")), _d(a.get("date_to")), _d(a.get("date"))
    check_date = on or data.get("selected_date") or data.get("today_date") or date.today().isoformat()
    status = str(a.get("status") or "all").strip().lower()
    has_timer = a.get("has_timer")
    sort = str(a.get("sort") or "date_asc").strip().lower()
    try:
        limit = max(1, min(int(a.get("limit") or 20), 25))
    except (TypeError, ValueError):
        limit = 20
    logs = data.get("logs") or {}
    rows = []
    for t in data.get("dated_todos", []):
        if sec and str(t.get("section_id") or t.get("sectionId") or "") != sec:
            continue
        if q and q not in str(t.get("title") or "").lower() and q not in str(t.get("note") or "").lower():
            continue
        if has_timer is not None:
            enabled = bool(t.get("notifyEnabled") if "notifyEnabled" in t else t.get("notify_enabled"))
            if enabled != bool(has_timer):
                continue
        s = _d(t.get("start_date") or t.get("startDate")) or ""
        e = _d(t.get("end_date") or t.get("endDate")) or s
        if on and not (s <= on <= e):
            continue
        if d_from and e < d_from:
            continue
        if d_to and s > d_to:
            continue
        done = logs.get(f"{check_date}_dated_{t.get('id')}") is True
        if status == "done" and not done:
            continue
        if status == "pending" and done:
            continue
        item = _slim_dated_todo(t)
        if status != "all" or on:
            item["done"] = done
        rows.append(item)
    rows.sort(key=lambda x: str(x.get("startDate") or ""), reverse=(sort == "date_desc"))
    return {"count": len(rows), "todos": rows[:limit]}


def get_day_plan(data: Dict[str, Any], a: Dict[str, Any]) -> Dict[str, Any]:
    day, weekday = _resolve_day_and_weekday(data, a)
    sec = str(a.get("section_id") or "").strip()
    q = str(a.get("query") or "").strip().lower()
    status = str(a.get("status") or "all").strip().lower()
    logs = data.get("logs") or {}
    routines = []
    completed = 0
    total = 0
    for r in data.get("routines", []):
        if sec and str(r.get("section_id") or r.get("sectionId") or "") != sec:
            continue
        if q and q not in str(r.get("category") or r.get("title") or "").lower():
            continue
        sched = r.get("schedule") if isinstance(r.get("schedule"), dict) else {}
        entry = sched.get(weekday)
        if _is_routine_off(entry):
            continue
        rid = r.get("id")
        done = logs.get(f"{day}_routine_{rid}") is True
        total += 1
        if done:
            completed += 1
        if status == "done" and not done:
            continue
        if status == "pending" and done:
            continue
        item = {**_slim_routine(r, include_schedule=False), "done": done}
        if isinstance(entry, dict) and entry.get("text"):
            item["today"] = entry.get("text")
        routines.append(item)
    todos = []
    for t in data.get("dated_todos", []):
        if sec and str(t.get("section_id") or t.get("sectionId") or "") != sec:
            continue
        if q and q not in str(t.get("title") or "").lower() and q not in str(t.get("note") or "").lower():
            continue
        if not _todo_active_on(t, day):
            continue
        tid = t.get("id")
        done = logs.get(f"{day}_dated_{tid}") is True
        total += 1
        if done:
            completed += 1
        if status == "done" and not done:
            continue
        if status == "pending" and done:
            continue
        todos.append({**_slim_dated_todo(t), "done": done})
    return {
        "date": day,
        "weekday": weekday,
        "completed_count": completed,
        "pending_count": total - completed,
        "water_glasses": int(logs.get(f"{day}_water") or 0),
        "routines": routines[:20],
        "dated_todos": todos[:20],
    }


def get_pending_tasks(data: Dict[str, Any], a: Dict[str, Any]) -> Dict[str, Any]:
    plan = get_day_plan(data, {**a, "status": "pending"})
    return {
        "date": plan["date"],
        "weekday": plan["weekday"],
        "completed_count": plan["completed_count"],
        "pending_count": plan["pending_count"],
        "pending_routines": plan["routines"],
        "pending_dated_todos": plan["dated_todos"],
    }


def get_completion_summary(data: Dict[str, Any], a: Dict[str, Any]) -> Dict[str, Any]:
    today_str = data.get("today_date") or date.today().isoformat()
    sec = str(a.get("section_id") or "").strip()
    d_to = _d(a.get("date_to")) or today_str
    try:
        end_dt = datetime.strptime(d_to, "%Y-%m-%d").date()
    except ValueError:
        end_dt = date.today()
    d_from = _d(a.get("date_from")) or (end_dt - timedelta(days=6)).isoformat()
    try:
        start_dt = datetime.strptime(d_from, "%Y-%m-%d").date()
    except ValueError:
        start_dt = end_dt - timedelta(days=6)
    days_out = []
    cur = start_dt
    while cur <= end_dt and len(days_out) < 14:
        p = get_day_plan(data, {"date": cur.isoformat(), **({"section_id": sec} if sec else {})})
        total = p["completed_count"] + p["pending_count"]
        days_out.append({
            "date": p["date"],
            "completed": p["completed_count"],
            "total": total,
            "water_glasses": p["water_glasses"],
        })
        cur += timedelta(days=1)
    return {"date_from": start_dt.isoformat(), "date_to": end_dt.isoformat(), "days": days_out}


def get_water_status(data: Dict[str, Any], a: Dict[str, Any]) -> Dict[str, Any]:
    day, _ = _resolve_day_and_weekday(data, a)
    logs = data.get("logs") or {}
    return {"date": day, "glasses": int(logs.get(f"{day}_water") or 0), "goal": 8}


def get_assistant_status(data: Dict[str, Any], a: Dict[str, Any]) -> Dict[str, Any]:
    return {"assistant_state": data.get("assistant_state") or {}}


def search_diary_entries(data: Dict[str, Any], a: Dict[str, Any]) -> Dict[str, Any]:
    q = str(a.get("query") or "").strip().lower()
    mood = str(a.get("mood") or "").strip().lower()
    tag = str(a.get("tag") or "").strip().lower().lstrip("#")
    exact_d = _d(a.get("date"))
    d_from = exact_d or _d(a.get("date_from"))
    d_to = exact_d or _d(a.get("date_to"))
    try:
        limit = max(1, min(int(a.get("limit") or 10), 15))
    except (TypeError, ValueError):
        limit = 10
    rows = []
    for e in data.get("diary_entries", []) or []:
        dt = _d(e.get("date")) or ""
        if d_from and dt < d_from:
            continue
        if d_to and dt > d_to:
            continue
        if mood and mood not in str(e.get("mood") or "").lower():
            continue
        entry_tags = [str(t).lower().lstrip("#") for t in (e.get("tags") or [])]
        if tag and not any(tag in t for t in entry_tags):
            continue
        if q:
            hay = " ".join([
                str(e.get("title") or ""),
                str(e.get("content") or ""),
                " ".join(entry_tags),
            ]).lower()
            if q not in hay:
                continue
        content = str(e.get("content") or "")
        rows.append({
            "id": e.get("id"),
            "date": dt,
            "title": e.get("title"),
            "mood": e.get("mood"),
            "tags": e.get("tags"),
            "snippet": content[:260] + ("..." if len(content) > 260 else ""),
        })
    rows.sort(key=lambda x: x.get("date") or "", reverse=True)
    return {"count": len(rows), "entries": rows[:limit]}


TODO_TOOLS: Dict[str, Callable[[Dict[str, Any], Dict[str, Any]], Dict[str, Any]]] = {
    "list_sections": list_sections,
    "list_routines": list_routines,
    "list_dated_todos": list_dated_todos,
    "get_day_plan": get_day_plan,
    "get_pending_tasks": get_pending_tasks,
    "get_completion_summary": get_completion_summary,
    "get_water_status": get_water_status,
    "get_assistant_status": get_assistant_status,
    "search_diary_entries": search_diary_entries,
    "get_balances": get_balances,
    "search_transactions": search_transactions,
    "summarize_transactions": summarize_transactions,
    "get_pending_returns": get_pending_returns,
    "get_pending_clarifications": get_pending_clarifications,
}


def routine_roster(data: Dict[str, Any]) -> List[Dict[str, Any]]:
    """Every routine in short form, so the assistant never has to guess what exists."""
    roster = []
    for r in data.get("routines", [])[:40]:
        sched = r.get("schedule") if isinstance(r.get("schedule"), dict) else {}
        days = [d[:3] for d in _DAYS if not _is_routine_off(sched.get(d))]
        roster.append({
            "id": r.get("id"),
            "title": r.get("category") or r.get("title"),
            "sectionId": r.get("sectionId") or r.get("section_id"),
            "days": "daily" if len(days) == 7 else ",".join(days),
        })
    return roster


def work_snapshot(data: Dict[str, Any]) -> Dict[str, Any]:
    """What the assistant should keep an eye on: today, missed work and what's coming."""
    today = data.get("today_date") or date.today().isoformat()
    try:
        yesterday = (datetime.strptime(today, "%Y-%m-%d").date() - timedelta(days=1)).isoformat()
    except ValueError:
        yesterday = today
    logs = data.get("logs") or {}

    def names(plan: Dict[str, Any]) -> List[str]:
        return [str(x.get("category") or x.get("title")) for x in plan["routines"] + plan["dated_todos"]]

    overdue, upcoming = [], []
    for t in data.get("dated_todos", []):
        item = _slim_dated_todo(t)
        start = str(item.get("startDate") or "")
        end = str(item.get("endDate") or start)
        short = {k: item.get(k) for k in ("id", "title", "startDate", "endDate", "notifyTime") if item.get(k)}
        if end >= today:
            upcoming.append(short)
            continue
        suffix = f"_dated_{item.get('id')}"
        if not any(v is True and str(k).endswith(suffix) for k, v in logs.items()):
            overdue.append(short)
    overdue.sort(key=lambda x: str(x.get("endDate") or ""), reverse=True)
    upcoming.sort(key=lambda x: str(x.get("startDate") or ""))

    return {
        "pending_today": names(get_day_plan(data, {"date": today, "status": "pending"})),
        "done_today": names(get_day_plan(data, {"date": today, "status": "done"})),
        "missed_yesterday": names(get_day_plan(data, {"date": yesterday, "status": "pending"})),
        "overdue_todos": overdue[:8],
        "dated_todos_today_and_later": upcoming[:20],
        "water_glasses_today": int(logs.get(f"{today}_water") or 0),
    }


def todo_catalog(data: Dict[str, Any]) -> Dict[str, Any]:
    astate = data.get("assistant_state") or {}
    return {
        "today": data.get("today_date"),
        "selected_date": data.get("selected_date"),
        "current_day": data.get("current_day"),
        "sections": [{"id": s.get("id"), "name": s.get("name")} for s in data.get("sections", [])],
        "routine_count": len(data.get("routines", [])),
        "dated_todo_count": len(data.get("dated_todos", [])),
        "diary_count": len(data.get("diary_entries", []) or []),
        "transaction_count": len(data.get("transactions", []) or []),
        "followup_at": astate.get("followup_at"),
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
