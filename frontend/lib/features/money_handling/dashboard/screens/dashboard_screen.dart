import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../shared/models/bank_account_model.dart';
import '../../../../shared/models/dashboard_model.dart';
import '../../../../shared/models/transaction_model.dart';
import '../../../../shared/widgets/stat_card.dart';
import '../../../../shared/widgets/spending_chart_widget.dart';
import '../../../../shared/widgets/transaction_card.dart';
import '../../../../shared/widgets/clarification_banner.dart';
import '../../../../shared/services/finance_api_service.dart';
import '../../chat/screens/confirmation_chat_screen.dart';
import '../../logs/screens/ingestion_logs_screen.dart';
import '../../transactions/screens/add_transaction_dialog.dart';
import '../../../gmail_integration/screens/gmail_allowlist_screen.dart';
import '../../../sms_integration/screens/sms_sync_screen.dart';

class DashboardScreen extends ConsumerStatefulWidget {
  final Function(int tabIndex)? onNavigateTab;

  const DashboardScreen({super.key, this.onNavigateTab});

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> {
  DashboardModel? _dashboard;
  bool _isLoading = true;
  bool _hideBalance = false;

  @override
  void initState() {
    super.initState();
    ref.read(financeApiServiceProvider).syncTick.addListener(_onAutoSyncRefresh);
    _loadDashboard();
  }

  @override
  void dispose() {
    ref.read(financeApiServiceProvider).syncTick.removeListener(_onAutoSyncRefresh);
    super.dispose();
  }

  void _onAutoSyncRefresh() {
    if (mounted) _loadDashboard();
  }

  Future<void> _loadDashboard() async {
    setState(() => _isLoading = true);
    try {
      final data = await ref.read(financeApiServiceProvider).getDashboard();
      if (!mounted) return;
      setState(() {
        _dashboard = data;
        _isLoading = false;
      });
    } catch (e) {
      if (mounted) setState(() => _isLoading = false);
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
          selectedCategory: '',
          action: 'reject',
        );
    _loadDashboard();
  }

  Future<void> _promptAddCategory() async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add Category'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Category Name', hintText: 'e.g. Food, Travel'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () {
              if (ctrl.text.trim().isNotEmpty) Navigator.pop(ctx, ctrl.text.trim());
            },
            child: const Text('Add'),
          ),
        ],
      ),
    );
    if (name != null && name.isNotEmpty) {
      await ref.read(financeApiServiceProvider).addCategory(name);
      _loadDashboard();
    }
  }

  Future<void> _showBankAccountDialog({BankAccountModel? existing}) async {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final balCtrl = TextEditingController(
      text: existing != null ? existing.balance.toStringAsFixed(2) : '0',
    );
    final last4Ctrl = TextEditingController(text: existing?.last4 ?? '');
    bool isCreditCard = existing?.isCreditCard ?? false;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(existing == null ? 'Add Bank Account' : 'Edit ${existing.name}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(labelText: 'Bank / Card Name *', hintText: 'e.g. HDFC, SBI, Axis CC'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: balCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Current Balance', prefixText: '₹ '),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: last4Ctrl,
                keyboardType: TextInputType.number,
                maxLength: 4,
                decoration: const InputDecoration(labelText: 'Last 4 Digits (Optional)', hintText: '1234'),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: isCreditCard,
                onChanged: (v) => setDialogState(() => isCreditCard = v ?? false),
                title: const Text('Credit Card', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                subtitle: const Text('Track separately under Credit Cards total', style: TextStyle(fontSize: 11.5)),
                controlAffinity: ListTileControlAffinity.leading,
              ),
            ],
          ),
          actions: [
            if (existing != null)
              TextButton(
                onPressed: () async {
                  await ref.read(financeApiServiceProvider).deleteBankAccount(existing.id);
                  if (ctx.mounted) Navigator.pop(ctx, true);
                },
                style: TextButton.styleFrom(foregroundColor: AppColors.expense),
                child: const Text('Delete'),
              ),
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                final name = nameCtrl.text.trim();
                if (name.isEmpty) return;
                final bal = double.tryParse(balCtrl.text.trim()) ?? 0.0;
                final last4 = last4Ctrl.text.trim();
                await ref.read(financeApiServiceProvider).upsertBankAccount(
                      id: existing?.id,
                      name: name,
                      balance: bal,
                      accountType: isCreditCard ? 'Credit Card' : 'Savings',
                      last4: last4.isEmpty ? null : last4,
                    );
                if (ctx.mounted) Navigator.pop(ctx, true);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (saved == true) _loadDashboard();
  }

  Future<void> _openEditTransaction(TransactionModel txn) async {
    if (txn.isPendingClarification) {
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => ConfirmationChatScreen(focusTransaction: txn)),
      );
      _loadDashboard();
      return;
    }
    final res = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => AddTransactionDialog(existing: txn),
    );
    if (res == true) _loadDashboard();
  }

  static const _bgLavender = Color(0xFFFAF7F2);
  static const _cardBorder = Color(0xFFEBE3DA);

  @override
  Widget build(BuildContext context) {
    final currencyFormat = NumberFormat.currency(symbol: '₹', decimalDigits: 0);
    final bankAccounts = _dashboard?.bankAccounts ?? [];
    final normalBanks = bankAccounts.where((b) => !b.isCreditCard).toList();
    final creditCards = bankAccounts.where((b) => b.isCreditCard).toList();
    final bankTotal = normalBanks.fold<double>(0.0, (s, b) => s + b.balance);
    final creditCardTotal = creditCards.fold<double>(0.0, (s, b) => s + b.balance);
    final toReceiveTotal = (_dashboard?.pendingReturnsToReceive ?? [])
        .fold<double>(0.0, (s, t) => s + t.remainingReturnAmount);
    final toReturnTotal = (_dashboard?.pendingReturnsToReturn ?? [])
        .fold<double>(0.0, (s, t) => s + t.remainingReturnAmount);
    final totalBalanceText = _hideBalance
        ? '₹ •••••'
        : currencyFormat.format(bankTotal);
    final creditTotalText = _hideBalance
        ? '₹ •••••'
        : currencyFormat.format(creditCardTotal);

    return Scaffold(
      backgroundColor: _bgLavender,
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _loadDashboard,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 110),
                children: [
                  // 1. Hero Total Balance Gradient Card
                  Container(
                    padding: const EdgeInsets.fromLTRB(20, 18, 18, 18),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFFBA8F92), Color(0xFFD2A8AB)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(24),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFFBA8F92).withValues(alpha: 0.28),
                          blurRadius: 18,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Text(
                                    'Bank Total (${normalBanks.length} Banks)',
                                    style: TextStyle(
                                      color: Colors.white.withValues(alpha: 0.92),
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  InkWell(
                                    onTap: () => setState(() => _hideBalance = !_hideBalance),
                                    borderRadius: BorderRadius.circular(12),
                                    child: Padding(
                                      padding: const EdgeInsets.all(2),
                                      child: Icon(
                                        _hideBalance ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                                        color: Colors.white.withValues(alpha: 0.9),
                                        size: 16,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                totalBalanceText,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 32,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.8,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                bankAccounts.isEmpty
                                    ? 'Tap + Add Bank below or map a sender'
                                    : bankAccounts
                                        .map((b) => '${b.name}${b.isCreditCard ? " (CC)" : ""}: ${_hideBalance ? "••••" : currencyFormat.format(b.balance)}')
                                        .join('  |  '),
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.88),
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                ),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              if (creditCards.isNotEmpty) ...[
                                const SizedBox(height: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.2),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Text(
                                    'Credit Cards (${creditCards.length}): $creditTotalText',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        Container(
                          width: 64,
                          height: 64,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.2),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: Colors.white.withValues(alpha: 0.3)),
                          ),
                          child: const Icon(
                            Icons.account_balance_wallet_rounded,
                            color: Colors.white,
                            size: 32,
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 14),

                  // 2. Three Pastel Quick-Action Tiles (Gmail, SMS, Logs)
                  Row(
                    children: [
                      Expanded(
                        child: _buildQuickActionTile(
                          icon: Icons.mail_outline_rounded,
                          label: 'Gmail',
                          bgColor: const Color(0xFFF9EBE2),
                          iconColor: const Color(0xFF9F7376),
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(builder: (_) => const GmailAllowlistScreen()),
                          ).then((_) => _loadDashboard()),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _buildQuickActionTile(
                          icon: Icons.sms_outlined,
                          label: 'SMS',
                          bgColor: const Color(0xFFF9EBE2),
                          iconColor: const Color(0xFF9F7376),
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(builder: (_) => const SmsSyncScreen()),
                          ).then((_) => _loadDashboard()),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _buildQuickActionTile(
                          icon: Icons.history_rounded,
                          label: 'Logs',
                          bgColor: const Color(0xFFFFF8F5),
                          iconColor: const Color(0xFFE07A5F),
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(builder: (_) => const IngestionLogsScreen()),
                          ),
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 14),

                  // 3. Bank Accounts White Card (No bank brand logos)
                  _buildSectionCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Row(
                              children: [
                                Icon(Icons.account_balance_outlined, size: 19, color: Color(0xFF9F7376)),
                                SizedBox(width: 8),
                                Text(
                                  'Bank Accounts',
                                  style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                                ),
                              ],
                            ),
                            InkWell(
                              onTap: () => _showBankAccountDialog(),
                              borderRadius: BorderRadius.circular(20),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF0EDFF),
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: const Text(
                                  '+ Add Bank',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF9F7376),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        if (bankAccounts.isEmpty)
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 8),
                            child: Text(
                              'No bank accounts added yet. Tap + Add Bank to get started.',
                              style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
                            ),
                          )
                        else
                          SizedBox(
                            height: 74,
                            child: ListView.builder(
                              scrollDirection: Axis.horizontal,
                              itemCount: bankAccounts.length,
                              itemBuilder: (_, i) {
                                final b = bankAccounts[i];
                                return InkWell(
                                  onTap: () => _showBankAccountDialog(existing: b),
                                  borderRadius: BorderRadius.circular(16),
                                  child: Container(
                                    width: 158,
                                    margin: const EdgeInsets.only(right: 10),
                                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFFCFBFF),
                                      borderRadius: BorderRadius.circular(16),
                                      border: Border.all(color: _cardBorder),
                                    ),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            mainAxisAlignment: MainAxisAlignment.center,
                                            children: [
                                              Row(
                                                children: [
                                                  Expanded(
                                                    child: Text(
                                                      b.name,
                                                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5, color: AppColors.textPrimary),
                                                      overflow: TextOverflow.ellipsis,
                                                    ),
                                                  ),
                                                  if (b.isCreditCard)
                                                    Container(
                                                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                                      decoration: BoxDecoration(
                                                        color: AppColors.primaryContainer,
                                                        borderRadius: BorderRadius.circular(5),
                                                      ),
                                                      child: const Text(
                                                        'CC',
                                                        style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: AppColors.primaryDark),
                                                      ),
                                                    ),
                                                ],
                                              ),
                                              const SizedBox(height: 4),
                                              Text(
                                                _hideBalance ? '••••' : currencyFormat.format(b.balance),
                                                style: const TextStyle(
                                                  fontSize: 16,
                                                  fontWeight: FontWeight.w800,
                                                  color: Color(0xFF9F7376),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        Container(
                                          padding: const EdgeInsets.all(4),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFF3F0FF),
                                            shape: BoxShape.circle,
                                          ),
                                          child: const Icon(Icons.chevron_right_rounded, size: 16, color: Color(0xFF9F7376)),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 14),

                  // 4. Monthly Overview White Card (Credit, Debit, To Receive, To Return)
                  _buildSectionCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.calendar_today_outlined, size: 17, color: AppColors.textPrimary),
                            const SizedBox(width: 8),
                            const Text(
                              'Monthly Overview ',
                              style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                            ),
                            Text(
                              '(${_dashboard?.currentMonth ?? "Current"})',
                              style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: Color(0xFF9F7376)),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: _buildPastelOverviewTile(
                                title: 'Credit',
                                subtitle: '(Income)',
                                amount: currencyFormat.format(_dashboard?.totalIncome ?? 0.0),
                                bgColor: const Color(0xFFF0FAF4),
                                borderColor: const Color(0xFFD5EFE0),
                                badgeBg: const Color(0xFFD7F2E2),
                                accentColor: AppColors.income,
                                badgeIcon: Icons.arrow_downward_rounded,
                                cornerIcon: Icons.savings_outlined,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: _buildPastelOverviewTile(
                                title: 'Debit',
                                subtitle: '(Spent)',
                                amount: currencyFormat.format(_dashboard?.totalExpenses ?? 0.0),
                                bgColor: const Color(0xFFFDF3F6),
                                borderColor: const Color(0xFFF6DCE4),
                                badgeBg: const Color(0xFFF9DDE6),
                                accentColor: AppColors.expense,
                                badgeIcon: Icons.arrow_upward_rounded,
                                cornerIcon: Icons.shopping_bag_outlined,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: _buildReturnPill(
                                label: 'To Receive',
                                amount: currencyFormat.format(toReceiveTotal),
                                bgColor: const Color(0xFFEDF9F2),
                                color: AppColors.income,
                                icon: Icons.volunteer_activism_outlined,
                                onTap: () => widget.onNavigateTab?.call(2),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: _buildReturnPill(
                                label: 'To Return',
                                amount: currencyFormat.format(toReturnTotal),
                                bgColor: const Color(0xFFFEF9E7),
                                color: AppColors.warning,
                                icon: Icons.autorenew_rounded,
                                onTap: () => widget.onNavigateTab?.call(2),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 14),

                  // 5. Spending Trend Card
                  _buildSectionCard(
                    child: SpendingChartWidget(dataPoints: _dashboard?.spendingChart ?? []),
                  ),
                ],
              ),
            ),
      floatingActionButton: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          FloatingActionButton.extended(
            heroTag: 'dashboard_chat_fab',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const ConfirmationChatScreen()),
              ).then((_) => _loadDashboard());
            },
            backgroundColor: Colors.white,
            foregroundColor: const Color(0xFF9F7376),
            elevation: 3,
            icon: const Icon(Icons.chat_bubble_rounded, size: 18),
            label: Text(
              (_dashboard?.pendingCount ?? 0) > 0
                  ? 'AI Chat (${_dashboard!.pendingCount})'
                  : 'AI Chat',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          const SizedBox(height: 10),
          FloatingActionButton(
            heroTag: 'dashboard_add_fab',
            onPressed: () {
              showModalBottomSheet(
                context: context,
                isScrollControlled: true,
                builder: (_) => const AddTransactionDialog(),
              ).then((_) => _loadDashboard());
            },
            backgroundColor: const Color(0xFFBA8F92),
            foregroundColor: Colors.white,
            tooltip: 'Add Transaction',
            child: const Icon(Icons.add),
          ),
        ],
      ),
    );
  }

  Widget _buildSectionCard({required Widget child}) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: _cardBorder),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF6B5CE7).withValues(alpha: 0.04),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: child,
    );
  }

  Widget _buildQuickActionTile({
    required IconData icon,
    required String label,
    required Color bgColor,
    required Color iconColor,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: _cardBorder),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF6B5CE7).withValues(alpha: 0.04),
              blurRadius: 8,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: bgColor,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, size: 20, color: iconColor),
            ),
            const SizedBox(height: 6),
            Text(
              label,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPastelOverviewTile({
    required String title,
    required String subtitle,
    required String amount,
    required Color bgColor,
    required Color borderColor,
    required Color badgeBg,
    required Color accentColor,
    required IconData badgeIcon,
    required IconData cornerIcon,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
                    Text(subtitle, style: const TextStyle(fontSize: 11.5, color: AppColors.textSecondary)),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(color: badgeBg, shape: BoxShape.circle),
                child: Icon(badgeIcon, size: 15, color: accentColor),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Text(
                  amount,
                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Icon(cornerIcon, size: 24, color: accentColor.withValues(alpha: 0.45)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildReturnPill({
    required String label,
    required String amount,
    required Color bgColor,
    required Color color,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          children: [
            Icon(icon, size: 20, color: color),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: color)),
                  const SizedBox(height: 2),
                  Text(amount, style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: color)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
