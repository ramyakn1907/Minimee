class PlannerSection {
  final String id;
  final String name;
  final bool notifyEnabled;
  final String? notifyTime; // HH:mm (24h)

  const PlannerSection({
    required this.id,
    required this.name,
    this.notifyEnabled = false,
    this.notifyTime,
  });

  PlannerSection copyWith({
    String? id,
    String? name,
    bool? notifyEnabled,
    String? notifyTime,
    bool clearNotifyTime = false,
  }) {
    return PlannerSection(
      id: id ?? this.id,
      name: name ?? this.name,
      notifyEnabled: notifyEnabled ?? this.notifyEnabled,
      notifyTime: clearNotifyTime ? null : (notifyTime ?? this.notifyTime),
    );
  }

  factory PlannerSection.fromJson(Map<String, dynamic> json) {
    return PlannerSection(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      notifyEnabled: json['notifyEnabled'] == true,
      notifyTime: json['notifyTime']?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'notifyEnabled': notifyEnabled,
        if (notifyTime != null && notifyTime!.isNotEmpty) 'notifyTime': notifyTime,
      };
}

const List<PlannerSection> defaultPlannerSections = [
  PlannerSection(id: 'mrng', name: '🌅 Morning'),
  PlannerSection(id: 'afternoon', name: '🏛 Afternoon'),
  PlannerSection(id: 'eve', name: '🌆 Evening'),
  PlannerSection(id: 'night', name: '🌙 Night'),
];

const List<Map<String, String>> plannerDaysList = [
  {'id': 'monday', 'label': 'Monday', 'short': 'MON'},
  {'id': 'tuesday', 'label': 'Tuesday', 'short': 'TUE'},
  {'id': 'wednesday', 'label': 'Wednesday', 'short': 'WED'},
  {'id': 'thursday', 'label': 'Thursday', 'short': 'THU'},
  {'id': 'friday', 'label': 'Friday', 'short': 'FRI'},
  {'id': 'saturday', 'label': 'Saturday', 'short': 'SAT'},
  {'id': 'sunday', 'label': 'Sunday', 'short': 'SUN'},
];

class RoutineDaySchedule {
  final String text;
  final String status; // 'active' or 'off'
  final String? videoId;
  final String? note;

  const RoutineDaySchedule({
    required this.text,
    this.status = 'active',
    this.videoId,
    this.note,
  });

  bool get isOff =>
      status == 'off' || text.contains('❌') || text.contains('—');

  factory RoutineDaySchedule.fromJson(Map<String, dynamic> json) {
    return RoutineDaySchedule(
      text: (json['text'] ?? '').toString(),
      status: (json['status'] ?? 'active').toString(),
      videoId: json['videoId']?.toString(),
      note: json['note']?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'text': text,
        'status': status,
        if (videoId != null && videoId!.isNotEmpty) 'videoId': videoId,
        if (note != null && note!.isNotEmpty) 'note': note,
      };
}

class RoutineTask {
  final String id;
  final int order;
  final String category; // Task title
  final String icon;
  final String sectionId;
  final String sectionName;
  final String timeOfDay;
  final String? videoId;
  final String? note;
  final bool notifyEnabled;
  final String? notifyTime; // HH:mm (24h)
  final Map<String, RoutineDaySchedule> schedule;

  const RoutineTask({
    required this.id,
    required this.order,
    required this.category,
    this.icon = '🌸',
    required this.sectionId,
    this.sectionName = '',
    this.timeOfDay = 'Daily Routine',
    this.videoId,
    this.note,
    this.notifyEnabled = false,
    this.notifyTime,
    required this.schedule,
  });

  RoutineTask copyWith({
    String? id,
    int? order,
    String? category,
    String? icon,
    String? sectionId,
    String? sectionName,
    String? timeOfDay,
    String? videoId,
    String? note,
    bool? notifyEnabled,
    String? notifyTime,
    bool clearNotifyTime = false,
    Map<String, RoutineDaySchedule>? schedule,
  }) {
    return RoutineTask(
      id: id ?? this.id,
      order: order ?? this.order,
      category: category ?? this.category,
      icon: icon ?? this.icon,
      sectionId: sectionId ?? this.sectionId,
      sectionName: sectionName ?? this.sectionName,
      timeOfDay: timeOfDay ?? this.timeOfDay,
      videoId: videoId ?? this.videoId,
      note: note ?? this.note,
      notifyEnabled: notifyEnabled ?? this.notifyEnabled,
      notifyTime: clearNotifyTime ? null : (notifyTime ?? this.notifyTime),
      schedule: schedule ?? this.schedule,
    );
  }

  factory RoutineTask.fromJson(Map<String, dynamic> json) {
    final rawSched = json['schedule'];
    final Map<String, RoutineDaySchedule> schedMap = {};
    if (rawSched is Map) {
      rawSched.forEach((k, v) {
        if (v is Map) {
          schedMap[k.toString()] =
              RoutineDaySchedule.fromJson(Map<String, dynamic>.from(v));
        }
      });
    }
    return RoutineTask(
      id: (json['id'] ?? '').toString(),
      order: int.tryParse((json['order'] ?? 1).toString()) ?? 1,
      category: (json['category'] ?? '').toString(),
      icon: (json['icon'] ?? '🌸').toString(),
      sectionId: (json['sectionId'] ?? 'mrng').toString(),
      sectionName: (json['sectionName'] ?? '').toString(),
      timeOfDay: (json['timeOfDay'] ?? 'Daily Routine').toString(),
      videoId: json['videoId']?.toString(),
      note: json['note']?.toString(),
      notifyEnabled: json['notifyEnabled'] == true,
      notifyTime: json['notifyTime']?.toString(),
      schedule: schedMap,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'order': order,
        'category': category,
        'icon': icon,
        'sectionId': sectionId,
        'sectionName': sectionName,
        'timeOfDay': timeOfDay,
        if (videoId != null && videoId!.isNotEmpty) 'videoId': videoId,
        if (note != null && note!.isNotEmpty) 'note': note,
        'notifyEnabled': notifyEnabled,
        if (notifyTime != null && notifyTime!.isNotEmpty) 'notifyTime': notifyTime,
        'schedule': schedule.map((k, v) => MapEntry(k, v.toJson())),
      };
}

class DatedTodoItem {
  final String id;
  final String title;
  final String startDate; // YYYY-MM-DD
  final String endDate; // YYYY-MM-DD
  final String sectionId;
  final String? note;
  final String createdAt;
  final bool notifyEnabled;
  final String? notifyTime; // HH:mm (24h)

  const DatedTodoItem({
    required this.id,
    required this.title,
    required this.startDate,
    required this.endDate,
    required this.sectionId,
    this.note,
    required this.createdAt,
    this.notifyEnabled = false,
    this.notifyTime,
  });

  DatedTodoItem copyWith({
    String? id,
    String? title,
    String? startDate,
    String? endDate,
    String? sectionId,
    String? note,
    String? createdAt,
    bool? notifyEnabled,
    String? notifyTime,
    bool clearNotifyTime = false,
  }) {
    return DatedTodoItem(
      id: id ?? this.id,
      title: title ?? this.title,
      startDate: startDate ?? this.startDate,
      endDate: endDate ?? this.endDate,
      sectionId: sectionId ?? this.sectionId,
      note: note ?? this.note,
      createdAt: createdAt ?? this.createdAt,
      notifyEnabled: notifyEnabled ?? this.notifyEnabled,
      notifyTime: clearNotifyTime ? null : (notifyTime ?? this.notifyTime),
    );
  }

  factory DatedTodoItem.fromJson(Map<String, dynamic> json) {
    return DatedTodoItem(
      id: (json['id'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      startDate: (json['startDate'] ?? '').toString(),
      endDate: (json['endDate'] ?? '').toString(),
      sectionId: (json['sectionId'] ?? 'mrng').toString(),
      note: json['note']?.toString(),
      createdAt: (json['createdAt'] ?? '').toString(),
      notifyEnabled: json['notifyEnabled'] == true,
      notifyTime: json['notifyTime']?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'startDate': startDate,
        'endDate': endDate,
        'sectionId': sectionId,
        if (note != null && note!.isNotEmpty) 'note': note,
        'createdAt': createdAt,
        'notifyEnabled': notifyEnabled,
        if (notifyTime != null && notifyTime!.isNotEmpty) 'notifyTime': notifyTime,
      };
}

/// Extracts a YouTube 11-char video ID from a URL or raw ID string.
String extractYouTubeId(String rawInput) {
  final input = rawInput.trim();
  if (input.isEmpty) return '';
  if (RegExp(r'^[a-zA-Z0-9_-]{11}$').hasMatch(input)) return input;

  final patterns = [
    RegExp(r'(?:youtube\.com/watch\?v=|youtu\.be/|youtube\.com/embed/|youtube\.com/shorts/)([a-zA-Z0-9_-]{11})'),
    RegExp(r'[?&]v=([a-zA-Z0-9_-]{11})'),
  ];
  for (final p in patterns) {
    final m = p.firstMatch(input);
    if (m != null && m.groupCount >= 1) {
      return m.group(1) ?? '';
    }
  }
  return '';
}
