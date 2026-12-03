import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../core/theme/app_colors.dart';
import '../models/transaction_model.dart';

class ClarificationBanner extends StatelessWidget {
  final TransactionModel transaction;
  final List<String> availableCategories;
  final Function(String category)? onConfirm;
  final VoidCallback onReject;
  final VoidCallback onEdit;
  final VoidCallback? onAddCategory;

  const ClarificationBanner({
    super.key,
    required this.transaction,
    this.availableCategories = const [],
    this.onConfirm,
    required this.onReject,
    required this.onEdit,
    this.onAddCategory,
  });

  String _formatDateTime() {
    final parsed = DateTime.tryParse(transaction.date);
    if (parsed != null) {
      final dateStr = DateFormat('dd MMM yyyy').format(parsed.toLocal());
      if (transaction.time != null && transaction.time!.trim().isNotEmpty) {
        return '$dateStr • ${transaction.time!.trim()}';
      }
      if (transaction.date.contains('T')) {
        return DateFormat('dd MMM yyyy • hh:mm a').format(parsed.toLocal());
      }
      return dateStr;
    }
    if (transaction.time != null && transaction.time!.trim().isNotEmpty) {
      return '${transaction.date} • ${transaction.time!.trim()}';
    }
    return transaction.date;
  }

  @override
  Widget build(BuildContext context) {
    final bankName = (transaction.accountName != null && transaction.accountName!.trim().isNotEmpty)
        ? transaction.accountName!.trim()
        : 'Bank';
    final hasDecimals = transaction.amount % 1 != 0;
    final formattedAmount = NumberFormat.currency(
      symbol: '₹',
      decimalDigits: hasDecimals ? 2 : 0,
    ).format(transaction.amount);

    return InkWell(
      onTap: onEdit,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.warning.withValues(alpha: 0.4), width: 1.4),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(9),
              decoration: BoxDecoration(
                color: AppColors.warningBackground,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                transaction.isIncome ? Icons.arrow_downward_rounded : Icons.arrow_upward_rounded,
                color: transaction.isIncome ? AppColors.income : AppColors.expense,
                size: 18,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          bankName,
                          style: const TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: AppColors.warningBackground,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          transaction.isIncome ? 'Credit' : 'Debit',
                          style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: AppColors.warning,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    formattedAmount,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _formatDateTime(),
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            TextButton(
              onPressed: onReject,
              style: TextButton.styleFrom(
                foregroundColor: AppColors.expense,
                textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
              ),
              child: const Text('Ignore'),
            ),
          ],
        ),
      ),
    );
  }
}
