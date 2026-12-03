class ApiConfig {
  // Use 10.0.2.2 for Android Emulator, or localhost / LAN IP for real devices & web
  static const String defaultBaseUrl = 'http://10.0.2.2:8000';
  static const String webBaseUrl = 'http://127.0.0.1:8000';

  static String baseUrl = defaultBaseUrl;

  // Google OAuth Configuration
  static const String googleAndroidClientId = 'YOUR_ANDROID_CLIENT_ID';
  static const String googleWebClientId = 'YOUR_WEB_CLIENT_ID';

  // Authentication & Drive
  static const String authGoogleUrl = '/api/auth/google/url';
  static const String authGoogleCallback = '/api/auth/google/callback';
  static const String authDevLogin = '/api/auth/dev-login';
  static const String authMe = '/api/auth/me';

  // Drive Storage
  static const String driveStatus = '/api/drive/status';
  static const String driveConnect = '/api/drive/connect';
  static const String driveDisconnect = '/api/drive/disconnect';
  static const String driveReset = '/api/drive/reset';

  // Dashboard
  static const String dashboard = '/api/dashboard';

  // Transactions
  static const String transactions = '/api/transactions';
  static const String transactionsClarify = '/api/transactions/clarify';

  // Budgets
  static const String budgets = '/api/budgets';

  // Recurring Payments
  static const String recurring = '/api/recurring';

  // Gmail Allowlist & Sync
  static const String gmailSenders = '/api/gmail/senders';
  static const String gmailTestSender = '/api/gmail/test-sender';
  static const String gmailSync = '/api/gmail/sync';
  static const String gmailDisconnect = '/api/gmail/disconnect';

  // Groq BYOK
  static const String aiStatus = '/api/ai/status';
  static const String aiConfigure = '/api/ai/configure';
  static const String aiTest = '/api/ai/test';
  static const String aiKey = '/api/ai/key';
}
