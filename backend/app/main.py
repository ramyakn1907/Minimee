import time
from fastapi import FastAPI, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse
from app.config import settings
from app.utils.logging import logger
from app.api.auth import router as auth_router
from app.api.drive import router as drive_router
from app.api.gmail import router as gmail_router
from app.api.transactions import router as transactions_router
from app.api.budgets import router as budgets_router
from app.api.recurring import router as recurring_router
from app.api.ai import router as ai_router
from app.api.dashboard import router as dashboard_router
from app.api.accounts import router as accounts_router
from app.api.categories import router as categories_router
from app.api.chat import router as chat_router
from app.api.sms import router as sms_router
from app.api.logs import router as logs_router
from app.api.todo_chat import router as todo_chat_router
from app.api.diary import router as diary_router
from app.services.mongo_service import mongo_user_service

app = FastAPI(
    title=settings.APP_NAME,
    version=settings.APP_VERSION,
    description="Privacy-first, user-owned personal finance backend using Google Drive personal JSON database.",
    docs_url="/docs",
    redoc_url="/redoc",
)

# CORS configuration
app.add_middleware(
    CORSMiddleware,
    allow_origin_regex=r"^https?://(localhost|127\.0\.0\.1)(:\d+)?$",
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)


# Pure ASGI Middleware for request timing and audit logging without BaseHTTPMiddleware deadlocks
@app.middleware("http")
async def log_requests(request: Request, call_next):
    start_time = time.time()
    try:
        response = await call_next(request)
        duration = round((time.time() - start_time) * 1000, 2)
        if request.url.path not in ["/health", "/docs", "/openapi.json"]:
            logger.info("%s %s %s (%sms)", request.method, request.url.path, response.status_code, duration)
        return response
    except Exception as exc:
        duration = round((time.time() - start_time) * 1000, 2)
        logger.error("%s %s failed after %sms: %s", request.method, request.url.path, duration, str(exc))
        raise exc


# Include Routers
app.include_router(auth_router)

# Aliases for root OAuth redirect URI compatibility
@app.get("/auth/google/callback", tags=["Authentication & Google Connection"])
async def root_google_callback_get(request: Request):
    from app.api.auth import handle_google_callback_get
    code = request.query_params.get("code")
    state = request.query_params.get("state")
    if not code:
        return JSONResponse(status_code=400, content={"error": "Missing code parameter"})
    return await handle_google_callback_get(code=code, state=state)

@app.post("/auth/google/callback", tags=["Authentication & Google Connection"])
async def root_google_callback_post(request: Request):
    from app.api.auth import handle_google_callback, AuthCallbackRequest
    body = await request.json()
    req_obj = AuthCallbackRequest(**body)
    return await handle_google_callback(req_obj)

app.include_router(drive_router)
app.include_router(gmail_router)
app.include_router(transactions_router)
app.include_router(budgets_router)
app.include_router(recurring_router)
app.include_router(ai_router)
app.include_router(dashboard_router)
app.include_router(accounts_router)
app.include_router(categories_router)
app.include_router(chat_router)
app.include_router(sms_router)
app.include_router(logs_router)
app.include_router(todo_chat_router)
app.include_router(diary_router)


@app.get("/health", tags=["Health"])
def health_check():
    return {
        "status": "healthy",
        "app": settings.APP_NAME,
        "version": settings.APP_VERSION,
        "storage": "Google Drive JSON Database (User Owned)",
    }


@app.on_event("shutdown")
async def shutdown_mongo():
    await mongo_user_service.close()
