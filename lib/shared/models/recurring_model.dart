class RecurringModel {
  final String id;
  final String name;
  final String category;
  final double amount;
  final String currency;
  final String frequency;
  final int dueDay;
  final String nextDueDate;
  final bool autoPaid;
  final bool isActive;
  final String? accountName;
  final String? notes;

  RecurringModel({
    required this.id,
    required this.name,
    this.category = 'Bills',
    required this.amount,
    this.currency = 'INR',
    this.frequency = 'monthly',
    required this.dueDay,
    required this.nextDueDate,
    this.autoPaid = false,
    this.isActive = true,
    this.accountName,
    this.notes,
  });

  factory RecurringModel.fromJson(Map<String, dynamic> json) {
    return RecurringModel(
      id: json['id'] ?? '',
      name: json['name'] ?? json['title'] ?? 'Recurring Payment',
      category: json['category'] ?? 'Bills',
      amount: (json['amount'] as num?)?.toDouble() ?? 0.0,
      currency: json['currency'] ?? 'INR',
      frequency: json['frequency'] ?? 'monthly',
      dueDay: json['due_day'] ?? json['due_day_of_month'] ?? 1,
      nextDueDate: json['next_due_date'] ?? '',
      autoPaid: json['auto_paid'] ?? false,
      isActive: json['is_active'] ?? true,
      accountName: json['account_name'],
      notes: json['notes'],
    );
  }
}
