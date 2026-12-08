import 'package:flutter_test/flutter_test.dart';
import 'package:money_assistant/core/services/reminder_planner.dart';
import 'package:money_assistant/shared/models/planner_models.dart';

void main() {
  // Tuesday 8 Dec 2026, 6:00 AM
  final now = DateTime(2026, 12, 8, 6);

  const oilPulling = RoutineTask(
    id: 'r1',
    order: 1,
    category: 'Oil pulling',
    sectionId: 'early',
    notifyEnabled: true,
    notifyTime: '06:30',
    schedule: {
      'tuesday': RoutineDaySchedule(text: '❌ Rest Day', status: 'off'),
      'thursday': RoutineDaySchedule(text: '❌ Rest Day', status: 'off'),
    },
  );

  List<PlannedReminder> plan({Map<String, dynamic> logs = const {}, Map<String, dynamic> state = const {}}) =>
      planReminders(
        now: now,
        sections: const [],
        routines: const [oilPulling],
        datedTodos: const [],
        logs: logs,
        assistantState: state,
        days: 3,
      );

  List<String> keys(List<PlannedReminder> items) => items.map((r) => r.key).toList();

  test('skips off days and schedules future days ahead of time', () {
    final result = keys(plan());
    expect(result, isNot(contains('2026-12-08/routine_r1')));
    expect(result, contains('2026-12-09/routine_r1'));
    expect(result, isNot(contains('2026-12-10/routine_r1')));
  });

  test('drops the reminder once the task is done', () {
    final result = keys(plan(logs: {'2026-12-09_routine_r1': true}));
    expect(result, isNot(contains('2026-12-09/routine_r1')));
  });

  test('includes a requested follow-up', () {
    final result = plan(state: {'followup_at': DateTime(2026, 12, 8, 22).toIso8601String()});
    expect(keys(result), contains('followup'));
  });
}
