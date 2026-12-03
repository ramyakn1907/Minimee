import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart';
import '../models/transaction_model.dart';

class ClarificationBanner extends StatelessWidget {
  final TransactionModel transaction;
  final Function(String category) onConfirm;
  final VoidCallback onReject;
  final VoidCallback onEdit;

  const ClarificationBanner({
    super.key,
    required this.transaction,
    required this.onConfirm,
    required this.onReject,
    required this.onEdit,
  });

  @override
  Widget build(BuildContext context) {
    final question = transaction.clarificationQuestion ??
        '₹${transaction.amount.toStringAsFixed(0)} spent at ${transaction.merchant}. Should I categorize this as ${transaction.category}?';

    final categories = transaction.suggestedCategories.isNotEmpty
        ? transaction.suggestedCategories
        : ['Food', 'Shopping', 'Bills', 'Travel', 'Other'];

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.warning.withOpacity(0.4), width: 1.5),
        boxShadow: [
          BoxShadow(
            color: AppColors.warning.withOpacity(0.06),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: AppColors.warningBackground,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(Icons.help_outline_rounded, color: AppColors.warning, size: 18),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'Transaction Clarification',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: AppColors.warningBackground,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  'Score: ${(transaction.confidenceScore * 100).toInt()}%',
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.warning),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            question,
            style: const TextStyle(
              fontSize: 14,
              color: AppColors.textPrimary,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 14),

          // Category Quick-Selection Chips
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: categories.map((cat) {
              final isDefault = cat.toLowerCase() == transaction.category.toLowerCase();
              return InkWell(
                onTap: () => onConfirm(cat),
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: isDefault ? AppColors.primary : AppColors.surfaceVariant,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    cat,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: isDefault ? Colors.white : AppColors.textPrimary,
                    ),
                  ),
                ),
              );
            }).toList(),
          ),

          const SizedBox(height: 14),
          const Divider(),
          const SizedBox(height: 8),

          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton.icon(
                onPressed: onEdit,
                icon: const Icon(Icons.edit_outlined, size: 16),
                label: const Text('Edit Details'),
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.textSecondary,
                  textStyle: const TextStyle(fontSize: 13),
                ),
              ),
              const SizedBox(width: 8),
              TextButton(
                onPressed: onReject,
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.expense,
                  textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
                child: const Text('Not My Transaction'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
