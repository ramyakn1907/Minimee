import asyncio
import base64
import re
import uuid
from datetime import datetime, timezone
from typing import Any, Dict, List, Optional

from fastapi import APIRouter, Depends, HTTPException, Query, Request, Response, status
from pydantic import BaseModel, Field

from app.security.token_manager import get_current_user, token_manager
from app.services.drive_storage_service import drive_storage_service
from app.services.mongo_service import MongoUnavailableError, mongo_user_service

router = APIRouter(prefix="/api/diary", tags=["Memories Diary (Google Drive)"])

DATE_PATTERN = re.compile(r"^\d{4}-\d{2}-\d{2}$")
MONTH_PATTERN = re.compile(r"^\d{4}-\d{2}$")
MAX_PHOTO_BYTES = 15 * 1024 * 1024  # 15 MB


class DiaryPhoto(BaseModel):
    id: str = Field(default_factory=lambda: str(uuid.uuid4()))
    drive_file_id: str
    filename: str = "memory.jpg"
    mime_type: str = "image/jpeg"
    caption: str = ""


class DiaryPhotoUploadRequest(BaseModel):
    filename: str = "memory.jpg"
    mime_type: str = "image/jpeg"
    base64_data: str
    caption: str = ""


class DiaryEntryCreate(BaseModel):
    date: str = Field(..., description="Entry date in YYYY-MM-DD format")
    title: str = Field(default="", max_length=200)
    content: str = Field(default="", max_length=20000)
    mood: str = Field(default="", max_length=64)
    tags: List[str] = Field(default_factory=list)
    photos: List[DiaryPhoto] = Field(default_factory=list)
    shared_with: List[str] = Field(default_factory=list)


class DiaryEntryUpdate(BaseModel):
    date: Optional[str] = None
    title: Optional[str] = Field(default=None, max_length=200)
    content: Optional[str] = Field(default=None, max_length=20000)
    mood: Optional[str] = Field(default=None, max_length=64)
    tags: Optional[List[str]] = None
    photos: Optional[List[DiaryPhoto]] = None
    shared_with: Optional[List[str]] = None


class DiaryContactAddRequest(BaseModel):
    user_id: str = Field(..., min_length=1, max_length=100)


class DiaryCommentCreateRequest(BaseModel):
    text: str = Field(..., min_length=1, max_length=2000)
    owner_user_id: Optional[str] = Field(default=None, max_length=100)


_OWNER_DRIVE_LOCKS: Dict[str, asyncio.Lock] = {}


def _get_owner_lock(owner_user_id: str) -> asyncio.Lock:
    key = owner_user_id.strip().lower()
    lock = _OWNER_DRIVE_LOCKS.get(key)
    if lock is None:
        lock = asyncio.Lock()
        _OWNER_DRIVE_LOCKS[key] = lock
    return lock


def _require_drive_connected(user_email: str) -> None:
    if not drive_storage_service.is_drive_connected(user_email):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Google Drive is not connected. Connect Google Drive to use Memories Diary.",
        )


def _validate_date(date_str: str) -> str:
    cleaned = date_str.strip()
    if not DATE_PATTERN.match(cleaned):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Invalid date format. Expected YYYY-MM-DD.",
        )
    try:
        datetime.strptime(cleaned, "%Y-%m-%d")
    except ValueError:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Invalid calendar date.",
        )
    return cleaned


def _clean_tags(tags: List[str]) -> List[str]:
    seen = set()
    cleaned: List[str] = []
    for raw in tags:
        tag = str(raw).strip().lstrip("#")
        if tag and tag.lower() not in seen:
            seen.add(tag.lower())
            cleaned.append(tag[:40])
    return cleaned[:15]


@router.get("/status")
def get_diary_status(user_email: str = Depends(get_current_user)):
    """Checks whether Google Drive is connected for Memories Diary (no MongoDB)."""
    connected = drive_storage_service.is_drive_connected(user_email)
    entries_count = 0
    if connected:
        entries_count = len(drive_storage_service.get_diary_entries(user_email))
    return {
        "connected": connected,
        "account_email": user_email,
        "folder_name": drive_storage_service.folder_name,
        "entries_count": entries_count,
    }


@router.get("/entries")
async def list_diary_entries(
    date: Optional[str] = Query(None, description="Filter by exact date YYYY-MM-DD"),
    month: Optional[str] = Query(None, description="Filter calendar counts/entries by YYYY-MM"),
    search: Optional[str] = Query(None, description="Search title, content, mood, or tags"),
    user_email: str = Depends(get_current_user),
):
    """Lists Memories Diary entries from Google Drive, with calendar date counts and active share info."""
    _require_drive_connected(user_email)
    all_entries = await asyncio.to_thread(drive_storage_service.get_diary_entries, user_email)
    active_shares = await mongo_user_service.get_shares_by_owner(user_email)

    # Build date -> post count map for calendar dots/badges
    dates_with_counts: Dict[str, int] = {}
    for entry in all_entries:
        entry_date = str(entry.get("date", "")).strip()
        if entry_date:
            if month and MONTH_PATTERN.match(month) and not entry_date.startswith(month):
                continue
            dates_with_counts[entry_date] = dates_with_counts.get(entry_date, 0) + 1

    filtered = []
    for raw_entry in all_entries:
        entry = dict(raw_entry)
        eid = str(entry.get("id", ""))
        share_meta = active_shares.get(eid)
        entry["shared_with"] = share_meta["shared_with"] if share_meta else []
        entry["share_expires_at"] = share_meta["expires_at"] if share_meta else ""
        entry.setdefault("comments", [])
        filtered.append(entry)

    if date:
        target_date = _validate_date(date)
        filtered = [e for e in filtered if str(e.get("date", "")).strip() == target_date]
    elif month and MONTH_PATTERN.match(month):
        filtered = [e for e in filtered if str(e.get("date", "")).strip().startswith(month)]

    if search and search.strip():
        q = search.strip().lower()
        filtered = [
            e for e in filtered
            if q in str(e.get("title", "")).lower()
            or q in str(e.get("content", "")).lower()
            or q in str(e.get("mood", "")).lower()
            or any(q in str(t).lower() for t in (e.get("tags") or []))
        ]

    # Sort newest date first, then newest created_at first
    filtered.sort(
        key=lambda e: (str(e.get("date", "")), str(e.get("created_at", ""))),
        reverse=True,
    )

    return {
        "entries": filtered,
        "dates_with_counts": dates_with_counts,
        "total": len(all_entries),
    }


@router.post("/entries", status_code=status.HTTP_201_CREATED)
async def create_diary_entry(
    payload: DiaryEntryCreate,
    user_email: str = Depends(get_current_user),
):
    """Creates a new Memories Diary post on Google Drive and optionally shares it for 24h."""
    _require_drive_connected(user_email)
    valid_date = _validate_date(payload.date)
    if not payload.content.strip() and not payload.title.strip() and not payload.photos:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Please write something or attach a photo for this memory.",
        )

    now = datetime.now(timezone.utc).isoformat()
    entry: Dict[str, Any] = {
        "id": str(uuid.uuid4()),
        "date": valid_date,
        "title": payload.title.strip(),
        "content": payload.content.strip(),
        "mood": payload.mood.strip(),
        "tags": _clean_tags(payload.tags),
        "photos": [p.model_dump() for p in payload.photos],
        "comments": [],
        "created_at": now,
        "updated_at": now,
    }

    async with _get_owner_lock(user_email):
        entries = await asyncio.to_thread(drive_storage_service.get_diary_entries, user_email)
        entries.insert(0, entry)
        ok = await asyncio.to_thread(drive_storage_service.save_diary_entries, user_email, entries)
    if not ok:
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail="Failed to save memory to Google Drive.",
        )

    share_info = None
    if payload.shared_with:
        try:
            share_info = await mongo_user_service.upsert_diary_share(
                owner_user_id=user_email,
                entry_id=entry["id"],
                recipient_ids=payload.shared_with,
                photo_file_ids=[p.drive_file_id for p in payload.photos],
            )
        except ValueError as exc:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=str(exc))
        except MongoUnavailableError as exc:
            raise HTTPException(status_code=status.HTTP_503_SERVICE_UNAVAILABLE, detail=str(exc))

    entry_out = dict(entry)
    entry_out["shared_with"] = share_info["shared_with"] if share_info else []
    entry_out["share_expires_at"] = share_info["expires_at"] if share_info else ""
    return {"entry": entry_out}


@router.put("/entries/{entry_id}")
async def update_diary_entry(
    entry_id: str,
    payload: DiaryEntryUpdate,
    user_email: str = Depends(get_current_user),
):
    """Updates an existing Memories Diary post in Google Drive and updates its 24h share if provided."""
    _require_drive_connected(user_email)
    removed_file_ids: List[str] = []
    async with _get_owner_lock(user_email):
        entries = await asyncio.to_thread(drive_storage_service.get_diary_entries, user_email)
        idx = next((i for i, e in enumerate(entries) if str(e.get("id")) == entry_id), -1)
        if idx < 0:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Memory not found.")

        existing = dict(entries[idx])
        if payload.date is not None:
            existing["date"] = _validate_date(payload.date)
        if payload.title is not None:
            existing["title"] = payload.title.strip()
        if payload.content is not None:
            existing["content"] = payload.content.strip()
        if payload.mood is not None:
            existing["mood"] = payload.mood.strip()
        if payload.tags is not None:
            existing["tags"] = _clean_tags(payload.tags)

        if payload.photos is not None:
            old_ids = {
                str(p.get("drive_file_id"))
                for p in (existing.get("photos") or [])
                if p.get("drive_file_id")
            }
            new_ids = {p.drive_file_id for p in payload.photos if p.drive_file_id}
            removed_file_ids = list(old_ids - new_ids)
            existing["photos"] = [p.model_dump() for p in payload.photos]

        existing["updated_at"] = datetime.now(timezone.utc).isoformat()
        existing.setdefault("comments", [])
        entries[idx] = existing

        ok = await asyncio.to_thread(drive_storage_service.save_diary_entries, user_email, entries)
    if not ok:
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail="Failed to update memory in Google Drive.",
        )

    for fid in removed_file_ids:
        await asyncio.to_thread(drive_storage_service.delete_diary_photo, user_email, fid)

    share_info = None
    if payload.shared_with is not None:
        photo_ids = [str(p.get("drive_file_id")) for p in (existing.get("photos") or []) if p.get("drive_file_id")]
        try:
            share_info = await mongo_user_service.upsert_diary_share(
                owner_user_id=user_email,
                entry_id=entry_id,
                recipient_ids=payload.shared_with,
                photo_file_ids=photo_ids,
            )
        except ValueError as exc:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=str(exc))
        except MongoUnavailableError as exc:
            raise HTTPException(status_code=status.HTTP_503_SERVICE_UNAVAILABLE, detail=str(exc))
    else:
        share_info = await mongo_user_service.get_active_share_for_entry(user_email, entry_id)

    entry_out = dict(existing)
    entry_out["shared_with"] = share_info["shared_with"] if share_info else []
    entry_out["share_expires_at"] = share_info["expires_at"] if share_info else ""
    return {"entry": entry_out}


@router.delete("/entries/{entry_id}")
async def delete_diary_entry(
    entry_id: str,
    user_email: str = Depends(get_current_user),
):
    """Deletes a Memories Diary post and its photos from Google Drive."""
    _require_drive_connected(user_email)
    async with _get_owner_lock(user_email):
        entries = await asyncio.to_thread(drive_storage_service.get_diary_entries, user_email)
        target = next((e for e in entries if str(e.get("id")) == entry_id), None)
        if not target:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Memory not found.")

        remaining = [e for e in entries if str(e.get("id")) != entry_id]
        ok = await asyncio.to_thread(drive_storage_service.save_diary_entries, user_email, remaining)
    if not ok:
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail="Failed to delete memory from Google Drive.",
        )

    await mongo_user_service.delete_diary_share(user_email, entry_id)

    for photo in target.get("photos") or []:
        fid = photo.get("drive_file_id")
        if fid:
            await asyncio.to_thread(drive_storage_service.delete_diary_photo, user_email, str(fid))

    return {"status": "deleted", "id": entry_id}


@router.post("/photos", status_code=status.HTTP_201_CREATED)
def upload_diary_photo(
    payload: DiaryPhotoUploadRequest,
    user_email: str = Depends(get_current_user),
):
    """Uploads a photo to the user's Google Drive MemoriesDiary_Photos folder."""
    _require_drive_connected(user_email)
    raw_b64 = payload.base64_data.strip()
    if "," in raw_b64 and raw_b64.startswith("data:"):
        raw_b64 = raw_b64.split(",", 1)[1]

    try:
        content_bytes = base64.b64decode(raw_b64, validate=True)
    except Exception:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Invalid base64 image data.",
        )

    if len(content_bytes) > MAX_PHOTO_BYTES:
        raise HTTPException(
            status_code=status.HTTP_413_REQUEST_ENTITY_TOO_LARGE,
            detail="Photo exceeds 15 MB limit.",
        )

    safe_name = re.sub(r"[^a-zA-Z0-9._-]", "_", payload.filename.strip() or "memory.jpg")
    uploaded = drive_storage_service.upload_diary_photo(
        user_email=user_email,
        filename=f"{uuid.uuid4().hex[:8]}_{safe_name}",
        content_bytes=content_bytes,
        mime_type=payload.mime_type or "image/jpeg",
    )
    if not uploaded or not uploaded.get("drive_file_id"):
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail="Failed to upload photo to Google Drive.",
        )

    photo = DiaryPhoto(
        id=str(uuid.uuid4()),
        drive_file_id=uploaded["drive_file_id"],
        filename=uploaded["filename"],
        mime_type=uploaded["mime_type"],
        caption=payload.caption.strip(),
    )
    return {"photo": photo.model_dump()}


@router.get("/photos/{file_id}")
async def get_diary_photo(
    file_id: str,
    request: Request,
    token: Optional[str] = Query(None),
    owner_id: Optional[str] = Query(None),
):
    """Streams a diary photo from Google Drive for authenticated display (owner or active 24h recipient)."""
    auth_header = request.headers.get("Authorization", "")
    raw_token = ""
    if auth_header.lower().startswith("bearer "):
        raw_token = auth_header[7:].strip()
    elif token:
        raw_token = token.strip()

    if not raw_token:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Authentication required")

    claims = token_manager.decode_access_token(raw_token)
    user_email = claims.get("email") or claims.get("sub")
    if not user_email:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Invalid token")

    target_owner = (owner_id or user_email).strip().lower()
    if target_owner != user_email.strip().lower():
        shares = await mongo_user_service.get_active_shares_for_recipient(user_email)
        allowed = any(
            s["owner_user_id"] == target_owner and file_id in (s.get("photo_file_ids") or [])
            for s in shares
        )
        if not allowed:
            raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Photo share expired or not permitted.")

    _require_drive_connected(target_owner)
    result = await asyncio.to_thread(drive_storage_service.download_diary_photo, target_owner, file_id)
    if not result:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Photo not found in Google Drive.")

    img_bytes, mime_type = result
    return Response(
        content=img_bytes,
        media_type=mime_type,
        headers={"Cache-Control": "private, max-age=3600"},
    )


@router.get("/contacts")
async def list_diary_contacts(user_email: str = Depends(get_current_user)):
    """Returns only the current user's manually added share contacts (max 10)."""
    contacts = await mongo_user_service.get_diary_contacts(user_email)
    return {"contacts": contacts, "max_contacts": mongo_user_service.MAX_DIARY_CONTACTS}


@router.post("/contacts")
async def add_diary_contact(
    payload: DiaryContactAddRequest,
    user_email: str = Depends(get_current_user),
):
    """Manually adds a family member's User ID to the user's saved share list (max 10)."""
    try:
        contacts = await mongo_user_service.add_diary_contact(user_email, payload.user_id)
        return {"contacts": contacts, "max_contacts": mongo_user_service.MAX_DIARY_CONTACTS}
    except ValueError as exc:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=str(exc))
    except MongoUnavailableError as exc:
        raise HTTPException(status_code=status.HTTP_503_SERVICE_UNAVAILABLE, detail=str(exc))


@router.delete("/contacts/{target_user_id}")
async def remove_diary_contact(
    target_user_id: str,
    user_email: str = Depends(get_current_user),
):
    """Removes a saved family member ID from the user's share list."""
    try:
        contacts = await mongo_user_service.remove_diary_contact(user_email, target_user_id)
        return {"contacts": contacts, "max_contacts": mongo_user_service.MAX_DIARY_CONTACTS}
    except MongoUnavailableError as exc:
        raise HTTPException(status_code=status.HTTP_503_SERVICE_UNAVAILABLE, detail=str(exc))


@router.get("/shared")
async def list_shared_diary_entries(user_email: str = Depends(get_current_user)):
    """Lists diary posts shared with the current user within the active 24-hour window."""
    shares = await mongo_user_service.get_active_shares_for_recipient(user_email)
    if not shares:
        return {"entries": []}

    entries_by_owner: Dict[str, List[Dict[str, Any]]] = {}
    for share in shares:
        owner_id = share["owner_user_id"]
        if owner_id not in entries_by_owner:
            if drive_storage_service.is_drive_connected(owner_id):
                entries_by_owner[owner_id] = await asyncio.to_thread(
                    drive_storage_service.get_diary_entries, owner_id
                )
            else:
                entries_by_owner[owner_id] = []

    shared_entries: List[Dict[str, Any]] = []
    for share in shares:
        owner_id = share["owner_user_id"]
        entry_id = share["entry_id"]
        matched = next(
            (e for e in entries_by_owner.get(owner_id, []) if str(e.get("id")) == entry_id),
            None,
        )
        if not matched:
            continue
        item = dict(matched)
        item["owner_user_id"] = owner_id
        item["owner_name"] = share.get("owner_name") or owner_id
        item["share_expires_at"] = share.get("expires_at", "")
        item["is_shared"] = True
        item.setdefault("comments", [])
        shared_entries.append(item)

    return {"entries": shared_entries}


@router.post("/entries/{entry_id}/comments", status_code=status.HTTP_201_CREATED)
async def add_diary_comment(
    entry_id: str,
    payload: DiaryCommentCreateRequest,
    user_email: str = Depends(get_current_user),
):
    """Appends a comment directly into the post owner's Google Drive diary entry."""
    text = payload.text.strip()
    if not text:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Comment cannot be empty.")

    requester = user_email.strip().lower()
    target_owner = (payload.owner_user_id or requester).strip().lower()

    if target_owner != requester:
        share = await mongo_user_service.get_active_share_for_entry(target_owner, entry_id)
        if not share or requester not in (share.get("shared_with") or []):
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="This shared post has expired or you do not have access to comment.",
            )

    _require_drive_connected(target_owner)
    author_name = await mongo_user_service.get_user_display_name(requester)
    comment = {
        "id": str(uuid.uuid4()),
        "author_id": requester,
        "author_name": author_name,
        "text": text,
        "created_at": datetime.now(timezone.utc).isoformat(),
    }

    async with _get_owner_lock(target_owner):
        entries = await asyncio.to_thread(drive_storage_service.get_diary_entries, target_owner)
        idx = next((i for i, e in enumerate(entries) if str(e.get("id")) == entry_id), -1)
        if idx < 0:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Memory not found.")

        entry = dict(entries[idx])
        comments = list(entry.get("comments") or [])
        comments.append(comment)
        entry["comments"] = comments
        entries[idx] = entry

        ok = await asyncio.to_thread(drive_storage_service.save_diary_entries, target_owner, entries)
    if not ok:
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail="Failed to save comment to Google Drive.",
        )

    return {"comment": comment, "comments": comments}
