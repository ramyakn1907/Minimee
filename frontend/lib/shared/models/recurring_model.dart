class RecurringModel {
  final String id;
  final String name;
  final String category;
  final double amount;
  final String currency;
  final String frequency;
  final int dueDay;
  final String nextDueDate;
  final String? endDate; // yyyy-MM-dd: recurring category is deleted after this date
  final List<String> paidMonths; // yyyy-MM months marked paid/done
  final bool autoPaid;
  final bool isActive;
  final String? accountName;
  final String? notes;

  RecurringModel({
    required this.id,
    required this.name,
    this.category = '',
    required this.amount,
    this.currency = 'INR',
    this.frequency = 'monthly',
    required this.dueDay,
    required this.nextDueDate,
    this.endDate,
    this.paidMonths = const [],
    this.autoPaid = false,
    this.isActive = true,
    this.accountName,
    this.notes,
  });

  bool isMonthPaid(String yyyyMm) => paidMonths.contains(yyyyMm);

  factory RecurringModel.fromJson(Map<String, dynamic> json) {
    return RecurringModel(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? json['title'] ?? 'Recurring Payment').toString(),
      category: (json['category'] ?? '').toString(),
      amount: (json['amount'] as num?)?.toDouble() ?? 0.0,
      currency: (json['currency'] ?? 'INR').toString(),
      frequency: (json['frequency'] ?? 'monthly').toString(),
      dueDay: (json['due_day'] ?? json['due_day_of_month'] ?? 1) as int,
      nextDueDate: (json['next_due_date'] ?? '').toString(),
      endDate: json['end_date']?.toString(),
      paidMonths: (json['paid_months'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      autoPaid: json['auto_paid'] == true,
      isActive: json['is_active'] != false,
      accountName: json['account_name']?.toString(),
      notes: json['notes']?.toString(),
    );
  }
}
