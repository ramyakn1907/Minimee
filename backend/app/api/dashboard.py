from fastapi import APIRouter, Depends
from app.services.finance_service import finance_service
from app.security.token_manager import get_current_user

router = APIRouter(prefix="/api/dashboard", tags=["Dashboard"])


@router.get("")
def get_dashboard_summary(user_email: str = Depends(get_current_user)):
    """
    Returns real-time dashboard analytics:
    Current month income, expenses, remaining balance, category spending,
    spending chart, recent transactions, pending clarification count, and upcoming EMIs.
    """
    return finance_service.get_dashboard_data(user_email)
