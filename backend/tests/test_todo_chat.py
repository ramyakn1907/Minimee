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
