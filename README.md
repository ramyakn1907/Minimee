# Personal Finance & Money Management Module

A privacy-first, user-owned personal finance and money management module for personal productivity applications. 

Every user owns their financial database stored as dedicated JSON files directly in their personal **Google Drive** (`MoneyAssistant/`). The application has **zero shared multi-tenant financial transaction database**.

---

## 🏗️ Architecture Overview

```mermaid
flowchart TD
    subgraph Client ["Flutter Mobile Client (Android / iOS / Web)"]
        UI["Material 3 Fintech UI (Riverpod)"]
        SecureStorage["Encrypted Local Storage (JWT / Session)"]
    end

    subgraph Backend ["FastAPI Backend (Python 3.12)"]
        AuthRouter["OAuth & Session Manager"]
        DriveService["Google Drive JSON Storage Service"]
        GmailService["Gmail Ingestion Engine (Strict Sender Allowlist)"]
        Parser["Deterministic Regex Parser (UPI / Cards / SMS)"]
        AI["Groq BYOK Engine (Llama 3.3 70B JSON Mode)"]
        Classifier["Category Classifier & Scorer"]
        DuplicateDetector["Multi-Tier Duplicate Detector"]
    end

    subgraph GoogleCloud ["User's Personal Google Workspace"]
        DriveFolder["Google Drive: 'MoneyAssistant/'\n• transactions.json\n• budgets.json\n• recurring_payments.json\n• profile.json\n• settings.json"]
        Gmail["User's Gmail Mailbox\n(Queried strictly by user-approved sender addresses)"]
    end

    subgraph ExternalAI ["Groq Cloud (Optional BYOK)"]
        GroqAPI["Groq Llama 3.3 API\n(User's personal encrypted key)"]
    end

    UI -->|HTTPS / JWT| Backend
    AuthRouter -->|OAuth 2.0 Minimal Scopes| GoogleCloud
    DriveService <-->|drive.file atomic JSON read/write| DriveFolder
    GmailService <-->|from:alerts@bank.com| Gmail
    GmailService --> Parser
    Parser --> DuplicateDetector
    DuplicateDetector --> Classifier
    Classifier -.->|Fallback / Ambiguous| AI
    AI <-->|Encrypted User Key| GroqAPI
    Classifier -->|Confirmed: Auto-Save| DriveFolder
    Classifier -->|Ambiguous: Clarification Chat| UI
```

---

## 🌟 Key Features

1. **User-Owned Google Drive Database**:
   - Zero central database for transactions. All income, expenses, budgets, and commitments persist in the user's private `MoneyAssistant/` Google Drive folder.
   - Minimal OAuth scope: `https://www.googleapis.com/auth/drive.file` (accesses only files created by the application).

2. **Strict Gmail Allowlist Ingestion**:
   - User explicitly configures trusted sender email addresses (e.g. `alerts@hdfcbank.net`, `payments@upi.com`).
   - Backend enforces the sender allowlist at both search query construction and header validation stages. Personal emails and promotional newsletters are never processed.

3. **Hybrid Parsing & Bring Your Own Key (BYOK) Groq AI**:
   - Fast deterministic regex parser for instant parsing of Indian and international banking SMS and alert formats.
   - User-provided Groq API key (BYOK) encrypted at rest using AES-128 Fernet for ambiguous merchants.
   - If no Groq key is provided, the application functions with offline deterministic parsing.

4. **Transaction Clarification Workflow**:
   - High confidence (≥85%): Auto-categorized and saved to Google Drive.
   - Low confidence (<85%): Queued as `pending_clarification` and presented in an interactive chat interface for one-tap confirmation.

5. **Budgets & Recurring Payments (EMIs)**:
   - Monthly category spending limits with progress indicators and threshold alerts.
   - EMI and subscription tracking with due date reminders.

---

## 📁 Project Structure

```
pp/
├── backend/
│   ├── app/
│   │   ├── main.py                  # FastAPI application entrypoint & middleware
│   │   ├── config.py                # Environment settings & Pydantic ConfigDict
│   │   ├── api/
│   │   │   ├── auth.py              # Google OAuth 2.0 & dev authentication
│   │   │   ├── drive.py             # Google Drive folder & workspace endpoints
│   │   │   ├── gmail.py             # Sender allowlist & mailbox sync
│   │   │   ├── transactions.py      # Transaction CRUD & clarification resolution
│   │   │   ├── budgets.py           # Monthly budget limits
│   │   │   ├── recurring.py         # Subscriptions, EMIs & commitments
│   │   │   ├── ai.py                # Groq BYOK configuration & connection test
│   │   │   └── dashboard.py         # Real-time analytics & chart feeds
│   │   ├── services/
│   │   │   ├── google_auth_service.py     # OAuth token lifecycle & secure vault
│   │   │   ├── drive_storage_service.py   # Atomic Google Drive JSON persistence
│   │   │   ├── gmail_service.py           # Allowlist-restricted Gmail ingestion
│   │   │   ├── transaction_parser.py      # Deterministic regex parser
│   │   │   ├── transaction_classifier.py  # Category mapping & confidence scoring
│   │   │   ├── duplicate_detector.py      # Message ID, UTR, & fuzzy tuple deduplication
│   │   │   ├── groq_service.py            # BYOK Groq client & JSON schema validation
│   │   │   └── finance_service.py         # High-level domain service
│   │   ├── models/                  # Pydantic domain models
│   │   ├── schemas/                 # Request & response schemas
│   │   ├── security/                # Fernet AES-128 encryption & JWT managers
│   │   └── utils/                   # Structured logging & validators
│   ├── tests/                       # 17 automated pytest test cases
│   ├── requirements.txt             # Python dependencies
│   ├── .env.example                 # Environment variable template
│   └── pytest.ini                   # Pytest configuration
├── frontend/ (and lib/)
│   ├── pubspec.yaml                 # Flutter dependencies & metadata
│   └── lib/
│       ├── main.dart                # App entrypoint & authentication routing
│       ├── core/
│       │   ├── config/              # API endpoints & base URLs
│       │   ├── theme/               # Material 3 slate & emerald fintech theme
│       │   ├── security/            # Secure encrypted local storage
│       │   └── network/             # Authenticated HTTP client
│       ├── features/
│       │   ├── onboarding/          # Welcome & Google Drive connection screen
│       │   ├── google_drive/        # Drive folder & workspace status screen
│       │   ├── gmail_integration/   # Sender allowlist & mailbox sync screen
│       │   └── money_handling/
│       │       ├── money_handling_module.dart  # NavigationBar coordinator
│       │       ├── dashboard/       # Overview stats, chart, & recent txns
│       │       ├── transactions/    # Transaction feed, search, & manual add
│       │       ├── budgets/         # Monthly limits & progress bars
│       │       ├── recurring_payments/ # EMIs & subscriptions
│       │       ├── settings/        # BYOK Groq AI & privacy settings
│       │       └── chat/            # Interactive clarification chat interface
│       └── shared/                  # Reusable fintech cards, models, & widgets
```

---

## 🚀 Getting Started

### 1. Prerequisites
- **Python**: 3.11+ (Tested on Python 3.12)
- **Flutter**: 3.16+ with Dart 3.2+

### 2. Backend Setup
```powershell
cd backend

# Install dependencies
pip install -r requirements.txt

# Configure environment variables
cp .env.example .env
```

Edit `backend/.env` with your Google Cloud and encryption credentials:
```env
APP_ENV=development
DEBUG=true
PORT=8000
HOST=0.0.0.0

SECRET_KEY=dev_secret_key_change_in_production_min_32_chars
ENCRYPTION_KEY=BpFkqx2QpyixKLnKEp3WByDne8qpKjEzlyUb7vuLkWA=

GOOGLE_CLIENT_ID=your-google-client-id.apps.googleusercontent.com
GOOGLE_CLIENT_SECRET=your-google-client-secret
GOOGLE_REDIRECT_URI=http://localhost:8000/api/auth/google/callback
```

Run the backend server:
```powershell
uvicorn app.main:app --host 0.0.0.0 --port 8000 --reload
```
Swagger API Documentation will be available at `http://localhost:8000/docs`.

### 3. Running Backend Tests
```powershell
$env:PYTHONPATH = "backend"; python -m pytest backend/tests -v
```

### 4. Flutter Frontend Setup
```powershell
cd frontend

# Get Flutter packages
flutter pub get

# Run on Android Emulator or Web
flutter run
```

---

## 🔒 Google Cloud Platform (GCP) Configuration

1. Visit [Google Cloud Console](https://console.cloud.google.com/).
2. Create a new project (e.g., `Personal-Productivity-App`).
3. Enable the following APIs:
   - **Google Drive API**
   - **Gmail API**
4. Configure the **OAuth Consent Screen**:
   - User Type: **External**
   - Scopes:
     - `https://www.googleapis.com/auth/userinfo.email`
     - `https://www.googleapis.com/auth/userinfo.profile`
     - `https://www.googleapis.com/auth/drive.file` *(Minimal scope for application-created files only)*
     - `https://www.googleapis.com/auth/gmail.readonly` *(Read-only access, filtered by sender)*
5. Create **OAuth 2.0 Client ID**:
   - Application Type: **Web application** (or Android client)
   - Authorized redirect URIs: `http://localhost:8000/api/auth/google/callback`
   - Copy Client ID and Client Secret into `backend/.env`.

---

## 🤖 Groq Bring-Your-Own-Key (BYOK) Setup

1. Obtain a free API key at [Groq Console](https://console.groq.com/keys).
2. Inside the mobile app, navigate to **Settings > AI Configuration (BYOK)**.
3. Paste your Groq API key (`gsk_...`).
4. Tap **Save & Encrypt Key**.
5. The application performs a live verification ping before encrypting the key using Fernet AES-128 and saving it to your private settings.

---

## 🛡️ Security & Privacy Guarantees

- **No Central Financial Database**: Even if the backend server is compromised, attacker cannot access user transaction history because records exist only in each user's private Google Drive.
- **Strict Sender Whitelist**: The backend enforces sender checks on every parsed email header. Emails from personal contacts, marketers, or OTP services are dropped immediately.
- **Credential Encryption**: Refresh tokens and Groq API keys are encrypted at rest using AES-128 Fernet with PBKDF2 key derivation.
- **Log Redaction**: Automatic Regex filter masks Bearer tokens, Groq keys, passwords, and authorization codes from all stdout logs.
