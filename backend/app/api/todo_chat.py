from typing import Any, Dict, List, Optional
from fastapi import APIRouter, Depends
from pydantic import BaseModel, Field
from app.schemas.ai_schema import ChatMessageResponse
from app.security.credential_encryption import credential_cipher
from app.security.token_manager import get_current_user
from app.services.drive_storage_service import drive_storage_service
from app.services.groq_service import groq_service

router = APIRouter(prefix="/api/todo-chat", tags=["Conversational To-Do & Routine Assistant"])


class TodoChatRequest(BaseModel):
    message: str = Field(min_length=1)
    history: List[Dict[str, str]] = Field(default_factory=list)
    sections: List[Dict[str, Any]] = Field(default_factory=list)
    routines: List[Dict[str, Any]] = Field(default_factory=list)
    dated_todos: List[Dict[str, Any]] = Field(default_factory=list)
    selected_date: Optional[str] = None
    today_date: Optional[str] = None
    current_day: Optional[str] = None
    groq_api_key: Optional[str] = None
    groq_model: Optional[str] = None


@router.post("/message", response_model=ChatMessageResponse)
def handle_todo_chat_message(
    payload: TodoChatRequest,
    user_email: str = Depends(get_current_user),
):
    """
    Conversational AI assistant for Glow Routine & Date-Range To-Do Planner:
    - Full CRUD on routines, dated to-dos, and categories
    - Bulk upload list arrangement with explicit user confirmation
    - Copy routine to tomorrow / target days / target dates
    - Category-based and per-task notification timer CRUD
    """
    settings_data = drive_storage_service.get_settings(user_email)
    user_groq_key = payload.groq_api_key.strip() if payload.groq_api_key and payload.groq_api_key.strip() else None
    if not user_groq_key and settings_data.get("groq_api_key_encrypted"):
        try:
            user_groq_key = credential_cipher.decrypt(settings_data["groq_api_key_encrypted"])
        except Exception:
            pass
    groq_model = payload.groq_model or settings_data.get("groq_model", "openai/gpt-oss-20b")

    context = {
        "selected_date": payload.selected_date,
        "today_date": payload.today_date,
        "current_day": payload.current_day,
        "sections": payload.sections,
        "routines": payload.routines[:40],
        "dated_todos": payload.dated_todos[:40],
    }

    return groq_service.todo_chat_with_assistant(
        message=payload.message,
        history=payload.history,
        context=context,
        api_key=user_groq_key,
        model=groq_model,
    )
