import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../shared/models/dashboard_model.dart';
import '../../../../shared/widgets/stat_card.dart';
import '../../../../shared/widgets/spending_chart_widget.dart';
import '../../../../shared/widgets/transaction_card.dart';
import '../../../../shared/widgets/clarification_banner.dart';
import '../../../../shared/services/finance_api_service.dart';
import '../chat/screens/confirmation_chat_screen.dart';
import '../transactions/screens/add_transaction_dialog.dart';

class DashboardScreen extends ConsumerStatefulWidget {
  final Function(int tabIndex)? onNavigateTab;

  const DashboardScreen({super.key, this.onNavigateTab});

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> {
  DashboardModel? _dashboard;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadDashboard();
  }

  Future<void> _loadDashboard() async {
    setState(() => _isLoading = true);
    try {
      final data = await ref.read(financeApiServiceProvider).getDashboard();
      setState(() {
        _dashboard = data;
        _isLoading = false;
      });
    } catch (e) {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _handleConfirmClarification(String txnId, String category) async {
    await ref.read(financeApiServiceProvider).clarifyTransaction(
          transactionId: txnId,
          selectedCategory: category,
          action: 'confirm',
        );
    _loadDashboard();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Transaction categorized as $category.')),
    );
  }

  Future<void> _handleRejectClarification(String txnId) async {
    await ref.read(financeApiServiceProvider).clarifyTransaction(
          transactionId: txnId,
          selectedCategory: 'Other',
          action: 'reject',
        );
    _loadDashboard();
  }

  @override
  Widget build(BuildContext context) {
    final currencyFormat = NumberFormat.currency(symbol: '₹', decimalDigits: 0);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Money Handling'),
        actions: [
          IconButton(
            icon: const Icon(Icons.sync_rounded),
            tooltip: 'Refresh Dashboard',
            onPressed: _loadDashboard,
          ),
          IconButton(
            icon: const Icon(Icons.forum_outlined),
            tooltip: 'Clarification Chat',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const ConfirmationChatScreen()),
              ).then((_) => _loadDashboard());
            },
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _loadDashboard,
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                children: [
                  // Month Header
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Monthly Overview (${_dashboard?.currentMonth ?? "Current"})',
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: AppColors.googleDriveGreen.withOpacity(0.12),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.check_circle, size: 12, color: AppColors.googleDriveGreen),
                            SizedBox(width: 4),
                            Text(
                              'Drive Synced',
                              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.googleDriveGreen),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  // Summary Cards Row
                  Row(
                    children: [
                      Expanded(
                        child: StatCard(
                          title: 'Income',
                          amount: currencyFormat.format(_dashboard?.totalIncome ?? 0.0),
                          icon: Icons.arrow_downward_rounded,
                          color: AppColors.income,
                          backgroundColor: AppColors.incomeBackground,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: StatCard(
                          title: 'Expenses',
                          amount: currencyFormat.format(_dashboard?.totalExpenses ?? 0.0),
                          icon: Icons.arrow_upward_rounded,
                          color: AppColors.expense,
                          backgroundColor: AppColors.expenseBackground,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),

                  // Remaining Balance Card
                  StatCard(
                    title: 'Net Remaining Balance',
                    amount: currencyFormat.format(_dashboard?.remainingBalance ?? 0.0),
                    icon: Icons.account_balance_wallet_rounded,
                    color: AppColors.primary,
                    backgroundColor: AppColors.surfaceVariant,
                    subtitle: 'Stored directly in your personal Google Drive',
                  ),

                  // Pending Clarification Section
                  if ((_dashboard?.pendingClarifications ?? []).isNotEmpty) ...[
                    const SizedBox(height: 20),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            const Text(
                              'Pending Clarifications',
                              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: AppColors.warningBackground,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                '${_dashboard!.pendingClarifications.length}',
                                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.warning),
                              ),
                            ),
                          ],
                        ),
                        TextButton(
                          onPressed: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(builder: (_) => const ConfirmationChatScreen()),
                            ).then((_) => _loadDashboard());
                          },
                          child: const Text('Open Chat View'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ..._dashboard!.pendingClarifications.take(2).map(
                          (t) => ClarificationBanner(
                            transaction: t,
                            onConfirm: (cat) => _handleConfirmClarification(t.id, cat),
                            onReject: () => _handleRejectClarification(t.id),
                            onEdit: () {},
                          ),
                        ),
                  ],

                  const SizedBox(height: 20),

                  // Spending Trend Chart
                  SpendingChartWidget(dataPoints: _dashboard?.spendingChart ?? []),

                  // Upcoming EMIs & Recurring Commitments
                  if ((_dashboard?.upcomingCommitments ?? []).isNotEmpty) ...[
                    const SizedBox(height: 20),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Upcoming Commitments',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                        ),
                        TextButton(
                          onPressed: () => widget.onNavigateTab?.call(3), // Recurring tab
                          child: const Text('View All'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ..._dashboard!.upcomingCommitments.take(3).map((r) => Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          decoration: BoxDecoration(
                            color: AppColors.surface,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: AppColors.border),
                          ),
                          child: Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: AppColors.surfaceVariant,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: const Icon(Icons.event_repeat_rounded, size: 18, color: AppColors.primary),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(r.name, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                                    Text('Due on Day ${r.dueDay} • ${r.category}', style: const TextStyle(fontSize: 11, color: AppColors.textMuted)),
                                  ],
                                ),
                              ),
                              Text(
                                currencyFormat.format(r.amount),
                                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                              ),
                            ],
                          ),
                        )),
                  ],

                  // Recent Transactions
                  const SizedBox(height: 20),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Recent Transactions',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                      ),
                      TextButton(
                        onPressed: () => widget.onNavigateTab?.call(1), // Transactions tab
                        child: const Text('View All'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if ((_dashboard?.recentTransactions ?? []).isEmpty)
                    Container(
                      padding: const EdgeInsets.all(24),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: const Column(
                        children: [
                          Icon(Icons.receipt_long_outlined, size: 36, color: AppColors.textMuted),
                          SizedBox(height: 8),
                          Text('No transactions found in this month yet'),
                        ],
                      ),
                    )
                  else
                    ..._dashboard!.recentTransactions.take(5).map((t) => TransactionCard(transaction: t)),

                  const SizedBox(height: 32),
                ],
              ),
            ),
      floatingActionButton: FloatingActionButton(
        onPressed: () {
          showModalBottomSheet(
            context: context,
            isScrollControlled: true,
            builder: (_) => const AddTransactionDialog(),
          ).then((_) => _loadDashboard());
        },
        backgroundColor: AppColors.primary,
        child: const Icon(Icons.add, color: Colors.white),
      ),
    );
  }
}
