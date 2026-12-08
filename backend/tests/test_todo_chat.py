from app.services import agent_tools
from app.services.groq_service import groq_service


def test_todo_chat_bulk_list_requests_confirmation():
    res = groq_service.todo_chat_with_assistant(
        message="- Warm Water at 7:00 AM\n- Morning Yoga\n- Study React at 3:00 PM\n- Skincare Night",
        history=[],
        context={
            "selected_date": "2026-12-02",
            "today_date": "2026-12-02",
            "current_day": "wednesday",
            "sections": [
                {"id": "mrng", "name": "🌅 Morning"},
                {"id": "afternoon", "name": "🏛 Afternoon"},
                {"id": "eve", "name": "🌆 Evening"},
                {"id": "night", "name": "🌙 Night"},
            ],
        },
        api_key=None,
    )
    assert len(res.actions) == 1
    assert res.actions[0].action_type == "propose_bulk_tasks"
    items = res.actions[0].payload["items"]
    assert len(items) == 4
    assert items[0]["notifyTime"] == "07:00"
    assert items[2]["sectionId"] == "afternoon"
    assert "confirm" in res.reply.lower()


def test_todo_chat_copy_routine_to_tomorrow():
    res = groq_service.todo_chat_with_assistant(
        message="copy this routine Warm Water to tomorrow date also",
        history=[],
        context={
            "selected_date": "2026-12-02",
            "today_date": "2026-12-02",
            "current_day": "wednesday",
            "sections": [{"id": "mrng", "name": "🌅 Morning"}],
        },
        api_key=None,
    )
    assert len(res.actions) == 1
    assert res.actions[0].action_type == "copy_routine"
    payload = res.actions[0].payload
    assert payload["targetDate"] == "2026-12-03"
    assert "thursday" in payload["targetDays"]


def test_todo_chat_set_category_and_task_timers():
    cat_res = groq_service.todo_chat_with_assistant(
        message="set timer for Morning category at 7:00 AM",
        history=[],
        context={"sections": [{"id": "mrng", "name": "🌅 Morning"}]},
        api_key=None,
    )
    assert cat_res.actions[0].action_type == "set_category_timer"
    assert cat_res.actions[0].payload["enabled"] is True
    assert cat_res.actions[0].payload["notifyTime"] == "07:00"

    task_res = groq_service.todo_chat_with_assistant(
        message="set timer for Warm Water at 6:45 AM",
        history=[],
        context={"sections": [{"id": "mrng", "name": "🌅 Morning"}]},
        api_key=None,
    )
    assert task_res.actions[0].action_type == "set_task_timer"
    assert task_res.actions[0].payload["enabled"] is True
    assert task_res.actions[0].payload["notifyTime"] == "06:45"


def test_todo_chat_schedule_followup_and_reschedule():
    f_res = groq_service.todo_chat_with_assistant(
        message="come back again at night and ask me",
        history=[],
        context={"today_date": "2026-12-08", "selected_date": "2026-12-08"},
        api_key=None,
    )
    assert f_res.actions[0].action_type == "schedule_followup"
    assert f_res.actions[0].payload["followup_time"] == "21:30"

    r_res = groq_service.todo_chat_with_assistant(
        message="reschedule Gym workout to tomorrow",
        history=[],
        context={"today_date": "2026-12-08", "selected_date": "2026-12-08"},
        api_key=None,
    )
    assert r_res.actions[0].action_type == "reschedule_task"
    assert r_res.actions[0].payload["targetDate"] == "2026-12-09"
    assert "gym workout" in r_res.actions[0].payload["matchTitle"].lower()


def test_todo_agent_tools_completion_diary_and_finance():
    data = {
        "today_date": "2026-12-08",
        "selected_date": "2026-12-08",
        "current_day": "tuesday",
        "sections": [{"id": "mrng", "name": "Morning"}],
        "routines": [
            {"id": "r1", "sectionId": "mrng", "category": "Warm Water", "icon": "💧", "schedule": {"tuesday": {"text": "Warm Water", "status": "active"}}},
            {"id": "r2", "sectionId": "mrng", "category": "Yoga", "icon": "🧘", "schedule": {"tuesday": {"text": "Yoga", "status": "active"}}},
        ],
        "dated_todos": [
            {"id": "d1", "title": "Pay rent", "sectionId": "mrng", "startDate": "2026-12-08", "endDate": "2026-12-08"},
        ],
        "logs": {"2026-12-08_routine_r1": True, "2026-12-08_water": 5},
        "assistant_state": {"morning_briefing_date": "2026-12-08", "followup_at": "2026-12-08T21:30:00"},
        "diary_entries": [
            {"id": "e1", "date": "2026-12-07", "title": "Goa trip", "mood": "happy", "content": "Visited the beach", "tags": ["travel"]},
        ],
        "bank_accounts": [{"name": "HDFC", "balance": 12000}],
        "transactions": [
            {"id": "t1", "amount": 250, "type": "expense", "merchant": "Cafe", "category": "Food", "date": "2026-12-08", "status": "confirmed"},
        ],
    }

    res = agent_tools.run_tool_calls(agent_tools.TODO_TOOLS, [
        {"tool": "get_pending_tasks", "args": {"date": "2026-12-08"}},
        {"tool": "get_water_status", "args": {"date": "2026-12-08"}},
        {"tool": "search_diary_entries", "args": {"query": "beach"}},
        {"tool": "get_balances", "args": {}},
    ], data)

    pending = res["get_pending_tasks#1"]
    assert pending["completed_count"] == 1
    assert pending["pending_count"] == 2
    assert res["get_water_status#2"]["glasses"] == 5
    assert res["search_diary_entries#3"]["count"] == 1
    assert res["get_balances#4"]["total_balance"] == 12000


def test_todo_chat_rate_limit_does_not_fire_second_llm_call(monkeypatch):
    calls = []

    class RateLimitBoom:
        class chat:
            class completions:
                @staticmethod
                def create(**kwargs):
                    calls.append(1)
                    raise RuntimeError("Error code: 429 - rate_limit_exceeded")

    monkeypatch.setattr("app.services.groq_service.Groq", lambda api_key, **kwargs: RateLimitBoom)
    groq_service._cooldowns.clear()
    res = groq_service.todo_chat_with_assistant(
        message="What is pending today?",
        history=[],
        context={"today_date": "2026-12-08", "sections": []},
        api_key="gsk_realish_key_123456789",
    )
    assert len(calls) == 2  # router only: chosen model, then backup; no answer call
    assert "rate limit" in res.reply.lower()


def test_agent_tools_narrow_filtration_operations():
    data = {
        "today_date": "2026-12-08",
        "selected_date": "2026-12-08",
        "current_day": "tuesday",
        "sections": [{"id": "mrng", "name": "Morning"}, {"id": "eve", "name": "Evening"}],
        "routines": [
            {"id": "r1", "sectionId": "mrng", "category": "Warm Water", "notifyEnabled": True, "notifyTime": "07:00", "schedule": {"tuesday": {"text": "Warm Water", "status": "active"}}},
            {"id": "r2", "sectionId": "eve", "category": "Gym", "notifyEnabled": False, "schedule": {"tuesday": {"text": "Gym", "status": "active"}}},
        ],
        "dated_todos": [
            {"id": "d1", "title": "Pay rent", "sectionId": "mrng", "startDate": "2026-12-08", "endDate": "2026-12-08", "notifyEnabled": True, "notifyTime": "09:00"},
            {"id": "d2", "title": "Doctor visit", "sectionId": "eve", "startDate": "2026-12-10", "endDate": "2026-12-10", "notifyEnabled": False},
        ],
        "logs": {"2026-12-08_routine_r1": True},
        "diary_entries": [
            {"id": "e1", "date": "2026-12-07", "title": "Beach", "mood": "happy", "content": "Sunset", "tags": ["travel"]},
            {"id": "e2", "date": "2026-12-08", "title": "Work", "mood": "focused", "content": "Deep work", "tags": ["office"]},
        ],
        "transactions": [
            {"id": "t1", "amount": 150, "type": "expense", "merchant": "Tea", "category": "Food", "date": "2026-12-07", "status": "confirmed"},
            {"id": "t2", "amount": 500, "type": "expense", "merchant": "Dinner", "category": "Food", "date": "2026-12-08", "status": "confirmed"},
        ],
    }

    res = agent_tools.run_tool_calls(agent_tools.TODO_TOOLS, [
        {"tool": "get_day_plan", "args": {"date": "2026-12-08", "section_id": "mrng", "status": "pending"}},
        {"tool": "list_dated_todos", "args": {"date": "2026-12-08", "has_timer": True}},
        {"tool": "list_routines", "args": {"has_timer": True, "status": "done", "date": "2026-12-08"}},
        {"tool": "search_diary_entries", "args": {"date": "2026-12-08", "tag": "office"}},
    ], data)

    plan = res["get_day_plan#1"]
    assert len(plan["routines"]) == 0  # r1 is done, r2 is in eve
    assert len(plan["dated_todos"]) == 1 and plan["dated_todos"][0]["id"] == "d1"
    assert res["list_dated_todos#2"]["count"] == 1
    assert res["list_routines#3"]["count"] == 1 and res["list_routines#3"]["routines"][0]["id"] == "r1"
    assert res["search_diary_entries#4"]["count"] == 1 and res["search_diary_entries#4"]["entries"][0]["id"] == "e2"

    txn_res = agent_tools.run_tool_calls(agent_tools.TODO_TOOLS, [
        {"tool": "search_transactions", "args": {"date": "2026-12-08"}},
    ], data)
    assert txn_res["search_transactions#1"]["total_matches"] == 1
    assert txn_res["search_transactions#1"]["total_expense"] == 500


def test_groq_pacer_waits_and_retries_on_429(monkeypatch):
    sleeps = []
    attempts = []

    class FakeChoice:
        class message:
            content = '{"reply": "All set!", "actions": []}'

    class FakeResp:
        class usage:
            total_tokens = 120
        choices = [FakeChoice()]

    class FakeClient:
        api_key = "gsk_test_pacer_key_1234"
        class chat:
            class completions:
                @staticmethod
                def create(**kwargs):
                    attempts.append(1)
                    if len(attempts) == 1:
                        raise RuntimeError("Error code: 429 - rate_limit_exceeded. Please try again in 2.5s.")
                    return FakeResp()

    monkeypatch.setattr("app.services.groq_service.time.sleep", lambda s: sleeps.append(s))
    groq_service._usage_windows.clear()

    comp = groq_service._create_json_completion(
        client=FakeClient(),
        model_name="openai/gpt-oss-20b",
        messages=[{"role": "user", "content": "hi"}],
        max_tokens=200,
    )
    assert len(attempts) == 2
    assert len(sleeps) == 1 and sleeps[0] == 3.0
    assert "All set!" in comp.choices[0].message.content


def test_gemini_key_and_model_routing(monkeypatch):
    posted = []

    class FakeHttpResp:
        status_code = 200
        text = ""
        @staticmethod
        def json():
            return {
                "choices": [{"message": {"content": '{"reply": "Hi from Gemini!", "actions": []}'}}],
                "usage": {"total_tokens": 90},
            }

    def fake_post(url, headers=None, json=None, timeout=None):
        posted.append((url, headers, json))
        return FakeHttpResp()

    monkeypatch.setattr("app.services.groq_service.httpx.post", fake_post)
    res = groq_service.todo_chat_with_assistant(
        message="hi",
        history=[],
        context={"today_date": "2026-12-08", "sections": []},
        api_key="AIzaSyFakeGeminiKeyForTesting12345",
        model="openai/gpt-oss-20b",
    )
    assert res.used_llm is True
    assert "Gemini" in res.reply
    assert len(posted) == 1
    assert "generativelanguage.googleapis.com" in posted[0][0]
    assert posted[0][2]["model"] == "gemini-2.5-flash"


def test_groq_long_rate_limit_switches_model_without_waiting(monkeypatch):
    sleeps = []
    models = []

    class FakeResp:
        usage = None
        choices = []

    class FakeClient:
        api_key = "gsk_test_daily_cap_key_5678"
        class chat:
            class completions:
                @staticmethod
                def create(**kwargs):
                    models.append(kwargs["model"])
                    if kwargs["model"] == "openai/gpt-oss-20b":
                        raise RuntimeError("Error code: 429 - rate_limit_exceeded. Please try again in 4m3.2s.")
                    return FakeResp()

    monkeypatch.setattr("app.services.groq_service.time.sleep", lambda s: sleeps.append(s))
    groq_service._usage_windows.clear()
    groq_service._cooldowns.clear()

    for _ in range(2):
        groq_service._create_json_completion(
            client=FakeClient(),
            model_name="openai/gpt-oss-20b",
            messages=[{"role": "user", "content": "hi"}],
            max_tokens=200,
        )

    # The exhausted model is tried once, then skipped while it cools down.
    assert models == ["openai/gpt-oss-20b", "openai/gpt-oss-120b", "openai/gpt-oss-120b"]
    assert sleeps == []
    groq_service._cooldowns.clear()


def test_groq_retry_after_parsing():
    parse = groq_service._retry_after_seconds
    assert parse(RuntimeError("try again in 2.5s.")) == 2.5
    assert parse(RuntimeError("try again in 4m3.5s.")) == 243.5
    assert parse(RuntimeError("try again in 1h2m3s.")) == 3723
    assert parse(RuntimeError("try again in 450ms.")) == 0.45
    assert parse(RuntimeError("something else")) is None


def test_routine_roster_lists_every_routine_with_its_days():
    from app.services import agent_tools

    off = {"text": "❌ Rest Day", "status": "off"}
    on = {"text": "Oil pulling", "status": "active"}
    days = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]
    roster = agent_tools.routine_roster({"routines": [
        {"id": "r1", "category": "Drink warm water", "sectionId": "early"},
        {"id": "r2", "category": "Oil pulling", "sectionId": "early",
         "schedule": {d: (on if d in ("monday", "wednesday", "saturday") else off) for d in days}},
    ]})
    assert roster[0]["days"] == "daily"
    assert roster[1] == {"id": "r2", "title": "Oil pulling", "sectionId": "early", "days": "mon,wed,sat"}


def test_work_snapshot_tracks_pending_done_and_overdue():
    from app.services import agent_tools

    snap = agent_tools.work_snapshot({
        "today_date": "2026-12-08",
        "routines": [{"id": "r1", "category": "Warm water"}, {"id": "r2", "category": "Clean up"}],
        "dated_todos": [
            {"id": "d1", "title": "Pay rent", "startDate": "2026-12-05", "endDate": "2026-12-05"},
            {"id": "d2", "title": "Call mom", "startDate": "2026-12-04", "endDate": "2026-12-04"},
        ],
        "logs": {"2026-12-08_routine_r1": True, "2026-12-04_dated_d2": True},
    })
    assert snap["done_today"] == ["Warm water"]
    assert snap["pending_today"] == ["Clean up"]
    assert [t["title"] for t in snap["overdue_todos"]] == ["Pay rent"]


def test_everyday_chat_uses_a_single_ai_call(monkeypatch):
    calls = []

    class FakeChoice:
        class message:
            content = '{"reply": "Rough day? Take it easy.", "actions": []}'

    class FakeResp:
        usage = None
        choices = [FakeChoice()]

    class FakeClient:
        api_key = "gsk_single_call_key_9999"
        class chat:
            class completions:
                @staticmethod
                def create(**kwargs):
                    calls.append(kwargs)
                    return FakeResp()

    monkeypatch.setattr("app.services.groq_service.Groq", lambda api_key, **kwargs: FakeClient)
    groq_service._usage_windows.clear()
    groq_service._cooldowns.clear()
    res = groq_service.todo_chat_with_assistant(
        message="i'm so tired today",
        history=[],
        context={"today_date": "2026-12-08", "sections": []},
        api_key="gsk_realish_key_123456789",
    )
    assert len(calls) == 1
    assert res.reply == "Rough day? Take it easy."
