import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../../shared/models/todo_model.dart';
import '../../shared/models/planner_models.dart';
import '../../shared/models/gmail_account_model.dart';
import '../../shared/models/bank_account_model.dart';

/// Local-first database stored directly on mobile device storage (and web storage).
/// All Minimee personal data stays local by default and can be backed up / restored
/// via Google Drive whenever the user chooses.
class LocalDbService {
  /// Called after planner data changes so phone reminders can be rescheduled.
  static void Function()? onPlannerChanged;

  static const _kProfileKey = 'minimee_profile_v1';
  static const _kTodosKey = 'minimee_todos_v1';
  static const _kTransactionsKey = 'minimee_transactions_v1';
  static const _kBudgetsKey = 'minimee_budgets_v1';
  static const _kRecurringKey = 'minimee_recurring_v1';
  static const _kMailAccountsKey = 'minimee_mail_accounts_v1';
  static const _kSmsSendersKey = 'minimee_sms_senders_v1';
  static const _kIngestionLogsKey = 'minimee_ingestion_logs_v1';
  static const _kBankAccountsKey = 'minimee_bank_accounts_v1';
  static const _kCategoriesKey = 'minimee_categories_v1';
  static const _kChatHistoryKey = 'minimee_chat_history_v1';
  static const _kTodoChatHistoryKey = 'minimee_todo_chat_history_v1';
  static const _kAssistantStateKey = 'minimee_assistant_state_v1';
  static const _kSettingsKey = 'minimee_settings_v1';
  static const _kPlannerSectionsKey = 'glow_planner_sections_v4';
  static const _kPlannerRoutinesKey = 'glow_planner_routines_v4';
  static const _kPlannerDatedTodosKey = 'glow_planner_dated_todos_v4';
  static const _kPlannerLogsKey = 'glow_planner_logs_v4';
  static const _kPlannerDarkModeKey = 'glow_planner_dark_mode_v4';

  static const int maxIngestionLogs = 500;

  Future<SharedPreferences> get _prefs async => SharedPreferences.getInstance();

  // ---------------- PROFILE ----------------
  Future<Map<String, dynamic>> getProfile() async {
    final prefs = await _prefs;
    final raw = prefs.getString(_kProfileKey);
    if (raw == null || raw.isEmpty) {
      return {
        'name': '',
        'onboarded': false,
        'money_sync_prompted': false,
        'created_at': DateTime.now().toIso8601String(),
      };
    }
    return Map<String, dynamic>.from(jsonDecode(raw));
  }

  Future<void> saveProfile(Map<String, dynamic> profile) async {
    final prefs = await _prefs;
    await prefs.setString(_kProfileKey, jsonEncode(profile));
  }

  Future<void> setUserName(String name) async {
    final profile = await getProfile();
    profile['name'] = name.trim();
    profile['onboarded'] = true;
    profile['created_at'] ??= DateTime.now().toIso8601String();
    await saveProfile(profile);
  }

  Future<void> setAccountLoggedIn({
    required String userId,
    required String name,
    required bool loggedIn,
  }) async {
    final profile = await getProfile();
    profile['user_id'] = userId.trim().toLowerCase();
    if (name.trim().isNotEmpty) {
      profile['name'] = name.trim();
    }
    profile['onboarded'] = true;
    profile['is_logged_in'] = loggedIn;
    profile['created_at'] ??= DateTime.now().toIso8601String();
    await saveProfile(profile);
  }

  Future<void> markMoneySyncPrompted({bool value = true}) async {
    final profile = await getProfile();
    profile['money_sync_prompted'] = value;
    await saveProfile(profile);
  }

  // ---------------- SETTINGS ----------------
  Future<Map<String, dynamic>> getSettings() async {
    final prefs = await _prefs;
    final raw = prefs.getString(_kSettingsKey);
    if (raw == null || raw.isEmpty) {
      return {
        'currency': '₹',
        'tracking_mode': 'email',
        'groq_api_key': '',
        'groq_model': 'openai/gpt-oss-20b',
        'gdrive_email': '',
        'gdrive_token': '',
        'gdrive_folder_id': '',
        'last_backup_at': '',
      };
    }
    final decoded = Map<String, dynamic>.from(jsonDecode(raw));
    if (decoded['groq_model'] == null ||
        decoded['groq_model'].toString().isEmpty ||
        decoded['groq_model'] == 'llama-3.3-70b-versatile') {
      decoded['groq_model'] = 'openai/gpt-oss-20b';
    }
    return decoded;
  }

  Future<void> saveSettings(Map<String, dynamic> settings) async {
    final prefs = await _prefs;
    await prefs.setString(_kSettingsKey, jsonEncode(settings));
  }

  Future<void> updateSetting(String key, dynamic value) async {
    final settings = await getSettings();
    settings[key] = value;
    await saveSettings(settings);
  }

  // ---------------- TO-DOs ----------------
  Future<List<TodoItem>> getTodos() async {
    final prefs = await _prefs;
    final raw = prefs.getString(_kTodosKey);
    if (raw == null || raw.isEmpty) return [];
    final list = jsonDecode(raw) as List<dynamic>;
    return list.map((e) => TodoItem.fromJson(Map<String, dynamic>.from(e))).toList();
  }

  Future<void> saveTodos(List<TodoItem> items) async {
    final prefs = await _prefs;
    await prefs.setString(_kTodosKey, jsonEncode(items.map((e) => e.toJson()).toList()));
  }

  // ---------------- GLOW ROUTINE & DATED PLANNER ----------------
  Future<List<PlannerSection>> getPlannerSections() async {
    final prefs = await _prefs;
    final raw = prefs.getString(_kPlannerSectionsKey);
    if (raw == null || raw.isEmpty) {
      await savePlannerSections(defaultPlannerSections);
      return List<PlannerSection>.from(defaultPlannerSections);
    }
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      final parsed = list
          .map((e) => PlannerSection.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      if (parsed.isEmpty) {
        await savePlannerSections(defaultPlannerSections);
        return List<PlannerSection>.from(defaultPlannerSections);
      }
      return parsed;
    } catch (_) {
      return List<PlannerSection>.from(defaultPlannerSections);
    }
  }

  Future<void> savePlannerSections(List<PlannerSection> sections) async {
    final prefs = await _prefs;
    await prefs.setString(
      _kPlannerSectionsKey,
      jsonEncode(sections.map((e) => e.toJson()).toList()),
    );
    onPlannerChanged?.call();
  }

  Future<List<RoutineTask>> getPlannerRoutines() async {
    final prefs = await _prefs;
    final raw = prefs.getString(_kPlannerRoutinesKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .map((e) => RoutineTask.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> savePlannerRoutines(List<RoutineTask> routines) async {
    final prefs = await _prefs;
    await prefs.setString(
      _kPlannerRoutinesKey,
      jsonEncode(routines.map((e) => e.toJson()).toList()),
    );
    onPlannerChanged?.call();
  }

  Future<List<DatedTodoItem>> getPlannerDatedTodos() async {
    final prefs = await _prefs;
    final raw = prefs.getString(_kPlannerDatedTodosKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .map((e) => DatedTodoItem.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> savePlannerDatedTodos(List<DatedTodoItem> items) async {
    final prefs = await _prefs;
    await prefs.setString(
      _kPlannerDatedTodosKey,
      jsonEncode(items.map((e) => e.toJson()).toList()),
    );
    onPlannerChanged?.call();
  }

  /// Loads daily completion and water logs, pruning entries older than 31 days.
  Future<Map<String, dynamic>> getPlannerLogs() async {
    final prefs = await _prefs;
    final raw = prefs.getString(_kPlannerLogsKey);
    if (raw == null || raw.isEmpty) return {};
    try {
      final map = Map<String, dynamic>.from(jsonDecode(raw));
      final cutoff = DateTime.now().subtract(const Duration(days: 31));
      final cutoffStr =
          '${cutoff.year}-${cutoff.month.toString().padLeft(2, '0')}-${cutoff.day.toString().padLeft(2, '0')}';
      final pruned = <String, dynamic>{};
      bool changed = false;
      map.forEach((key, value) {
        if (key.length >= 10) {
          final datePart = key.substring(0, 10);
          if (datePart.compareTo(cutoffStr) < 0) {
            changed = true;
            return;
          }
        }
        pruned[key] = value;
      });
      if (changed) {
        await savePlannerLogs(pruned);
      }
      return pruned;
    } catch (_) {
      return {};
    }
  }

  Future<void> savePlannerLogs(Map<String, dynamic> logs) async {
    final prefs = await _prefs;
    await prefs.setString(_kPlannerLogsKey, jsonEncode(logs));
    onPlannerChanged?.call();
  }

  Future<bool> getPlannerDarkMode() async {
    final prefs = await _prefs;
    return prefs.getBool(_kPlannerDarkModeKey) ?? false;
  }

  Future<void> savePlannerDarkMode(bool isDark) async {
    final prefs = await _prefs;
    await prefs.setBool(_kPlannerDarkModeKey, isDark);
  }

  // ---------------- BANK ACCOUNTS ----------------
  Future<List<BankAccountModel>> getBankAccounts() async {
    final prefs = await _prefs;
    final raw = prefs.getString(_kBankAccountsKey);
    if (raw == null || raw.isEmpty) return [];
    final list = jsonDecode(raw) as List<dynamic>;
    return list.map((e) => BankAccountModel.fromJson(Map<String, dynamic>.from(e))).toList();
  }

  Future<void> saveBankAccounts(List<BankAccountModel> accounts) async {
    final prefs = await _prefs;
    await prefs.setString(_kBankAccountsKey, jsonEncode(accounts.map((e) => e.toJson()).toList()));
  }

  Future<BankAccountModel> ensureBankAccount(
    String name, {
    double initialBalance = 0.0,
    String accountType = 'Savings',
    String? last4,
  }) async {
    final clean = name.trim();
    final accounts = await getBankAccounts();
    final existingIdx = accounts.indexWhere((a) => a.name.trim().toLowerCase() == clean.toLowerCase());
    if (existingIdx >= 0) {
      return accounts[existingIdx];
    }
    final created = BankAccountModel(
      id: 'bank_${DateTime.now().microsecondsSinceEpoch}',
      name: clean,
      balance: initialBalance,
      accountType: accountType,
      last4: last4,
      updatedAt: DateTime.now().toIso8601String(),
    );
    accounts.add(created);
    await saveBankAccounts(accounts);
    return created;
  }

  Future<BankAccountModel> upsertBankAccount({
    String? id,
    required String name,
    double? balance,
    String? accountType,
    String? last4,
  }) async {
    final clean = name.trim();
    final accounts = await getBankAccounts();
    int idx = -1;
    if (id != null && id.isNotEmpty) {
      idx = accounts.indexWhere((a) => a.id == id);
    }
    if (idx == -1) {
      idx = accounts.indexWhere((a) => a.name.trim().toLowerCase() == clean.toLowerCase());
    }

    if (idx >= 0) {
      final existing = accounts[idx];
      final updated = existing.copyWith(
        name: clean.isNotEmpty ? clean : existing.name,
        balance: balance ?? existing.balance,
        accountType: accountType ?? existing.accountType,
        last4: last4 ?? existing.last4,
        updatedAt: DateTime.now().toIso8601String(),
      );
      accounts[idx] = updated;
      await saveBankAccounts(accounts);
      return updated;
    }

    final created = BankAccountModel(
      id: 'bank_${DateTime.now().microsecondsSinceEpoch}',
      name: clean,
      balance: balance ?? 0.0,
      accountType: accountType ?? 'Savings',
      last4: last4,
      updatedAt: DateTime.now().toIso8601String(),
    );
    accounts.add(created);
    await saveBankAccounts(accounts);
    return created;
  }

  Future<void> deleteBankAccount(String idOrName) async {
    final target = idOrName.trim().toLowerCase();
    final accounts = await getBankAccounts();
    accounts.removeWhere((a) => a.id.toLowerCase() == target || a.name.trim().toLowerCase() == target);
    await saveBankAccounts(accounts);
  }

  // ---------------- CATEGORIES (INITIALLY EMPTY) ----------------
  Future<List<String>> getCategories() async {
    final prefs = await _prefs;
    final raw = prefs.getString(_kCategoriesKey);
    if (raw == null || raw.isEmpty) return [];
    final list = jsonDecode(raw) as List<dynamic>;
    return list.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList();
  }

  Future<void> saveCategories(List<String> categories) async {
    final seen = <String>{};
    final deduped = <String>[];
    for (final c in categories) {
      final clean = c.trim();
      if (clean.isNotEmpty && seen.add(clean.toLowerCase())) {
        deduped.add(clean);
      }
    }
    final prefs = await _prefs;
    await prefs.setString(_kCategoriesKey, jsonEncode(deduped));
  }

  Future<List<String>> addCategory(String name) async {
    final clean = name.trim();
    if (clean.isEmpty) return getCategories();
    final cats = await getCategories();
    if (cats.every((c) => c.toLowerCase() != clean.toLowerCase())) {
      cats.add(clean);
      await saveCategories(cats);
    }
    return getCategories();
  }

  Future<List<String>> renameCategory(String oldName, String newName) async {
    final oldLower = oldName.trim().toLowerCase();
    final newClean = newName.trim();
    if (newClean.isEmpty) return getCategories();
    final cats = await getCategories();
    final updated = cats.map((c) => c.toLowerCase() == oldLower ? newClean : c).toList();
    await saveCategories(updated);

    final txns = await getTransactionsRaw();
    bool changed = false;
    for (final t in txns) {
      if ((t['category'] ?? '').toString().trim().toLowerCase() == oldLower) {
        t['category'] = newClean;
        changed = true;
      }
    }
    if (changed) {
      await saveTransactionsRaw(txns);
    }
    return getCategories();
  }

  Future<List<String>> deleteCategory(String name) async {
    final target = name.trim().toLowerCase();
    final cats = await getCategories();
    cats.removeWhere((c) => c.toLowerCase() == target);
    await saveCategories(cats);
    return cats;
  }

  // ---------------- CHAT HISTORY ----------------
  Future<List<Map<String, dynamic>>> getChatHistory() async {
    final prefs = await _prefs;
    final raw = prefs.getString(_kChatHistoryKey);
    if (raw == null || raw.isEmpty) return [];
    final list = jsonDecode(raw) as List<dynamic>;
    return list.map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<void> saveChatHistory(List<Map<String, dynamic>> messages) async {
    final prefs = await _prefs;
    final trimmed = messages.length > 100 ? messages.sublist(messages.length - 100) : messages;
    await prefs.setString(_kChatHistoryKey, jsonEncode(trimmed));
  }

  Future<void> clearChatHistory() async {
    final prefs = await _prefs;
    await prefs.remove(_kChatHistoryKey);
  }

  // ---------------- TODO ASSISTANT CHAT & STATE ----------------
  Future<List<Map<String, dynamic>>> getTodoChatHistory() async {
    final prefs = await _prefs;
    final raw = prefs.getString(_kTodoChatHistoryKey);
    if (raw == null || raw.isEmpty) return [];
    final list = jsonDecode(raw) as List<dynamic>;
    return list.map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<void> saveTodoChatHistory(List<Map<String, dynamic>> messages) async {
    final prefs = await _prefs;
    final trimmed = messages.length > 100 ? messages.sublist(messages.length - 100) : messages;
    await prefs.setString(_kTodoChatHistoryKey, jsonEncode(trimmed));
  }

  Future<void> appendTodoChatMessage(Map<String, dynamic> message) async {
    final history = await getTodoChatHistory();
    history.add(message);
    await saveTodoChatHistory(history);
  }

  Future<void> clearTodoChatHistory() async {
    final prefs = await _prefs;
    await prefs.remove(_kTodoChatHistoryKey);
  }

  // ---------------- MONEY ASSISTANT CHAT ----------------
  Future<List<Map<String, String>>> getMoneyChatHistory() async {
    final prefs = await _prefs;
    final raw = prefs.getString(_kChatHistoryKey);
    if (raw == null || raw.isEmpty) return [];
    final list = jsonDecode(raw) as List<dynamic>;
    return list
        .whereType<Map>()
        .map((e) => {
              'role': (e['role'] ?? 'user').toString(),
              'content': (e['content'] ?? '').toString(),
            })
        .toList();
  }

  Future<void> saveMoneyChatHistory(List<Map<String, String>> messages) async {
    final prefs = await _prefs;
    final trimmed = messages.length > 100 ? messages.sublist(messages.length - 100) : messages;
    await prefs.setString(_kChatHistoryKey, jsonEncode(trimmed));
  }

  Future<void> clearMoneyChatHistory() async {
    final prefs = await _prefs;
    await prefs.remove(_kChatHistoryKey);
  }

  Future<Map<String, dynamic>> getAssistantState() async {
    final prefs = await _prefs;
    final raw = prefs.getString(_kAssistantStateKey);
    if (raw == null || raw.isEmpty) return {};
    return Map<String, dynamic>.from(jsonDecode(raw) as Map);
  }

  Future<void> saveAssistantState(Map<String, dynamic> state) async {
    final prefs = await _prefs;
    await prefs.setString(_kAssistantStateKey, jsonEncode(state));
    onPlannerChanged?.call();
  }

  Future<void> updateAssistantState(Map<String, dynamic> updates) async {
    final state = await getAssistantState();
    state.addAll(updates);
    await saveAssistantState(state);
  }

  // ---------------- TRANSACTIONS ----------------
  Future<List<Map<String, dynamic>>> getTransactionsRaw() async {
    final prefs = await _prefs;
    final raw = prefs.getString(_kTransactionsKey);
    if (raw == null || raw.isEmpty) return [];
    final list = jsonDecode(raw) as List<dynamic>;
    return list.map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<void> saveTransactionsRaw(List<Map<String, dynamic>> txns) async {
    final prefs = await _prefs;
    await prefs.setString(_kTransactionsKey, jsonEncode(txns));
  }

  // ---------------- BUDGETS ----------------
  Future<List<Map<String, dynamic>>> getBudgetsRaw() async {
    final prefs = await _prefs;
    final raw = prefs.getString(_kBudgetsKey);
    if (raw == null || raw.isEmpty) return [];
    final list = jsonDecode(raw) as List<dynamic>;
    return list.map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<void> saveBudgetsRaw(List<Map<String, dynamic>> budgets) async {
    final prefs = await _prefs;
    await prefs.setString(_kBudgetsKey, jsonEncode(budgets));
  }

  // ---------------- RECURRING ----------------
  Future<List<Map<String, dynamic>>> getRecurringRaw() async {
    final prefs = await _prefs;
    final raw = prefs.getString(_kRecurringKey);
    if (raw == null || raw.isEmpty) return [];
    final list = jsonDecode(raw) as List<dynamic>;
    return list.map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<void> saveRecurringRaw(List<Map<String, dynamic>> items) async {
    final prefs = await _prefs;
    await prefs.setString(_kRecurringKey, jsonEncode(items));
  }

  // ---------------- GMAIL ACCOUNTS (MAX 5, EACH MAX 10 SENDERS) ----------------
  Future<List<GmailAccountConfig>> getMailAccounts() async {
    final prefs = await _prefs;
    final raw = prefs.getString(_kMailAccountsKey);
    if (raw == null || raw.isEmpty) return [];
    final list = jsonDecode(raw) as List<dynamic>;
    return list.map((e) => GmailAccountConfig.fromJson(Map<String, dynamic>.from(e))).toList();
  }

  Future<void> saveMailAccounts(List<GmailAccountConfig> accounts) async {
    final trimmed = accounts.take(GmailAccountConfig.maxAccounts).map((acc) {
      return acc.copyWith(
        senders: acc.senders.take(GmailAccountConfig.maxSendersPerAccount).toList(),
      );
    }).toList();
    final prefs = await _prefs;
    await prefs.setString(_kMailAccountsKey, jsonEncode(trimmed.map((e) => e.toJson()).toList()));
  }

  Future<GmailAccountConfig> upsertMailAccount({
    String? accountId,
    required String email,
    String? displayName,
    String? oauthToken,
    bool? isOAuthConnected,
  }) async {
    final cleanEmail = email.trim().toLowerCase();
    final accounts = await getMailAccounts();

    int idx = -1;
    if (accountId != null) {
      idx = accounts.indexWhere((a) => a.id == accountId);
    }
    if (idx == -1) {
      idx = accounts.indexWhere((a) => a.email.toLowerCase() == cleanEmail);
    }

    if (idx >= 0) {
      final existing = accounts[idx];
      final updated = existing.copyWith(
        email: cleanEmail,
        displayName: (displayName != null && displayName.trim().isNotEmpty)
            ? displayName.trim()
            : existing.displayName,
        oauthToken: oauthToken ?? existing.oauthToken,
        isOAuthConnected: isOAuthConnected ?? existing.isOAuthConnected,
      );
      accounts[idx] = updated;
      await saveMailAccounts(accounts);
      return updated;
    }

    if (accounts.length >= GmailAccountConfig.maxAccounts) {
      throw Exception('Maximum ${GmailAccountConfig.maxAccounts} Gmail accounts allowed.');
    }

    final newAcc = GmailAccountConfig(
      id: 'gacc_${DateTime.now().millisecondsSinceEpoch}',
      email: cleanEmail,
      displayName: (displayName != null && displayName.trim().isNotEmpty)
          ? displayName.trim()
          : (cleanEmail.contains('@') ? cleanEmail.split('@')[0] : cleanEmail),
      oauthToken: oauthToken,
      isOAuthConnected: isOAuthConnected ?? (oauthToken != null && oauthToken.isNotEmpty),
      enabled: true,
      senders: const [],
    );
    accounts.add(newAcc);
    await saveMailAccounts(accounts);
    return newAcc;
  }

  Future<void> deleteMailAccount(String accountId) async {
    final accounts = await getMailAccounts();
    accounts.removeWhere((a) => a.id == accountId);
    await saveMailAccounts(accounts);
  }

  Future<void> addOrUpdateSender({
    required String accountId,
    String? senderId,
    required String senderEmail,
    required String bankAccountName,
    String? displayName,
    double initialBankBalance = 0.0,
  }) async {
    final cleanSender = senderEmail.trim().toLowerCase();
    final cleanBank = bankAccountName.trim();
    if (cleanBank.isEmpty) {
      throw Exception('Bank account name is required for every sender mail ID.');
    }

    final accounts = await getMailAccounts();
    final accIdx = accounts.indexWhere((a) => a.id == accountId);
    if (accIdx == -1) throw Exception('Gmail account not found');

    await ensureBankAccount(cleanBank, initialBalance: initialBankBalance);

    final acc = accounts[accIdx];
    final senders = List<SenderMailRule>.from(acc.senders);
    final label = (displayName != null && displayName.trim().isNotEmpty) ? displayName.trim() : cleanBank;

    if (senderId != null) {
      final sIdx = senders.indexWhere((s) => s.id == senderId);
      if (sIdx >= 0) {
        senders[sIdx] = senders[sIdx].copyWith(
          email: cleanSender,
          displayName: label,
          bankAccountName: cleanBank,
        );
        accounts[accIdx] = acc.copyWith(senders: senders);
        await saveMailAccounts(accounts);
        return;
      }
    }

    if (senders.any((s) => s.email.toLowerCase() == cleanSender)) {
      throw Exception('Sender ID "$cleanSender" already exists under this account.');
    }

    if (senders.length >= GmailAccountConfig.maxSendersPerAccount) {
      throw Exception('Maximum ${GmailAccountConfig.maxSendersPerAccount} sender IDs allowed per Gmail account.');
    }

    senders.add(SenderMailRule(
      id: 'snd_${DateTime.now().microsecondsSinceEpoch}',
      email: cleanSender,
      displayName: label,
      bankAccountName: cleanBank,
      enabled: true,
    ));

    accounts[accIdx] = acc.copyWith(senders: senders);
    await saveMailAccounts(accounts);
  }

  Future<void> toggleSender({
    required String accountId,
    required String senderId,
    required bool enabled,
  }) async {
    final accounts = await getMailAccounts();
    final accIdx = accounts.indexWhere((a) => a.id == accountId);
    if (accIdx == -1) return;
    final senders = accounts[accIdx]
        .senders
        .map((s) => s.id == senderId ? s.copyWith(enabled: enabled) : s)
        .toList();
    accounts[accIdx] = accounts[accIdx].copyWith(senders: senders);
    await saveMailAccounts(accounts);
  }

  Future<void> deleteSender({
    required String accountId,
    required String senderId,
  }) async {
    final accounts = await getMailAccounts();
    final accIdx = accounts.indexWhere((a) => a.id == accountId);
    if (accIdx == -1) return;
    final senders = accounts[accIdx].senders.where((s) => s.id != senderId).toList();
    accounts[accIdx] = accounts[accIdx].copyWith(senders: senders);
    await saveMailAccounts(accounts);
  }

  // ---------------- SMS SENDER MAPPINGS & 500-ENTRY AUDIT LOGS ----------------
  Future<Map<String, String>> getSmsSenderMappings() async {
    final prefs = await _prefs;
    final raw = prefs.getString(_kSmsSendersKey);
    if (raw == null || raw.isEmpty) return {};
    final map = Map<String, dynamic>.from(jsonDecode(raw));
    return map.map((k, v) => MapEntry(k.toString().toUpperCase(), v.toString()));
  }

  Future<void> saveSmsSenderMappings(Map<String, String> mapping) async {
    final clean = <String, String>{};
    mapping.forEach((k, v) {
      if (k.trim().isNotEmpty && v.trim().isNotEmpty) {
        clean[k.trim().toUpperCase()] = v.trim();
      }
    });
    final prefs = await _prefs;
    await prefs.setString(_kSmsSendersKey, jsonEncode(clean));
  }

  Future<Map<String, String>> upsertSmsSenderMapping(
    String coreCode,
    String bankName, {
    double? initialBalance,
  }) async {
    final cleanCode = coreCode.trim().toUpperCase();
    final cleanBank = bankName.trim();
    if (cleanCode.isEmpty || cleanBank.isEmpty) return getSmsSenderMappings();
    if (initialBalance != null) {
      await upsertBankAccount(name: cleanBank, balance: initialBalance);
    } else {
      await ensureBankAccount(cleanBank);
    }
    final current = await getSmsSenderMappings();
    current[cleanCode] = cleanBank;
    await saveSmsSenderMappings(current);
    return current;
  }

  Future<void> deleteSmsSenderMapping(String coreCode) async {
    final current = await getSmsSenderMappings();
    current.remove(coreCode.trim().toUpperCase());
    await saveSmsSenderMappings(current);
  }

  Future<List<Map<String, dynamic>>> getIngestionLogsRaw() async {
    final prefs = await _prefs;
    final raw = prefs.getString(_kIngestionLogsKey);
    if (raw == null || raw.isEmpty) return [];
    final list = jsonDecode(raw) as List<dynamic>;
    return list.map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<List<Map<String, dynamic>>> appendIngestionLogsRaw(List<Map<String, dynamic>> newEntries) async {
    if (newEntries.isEmpty) return getIngestionLogsRaw();
    final existing = await getIngestionLogsRaw();
    final combined = [...newEntries, ...existing];
    final trimmed = combined.length > maxIngestionLogs ? combined.sublist(0, maxIngestionLogs) : combined;
    final prefs = await _prefs;
    await prefs.setString(_kIngestionLogsKey, jsonEncode(trimmed));
    return trimmed;
  }

  Future<void> clearIngestionLogs() async {
    final prefs = await _prefs;
    await prefs.remove(_kIngestionLogsKey);
  }

  // ---------------- FULL BACKUP & RESTORE ----------------
  Future<Map<String, dynamic>> exportBackupSnapshot({
    String? userId,
    String? password,
  }) async {
    final profile = await getProfile();
    final todos = await getTodos();
    final transactions = await getTransactionsRaw();
    final budgets = await getBudgetsRaw();
    final recurring = await getRecurringRaw();
    final mailAccounts = await getMailAccounts();
    final smsSenders = await getSmsSenderMappings();
    final ingestionLogs = await getIngestionLogsRaw();
    final bankAccounts = await getBankAccounts();
    final categories = await getCategories();
    final chatHistory = await getChatHistory();
    final settings = await getSettings();
    final plannerSections = await getPlannerSections();
    final plannerRoutines = await getPlannerRoutines();
    final plannerDatedTodos = await getPlannerDatedTodos();
    final plannerLogs = await getPlannerLogs();

    final effectiveUserId = (userId ?? profile['user_id'] ?? '').toString().trim();

    return {
      'profile': profile,
      if (effectiveUserId.isNotEmpty)
        'account_credentials': {
          'user_id': effectiveUserId,
          'password': password ?? '',
          'note': 'Saved in your Google Drive backup so you can check your User ID & Password if you forget them.',
        },
      'todos': todos.map((e) => e.toJson()).toList(),
      'transactions': transactions,
      'budgets': budgets,
      'recurring_payments': recurring,
      'mail_accounts': mailAccounts.map((e) => e.toJson()).toList(),
      'sms_senders': smsSenders,
      'ingestion_logs': ingestionLogs,
      'bank_accounts': bankAccounts.map((e) => e.toJson()).toList(),
      'categories': categories,
      'chat_history': chatHistory,
      'settings': settings,
      'planner_sections': plannerSections.map((e) => e.toJson()).toList(),
      'planner_routines': plannerRoutines.map((e) => e.toJson()).toList(),
      'planner_dated_todos': plannerDatedTodos.map((e) => e.toJson()).toList(),
      'planner_logs': plannerLogs,
    };
  }

  Future<void> restoreBackupSnapshot(
    Map<String, dynamic> snapshot, {
    String? gdriveEmail,
    String? gdriveToken,
    String? gdriveFolderId,
  }) async {
    if (snapshot['profile'] is Map) {
      final p = Map<String, dynamic>.from(snapshot['profile']);
      p['onboarded'] = true;
      await saveProfile(p);
    }
    if (snapshot['todos'] is List) {
      final list = (snapshot['todos'] as List)
          .map((e) => TodoItem.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      await saveTodos(list);
    }
    if (snapshot['transactions'] is List) {
      await saveTransactionsRaw(
        (snapshot['transactions'] as List).map((e) => Map<String, dynamic>.from(e)).toList(),
      );
    }
    if (snapshot['budgets'] is List) {
      await saveBudgetsRaw(
        (snapshot['budgets'] as List).map((e) => Map<String, dynamic>.from(e)).toList(),
      );
    }
    if (snapshot['recurring_payments'] is List) {
      await saveRecurringRaw(
        (snapshot['recurring_payments'] as List).map((e) => Map<String, dynamic>.from(e)).toList(),
      );
    }
    if (snapshot['mail_accounts'] is List) {
      final list = (snapshot['mail_accounts'] as List)
          .map((e) => GmailAccountConfig.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      await saveMailAccounts(list);
    }
    if (snapshot['sms_senders'] is Map) {
      final map = Map<String, dynamic>.from(snapshot['sms_senders']);
      await saveSmsSenderMappings(map.map((k, v) => MapEntry(k, v.toString())));
    }
    if (snapshot['ingestion_logs'] is List) {
      final rawLogs = (snapshot['ingestion_logs'] as List)
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final capped = rawLogs.length > maxIngestionLogs ? rawLogs.sublist(0, maxIngestionLogs) : rawLogs;
      final prefs = await _prefs;
      await prefs.setString(_kIngestionLogsKey, jsonEncode(capped));
    }
    if (snapshot['bank_accounts'] is List) {
      final list = (snapshot['bank_accounts'] as List)
          .map((e) => BankAccountModel.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      await saveBankAccounts(list);
    }
    if (snapshot['categories'] is List) {
      await saveCategories(
        (snapshot['categories'] as List).map((e) => e.toString()).toList(),
      );
    }
    if (snapshot['chat_history'] is List) {
      await saveChatHistory(
        (snapshot['chat_history'] as List).map((e) => Map<String, dynamic>.from(e)).toList(),
      );
    }
    if (snapshot['settings'] is Map) {
      final s = Map<String, dynamic>.from(snapshot['settings']);
      if (gdriveEmail != null && gdriveEmail.isNotEmpty) s['gdrive_email'] = gdriveEmail;
      if (gdriveToken != null && gdriveToken.isNotEmpty) s['gdrive_token'] = gdriveToken;
      if (gdriveFolderId != null && gdriveFolderId.isNotEmpty) s['gdrive_folder_id'] = gdriveFolderId;
      await saveSettings(s);
    }
    if (snapshot['planner_sections'] is List) {
      final list = (snapshot['planner_sections'] as List)
          .map((e) => PlannerSection.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      await savePlannerSections(list);
    }
    if (snapshot['planner_routines'] is List) {
      final list = (snapshot['planner_routines'] as List)
          .map((e) => RoutineTask.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      await savePlannerRoutines(list);
    }
    if (snapshot['planner_dated_todos'] is List) {
      final list = (snapshot['planner_dated_todos'] as List)
          .map((e) => DatedTodoItem.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      await savePlannerDatedTodos(list);
    }
    if (snapshot['planner_logs'] is Map) {
      await savePlannerLogs(Map<String, dynamic>.from(snapshot['planner_logs']));
    }
  }

  Future<void> clearMoneyDataOnly() async {
    final prefs = await _prefs;
    await prefs.remove(_kTransactionsKey);
    await prefs.remove(_kBudgetsKey);
    await prefs.remove(_kRecurringKey);
    await prefs.remove(_kMailAccountsKey);
    await prefs.remove(_kSmsSendersKey);
    await prefs.remove(_kIngestionLogsKey);
    await prefs.remove(_kBankAccountsKey);
    await prefs.remove(_kCategoriesKey);
    await prefs.remove(_kChatHistoryKey);

    // Anchor sync timestamps to now so old SMS/emails are not re-imported after clearing
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final settings = await getSettings();
    settings['last_sms_synced_ms'] = nowMs;
    settings['last_email_synced_ms'] = nowMs;
    await saveSettings(settings);
  }

  Future<void> clearAllLocalData() async {
    final prefs = await _prefs;
    await prefs.remove(_kProfileKey);
    await prefs.remove(_kTodosKey);
    await prefs.remove(_kTransactionsKey);
    await prefs.remove(_kBudgetsKey);
    await prefs.remove(_kRecurringKey);
    await prefs.remove(_kMailAccountsKey);
    await prefs.remove(_kSmsSendersKey);
    await prefs.remove(_kIngestionLogsKey);
    await prefs.remove(_kBankAccountsKey);
    await prefs.remove(_kCategoriesKey);
    await prefs.remove(_kChatHistoryKey);
    await prefs.remove(_kSettingsKey);
    await prefs.remove(_kPlannerSectionsKey);
    await prefs.remove(_kPlannerRoutinesKey);
    await prefs.remove(_kPlannerDatedTodosKey);
    await prefs.remove(_kPlannerLogsKey);
    await prefs.remove(_kPlannerDarkModeKey);
    await prefs.remove(_kAssistantStateKey);
    onPlannerChanged?.call();
  }
}
