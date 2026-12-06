import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../shared/models/bank_account_model.dart';
import '../../../../shared/models/transaction_model.dart';
import '../../../../shared/widgets/transaction_card.dart';
import '../../../../shared/services/finance_api_service.dart';
import '../../chat/screens/confirmation_chat_screen.dart';
import 'add_transaction_dialog.dart';

class TransactionsScreen extends ConsumerStatefulWidget {
  const TransactionsScreen({super.key});

  @override
  ConsumerState<TransactionsScreen> createState() => _TransactionsScreenState();
}

class _TransactionsScreenState extends ConsumerState<TransactionsScreen> {
  List<TransactionModel> _transactions = [];
  List<String> _categories = [];
  List<BankAccountModel> _bankAccounts = [];
  bool _isLoading = true;
  String _selectedFilter = 'all'; // all, expense, income, transfer, pending, to_receive, to_return
  String? _selectedCategory;
  String? _selectedBank;
  String? _toWhomFilter;
  String? _fromWhomFilter;
  final TextEditingController _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    ref.read(financeApiServiceProvider).syncTick.addListener(_onAutoSyncRefresh);
    _loadTransactions();
  }

  @override
  void dispose() {
    ref.read(financeApiServiceProvider).syncTick.removeListener(_onAutoSyncRefresh);
    _searchController.dispose();
    super.dispose();
  }

  void _onAutoSyncRefresh() {
    if (mounted) _loadTransactions();
  }

  Future<void> _loadTransactions() async {
    setState(() => _isLoading = true);
    try {
      final api = ref.read(financeApiServiceProvider);
      String? type;
      String? status;
      String? returnDirection;

      if (_selectedFilter == 'expense' || _selectedFilter == 'income' || _selectedFilter == 'transfer') {
        type = _selectedFilter;
      } else if (_selectedFilter == 'pending') {
        status = 'pending_clarification';
      } else if (_selectedFilter == 'to_receive' || _selectedFilter == 'to_return') {
        returnDirection = _selectedFilter;
      }

      final list = await api.getTransactions(
        type: type,
        status: status,
        returnDirection: returnDirection,
        category: _selectedCategory,
        bankAccount: _selectedBank,
        toWhom: _toWhomFilter,
        fromWhom: _fromWhomFilter,
        query: _searchController.text.trim().isEmpty ? null : _searchController.text.trim(),
      );
      final cats = await api.getCategories();
      final banks = await api.getBankAccounts();

      if (!mounted) return;
      setState(() {
        _transactions = list;
        _categories = cats;
        _bankAccounts = banks;
        _isLoading = false;
      });
    } catch (e) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _confirmDelete(TransactionModel txn) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Transaction?'),
        content: Text('Are you sure you want to delete "${txn.merchant}" (₹${txn.amount.toStringAsFixed(0)})?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.expense),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await ref.read(financeApiServiceProvider).deleteTransaction(txn.id);
      _loadTransactions();
    }
  }

  Future<void> _openEditDialog(TransactionModel txn) async {
    if (txn.isPendingClarification) {
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => ConfirmationChatScreen(focusTransaction: txn)),
      );
      _loadTransactions();
      return;
    }
    final changed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => AddTransactionDialog(existing: txn),
    );
    if (changed == true) _loadTransactions();
  }

  Future<void> _showSettleReturnDialog(TransactionModel txn) async {
    final amtCtrl = TextEditingController(text: txn.remainingReturnAmount.toStringAsFixed(0));
    final reasonCtrl = TextEditingController(
      text: 'Return for ${txn.reason ?? txn.merchant}',
    );
    String? selectedBank = txn.accountName ?? (_bankAccounts.isNotEmpty ? _bankAccounts.first.name : null);

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(txn.returnDirection == 'to_receive' ? 'Record Return Received' : 'Record Return Paid'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${txn.returnCounterparty ?? txn.merchant} • Remaining: ₹${txn.remainingReturnAmount.toStringAsFixed(0)}',
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.primary),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: amtCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'Amount Returned (Full or Partial)',
                  prefixText: '₹ ',
                ),
              ),
              const SizedBox(height: 12),
              if (_bankAccounts.isNotEmpty)
                DropdownButtonFormField<String>(
                  value: _bankAccounts.any((b) => b.name == selectedBank) ? selectedBank : null,
                  decoration: const InputDecoration(labelText: 'Bank Account'),
                  items: _bankAccounts.map((b) => DropdownMenuItem(value: b.name, child: Text(b.name))).toList(),
                  onChanged: (v) => setDialogState(() => selectedBank = v),
                ),
              const SizedBox(height: 12),
              TextField(
                controller: reasonCtrl,
                decoration: const InputDecoration(labelText: 'Reason / Note'),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                final amt = double.tryParse(amtCtrl.text.trim());
                if (amt == null || amt <= 0) return;
                await ref.read(financeApiServiceProvider).settleReturnTransaction(
                      txn.id,
                      amt,
                      accountName: selectedBank,
                      reason: reasonCtrl.text.trim(),
                    );
                if (ctx.mounted) Navigator.pop(ctx, true);
              },
              child: const Text('Save Return'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) _loadTransactions();
  }

  Future<void> _showCategoriesManager() async {
    final addCtrl = TextEditingController();
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
            left: 20,
            right: 20,
            top: 20,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Manage Categories', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                  IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(ctx)),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: addCtrl,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(
                        labelText: 'New Category',
                        hintText: 'e.g. Food, Friends, Rent',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    onPressed: () async {
                      final name = addCtrl.text.trim();
                      if (name.isEmpty) return;
                      final updated = await ref.read(financeApiServiceProvider).addCategory(name);
                      addCtrl.clear();
                      setSheetState(() => _categories = updated);
                    },
                    child: const Text('Add'),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (_categories.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                    'No categories yet. Add your first category above or via Chat!',
                    style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
                  ),
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 280),
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: _categories.length,
                    itemBuilder: (_, i) {
                      final cat = _categories[i];
                      return ListTile(
                        dense: true,
                        title: Text(cat, style: const TextStyle(fontWeight: FontWeight.w600)),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.edit_outlined, size: 18, color: AppColors.primary),
                              onPressed: () async {
                                final renCtrl = TextEditingController(text: cat);
                                final newName = await showDialog<String>(
                                  context: ctx,
                                  builder: (dCtx) => AlertDialog(
                                    title: Text('Rename "$cat"'),
                                    content: TextField(controller: renCtrl, autofocus: true),
                                    actions: [
                                      TextButton(onPressed: () => Navigator.pop(dCtx), child: const Text('Cancel')),
                                      ElevatedButton(
                                        onPressed: () => Navigator.pop(dCtx, renCtrl.text.trim()),
                                        child: const Text('Rename'),
                                      ),
                                    ],
                                  ),
                                );
                                if (newName != null && newName.isNotEmpty) {
                                  final updated = await ref.read(financeApiServiceProvider).renameCategory(cat, newName);
                                  setSheetState(() => _categories = updated);
                                }
                              },
                            ),
                            IconButton(
                              icon: const Icon(Icons.delete_outline, size: 18, color: AppColors.expense),
                              onPressed: () async {
                                final updated = await ref.read(financeApiServiceProvider).deleteCategory(cat);
                                setSheetState(() => _categories = updated);
                              },
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    _loadTransactions();
  }

  Future<void> _showPendingReturnsSheet() async {
    final split = await ref.read(financeApiServiceProvider).getPendingReturnsSplit();
    final toReceive = split['to_receive'] ?? [];
    final toReturn = split['to_return'] ?? [];
    if (!mounted) return;

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Pending Returns (Split)', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                  IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(ctx)),
                ],
              ),
              const SizedBox(height: 10),
              const Text('To Receive (From Whom)', style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.primary)),
              const SizedBox(height: 6),
              if (toReceive.isEmpty)
                const Text('Nothing pending to receive.', style: TextStyle(fontSize: 12, color: AppColors.textMuted))
              else
                ...toReceive.map((t) => ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text('${t.returnCounterparty ?? t.merchant} • ₹${t.remainingReturnAmount.toStringAsFixed(0)} left'),
                      subtitle: Text('Total ₹${t.amount.toStringAsFixed(0)} • ${t.category.isEmpty ? "Uncategorized" : t.category} • ${t.reason ?? ""}'),
                      trailing: ElevatedButton(
                        onPressed: () {
                          Navigator.pop(ctx);
                          _showSettleReturnDialog(t);
                        },
                        child: const Text('Return'),
                      ),
                    )),
              const Divider(height: 24),
              const Text('To Return (To Whom)', style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.warning)),
              const SizedBox(height: 6),
              if (toReturn.isEmpty)
                const Text('Nothing pending to return.', style: TextStyle(fontSize: 12, color: AppColors.textMuted))
              else
                ...toReturn.map((t) => ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text('${t.returnCounterparty ?? t.merchant} • ₹${t.remainingReturnAmount.toStringAsFixed(0)} left'),
                      subtitle: Text('Total ₹${t.amount.toStringAsFixed(0)} • ${t.category.isEmpty ? "Uncategorized" : t.category} • ${t.reason ?? ""}'),
                      trailing: ElevatedButton(
                        onPressed: () {
                          Navigator.pop(ctx);
                          _showSettleReturnDialog(t);
                        },
                        child: const Text('Pay Back'),
                      ),
                    )),
            ],
          ),
        ),
      ),
    );
  }

  bool get _hasAdvancedFilters =>
      _selectedCategory != null ||
      _selectedBank != null ||
      (_toWhomFilter != null && _toWhomFilter!.isNotEmpty) ||
      (_fromWhomFilter != null && _fromWhomFilter!.isNotEmpty);

  Future<void> _exportFilteredExcel() async {
    if (_transactions.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No transactions to export for current filters.')),
      );
      return;
    }
    try {
      final path = await ref.read(financeApiServiceProvider).exportTransactionsToExcelCsv(_transactions);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Exported ${_transactions.length} row(s) to $path (open in Excel).')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Export failed: $e')),
      );
    }
  }

  Future<void> _showFilterSheet() async {
    String? tempCat = _selectedCategory;
    String? tempBank = _selectedBank;
    final toCtrl = TextEditingController(text: _toWhomFilter ?? '');
    final fromCtrl = TextEditingController(text: _fromWhomFilter ?? '');

    final bankNames = <String>{
      ..._bankAccounts.map((b) => b.name),
      ..._transactions.map((t) => t.accountName ?? '').where((s) => s.isNotEmpty),
    }.toList()
      ..sort();

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
            left: 20,
            right: 20,
            top: 20,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Filter Transactions', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                    TextButton(
                      onPressed: () {
                        setSheetState(() {
                          tempCat = null;
                          tempBank = null;
                          toCtrl.clear();
                          fromCtrl.clear();
                        });
                      },
                      child: const Text('Clear All'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String?>(
                  value: tempCat != null && _categories.contains(tempCat) ? tempCat : null,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Category'),
                  items: [
                    const DropdownMenuItem<String?>(value: null, child: Text('All Categories')),
                    ..._categories.map((c) => DropdownMenuItem<String?>(value: c, child: Text(c))),
                  ],
                  onChanged: (v) => setSheetState(() => tempCat = v),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String?>(
                  value: tempBank != null && bankNames.contains(tempBank) ? tempBank : null,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Bank Account'),
                  items: [
                    const DropdownMenuItem<String?>(value: null, child: Text('All Banks')),
                    ...bankNames.map((b) => DropdownMenuItem<String?>(value: b, child: Text(b))),
                  ],
                  onChanged: (v) => setSheetState(() => tempBank = v),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: toCtrl,
                  decoration: const InputDecoration(
                    labelText: 'To Whom (Debit / Transfer Recipient)',
                    hintText: 'e.g. Rahul, Swiggy',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: fromCtrl,
                  decoration: const InputDecoration(
                    labelText: 'From Whom (Credit / Transfer Sender)',
                    hintText: 'e.g. Employer, Harini',
                  ),
                ),
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  height: 46,
                  child: ElevatedButton(
                    onPressed: () {
                      setState(() {
                        _selectedCategory = tempCat;
                        _selectedBank = tempBank;
                        _toWhomFilter = toCtrl.text.trim().isEmpty ? null : toCtrl.text.trim();
                        _fromWhomFilter = fromCtrl.text.trim().isEmpty ? null : fromCtrl.text.trim();
                      });
                      Navigator.pop(ctx);
                      _loadTransactions();
                    },
                    child: const Text('Apply Filters'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFFAF7F2),
      appBar: AppBar(
        title: const Text('All Transactions'),
        actions: [
          IconButton(
            icon: const Icon(Icons.download_rounded),
            tooltip: 'Download Excel (CSV)',
            onPressed: _exportFilteredExcel,
          ),
          IconButton(
            icon: const Icon(Icons.category_outlined),
            tooltip: 'Manage Categories',
            onPressed: _showCategoriesManager,
          ),
          IconButton(
            icon: const Icon(Icons.assignment_return_outlined),
            tooltip: 'Pending Returns',
            onPressed: _showPendingReturnsSheet,
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _searchController,
                    onSubmitted: (_) => _loadTransactions(),
                    decoration: InputDecoration(
                      hintText: 'Search bank, person, category, reason...',
                      prefixIcon: const Icon(Icons.search, size: 20),
                      suffixIcon: _searchController.text.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear, size: 18),
                              onPressed: () {
                                _searchController.clear();
                                _loadTransactions();
                              },
                            )
                          : null,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  onPressed: _showFilterSheet,
                  icon: Badge(
                    isLabelVisible: _hasAdvancedFilters,
                    child: const Icon(Icons.tune_rounded),
                  ),
                  tooltip: 'Filter by Category, Bank, To/From Whom',
                ),
              ],
            ),
          ),
          if (_hasAdvancedFilters)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
              child: Row(
                children: [
                  if (_selectedCategory != null)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: InputChip(
                        label: Text('Category: $_selectedCategory', style: const TextStyle(fontSize: 11.5)),
                        onDeleted: () {
                          setState(() => _selectedCategory = null);
                          _loadTransactions();
                        },
                      ),
                    ),
                  if (_selectedBank != null)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: InputChip(
                        label: Text('Bank: $_selectedBank', style: const TextStyle(fontSize: 11.5)),
                        onDeleted: () {
                          setState(() => _selectedBank = null);
                          _loadTransactions();
                        },
                      ),
                    ),
                  if (_toWhomFilter != null && _toWhomFilter!.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: InputChip(
                        label: Text('To: $_toWhomFilter', style: const TextStyle(fontSize: 11.5)),
                        onDeleted: () {
                          setState(() => _toWhomFilter = null);
                          _loadTransactions();
                        },
                      ),
                    ),
                  if (_fromWhomFilter != null && _fromWhomFilter!.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: InputChip(
                        label: Text('From: $_fromWhomFilter', style: const TextStyle(fontSize: 11.5)),
                        onDeleted: () {
                          setState(() => _fromWhomFilter = null);
                          _loadTransactions();
                        },
                      ),
                    ),
                ],
              ),
            ),

          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Row(
              children: [
                _buildFilterChip('all', 'All'),
                const SizedBox(width: 8),
                _buildFilterChip('expense', 'Debit'),
                const SizedBox(width: 8),
                _buildFilterChip('income', 'Credit'),
                const SizedBox(width: 8),
                _buildFilterChip('transfer', 'Inter-Bank'),
                const SizedBox(width: 8),
                _buildFilterChip('pending', 'Needs Review'),
                const SizedBox(width: 8),
                _buildFilterChip('to_receive', 'To Receive'),
                const SizedBox(width: 8),
                _buildFilterChip('to_return', 'To Return'),
              ],
            ),
          ),
          const SizedBox(height: 6),

          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : _transactions.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(Icons.receipt_long_outlined, size: 48, color: AppColors.textMuted),
                            const SizedBox(height: 12),
                            const Text('No transactions matching your filter'),
                            const SizedBox(height: 16),
                            ElevatedButton(
                              onPressed: () {
                                _searchController.clear();
                                setState(() {
                                  _selectedFilter = 'all';
                                  _selectedCategory = null;
                                  _selectedBank = null;
                                  _toWhomFilter = null;
                                  _fromWhomFilter = null;
                                });
                                _loadTransactions();
                              },
                              child: const Text('Reset Filters'),
                            ),
                          ],
                        ),
                      )
                    : RefreshIndicator(
                        onRefresh: _loadTransactions,
                        child: ListView.builder(
                          padding: const EdgeInsets.all(16),
                          itemCount: _transactions.length,
                          itemBuilder: (ctx, idx) {
                            final txn = _transactions[idx];
                            return Dismissible(
                              key: Key(txn.id),
                              direction: DismissDirection.endToStart,
                              background: Container(
                                alignment: Alignment.centerRight,
                                padding: const EdgeInsets.only(right: 20),
                                decoration: BoxDecoration(
                                  color: AppColors.expense,
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: const Icon(Icons.delete_outline, color: Colors.white),
                              ),
                              confirmDismiss: (_) async {
                                await _confirmDelete(txn);
                                return false;
                              },
                              child: TransactionCard(
                                transaction: txn,
                                onTap: () => _openEditDialog(txn),
                                onDelete: () => _confirmDelete(txn),
                                onMarkReturn: (dir) async {
                                  await ref.read(financeApiServiceProvider).markTransactionReturn(txn.id, dir);
                                  _loadTransactions();
                                },
                                onSettleReturn: () => _showSettleReturnDialog(txn),
                              ),
                            );
                          },
                        ),
                      ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () {
          showModalBottomSheet(
            context: context,
            isScrollControlled: true,
            builder: (_) => const AddTransactionDialog(),
          ).then((_) => _loadTransactions());
        },
        backgroundColor: AppColors.primary,
        icon: const Icon(Icons.add, color: Colors.white),
        label: const Text('Add Transaction', style: TextStyle(color: Colors.white)),
      ),
    );
  }

  Widget _buildFilterChip(String filterId, String label) {
    final isSelected = _selectedFilter == filterId;
    return ChoiceChip(
      label: Text(label),
      selected: isSelected,
      onSelected: (val) {
        if (val) {
          setState(() => _selectedFilter = filterId);
          _loadTransactions();
        }
      },
      selectedColor: AppColors.primary,
      labelStyle: TextStyle(
        color: isSelected ? Colors.white : AppColors.textPrimary,
        fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
        fontSize: 13,
      ),
    );
  }
}
