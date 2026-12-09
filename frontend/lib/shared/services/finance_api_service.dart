import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../core/config/api_config.dart';
import '../../core/network/api_client.dart';
import '../../core/security/secure_storage_service.dart';
import '../../core/services/notification_service.dart';
import '../../core/services/sms_reader_service.dart';
import '../../core/storage/local_db_service.dart';
import '../models/dashboard_model.dart';
import '../models/transaction_model.dart';
import '../models/budget_model.dart';
import '../models/recurring_model.dart';
import '../models/sender_model.dart';
import '../models/todo_model.dart';
import '../models/planner_models.dart';
import '../models/gmail_account_model.dart';
import '../models/bank_account_model.dart';
import '../models/ingestion_log_model.dart';
import '../models/diary_model.dart';

final apiClientProvider = Provider<ApiClient>((ref) => ApiClient());
final localDbServiceProvider = Provider<LocalDbService>((ref) => LocalDbService());
final smsReaderServiceProvider = Provider<SmsReaderService>((ref) => SmsReaderService());
final financeApiServiceProvider = Provider<FinanceApiService>(
  (ref) => FinanceApiService(
    ref.read(apiClientProvider),
    ref.read(localDbServiceProvider),
    ref.read(smsReaderServiceProvider),
  ),
);

class FinanceApiService {
  final ApiClient _client;
  final LocalDbService _db;
  final SmsReaderService _smsReader;
  final SecureStorageService _storage = SecureStorageService();
  final ValueNotifier<int> syncTick = ValueNotifier<int>(0);
  bool _isAutoSyncing = false;
  DateTime? _lastAutoSyncAt;

  FinanceApiService(this._client, this._db, this._smsReader);

  // ---------------- MINIMEE PROFILE & SESSION ----------------
  Future<Map<String, dynamic>> getUserProfile() => _db.getProfile();
  Future<void> setUserName(String name) => _db.setUserName(name);
  Future<void> markMoneySyncPrompted({bool value = true}) =>
      _db.markMoneySyncPrompted(value: value);

  Future<String?> getLoggedInUserId() => _storage.getUserId();
  Future<bool> isAccountLoggedIn() async {
    final profile = await _db.getProfile();
    if (profile['is_logged_in'] == true) return true;
    return _storage.isLoggedIn();
  }

  Future<Map<String, dynamic>> registerAccount({
    required String userId,
    required String password,
    required String name,
  }) async {
    final deviceId = await _storage.getOrCreateDeviceId();
    final res = await _client.postPublic(ApiConfig.authRegister, {
      'user_id': userId.trim().toLowerCase(),
      'password': password,
      'name': name.trim(),
      'device_id': deviceId,
    });
    final token = (res['access_token'] ?? '').toString();
    final user = Map<String, dynamic>.from(res['user'] ?? {});
    final savedId = (user['user_id'] ?? userId).toString().trim().toLowerCase();
    final savedName = (user['name'] ?? name).toString().trim();

    await _storage.saveAccountSession(
      token: token,
      userId: savedId,
      password: password,
      name: savedName,
    );
    await _db.setAccountLoggedIn(userId: savedId, name: savedName, loggedIn: true);
    return Map<String, dynamic>.from(res);
  }

  Future<Map<String, dynamic>> loginAccount({
    required String userId,
    required String password,
    bool forceLogin = false,
  }) async {
    final deviceId = await _storage.getOrCreateDeviceId();
    final res = await _client.postPublic(ApiConfig.authLogin, {
      'user_id': userId.trim().toLowerCase(),
      'password': password,
      'device_id': deviceId,
      'force_login': forceLogin,
    });
    final token = (res['access_token'] ?? '').toString();
    final user = Map<String, dynamic>.from(res['user'] ?? {});
    final savedId = (user['user_id'] ?? userId).toString().trim().toLowerCase();
    final savedName = (user['name'] ?? savedId).toString().trim();

    await _storage.saveAccountSession(
      token: token,
      userId: savedId,
      password: password,
      name: savedName,
    );
    await _db.setAccountLoggedIn(userId: savedId, name: savedName, loggedIn: true);
    return Map<String, dynamic>.from(res);
  }

  Future<void> logoutAccount() async {
    final profile = await _db.getProfile();
    final storedId = await _storage.getUserId();
    final userId = (storedId ?? profile['user_id'] ?? '').toString().trim().toLowerCase();
    if (userId.isEmpty) {
      throw Exception('No logged-in User ID found.');
    }
    final deviceId = await _storage.getOrCreateDeviceId();

    // Requires internet & MongoDB update; throws if offline/unreachable so local session stays intact.
    await _client.postPublic(ApiConfig.authLogout, {
      'user_id': userId,
      'device_id': deviceId,
    });

    await _storage.clearAccountSession();
    await _db.setAccountLoggedIn(
      userId: '',
      name: (profile['name'] ?? '').toString(),
      loggedIn: false,
    );
  }

  Future<void> clearLocalAccountState() async {
    final profile = await _db.getProfile();
    await _storage.clearAccountSession();
    await _db.setAccountLoggedIn(
      userId: '',
      name: (profile['name'] ?? '').toString(),
      loggedIn: false,
    );
  }

  Future<bool> checkSessionActive() async {
    final token = await _storage.getAuthToken();
    if (token == null || token.isEmpty) return true;
    try {
      await _client.get(ApiConfig.authSession, null, token);
      return true;
    } catch (e) {
      final msg = e.toString().toLowerCase();
      if (msg.contains('another device') || msg.contains('session expired')) {
        await clearLocalAccountState();
        return false;
      }
      // Keep offline/transient server errors non-blocking so local data stays accessible.
      return true;
    }
  }

  Future<Map<String, dynamic>> getLocalSettings() => _db.getSettings();
  Future<void> updateLocalSetting(String key, dynamic value) =>
      _db.updateSetting(key, value);

  // Google OAuth URL builder
  Future<Map<String, String>> getGoogleAuthSession({
    String purpose = 'general',
    String? returnUrl,
    String? loginHint,
  }) async {
    final defaultReturn = kIsWeb && (Uri.base.scheme == 'http' || Uri.base.scheme == 'https')
        ? Uri.base.origin
        : 'mobile_app';
    final params = <String, dynamic>{
      'purpose': purpose,
      'return_url': returnUrl ?? defaultReturn,
    };
    if (loginHint != null && loginHint.trim().isNotEmpty) {
      params['login_hint'] = loginHint.trim();
    }
    final res = await _client.get(ApiConfig.authGoogleUrl, params);
    final url = res['auth_url'] ?? res['authorization_url'];
    if (url == null || url.toString().isEmpty) {
      throw Exception('Backend did not return a valid Google authentication URL.');
    }
    return {
      'auth_url': url.toString(),
      'session_id': (res['session_id'] ?? '').toString(),
    };
  }

  Future<String> getGoogleAuthUrl({
    String purpose = 'general',
    String? returnUrl,
    String? loginHint,
  }) async {
    final session = await getGoogleAuthSession(
      purpose: purpose,
      returnUrl: returnUrl,
      loginHint: loginHint,
    );
    return session['auth_url'] ?? '';
  }

  Future<bool> pollAndSaveGoogleDriveAuth(String sessionId) async {
    if (sessionId.isEmpty) return false;
    try {
      final res = await _client.get(ApiConfig.authGooglePoll, {'session_id': sessionId});
      if (res['status'] == 'completed') {
        final token = (res['token'] ?? '').toString();
        final email = (res['email'] ?? '').toString();
        final folderId = (res['folder_id'] ?? '').toString();
        if (token.isNotEmpty && email.isNotEmpty) {
          await _db.updateSetting('gdrive_email', email);
          await _db.updateSetting('gdrive_token', token);
          if (folderId.isNotEmpty) {
            await _db.updateSetting('gdrive_folder_id', folderId);
          }
          return true;
        }
      }
    } catch (_) {}
    return false;
  }

  /// Polls the backend for a finished browser OAuth (mobile/desktop have no redirect back
  /// into the app), then saves the connected Gmail account locally. Returns the email or null.
  Future<String?> pollAndSaveGmailAuth(String sessionId) async {
    if (sessionId.isEmpty) return null;
    try {
      final res = await _client.get(ApiConfig.authGooglePoll, {'session_id': sessionId});
      if (res['status'] == 'completed') {
        final token = (res['token'] ?? '').toString();
        final email = (res['email'] ?? '').toString();
        final name = (res['name'] ?? '').toString();
        if (token.isNotEmpty && email.isNotEmpty) {
          await upsertMailAccount(
            email: email,
            displayName: name.isEmpty ? null : name,
            oauthToken: token,
            isOAuthConnected: true,
          );
          await markMoneySyncPrompted(value: true);
          return email;
        }
      }
    } catch (_) {}
    return null;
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
    await _db.setUserName(name);
  }

  // ---------------- GOOGLE DRIVE BACKUP & RESTORE ----------------
  Future<Map<String, dynamic>> getDriveStatus() async {
    final settings = await _db.getSettings();
    final email = (settings['gdrive_email'] ?? '').toString();
    final txns = await _db.getTransactionsRaw();
    final todos = await _db.getTodos();
    final budgets = await _db.getBudgetsRaw();
    return {
      'connected': email.isNotEmpty && (settings['gdrive_token'] ?? '').toString().isNotEmpty,
      'email': email,
      'folder_name': 'MoneyAssistant',
      'folder_id': settings['gdrive_folder_id'] ?? '',
      'last_backup_at': settings['last_backup_at'] ?? '',
      'counts': {
        'transactions': txns.length,
        'todos': todos.length,
        'budgets': budgets.length,
      }
    };
  }

  Future<Map<String, dynamic>> backupToGoogleDrive() async {
    final settings = await _db.getSettings();
    final token = (settings['gdrive_token'] ?? '').toString();
    if (token.isEmpty) {
      throw Exception('Please connect your Google Drive account first.');
    }
    final userId = await _storage.getUserId();
    final password = await _storage.getAccountPassword();
    final snapshot = await _db.exportBackupSnapshot(
      userId: userId,
      password: password,
    );
    final res = await _client.post(
      ApiConfig.driveBackup,
      {'backup_data': snapshot, 'folder_name': 'MoneyAssistant'},
      overrideToken: token,
    );
    await _db.updateSetting('last_backup_at', res['backed_up_at'] ?? DateTime.now().toIso8601String());
    if (res['folder_id'] != null) {
      await _db.updateSetting('gdrive_folder_id', res['folder_id']);
    }
    return Map<String, dynamic>.from(res);
  }

  Future<Map<String, dynamic>> restoreFromGoogleDrive({
    String? overrideToken,
    String? overrideEmail,
    String? overrideFolderId,
  }) async {
    final settings = await _db.getSettings();
    final token = overrideToken ?? (settings['gdrive_token'] ?? '').toString();
    if (token.isEmpty) {
      throw Exception('No Google Drive token available to restore from.');
    }
    final res = await _client.get(ApiConfig.driveRestore, null, token);
    final backupData = Map<String, dynamic>.from(res['backup_data'] ?? {});
    await _db.restoreBackupSnapshot(
      backupData,
      gdriveEmail: overrideEmail ?? res['account_email'],
      gdriveToken: token,
      gdriveFolderId: overrideFolderId,
    );
    if (backupData['account_credentials'] is Map) {
      final creds = Map<String, dynamic>.from(backupData['account_credentials']);
      final restoredId = (creds['user_id'] ?? '').toString().trim();
      final restoredPw = (creds['password'] ?? '').toString();
      if (restoredId.isNotEmpty) {
        await _storage.saveAccountBackupCredentials(
          userId: restoredId,
          password: restoredPw,
        );
      }
    }
    return Map<String, dynamic>.from(res);
  }

  Future<void> disconnectDrive() async {
    await _db.updateSetting('gdrive_email', '');
    await _db.updateSetting('gdrive_token', '');
    await _db.updateSetting('gdrive_folder_id', '');
  }

  Future<void> resetWorkspace() async {
    await _db.clearAllLocalData();
    await _storage.clearSession();
  }

  Future<void> clearMoneyData() async {
    await _db.clearMoneyDataOnly();
    syncTick.value++;
  }

  // ---------------- TO-DO LOCAL CRUD ----------------
  Future<List<TodoItem>> getTodos() async {
    final list = await _db.getTodos();
    list.sort((a, b) {
      if (a.isCompleted != b.isCompleted) return a.isCompleted ? 1 : -1;
      const order = {'high': 0, 'medium': 1, 'low': 2};
      final pCmp = (order[a.priority] ?? 1).compareTo(order[b.priority] ?? 1);
      if (pCmp != 0) return pCmp;
      return b.createdAt.compareTo(a.createdAt);
    });
    return list;
  }

  Future<TodoItem> addTodo({
    required String title,
    String? note,
    String category = 'Personal',
    String priority = 'medium',
    String? dueDate,
  }) async {
    final list = await _db.getTodos();
    final item = TodoItem(
      id: 'todo_${DateTime.now().microsecondsSinceEpoch}',
      title: title.trim(),
      note: note?.trim().isEmpty == true ? null : note?.trim(),
      category: category,
      priority: priority,
      dueDate: dueDate,
      isCompleted: false,
      createdAt: DateTime.now().toIso8601String(),
    );
    list.insert(0, item);
    await _db.saveTodos(list);
    return item;
  }

  Future<void> updateTodo(TodoItem updated) async {
    final list = await _db.getTodos();
    final idx = list.indexWhere((t) => t.id == updated.id);
    if (idx >= 0) {
      list[idx] = updated;
      await _db.saveTodos(list);
    }
  }

  Future<void> toggleTodo(String id) async {
    final list = await _db.getTodos();
    final idx = list.indexWhere((t) => t.id == id);
    if (idx >= 0) {
      list[idx] = list[idx].copyWith(isCompleted: !list[idx].isCompleted);
      await _db.saveTodos(list);
    }
  }

  Future<void> deleteTodo(String id) async {
    final list = await _db.getTodos();
    list.removeWhere((t) => t.id == id);
    await _db.saveTodos(list);
  }

  // ---------------- GLOW ROUTINE & DATED PLANNER ----------------
  Future<List<PlannerSection>> getPlannerSections() => _db.getPlannerSections();
  Future<void> savePlannerSections(List<PlannerSection> sections) =>
      _db.savePlannerSections(sections);

  Future<List<RoutineTask>> getPlannerRoutines() => _db.getPlannerRoutines();
  Future<void> savePlannerRoutines(List<RoutineTask> routines) =>
      _db.savePlannerRoutines(routines);

  Future<List<DatedTodoItem>> getPlannerDatedTodos() => _db.getPlannerDatedTodos();
  Future<void> savePlannerDatedTodos(List<DatedTodoItem> items) =>
      _db.savePlannerDatedTodos(items);

  Future<Map<String, dynamic>> getPlannerLogs() => _db.getPlannerLogs();
  Future<void> savePlannerLogs(Map<String, dynamic> logs) =>
      _db.savePlannerLogs(logs);

  Future<bool> getPlannerDarkMode() => _db.getPlannerDarkMode();
  Future<void> savePlannerDarkMode(bool isDark) =>
      _db.savePlannerDarkMode(isDark);

  /// Sends a message to the To-Do / Routine LLM chat endpoint with offline fallback.
  Future<List<Map<String, dynamic>>> getTodoChatHistory() => _db.getTodoChatHistory();
  Future<void> saveTodoChatHistory(List<Map<String, dynamic>> messages) =>
      _db.saveTodoChatHistory(messages);
  Future<void> clearTodoChatHistory() => _db.clearTodoChatHistory();

  Future<List<Map<String, String>>> getMoneyChatHistory() => _db.getMoneyChatHistory();
  Future<void> saveMoneyChatHistory(List<Map<String, String>> messages) =>
      _db.saveMoneyChatHistory(messages);
  Future<void> clearMoneyChatHistory() => _db.clearMoneyChatHistory();

  Future<Map<String, dynamic>> sendTodoChatMessage(
    String message,
    List<Map<String, String>> history, {
    required String selectedDate,
    required String currentDay,
  }) async {
    final sections = await getPlannerSections();
    final routines = await getPlannerRoutines();
    final datedTodos = await getPlannerDatedTodos();
    final logs = await getPlannerLogs();
    final assistantState = await _db.getAssistantState();
    final txns = await _db.getTransactionsRaw();
    final accounts = await _db.getBankAccounts();
    final categories = await _db.getCategories();
    final settings = await _db.getSettings();
    final groqKey = (settings['groq_api_key'] ?? '').toString().trim();
    final groqModel = (settings['groq_model'] ?? '').toString().trim();
    final todayStr = DateFormat('yyyy-MM-dd').format(DateTime.now());

    try {
      final res = Map<String, dynamic>.from(
        await _client.post(ApiConfig.todoChatMessage, {
          'message': message,
          'history': history,
          'sections': sections.map((s) => s.toJson()).toList(),
          'routines': routines.map((r) => r.toJson()).toList(),
          'dated_todos': datedTodos.map((d) => d.toJson()).toList(),
          'logs': logs,
          'assistant_state': assistantState,
          'transactions': txns,
          'bank_accounts': accounts.map((a) => a.toJson()).toList(),
          'categories': categories,
          'selected_date': selectedDate,
          'today_date': todayStr,
          'current_day': currentDay,
          'current_time': DateFormat('HH:mm').format(DateTime.now()),
          'groq_api_key': groqKey.isEmpty ? null : groqKey,
          'groq_model': groqModel.isEmpty ? null : groqModel,
        }),
      );
      return res;
    } catch (_) {
      return _offlineTodoChatFallback(
        message,
        sections: sections,
        selectedDate: selectedDate,
        currentDay: currentDay,
      );
    }
  }

  Map<String, dynamic> _offlineTodoChatFallback(
    String message, {
    required List<PlannerSection> sections,
    required String selectedDate,
    required String currentDay,
  }) {
    final text = message.trim();
    final lower = text.toLowerCase();

    String guessSec(String s) {
      final sl = s.toLowerCase();
      for (final sec in sections) {
        if (sl.contains(sec.name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9 ]'), '').trim())) {
          return sec.id;
        }
      }
      if (sl.contains('morning') || sl.contains('breakfast') || sl.contains('yoga') || sl.contains('warm water')) return 'mrng';
      if (sl.contains('afternoon') || sl.contains('lunch') || sl.contains('study')) return 'afternoon';
      if (sl.contains('evening') || sl.contains('walk') || sl.contains('gym')) return 'eve';
      if (sl.contains('night') || sl.contains('sleep') || sl.contains('dinner')) return 'night';
      return sections.isNotEmpty ? sections.first.id : 'mrng';
    }

    String? parseTime(String s) {
      final m = RegExp(r'\b(\d{1,2})(?::(\d{2}))?\s*(am|pm)?\b', caseSensitive: false).firstMatch(s);
      if (m == null) return null;
      var h = int.tryParse(m.group(1) ?? '') ?? -1;
      final min = int.tryParse(m.group(2) ?? '0') ?? 0;
      final ap = (m.group(3) ?? '').toLowerCase();
      if (ap == 'pm' && h < 12) h += 12;
      if (ap == 'am' && h == 12) h = 0;
      if (h < 0 || h > 23 || min < 0 || min > 59) return null;
      return '${h.toString().padLeft(2, '0')}:${min.toString().padLeft(2, '0')}';
    }

    final lines = text
        .split(RegExp(r'\r?\n'))
        .map((l) => l.replaceFirst(RegExp(r'^[\-\*\•\d\.\)\s]+'), '').trim())
        .where((l) => l.isNotEmpty)
        .toList();

    if (lines.length >= 2 && !lower.startsWith('copy ')) {
      final items = lines.map((ln) {
        final t = parseTime(ln);
        final isDated = ln.toLowerCase().contains('tomorrow') || ln.toLowerCase().contains('appointment');
        return {
          'kind': isDated ? 'dated_todo' : 'routine',
          'title': ln,
          'icon': isDated ? '📅' : '✨',
          'sectionId': guessSec(ln),
          'timeOfDay': t ?? 'Daily Routine',
          'startDate': selectedDate,
          'endDate': selectedDate,
          'notifyEnabled': t != null,
          'notifyTime': t,
        };
      }).toList();
      return {
        'reply': 'I arranged ${items.length} tasks for you. Please review and confirm to add them all!',
        'actions': [
          {
            'action_type': 'propose_bulk_tasks',
            'payload': {'items': items},
          }
        ],
        'used_llm': false,
      };
    }

    if (lower.contains('copy') && (lower.contains('routine') || lower.contains('tomorrow'))) {
      final base = DateTime.tryParse(selectedDate) ?? DateTime.now();
      final tom = base.add(const Duration(days: 1));
      final tomStr = DateFormat('yyyy-MM-dd').format(tom);
      const dayNames = ['monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'sunday'];
      final tomDay = dayNames[tom.weekday - 1];
      return {
        'reply': 'Copied your active routines from $currentDay to $tomDay ($tomStr).',
        'actions': [
          {
            'action_type': 'copy_routine',
            'payload': {
              'sourceDay': currentDay,
              'targetDays': [tomDay],
              'targetDate': lower.contains('tomorrow') ? tomStr : null,
            },
          }
        ],
        'used_llm': false,
      };
    }

    if ((lower.contains('category') || lower.contains('section')) &&
        (lower.contains('timer') || lower.contains('notify') || lower.contains('notification'))) {
      final t = parseTime(text) ?? '08:00';
      final disable = lower.contains('off') || lower.contains('disable') || lower.contains('remove');
      final secId = guessSec(text);
      return {
        'reply': disable ? 'Disabled category timer for $secId.' : 'Set category timer at $t for $secId.',
        'actions': [
          {
            'action_type': 'set_category_timer',
            'payload': {'sectionId': secId, 'enabled': !disable, 'notifyTime': disable ? null : t},
          }
        ],
        'used_llm': false,
      };
    }

    return {
      'reply': 'Offline mode: Paste a multi-line task list to bulk-add with confirmation, or say "copy routine to tomorrow". Connect to the backend for full AI chat!',
      'actions': [],
      'used_llm': false,
    };
  }

  /// Executes non-proposal To-Do / Routine chat actions locally and persists them.
  Future<int> executeTodoChatActions(
    List<Map<String, dynamic>> actions, {
    required String selectedDate,
    required String currentDay,
  }) async {
    var sections = await getPlannerSections();
    var routines = await getPlannerRoutines();
    var datedTodos = await getPlannerDatedTodos();
    var logs = await getPlannerLogs();
    final todayStr = DateFormat('yyyy-MM-dd').format(DateTime.now());
    int applied = 0;

    PlannerSection resolveSection(String? idOrName) {
      if (idOrName != null && idOrName.isNotEmpty) {
        final byId = sections.where((s) => s.id == idOrName).toList();
        if (byId.isNotEmpty) return byId.first;
        final lower = idOrName.toLowerCase();
        final byName = sections.where((s) => s.name.toLowerCase().contains(lower)).toList();
        if (byName.isNotEmpty) return byName.first;
      }
      return sections.isNotEmpty
          ? sections.first
          : const PlannerSection(id: 'mrng', name: '🌅 Morning');
    }

    for (final act in actions) {
      final type = (act['action_type'] ?? '').toString();
      final p = Map<String, dynamic>.from(act['payload'] ?? {});
      if (type == 'propose_bulk_tasks') continue;

      if (type == 'add_routine') {
        final title = (p['category'] ?? p['title'] ?? '').toString().trim();
        if (title.isEmpty) continue;
        final sec = resolveSection((p['sectionId'] ?? p['sectionName'])?.toString());
        final videoId = extractYouTubeId((p['videoUrl'] ?? p['videoId'] ?? '').toString());
        final activeDays = (p['activeDays'] as List?)?.map((e) => e.toString().toLowerCase()).toSet();
        final sched = <String, RoutineDaySchedule>{};
        for (final d in plannerDaysList) {
          final dId = d['id']!;
          final isAct = activeDays == null || activeDays.isEmpty || activeDays.contains(dId);
          sched[dId] = RoutineDaySchedule(
            text: isAct ? title : '❌ Rest Day',
            status: isAct ? 'active' : 'off',
            videoId: videoId.isNotEmpty ? videoId : null,
          );
        }
        routines.add(RoutineTask(
          id: 'routine_${DateTime.now().microsecondsSinceEpoch}_${routines.length}',
          order: routines.length + 1,
          category: title,
          icon: (p['icon'] ?? '🌸').toString(),
          sectionId: sec.id,
          sectionName: sec.name,
          timeOfDay: (p['timeOfDay'] ?? 'Daily Routine').toString(),
          videoId: videoId.isNotEmpty ? videoId : null,
          notifyEnabled: p['notifyEnabled'] == true,
          notifyTime: p['notifyTime']?.toString(),
          schedule: sched,
        ));
        applied++;
      } else if (type == 'update_routine' || type == 'set_task_timer') {
        final id = p['id']?.toString();
        final match = (p['matchTitle'] ?? '').toString().toLowerCase();
        final rIdx = routines.indexWhere((r) =>
            (id != null && r.id == id) ||
            (match.isNotEmpty && r.category.toLowerCase().contains(match)));
        if (rIdx >= 0) {
          final cur = routines[rIdx];
          final sec = p['sectionId'] != null ? resolveSection(p['sectionId'].toString()) : null;
          final newTitle = p['category']?.toString() ?? cur.category;
          final days = (p['activeDays'] as List?)?.map((e) => e.toString().toLowerCase()).toSet();
          final newSched = Map<String, RoutineDaySchedule>.from(cur.schedule);
          for (final d in plannerDaysList) {
            final dId = d['id']!;
            final old = cur.schedule[dId];
            final isAct = (days == null || days.isEmpty)
                ? !(old?.isOff ?? false)
                : days.contains(dId);
            final keepText = old != null && !old.isOff && old.text != cur.category;
            newSched[dId] = RoutineDaySchedule(
              text: isAct ? (keepText ? old.text : newTitle) : '❌ Rest Day',
              status: isAct ? 'active' : 'off',
              videoId: old?.videoId,
              note: old?.note,
            );
          }
          routines[rIdx] = cur.copyWith(
            schedule: newSched,
            category: newTitle,
            icon: p['icon']?.toString() ?? cur.icon,
            sectionId: sec?.id ?? cur.sectionId,
            sectionName: sec?.name ?? cur.sectionName,
            timeOfDay: p['timeOfDay']?.toString() ?? cur.timeOfDay,
            notifyEnabled: p.containsKey('enabled')
                ? p['enabled'] == true
                : (p.containsKey('notifyEnabled') ? p['notifyEnabled'] == true : cur.notifyEnabled),
            notifyTime: p.containsKey('notifyTime') ? p['notifyTime']?.toString() : cur.notifyTime,
            clearNotifyTime: p['enabled'] == false || p['notifyEnabled'] == false,
          );
          applied++;
        } else if (type == 'set_task_timer') {
          final dIdx = datedTodos.indexWhere((d) =>
              (id != null && d.id == id) ||
              (match.isNotEmpty && d.title.toLowerCase().contains(match)));
          if (dIdx >= 0) {
            final cur = datedTodos[dIdx];
            datedTodos[dIdx] = cur.copyWith(
              notifyEnabled: p['enabled'] == true,
              notifyTime: p['notifyTime']?.toString(),
              clearNotifyTime: p['enabled'] == false,
            );
            applied++;
          }
        }
      } else if (type == 'delete_routine') {
        final id = p['id']?.toString();
        final match = (p['matchTitle'] ?? '').toString().toLowerCase();
        final before = routines.length;
        routines.removeWhere((r) =>
            (id != null && r.id == id) ||
            (match.isNotEmpty && r.category.toLowerCase().contains(match)));
        if (routines.length != before) applied++;
      } else if (type == 'toggle_routine_done') {
        final id = p['id']?.toString();
        final match = (p['matchTitle'] ?? '').toString().toLowerCase();
        final targetDate = (p['date'] ?? selectedDate).toString();
        final hit = routines.where((r) =>
            (id != null && r.id == id) ||
            (match.isNotEmpty && r.category.toLowerCase().contains(match)));
        for (final r in hit) {
          final k = '${targetDate}_routine_${r.id}';
          logs[k] = p.containsKey('done') ? p['done'] == true : !(logs[k] == true);
          applied++;
        }
      } else if (type == 'add_dated_todo') {
        final title = (p['title'] ?? '').toString().trim();
        if (title.isEmpty) continue;
        final sec = resolveSection((p['sectionId'] ?? p['sectionName'])?.toString());
        datedTodos.add(DatedTodoItem(
          id: 'dated_${DateTime.now().microsecondsSinceEpoch}_${datedTodos.length}',
          title: title,
          startDate: (p['startDate'] ?? selectedDate).toString(),
          endDate: (p['endDate'] ?? p['startDate'] ?? selectedDate).toString(),
          sectionId: sec.id,
          note: p['note']?.toString(),
          createdAt: todayStr,
          notifyEnabled: p['notifyEnabled'] == true,
          notifyTime: p['notifyTime']?.toString(),
        ));
        applied++;
      } else if (type == 'update_dated_todo') {
        final id = p['id']?.toString();
        final match = (p['matchTitle'] ?? '').toString().toLowerCase();
        final dIdx = datedTodos.indexWhere((d) =>
            (id != null && d.id == id) ||
            (match.isNotEmpty && d.title.toLowerCase().contains(match)));
        if (dIdx >= 0) {
          final cur = datedTodos[dIdx];
          datedTodos[dIdx] = cur.copyWith(
            title: p['title']?.toString() ?? cur.title,
            startDate: p['startDate']?.toString() ?? cur.startDate,
            endDate: p['endDate']?.toString() ?? cur.endDate,
            sectionId: p['sectionId']?.toString() ?? cur.sectionId,
            note: p['note']?.toString() ?? cur.note,
            notifyEnabled: p.containsKey('notifyEnabled') ? p['notifyEnabled'] == true : cur.notifyEnabled,
            notifyTime: p.containsKey('notifyTime') ? p['notifyTime']?.toString() : cur.notifyTime,
          );
          applied++;
        }
      } else if (type == 'delete_dated_todo') {
        final id = p['id']?.toString();
        final match = (p['matchTitle'] ?? '').toString().toLowerCase();
        final before = datedTodos.length;
        datedTodos.removeWhere((d) =>
            (id != null && d.id == id) ||
            (match.isNotEmpty && d.title.toLowerCase().contains(match)));
        if (datedTodos.length != before) applied++;
      } else if (type == 'toggle_dated_todo_done') {
        final id = p['id']?.toString();
        final match = (p['matchTitle'] ?? '').toString().toLowerCase();
        final targetDate = (p['date'] ?? selectedDate).toString();
        final hit = datedTodos.where((d) =>
            (id != null && d.id == id) ||
            (match.isNotEmpty && d.title.toLowerCase().contains(match)));
        for (final d in hit) {
          final k = '${targetDate}_dated_${d.id}';
          logs[k] = p.containsKey('done') ? p['done'] == true : !(logs[k] == true);
          applied++;
        }
      } else if (type == 'copy_routine') {
        final match = (p['matchTitle'] ?? '').toString().toLowerCase().trim();
        final sourceDay = (p['sourceDay'] ?? currentDay).toString().toLowerCase();
        final targetDays = (p['targetDays'] as List?)?.map((e) => e.toString().toLowerCase()).toList() ?? [];
        final targetDate = p['targetDate']?.toString();

        final sources = routines.where((r) {
          if (match.isNotEmpty && !r.category.toLowerCase().contains(match)) return false;
          final sched = r.schedule[sourceDay];
          return sched == null || !sched.isOff;
        }).toList();

        for (final src in sources) {
          final srcSched = src.schedule[sourceDay] ??
              RoutineDaySchedule(text: src.category, status: 'active', videoId: src.videoId);
          if (targetDays.isNotEmpty) {
            final idx = routines.indexWhere((r) => r.id == src.id);
            if (idx >= 0) {
              final newSched = Map<String, RoutineDaySchedule>.from(routines[idx].schedule);
              for (final td in targetDays) {
                newSched[td] = RoutineDaySchedule(
                  text: srcSched.text,
                  status: 'active',
                  videoId: srcSched.videoId ?? src.videoId,
                  note: srcSched.note,
                );
              }
              routines[idx] = routines[idx].copyWith(schedule: newSched);
            }
          }
          if (targetDate != null && targetDate.isNotEmpty) {
            datedTodos.add(DatedTodoItem(
              id: 'dated_${DateTime.now().microsecondsSinceEpoch}_${src.id}',
              title: '${src.icon} ${src.category}',
              startDate: targetDate,
              endDate: targetDate,
              sectionId: src.sectionId,
              note: srcSched.text != src.category ? srcSched.text : src.note,
              createdAt: todayStr,
              notifyEnabled: src.notifyEnabled,
              notifyTime: src.notifyTime,
            ));
          }
          applied++;
        }
      } else if (type == 'add_section') {
        final name = (p['name'] ?? '').toString().trim();
        if (name.isEmpty) continue;
        sections.add(PlannerSection(
          id: 'sec_${DateTime.now().microsecondsSinceEpoch}',
          name: name,
          notifyEnabled: p['notifyEnabled'] == true,
          notifyTime: p['notifyTime']?.toString(),
        ));
        applied++;
      } else if (type == 'delete_section' && sections.length > 1) {
        final id = p['id']?.toString();
        final name = (p['name'] ?? '').toString().toLowerCase();
        final targetIdx = sections.indexWhere((s) =>
            (id != null && s.id == id) ||
            (name.isNotEmpty && s.name.toLowerCase().contains(name)));
        if (targetIdx >= 0) {
          final removedId = sections[targetIdx].id;
          sections.removeAt(targetIdx);
          final fallback = sections.first;
          routines = routines
              .map((r) => r.sectionId == removedId
                  ? r.copyWith(sectionId: fallback.id, sectionName: fallback.name)
                  : r)
              .toList();
          applied++;
        }
      } else if (type == 'set_category_timer') {
        final sec = resolveSection((p['sectionId'] ?? p['sectionName'])?.toString());
        final sIdx = sections.indexWhere((s) => s.id == sec.id);
        if (sIdx >= 0) {
          final enabled = p['enabled'] == true;
          sections[sIdx] = sections[sIdx].copyWith(
            notifyEnabled: enabled,
            notifyTime: enabled ? (p['notifyTime']?.toString() ?? '08:00') : null,
            clearNotifyTime: !enabled,
          );
          applied++;
        }
      } else if (type == 'set_water') {
        final glasses = int.tryParse((p['glasses'] ?? 0).toString()) ?? 0;
        final d = (p['date'] ?? selectedDate).toString();
        logs['${d}_water'] = glasses.clamp(0, 8);
        applied++;
      } else if (type == 'reschedule_task') {
        final id = p['id']?.toString();
        final match = (p['matchTitle'] ?? '').toString().toLowerCase().trim();
        final targetDate = (p['targetDate'] ?? p['newStartDate'] ?? '').toString().trim();
        final newTime = p['newNotifyTime']?.toString();
        if (targetDate.isNotEmpty) {
          final dIdx = datedTodos.indexWhere((d) =>
              (id != null && d.id == id) ||
              (match.isNotEmpty && d.title.toLowerCase().contains(match)));
          if (dIdx >= 0) {
            final cur = datedTodos[dIdx];
            datedTodos[dIdx] = cur.copyWith(
              startDate: targetDate,
              endDate: (p['newEndDate'] ?? targetDate).toString(),
              notifyEnabled: newTime != null ? true : cur.notifyEnabled,
              notifyTime: newTime ?? cur.notifyTime,
            );
            applied++;
          } else {
            final rIdx = routines.indexWhere((r) =>
                (id != null && r.id == id) ||
                (match.isNotEmpty && r.category.toLowerCase().contains(match)));
            if (rIdx >= 0) {
              final r = routines[rIdx];
              datedTodos.add(DatedTodoItem(
                id: 'dated_${DateTime.now().microsecondsSinceEpoch}_${r.id}',
                title: '${r.icon} ${r.category}',
                startDate: targetDate,
                endDate: targetDate,
                sectionId: r.sectionId,
                note: r.note ?? 'Rescheduled from $selectedDate',
                createdAt: todayStr,
                notifyEnabled: newTime != null ? true : r.notifyEnabled,
                notifyTime: newTime ?? r.notifyTime,
              ));
              logs['${selectedDate}_routine_${r.id}'] = true;
              applied++;
            }
          }
        }
      } else if (type == 'schedule_followup') {
        final timeStr = (p['followup_time'] ?? '21:30').toString().trim();
        final dateStr = (p['followup_date'] ?? todayStr).toString().trim();
        final reason = (p['reason'] ?? 'Night check-in').toString().trim();
        final tm = RegExp(r'^(\d{1,2}):(\d{2})\s*(am|pm)?$', caseSensitive: false).firstMatch(timeStr);
        var h = tm != null ? (int.tryParse(tm.group(1)!) ?? 21) : 21;
        final m = tm != null ? (int.tryParse(tm.group(2)!) ?? 30) : 30;
        final ampm = tm?.group(3)?.toLowerCase();
        if (ampm == 'pm' && h < 12) h += 12;
        if (ampm == 'am' && h == 12) h = 0;
        final now = DateTime.now();
        final base = DateTime.tryParse(dateStr) ?? now;
        var scheduled = DateTime(base.year, base.month, base.day, h.clamp(0, 23), m.clamp(0, 59));
        if (scheduled.isBefore(now.subtract(const Duration(minutes: 1))) && p['followup_date'] == null) {
          scheduled = scheduled.add(const Duration(days: 1));
        }
        await _db.updateAssistantState({
          'followup_at': scheduled.toIso8601String(),
          'followup_reason': reason,
        });
        await NotificationService.instance.syncScheduledReminders();
        await NotificationService.instance.scheduleInAppFollowupCheck();
        applied++;
      }
    }

    if (applied > 0) {
      await savePlannerSections(sections);
      await savePlannerRoutines(routines);
      await savePlannerDatedTodos(datedTodos);
      await savePlannerLogs(logs);
    }
    return applied;
  }

  // ---------------- BANK ACCOUNTS & WHOLE BALANCE CRUD ----------------
  Future<List<BankAccountModel>> getBankAccounts() => _db.getBankAccounts();

  Future<double> getTotalBankBalance() async {
    final accounts = await _db.getBankAccounts();
    return accounts.fold<double>(0.0, (sum, a) => sum + a.balance);
  }

  Future<BankAccountModel> upsertBankAccount({
    String? id,
    required String name,
    double? balance,
    String? accountType,
    String? last4,
  }) async {
    final res = await _db.upsertBankAccount(
      id: id,
      name: name,
      balance: balance,
      accountType: accountType,
      last4: last4,
    );
    syncTick.value++;
    return res;
  }

  Future<void> deleteBankAccount(String idOrName) async {
    await _db.deleteBankAccount(idOrName);
    syncTick.value++;
  }

  Future<Map<String, double?>> _applyBalanceEffect(Map<String, dynamic> txn) async {
    if ((txn['status'] ?? 'confirmed') != 'confirmed') {
      final total = await getTotalBankBalance();
      return {
        'account_balance_after': (txn['account_balance_after'] as num?)?.toDouble(),
        'total_balance_after': total,
      };
    }

    final amount = (txn['amount'] as num?)?.toDouble() ?? 0.0;
    final type = (txn['type'] ?? 'expense').toString().toLowerCase();
    final explicitBal = (txn['account_balance_after'] as num?)?.toDouble();

    if (txn['is_inter_bank_transfer'] == true || type == 'transfer') {
      final fromAcc = (txn['from_account'] ?? txn['account_name'] ?? '').toString().trim();
      final toAcc = (txn['to_account'] ?? '').toString().trim();
      double? accBal = explicitBal;

      if (fromAcc.isNotEmpty) {
        final src = await _db.ensureBankAccount(fromAcc);
        final newBal = explicitBal ?? double.parse((src.balance - amount).toStringAsFixed(2));
        await _db.upsertBankAccount(id: src.id, name: src.name, balance: newBal);
        accBal = newBal;
      }
      if (toAcc.isNotEmpty && toAcc.toLowerCase() != 'own account') {
        final dest = await _db.ensureBankAccount(toAcc);
        final destBal = double.parse((dest.balance + amount).toStringAsFixed(2));
        await _db.upsertBankAccount(id: dest.id, name: dest.name, balance: destBal);
      }
      final total = await getTotalBankBalance();
      return {'account_balance_after': accBal, 'total_balance_after': total};
    }

    final bankName = (txn['account_name'] ?? '').toString().trim();
    if (bankName.isEmpty) {
      final total = await getTotalBankBalance();
      return {'account_balance_after': explicitBal, 'total_balance_after': total};
    }

    final acc = await _db.ensureBankAccount(bankName);
    final newBal = explicitBal ??
        double.parse((acc.balance + (type == 'income' ? amount : -amount)).toStringAsFixed(2));
    await _db.upsertBankAccount(id: acc.id, name: acc.name, balance: newBal);
    final total = await getTotalBankBalance();
    return {'account_balance_after': newBal, 'total_balance_after': total};
  }

  // ---------------- CATEGORIES CRUD (INITIALLY EMPTY) ----------------
  Future<List<String>> getCategories() async {
    await _reconcileRecurringLifecycle();
    return _db.getCategories();
  }
  Future<List<String>> addCategory(String name) => _db.addCategory(name);
  Future<List<String>> renameCategory(String oldName, String newName) =>
      _db.renameCategory(oldName, newName);
  Future<List<String>> deleteCategory(String name) => _db.deleteCategory(name);

  // ---------------- LOCAL-FIRST MONEY TRACKER DASHBOARD ----------------
  Future<DashboardModel> getDashboard() async {
    final now = DateTime.now();
    final currentMonth = DateFormat('yyyy-MM').format(now);
    final rawTxns = await _db.getTransactionsRaw();
    final allTxns = rawTxns.map((e) => TransactionModel.fromJson(e)).toList()
      ..sort((a, b) => '${b.date} ${b.time ?? ''}'.compareTo('${a.date} ${a.time ?? ''}'));

    double totalIncome = 0.0;
    double totalExpenses = 0.0;
    final categorySpending = <String, double>{};
    final dailyTrend = <String, double>{};

    for (final t in allTxns) {
      if (t.status == 'rejected') continue;
      final inCurrentMonth = t.date.startsWith(currentMonth);
      if (inCurrentMonth && t.status == 'confirmed') {
        if (t.isTransfer) continue;
        if (t.type == 'income') {
          totalIncome += t.amount;
        } else {
          totalExpenses += t.amount;
          if (t.splits.isNotEmpty) {
            for (final sp in t.splits) {
              final spCat = sp.category.trim().isEmpty ? 'Uncategorized' : sp.category.trim();
              categorySpending[spCat] = (categorySpending[spCat] ?? 0.0) + sp.amount;
            }
          } else {
            final catLabel = t.category.isEmpty ? 'Uncategorized' : t.category;
            categorySpending[catLabel] = (categorySpending[catLabel] ?? 0.0) + t.amount;
          }
          final dayLabel = t.date.length >= 10 ? t.date.substring(5, 10) : t.date;
          dailyTrend[dayLabel] = (dailyTrend[dayLabel] ?? 0.0) + t.amount;
        }
      }
    }

    final sortedDays = dailyTrend.keys.toList()..sort();
    final spendingChart = sortedDays
        .map((d) => {'date': d, 'amount': dailyTrend[d] ?? 0.0})
        .toList();

    final pendingList = allTxns.where((t) => t.status == 'pending_clarification').toList();
    final returnsSplit = await getPendingReturnsSplit();
    final pendingToReceive = returnsSplit['to_receive'] ?? <TransactionModel>[];
    final pendingToReturn = returnsSplit['to_return'] ?? <TransactionModel>[];

    final budgets = await getBudgets();
    final recurring = await getRecurringPayments();
    final bankAccounts = await _db.getBankAccounts();
    final totalBankBalance = bankAccounts.fold<double>(0.0, (s, a) => s + a.balance);
    final categories = await _db.getCategories();

    return DashboardModel(
      currentMonth: currentMonth,
      currency: 'INR',
      totalIncome: totalIncome,
      totalExpenses: totalExpenses,
      remainingBalance: totalIncome - totalExpenses,
      totalBankBalance: totalBankBalance,
      bankAccounts: bankAccounts,
      categories: categories,
      pendingReturnsToReceive: pendingToReceive,
      pendingReturnsToReturn: pendingToReturn,
      categorySpending: categorySpending,
      spendingChart: spendingChart,
      recentTransactions: allTxns.where((t) => t.status != 'rejected').take(8).toList(),
      pendingClarifications: pendingList,
      pendingCount: pendingList.length,
      budgets: budgets,
      upcomingCommitments: recurring.where((r) => r.isActive).take(5).toList(),
    );
  }

  // ---------------- LOCAL-FIRST TRANSACTIONS ----------------
  Future<List<TransactionModel>> getTransactions({
    String? category,
    String? bankAccount,
    String? toWhom,
    String? fromWhom,
    String? type,
    String? status,
    String? returnDirection,
    String? query,
    int limit = 100,
    int offset = 0,
  }) async {
    final raw = await _db.getTransactionsRaw();
    var list = raw.map((e) => TransactionModel.fromJson(e)).toList();

    if (category != null && category.isNotEmpty) {
      final catLower = category.toLowerCase();
      list = list.where((t) => t.allCategories.any((c) => c.toLowerCase() == catLower)).toList();
    }
    if (bankAccount != null && bankAccount.trim().isNotEmpty) {
      final b = bankAccount.trim().toLowerCase();
      list = list.where((t) =>
          (t.accountName ?? '').toLowerCase() == b ||
          (t.fromAccount ?? '').toLowerCase() == b ||
          (t.toAccount ?? '').toLowerCase() == b).toList();
    }
    if (toWhom != null && toWhom.trim().isNotEmpty) {
      final tw = toWhom.trim().toLowerCase();
      list = list.where((t) =>
          (!t.isIncome && t.merchant.toLowerCase().contains(tw)) ||
          (t.toAccount ?? '').toLowerCase().contains(tw)).toList();
    }
    if (fromWhom != null && fromWhom.trim().isNotEmpty) {
      final fw = fromWhom.trim().toLowerCase();
      list = list.where((t) =>
          (t.isIncome && t.merchant.toLowerCase().contains(fw)) ||
          (t.fromAccount ?? '').toLowerCase().contains(fw)).toList();
    }
    if (type != null && type.isNotEmpty) {
      list = list.where((t) => t.type.toLowerCase() == type.toLowerCase()).toList();
    }
    if (status != null && status.isNotEmpty) {
      list = list.where((t) => t.status.toLowerCase() == status.toLowerCase()).toList();
    }
    if (returnDirection != null && returnDirection.isNotEmpty) {
      list = list.where((t) => t.returnDirection == returnDirection && t.isReturnPending).toList();
    }
    if (query != null && query.isNotEmpty) {
      final q = query.toLowerCase();
      list = list.where((t) =>
          t.merchant.toLowerCase().contains(q) ||
          t.categoryDisplay.toLowerCase().contains(q) ||
          (t.accountName ?? '').toLowerCase().contains(q) ||
          (t.reason ?? '').toLowerCase().contains(q) ||
          (t.description ?? '').toLowerCase().contains(q)).toList();
    }

    list.sort((a, b) => '${b.date} ${b.time ?? ''}'.compareTo('${a.date} ${a.time ?? ''}'));
    return list.skip(offset).take(limit).toList();
  }

  static const _exportChannel = MethodChannel('com.example.money_assistant/export');

  Future<String> exportTransactionsToExcelCsv(List<TransactionModel> txns) async {
    String esc(Object? v) {
      final s = (v ?? '').toString().replaceAll('"', '""');
      return '"$s"';
    }

    final headers = [
      'ID',
      'Date',
      'Time',
      'Type',
      'Amount',
      'Currency',
      'Counterparty',
      'To Whom',
      'From Whom',
      'Bank Account',
      'From Bank',
      'To Bank',
      'Categories',
      'Reason',
      'Payment Method',
      'Status',
      'Return Direction',
      'Return Status',
      'Returned Amount',
      'Remaining Return Amount',
      'Account Balance After',
      'Total Balance After',
      'Source',
      'Transaction Ref ID',
    ];

    final buf = StringBuffer('\uFEFF'); // UTF-8 BOM for Microsoft Excel
    buf.writeln(headers.map(esc).join(','));

    for (final t in txns) {
      final toWhom = t.isTransfer
          ? (t.toAccount ?? '')
          : (!t.isIncome ? t.merchant : '');
      final fromWhom = t.isTransfer
          ? (t.fromAccount ?? '')
          : (t.isIncome ? t.merchant : '');
      final row = [
        t.id,
        t.date,
        t.time ?? '',
        t.type,
        t.amount.toStringAsFixed(2),
        t.currency,
        t.merchant,
        toWhom,
        fromWhom,
        t.accountName ?? '',
        t.fromAccount ?? '',
        t.toAccount ?? '',
        t.allCategories.join(', '),
        t.reason ?? '',
        t.paymentMethod,
        t.status,
        t.returnDirection,
        t.returnStatus,
        t.returnedAmount.toStringAsFixed(2),
        t.remainingReturnAmount.toStringAsFixed(2),
        t.accountBalanceAfter?.toStringAsFixed(2) ?? '',
        t.totalBalanceAfter?.toStringAsFixed(2) ?? '',
        t.source,
        t.transactionRefId ?? '',
      ];
      buf.writeln(row.map(esc).join(','));
    }

    final ts = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
    final fileName = 'transactions_$ts.csv';

    if (!kIsWeb && Platform.isAndroid) {
      final saved = await _exportChannel.invokeMethod<String>('saveToDownloads', {
        'fileName': fileName,
        'content': buf.toString(),
        'mimeType': 'text/csv',
      });
      return saved ?? 'Downloads/$fileName';
    }

    final dir = Directory.systemTemp;
    final out = File('${dir.path}/$fileName');
    await out.writeAsString(buf.toString());
    return out.path;
  }

  Future<TransactionModel> addTransaction(Map<String, dynamic> data) async {
    final raw = await _db.getTransactionsRaw();
    final isTransfer = data['is_inter_bank_transfer'] == true || data['type'] == 'transfer';
    final List<String> cats = [];
    if (data['categories'] is List) {
      for (final c in (data['categories'] as List)) {
        final s = c.toString().trim();
        if (s.isNotEmpty && !cats.any((x) => x.toLowerCase() == s.toLowerCase())) {
          cats.add(s);
        }
      }
    }
    final cleanCat = (data['category'] ?? '').toString().trim();
    if (cleanCat.isNotEmpty && !cats.any((x) => x.toLowerCase() == cleanCat.toLowerCase())) {
      cats.insert(0, cleanCat);
    }
    if (!isTransfer) {
      for (final c in cats) {
        if (c.toLowerCase() != 'inter-bank transfer') {
          await _db.addCategory(c);
        }
      }
    }

    final primaryCat = isTransfer ? 'Inter-Bank Transfer' : (cats.isNotEmpty ? cats.first : cleanCat);
    final retDir = (data['return_direction'] ?? 'none').toString();
    final retStatus = (retDir == 'to_receive' || retDir == 'to_return') ? 'pending' : 'none';

    String? resolvedBank = (data['account_name'] ?? data['from_account'])?.toString().trim();
    if ((resolvedBank == null || resolvedBank.isEmpty) && !isTransfer) {
      final existingBanks = await _db.getBankAccounts();
      if (existingBanks.length == 1) {
        resolvedBank = existingBanks.first.name;
      }
    }

    final newItem = <String, dynamic>{
      'id': data['id'] ?? 'txn_${DateTime.now().microsecondsSinceEpoch}',
      'date': data['date'] ?? DateFormat('yyyy-MM-dd').format(DateTime.now()),
      'time': data['time'] ?? DateFormat('HH:mm:ss').format(DateTime.now()),
      'amount': (data['amount'] as num?)?.toDouble() ?? 0.0,
      'currency': data['currency'] ?? 'INR',
      'merchant': data['merchant'] ?? (isTransfer ? 'Inter-Bank Transfer' : 'Transaction'),
      'type': isTransfer ? 'transfer' : (data['type'] ?? 'expense'),
      'category': primaryCat,
      'categories': isTransfer ? const ['Inter-Bank Transfer'] : cats,
      'payment_method': data['payment_method'] ?? 'UPI',
      'account_name': (resolvedBank != null && resolvedBank.isNotEmpty) ? resolvedBank : null,
      'account_balance_after': (data['account_balance_after'] as num?)?.toDouble(),
      'reason': data['reason'],
      'description': data['description'],
      'transaction_ref_id': data['transaction_ref_id'],
      'source': data['source'] ?? 'manual',
      'source_message_id': data['source_message_id'],
      'confidence_score': data['confidence_score'] ?? 1.0,
      'status': data['status'] ?? 'confirmed',
      'clarification_question': data['clarification_question'],
      'suggested_categories': data['suggested_categories'] ?? const [],
      'is_inter_bank_transfer': isTransfer,
      'from_account': data['from_account'],
      'to_account': data['to_account'],
      'return_direction': retDir,
      'return_status': data['return_status'] ?? retStatus,
      'returned_amount': (data['returned_amount'] as num?)?.toDouble() ?? 0.0,
      'return_counterparty': data['return_counterparty'] ?? data['merchant'],
      'repayment_for_txn_id': data['repayment_for_txn_id'],
      'linked_return_txn_ids': data['linked_return_txn_ids'] ?? const [],
      'splits': data['splits'] ?? const [],
    };
    if (newItem['splits'] is List) {
      for (final sp in (newItem['splits'] as List)) {
        if (sp is Map && sp['category'] != null && sp['category'].toString().trim().isNotEmpty) {
          await _db.addCategory(sp['category'].toString().trim());
        }
      }
    }

    final bals = await _applyBalanceEffect(newItem);
    newItem['account_balance_after'] = bals['account_balance_after'];
    newItem['total_balance_after'] = bals['total_balance_after'];

    raw.insert(0, newItem);
    await _db.saveTransactionsRaw(raw);

    if (data['repayment_for_txn_id'] != null) {
      final settledAmt = (data['settled_amount'] as num?)?.toDouble() ?? (newItem['amount'] as double);
      await settleReturnTransaction(
        data['repayment_for_txn_id'].toString(),
        settledAmt,
        repaymentTxnId: newItem['id'].toString(),
        createSettlementTransaction: false,
      );
    }

    syncTick.value++;
    return TransactionModel.fromJson(newItem);
  }

  Future<TransactionModel> updateTransaction(String id, Map<String, dynamic> data) async {
    final raw = await _db.getTransactionsRaw();
    final idx = raw.indexWhere((t) => t['id'] == id);
    if (idx == -1) throw Exception('Transaction not found');

    if (data['category'] != null && data['category'].toString().trim().isNotEmpty) {
      await _db.addCategory(data['category'].toString().trim());
    }
    if (data['splits'] is List) {
      for (final sp in (data['splits'] as List)) {
        if (sp is Map && sp['category'] != null && sp['category'].toString().trim().isNotEmpty) {
          await _db.addCategory(sp['category'].toString().trim());
        }
      }
    }
    if (data['account_name'] != null && data['account_name'].toString().trim().isNotEmpty) {
      await _db.ensureBankAccount(data['account_name'].toString().trim());
    }

    final oldTxn = Map<String, dynamic>.from(raw[idx]);
    final wasConfirmed = (oldTxn['status'] ?? 'confirmed') == 'confirmed';
    final balanceRelevantChanged = data.containsKey('amount') ||
        data.containsKey('type') ||
        data.containsKey('status') ||
        data.containsKey('account_name') ||
        data.containsKey('from_account') ||
        data.containsKey('to_account') ||
        data.containsKey('is_inter_bank_transfer');
    final explicitNewBalance = data['account_balance_after'] != null;

    if (wasConfirmed && balanceRelevantChanged && !explicitNewBalance) {
      final rev = Map<String, dynamic>.from(oldTxn)..['account_balance_after'] = null;
      final oldType = (oldTxn['type'] ?? 'expense').toString().toLowerCase();
      if (oldTxn['is_inter_bank_transfer'] == true || oldType == 'transfer') {
        rev['from_account'] = oldTxn['to_account'];
        rev['to_account'] = oldTxn['from_account'] ?? oldTxn['account_name'];
        rev['account_name'] = oldTxn['to_account'];
      } else {
        rev['type'] = oldType == 'income' ? 'expense' : 'income';
      }
      await _applyBalanceEffect(rev);
    }

    raw[idx].addAll(data);
    final isNowConfirmed = (raw[idx]['status'] ?? 'confirmed') == 'confirmed';

    if (isNowConfirmed && (balanceRelevantChanged || !wasConfirmed) && !explicitNewBalance) {
      final updatedForBal = Map<String, dynamic>.from(raw[idx])..['account_balance_after'] = null;
      final bals = await _applyBalanceEffect(updatedForBal);
      raw[idx]['account_balance_after'] = bals['account_balance_after'];
      raw[idx]['total_balance_after'] = bals['total_balance_after'];
    } else if (!isNowConfirmed && wasConfirmed && !explicitNewBalance) {
      raw[idx]['account_balance_after'] = null;
      raw[idx]['total_balance_after'] = await getTotalBankBalance();
    }

    if (data['return_direction'] == 'to_receive' || data['return_direction'] == 'to_return') {
      if ((raw[idx]['return_status'] ?? 'none') == 'none') {
        raw[idx]['return_status'] = 'pending';
      }
      raw[idx]['return_counterparty'] ??= raw[idx]['merchant'];
    } else if (data['return_direction'] == 'none') {
      raw[idx]['return_status'] = 'none';
      raw[idx]['returned_amount'] = 0.0;
    }

    if (data['account_balance_after'] != null && raw[idx]['account_name'] != null) {
      await _db.upsertBankAccount(
        name: raw[idx]['account_name'].toString(),
        balance: (data['account_balance_after'] as num).toDouble(),
      );
      raw[idx]['total_balance_after'] = await getTotalBankBalance();
    }

    await _db.saveTransactionsRaw(raw);
    syncTick.value++;
    return TransactionModel.fromJson(raw[idx]);
  }

  Future<void> deleteTransaction(String id) async {
    final raw = await _db.getTransactionsRaw();
    final idx = raw.indexWhere((t) => t['id'] == id);
    if (idx != -1) {
      final oldTxn = Map<String, dynamic>.from(raw[idx]);
      if ((oldTxn['status'] ?? 'confirmed') == 'confirmed') {
        final rev = Map<String, dynamic>.from(oldTxn)..['account_balance_after'] = null;
        final oldType = (oldTxn['type'] ?? 'expense').toString().toLowerCase();
        if (oldTxn['is_inter_bank_transfer'] == true || oldType == 'transfer') {
          rev['from_account'] = oldTxn['to_account'];
          rev['to_account'] = oldTxn['from_account'] ?? oldTxn['account_name'];
          rev['account_name'] = oldTxn['to_account'];
        } else {
          rev['type'] = oldType == 'income' ? 'expense' : 'income';
        }
        await _applyBalanceEffect(rev);
      }
      raw.removeAt(idx);
      await _db.saveTransactionsRaw(raw);
    }
    syncTick.value++;
  }

  Future<TransactionModel> clarifyTransaction({
    required String transactionId,
    required String selectedCategory,
    List<String>? selectedCategories,
    String? customMerchant,
    String? txnType,
    String? accountName,
    double? accountBalanceAfter,
    String? reason,
    String? returnDirection,
    String? confirmReturnForTxnId,
    double? settledAmount,
    String action = 'confirm',
  }) async {
    if (action == 'reject') {
      return updateTransaction(transactionId, {'status': 'rejected'});
    }

    final raw = await _db.getTransactionsRaw();
    final idx = raw.indexWhere((t) => t['id'] == transactionId);
    if (idx == -1) throw Exception('Transaction not found');

    final item = Map<String, dynamic>.from(raw[idx]);
    final List<String> cats = [];
    if (selectedCategories != null) {
      for (final c in selectedCategories) {
        final s = c.trim();
        if (s.isNotEmpty && !cats.any((x) => x.toLowerCase() == s.toLowerCase())) {
          cats.add(s);
        }
      }
    }
    if (selectedCategory.trim().isNotEmpty &&
        !cats.any((x) => x.toLowerCase() == selectedCategory.trim().toLowerCase())) {
      cats.insert(0, selectedCategory.trim());
    }
    if (cats.isNotEmpty) {
      item['category'] = cats.first;
      item['categories'] = cats;
      for (final c in cats) {
        await _db.addCategory(c);
      }
    }
    if (customMerchant != null && customMerchant.trim().isNotEmpty) {
      item['merchant'] = customMerchant.trim();
    }
    if (txnType != null && txnType.isNotEmpty) {
      item['type'] = txnType;
    }
    if (accountName != null && accountName.trim().isNotEmpty) {
      item['account_name'] = accountName.trim();
    }
    if (accountBalanceAfter != null) {
      item['account_balance_after'] = accountBalanceAfter;
    }
    if (reason != null) {
      item['reason'] = reason.trim();
    }
    if (returnDirection != null) {
      item['return_direction'] = returnDirection;
      item['return_status'] = returnDirection == 'none' ? 'none' : 'pending';
      item['return_counterparty'] = item['merchant'];
    }
    item['status'] = 'confirmed';
    item['confidence_score'] = 1.0;
    item['clarification_question'] = null;
    item['suggested_return_match'] = null;

    final bals = await _applyBalanceEffect(item);
    item['account_balance_after'] = bals['account_balance_after'];
    item['total_balance_after'] = bals['total_balance_after'];
    raw[idx] = item;
    await _db.saveTransactionsRaw(raw);

    if (confirmReturnForTxnId != null && confirmReturnForTxnId.isNotEmpty) {
      final amt = settledAmount ?? ((item['amount'] as num?)?.toDouble() ?? 0.0);
      await settleReturnTransaction(
        confirmReturnForTxnId,
        amt,
        repaymentTxnId: transactionId,
        createSettlementTransaction: false,
      );
    }

    syncTick.value++;
    return TransactionModel.fromJson(item);
  }

  // ---------------- RETURNS & SETTLEMENTS ----------------
  Future<Map<String, List<TransactionModel>>> getPendingReturnsSplit() async {
    final raw = await _db.getTransactionsRaw();
    final all = raw.map((e) => TransactionModel.fromJson(e)).toList();
    final toReceive = <TransactionModel>[];
    final toReturn = <TransactionModel>[];

    for (final t in all) {
      if (t.status == 'rejected') continue;
      if (t.splits.isNotEmpty) {
        for (var i = 0; i < t.splits.length; i++) {
          final sp = t.splits[i];
          if (!sp.isReturnPending) continue;
          final virtual = TransactionModel(
            id: '${t.id}::split::$i',
            date: t.date,
            time: t.time,
            amount: sp.amount,
            currency: t.currency,
            merchant: sp.person,
            type: t.type,
            category: sp.category.isNotEmpty ? sp.category : t.category,
            categories: sp.category.isNotEmpty ? [sp.category] : t.allCategories,
            paymentMethod: t.paymentMethod,
            accountName: t.accountName,
            reason: sp.reason ?? t.reason,
            status: t.status,
            returnDirection: sp.returnDirection,
            returnStatus: sp.returnStatus,
            returnedAmount: sp.returnedAmount,
            returnCounterparty: sp.person,
          );
          if (sp.returnDirection == 'to_receive') {
            toReceive.add(virtual);
          } else if (sp.returnDirection == 'to_return') {
            toReturn.add(virtual);
          }
        }
      }
      if (t.isReturnPending) {
        if (t.returnDirection == 'to_receive') {
          toReceive.add(t);
        } else if (t.returnDirection == 'to_return') {
          toReturn.add(t);
        }
      }
    }
    return {'to_receive': toReceive, 'to_return': toReturn};
  }

  Future<TransactionModel> markTransactionReturn(
    String txnId,
    String direction, {
    String? counterparty,
  }) async {
    final updates = <String, dynamic>{'return_direction': direction};
    if (counterparty != null && counterparty.trim().isNotEmpty) {
      updates['return_counterparty'] = counterparty.trim();
    }
    return updateTransaction(txnId, updates);
  }

  Future<void> settleReturnTransaction(
    String targetTxnId,
    double settledAmount, {
    String? repaymentTxnId,
    bool createSettlementTransaction = true,
    String? accountName,
    String? reason,
    String? date,
  }) async {
    final splitParts = targetTxnId.split('::split::');
    final baseTxnId = splitParts.first;
    final splitIdx = splitParts.length == 2 ? int.tryParse(splitParts[1]) : null;

    final raw = await _db.getTransactionsRaw();
    final idx = raw.indexWhere((t) => t['id'] == baseTxnId);
    if (idx == -1) return;

    final target = Map<String, dynamic>.from(raw[idx]);
    String? createdRepayId = repaymentTxnId;

    String targetDir = (target['return_direction'] ?? 'none').toString();
    String targetMerchant = (target['return_counterparty'] ?? target['merchant'] ?? 'Return').toString();
    String targetCategory = (target['category'] ?? '').toString();
    if (splitIdx != null && target['splits'] is List && splitIdx < (target['splits'] as List).length) {
      final sp = Map<String, dynamic>.from((target['splits'] as List)[splitIdx] as Map);
      targetDir = (sp['return_direction'] ?? 'none').toString();
      targetMerchant = (sp['person'] ?? targetMerchant).toString();
      targetCategory = (sp['category'] ?? targetCategory).toString();
    }

    if (createSettlementTransaction) {
      final repayType = (targetDir == 'to_receive') ? 'income' : 'expense';
      final created = await addTransaction({
        'amount': settledAmount,
        'merchant': targetMerchant,
        'type': repayType,
        'category': targetCategory,
        'reason': reason ?? 'Return for ${target['reason'] ?? targetMerchant}',
        'account_name': accountName ?? target['account_name'],
        'date': date,
        'source': 'manual',
      });
      createdRepayId = created.id;
    }

    final refreshed = await _db.getTransactionsRaw();
    final tIdx = refreshed.indexWhere((t) => t['id'] == baseTxnId);
    if (tIdx >= 0) {
      final t = Map<String, dynamic>.from(refreshed[tIdx]);
      if (splitIdx != null && t['splits'] is List && splitIdx < (t['splits'] as List).length) {
        final splits = List<dynamic>.from(t['splits'] as List);
        final sp = Map<String, dynamic>.from(splits[splitIdx] as Map);
        final spTotal = (sp['amount'] as num?)?.toDouble() ?? 0.0;
        final spPrev = (sp['returned_amount'] as num?)?.toDouble() ?? 0.0;
        final spNew = (spPrev + settledAmount).clamp(0.0, spTotal);
        sp['returned_amount'] = spNew;
        sp['return_status'] = (spNew >= spTotal - 0.01) ? 'settled' : 'partial';
        splits[splitIdx] = sp;
        t['splits'] = splits;
      } else {
        final total = (t['amount'] as num?)?.toDouble() ?? 0.0;
        final prevRet = (t['returned_amount'] as num?)?.toDouble() ?? 0.0;
        final newRet = (prevRet + settledAmount).clamp(0.0, total);
        t['returned_amount'] = newRet;
        t['return_status'] = (newRet >= total - 0.01) ? 'settled' : 'partial';
      }
      final linked = List<String>.from((t['linked_return_txn_ids'] as List<dynamic>? ?? []).map((e) => e.toString()));
      if (createdRepayId != null && !linked.contains(createdRepayId)) {
        linked.add(createdRepayId);
      }
      t['linked_return_txn_ids'] = linked;
      refreshed[tIdx] = t;

      if (createdRepayId != null) {
        final rIdx = refreshed.indexWhere((x) => x['id'] == createdRepayId);
        if (rIdx >= 0) {
          refreshed[rIdx]['repayment_for_txn_id'] = targetTxnId;
        }
      }
      await _db.saveTransactionsRaw(refreshed);
    }
  }

  Future<Map<String, dynamic>> analyzeReturnMatch({
    required double amount,
    required String type,
    required String merchant,
    required String category,
    String? reason,
  }) async {
    final split = await getPendingReturnsSplit();
    final relevantDir = type.toLowerCase() == 'income' ? 'to_receive' : 'to_return';
    final candidates = split[relevantDir] ?? [];
    if (candidates.isEmpty || type.toLowerCase() == 'transfer') {
      return {'is_return_match': false, 'match_type': 'none'};
    }

    final settings = await _db.getSettings();
    final groqKey = (settings['groq_api_key'] ?? '').toString().trim();
    final allRaw = await _db.getTransactionsRaw();

    try {
      final res = await _client.post(ApiConfig.transactionsAnalyzeReturn, {
        'amount': amount,
        'type': type,
        'merchant': merchant,
        'category': category,
        'reason': reason,
        'pending_returns': allRaw,
        'groq_api_key': groqKey.isEmpty ? null : groqKey,
      });
      return Map<String, dynamic>.from(res);
    } catch (_) {
      // Offline deterministic fallback
      final catLower = category.trim().toLowerCase();
      final mLower = merchant.trim().toLowerCase();
      TransactionModel? best;
      double bestScore = -1.0;

      for (final c in candidates) {
        double score = 0.0;
        if (catLower.isNotEmpty && c.category.toLowerCase() == catLower) score += 0.45;
        final cp = (c.returnCounterparty ?? c.merchant).toLowerCase();
        if (cp.isNotEmpty && (cp.contains(mLower) || mLower.contains(cp))) score += 0.45;
        if ((c.remainingReturnAmount - amount).abs() < 0.01) {
          score += 0.3;
        } else if (amount > 0 && amount < c.remainingReturnAmount) {
          score += 0.15;
        }
        if (score > bestScore) {
          bestScore = score;
          best = c;
        }
      }

      if (best == null || bestScore < 0.35) {
        return {'is_return_match': false, 'match_type': 'none'};
      }
      final matchedAmt = amount > best.remainingReturnAmount ? best.remainingReturnAmount : amount;
      final remAfter = (best.remainingReturnAmount - matchedAmt).clamp(0.0, double.infinity);
      final matchType = remAfter <= 0.01 ? 'full' : 'partial';
      final cpLabel = best.returnCounterparty ?? best.merchant;
      return {
        'is_return_match': true,
        'match_type': matchType,
        'matched_direction': relevantDir,
        'matched_txn_id': best.id,
        'matched_amount': matchedAmt,
        'remaining_after': remAfter,
        'counterparty': cpLabel,
        'confirmation_question': matchType == 'full'
            ? '₹${amount.toStringAsFixed(0)} matches your pending ₹${best.remainingReturnAmount.toStringAsFixed(0)} ($cpLabel, ${best.category}). Mark as fully returned?'
            : '₹${amount.toStringAsFixed(0)} looks like a partial return for ₹${best.remainingReturnAmount.toStringAsFixed(0)} ($cpLabel, ${best.category}). Apply ₹${matchedAmt.toStringAsFixed(0)}? (₹${remAfter.toStringAsFixed(0)} will remain)',
      };
    }
  }

  // ---------------- LOCAL-FIRST BUDGETS ----------------
  Future<List<BudgetModel>> getBudgets() async {
    final currentMonth = DateFormat('yyyy-MM').format(DateTime.now());
    final rawBudgets = await _db.getBudgetsRaw();
    final rawTxns = await _db.getTransactionsRaw();

    final spentByCat = <String, double>{};
    for (final t in rawTxns) {
      final date = (t['date'] ?? '').toString();
      final type = (t['type'] ?? 'expense').toString();
      final status = (t['status'] ?? 'confirmed').toString();
      if (date.startsWith(currentMonth) && type == 'expense' && status == 'confirmed') {
        final splits = t['splits'];
        if (splits is List && splits.isNotEmpty) {
          for (final sp in splits) {
            if (sp is Map) {
              final spCat = (sp['category'] ?? '').toString().trim().toLowerCase();
              final spAmt = (sp['amount'] as num?)?.toDouble() ?? 0.0;
              if (spCat.isNotEmpty && spAmt > 0) {
                spentByCat[spCat] = (spentByCat[spCat] ?? 0.0) + spAmt;
              }
            }
          }
          continue;
        }
        final amt = (t['amount'] as num?)?.toDouble() ?? 0.0;
        final catList = <String>{};
        if (t['categories'] is List) {
          for (final c in (t['categories'] as List)) {
            final s = c.toString().trim().toLowerCase();
            if (s.isNotEmpty) catList.add(s);
          }
        }
        final primary = (t['category'] ?? '').toString().trim().toLowerCase();
        if (primary.isNotEmpty) catList.add(primary);
        for (final c in catList) {
          spentByCat[c] = (spentByCat[c] ?? 0.0) + amt;
        }
      }
    }

    return rawBudgets.map((b) {
      final cat = (b['category'] ?? '').toString();
      final limit = (b['monthly_limit'] as num?)?.toDouble() ?? 1.0;
      final spent = spentByCat[cat.toLowerCase()] ?? 0.0;
      final threshold = (b['alert_threshold'] as num?)?.toDouble() ?? 0.8;
      return BudgetModel(
        id: b['id'] ?? '',
        category: cat,
        monthlyLimit: limit,
        spentAmount: spent,
        month: b['month'] ?? currentMonth,
        alertThreshold: threshold,
        utilizationPercentage: limit > 0 ? (spent / limit) * 100 : 0.0,
        isApproaching: limit > 0 && (spent / limit) >= threshold,
        isExceeded: spent > limit,
      );
    }).toList();
  }

  Future<void> saveBudget(String category, double limit, {double threshold = 0.8}) async {
    final cleanCat = category.trim();
    if (cleanCat.isNotEmpty) {
      await _db.addCategory(cleanCat);
    }
    final raw = await _db.getBudgetsRaw();
    final currentMonth = DateFormat('yyyy-MM').format(DateTime.now());
    final idx = raw.indexWhere((b) => (b['category'] ?? '').toString().toLowerCase() == cleanCat.toLowerCase());
    final entry = {
      'id': idx >= 0 ? raw[idx]['id'] : 'bdg_${DateTime.now().microsecondsSinceEpoch}',
      'category': cleanCat,
      'monthly_limit': limit,
      'month': currentMonth,
      'alert_threshold': threshold,
    };
    if (idx >= 0) {
      raw[idx] = entry;
    } else {
      raw.add(entry);
    }
    await _db.saveBudgetsRaw(raw);
  }

  Future<void> deleteBudget(String id) async {
    final raw = await _db.getBudgetsRaw();
    raw.removeWhere((b) => b['id'] == id);
    await _db.saveBudgetsRaw(raw);
  }

  // ---------------- LOCAL-FIRST RECURRING PAYMENTS ----------------
  Future<void> _reconcileRecurringLifecycle() async {
    final raw = await _db.getRecurringRaw();
    if (raw.isEmpty) return;

    final todayStr = DateFormat('yyyy-MM-dd').format(DateTime.now());
    final rawTxns = await _db.getTransactionsRaw();

    // 1. Collect months paid per category from confirmed transactions
    final paidMonthsByCat = <String, Set<String>>{};
    for (final t in rawTxns) {
      if ((t['status'] ?? 'confirmed') != 'confirmed') continue;
      final dateStr = (t['date'] ?? '').toString();
      if (dateStr.length < 7) continue;
      final monthKey = dateStr.substring(0, 7);
      final cats = <String>{};
      if (t['categories'] is List) {
        for (final c in (t['categories'] as List)) {
          final s = c.toString().trim().toLowerCase();
          if (s.isNotEmpty) cats.add(s);
        }
      }
      final primary = (t['category'] ?? '').toString().trim().toLowerCase();
      if (primary.isNotEmpty) cats.add(primary);
      for (final c in cats) {
        paidMonthsByCat.putIfAbsent(c, () => <String>{}).add(monthKey);
      }
    }

    bool changed = false;
    final remaining = <Map<String, dynamic>>[];
    final expiredCats = <String>[];

    for (final item in raw) {
      final endDate = (item['end_date'] ?? '').toString().trim();
      final cat = (item['category'] ?? '').toString().trim();
      if (endDate.isNotEmpty && todayStr.compareTo(endDate) > 0) {
        changed = true;
        if (cat.isNotEmpty) expiredCats.add(cat);
        continue;
      }

      final updated = Map<String, dynamic>.from(item);
      final existingPaid = ((updated['paid_months'] as List<dynamic>?) ?? [])
          .map((e) => e.toString())
          .toSet();
      final fromTxns = paidMonthsByCat[cat.toLowerCase()] ?? const <String>{};
      if (!existingPaid.containsAll(fromTxns)) {
        existingPaid.addAll(fromTxns);
        updated['paid_months'] = existingPaid.toList()..sort();
        changed = true;
      }
      remaining.add(updated);
    }

    if (changed) {
      await _db.saveRecurringRaw(remaining);
      final activeCatsLower = remaining
          .map((r) => (r['category'] ?? '').toString().trim().toLowerCase())
          .toSet();
      for (final ec in expiredCats) {
        if (!activeCatsLower.contains(ec.toLowerCase())) {
          await _db.deleteCategory(ec);
        }
      }
    }
  }

  Future<List<RecurringModel>> getRecurringPayments() async {
    await _reconcileRecurringLifecycle();
    final raw = await _db.getRecurringRaw();
    return raw.map((e) => RecurringModel.fromJson(e)).toList();
  }

  Future<void> saveRecurringPayment(Map<String, dynamic> data) async {
    final raw = await _db.getRecurringRaw();
    final name = (data['name'] ?? 'Recurring Payment').toString().trim();
    final rawCat = (data['category'] ?? '').toString().trim();
    final cat = rawCat.isNotEmpty ? rawCat : name;
    if (cat.isNotEmpty) {
      await _db.addCategory(cat);
    }

    final newItem = {
      'id': data['id'] ?? 'rec_${DateTime.now().microsecondsSinceEpoch}',
      'name': name,
      'category': cat,
      'amount': (data['amount'] as num?)?.toDouble() ?? 0.0,
      'currency': data['currency'] ?? 'INR',
      'frequency': data['frequency'] ?? 'monthly',
      'due_day': data['due_day'] ?? 1,
      'next_due_date': data['next_due_date'] ?? '',
      'end_date': data['end_date'],
      'paid_months': data['paid_months'] ?? <String>[],
      'auto_paid': data['auto_paid'] ?? false,
      'is_active': data['is_active'] ?? true,
      'account_name': data['account_name'],
      'notes': data['notes'],
    };
    raw.add(newItem);
    await _db.saveRecurringRaw(raw);
    syncTick.value++;
  }

  Future<void> markRecurringMonthPaid(String id, {String? monthKey}) async {
    final targetMonth = monthKey ?? DateFormat('yyyy-MM').format(DateTime.now());
    final raw = await _db.getRecurringRaw();
    final idx = raw.indexWhere((r) => r['id'] == id);
    if (idx == -1) return;
    final item = Map<String, dynamic>.from(raw[idx]);
    final paid = ((item['paid_months'] as List<dynamic>?) ?? []).map((e) => e.toString()).toSet();
    paid.add(targetMonth);
    item['paid_months'] = paid.toList()..sort();
    raw[idx] = item;
    await _db.saveRecurringRaw(raw);
    syncTick.value++;
  }

  Future<void> checkBudgetsAndRecurringAlerts() async {
    try {
      final budgets = await getBudgets();
      for (final b in budgets) {
        if (b.isExceeded) {
          await NotificationService.instance.notify(
            title: 'Budget Exceeded: ${b.category}',
            body: 'Spent ₹${b.spentAmount.toStringAsFixed(0)} of ₹${b.monthlyLimit.toStringAsFixed(0)} limit.',
            category: 'budget',
            dailyDedupeKey: 'budget_over_${b.category}',
          );
        } else if (b.isApproaching) {
          await NotificationService.instance.notify(
            title: 'Budget Alert: ${b.category}',
            body: '${b.utilizationPercentage.toStringAsFixed(0)}% used (₹${b.spentAmount.toStringAsFixed(0)} / ₹${b.monthlyLimit.toStringAsFixed(0)}).',
            category: 'budget',
            dailyDedupeKey: 'budget_near_${b.category}',
          );
        }
      }

      final now = DateTime.now();
      final monthKey = DateFormat('yyyy-MM').format(now);
      final recurring = await getRecurringPayments();
      for (final r in recurring) {
        if (!r.isActive || r.isMonthPaid(monthKey)) continue;
        final diff = r.dueDay - now.day;
        if (diff == 0) {
          await NotificationService.instance.notify(
            title: 'EMI / Recurring Due Today',
            body: '${r.name} (₹${r.amount.toStringAsFixed(0)}) is due today (Day ${r.dueDay}).',
            category: 'recurring',
            dailyDedupeKey: 'rec_due_${r.id}_0',
          );
        } else if (diff == 1) {
          await NotificationService.instance.notify(
            title: 'Upcoming EMI / Recurring Tomorrow',
            body: '${r.name} (₹${r.amount.toStringAsFixed(0)}) is due tomorrow (Day ${r.dueDay}).',
            category: 'recurring',
            dailyDedupeKey: 'rec_due_${r.id}_1',
          );
        }
      }
    } catch (_) {}
  }

  Future<void> deleteRecurringPayment(String id, {bool deleteCategory = true}) async {
    final raw = await _db.getRecurringRaw();
    final target = raw.where((r) => r['id'] == id).toList();
    raw.removeWhere((r) => r['id'] == id);
    await _db.saveRecurringRaw(raw);
    if (deleteCategory && target.isNotEmpty) {
      final cat = (target.first['category'] ?? '').toString().trim();
      final stillUsed = raw.any((r) => (r['category'] ?? '').toString().trim().toLowerCase() == cat.toLowerCase());
      if (cat.isNotEmpty && !stillUsed) {
        await _db.deleteCategory(cat);
      }
    }
    syncTick.value++;
  }

  // ---------------- MULTI-ACCOUNT GMAIL (MAX 5 ACCOUNTS, MAX 10 SENDERS EACH) ----------------
  Future<List<GmailAccountConfig>> getMailAccounts() => _db.getMailAccounts();

  Future<GmailAccountConfig> upsertMailAccount({
    String? accountId,
    required String email,
    String? displayName,
    String? oauthToken,
    bool? isOAuthConnected,
  }) =>
      _db.upsertMailAccount(
        accountId: accountId,
        email: email,
        displayName: displayName,
        oauthToken: oauthToken,
        isOAuthConnected: isOAuthConnected,
      );

  Future<void> deleteMailAccount(String accountId) => _db.deleteMailAccount(accountId);

  Future<void> addOrUpdateSenderForAccount({
    required String accountId,
    String? senderId,
    required String senderEmail,
    required String bankAccountName,
    String? displayName,
    double initialBankBalance = 0.0,
  }) =>
      _db.addOrUpdateSender(
        accountId: accountId,
        senderId: senderId,
        senderEmail: senderEmail,
        bankAccountName: bankAccountName,
        displayName: displayName,
        initialBankBalance: initialBankBalance,
      );

  Future<void> toggleSenderForAccount({
    required String accountId,
    required String senderId,
    required bool enabled,
  }) =>
      _db.toggleSender(accountId: accountId, senderId: senderId, enabled: enabled);

  Future<void> deleteSenderForAccount({
    required String accountId,
    required String senderId,
  }) =>
      _db.deleteSender(accountId: accountId, senderId: senderId);

  Future<List<AllowedSenderModel>> getAllowedSenders() async {
    final accounts = await _db.getMailAccounts();
    final out = <AllowedSenderModel>[];
    for (final acc in accounts) {
      for (final s in acc.senders) {
        out.add(AllowedSenderModel(
          id: '${acc.id}::${s.id}',
          email: s.email,
          displayName: '${s.bankAccountName} (${acc.email})',
          enabled: s.enabled,
          addedAt: '',
        ));
      }
    }
    return out;
  }

  Future<SenderTestResultModel> testSender(String senderEmail, {String? accountToken}) async {
    final res = await _client.post(
      ApiConfig.gmailTestSender,
      {'sender_email': senderEmail},
      overrideToken: accountToken,
    );
    return SenderTestResultModel.fromJson(res);
  }

  Future<Map<String, dynamic>> syncAllGmailAccounts({int lookbackDays = 14, int maxResults = 30}) async {
    final accounts = await _db.getMailAccounts();
    final activeAccounts = accounts.where((a) => a.enabled).toList();
    if (activeAccounts.isEmpty) {
      return {
        'accounts_synced': 0,
        'emails_processed': 0,
        'transactions_extracted': 0,
        'transactions_confirmed': 0,
        'transactions_pending_clarification': 0,
        'duplicates_skipped': 0,
        'inter_bank_transfers_count': 0,
        'notifications': <String>[],
        'errors': ['No Gmail accounts configured for syncing yet.'],
      };
    }

    final settings = await _db.getSettings();
    int lastEmailSyncedMs = (settings['last_email_synced_ms'] as num?)?.toInt() ?? 0;
    if (lastEmailSyncedMs <= 0) {
      lastEmailSyncedMs = DateTime.now().millisecondsSinceEpoch;
      await _db.updateSetting('last_email_synced_ms', lastEmailSyncedMs);
      return {
        'accounts_synced': 0,
        'emails_processed': 0,
        'transactions_extracted': 0,
        'transactions_confirmed': 0,
        'transactions_pending_clarification': 0,
        'duplicates_skipped': 0,
        'inter_bank_transfers_count': 0,
        'notifications': <String>[],
        'errors': <String>[],
      };
    }

    final groqKey = (settings['groq_api_key'] ?? '').toString();
    final existingRaw = await _db.getTransactionsRaw();
    final userBanks = await _db.getBankAccounts();
    final userCategories = await _db.getCategories();

    int totalProcessed = 0;
    int totalExtracted = 0;
    int totalConfirmed = 0;
    int totalPending = 0;
    int totalSkipped = 0;
    int totalInterBank = 0;
    final notifications = <String>[];
    final errors = <String>[];

    for (final acc in activeAccounts) {
      final enabledRules = acc.senders.where((s) => s.enabled).toList();
      if (enabledRules.isEmpty) continue;

      final enabledSenders = enabledRules.map((s) => s.email).toList();
      final senderBankMap = <String, String>{
        for (final s in enabledRules) s.email.toLowerCase(): s.bankAccountName,
      };

      if (acc.oauthToken == null || acc.oauthToken!.isEmpty) {
        errors.add('${acc.email}: Needs Google Sign-In authorization.');
        continue;
      }

      try {
        final res = await _client.post(
          ApiConfig.gmailSync,
          {
            'lookback_days': lookbackDays,
            'after_timestamp_ms': lastEmailSyncedMs,
            'max_results': maxResults,
            'allowed_senders': enabledSenders,
            'sender_bank_map': senderBankMap,
            'user_bank_accounts': userBanks.map((b) => b.toJson()).toList(),
            'user_categories': userCategories,
            'pending_returns': existingRaw,
            'groq_api_key': groqKey.isEmpty ? null : groqKey,
            'existing_transactions': existingRaw,
          },
          overrideToken: acc.oauthToken,
        );

        totalProcessed += (res['emails_processed'] as num?)?.toInt() ?? 0;
        totalExtracted += (res['transactions_extracted'] as num?)?.toInt() ?? 0;
        totalConfirmed += (res['transactions_confirmed'] as num?)?.toInt() ?? 0;
        totalPending += (res['transactions_pending_clarification'] as num?)?.toInt() ?? 0;
        totalSkipped += (res['duplicates_skipped'] as num?)?.toInt() ?? 0;
        totalInterBank += (res['inter_bank_transfers_count'] as num?)?.toInt() ?? 0;

        final notifs = (res['notifications'] as List<dynamic>? ?? []).map((e) => e.toString());
        notifications.addAll(notifs);

        final rawAuditLogs = (res['audit_logs'] as List<dynamic>? ?? [])
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        if (rawAuditLogs.isNotEmpty) {
          await _db.appendIngestionLogsRaw(rawAuditLogs);
        }

        final newTxns = (res['transactions'] as List<dynamic>? ?? [])
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        if (newTxns.isNotEmpty) {
          for (final t in newTxns) {
            if (t['is_inter_bank_transfer'] == true || t['status'] == 'confirmed') {
              final bals = await _applyBalanceEffect(t);
              t['account_balance_after'] = bals['account_balance_after'];
              t['total_balance_after'] = bals['total_balance_after'];
            }
          }
          existingRaw.insertAll(0, newTxns);
          await _db.saveTransactionsRaw(existingRaw);
          syncTick.value++;
        }

        final accErrors = (res['errors'] as List<dynamic>? ?? []).map((e) => '${acc.email}: $e');
        errors.addAll(accErrors);
      } catch (e) {
        errors.add('${acc.email}: $e');
      }
    }

    if (errors.isEmpty) {
      await _db.updateSetting('last_email_synced_ms', DateTime.now().millisecondsSinceEpoch);
    }

    return {
      'accounts_synced': activeAccounts.length,
      'emails_processed': totalProcessed,
      'transactions_extracted': totalExtracted,
      'transactions_confirmed': totalConfirmed,
      'transactions_pending_clarification': totalPending,
      'duplicates_skipped': totalSkipped,
      'inter_bank_transfers_count': totalInterBank,
      'notifications': notifications,
      'errors': errors,
    };
  }

  Future<Map<String, dynamic>> syncGmail({int lookbackDays = 14, int maxResults = 30}) =>
      syncAllGmailAccounts(lookbackDays: lookbackDays, maxResults: maxResults);

  // ---------------- TRACKING MODE, SMS INGESTION & 500-ENTRY AUDIT LOGS ----------------
  Future<String> getTrackingMode() async {
    final settings = await _db.getSettings();
    return (settings['tracking_mode'] ?? 'email').toString();
  }

  Future<void> setTrackingMode(String mode) => _db.updateSetting('tracking_mode', mode);

  bool get isSmsSupportedDevice => _smsReader.isAndroidDevice;
  Future<bool> hasSmsPermission() => _smsReader.hasSmsPermission();
  Future<bool> requestSmsPermission() => _smsReader.requestSmsPermission();
  Stream<Map<String, dynamic>> incomingSmsStream() => _smsReader.incomingSmsStream();

  Future<Map<String, String>> getSmsSenderMappings() => _db.getSmsSenderMappings();

  Future<void> confirmSmsSenderBank({
    required String coreCode,
    required String bankAccountName,
    double? initialBalance,
    List<String> updateTransactionIds = const [],
  }) async {
    await _db.upsertSmsSenderMapping(
      coreCode,
      bankAccountName,
      initialBalance: initialBalance,
    );
    if (updateTransactionIds.isNotEmpty) {
      final raw = await _db.getTransactionsRaw();
      bool changed = false;
      for (final t in raw) {
        if (updateTransactionIds.contains(t['id'])) {
          t['account_name'] = bankAccountName.trim();
          changed = true;
        }
      }
      if (changed) {
        await _db.saveTransactionsRaw(raw);
      }
    }
    syncTick.value++;
  }

  Future<void> deleteSmsSenderMapping(String coreCode) => _db.deleteSmsSenderMapping(coreCode);

  Future<List<IngestionLogModel>> getIngestionLogs({String? source}) async {
    final raw = await _db.getIngestionLogsRaw();
    var list = raw
        .map((e) => IngestionLogModel.fromJson(e))
        .where((l) => l.decision != 'skipped_otp_password' && l.decision != 'skipped_sender_format')
        .toList();
    if (source != null && source.isNotEmpty) {
      list = list.where((l) => l.source.toLowerCase() == source.toLowerCase()).toList();
    }
    return list;
  }

  Future<void> clearIngestionLogs() => _db.clearIngestionLogs();

  Future<Map<String, dynamic>> ingestSmsMessages({
    List<Map<String, dynamic>>? customMessages,
    int lookbackDays = 14,
    int maxResults = 100,
  }) async {
    final settings = await _db.getSettings();
    final existingRaw = await _db.getTransactionsRaw();
    final seenMsgIds = <String>{};
    for (final t in existingRaw) {
      for (final k in const ['source_message_id', 'paired_source_message_id']) {
        final v = (t[k] ?? '').toString();
        if (v.isNotEmpty) seenMsgIds.add(v);
      }
    }

    final lastSyncedMs = (settings['last_sms_synced_ms'] as num?)?.toInt() ?? 0;
    if (customMessages == null && lastSyncedMs <= 0) {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      await _db.updateSetting('last_sms_synced_ms', nowMs);
      return {
        'messages_received': 0,
        'messages_matched_format': 0,
        'messages_skipped_format': 0,
        'messages_blocked_sensitive': 0,
        'transactions_extracted': 0,
        'transactions_confirmed': 0,
        'transactions_pending_clarification': 0,
        'duplicates_skipped': 0,
        'inter_bank_transfers_count': 0,
        'notifications': <String>[],
        'pending_bank_confirmations': <Map<String, dynamic>>[],
      };
    }
    final rawMessages = customMessages ??
        await _smsReader.readInboxSms(
          lookbackDays: lookbackDays,
          maxResults: maxResults,
          sinceMillis: lastSyncedMs,
        );

    final messages = rawMessages
        .where((m) => !seenMsgIds.contains((m['id'] ?? '').toString()))
        .toList();

    int? newMaxTs;
    if (customMessages == null && rawMessages.isNotEmpty) {
      int maxTs = lastSyncedMs;
      for (final m in rawMessages) {
        final ts = int.tryParse((m['timestamp'] ?? '0').toString()) ?? 0;
        if (ts > maxTs) maxTs = ts;
      }
      if (maxTs > lastSyncedMs) {
        newMaxTs = maxTs;
      }
    }

    if (messages.isEmpty) {
      if (newMaxTs != null) {
        await _db.updateSetting('last_sms_synced_ms', newMaxTs);
      }
      return {
        'messages_received': 0,
        'messages_matched_format': 0,
        'messages_skipped_format': 0,
        'messages_blocked_sensitive': 0,
        'transactions_extracted': 0,
        'transactions_confirmed': 0,
        'transactions_pending_clarification': 0,
        'duplicates_skipped': 0,
        'inter_bank_transfers_count': 0,
        'notifications': <String>[],
        'pending_bank_confirmations': <Map<String, dynamic>>[],
      };
    }

    final groqKey = (settings['groq_api_key'] ?? '').toString();
    final userBanks = await _db.getBankAccounts();
    final userCategories = await _db.getCategories();
    final smsMap = await _db.getSmsSenderMappings();

    final res = await _client.post(ApiConfig.smsIngest, {
      'messages': messages,
      'sms_sender_map': smsMap,
      'user_bank_accounts': userBanks.map((b) => b.toJson()).toList(),
      'user_categories': userCategories,
      'pending_returns': existingRaw,
      'groq_api_key': groqKey.isEmpty ? null : groqKey,
      'existing_transactions': existingRaw,
    });

    if (newMaxTs != null) {
      await _db.updateSetting('last_sms_synced_ms', newMaxTs);
    }

    final rawAuditLogs = (res['audit_logs'] as List<dynamic>? ?? [])
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    if (rawAuditLogs.isNotEmpty) {
      await _db.appendIngestionLogsRaw(rawAuditLogs);
    }

    final replacedIds = (res['replaced_transaction_ids'] as List<dynamic>? ?? [])
        .map((e) => e.toString())
        .toSet();
    if (replacedIds.isNotEmpty) {
      for (final oldTxn in existingRaw.where((t) => replacedIds.contains(t['id']?.toString()))) {
        if (oldTxn['status'] == 'confirmed' || oldTxn['is_inter_bank_transfer'] == true) {
          final rev = Map<String, dynamic>.from(oldTxn);
          rev['type'] = oldTxn['type'] == 'income' ? 'expense' : 'income';
          rev['account_balance_after'] = null;
          rev['status'] = 'confirmed';
          await _applyBalanceEffect(rev);
        }
      }
      existingRaw.removeWhere((t) => replacedIds.contains(t['id']?.toString()));
    }

    final newTxns = (res['transactions'] as List<dynamic>? ?? [])
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    if (newTxns.isNotEmpty || replacedIds.isNotEmpty) {
      for (final t in newTxns) {
        if (t['is_inter_bank_transfer'] == true || t['status'] == 'confirmed') {
          final bals = await _applyBalanceEffect(t);
          t['account_balance_after'] = bals['account_balance_after'];
          t['total_balance_after'] = bals['total_balance_after'];
        }
      }
      existingRaw.insertAll(0, newTxns);
      await _db.saveTransactionsRaw(existingRaw);
      syncTick.value++;
    }

    return Map<String, dynamic>.from(res);
  }

  Future<Map<String, dynamic>> runAutoSync({bool force = false}) async {
    if (_isAutoSyncing) return {'skipped': true};
    if (!force &&
        _lastAutoSyncAt != null &&
        DateTime.now().difference(_lastAutoSyncAt!).inSeconds < 15) {
      return {'skipped': true};
    }

    _isAutoSyncing = true;
    _lastAutoSyncAt = DateTime.now();

    int newSmsCount = 0;
    int newEmailCount = 0;
    final notifications = <String>[];
    final pendingConfirmations = <Map<String, dynamic>>[];

    try {
      final mode = await getTrackingMode();

      if (mode == 'sms' || mode == 'both') {
        final hasPerm = await hasSmsPermission();
        if (hasPerm) {
          final smsRes = await ingestSmsMessages(lookbackDays: 7, maxResults: 50);
          final smsTxns = (smsRes['transactions'] as List<dynamic>? ?? []);
          newSmsCount = smsTxns.length;
          notifications.addAll(
            (smsRes['notifications'] as List<dynamic>? ?? []).map((e) => e.toString()),
          );
          for (final p in (smsRes['pending_bank_confirmations'] as List<dynamic>? ?? [])) {
            pendingConfirmations.add(Map<String, dynamic>.from(p));
          }
        }
      }

      if (mode == 'email' || mode == 'both') {
        final mailAccounts = await getMailAccounts();
        final ready = mailAccounts.any(
          (a) => a.enabled && a.isOAuthConnected && (a.oauthToken ?? '').isNotEmpty && a.senders.any((s) => s.enabled),
        );
        if (ready) {
          final mailRes = await syncAllGmailAccounts(lookbackDays: 7, maxResults: 25);
          final extracted = (mailRes['transactions_extracted'] as num?)?.toInt() ?? 0;
          final skipped = (mailRes['duplicates_skipped'] as num?)?.toInt() ?? 0;
          newEmailCount = (extracted - skipped).clamp(0, 1000);
          notifications.addAll(
            (mailRes['notifications'] as List<dynamic>? ?? []).map((e) => e.toString()),
          );
        }
      }

      if (newSmsCount > 0 || newEmailCount > 0) {
        syncTick.value++;
      }
    } catch (_) {
      // Silently ignore background auto-sync errors (e.g. backend offline)
    } finally {
      _isAutoSyncing = false;
    }

    return {
      'new_sms_txns': newSmsCount,
      'new_email_txns': newEmailCount,
      'notifications': notifications,
      'pending_bank_confirmations': pendingConfirmations,
    };
  }

  // ---------------- CONVERSATIONAL CHAT ASSISTANT ----------------
  Future<List<Map<String, dynamic>>> getChatHistory() => _db.getChatHistory();
  Future<void> saveChatHistory(List<Map<String, dynamic>> msgs) => _db.saveChatHistory(msgs);
  Future<void> clearChatHistory() => _db.clearChatHistory();

  Future<Map<String, dynamic>> sendChatMessage(
    String message,
    List<Map<String, String>> history, {
    String? activeTransactionId,
  }) async {
    final txns = await _db.getTransactionsRaw();
    final banks = await _db.getBankAccounts();
    final categories = await _db.getCategories();
    final mailAccs = await _db.getMailAccounts();
    final settings = await _db.getSettings();
    final groqKey = (settings['groq_api_key'] ?? '').toString().trim();

    Map<String, dynamic> res;
    try {
      res = Map<String, dynamic>.from(
        await _client.post(ApiConfig.chatMessage, {
          'message': message,
          'history': history,
          'active_transaction_id': activeTransactionId,
          'transactions': txns,
          'bank_accounts': banks.map((b) => b.toJson()).toList(),
          'categories': categories,
          'mail_accounts': mailAccs.map((m) => m.toJson()).toList(),
          'groq_api_key': groqKey.isEmpty ? null : groqKey,
        }),
      );
    } catch (e) {
      // Offline deterministic fallback so chat CRUD works even if backend is down
      return _offlineChatFallback(
        message,
        error: e.toString(),
        activeTransactionId: activeTransactionId,
      );
    }

    final actions = (res['actions'] as List<dynamic>? ?? [])
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    if (actions.isNotEmpty) {
      try {
        await _executeChatActionsLocally(actions);
        syncTick.value++;
      } catch (e) {
        final existingReply = (res['reply'] ?? '').toString();
        res['reply'] = '$existingReply\n\n⚠️ Saved reply, but failed to apply local update: $e';
      }
    }
    return res;
  }

  Future<void> _executeChatActionsLocally(List<Map<String, dynamic>> actions) async {
    for (final act in actions) {
      final type = (act['action_type'] ?? '').toString();
      final p = act['payload'] is Map ? Map<String, dynamic>.from(act['payload']) : <String, dynamic>{};

      if (type == 'add_category' && p['name'] != null) {
        await addCategory(p['name'].toString());
      } else if (type == 'rename_category' && p['old_name'] != null && p['new_name'] != null) {
        await renameCategory(p['old_name'].toString(), p['new_name'].toString());
      } else if (type == 'delete_category' && p['name'] != null) {
        await deleteCategory(p['name'].toString());
      } else if (type == 'add_bank_account' && p['name'] != null) {
        await upsertBankAccount(
          name: p['name'].toString(),
          balance: (p['balance'] as num?)?.toDouble() ?? 0.0,
          accountType: p['account_type']?.toString(),
          last4: p['last4']?.toString(),
        );
      } else if (type == 'update_bank_account' && p['account_id_or_name'] != null) {
        final key = p['account_id_or_name'].toString().trim().toLowerCase();
        final banks = await getBankAccounts();
        final match = banks.where((b) => b.id.toLowerCase() == key || b.name.toLowerCase() == key).toList();
        if (match.isNotEmpty) {
          await upsertBankAccount(
            id: match.first.id,
            name: p['name']?.toString() ?? match.first.name,
            balance: (p['balance'] as num?)?.toDouble(),
            last4: p['last4']?.toString(),
          );
        }
      } else if (type == 'delete_bank_account' && p['account_id_or_name'] != null) {
        await deleteBankAccount(p['account_id_or_name'].toString());
      } else if (type == 'map_sender_bank' && p['sender_email'] != null && p['bank_account_name'] != null) {
        final mailAccs = await getMailAccounts();
        if (mailAccs.isNotEmpty) {
          final targetAcc = p['gmail_account_email'] != null
              ? mailAccs.firstWhere(
                  (a) => a.email.toLowerCase() == p['gmail_account_email'].toString().toLowerCase(),
                  orElse: () => mailAccs.first,
                )
              : mailAccs.first;
          final existingSender = targetAcc.senders
              .where((s) => s.email.toLowerCase() == p['sender_email'].toString().toLowerCase())
              .toList();
          await addOrUpdateSenderForAccount(
            accountId: targetAcc.id,
            senderId: existingSender.isNotEmpty ? existingSender.first.id : null,
            senderEmail: p['sender_email'].toString(),
            bankAccountName: p['bank_account_name'].toString(),
          );
        } else {
          await _db.ensureBankAccount(p['bank_account_name'].toString());
        }
      } else if (type == 'clarify_transaction' && p['transaction_id'] != null) {
        final catList = p['categories'] is List
            ? (p['categories'] as List).map((e) => e.toString()).toList()
            : null;
        await clarifyTransaction(
          transactionId: p['transaction_id'].toString(),
          selectedCategory: (p['category'] ?? '').toString(),
          selectedCategories: catList,
          customMerchant: p['merchant']?.toString(),
          txnType: p['type']?.toString(),
          accountName: p['account_name']?.toString(),
          accountBalanceAfter: (p['account_balance_after'] as num?)?.toDouble(),
          reason: p['reason']?.toString(),
          returnDirection: p['return_direction']?.toString(),
          confirmReturnForTxnId: p['confirm_return_for_txn_id']?.toString(),
          settledAmount: (p['settled_amount'] as num?)?.toDouble(),
          action: (p['action'] ?? 'confirm').toString(),
        );
      } else if (type == 'create_transaction' && p['amount'] != null) {
        await addTransaction({
          ...p,
          'source': 'chat',
        });
      } else if (type == 'split_transaction' && p['splits'] is List) {
        final rawSplits = (p['splits'] as List).whereType<Map>().toList();
        final normalizedSplits = <Map<String, dynamic>>[];
        final cats = <String>[];
        final people = <String>[];
        double totalAmt = 0.0;
        for (final sp in rawSplits) {
          final amt = (sp['amount'] as num?)?.toDouble() ?? 0.0;
          totalAmt += amt;
          final cat = (sp['category'] ?? '').toString().trim();
          final person = (sp['person'] ?? 'Unknown').toString().trim();
          final rdir = (sp['return_direction'] ?? 'none').toString().toLowerCase();
          if (cat.isNotEmpty) {
            await addCategory(cat);
            if (!cats.any((c) => c.toLowerCase() == cat.toLowerCase())) cats.add(cat);
          }
          if (person.isNotEmpty && !people.contains(person)) people.add(person);
          normalizedSplits.add({
            'person': person,
            'amount': amt,
            'category': cat,
            'reason': (sp['reason'] ?? sp['note'] ?? '').toString(),
            'return_direction': rdir,
            'return_status': (rdir == 'to_receive' || rdir == 'to_return') ? 'pending' : 'none',
            'returned_amount': 0.0,
          });
        }
        final tid = p['transaction_id']?.toString();
        if (tid != null && tid.isNotEmpty) {
          final raw = await _db.getTransactionsRaw();
          final existing = raw.where((t) => t['id'] == tid).toList();
          final wasPending = existing.isNotEmpty && existing.first['status'] == 'pending_clarification';
          await updateTransaction(tid, {
            'splits': normalizedSplits,
            if (cats.isNotEmpty) 'category': cats.first,
            if (cats.isNotEmpty) 'categories': cats,
            'merchant': p['merchant']?.toString() ?? (people.isNotEmpty ? people.join(', ') : 'Split Transaction'),
            'status': 'confirmed',
          });
          if (wasPending) {
            final refreshed = await _db.getTransactionsRaw();
            final updatedIdx = refreshed.indexWhere((t) => t['id'] == tid);
            if (updatedIdx >= 0) {
              final bals = await _applyBalanceEffect(refreshed[updatedIdx]);
              refreshed[updatedIdx]['account_balance_after'] = bals['account_balance_after'];
              refreshed[updatedIdx]['total_balance_after'] = bals['total_balance_after'];
              await _db.saveTransactionsRaw(refreshed);
            }
          }
        } else if (normalizedSplits.isNotEmpty) {
          await addTransaction({
            'amount': (p['amount'] as num?)?.toDouble() ?? totalAmt,
            'merchant': p['merchant']?.toString() ?? (people.isNotEmpty ? people.join(', ') : 'Split Transaction'),
            'type': p['type']?.toString() ?? 'income',
            'category': cats.isNotEmpty ? cats.first : '',
            'categories': cats,
            'account_name': p['account_name']?.toString(),
            'date': p['date']?.toString(),
            'splits': normalizedSplits,
            'source': 'chat',
          });
        }
      } else if (type == 'update_transaction' && p['transaction_id'] != null && p['updates'] is Map) {
        await updateTransaction(p['transaction_id'].toString(), Map<String, dynamic>.from(p['updates']));
      } else if (type == 'delete_transaction' && p['transaction_id'] != null) {
        await deleteTransaction(p['transaction_id'].toString());
      } else if (type == 'mark_return' && p['transaction_id'] != null && p['return_direction'] != null) {
        await markTransactionReturn(
          p['transaction_id'].toString(),
          p['return_direction'].toString(),
          counterparty: p['return_counterparty']?.toString(),
        );
      } else if (type == 'settle_return' && p['target_txn_id'] != null && p['settled_amount'] != null) {
        await settleReturnTransaction(
          p['target_txn_id'].toString(),
          (p['settled_amount'] as num).toDouble(),
          createSettlementTransaction: p['create_settlement_transaction'] != false,
          accountName: p['account_name']?.toString(),
          reason: p['reason']?.toString(),
        );
      }
    }
  }

  Future<Map<String, dynamic>> _offlineChatFallback(
    String message, {
    String? error,
    String? activeTransactionId,
  }) async {
    final lower = message.trim().toLowerCase();
    final cats = await getCategories();
    final banks = await getBankAccounts();

    if (lower.startsWith('add category ')) {
      final name = message.trim().substring('add category '.length).trim();
      await addCategory(name);
      return {'reply': 'Added category "$name".', 'used_llm': false};
    }
    if (lower.contains('list categor')) {
      return {
        'reply': cats.isEmpty
            ? 'No categories yet. Say "add category Food" to add one.'
            : 'Categories: ${cats.join(", ")}',
        'used_llm': false,
      };
    }
    if (lower.contains('balance')) {
      final total = banks.fold<double>(0.0, (s, b) => s + b.balance);
      final lines = banks.map((b) => '• ${b.name}: ₹${b.balance.toStringAsFixed(2)}').join('\n');
      return {
        'reply': banks.isEmpty
            ? 'No bank accounts yet.'
            : '$lines\n\nWhole Balance: ₹${total.toStringAsFixed(2)}',
        'used_llm': false,
      };
    }
    final cleanError = (error ?? '').replaceAll('Exception: ', '').trim();
    final shortError = cleanError.length > 180 ? '${cleanError.substring(0, 180)}...' : cleanError;
    final target = ApiConfig.baseUrl;
    final hint = target.contains('10.0.2.2')
        ? '\n• App is pointing to emulator host 10.0.2.2. On a physical phone, run with `--dart-define=API_BASE_URL=http://localhost:8000` (with `adb reverse tcp:8000 tcp:8000`) or your PC LAN IP.'
        : (target.contains('localhost') || target.contains('127.0.0.1'))
            ? '\n• Check that `uvicorn` is running on PC port 8000 and `adb reverse tcp:8000 tcp:8000` is active (USB disconnects clear adb reverse).'
            : '';
    final detail = shortError.isNotEmpty ? '\n\nTarget: $target\nError: $shortError$hint' : '';
    final offlineHint = activeTransactionId != null
        ? 'Backend unreachable right now, so AI clarification could not reach the server. You can also tap Confirm / Review on the transaction or use offline commands ("add category Food", "list categories", "balance").'
        : 'Backend unreachable right now. You can still use offline commands like "add category Food", "list categories", "balance", or use the UI buttons.';
    return {
      'reply': '$offlineHint$detail',
      'used_llm': false,
    };
  }

  // ---------------- GROQ BYOK (STORED LOCALLY + LIVE TEST VIA BACKEND) ----------------
  Future<Map<String, dynamic>> getAiStatus() async {
    final settings = await _db.getSettings();
    final key = (settings['groq_api_key'] ?? '').toString();
    final model = (settings['groq_model'] ?? 'openai/gpt-oss-20b').toString();
    if (key.isEmpty) {
      return {
        'is_configured': false,
        'model': model,
        'key_preview': null,
        'message': 'No Groq key saved. Offline regex parsing active.',
      };
    }
    final preview = key.length > 8 ? '${key.substring(0, 4)}...${key.substring(key.length - 4)}' : '***';
    return {
      'is_configured': true,
      'model': model,
      'key_preview': preview,
      'message': 'Groq BYOK key stored locally on your device.',
    };
  }

  Future<void> setGroqModel(String model) async {
    final clean = model.trim();
    if (clean.isNotEmpty) {
      await _db.updateSetting('groq_model', clean);
    }
  }

  Future<void> configureGroqKey(String apiKey, {String? model}) async {
    final cleanKey = apiKey.trim();
    final settings = await _db.getSettings();
    final activeModel = (model ?? settings['groq_model'] ?? 'openai/gpt-oss-20b').toString();
    await _db.updateSetting('groq_api_key', cleanKey);
    await _db.updateSetting('groq_model', activeModel);
    try {
      final res = await _client.post(ApiConfig.aiTest, {'api_key': cleanKey, 'model': activeModel});
      if (res['success'] != true && res['error_message'] != null) {
        throw Exception(res['error_message']);
      }
    } catch (e) {
      if (e.toString().contains('Invalid') || e.toString().contains('Unauthorized')) {
        await _db.updateSetting('groq_api_key', '');
        rethrow;
      }
    }
  }

  Future<Map<String, dynamic>> testGroqKey({String? apiKey}) async {
    final settings = await _db.getSettings();
    final key = apiKey ?? (settings['groq_api_key'] ?? '').toString();
    final model = (settings['groq_model'] ?? 'openai/gpt-oss-20b').toString();
    if (key.isEmpty) {
      return {'success': false, 'error_message': 'No Groq API key saved yet.'};
    }
    return await _client.post(ApiConfig.aiTest, {'api_key': key, 'model': model});
  }

  Future<void> removeGroqKey() async {
    await _db.updateSetting('groq_api_key', '');
  }

  // ---------------- MEMORIES DIARY (GOOGLE DRIVE ONLY) ----------------
  Future<String> getAppAuthToken() async {
    return (await _storage.getAuthToken()) ?? '';
  }

  Future<String> getDiaryGdriveToken() async {
    final settings = await _db.getSettings();
    return (settings['gdrive_token'] ?? '').toString().trim();
  }

  Future<String> _requireDiaryGdriveToken() async {
    final token = await getDiaryGdriveToken();
    if (token.isEmpty) {
      throw Exception('Please connect your Google Drive account to use Memories Diary.');
    }
    return token;
  }

  String getDiaryPhotoUrl(String driveFileId, {String? token, String? ownerId}) {
    final base = ApiConfig.baseUrl.endsWith('/')
        ? ApiConfig.baseUrl.substring(0, ApiConfig.baseUrl.length - 1)
        : ApiConfig.baseUrl;
    final url = '$base${ApiConfig.diaryPhotos}/$driveFileId';
    final query = <String>[];
    if (token != null && token.isNotEmpty) {
      query.add('token=${Uri.encodeComponent(token)}');
    }
    if (ownerId != null && ownerId.isNotEmpty) {
      query.add('owner_id=${Uri.encodeComponent(ownerId)}');
    }
    if (query.isNotEmpty) {
      return '$url?${query.join('&')}';
    }
    return url;
  }

  Future<Map<String, dynamic>> getDiaryStatus() async {
    final token = await getDiaryGdriveToken();
    if (token.isEmpty) {
      return {'connected': false, 'entries_count': 0};
    }
    try {
      final res = await _client.get(ApiConfig.diaryStatus, null, token);
      return Map<String, dynamic>.from(res);
    } catch (_) {
      return {'connected': false, 'entries_count': 0};
    }
  }

  Future<DiaryListResponse> getDiaryEntries({
    String? date,
    String? month,
    String? search,
  }) async {
    final token = await _requireDiaryGdriveToken();
    final params = <String, dynamic>{};
    if (date != null && date.isNotEmpty) params['date'] = date;
    if (month != null && month.isNotEmpty) params['month'] = month;
    if (search != null && search.trim().isNotEmpty) params['search'] = search.trim();
    final res = await _client.get(
      ApiConfig.diaryEntries,
      params.isEmpty ? null : params,
      token,
    );
    return DiaryListResponse.fromJson(Map<String, dynamic>.from(res));
  }

  Future<DiaryPhoto> uploadDiaryPhoto({
    required String filename,
    required String mimeType,
    required Uint8List bytes,
    String caption = '',
  }) async {
    final token = await _requireDiaryGdriveToken();
    final res = await _client.post(
      ApiConfig.diaryPhotos,
      {
        'filename': filename,
        'mime_type': mimeType,
        'base64_data': base64Encode(bytes),
        'caption': caption,
      },
      overrideToken: token,
    );
    return DiaryPhoto.fromJson(Map<String, dynamic>.from(res['photo'] ?? {}));
  }

  Future<DiaryEntry> createDiaryEntry({
    required String date,
    String title = '',
    required String content,
    String mood = '',
    List<String> tags = const [],
    List<DiaryPhoto> photos = const [],
    List<String> sharedWith = const [],
  }) async {
    final token = await _requireDiaryGdriveToken();
    final res = await _client.post(
      ApiConfig.diaryEntries,
      {
        'date': date,
        'title': title,
        'content': content,
        'mood': mood,
        'tags': tags,
        'photos': photos.map((p) => p.toJson()).toList(),
        'shared_with': sharedWith,
      },
      overrideToken: token,
    );
    return DiaryEntry.fromJson(Map<String, dynamic>.from(res['entry'] ?? {}));
  }

  Future<DiaryEntry> updateDiaryEntry({
    required String id,
    String? date,
    String? title,
    String? content,
    String? mood,
    List<String>? tags,
    List<DiaryPhoto>? photos,
    List<String>? sharedWith,
  }) async {
    final token = await _requireDiaryGdriveToken();
    final body = <String, dynamic>{};
    if (date != null) body['date'] = date;
    if (title != null) body['title'] = title;
    if (content != null) body['content'] = content;
    if (mood != null) body['mood'] = mood;
    if (tags != null) body['tags'] = tags;
    if (photos != null) body['photos'] = photos.map((p) => p.toJson()).toList();
    if (sharedWith != null) body['shared_with'] = sharedWith;
    final res = await _client.put(
      '${ApiConfig.diaryEntries}/$id',
      body,
      overrideToken: token,
    );
    return DiaryEntry.fromJson(Map<String, dynamic>.from(res['entry'] ?? {}));
  }

  Future<void> deleteDiaryEntry(String id) async {
    final token = await _requireDiaryGdriveToken();
    await _client.delete(
      '${ApiConfig.diaryEntries}/$id',
      overrideToken: token,
    );
  }

  Future<List<DiaryContact>> getDiaryContacts() async {
    final res = await _client.get(ApiConfig.diaryContacts);
    final raw = res['contacts'] as List<dynamic>? ?? [];
    return raw
        .whereType<Map>()
        .map((e) => DiaryContact.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<List<DiaryContact>> addDiaryContact(String userId) async {
    final res = await _client.post(
      ApiConfig.diaryContacts,
      {'user_id': userId.trim()},
    );
    final raw = res['contacts'] as List<dynamic>? ?? [];
    return raw
        .whereType<Map>()
        .map((e) => DiaryContact.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<List<DiaryContact>> removeDiaryContact(String userId) async {
    final res = await _client.delete('${ApiConfig.diaryContacts}/${Uri.encodeComponent(userId)}');
    final raw = res['contacts'] as List<dynamic>? ?? [];
    return raw
        .whereType<Map>()
        .map((e) => DiaryContact.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<List<DiaryEntry>> getSharedDiaryEntries() async {
    final res = await _client.get(ApiConfig.diaryShared);
    final raw = res['entries'] as List<dynamic>? ?? [];
    return raw
        .whereType<Map>()
        .map((e) => DiaryEntry.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<List<DiaryComment>> addDiaryComment({
    required String entryId,
    required String text,
    String? ownerUserId,
  }) async {
    final isShared = ownerUserId != null && ownerUserId.isNotEmpty;
    final overrideToken = isShared ? null : await _requireDiaryGdriveToken();
    final body = <String, dynamic>{'text': text.trim()};
    if (isShared) {
      body['owner_user_id'] = ownerUserId;
    }
    final res = await _client.post(
      '${ApiConfig.diaryEntries}/$entryId/comments',
      body,
      overrideToken: overrideToken,
    );
    final raw = res['comments'] as List<dynamic>? ?? [];
    return raw
        .whereType<Map>()
        .map((e) => DiaryComment.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }
}
