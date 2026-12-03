import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb, kReleaseMode;

class ApiConfig {
  // Optional compile-time override, e.g.:
  // flutter run --dart-define=API_BASE_URL=http://localhost:8000
  static const String _envBaseUrl = String.fromEnvironment('API_BASE_URL');

  // Deployed production backend & local development defaults
  static const String productionBaseUrl = 'https://minimee.onrender.com';
  static const String androidEmulatorBaseUrl = 'http://10.0.2.2:8000';
  static const String localBaseUrl = 'http://localhost:8000';

  static String baseUrl = _envBaseUrl.isNotEmpty
      ? _envBaseUrl
      : (kReleaseMode
          ? productionBaseUrl
          : (!kIsWeb && defaultTargetPlatform == TargetPlatform.android
              ? androidEmulatorBaseUrl
              : localBaseUrl));

  // Google OAuth Configuration
  static const String googleAndroidClientId = '1022407484002-s1ohd8uddo2t4gjbd9bfamgdle6hhhvp.apps.googleusercontent.com';
  static const String googleWebClientId = '1022407484002-h29gkjrr2chl4f41p9mj6pc5b0arr3c2.apps.googleusercontent.com';

  // Authentication & Drive
  static const String authGoogleUrl = '/api/auth/google/url';
  static const String authGooglePoll = '/api/auth/google/poll';
  static const String authGoogleCallback = '/api/auth/google/callback';
  static const String authDevLogin = '/api/auth/dev-login';
  static const String authRegister = '/api/auth/register';
  static const String authLogin = '/api/auth/login';
  static const String authLogout = '/api/auth/logout';
  static const String authSession = '/api/auth/session';
  static const String authMe = '/api/auth/me';

  // Drive Storage & Backup
  static const String driveStatus = '/api/drive/status';
  static const String driveConnect = '/api/drive/connect';
  static const String driveDisconnect = '/api/drive/disconnect';
  static const String driveReset = '/api/drive/reset';
  static const String driveBackup = '/api/drive/backup';
  static const String driveRestore = '/api/drive/restore';

  // Dashboard
  static const String dashboard = '/api/dashboard';

  // Transactions & Returns
  static const String transactions = '/api/transactions';
  static const String transactionsClarify = '/api/transactions/clarify';
  static const String transactionsAnalyzeReturn = '/api/transactions/analyze-return';
  static const String transactionsPendingReturns = '/api/transactions/returns/pending';

  // Bank Accounts & Categories
  static const String accounts = '/api/accounts';
  static const String categories = '/api/categories';

  // Conversational Chat Assistant
  static const String chatMessage = '/api/chat/message';
  static const String todoChatMessage = '/api/todo-chat/message';

  // Budgets
  static const String budgets = '/api/budgets';

  // Recurring Payments
  static const String recurring = '/api/recurring';

  // Gmail Allowlist & Sync
  static const String gmailSenders = '/api/gmail/senders';
  static const String gmailTestSender = '/api/gmail/test-sender';
  static const String gmailSync = '/api/gmail/sync';
  static const String gmailDisconnect = '/api/gmail/disconnect';

  // SMS Ingestion & Audit Logs
  static const String smsSenders = '/api/sms/senders';
  static const String smsConfirmSender = '/api/sms/senders/confirm';
  static const String smsIngest = '/api/sms/ingest';
  static const String logs = '/api/logs';

  // Groq BYOK
  static const String aiStatus = '/api/ai/status';
  static const String aiConfigure = '/api/ai/configure';
  static const String aiTest = '/api/ai/test';
  static const String aiKey = '/api/ai/key';

  // Memories Diary (Google Drive)
  static const String diaryStatus = '/api/diary/status';
  static const String diaryEntries = '/api/diary/entries';
  static const String diaryPhotos = '/api/diary/photos';
  static const String diaryContacts = '/api/diary/contacts';
  static const String diaryShared = '/api/diary/shared';
}
