import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../shared/models/transaction_model.dart';
import '../../../../shared/services/finance_api_service.dart';

class ConfirmationChatScreen extends ConsumerStatefulWidget {
  const ConfirmationChatScreen({super.key});

  @override
  ConsumerState<ConfirmationChatScreen> createState() => _ConfirmationChatScreenState();
}

class _ConfirmationChatScreenState extends ConsumerState<ConfirmationChatScreen> {
  List<TransactionModel> _pending = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadPending();
  }

  Future<void> _loadPending() async {
    setState(() => _isLoading = true);
    try {
      final list = await ref.read(financeApiServiceProvider).getTransactions(status: 'pending_clarification');
      setState(() {
        _pending = list;
        _isLoading = false;
      });
    } catch (e) {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _resolve(String txnId, String category, {String action = 'confirm'}) async {
    await ref.read(financeApiServiceProvider).clarifyTransaction(
          transactionId: txnId,
          selectedCategory: category,
          action: action,
        );
    _loadPending();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Transaction Clarification Chat'),
        actions: [
          IconButton(icon: const Icon(Icons.refresh_rounded), onPressed: _loadPending),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _pending.isEmpty
              ? Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: AppColors.incomeBackground,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(Icons.done_all_rounded, size: 40, color: AppColors.income),
                      ),
                      const SizedBox(height: 16),
                      const Text(
                        'All caught up!',
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'No ambiguous transactions require your review.',
                        style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
                      ),
                    ],
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: _pending.length,
                  itemBuilder: (ctx, idx) {
                    final txn = _pending[idx];
                    final question = txn.clarificationQuestion ??
                        '₹${txn.amount.toStringAsFixed(0)} was spent at ${txn.merchant}. Should I categorize this as ${txn.category}?';

                    final suggested = txn.suggestedCategories.isNotEmpty
                        ? txn.suggestedCategories
                        : ['Food', 'Shopping', 'Travel', 'Bills', 'Other'];

                    return Container(
                      margin: const EdgeInsets.only(bottom: 16),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Assistant Avatar
                          Container(
                            width: 38,
                            height: 38,
                            decoration: BoxDecoration(
                              color: AppColors.primary,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: const Icon(Icons.smart_toy_outlined, color: Colors.white, size: 20),
                          ),
                          const SizedBox(width: 12),

                          // Assistant Chat Bubble with Options
                          Expanded(
                            child: Container(
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                color: AppColors.surface,
                                borderRadius: const BorderRadius.only(
                                  topRight: Radius.circular(16),
                                  bottomLeft: Radius.circular(16),
                                  bottomRight: Radius.circular(16),
                                ),
                                border: Border.all(color: AppColors.border),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      const Text(
                                        'Finance Assistant',
                                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.primary),
                                      ),
                                      Text(
                                        txn.date,
                                        style: const TextStyle(fontSize: 11, color: AppColors.textMuted),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    question,
                                    style: const TextStyle(fontSize: 14, color: AppColors.textPrimary, height: 1.4),
                                  ),
                                  const SizedBox(height: 14),

                                  // Suggested Choice Chips
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: suggested.map((cat) {
                                      final isDefault = cat.toLowerCase() == txn.category.toLowerCase();
                                      return ActionChip(
                                        backgroundColor: isDefault ? AppColors.primary : AppColors.surfaceVariant,
                                        label: Text(
                                          cat,
                                          style: TextStyle(
                                            color: isDefault ? Colors.white : AppColors.textPrimary,
                                            fontWeight: isDefault ? FontWeight.w700 : FontWeight.w500,
                                          ),
                                        ),
                                        onPressed: () => _resolve(txn.id, cat, action: 'confirm'),
                                      );
                                    }).toList(),
                                  ),

                                  const SizedBox(height: 12),
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.end,
                                    children: [
                                      TextButton(
                                        onPressed: () => _resolve(txn.id, 'Other', action: 'reject'),
                                        style: TextButton.styleFrom(foregroundColor: AppColors.expense),
                                        child: const Text('Not My Transaction'),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
    );
  }
}
