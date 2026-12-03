import 'transaction_model.dart';
import 'budget_model.dart';
import 'recurring_model.dart';

class DashboardModel {
  final String currentMonth;
  final String currency;
  final double totalIncome;
  final double totalExpenses;
  final double remainingBalance;
  final Map<String, double> categorySpending;
  final List<Map<String, dynamic>> spendingChart;
  final List<TransactionModel> recentTransactions;
  final List<TransactionModel> pendingClarifications;
  final int pendingCount;
  final List<BudgetModel> budgets;
  final List<RecurringModel> upcomingCommitments;

  DashboardModel({
    required this.currentMonth,
    this.currency = 'INR',
    required this.totalIncome,
    required this.totalExpenses,
    required this.remainingBalance,
    required this.categorySpending,
    required this.spendingChart,
    required this.recentTransactions,
    required this.pendingClarifications,
    required this.pendingCount,
    required this.budgets,
    required this.upcomingCommitments,
  });

  factory DashboardModel.fromJson(Map<String, dynamic> json) {
    final catSpending = <String, double>{};
    if (json['category_spending'] is Map) {
      (json['category_spending'] as Map).forEach((k, v) {
        catSpending[k.toString()] = (v as num).toDouble();
      });
    }

    final chartPoints = <Map<String, dynamic>>[];
    if (json['spending_chart'] is List) {
      for (final p in json['spending_chart']) {
        if (p is Map<String, dynamic>) {
          chartPoints.add(p);
        }
      }
    }

    final recentList = (json['recent_transactions'] as List<dynamic>?)
            ?.map((e) => TransactionModel.fromJson(e as Map<String, dynamic>))
            .toList() ??
        [];

    final pendingList = (json['pending_clarifications'] as List<dynamic>?)
            ?.map((e) => TransactionModel.fromJson(e as Map<String, dynamic>))
            .toList() ??
        (json['pending_transactions'] as List<dynamic>?)
            ?.map((e) => TransactionModel.fromJson(e as Map<String, dynamic>))
            .toList() ??
        [];

    final budgetList = (json['budgets'] as List<dynamic>?)
            ?.map((e) => BudgetModel.fromJson(e as Map<String, dynamic>))
            .toList() ??
        [];

    final upcomingList = (json['upcoming_commitments'] as List<dynamic>?)
            ?.map((e) => RecurringModel.fromJson(e as Map<String, dynamic>))
            .toList() ??
        [];

    return DashboardModel(
      currentMonth: json['current_month'] ?? '',
      currency: json['currency'] ?? 'INR',
      totalIncome: (json['total_income'] as num?)?.toDouble() ?? 0.0,
      totalExpenses: (json['total_expenses'] as num?)?.toDouble() ??
          (json['total_expense'] as num?)?.toDouble() ??
          0.0,
      remainingBalance: (json['remaining_balance'] as num?)?.toDouble() ?? 0.0,
      categorySpending: catSpending,
      spendingChart: chartPoints,
      recentTransactions: recentList,
      pendingClarifications: pendingList,
      pendingCount: json['pending_count'] ?? pendingList.length,
      budgets: budgetList,
      upcomingCommitments: upcomingList,
    );
  }
}
