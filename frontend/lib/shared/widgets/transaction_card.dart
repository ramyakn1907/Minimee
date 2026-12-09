import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../core/theme/app_colors.dart';
import '../models/transaction_model.dart';

class TransactionCard extends StatelessWidget {
  final TransactionModel transaction;
  final VoidCallback? onTap;
  final VoidCallback? onDelete;
  final Function(String direction)? onMarkReturn;
  final VoidCallback? onSettleReturn;

  const TransactionCard({
    super.key,
    required this.transaction,
    this.onTap,
    this.onDelete,
    this.onMarkReturn,
    this.onSettleReturn,
  });

  @override
  Widget build(BuildContext context) {
    final currencyFormat = NumberFormat.currency(symbol: '₹', decimalDigits: 0);
    final isIncome = transaction.isIncome;
    final isTransfer = transaction.isTransfer;
    final isPending = transaction.isPendingClarification;
    final hasReturn = transaction.returnDirection != 'none';

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isPending
              ? AppColors.warning
              : (transaction.isReturnPending ? AppColors.primary.withOpacity(0.5) : AppColors.border),
          width: isPending ? 1.5 : 1.0,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: isPending
                      ? AppColors.warningBackground
                      : (isTransfer
                          ? AppColors.primaryContainer
                          : (isIncome ? AppColors.incomeBackground : AppColors.surfaceVariant)),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  isPending
                      ? Icons.help_outline_rounded
                      : (isTransfer ? Icons.swap_horiz_rounded : _getCategoryIcon(transaction.category)),
                  color: isPending
                      ? AppColors.warning
                      : (isTransfer
                          ? AppColors.primary
                          : (isIncome ? AppColors.income : AppColors.primary)),
                  size: 22,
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
                            transaction.merchant,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textPrimary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (transaction.accountName != null && transaction.accountName!.isNotEmpty) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: AppColors.primaryContainer,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              transaction.accountName!,
                              style: const TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: AppColors.primary,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            transaction.categoryDisplay,
                            style: TextStyle(
                              fontSize: 12,
                              color: transaction.allCategories.isEmpty ? AppColors.warning : AppColors.textSecondary,
                              fontWeight: transaction.allCategories.isEmpty ? FontWeight.w600 : FontWeight.w400,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 6),
                        const Text('•', style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
                        const SizedBox(width: 6),
                        Text(
                          transaction.date,
                          style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                        ),
                      ],
                    ),
                    if (transaction.reason != null && transaction.reason!.trim().isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        'Reason: ${transaction.reason}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11.5, color: AppColors.textSecondary),
                      ),
                    ],
                    if (hasReturn) ...[
                      const SizedBox(height: 5),
                      _buildReturnBadge(currencyFormat),
                    ],
                    if (transaction.splits.isNotEmpty) ...[
                      const SizedBox(height: 5),
                      Wrap(
                        spacing: 4,
                        runSpacing: 4,
                        children: transaction.splits.map((sp) {
                          final retTag = sp.returnDirection == 'to_return'
                              ? ' • Return'
                              : (sp.returnDirection == 'to_receive' ? ' • Receive' : '');
                          final catTag = sp.category.isNotEmpty ? ' (${sp.category})' : '';
                          return Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: AppColors.primaryContainer.withValues(alpha: 0.6),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              '${sp.person} ${currencyFormat.format(sp.amount)}$catTag$retTag',
                              style: const TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                color: AppColors.primaryDark,
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ],
                  ],
                ),
              ),

              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '${isTransfer ? '⇄' : (isIncome ? '+' : '-')}${currencyFormat.format(transaction.amount)}',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: isPending
                          ? AppColors.warning
                          : (isTransfer
                              ? AppColors.primary
                              : (isIncome ? AppColors.income : AppColors.textPrimary)),
                    ),
                  ),
                  const SizedBox(height: 3),
                  if (transaction.accountBalanceAfter != null)
                    Text(
                      'Bal: ${currencyFormat.format(transaction.accountBalanceAfter)}',
                      style: const TextStyle(fontSize: 10.5, color: AppColors.textSecondary, fontWeight: FontWeight.w500),
                    )
                  else
                    Text(
                      isPending ? 'Needs review' : transaction.paymentMethod,
                      style: TextStyle(
                        fontSize: 11,
                        color: isPending ? AppColors.warning : AppColors.textMuted,
                        fontWeight: isPending ? FontWeight.w600 : FontWeight.w400,
                      ),
                    ),
                  if (onMarkReturn != null || onSettleReturn != null || onDelete != null)
                    PopupMenuButton<String>(
                      padding: EdgeInsets.zero,
                      icon: const Icon(Icons.more_horiz, size: 18, color: AppColors.textMuted),
                      onSelected: (val) {
                        if (val == 'edit' && onTap != null) onTap!();
                        if (val == 'to_receive' && onMarkReturn != null) onMarkReturn!('to_receive');
                        if (val == 'to_return' && onMarkReturn != null) onMarkReturn!('to_return');
                        if (val == 'clear_return' && onMarkReturn != null) onMarkReturn!('none');
                        if (val == 'settle' && onSettleReturn != null) onSettleReturn!();
                        if (val == 'delete' && onDelete != null) onDelete!();
                      },
                      itemBuilder: (_) => [
                        const PopupMenuItem(value: 'edit', child: Text('Edit Details')),
                        if (transaction.isReturnPending && onSettleReturn != null)
                          const PopupMenuItem(value: 'settle', child: Text('Record Full/Partial Return')),
                        const PopupMenuItem(value: 'to_receive', child: Text('Mark: Has to be returned to me')),
                        const PopupMenuItem(value: 'to_return', child: Text('Mark: I have to return this')),
                        if (hasReturn)
                          const PopupMenuItem(value: 'clear_return', child: Text('Clear Return Mark')),
                        if (onDelete != null)
                          const PopupMenuItem(
                            value: 'delete',
                            child: Text('Delete', style: TextStyle(color: AppColors.expense)),
                          ),
                      ],
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildReturnBadge(NumberFormat fmt) {
    final isToReceive = transaction.returnDirection == 'to_receive';
    final status = transaction.returnStatus;
    final rem = transaction.remainingReturnAmount;
    final Color bg = status == 'settled'
        ? AppColors.incomeBackground
        : (isToReceive ? AppColors.primaryContainer : AppColors.warningBackground);
    final Color fg = status == 'settled'
        ? AppColors.income
        : (isToReceive ? AppColors.primary : AppColors.warning);

    String label;
    if (status == 'settled') {
      label = isToReceive ? 'Returned to you ✓' : 'You returned ✓';
    } else if (status == 'partial') {
      label = isToReceive
          ? 'To Receive: ${fmt.format(rem)} left (${fmt.format(transaction.returnedAmount)} returned)'
          : 'To Return: ${fmt.format(rem)} left (${fmt.format(transaction.returnedAmount)} paid)';
    } else {
      label = isToReceive ? 'To Receive: ${fmt.format(rem)}' : 'To Return: ${fmt.format(rem)}';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(6)),
      child: Text(
        label,
        style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: fg),
      ),
    );
  }

  IconData _getCategoryIcon(String category) {
    switch (category.toLowerCase()) {
      case 'food':
        return Icons.restaurant_rounded;
      case 'shopping':
        return Icons.shopping_bag_outlined;
      case 'bills':
        return Icons.receipt_long_rounded;
      case 'travel':
        return Icons.directions_car_filled_rounded;
      case 'entertainment':
        return Icons.movie_outlined;
      case 'health':
        return Icons.medical_services_outlined;
      case 'salary':
        return Icons.payments_rounded;
      case 'investment':
        return Icons.trending_up_rounded;
      case 'emi':
        return Icons.account_balance_wallet_outlined;
      default:
        return Icons.credit_card_rounded;
    }
  }
}
