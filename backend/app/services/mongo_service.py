import uuid
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, List, Optional, Tuple

from motor.motor_asyncio import AsyncIOMotorClient, AsyncIOMotorDatabase
from pymongo import MongoClient

from app.config import settings
from app.utils.logging import logger


class AccountAlreadyExistsError(Exception):
    pass


class AccountAuthError(Exception):
    pass


class AccountAlreadyLoggedInError(Exception):
    pass


class MongoUnavailableError(Exception):
    pass


class MongoUserService:
    """Lightweight MongoDB service for recording and querying user logins."""

    def __init__(self) -> None:
        self._client: Optional[AsyncIOMotorClient] = None
        self._sync_client: Optional[MongoClient] = None
        self._indexes_created: bool = False
        self._account_indexes_created: bool = False
        self._diary_share_indexes_created: bool = False
        self._vault_down_until: float = 0.0
        self._vault_miss_cache: Dict[str, float] = {}

    @property
    def is_configured(self) -> bool:
        return bool(settings.MONGODB_URI and settings.MONGODB_URI.strip())

    def _get_client(self) -> Optional[AsyncIOMotorClient]:
        if not self.is_configured:
            return None
        if self._client is None:
            self._client = AsyncIOMotorClient(
                settings.MONGODB_URI.strip(),
                serverSelectionTimeoutMS=10000,
                connectTimeoutMS=8000,
                socketTimeoutMS=10000,
            )
        return self._client

    def _get_sync_client(self) -> Optional[MongoClient]:
        if not self.is_configured:
            return None
        if self._sync_client is None:
            self._sync_client = MongoClient(
                settings.MONGODB_URI.strip(),
                serverSelectionTimeoutMS=10000,
                connectTimeoutMS=8000,
                socketTimeoutMS=10000,
            )
        return self._sync_client

    def _get_db(self) -> Optional[AsyncIOMotorDatabase]:
        client = self._get_client()
        if client is None:
            return None
        return client[settings.MONGODB_DB_NAME]

    @staticmethod
    def _build_login_update(
        profile: Dict[str, Any],
        auth_method: str,
    ) -> Optional[Tuple[Dict[str, Any], Dict[str, Any]]]:
        email = (profile.get("email") or "").strip().lower()
        if not email:
            return None

        now = datetime.now(timezone.utc)
        filter_doc = {"email": email}
        update_doc = {
            "$set": {
                "email": email,
                "name": profile.get("name", "User"),
                "picture": profile.get("picture", ""),
                "google_id": profile.get("id", ""),
                "last_login_at": now,
                "last_auth_method": auth_method,
            },
            "$setOnInsert": {
                "first_login_at": now,
            },
            "$inc": {
                "login_count": 1,
            },
        }
        return filter_doc, update_doc

    async def _ensure_indexes(self, db: AsyncIOMotorDatabase) -> None:
        if self._indexes_created:
            return
        await db["users"].create_index("email", unique=True)
        self._indexes_created = True

    async def record_user_login(
        self,
        profile: Dict[str, Any],
        auth_method: str = "google",
    ) -> bool:
        """Upsert user profile and increment login metadata in MongoDB.

        Returns True if recorded, False if MongoDB is unconfigured or unavailable.
        Never raises so authentication is not blocked by telemetry/DB issues.
        """
        built = self._build_login_update(profile, auth_method)
        if built is None:
            return False
        filter_doc, update_doc = built

        try:
            db = self._get_db()
            if db is None:
                return False
            await self._ensure_indexes(db)
            await db["users"].update_one(filter_doc, update_doc, upsert=True)
            return True
        except Exception as exc:
            logger.warning("Failed to record user login in MongoDB for %s: %s", filter_doc["email"], str(exc))
            return False

    def record_user_login_sync(
        self,
        profile: Dict[str, Any],
        auth_method: str = "dev_login",
    ) -> bool:
        """Synchronous variant for sync endpoints such as dev_login."""
        built = self._build_login_update(profile, auth_method)
        if built is None:
            return False
        filter_doc, update_doc = built

        try:
            client = self._get_sync_client()
            if client is None:
                return False
            db = client[settings.MONGODB_DB_NAME]
            if not self._indexes_created:
                db["users"].create_index("email", unique=True)
                self._indexes_created = True
            db["users"].update_one(filter_doc, update_doc, upsert=True)
            return True
        except Exception as exc:
            logger.warning("Failed to record user login in MongoDB for %s: %s", filter_doc["email"], str(exc))
            return False

    # ---- Encrypted Google token vault persistence (survives ephemeral hosts like Render) ----
    def save_vault_blob_sync(self, user_email: str, encrypted_blob: str) -> bool:
        """Persist the already Fernet-encrypted token vault for a user."""
        import time
        if time.time() < self._vault_down_until:
            return False
        try:
            client = self._get_sync_client()
            if client is None:
                return False
            db = client[settings.MONGODB_DB_NAME]
            self._vault_miss_cache.pop(user_email, None)
            db["google_vaults"].update_one(
                {"email": user_email},
                {"$set": {"email": user_email, "blob": encrypted_blob}},
                upsert=True,
            )
            return True
        except Exception as exc:
            self._vault_down_until = time.time() + 60.0
            logger.warning("Failed to persist token vault for %s: %s", user_email, str(exc))
            return False

    def load_vault_blob_sync(self, user_email: str) -> Optional[str]:
        import time
        now = time.time()
        # Avoid hammering/blocking on Mongo: honour a cooldown after failures and cache misses.
        if now < self._vault_down_until or self._vault_miss_cache.get(user_email, 0.0) > now:
            return None
        try:
            client = self._get_sync_client()
            if client is None:
                return None
            db = client[settings.MONGODB_DB_NAME]
            doc = db["google_vaults"].find_one({"email": user_email})
            if not doc:
                self._vault_miss_cache[user_email] = now + 60.0
                return None
            return doc.get("blob")
        except Exception as exc:
            self._vault_down_until = now + 60.0
            logger.warning("Failed to load token vault for %s: %s", user_email, str(exc))
            return None

    def delete_vault_blob_sync(self, user_email: str) -> None:
        try:
            client = self._get_sync_client()
            if client is not None:
                client[settings.MONGODB_DB_NAME]["google_vaults"].delete_one({"email": user_email})
        except Exception:
            pass

    async def ping(self) -> bool:
        """Check whether MongoDB is configured and reachable."""
        client = self._get_client()
        if client is None:
            return False
        try:
            await client.admin.command("ping")
            return True
        except Exception as exc:
            logger.warning("MongoDB ping failed: %s", str(exc))
            return False

    async def _ensure_account_indexes(self, db: AsyncIOMotorDatabase) -> None:
        if self._account_indexes_created:
            return
        await db["accounts"].create_index("user_id", unique=True)
        self._account_indexes_created = True

    async def register_account(
        self,
        user_id: str,
        encrypted_password: str,
        name: str,
        device_id: str = "",
    ) -> Dict[str, Any]:
        """Create a new user account in MongoDB and mark it logged in."""
        norm_id = user_id.strip().lower()
        now = datetime.now(timezone.utc)
        try:
            db = self._get_db()
            if db is None:
                raise MongoUnavailableError("Internet / database connection is required to create an account.")
            await self._ensure_account_indexes(db)
            existing = await db["accounts"].find_one({"user_id": norm_id})
            if existing is not None:
                raise AccountAlreadyExistsError("User ID already exists. Please sign in instead.")

            session_id = uuid.uuid4().hex
            doc = {
                "user_id": norm_id,
                "encrypted_password": encrypted_password,
                "name": name.strip() or norm_id,
                "is_logged_in": True,
                "active_device_id": device_id.strip() or "default_device",
                "active_session_id": session_id,
                "first_login_at": now,
                "last_login_at": now,
                "last_logout_at": None,
                "login_count": 1,
            }
            await db["accounts"].insert_one(doc)
            return {
                "user_id": norm_id,
                "name": doc["name"],
                "is_logged_in": True,
                "session_id": session_id,
            }
        except (AccountAlreadyExistsError, MongoUnavailableError):
            raise
        except Exception as exc:
            logger.error("MongoDB register_account failed for %s: %s", norm_id, str(exc))
            raise MongoUnavailableError("Unable to reach database. Please check your internet connection.")

    async def login_account(
        self,
        user_id: str,
        password: str,
        device_id: str,
        verify_password_fn: Callable[[str, str], bool],
        force_login: bool = False,
    ) -> Dict[str, Any]:
        """Authenticate user against MongoDB and enforce single-active-session lock."""
        norm_id = user_id.strip().lower()
        norm_device = device_id.strip() or "default_device"
        now = datetime.now(timezone.utc)
        try:
            db = self._get_db()
            if db is None:
                raise MongoUnavailableError("Internet / database connection is required to log in.")
            await self._ensure_account_indexes(db)
            user_doc = await db["accounts"].find_one({"user_id": norm_id})
            if user_doc is None:
                raise AccountAuthError("Invalid User ID or password.")

            if not verify_password_fn(password, user_doc.get("encrypted_password", "")):
                raise AccountAuthError("Invalid User ID or password.")

            if user_doc.get("is_logged_in") is True and not force_login:
                active_device = (user_doc.get("active_device_id") or "").strip()
                if active_device and active_device != norm_device:
                    raise AccountAlreadyLoggedInError(
                        "This account is already logged in on another device. Please log out there first."
                    )

            session_id = uuid.uuid4().hex
            await db["accounts"].update_one(
                {"user_id": norm_id},
                {
                    "$set": {
                        "is_logged_in": True,
                        "active_device_id": norm_device,
                        "active_session_id": session_id,
                        "last_login_at": now,
                    },
                    "$inc": {"login_count": 1},
                },
            )
            return {
                "user_id": norm_id,
                "name": user_doc.get("name", norm_id),
                "is_logged_in": True,
                "session_id": session_id,
            }
        except (AccountAuthError, AccountAlreadyLoggedInError, MongoUnavailableError):
            raise
        except Exception as exc:
            logger.error("MongoDB login_account failed for %s: %s", norm_id, str(exc))
            raise MongoUnavailableError("Unable to reach database. Please check your internet connection.")

    async def logout_account(self, user_id: str, device_id: str = "") -> bool:
        """Mark account as logged out in MongoDB. Requires internet/MongoDB."""
        norm_id = user_id.strip().lower()
        now = datetime.now(timezone.utc)
        try:
            db = self._get_db()
            if db is None:
                raise MongoUnavailableError("Internet / database connection is required to log out.")
            await self._ensure_account_indexes(db)
            await db["accounts"].update_one(
                {"user_id": norm_id},
                {
                    "$set": {
                        "is_logged_in": False,
                        "active_device_id": "",
                        "active_session_id": "",
                        "last_logout_at": now,
                    }
                },
            )
            return True
        except MongoUnavailableError:
            raise
        except Exception as exc:
            logger.error("MongoDB logout_account failed for %s: %s", norm_id, str(exc))
            raise MongoUnavailableError("Unable to reach database to log out. Please check your internet connection.")

    async def validate_account_session(self, user_id: str, session_id: str) -> bool:
        """Verify that the given session_id is still the active session for user_id."""
        if not session_id or not user_id:
            return True
        norm_id = user_id.strip().lower()
        try:
            db = self._get_db()
            if db is None:
                return True
            user_doc = await db["accounts"].find_one({"user_id": norm_id})
            if user_doc is None:
                return True
            return bool(
                user_doc.get("is_logged_in") is True
                and user_doc.get("active_session_id") == session_id
            )
        except Exception as exc:
            logger.warning("MongoDB validate_account_session failed for %s: %s", norm_id, str(exc))
            return True

    async def close(self) -> None:
        if self._client is not None:
            self._client.close()
            self._client = None
        if self._sync_client is not None:
            self._sync_client.close()
            self._sync_client = None
        self._indexes_created = False
        self._account_indexes_created = False
        self._diary_share_indexes_created = False

    MAX_DIARY_CONTACTS = 10
    SHARE_TTL_HOURS = 24

    async def _ensure_diary_share_indexes(self, db: AsyncIOMotorDatabase) -> None:
        if self._diary_share_indexes_created:
            return
        await db["diary_contacts"].create_index("owner_user_id", unique=True)
        await db["diary_shares"].create_index([("owner_user_id", 1), ("entry_id", 1)], unique=True)
        await db["diary_shares"].create_index("shared_with")
        await db["diary_shares"].create_index("expires_at", expireAfterSeconds=0)
        self._diary_share_indexes_created = True

    async def _lookup_registered_user(self, db: AsyncIOMotorDatabase, user_id: str) -> Optional[Dict[str, str]]:
        """Find a registered user by user_id in accounts or users without exposing a directory."""
        norm_id = user_id.strip().lower()
        if not norm_id:
            return None
        acc = await db["accounts"].find_one({"user_id": norm_id}, {"user_id": 1, "name": 1})
        if acc:
            return {"user_id": norm_id, "name": str(acc.get("name") or norm_id)}
        usr = await db["users"].find_one({"email": norm_id}, {"email": 1, "name": 1})
        if usr:
            return {"user_id": norm_id, "name": str(usr.get("name") or norm_id)}
        return None

    async def get_user_display_name(self, user_id: str) -> str:
        norm_id = user_id.strip().lower()
        db = self._get_db()
        if db is None or not norm_id:
            return norm_id
        found = await self._lookup_registered_user(db, norm_id)
        return found["name"] if found else norm_id

    async def get_diary_contacts(self, owner_user_id: str) -> List[Dict[str, str]]:
        """Return only the user's own previously added share contacts (max 10)."""
        norm_owner = owner_user_id.strip().lower()
        db = self._get_db()
        if db is None:
            return []
        await self._ensure_diary_share_indexes(db)
        doc = await db["diary_contacts"].find_one({"owner_user_id": norm_owner})
        if not doc:
            return []
        contacts = doc.get("contacts") or []
        return [
            {"user_id": str(c.get("user_id", "")), "name": str(c.get("name", c.get("user_id", "")))}
            for c in contacts[: self.MAX_DIARY_CONTACTS]
            if c.get("user_id")
        ]

    async def add_diary_contact(self, owner_user_id: str, target_user_id: str) -> List[Dict[str, str]]:
        """Manually add a single user_id to the owner's saved share list (max 10)."""
        norm_owner = owner_user_id.strip().lower()
        norm_target = target_user_id.strip().lower()
        if not norm_target:
            raise ValueError("Please enter a User ID.")
        if norm_target == norm_owner:
            raise ValueError("You cannot add your own User ID.")

        db = self._get_db()
        if db is None:
            raise MongoUnavailableError("Database connection is required to add a family member ID.")
        await self._ensure_diary_share_indexes(db)

        found = await self._lookup_registered_user(db, norm_target)
        if not found:
            raise ValueError(f"User ID '{norm_target}' was not found.")

        doc = await db["diary_contacts"].find_one({"owner_user_id": norm_owner})
        contacts: List[Dict[str, str]] = list((doc or {}).get("contacts") or [])
        if any(c.get("user_id") == norm_target for c in contacts):
            return contacts

        if len(contacts) >= self.MAX_DIARY_CONTACTS:
            raise ValueError(f"You can save up to {self.MAX_DIARY_CONTACTS} people only.")

        contacts.append(found)
        await db["diary_contacts"].update_one(
            {"owner_user_id": norm_owner},
            {"$set": {"owner_user_id": norm_owner, "contacts": contacts, "updated_at": datetime.now(timezone.utc)}},
            upsert=True,
        )
        return contacts

    async def remove_diary_contact(self, owner_user_id: str, target_user_id: str) -> List[Dict[str, str]]:
        norm_owner = owner_user_id.strip().lower()
        norm_target = target_user_id.strip().lower()
        db = self._get_db()
        if db is None:
            raise MongoUnavailableError("Database connection is required.")
        await self._ensure_diary_share_indexes(db)

        doc = await db["diary_contacts"].find_one({"owner_user_id": norm_owner})
        contacts = [c for c in ((doc or {}).get("contacts") or []) if c.get("user_id") != norm_target]
        await db["diary_contacts"].update_one(
            {"owner_user_id": norm_owner},
            {"$set": {"owner_user_id": norm_owner, "contacts": contacts, "updated_at": datetime.now(timezone.utc)}},
            upsert=True,
        )
        return contacts

    async def upsert_diary_share(
        self,
        owner_user_id: str,
        entry_id: str,
        recipient_ids: List[str],
        photo_file_ids: List[str],
    ) -> Optional[Dict[str, Any]]:
        """Create/update a 24-hour share record in MongoDB and remember added IDs (max 10)."""
        norm_owner = owner_user_id.strip().lower()
        cleaned_ids: List[str] = []
        seen = set()
        for raw in recipient_ids:
            rid = str(raw).strip().lower()
            if rid and rid != norm_owner and rid not in seen:
                seen.add(rid)
                cleaned_ids.append(rid)

        if len(cleaned_ids) > self.MAX_DIARY_CONTACTS:
            raise ValueError(f"You can share with at most {self.MAX_DIARY_CONTACTS} people.")

        db = self._get_db()
        if db is None:
            if cleaned_ids:
                raise MongoUnavailableError("Database connection is required to share a memory.")
            return None
        await self._ensure_diary_share_indexes(db)

        if not cleaned_ids:
            await db["diary_shares"].delete_one({"owner_user_id": norm_owner, "entry_id": entry_id})
            return None

        # Validate each recipient exists and auto-save to contacts (up to 10) for repeat use
        validated: List[Dict[str, str]] = []
        for rid in cleaned_ids:
            found = await self._lookup_registered_user(db, rid)
            if not found:
                raise ValueError(f"User ID '{rid}' was not found.")
            validated.append(found)

        contacts_doc = await db["diary_contacts"].find_one({"owner_user_id": norm_owner})
        existing_contacts: List[Dict[str, str]] = list((contacts_doc or {}).get("contacts") or [])
        existing_ids = {c.get("user_id") for c in existing_contacts}
        for person in validated:
            if person["user_id"] not in existing_ids and len(existing_contacts) < self.MAX_DIARY_CONTACTS:
                existing_contacts.append(person)
                existing_ids.add(person["user_id"])
        await db["diary_contacts"].update_one(
            {"owner_user_id": norm_owner},
            {"$set": {"owner_user_id": norm_owner, "contacts": existing_contacts, "updated_at": datetime.now(timezone.utc)}},
            upsert=True,
        )

        now = datetime.now(timezone.utc)
        expires_at = now + timedelta(hours=self.SHARE_TTL_HOURS)
        owner_name = await self.get_user_display_name(norm_owner)
        share_doc = {
            "owner_user_id": norm_owner,
            "owner_name": owner_name,
            "entry_id": entry_id,
            "shared_with": cleaned_ids,
            "photo_file_ids": [str(fid) for fid in photo_file_ids if fid],
            "created_at": now,
            "expires_at": expires_at,
        }
        await db["diary_shares"].update_one(
            {"owner_user_id": norm_owner, "entry_id": entry_id},
            {"$set": share_doc},
            upsert=True,
        )
        return {
            "entry_id": entry_id,
            "owner_user_id": norm_owner,
            "owner_name": owner_name,
            "shared_with": cleaned_ids,
            "expires_at": expires_at.isoformat(),
        }

    async def get_shares_by_owner(self, owner_user_id: str) -> Dict[str, Dict[str, Any]]:
        norm_owner = owner_user_id.strip().lower()
        db = self._get_db()
        if db is None:
            return {}
        await self._ensure_diary_share_indexes(db)
        now = datetime.now(timezone.utc)
        cursor = db["diary_shares"].find({"owner_user_id": norm_owner, "expires_at": {"$gt": now}})
        result: Dict[str, Dict[str, Any]] = {}
        async for doc in cursor:
            eid = str(doc.get("entry_id", ""))
            if eid:
                exp = doc.get("expires_at")
                result[eid] = {
                    "shared_with": list(doc.get("shared_with") or []),
                    "expires_at": exp.isoformat() if isinstance(exp, datetime) else str(exp or ""),
                }
        return result

    async def get_active_shares_for_recipient(self, recipient_user_id: str) -> List[Dict[str, Any]]:
        norm_recipient = recipient_user_id.strip().lower()
        db = self._get_db()
        if db is None:
            return []
        await self._ensure_diary_share_indexes(db)
        now = datetime.now(timezone.utc)
        cursor = db["diary_shares"].find(
            {"shared_with": norm_recipient, "expires_at": {"$gt": now}}
        ).sort("created_at", -1)
        shares: List[Dict[str, Any]] = []
        async for doc in cursor:
            exp = doc.get("expires_at")
            shares.append({
                "owner_user_id": str(doc.get("owner_user_id", "")),
                "owner_name": str(doc.get("owner_name") or doc.get("owner_user_id", "")),
                "entry_id": str(doc.get("entry_id", "")),
                "shared_with": list(doc.get("shared_with") or []),
                "photo_file_ids": list(doc.get("photo_file_ids") or []),
                "expires_at": exp.isoformat() if isinstance(exp, datetime) else str(exp or ""),
            })
        return shares

    async def get_active_share_for_entry(self, owner_user_id: str, entry_id: str) -> Optional[Dict[str, Any]]:
        norm_owner = owner_user_id.strip().lower()
        db = self._get_db()
        if db is None:
            return None
        await self._ensure_diary_share_indexes(db)
        now = datetime.now(timezone.utc)
        doc = await db["diary_shares"].find_one(
            {"owner_user_id": norm_owner, "entry_id": entry_id, "expires_at": {"$gt": now}}
        )
        if not doc:
            return None
        exp = doc.get("expires_at")
        return {
            "owner_user_id": str(doc.get("owner_user_id", "")),
            "owner_name": str(doc.get("owner_name") or doc.get("owner_user_id", "")),
            "entry_id": str(doc.get("entry_id", "")),
            "shared_with": list(doc.get("shared_with") or []),
            "photo_file_ids": list(doc.get("photo_file_ids") or []),
            "expires_at": exp.isoformat() if isinstance(exp, datetime) else str(exp or ""),
        }

    async def delete_diary_share(self, owner_user_id: str, entry_id: str) -> None:
        norm_owner = owner_user_id.strip().lower()
        db = self._get_db()
        if db is None:
            return
        await self._ensure_diary_share_indexes(db)
        await db["diary_shares"].delete_one({"owner_user_id": norm_owner, "entry_id": entry_id})


mongo_user_service = MongoUserService()
