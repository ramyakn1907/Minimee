class TodoItem {
  final String id;
  final String title;
  final String? note;
  final String category; // Personal, Finance, Work, Errands, Health
  final String priority; // low, medium, high
  final String? dueDate; // YYYY-MM-DD
  final bool isCompleted;
  final String createdAt;

  TodoItem({
    required this.id,
    required this.title,
    this.note,
    this.category = 'Personal',
    this.priority = 'medium',
    this.dueDate,
    this.isCompleted = false,
    required this.createdAt,
  });

  TodoItem copyWith({
    String? id,
    String? title,
    String? note,
    String? category,
    String? priority,
    String? dueDate,
    bool? isCompleted,
    String? createdAt,
  }) {
    return TodoItem(
      id: id ?? this.id,
      title: title ?? this.title,
      note: note ?? this.note,
      category: category ?? this.category,
      priority: priority ?? this.priority,
      dueDate: dueDate ?? this.dueDate,
      isCompleted: isCompleted ?? this.isCompleted,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  factory TodoItem.fromJson(Map<String, dynamic> json) {
    return TodoItem(
      id: json['id'] ?? '',
      title: json['title'] ?? '',
      note: json['note'],
      category: json['category'] ?? 'Personal',
      priority: json['priority'] ?? 'medium',
      dueDate: json['due_date'],
      isCompleted: json['is_completed'] == true,
      createdAt: json['created_at'] ?? DateTime.now().toIso8601String(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'note': note,
        'category': category,
        'priority': priority,
        'due_date': dueDate,
        'is_completed': isCompleted,
        'created_at': createdAt,
      };
}
