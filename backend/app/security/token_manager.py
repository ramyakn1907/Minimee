from datetime import datetime, timedelta, timezone
from typing import Optional, Dict, Any
import jwt
from fastapi import HTTPException, Security, status
from fastapi.security import HTTPBearer, HTTPAuthorizationCredentials
from app.config import settings
from app.utils.logging import logger

security_scheme = HTTPBearer(auto_error=False)


class UserContext(str):
    """String subclass that represents user_email and holds user metadata."""
    def __new__(cls, email: str, user_id: str = "", name: str = "", picture: str = ""):
        obj = super().__new__(cls, email)
        obj.email = email
        obj.user_id = user_id
        obj.name = name
        obj.picture = picture
        return obj


class TokenManager:
    def __init__(self):
        self.secret_key = getattr(settings, "JWT_SECRET_KEY", settings.SECRET_KEY)
        self.algorithm = settings.JWT_ALGORITHM
        self.expire_minutes = settings.ACCESS_TOKEN_EXPIRE_MINUTES

    def create_access_token(
        self,
        subject: Optional[str] = None,
        claims: Optional[Dict[str, Any]] = None,
        data: Optional[Dict[str, Any]] = None,
        expires_delta: Optional[timedelta] = None,
    ) -> str:
        to_encode = {}
        if data:
            to_encode.update(data)
        if claims:
            to_encode.update(claims)
        if subject:
            to_encode["sub"] = subject
            if "email" not in to_encode:
                to_encode["email"] = subject

        if expires_delta:
            expire = datetime.now(timezone.utc) + expires_delta
        else:
            expire = datetime.now(timezone.utc) + timedelta(minutes=self.expire_minutes)

        to_encode.update({"exp": expire, "iat": datetime.now(timezone.utc)})
        return jwt.encode(to_encode, self.secret_key, algorithm=self.algorithm)

    def decode_access_token(self, token: str) -> Dict[str, Any]:
        try:
            return jwt.decode(token, self.secret_key, algorithms=[self.algorithm])
        except jwt.PyJWTError as e:
            logger.warning("JWT verification error: %s", str(e))
            raise HTTPException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                detail="Invalid or expired authentication credentials",
                headers={"WWW-Authenticate": "Bearer"},
            )


token_manager = TokenManager()
create_access_token = token_manager.create_access_token
decode_access_token = token_manager.decode_access_token


async def get_current_user(credentials: Optional[HTTPAuthorizationCredentials] = Security(security_scheme)) -> UserContext:
    """Dependency that authenticates the incoming request and returns authenticated user context."""
    if not credentials or not credentials.credentials:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Authentication required",
            headers={"WWW-Authenticate": "Bearer"},
        )
    payload = token_manager.decode_access_token(credentials.credentials)
    user_email = payload.get("email") or payload.get("sub")
    user_id = payload.get("sub") or user_email
    if not user_email:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Malformed token claims",
            headers={"WWW-Authenticate": "Bearer"},
        )
    session_id = payload.get("session_id")
    if session_id:
        from app.services.mongo_service import mongo_user_service

        is_active = await mongo_user_service.validate_account_session(user_id, session_id)
        if not is_active:
            raise HTTPException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                detail="Session expired. Your account was logged in on another device.",
                headers={"WWW-Authenticate": "Bearer"},
            )
    return UserContext(
        email=user_email,
        user_id=user_id,
        name=payload.get("name", "User"),
        picture=payload.get("picture", ""),
    )
