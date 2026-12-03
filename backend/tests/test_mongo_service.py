from unittest.mock import AsyncMock, MagicMock, patch

import pytest
from fastapi.testclient import TestClient

from app.main import app
from app.security.credential_encryption import credential_cipher
from app.services.mongo_service import MongoUserService


@pytest.mark.asyncio
async def test_record_user_login_returns_false_when_unconfigured(monkeypatch):
    monkeypatch.setattr("app.services.mongo_service.settings.MONGODB_URI", "")
    svc = MongoUserService()
    assert svc.is_configured is False
    result = await svc.record_user_login({"email": "alice@example.com", "name": "Alice"})
    assert result is False


@pytest.mark.asyncio
async def test_record_user_login_upserts_user_profile(monkeypatch):
    monkeypatch.setattr("app.services.mongo_service.settings.MONGODB_URI", "mongodb+srv://u:p@cluster0.test.mongodb.net/")
    monkeypatch.setattr("app.services.mongo_service.settings.MONGODB_DB_NAME", "money_assistant")

    mock_collection = MagicMock()
    mock_collection.create_index = AsyncMock()
    mock_collection.update_one = AsyncMock()

    mock_db = MagicMock()
    mock_db.__getitem__.return_value = mock_collection

    svc = MongoUserService()
    with patch.object(svc, "_get_db", return_value=mock_db):
        result = await svc.record_user_login(
            {"id": "g_123", "email": "Alice@Example.com", "name": "Alice", "picture": "https://img/a.png"},
            auth_method="google_oauth_get",
        )

    assert result is True
    mock_collection.create_index.assert_awaited_once_with("email", unique=True)
    mock_collection.update_one.assert_awaited_once()
    filter_doc, update_doc = mock_collection.update_one.call_args.args
    assert filter_doc == {"email": "alice@example.com"}
    assert update_doc["$set"]["name"] == "Alice"
    assert update_doc["$set"]["google_id"] == "g_123"
    assert update_doc["$set"]["last_auth_method"] == "google_oauth_get"
    assert update_doc["$inc"] == {"login_count": 1}
    assert mock_collection.update_one.call_args.kwargs == {"upsert": True}


@pytest.mark.asyncio
async def test_record_user_login_handles_db_errors_gracefully(monkeypatch):
    monkeypatch.setattr("app.services.mongo_service.settings.MONGODB_URI", "mongodb+srv://u:p@cluster0.test.mongodb.net/")

    mock_collection = MagicMock()
    mock_collection.create_index = AsyncMock(side_effect=RuntimeError("connection timeout"))

    mock_db = MagicMock()
    mock_db.__getitem__.return_value = mock_collection

    svc = MongoUserService()
    with patch.object(svc, "_get_db", return_value=mock_db):
        result = await svc.record_user_login({"email": "alice@example.com", "name": "Alice"})

    assert result is False


def test_record_user_login_sync_upserts_user(monkeypatch):
    monkeypatch.setattr("app.services.mongo_service.settings.MONGODB_URI", "mongodb+srv://u:p@cluster0.test.mongodb.net/")
    monkeypatch.setattr("app.services.mongo_service.settings.MONGODB_DB_NAME", "money_assistant")

    mock_collection = MagicMock()
    mock_db = MagicMock()
    mock_db.__getitem__.return_value = mock_collection
    mock_client = MagicMock()
    mock_client.__getitem__.return_value = mock_db

    svc = MongoUserService()
    with patch.object(svc, "_get_sync_client", return_value=mock_client):
        result = svc.record_user_login_sync(
            {"id": "dev_1", "email": "dev@example.com", "name": "Dev"},
            auth_method="dev_login",
        )

    assert result is True
    mock_collection.create_index.assert_called_once_with("email", unique=True)
    mock_collection.update_one.assert_called_once()


def _make_fake_accounts_db(initial_docs=None):
    store = dict(initial_docs or {})

    class FakeCollection:
        async def create_index(self, *args, **kwargs):
            return "idx"

        async def find_one(self, query):
            return store.get(query["user_id"])

        async def insert_one(self, doc):
            store[doc["user_id"]] = dict(doc)

        async def update_one(self, query, update):
            doc = store.get(query["user_id"])
            if not doc:
                return
            for k, v in update.get("$set", {}).items():
                doc[k] = v
            for k, v in update.get("$inc", {}).items():
                doc[k] = doc.get(k, 0) + v

    fake_col = FakeCollection()

    class FakeDB:
        def __getitem__(self, name):
            return fake_col

    return FakeDB(), store


def test_account_register_login_single_device_lock_and_logout(monkeypatch):
    fake_db, store = _make_fake_accounts_db()
    monkeypatch.setattr("app.services.mongo_service.settings.MONGODB_URI", "mongodb+srv://u:p@cluster0.test.mongodb.net/")

    with patch("app.api.auth.mongo_user_service._get_db", return_value=fake_db):
        client = TestClient(app)

        # 1. Register stores encrypted password and marks is_logged_in=True
        reg = client.post(
            "/api/auth/register",
            json={"user_id": "Harini01", "password": "secret123", "name": "Harini", "device_id": "phone_A"},
        )
        assert reg.status_code == 200
        assert reg.json()["user"]["user_id"] == "harini01"
        assert store["harini01"]["is_logged_in"] is True
        assert store["harini01"]["encrypted_password"] != "secret123"
        assert credential_cipher.decrypt(store["harini01"]["encrypted_password"]) == "secret123"

        # 2. Another device cannot log in while logged in on phone_A
        blocked = client.post(
            "/api/auth/login",
            json={"user_id": "harini01", "password": "secret123", "device_id": "phone_B"},
        )
        assert blocked.status_code == 409

        # 3. Wrong password is rejected
        wrong_pw = client.post(
            "/api/auth/login",
            json={"user_id": "harini01", "password": "wrong", "device_id": "phone_A"},
        )
        assert wrong_pw.status_code == 401

        # 4. Logout clears is_logged_in in MongoDB
        out = client.post(
            "/api/auth/logout",
            json={"user_id": "harini01", "device_id": "phone_A"},
        )
        assert out.status_code == 200
        assert store["harini01"]["is_logged_in"] is False

        # 5. Now phone_B can log in
        ok_b = client.post(
            "/api/auth/login",
            json={"user_id": "harini01", "password": "secret123", "device_id": "phone_B"},
        )
        assert ok_b.status_code == 200
        assert store["harini01"]["active_device_id"] == "phone_B"


def test_login_and_logout_require_database_connection(monkeypatch):
    monkeypatch.setattr("app.services.mongo_service.settings.MONGODB_URI", "")
    client = TestClient(app)

    res_login = client.post("/api/auth/login", json={"user_id": "harini01", "password": "secret123"})
    assert res_login.status_code == 503

    res_logout = client.post("/api/auth/logout", json={"user_id": "harini01"})
    assert res_logout.status_code == 503


def test_force_login_takes_over_session_and_invalidates_old_jwt(monkeypatch):
    fake_db, store = _make_fake_accounts_db()
    monkeypatch.setattr("app.services.mongo_service.settings.MONGODB_URI", "mongodb+srv://u:p@cluster0.test.mongodb.net/")

    with patch("app.api.auth.mongo_user_service._get_db", return_value=fake_db):
        client = TestClient(app)

        reg = client.post(
            "/api/auth/register",
            json={"user_id": "Harini02", "password": "secret123", "name": "Harini", "device_id": "phone_A"},
        )
        assert reg.status_code == 200
        token_a = reg.json()["access_token"]

        # phone_A session is active
        check_a1 = client.get("/api/auth/session", headers={"Authorization": f"Bearer {token_a}"})
        assert check_a1.status_code == 200

        # phone_B is blocked without force_login
        blocked = client.post(
            "/api/auth/login",
            json={"user_id": "harini02", "password": "secret123", "device_id": "phone_B"},
        )
        assert blocked.status_code == 409

        # phone_B takes over with force_login=True
        takeover = client.post(
            "/api/auth/login",
            json={"user_id": "harini02", "password": "secret123", "device_id": "phone_B", "force_login": True},
        )
        assert takeover.status_code == 200
        token_b = takeover.json()["access_token"]
        assert store["harini02"]["active_device_id"] == "phone_B"

        # phone_B session is active, phone_A's old JWT is now rejected with 401
        check_b = client.get("/api/auth/session", headers={"Authorization": f"Bearer {token_b}"})
        assert check_b.status_code == 200

        check_a2 = client.get("/api/auth/session", headers={"Authorization": f"Bearer {token_a}"})
        assert check_a2.status_code == 401
        assert "another device" in check_a2.json()["detail"].lower()
