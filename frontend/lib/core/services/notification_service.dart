import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../storage/local_db_service.dart';
import 'reminder_planner.dart';

class AppNotificationItem {
  final String id;
  final String title;
  final String body;
  final String category; // 'transfer' | 'transaction' | 'budget' | 'recurring'
  final String createdAt;
  final bool read;

  AppNotificationItem({
    required this.id,
    required this.title,
    required this.body,
    required this.category,
    required this.createdAt,
    this.read = false,
  });

  factory AppNotificationItem.fromJson(Map<String, dynamic> json) => AppNotificationItem(
        id: (json['id'] ?? '').toString(),
        title: (json['title'] ?? 'Minimee').toString(),
        body: (json['body'] ?? '').toString(),
        category: (json['category'] ?? 'transaction').toString(),
        createdAt: (json['created_at'] ?? '').toString(),
        read: json['read'] == true,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'body': body,
        'category': category,
        'created_at': createdAt,
        'read': read,
      };
}

class NotificationService {
  NotificationService._();
  static final NotificationService instance = NotificationService._();

  static const _channel = MethodChannel('com.example.money_assistant/notifications');
  static const _kNotifsKey = 'minimee_notifications_v1';
  static const _kAlertedDailyKey = 'minimee_alerted_daily_v1';

  final ValueNotifier<int> unreadCount = ValueNotifier<int>(0);
  final ValueNotifier<int> todoChatUpdateCounter = ValueNotifier<int>(0);
  bool _permissionAskedThisSession = false;
  // True once Android holds the planner reminders, so the app must not alert twice.
  bool _phoneHasReminders = false;
  Timer? _syncDebounce;
  Timer? _inAppReminderTimer;

  Future<void> init() async {
    LocalDbService.onPlannerChanged = () {
      _syncDebounce?.cancel();
      _syncDebounce = Timer(const Duration(milliseconds: 500), () async {
        await syncScheduledReminders();
        await scheduleInAppFollowupCheck();
      });
    };
    await syncScheduledReminders();
    await scheduleInAppFollowupCheck();
    final items = await getNotifications();
    unreadCount.value = items.where((i) => !i.read).length;
  }

  /// Schedules an in-app timer for the next upcoming reminder or custom follow-up
  /// so it fires immediately even while the app is open.
  Future<void> scheduleInAppFollowupCheck() async {
    _inAppReminderTimer?.cancel();
    try {
      final db = LocalDbService();
      final now = DateTime.now();
      final reminders = planReminders(
        now: now,
        sections: await db.getPlannerSections(),
        routines: await db.getPlannerRoutines(),
        datedTodos: await db.getPlannerDatedTodos(),
        logs: await db.getPlannerLogs(),
        assistantState: await db.getAssistantState(),
        days: 2,
        limit: 20,
      );
      if (reminders.isEmpty) return;
      final nextAt = reminders.first.at;
      final delay = nextAt.difference(now) + const Duration(seconds: 1);
      if (delay.isNegative || delay.inHours > 24) return;
      _inAppReminderTimer = Timer(delay, () async {
        await checkAndFirePlannerReminders();
        await scheduleInAppFollowupCheck();
      });
    } catch (_) {}
  }

  Future<bool> requestPermissionIfNeeded() async {
    if (kIsWeb || !Platform.isAndroid) return true;
    try {
      final has = await _channel.invokeMethod<bool>('hasNotificationPermission') ?? true;
      if (has) return true;
      if (_permissionAskedThisSession) return false;
      _permissionAskedThisSession = true;
      return await _channel.invokeMethod<bool>('requestNotificationPermission') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Hands the upcoming reminders to Android so they fire with the app closed.
  Future<void> syncScheduledReminders() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      final db = LocalDbService();
      final reminders = planReminders(
        now: DateTime.now(),
        sections: await db.getPlannerSections(),
        routines: await db.getPlannerRoutines(),
        datedTodos: await db.getPlannerDatedTodos(),
        logs: await db.getPlannerLogs(),
        assistantState: await db.getAssistantState(),
      );
      await _channel.invokeMethod('scheduleReminders', {
        'items': reminders.map((r) => r.toJson()).toList(),
      });
      _phoneHasReminders = true;
    } catch (e) {
      _phoneHasReminders = false;
      debugPrint('Could not schedule reminders: $e');
    }
  }

  Future<List<AppNotificationItem>> getNotifications() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kNotifsKey);
    if (raw == null || raw.isEmpty) return [];
    final decoded = jsonDecode(raw) as List<dynamic>;
    return decoded
        .map((e) => AppNotificationItem.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<void> _saveNotifications(List<AppNotificationItem> items) async {
    final prefs = await SharedPreferences.getInstance();
    final trimmed = items.take(50).toList();
    await prefs.setString(_kNotifsKey, jsonEncode(trimmed.map((e) => e.toJson()).toList()));
    unreadCount.value = trimmed.where((i) => !i.read).length;
  }

  Future<void> markAllRead() async {
    final items = await getNotifications();
    final updated = items
        .map((i) => AppNotificationItem(
              id: i.id,
              title: i.title,
              body: i.body,
              category: i.category,
              createdAt: i.createdAt,
              read: true,
            ))
        .toList();
    await _saveNotifications(updated);
  }

  Future<void> clearAll() async {
    await _saveNotifications([]);
  }

  Future<void> notify({
    required String title,
    required String body,
    String category = 'transaction',
    String? dailyDedupeKey,
    bool systemAlert = true,
  }) async {
    if (dailyDedupeKey != null) {
      final prefs = await SharedPreferences.getInstance();
      final today = DateFormat('yyyy-MM-dd').format(DateTime.now());
      final fullKey = '$today::$dailyDedupeKey';
      final rawSet = prefs.getStringList(_kAlertedDailyKey) ?? [];
      if (rawSet.contains(fullKey)) return;
      final kept = rawSet.where((k) => k.startsWith('$today::')).toList()..add(fullKey);
      await prefs.setStringList(_kAlertedDailyKey, kept);
    }

    final items = await getNotifications();
    items.insert(
      0,
      AppNotificationItem(
        id: 'notif_${DateTime.now().microsecondsSinceEpoch}',
        title: title,
        body: body,
        category: category,
        createdAt: DateTime.now().toIso8601String(),
      ),
    );
    await _saveNotifications(items);

    if (systemAlert && !kIsWeb && Platform.isAndroid) {
      try {
        await _channel.invokeMethod('showNotification', {
          'id': DateTime.now().millisecondsSinceEpoch % 100000,
          'title': title,
          'body': body,
          'channelId': 'minimee_finance',
          'channelName': 'Money Tracker Alerts',
        });
      } catch (_) {}
    }
  }

  /// Checks category-based and per-task planner notification timers for today
  /// and fires daily-deduplicated notifications once the scheduled HH:mm arrives.
  Future<void> checkAndFirePlannerReminders() async {
    final db = LocalDbService();
    final now = DateTime.now();
    final todayStr = DateFormat('yyyy-MM-dd').format(now);
    final nowHm =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';

    const weekdayMap = {
      DateTime.monday: 'monday',
      DateTime.tuesday: 'tuesday',
      DateTime.wednesday: 'wednesday',
      DateTime.thursday: 'thursday',
      DateTime.friday: 'friday',
      DateTime.saturday: 'saturday',
      DateTime.sunday: 'sunday',
    };
    final todayDayId = weekdayMap[now.weekday] ?? 'monday';

    final sections = await db.getPlannerSections();
    final routines = await db.getPlannerRoutines();
    final datedTodos = await db.getPlannerDatedTodos();
    final logs = await db.getPlannerLogs();

    bool isDueNow(String? hhmm) {
      if (hhmm == null || hhmm.trim().isEmpty) return false;
      final parts = hhmm.split(':');
      if (parts.length != 2) return false;
      final h = int.tryParse(parts[0]);
      final m = int.tryParse(parts[1]);
      if (h == null || m == null) return false;
      final scheduled = DateTime(now.year, now.month, now.day, h, m);
      final diffMins = now.difference(scheduled).inMinutes;
      return diffMins >= 0 && diffMins <= 60;
    }

    // 1. Category-based timers
    for (final sec in sections) {
      if (!sec.notifyEnabled || !isDueNow(sec.notifyTime)) continue;
      final secRoutines = routines.where((r) {
        if (r.sectionId != sec.id) return false;
        final sched = r.schedule[todayDayId];
        if (sched != null && sched.isOff) return false;
        return logs['${todayStr}_routine_${r.id}'] != true;
      }).toList();
      final secDated = datedTodos.where((d) {
        if (d.sectionId != sec.id) return false;
        if (d.startDate.compareTo(todayStr) > 0 || todayStr.compareTo(d.endDate) > 0) {
          return false;
        }
        return logs['${todayStr}_dated_${d.id}'] != true;
      }).toList();

      final pendingCount = secRoutines.length + secDated.length;
      if (pendingCount > 0) {
        await notify(
          title: '${sec.name} Reminder (${sec.notifyTime})',
          body: 'You have $pendingCount pending task(s) in ${sec.name} ($nowHm).',
          category: 'todo_category',
          dailyDedupeKey: 'planner_sec_${sec.id}_${sec.notifyTime}',
          systemAlert: !_phoneHasReminders,
        );
      }
    }

    // 2. Per-task routine timers
    for (final r in routines) {
      if (!r.notifyEnabled || !isDueNow(r.notifyTime)) continue;
      final sched = r.schedule[todayDayId];
      if (sched != null && sched.isOff) continue;
      if (logs['${todayStr}_routine_${r.id}'] == true) continue;
      await notify(
        title: '${r.icon} ${r.category} (${r.notifyTime})',
        body: sched?.text.isNotEmpty == true ? sched!.text : 'Time for your scheduled routine!',
        category: 'todo_task',
        dailyDedupeKey: 'planner_routine_${r.id}_${r.notifyTime}',
        systemAlert: !_phoneHasReminders,
      );
    }

    // 3. Per-task dated to-do timers
    for (final d in datedTodos) {
      if (!d.notifyEnabled || !isDueNow(d.notifyTime)) continue;
      if (d.startDate.compareTo(todayStr) > 0 || todayStr.compareTo(d.endDate) > 0) {
        continue;
      }
      if (logs['${todayStr}_dated_${d.id}'] == true) continue;
      await notify(
        title: '📅 ${d.title} (${d.notifyTime})',
        body: d.note?.isNotEmpty == true ? d.note! : 'Scheduled To-Do reminder.',
        category: 'todo_task',
        dailyDedupeKey: 'planner_dated_${d.id}_${d.notifyTime}',
        systemAlert: !_phoneHasReminders,
      );
    }

    await checkAndFireAssistantMonitor();
  }

  /// Proactive personal assistant monitor:
  /// 1. Daily morning briefing (07:00 - 11:59)
  /// 2. Evening completion check-in (18:00 - 20:59)
  /// 3. User-scheduled follow-up / night come-back (e.g. "come back at 10 PM")
  Future<void> checkAndFireAssistantMonitor() async {
    final db = LocalDbService();
    final now = DateTime.now();
    final todayStr = DateFormat('yyyy-MM-dd').format(now);
    const weekdayMap = {
      DateTime.monday: 'monday',
      DateTime.tuesday: 'tuesday',
      DateTime.wednesday: 'wednesday',
      DateTime.thursday: 'thursday',
      DateTime.friday: 'friday',
      DateTime.saturday: 'saturday',
      DateTime.sunday: 'sunday',
    };
    final todayDayId = weekdayMap[now.weekday] ?? 'monday';

    final state = await db.getAssistantState();
    final routines = await db.getPlannerRoutines();
    final datedTodos = await db.getPlannerDatedTodos();
    final logs = await db.getPlannerLogs();

    final activeRoutines = routines.where((r) {
      final sched = r.schedule[todayDayId];
      return sched == null || !sched.isOff;
    }).toList();

    final activeDated = datedTodos.where((d) {
      return d.startDate.compareTo(todayStr) <= 0 && todayStr.compareTo(d.endDate) <= 0;
    }).toList();

    final pendingRoutines = activeRoutines
        .where((r) => logs['${todayStr}_routine_${r.id}'] != true)
        .toList();
    final pendingDated = activeDated
        .where((d) => logs['${todayStr}_dated_${d.id}'] != true)
        .toList();

    final totalToday = activeRoutines.length + activeDated.length;
    final pendingTotal = pendingRoutines.length + pendingDated.length;
    final completedTotal = totalToday - pendingTotal;

    List<String> pendingLines() {
      final lines = <String>[];
      for (final r in pendingRoutines.take(8)) {
        lines.add('• ${r.icon} ${r.category}');
      }
      for (final d in pendingDated.take(8)) {
        lines.add('• 📅 ${d.title}');
      }
      if (pendingTotal > lines.length) {
        lines.add('• ...and ${pendingTotal - lines.length} more');
      }
      return lines;
    }

    Future<void> postAssistantCheckIn(String title, String notifBody, String chatMsg, String dedupeKey) async {
      await db.appendTodoChatMessage({
        'role': 'assistant',
        'content': chatMsg,
        'created_at': now.toIso8601String(),
      });
      todoChatUpdateCounter.value++;
      await notify(
        title: title,
        body: notifBody,
        category: 'assistant_monitor',
        dailyDedupeKey: dedupeKey,
        systemAlert: !_phoneHasReminders,
      );
    }

    // 1. Morning briefing (07:00 - 11:59)
    if (now.hour >= 7 && now.hour < 12 && state['morning_briefing_date'] != todayStr) {
      await db.updateAssistantState({'morning_briefing_date': todayStr});
      final preview = <String>[
        ...activeRoutines.take(6).map((r) => '• ${r.icon} ${r.category}'),
        ...activeDated.take(6).map((d) => '• 📅 ${d.title}'),
      ];
      final chatMsg = totalToday == 0
          ? "Good morning! ☀️ You don't have any tasks scheduled for today yet. Let me know what needs to get done and I'll organize it for you!"
          : "Good morning! ☀️ Here's your plan for today ($totalToday item${totalToday == 1 ? '' : 's'}):\n${preview.join('\n')}${totalToday > preview.length ? '\n• ...and ${totalToday - preview.length} more' : ''}\n\nTell me if anything else has to be done today!";
      await postAssistantCheckIn(
        '☀️ Good Morning! Today\'s Plan',
        totalToday == 0
            ? 'Your day is open — tell Blue what you want to get done today.'
            : 'You have $totalToday task(s) lined up for today. Tap to review with Blue.',
        chatMsg,
        'assistant_morning_$todayStr',
      );
    }

    // 2. Evening monitor check-in (18:00 - 20:59)
    if (now.hour >= 18 && now.hour < 21 && state['evening_checkin_date'] != todayStr && totalToday > 0) {
      await db.updateAssistantState({'evening_checkin_date': todayStr});
      final chatMsg = pendingTotal == 0
          ? "Evening check-in! 🌟 Amazing job — you've finished all $totalToday task(s) for today! Anything else you want to add or plan for tomorrow?"
          : "Hey! Evening check-in 🌆 — you've completed $completedTotal of $totalToday tasks today.\n\nStill pending:\n${pendingLines().join('\n')}\n\nDid you finish any of these? Or tell me to reschedule them or come back again tonight!";
      await postAssistantCheckIn(
        '🌆 Evening Check-in',
        pendingTotal == 0
            ? 'All $totalToday tasks done today!'
            : '$completedTotal/$totalToday done — $pendingTotal still pending. Check in with Blue.',
        chatMsg,
        'assistant_evening_$todayStr',
      );
    }

    // 3. Scheduled follow-up / night come-back
    final followupRaw = state['followup_at']?.toString();
    if (followupRaw != null && followupRaw.isNotEmpty) {
      final targetDt = DateTime.tryParse(followupRaw);
      if (targetDt != null && !now.isBefore(targetDt)) {
        final reason = state['followup_reason']?.toString() ?? 'Follow-up check-in';
        await db.updateAssistantState({'followup_at': null, 'followup_reason': null});
        final chatMsg = pendingTotal == 0
            ? "Hey, I'm back as promised! 🌙 Looks like you wrapped up all your tasks for today. Ready to plan tomorrow?"
            : "Hey, I'm back as promised! 🌙 ($reason)\n\nYou still have $pendingTotal pending task(s):\n${pendingLines().join('\n')}\n\nHave you done any of these, or should I reschedule them to tomorrow for you?";
        await postAssistantCheckIn(
          '🌙 Blue Check-in',
          pendingTotal == 0
              ? 'All tasks done for today!'
              : '$pendingTotal pending task(s) left — tap to update or reschedule.',
          chatMsg,
          'assistant_followup_${targetDt.millisecondsSinceEpoch}',
        );
      }
    }
  }
}
