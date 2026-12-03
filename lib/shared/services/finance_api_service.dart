import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/config/api_config.dart';
import '../../core/network/api_client.dart';
import '../../core/security/secure_storage_service.dart';
import '../models/dashboard_model.dart';
import '../models/transaction_model.dart';
import '../models/budget_model.dart';
import '../models/recurring_model.dart';
import '../models/sender_model.dart';

final apiClientProvider = Provider<ApiClient>((ref) => ApiClient());
final financeApiServiceProvider = Provider<FinanceApiService>((ref) => FinanceApiService(ref.read(apiClientProvider)));

class FinanceApiService {
  final ApiClient _client;
  final SecureStorageService _storage = SecureStorageService();

  FinanceApiService(this._client);

  // Authentication
  Future<String> getGoogleAuthUrl() async {
    final res = await _client.get(ApiConfig.authGoogleUrl);
    return res['authorization_url'];
  }

  Future<void> exchangeGoogleCallback(String code) async {
    final res = await _client.post(ApiConfig.authGoogleCallback, {'code': code});
    final token = res['access_token'];
    final user = res['user'];
    await _storage.saveAuthSession(
      token: token,
      email: user['email'],
      name: user['name'] ?? 'User',
      driveFolderId: res['drive_folder_id'],
    );
  }

  Future<void> devLogin(String email, String name) async {
    final res = await _client.post(ApiConfig.authDevLogin, {'email': email, 'name': name});
    final token = res['access_token'];
    final user = res['user'];
    await _storage.saveAuthSession(
      token: token,
      email: user['email'],
      name: user['name'] ?? 'User',
      driveFolderId: res['drive_folder_id'],
    );
  }

  Future<Map<String, dynamic>> getDriveStatus() async {
    return await _client.get(ApiConfig.driveStatus);
  }

  Future<void> connectDrive() async {
    await _client.post(ApiConfig.driveConnect, {});
  }

  Future<void> disconnectDrive() async {
    await _client.post(ApiConfig.driveDisconnect, {});
  }

  Future<void> resetWorkspace() async {
    await _client.post(ApiConfig.driveReset, {});
  }

  // Dashboard
  Future<DashboardModel> getDashboard() async {
    final res = await _client.get(ApiConfig.dashboard);
    return DashboardModel.fromJson(res);
  }

  // Transactions
  Future<List<TransactionModel>> getTransactions({
    String? category,
    String? type,
    String? status,
    String? query,
    int limit = 100,
    int offset = 0,
  }) async {
    final params = <String, dynamic>{
      'limit': limit,
      'offset': offset,
    };
    if (category != null && category.isNotEmpty) params['category'] = category;
    if (type != null && type.isNotEmpty) params['type'] = type;
    if (status != null && status.isNotEmpty) params['status'] = status;
    if (query != null && query.isNotEmpty) params['query'] = query;

    final res = await _client.get(ApiConfig.transactions, params);
    final list = res['transactions'] as List<dynamic>? ?? [];
    return list.map((e) => TransactionModel.fromJson(e)).toList();
  }

  Future<TransactionModel> addTransaction(Map<String, dynamic> data) async {
    final res = await _client.post(ApiConfig.transactions, data);
    return TransactionModel.fromJson(res);
  }

  Future<TransactionModel> updateTransaction(String id, Map<String, dynamic> data) async {
    final res = await _client.put('${ApiConfig.transactions}/$id', data);
    return TransactionModel.fromJson(res);
  }

  Future<void> deleteTransaction(String id) async {
    await _client.delete('${ApiConfig.transactions}/$id');
  }

  Future<TransactionModel> clarifyTransaction({
    required String transactionId,
    required String selectedCategory,
    String? customMerchant,
    String action = 'confirm',
  }) async {
    final res = await _client.post(ApiConfig.transactionsClarify, {
      'transaction_id': transactionId,
      'selected_category': selectedCategory,
      'custom_merchant': customMerchant,
      'action': action,
    });
    final txnData = res['transaction'] ?? res;
    return TransactionModel.fromJson(txnData);
  }

  // Budgets
  Future<List<BudgetModel>> getBudgets() async {
    final res = await _client.get(ApiConfig.budgets);
    final list = res['budgets'] as List<dynamic>? ?? [];
    return list.map((e) => BudgetModel.fromJson(e)).toList();
  }

  Future<void> saveBudget(String category, double limit, {double threshold = 0.8}) async {
    await _client.post(ApiConfig.budgets, {
      'category': category,
      'monthly_limit': limit,
      'alert_threshold': threshold,
    });
  }

  Future<void> deleteBudget(String id) async {
    await _client.delete('${ApiConfig.budgets}/$id');
  }

  // Recurring Payments
  Future<List<RecurringModel>> getRecurringPayments() async {
    final res = await _client.get(ApiConfig.recurring);
    final list = res['recurring_payments'] as List<dynamic>? ?? [];
    return list.map((e) => RecurringModel.fromJson(e)).toList();
  }

  Future<void> saveRecurringPayment(Map<String, dynamic> data) async {
    await _client.post(ApiConfig.recurring, data);
  }

  Future<void> deleteRecurringPayment(String id) async {
    await _client.delete('${ApiConfig.recurring}/$id');
  }

  // Gmail Allowlist & Sync
  Future<List<AllowedSenderModel>> getAllowedSenders() async {
    final res = await _client.get(ApiConfig.gmailSenders);
    final list = res['allowed_senders'] as List<dynamic>? ?? [];
    return list.map((e) => AllowedSenderModel.fromJson(e)).toList();
  }

  Future<void> addAllowedSender(String email, {String? displayName}) async {
    await _client.post(ApiConfig.gmailSenders, {
      'email': email,
      'display_name': displayName,
    });
  }

  Future<void> removeAllowedSender(String id) async {
    await _client.delete('${ApiConfig.gmailSenders}/$id');
  }

  Future<void> toggleAllowedSender(String id, bool enabled) async {
    await _client.patch('${ApiConfig.gmailSenders}/$id/toggle', {'enabled': enabled});
  }

  Future<SenderTestResultModel> testSender(String senderEmail) async {
    final res = await _client.post(ApiConfig.gmailTestSender, {'sender_email': senderEmail});
    return SenderTestResultModel.fromJson(res);
  }

  Future<Map<String, dynamic>> syncGmail({int lookbackDays = 14, int maxResults = 30}) async {
    return await _client.post(ApiConfig.gmailSync, {
      'lookback_days': lookbackDays,
      'max_results': maxResults,
    });
  }

  // Groq BYOK
  Future<Map<String, dynamic>> getAiStatus() async {
    return await _client.get(ApiConfig.aiStatus);
  }

  Future<void> configureGroqKey(String apiKey, {String model = 'llama-3.3-70b-versatile'}) async {
    await _client.post(ApiConfig.aiConfigure, {
      'api_key': apiKey,
      'model': model,
    });
  }

  Future<Map<String, dynamic>> testGroqKey({String? apiKey}) async {
    return await _client.post(ApiConfig.aiTest, {'api_key': apiKey});
  }

  Future<void> removeGroqKey() async {
    await _client.delete(ApiConfig.aiKey);
  }
}
