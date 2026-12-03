import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart';
import '../models/budget_model.dart';

class BudgetProgressBar extends StatelessWidget {
  final BudgetModel budget;

  const BudgetProgressBar({super.key, required this.budget});

  @override
  Widget build(BuildContext context) {
    final progress = budget.progress;
    final isApproaching = budget.isApproaching;
    final isExceeded = budget.isExceeded;

    Color barColor = AppColors.accent;
    if (isExceeded) {
      barColor = AppColors.expense;
    } else if (isApproaching) {
      barColor = AppColors.warning;
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                budget.category,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textPrimary,
                ),
              ),
              Text(
                '₹${budget.spentAmount.toStringAsFixed(0)} / ₹${budget.monthlyLimit.toStringAsFixed(0)}',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 8,
              backgroundColor: AppColors.surfaceVariant,
              valueColor: AlwaysStoppedAnimation<Color>(barColor),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                isExceeded
                    ? 'Exceeded by ₹${(budget.spentAmount - budget.monthlyLimit).toStringAsFixed(0)}'
                    : 'Remaining: ₹${budget.remaining.toStringAsFixed(0)}',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: isExceeded ? AppColors.expense : AppColors.textSecondary,
                ),
              ),
              Text(
                '${(budget.utilizationPercentage).toStringAsFixed(0)}%',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: barColor,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
