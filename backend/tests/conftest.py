import pytest
from fastapi.testclient import TestClient
from app.main import app
from app.services.google_auth_service import google_auth_service
from app.services.drive_storage_service import drive_storage_service
from app.security.token_manager import token_manager

TEST_EMAIL = "test_fintech_user@example.com"


@pytest.fixture(scope="session")
def client():
    return TestClient(app)


@pytest.fixture(autouse=True)
def setup_test_user():
    # Setup test credentials and drive workspace
    profile = {
        "id": "test_sub_12345",
        "email": TEST_EMAIL,
        "name": "Fintech Test User",
    }
    google_auth_service.store_user_tokens(
        email=TEST_EMAIL,
        access_token="test_access_token",
        refresh_token="test_refresh_token",
        profile=profile,
    )
    drive_storage_service.initialize_user_storage(TEST_EMAIL, profile)
    yield


@pytest.fixture
def auth_headers():
    token = token_manager.create_access_token(
        subject=TEST_EMAIL,
        claims={"email": TEST_EMAIL, "name": "Fintech Test User", "sub": "test_sub_12345"}
    )
    return {"Authorization": f"Bearer {token}"}
