class BudgetModel {
  final String id;
  final String category;
  final double monthlyLimit;
  final double spentAmount;
  final String month;
  final double alertThreshold;
  final double utilizationPercentage;
  final bool isApproaching;
  final bool isExceeded;

  BudgetModel({
    required this.id,
    required this.category,
    required this.monthlyLimit,
    this.spentAmount = 0.0,
    required this.month,
    this.alertThreshold = 0.8,
    this.utilizationPercentage = 0.0,
    this.isApproaching = false,
    this.isExceeded = false,
  });

  factory BudgetModel.fromJson(Map<String, dynamic> json) {
    final limit = (json['monthly_limit'] as num?)?.toDouble() ?? 1.0;
    final spent = (json['spent_amount'] as num?)?.toDouble() ?? 0.0;
    final threshold = (json['alert_threshold'] as num?)?.toDouble() ?? 0.8;
    final pct = (json['utilization_percentage'] as num?)?.toDouble() ?? (limit > 0 ? (spent / limit) * 100 : 0.0);

    return BudgetModel(
      id: json['id'] ?? '',
      category: json['category'] ?? 'Other',
      monthlyLimit: limit,
      spentAmount: spent,
      month: json['month'] ?? '',
      alertThreshold: threshold,
      utilizationPercentage: pct,
      isApproaching: json['is_approaching'] ?? (spent / limit >= threshold),
      isExceeded: json['is_exceeded'] ?? (spent > limit),
    );
  }

  double get remaining => (monthlyLimit - spentAmount).clamp(0.0, double.infinity);
  double get progress => (monthlyLimit > 0 ? (spentAmount / monthlyLimit) : 0.0).clamp(0.0, 1.0);
}
