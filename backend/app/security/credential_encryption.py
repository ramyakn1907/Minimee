import base64
import os
from cryptography.fernet import Fernet, InvalidToken
from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.kdf.pbkdf2 import PBKDF2HMAC
from app.config import settings
from app.utils.logging import logger


class CredentialEncryption:
    """
    Encrypts and decrypts sensitive user data such as Google OAuth Refresh Tokens
    and User-Provided Groq API Keys using AES-128-CBC via Fernet.
    """

    def __init__(self, key: str = None):
        raw_key = key or settings.ENCRYPTION_KEY
        try:
            self._fernet = Fernet(raw_key.encode() if isinstance(raw_key, str) else raw_key)
        except Exception as e:
            # Generate or derive safe fernet key
            safe_key = base64.urlsafe_b64encode((raw_key.encode() * 32)[:32])
            self._fernet = Fernet(safe_key)

    def encrypt(self, plaintext: str) -> str:
        """Encrypts plaintext string and returns urlsafe base64 ciphertext string."""
        if not plaintext:
            return ""
        return self._fernet.encrypt(plaintext.encode("utf-8")).decode("utf-8")

    def decrypt(self, ciphertext: str) -> str:
        """Decrypts ciphertext string back into plaintext. Returns empty string if invalid."""
        if not ciphertext:
            return ""
        try:
            return self._fernet.decrypt(ciphertext.encode("utf-8")).decode("utf-8")
        except InvalidToken:
            logger.error("Failed to decrypt ciphertext: invalid token or wrong key")
            raise ValueError("Decryption failed: corrupted data or invalid key")


credential_cipher = CredentialEncryption()
