import 'package:intl/intl.dart';
import '../../shared/models/planner_models.dart';

/// One notification to hand to the phone ahead of time.
class PlannedReminder {
  final String key;
  final DateTime at;
  final String title;
  final String body;

  const PlannedReminder({required this.key, required this.at, required this.title, required this.body});

  Map<String, dynamic> toJson() => {
        'key': key,
        'at': at.millisecondsSinceEpoch,
        'title': title,
        'body': body,
      };
}

/// Works out every reminder due in the next [days] days, skipping finished and off-day tasks.
List<PlannedReminder> planReminders({
  required DateTime now,
  required List<PlannerSection> sections,
  required List<RoutineTask> routines,
  required List<DatedTodoItem> datedTodos,
  required Map<String, dynamic> logs,
  required Map<String, dynamic> assistantState,
  int days = 14,
  int limit = 200,
}) {
  final out = <PlannedReminder>[];

  for (var i = 0; i < days; i++) {
    final day = DateTime(now.year, now.month, now.day + i);
    final date = DateFormat('yyyy-MM-dd').format(day);
    final dayId = plannerDaysList[day.weekday - 1]['id']!;

    final active = routines.where((r) => !(r.schedule[dayId]?.isOff ?? false)).toList();
    final dated = datedTodos
        .where((d) => d.startDate.compareTo(date) <= 0 && date.compareTo(d.endDate) <= 0)
        .toList();
    final pendingRoutines = active.where((r) => logs['${date}_routine_${r.id}'] != true).toList();
    final pendingDated = dated.where((d) => logs['${date}_dated_${d.id}'] != true).toList();

    void add(String key, String? hhmm, String title, String body) {
      final parts = (hhmm ?? '').split(':');
      if (parts.length != 2) return;
      final h = int.tryParse(parts[0]);
      final m = int.tryParse(parts[1]);
      if (h == null || m == null || h < 0 || h > 23 || m < 0 || m > 59) return;
      final at = DateTime(day.year, day.month, day.day, h, m);
      if (!at.isAfter(now)) return;
      out.add(PlannedReminder(key: '$date/$key', at: at, title: title, body: body));
    }

    for (final sec in sections.where((s) => s.notifyEnabled)) {
      final count = pendingRoutines.where((r) => r.sectionId == sec.id).length +
          pendingDated.where((d) => d.sectionId == sec.id).length;
      if (count == 0) continue;
      add('section_${sec.id}', sec.notifyTime, '${sec.name} Reminder',
          'You have $count pending task(s) in ${sec.name}.');
    }
    for (final r in pendingRoutines.where((r) => r.notifyEnabled)) {
      final text = r.schedule[dayId]?.text ?? '';
      add('routine_${r.id}', r.notifyTime, '${r.icon} ${r.category}',
          text.isNotEmpty ? text : 'Time for your scheduled routine!');
    }
    for (final d in pendingDated.where((d) => d.notifyEnabled)) {
      add('dated_${d.id}', d.notifyTime, '📅 ${d.title}',
          d.note?.isNotEmpty == true ? d.note! : 'Scheduled To-Do reminder.');
    }

    final total = active.length + dated.length;
    if (total == 0) continue;
    final pending = pendingRoutines.length + pendingDated.length;
    add('morning', '07:00', '☀️ Good morning!',
        'You have $total task(s) lined up for today. Tap to review with Blue.');
    add(
      'evening',
      '18:00',
      '🌆 Evening check-in',
      pending == 0 ? 'All $total tasks done today!' : '$pending task(s) still pending. Check in with Blue.',
    );
  }

  final followup = DateTime.tryParse((assistantState['followup_at'] ?? '').toString());
  if (followup != null && followup.isAfter(now)) {
    out.add(PlannedReminder(
      key: 'followup',
      at: followup,
      title: '🌙 Blue check-in',
      body: "I'm back as promised. How did your tasks go?",
    ));
  }

  out.sort((a, b) => a.at.compareTo(b.at));
  return out.take(limit).toList();
}
