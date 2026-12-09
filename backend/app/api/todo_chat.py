from typing import Any, Dict, List, Optional
from fastapi import APIRouter, Depends
from pydantic import BaseModel, Field
from app.schemas.ai_schema import ChatMessageResponse
from app.security.credential_encryption import credential_cipher
from app.security.token_manager import get_current_user
from app.services.drive_storage_service import drive_storage_service
from app.services.groq_service import groq_service
from app.services.return_service import return_service

router = APIRouter(prefix="/api/todo-chat", tags=["Conversational To-Do & Routine Assistant"])


class TodoChatRequest(BaseModel):
    message: str = Field(min_length=1)
    history: List[Dict[str, str]] = Field(default_factory=list)
    sections: List[Dict[str, Any]] = Field(default_factory=list)
    routines: List[Dict[str, Any]] = Field(default_factory=list)
    dated_todos: List[Dict[str, Any]] = Field(default_factory=list)
    logs: Dict[str, Any] = Field(default_factory=dict)
    assistant_state: Dict[str, Any] = Field(default_factory=dict)
    transactions: Optional[List[Dict[str, Any]]] = None
    bank_accounts: Optional[List[Dict[str, Any]]] = None
    categories: Optional[List[str]] = None
    selected_date: Optional[str] = None
    today_date: Optional[str] = None
    current_day: Optional[str] = None
    current_time: Optional[str] = None
    groq_api_key: Optional[str] = None
    groq_model: Optional[str] = None


@router.post("/message", response_model=ChatMessageResponse)
def handle_todo_chat_message(
    payload: TodoChatRequest,
    user_email: str = Depends(get_current_user),
):
    """
    Conversational AI personal assistant inside the To-Do chat window:
    - Full CRUD on routines, dated to-dos, categories, timers, and water
    - Rescheduling, completion tracking, and scheduled follow-ups
    - Tool-routed retrieval over planner, diary memories, and finance data
    """
    settings_data = drive_storage_service.get_settings(user_email)
    user_groq_key = payload.groq_api_key.strip() if payload.groq_api_key and payload.groq_api_key.strip() else None
    if not user_groq_key and settings_data.get("groq_api_key_encrypted"):
        try:
            user_groq_key = credential_cipher.decrypt(settings_data["groq_api_key_encrypted"])
        except Exception:
            pass
    groq_model = payload.groq_model or settings_data.get("groq_model", "openai/gpt-oss-20b")

    txns = payload.transactions if payload.transactions is not None else drive_storage_service.get_transactions(user_email)
    accounts = payload.bank_accounts if payload.bank_accounts is not None else drive_storage_service.get_accounts(user_email)
    categories = payload.categories if payload.categories is not None else drive_storage_service.get_categories(user_email)
    try:
        diary_entries = drive_storage_service.get_diary_entries(user_email)
    except Exception:
        diary_entries = []

    context = {
        "selected_date": payload.selected_date,
        "today_date": payload.today_date,
        "current_day": payload.current_day,
        "current_time": payload.current_time,
        "sections": payload.sections,
        "routines": payload.routines,
        "dated_todos": payload.dated_todos,
        "logs": payload.logs,
        "assistant_state": payload.assistant_state,
        "diary_entries": diary_entries,
        "transactions": txns,
        "bank_accounts": accounts,
        "categories": categories,
        "pending_returns": return_service.split_pending_returns(txns),
    }

    return groq_service.todo_chat_with_assistant(
        message=payload.message,
        history=payload.history,
        context=context,
        api_key=user_groq_key,
        model=groq_model,
    )
