import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../storage/local_db_service.dart';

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
  bool _permissionAskedThisSession = false;

  Future<void> init() async {
    final items = await getNotifications();
    unreadCount.value = items.where((i) => !i.read).length;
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

    if (!kIsWeb && Platform.isAndroid) {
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
      );
    }
  }
}
