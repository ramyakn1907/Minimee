import pytest
from app.services.transaction_parser import transaction_parser


def test_parse_upi_debit_hdfc():
    text = "Dear Customer, INR 450.00 has been debited from account **8910 to VPA zomato@hdfcbank on 28-Nov-2026 13:45:10 via UPI. UPI Ref 432109876543."
    subject = "Alert: INR 450.00 debited from A/c XX8910"
    res = transaction_parser.parse(text, subject)

    assert res is not None
    assert res["amount"] == 450.0
    assert res["currency"] == "INR"
    assert res["type"] == "expense"
    assert "zomato" in res["merchant"].lower()
    assert res["payment_method"] == "UPI"
    assert res["transaction_ref_id"] == "432109876543"


def test_parse_credit_card_expense():
    text = "Dear Customer, your Credit Card ending with 4002 has been used for a transaction of INR 1,299.00 at AMAZON INDIA on 27-Nov-2026. Ref no: TXN987654."
    subject = "Transaction Alert: INR 1,299.00 spent on ICICI Credit Card XX4002"
    res = transaction_parser.parse(text, subject)

    assert res is not None
    assert res["amount"] == 1299.0
    assert res["type"] == "expense"
    assert "amazon" in res["merchant"].lower()
    assert res["payment_method"] == "Credit Card"
    assert res["transaction_ref_id"] == "TXN987654"


def test_parse_credit_income():
    text = "Hi, Rs. 2,500.00 has been credited to your account from Rohan Sharma (UPI ID: rohan@okhdfcbank). UPI Ref: 998877665544."
    subject = "Money Received: Rs. 2,500.00 received in your A/c"
    res = transaction_parser.parse(text, subject)

    assert res is not None
    assert res["amount"] == 2500.0
    assert res["type"] == "income"
    assert "rohan" in res["merchant"].lower()
    assert res["payment_method"] == "UPI"


def test_parse_non_transaction_email():
    text = "Your one time password (OTP) for login is 849201. Do not share with anyone."
    subject = "Security code for your account"
    res = transaction_parser.parse(text, subject)
    assert res is None
