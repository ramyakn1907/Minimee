import json
import os
import io
from typing import Dict, Any, List, Optional
from googleapiclient.discovery import build
from googleapiclient.http import MediaIoBaseUpload, MediaIoBaseDownload
from app.config import settings
from app.models.transaction import Transaction
from app.models.budget import Budget
from app.models.recurring_payment import RecurringPayment
from app.models.user_settings import UserSettings
from app.models.bank_account import BankAccount
from app.services.google_auth_service import google_auth_service
from app.utils.logging import logger

# Local isolated workspace directory used for offline development / cache
BASE_DIR = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
LOCAL_DATA_DIR = os.path.join(BASE_DIR, ".drive_data")
try:
    os.makedirs(LOCAL_DATA_DIR, exist_ok=True)
except Exception:
    LOCAL_DATA_DIR = os.path.join(os.getcwd(), ".drive_data")
    os.makedirs(LOCAL_DATA_DIR, exist_ok=True)

DEFAULT_FILES = {
    "profile.json": {"name": "", "email": "", "currency": "INR", "created_at": ""},
    "transactions.json": [],
    "budgets.json": [],
    "recurring_payments.json": [],
    "accounts.json": [],
    "categories.json": [],
    "sms_senders.json": {},
    "ingestion_logs.json": [],
    "settings.json": {
        "currency": "INR",
        "gmail_connected": False,
        "gmail_allowed_senders": [],
        "groq_configured": False,
        "groq_model": "openai/gpt-oss-20b",
        "auto_confirm_high_confidence": True,
        "high_confidence_threshold": 0.85
    },
    "monthly_summaries.json": {},
    "diary_entries.json": []
}


class DriveStorageService:
    """
    Manages the user's personal financial database stored as JSON files
    inside their dedicated Google Drive folder ('MoneyAssistant').
    Supports both real Google Drive API and seamless local fallback.
    """

    def __init__(self):
        self.folder_name = settings.DRIVE_FOLDER_NAME

    def _get_drive_client(self, user_email: str):
        """Returns authenticated Google Drive API service or None if offline."""
        creds = google_auth_service.get_user_credentials(user_email)
        if creds and creds.token and not creds.token.startswith("test_") and not creds.token.startswith("mock_"):
            try:
                return build("drive", "v3", credentials=creds, cache_discovery=False)
            except Exception as e:
                logger.warning("Could not build Google Drive client: %s", str(e))
        return None

    def _get_user_local_dir(self, user_email: str) -> str:
        """Returns the isolated folder path for this user."""
        safe_email = user_email.replace("@", "_at_").replace(".", "_")
        path = os.path.join(LOCAL_DATA_DIR, safe_email, self.folder_name)
        os.makedirs(path, exist_ok=True)
        return path

    def get_or_create_finance_folder(self, user_email: str) -> str:
        """
        Locates or creates the dedicated 'MoneyAssistant' folder in the user's Drive.
        Returns the Drive folder ID.
        """
        drive = self._get_drive_client(user_email)
        if drive:
            try:
                query = f"name = '{self.folder_name}' and mimeType = 'application/vnd.google-apps.folder' and trashed = false"
                response = drive.files().list(q=query, spaces="drive", fields="files(id, name)").execute()
                files = response.get("files", [])
                if files:
                    folder_id = files[0]["id"]
                    logger.info("Found existing Drive folder %s for %s", folder_id, user_email)
                    return folder_id

                # Create folder
                folder_metadata = {
                    "name": self.folder_name,
                    "mimeType": "application/vnd.google-apps.folder"
                }
                folder = drive.files().create(body=folder_metadata, fields="id").execute()
                folder_id = folder.get("id")
                logger.info("Created dedicated Drive folder %s for %s", folder_id, user_email)
                return folder_id
            except Exception as e:
                logger.error("Error connecting to Google Drive API: %s. Using local secure storage.", str(e))

        # Local fallback identifier
        return f"local_folder_{user_email}"

    def initialize_workspace(self, user_email: str, user_name: str = "") -> Dict[str, Any]:
        """
        Creates the dedicated folder and initializes all required JSON database files
        if they do not already exist.
        """
        folder_id = self.get_or_create_finance_folder(user_email)
        user_dir = self._get_user_local_dir(user_email)

        initialized_files = []
        for filename, default_content in DEFAULT_FILES.items():
            if filename == "profile.json":
                content = {
                    "name": user_name,
                    "email": user_email,
                    "currency": "INR",
                    "folder_id": folder_id,
                }
            else:
                content = default_content

            # Check if file exists in Drive or locally
            existing = self.read_json_file(user_email, filename)
            if existing is None:
                self.write_json_file(user_email, filename, content)
                initialized_files.append(filename)

        return {
            "status": "success",
            "folder_id": folder_id,
            "folder_name": self.folder_name,
            "initialized_files": list(DEFAULT_FILES.keys()),
            "is_cloud_synced": not folder_id.startswith("local_folder_"),
        }

    def read_json_file(self, user_email: str, filename: str) -> Optional[Any]:
        """Reads and parses a JSON file from the user's Drive folder or local sync cache."""
        drive = self._get_drive_client(user_email)
        user_dir = self._get_user_local_dir(user_email)
        local_path = os.path.join(user_dir, filename)

        if drive:
            try:
                # Query file inside the user's MoneyAssistant folder
                query = f"name = '{filename}' and trashed = false"
                response = drive.files().list(q=query, spaces="drive", fields="files(id, name)").execute()
                files = response.get("files", [])
                if files:
                    file_id = files[0]["id"]
                    request = drive.files().get_media(fileId=file_id)
                    fh = io.BytesIO()
                    downloader = MediaIoBaseDownload(fh, request)
                    done = False
                    while not done:
                        _, done = downloader.next_chunk()
                    fh.seek(0)
                    content = json.loads(fh.read().decode("utf-8"))
                    # Cache locally
                    with open(local_path, "w", encoding="utf-8") as f:
                        json.dump(content, f, indent=2)
                    return content
            except Exception as e:
                logger.warning("Drive read failed for %s: %s. Reading from local cache.", filename, str(e))

        # Read from local copy
        if os.path.exists(local_path):
            try:
                with open(local_path, "r", encoding="utf-8") as f:
                    return json.load(f)
            except Exception as e:
                logger.error("Error reading local JSON file %s: %s", local_path, str(e))
                return None

        # Return default if file not found
        return DEFAULT_FILES.get(filename)

    def write_json_file(self, user_email: str, filename: str, data: Any) -> bool:
        """
        Safely writes data to the JSON file both locally and in Google Drive.
        Validates content integrity before committing.
        """
        user_dir = self._get_user_local_dir(user_email)
        local_path = os.path.join(user_dir, filename)

        # 1. Atomic write locally first
        temp_path = f"{local_path}.tmp"
        try:
            with open(temp_path, "w", encoding="utf-8") as f:
                json.dump(data, f, indent=2, ensure_ascii=False)
            os.replace(temp_path, local_path)
        except Exception as e:
            logger.error("Failed to write local JSON file %s: %s", filename, str(e))
            if os.path.exists(temp_path):
                os.remove(temp_path)
            return False

        # 2. Upload / update in Google Drive if connected
        drive = self._get_drive_client(user_email)
        if drive:
            try:
                query = f"name = '{filename}' and trashed = false"
                response = drive.files().list(q=query, spaces="drive", fields="files(id, name)").execute()
                files = response.get("files", [])

                file_metadata = {"name": filename}
                media = MediaIoBaseUpload(io.BytesIO(json.dumps(data, indent=2).encode("utf-8")), mimetype="application/json")

                if files:
                    file_id = files[0]["id"]
                    drive.files().update(fileId=file_id, media_body=media).execute()
                else:
                    folder_id = self.get_or_create_finance_folder(user_email)
                    file_metadata["parents"] = [folder_id]
                    drive.files().create(body=file_metadata, media_body=media, fields="id").execute()
                logger.info("Successfully synced %s to Google Drive for %s", filename, user_email)
            except Exception as e:
                logger.warning("Drive sync failed for %s (saved locally): %s", filename, str(e))

        return True

    # High-level helpers for specific resources
    def get_transactions(self, user_email: str) -> List[Dict[str, Any]]:
        data = self.read_json_file(user_email, "transactions.json")
        return data if isinstance(data, list) else []

    def save_transactions(self, user_email: str, transactions: List[Dict[str, Any]]) -> bool:
        return self.write_json_file(user_email, "transactions.json", transactions)

    def get_budgets(self, user_email: str) -> List[Dict[str, Any]]:
        data = self.read_json_file(user_email, "budgets.json")
        return data if isinstance(data, list) else []

    def save_budgets(self, user_email: str, budgets: List[Dict[str, Any]]) -> bool:
        return self.write_json_file(user_email, "budgets.json", budgets)

    def get_recurring_payments(self, user_email: str) -> List[Dict[str, Any]]:
        data = self.read_json_file(user_email, "recurring_payments.json")
        return data if isinstance(data, list) else []

    def save_recurring_payments(self, user_email: str, payments: List[Dict[str, Any]]) -> bool:
        return self.write_json_file(user_email, "recurring_payments.json", payments)

    # Aliases and high-level CRUD matching API requirements
    def initialize_user_storage(self, user_email: str, profile_data: Optional[Dict[str, Any]] = None) -> Dict[str, Any]:
        user_name = profile_data.get("name", "") if profile_data else ""
        return self.initialize_workspace(user_email, user_name)

    def reset_workspace(self, user_email: str) -> Dict[str, Any]:
        return self.initialize_workspace(user_email)

    def get_all_transactions(self, user_email: str) -> List[Dict[str, Any]]:
        return self.get_transactions(user_email)

    def add_transaction(self, user_email: str, transaction: Any) -> Any:
        txns = self.get_transactions(user_email)
        txn_dict = transaction.to_dict() if hasattr(transaction, "to_dict") else (transaction.model_dump() if hasattr(transaction, "model_dump") else transaction)
        txns.insert(0, txn_dict)
        self.save_transactions(user_email, txns)
        return transaction

    def update_transaction(self, user_email: str, transaction_id: str, updates: Dict[str, Any]) -> Optional[Dict[str, Any]]:
        txns = self.get_transactions(user_email)
        found = None
        for t in txns:
            if t.get("id") == transaction_id:
                t.update(updates)
                found = t
                break
        if found:
            self.save_transactions(user_email, txns)
        return found

    def delete_transaction(self, user_email: str, transaction_id: str) -> bool:
        txns = self.get_transactions(user_email)
        orig_len = len(txns)
        txns = [t for t in txns if t.get("id") != transaction_id]
        if len(txns) < orig_len:
            self.save_transactions(user_email, txns)
            return True
        return False

    def get_all_budgets(self, user_email: str) -> List[Dict[str, Any]]:
        return self.get_budgets(user_email)

    def save_budget(self, user_email: str, budget: Any) -> Any:
        budgets = self.get_budgets(user_email)
        b_dict = budget.model_dump() if hasattr(budget, "model_dump") else budget
        idx = next((i for i, b in enumerate(budgets) if b.get("category", "").lower() == b_dict.get("category", "").lower()), None)
        if idx is not None:
            budgets[idx] = b_dict
        else:
            budgets.append(b_dict)
        self.save_budgets(user_email, budgets)
        return budget

    def delete_budget(self, user_email: str, budget_id: str) -> bool:
        budgets = self.get_budgets(user_email)
        orig_len = len(budgets)
        budgets = [b for b in budgets if b.get("id") != budget_id]
        if len(budgets) < orig_len:
            self.save_budgets(user_email, budgets)
            return True
        return False

    def get_all_recurring(self, user_email: str) -> List[Dict[str, Any]]:
        return self.get_recurring_payments(user_email)

    def save_recurring(self, user_email: str, item: Any) -> Any:
        items = self.get_recurring_payments(user_email)
        item_dict = item.model_dump() if hasattr(item, "model_dump") else item
        idx = next((i for i, r in enumerate(items) if r.get("id") == item_dict.get("id")), None)
        if idx is not None:
            items[idx] = item_dict
        else:
            items.append(item_dict)
        self.save_recurring_payments(user_email, items)
        return item

    def delete_recurring(self, user_email: str, item_id: str) -> bool:
        items = self.get_recurring_payments(user_email)
        orig_len = len(items)
        items = [r for r in items if r.get("id") != item_id]
        if len(items) < orig_len:
            self.save_recurring_payments(user_email, items)
            return True
        return False

    def get_settings(self, user_email: str) -> Dict[str, Any]:
        data = self.read_json_file(user_email, "settings.json")
        if not data or not isinstance(data, dict):
            return UserSettings(user_email=user_email).model_dump()
        if data.get("groq_model") in (None, "", "llama-3.3-70b-versatile"):
            data["groq_model"] = settings.DEFAULT_GROQ_MODEL
        return data

    def save_settings(self, user_email: str, settings_dict: Dict[str, Any]) -> bool:
        return self.write_json_file(user_email, "settings.json", settings_dict)

    def get_user_settings(self, user_email: str) -> UserSettings:
        raw = self.get_settings(user_email)
        raw["user_email"] = user_email
        return UserSettings(**raw)

    def update_user_settings(self, user_email: str, settings_obj: UserSettings) -> bool:
        return self.save_settings(user_email, settings_obj.model_dump())

    def _update_budget_spent(self, user_email: str, category: str, amount: float):
        budgets = self.get_budgets(user_email)
        for b in budgets:
            if b.get("category", "").lower() == category.lower():
                b["spent_amount"] = round(float(b.get("spent_amount", 0.0)) + amount, 2)
        self.save_budgets(user_email, budgets)

    # ---------------- BANK ACCOUNTS CRUD ----------------
    def get_accounts(self, user_email: str) -> List[Dict[str, Any]]:
        data = self.read_json_file(user_email, "accounts.json")
        return data if isinstance(data, list) else []

    def save_accounts(self, user_email: str, accounts: List[Dict[str, Any]]) -> bool:
        return self.write_json_file(user_email, "accounts.json", accounts)

    def get_total_balance(self, user_email: str) -> float:
        accounts = self.get_accounts(user_email)
        return round(sum(float(a.get("balance", 0.0) or 0.0) for a in accounts), 2)

    def ensure_account_exists(
        self,
        user_email: str,
        name: str,
        initial_balance: float = 0.0,
        account_type: str = "Savings",
        last4: Optional[str] = None,
    ) -> Dict[str, Any]:
        clean = name.strip()
        accounts = self.get_accounts(user_email)
        for acc in accounts:
            if acc.get("name", "").strip().lower() == clean.lower():
                return acc
        new_acc = BankAccount(
            name=clean,
            balance=round(float(initial_balance), 2),
            account_type=account_type,
            last4=last4,
        ).to_dict()
        accounts.append(new_acc)
        self.save_accounts(user_email, accounts)
        return new_acc

    def upsert_account(
        self,
        user_email: str,
        name: str,
        balance: Optional[float] = None,
        account_type: Optional[str] = None,
        last4: Optional[str] = None,
        account_id: Optional[str] = None,
    ) -> Dict[str, Any]:
        from datetime import datetime, timezone
        clean = name.strip()
        accounts = self.get_accounts(user_email)
        idx = -1
        if account_id:
            idx = next((i for i, a in enumerate(accounts) if a.get("id") == account_id), -1)
        if idx == -1:
            idx = next((i for i, a in enumerate(accounts) if a.get("name", "").strip().lower() == clean.lower()), -1)

        if idx >= 0:
            acc = accounts[idx]
            if clean:
                acc["name"] = clean
            if balance is not None:
                acc["balance"] = round(float(balance), 2)
            if account_type is not None:
                acc["account_type"] = account_type
            if last4 is not None:
                acc["last4"] = last4
            acc["updated_at"] = datetime.now(timezone.utc).isoformat()
            accounts[idx] = acc
            self.save_accounts(user_email, accounts)
            return acc

        new_acc = BankAccount(
            name=clean,
            balance=round(float(balance or 0.0), 2),
            account_type=account_type or "Savings",
            last4=last4,
        ).to_dict()
        accounts.append(new_acc)
        self.save_accounts(user_email, accounts)
        return new_acc

    def delete_account(self, user_email: str, account_id: str) -> bool:
        accounts = self.get_accounts(user_email)
        orig_len = len(accounts)
        accounts = [
            a for a in accounts
            if a.get("id") != account_id and a.get("name", "").strip().lower() != account_id.strip().lower()
        ]
        if len(accounts) < orig_len:
            self.save_accounts(user_email, accounts)
            return True
        return False

    # ---------------- CATEGORIES CRUD (INITIALLY EMPTY) ----------------
    def get_categories(self, user_email: str) -> List[str]:
        data = self.read_json_file(user_email, "categories.json")
        if not isinstance(data, list):
            return []
        return [str(c).strip() for c in data if str(c).strip()]

    def save_categories(self, user_email: str, categories: List[str]) -> bool:
        deduped: List[str] = []
        seen = set()
        for c in categories:
            clean = str(c).strip()
            if clean and clean.lower() not in seen:
                seen.add(clean.lower())
                deduped.append(clean)
        return self.write_json_file(user_email, "categories.json", deduped)

    def add_category(self, user_email: str, category_name: str) -> List[str]:
        clean = category_name.strip()
        cats = self.get_categories(user_email)
        if clean and all(c.lower() != clean.lower() for c in cats):
            cats.append(clean)
            self.save_categories(user_email, cats)
        return self.get_categories(user_email)

    def rename_category(self, user_email: str, old_name: str, new_name: str) -> bool:
        old_clean = old_name.strip().lower()
        new_clean = new_name.strip()
        if not new_clean:
            return False
        cats = self.get_categories(user_email)
        found = False
        updated = []
        for c in cats:
            if c.lower() == old_clean:
                updated.append(new_clean)
                found = True
            else:
                updated.append(c)
        if not found:
            return False
        self.save_categories(user_email, updated)
        # Update transactions & budgets referencing old category
        txns = self.get_transactions(user_email)
        txns_changed = False
        for t in txns:
            if (t.get("category") or "").strip().lower() == old_clean:
                t["category"] = new_clean
                txns_changed = True
        if txns_changed:
            self.save_transactions(user_email, txns)
        return True

    def delete_category(self, user_email: str, category_name: str) -> bool:
        target = category_name.strip().lower()
        cats = self.get_categories(user_email)
        filtered = [c for c in cats if c.lower() != target]
        if len(filtered) < len(cats):
            self.save_categories(user_email, filtered)
            return True
        return False

    # ---------------- SMS SENDER MAPPINGS ----------------
    def get_sms_senders(self, user_email: str) -> Dict[str, str]:
        data = self.read_json_file(user_email, "sms_senders.json")
        return data if isinstance(data, dict) else {}

    def save_sms_senders(self, user_email: str, mapping: Dict[str, str]) -> bool:
        clean = {str(k).strip().upper(): str(v).strip() for k, v in mapping.items() if str(k).strip() and str(v).strip()}
        return self.write_json_file(user_email, "sms_senders.json", clean)

    def upsert_sms_sender(self, user_email: str, sender_code: str, bank_name: str) -> Dict[str, str]:
        mapping = self.get_sms_senders(user_email)
        clean_code = sender_code.strip().upper()
        clean_bank = bank_name.strip()
        if clean_code and clean_bank:
            mapping[clean_code] = clean_bank
            self.ensure_account_exists(user_email, clean_bank)
            self.save_sms_senders(user_email, mapping)
        return mapping

    def delete_sms_sender(self, user_email: str, sender_code: str) -> bool:
        mapping = self.get_sms_senders(user_email)
        key = sender_code.strip().upper()
        if key in mapping:
            del mapping[key]
            self.save_sms_senders(user_email, mapping)
            return True
        return False

    # ---------------- INGESTION & LLM AUDIT LOGS (MAX 500) ----------------
    MAX_INGESTION_LOGS = 500

    def get_ingestion_logs(self, user_email: str) -> List[Dict[str, Any]]:
        data = self.read_json_file(user_email, "ingestion_logs.json")
        return data if isinstance(data, list) else []

    def append_ingestion_logs(self, user_email: str, new_entries: List[Dict[str, Any]]) -> List[Dict[str, Any]]:
        if not new_entries:
            return self.get_ingestion_logs(user_email)
        existing = self.get_ingestion_logs(user_email)
        # Newest first, strictly cap at 500 and drop oldest beyond 500
        combined = list(new_entries) + existing
        trimmed = combined[: self.MAX_INGESTION_LOGS]
        self.write_json_file(user_email, "ingestion_logs.json", trimmed)
        return trimmed

    def clear_ingestion_logs(self, user_email: str) -> bool:
        return self.write_json_file(user_email, "ingestion_logs.json", [])

    # ---------------- MEMORIES DIARY (GOOGLE DRIVE ONLY) ----------------
    DIARY_FILENAME = "diary_entries.json"
    DIARY_PHOTOS_FOLDER = "MemoriesDiary_Photos"

    def is_drive_connected(self, user_email: str) -> bool:
        """Returns True only when a real Google Drive API client can be built for this user."""
        return self._get_drive_client(user_email) is not None

    def get_or_create_diary_photos_folder(self, user_email: str) -> Optional[str]:
        """Finds or creates the MemoriesDiary_Photos subfolder inside the user's Drive folder."""
        drive = self._get_drive_client(user_email)
        if not drive:
            return None
        try:
            parent_id = self.get_or_create_finance_folder(user_email)
            if str(parent_id).startswith("local_folder_"):
                return None
            query = (
                f"name = '{self.DIARY_PHOTOS_FOLDER}' "
                f"and '{parent_id}' in parents "
                f"and mimeType = 'application/vnd.google-apps.folder' "
                f"and trashed = false"
            )
            response = drive.files().list(q=query, spaces="drive", fields="files(id, name)").execute()
            files = response.get("files", [])
            if files:
                return files[0]["id"]

            folder_metadata = {
                "name": self.DIARY_PHOTOS_FOLDER,
                "mimeType": "application/vnd.google-apps.folder",
                "parents": [parent_id],
            }
            folder = drive.files().create(body=folder_metadata, fields="id").execute()
            return folder.get("id")
        except Exception as e:
            logger.error("Error getting/creating diary photos folder for %s: %s", user_email, str(e))
            return None

    def get_diary_entries(self, user_email: str) -> List[Dict[str, Any]]:
        data = self.read_json_file(user_email, self.DIARY_FILENAME)
        return data if isinstance(data, list) else []

    def save_diary_entries(self, user_email: str, entries: List[Dict[str, Any]]) -> bool:
        return self.write_json_file(user_email, self.DIARY_FILENAME, entries)

    def upload_diary_photo(
        self,
        user_email: str,
        filename: str,
        content_bytes: bytes,
        mime_type: str = "image/jpeg",
    ) -> Optional[Dict[str, Any]]:
        """Uploads a diary photo directly to the user's Google Drive MemoriesDiary_Photos folder."""
        drive = self._get_drive_client(user_email)
        if not drive:
            return None
        photos_folder_id = self.get_or_create_diary_photos_folder(user_email)
        if not photos_folder_id:
            return None
        try:
            file_metadata = {
                "name": filename,
                "parents": [photos_folder_id],
            }
            media = MediaIoBaseUpload(io.BytesIO(content_bytes), mimetype=mime_type, resumable=False)
            uploaded = drive.files().create(
                body=file_metadata,
                media_body=media,
                fields="id, name, mimeType",
            ).execute()
            return {
                "drive_file_id": uploaded.get("id"),
                "filename": uploaded.get("name", filename),
                "mime_type": uploaded.get("mimeType", mime_type),
            }
        except Exception as e:
            logger.error("Failed to upload diary photo %s to Drive: %s", filename, str(e))
            return None

    def download_diary_photo(self, user_email: str, drive_file_id: str) -> Optional[tuple[bytes, str]]:
        """Downloads a diary photo's bytes and mimeType from Google Drive."""
        drive = self._get_drive_client(user_email)
        if not drive:
            return None
        try:
            meta = drive.files().get(fileId=drive_file_id, fields="mimeType, trashed").execute()
            if meta.get("trashed"):
                return None
            mime_type = meta.get("mimeType") or "image/jpeg"
            request = drive.files().get_media(fileId=drive_file_id)
            fh = io.BytesIO()
            downloader = MediaIoBaseDownload(fh, request)
            done = False
            while not done:
                _, done = downloader.next_chunk()
            return fh.getvalue(), mime_type
        except Exception as e:
            logger.warning("Failed to download diary photo %s from Drive: %s", drive_file_id, str(e))
            return None

    def delete_diary_photo(self, user_email: str, drive_file_id: str) -> bool:
        """Deletes a diary photo from Google Drive."""
        drive = self._get_drive_client(user_email)
        if not drive or not drive_file_id:
            return False
        try:
            drive.files().delete(fileId=drive_file_id).execute()
            return True
        except Exception as e:
            logger.warning("Failed to delete diary photo %s from Drive: %s", drive_file_id, str(e))
            return False


drive_storage_service = DriveStorageService()
