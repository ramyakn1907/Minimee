import 'package:flutter_test/flutter_test.dart';
import 'package:money_assistant/shared/models/planner_models.dart';

void main() {
  group('extractYouTubeId', () {
    test('extracts from standard watch URL', () {
      expect(
        extractYouTubeId('https://www.youtube.com/watch?v=S7dYZyS4Ao0'),
        'S7dYZyS4Ao0',
      );
    });

    test('extracts from youtu.be short URL', () {
      expect(
        extractYouTubeId('https://youtu.be/S7dYZyS4Ao0?t=10'),
        'S7dYZyS4Ao0',
      );
    });

    test('extracts from shorts URL', () {
      expect(
        extractYouTubeId('https://www.youtube.com/shorts/S7dYZyS4Ao0'),
        'S7dYZyS4Ao0',
      );
    });

    test('accepts raw 11-char ID', () {
      expect(extractYouTubeId('S7dYZyS4Ao0'), 'S7dYZyS4Ao0');
    });

    test('returns empty for invalid input', () {
      expect(extractYouTubeId('not a video'), '');
    });
  });

  group('Planner models JSON roundtrip', () {
    test('RoutineTask roundtrip preserves day schedules and videoId', () {
      const task = RoutineTask(
        id: 'routine_1',
        order: 2,
        category: 'Morning Workout',
        icon: '💪',
        sectionId: 'mrng',
        sectionName: '🌅 Morning',
        timeOfDay: '7:00 AM',
        videoId: 'S7dYZyS4Ao0',
        schedule: {
          'monday': RoutineDaySchedule(text: 'HIIT 20m', status: 'active', videoId: 'S7dYZyS4Ao0'),
          'sunday': RoutineDaySchedule(text: '❌ Rest Day', status: 'off'),
        },
      );

      final parsed = RoutineTask.fromJson(task.toJson());
      expect(parsed.id, 'routine_1');
      expect(parsed.order, 2);
      expect(parsed.category, 'Morning Workout');
      expect(parsed.videoId, 'S7dYZyS4Ao0');
      expect(parsed.schedule['monday']?.isOff, false);
      expect(parsed.schedule['sunday']?.isOff, true);
    });

    test('DatedTodoItem roundtrip preserves date range and note', () {
      const item = DatedTodoItem(
        id: 'dated_1',
        title: 'Exam Prep',
        startDate: '2026-12-01',
        endDate: '2026-12-10',
        sectionId: 'afternoon',
        note: 'Focus on chapters 1-5',
        createdAt: '2026-12-01',
      );

      final parsed = DatedTodoItem.fromJson(item.toJson());
      expect(parsed.id, 'dated_1');
      expect(parsed.startDate, '2026-12-01');
      expect(parsed.endDate, '2026-12-10');
      expect(parsed.note, 'Focus on chapters 1-5');
    });
  });
}
