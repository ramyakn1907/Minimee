from fastapi import APIRouter, Depends, HTTPException, status
from pydantic import BaseModel, Field
from app.services.drive_storage_service import drive_storage_service
from app.security.token_manager import get_current_user

router = APIRouter(prefix="/api/categories", tags=["Categories"])


class CategoryCreate(BaseModel):
    name: str = Field(min_length=1, max_length=60)


class CategoryRename(BaseModel):
    new_name: str = Field(min_length=1, max_length=60)


@router.get("")
def list_categories(user_email: str = Depends(get_current_user)):
    categories = drive_storage_service.get_categories(user_email)
    return {"categories": categories, "count": len(categories)}


@router.post("", status_code=status.HTTP_201_CREATED)
def add_category(payload: CategoryCreate, user_email: str = Depends(get_current_user)):
    clean = payload.name.strip()
    if not clean:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Category name cannot be empty.")
    categories = drive_storage_service.add_category(user_email, clean)
    return {"status": "added", "category": clean, "categories": categories}


@router.put("/{category_name}")
def rename_category(
    category_name: str,
    payload: CategoryRename,
    user_email: str = Depends(get_current_user),
):
    ok = drive_storage_service.rename_category(user_email, category_name, payload.new_name)
    if not ok:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Category not found.")
    return {
        "status": "updated",
        "old_name": category_name,
        "new_name": payload.new_name.strip(),
        "categories": drive_storage_service.get_categories(user_email),
    }


@router.delete("/{category_name}")
def delete_category(category_name: str, user_email: str = Depends(get_current_user)):
    ok = drive_storage_service.delete_category(user_email, category_name)
    if not ok:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Category not found.")
    return {
        "status": "deleted",
        "category": category_name,
        "categories": drive_storage_service.get_categories(user_email),
    }
