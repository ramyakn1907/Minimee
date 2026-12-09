import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../shared/models/bank_account_model.dart';
import '../../../../shared/models/transaction_model.dart';
import '../../../../shared/services/finance_api_service.dart';

class _SplitRowDraft {
  final TextEditingController personCtrl;
  final TextEditingController amountCtrl;
  final TextEditingController reasonCtrl;
  String category;
  String returnDirection; // 'none' | 'to_receive' | 'to_return'
  String returnStatus;
  double returnedAmount;

  _SplitRowDraft({
    String person = '',
    String amount = '',
    String reason = '',
    this.category = '',
    this.returnDirection = 'none',
    this.returnStatus = 'none',
    this.returnedAmount = 0.0,
  })  : personCtrl = TextEditingController(text: person),
        amountCtrl = TextEditingController(text: amount),
        reasonCtrl = TextEditingController(text: reason);

  void dispose() {
    personCtrl.dispose();
    amountCtrl.dispose();
    reasonCtrl.dispose();
  }
}

class AddTransactionDialog extends ConsumerStatefulWidget {
  final TransactionModel? existing;

  const AddTransactionDialog({super.key, this.existing});

  @override
  ConsumerState<AddTransactionDialog> createState() => _AddTransactionDialogState();
}

class _AddTransactionDialogState extends ConsumerState<AddTransactionDialog> {
  final _amountController = TextEditingController();
  final _merchantController = TextEditingController();
  final _reasonController = TextEditingController();
  final _balanceController = TextEditingController();
  final _bankController = TextEditingController();

  String _type = 'expense'; // 'expense' | 'income' | 'transfer'
  List<String> _selectedCategories = [];
  String _paymentMethod = 'UPI';
  String _returnMode = 'none'; // 'none' | 'to_receive' | 'to_return' | 'repayment'
  String? _selectedRepaymentTargetId;
  String? _fromBank;
  String? _toBank;
  String _initialBalanceText = '';
  DateTime _selectedDate = DateTime.now();

  List<String> _categories = [];
  List<BankAccountModel> _bankAccounts = [];
  List<TransactionModel> _pendingReturns = [];
  bool _splitEnabled = false;
  final List<_SplitRowDraft> _splitRows = [];
  bool _isLoadingMeta = true;
  bool _isSaving = false;

  final List<String> _paymentMethods = [
    'UPI',
    'Credit Card',
    'Debit Card',
    'Net Banking',
    'Wallet',
    'Cash',
  ];

  @override
  void initState() {
    super.initState();
    final ex = widget.existing;
    if (ex != null) {
      _amountController.text = ex.amount.toStringAsFixed(ex.amount % 1 == 0 ? 0 : 2);
      _merchantController.text = ex.merchant;
      _reasonController.text = ex.reason ?? ex.description ?? '';
      if (ex.accountBalanceAfter != null) {
        _balanceController.text = ex.accountBalanceAfter!.toStringAsFixed(2);
        _initialBalanceText = _balanceController.text.trim();
      }
      _bankController.text = ex.accountName ?? '';
      _type = ex.isTransfer ? 'transfer' : ex.type;
      _selectedCategories = List<String>.from(ex.allCategories);
      _paymentMethod = _paymentMethods.contains(ex.paymentMethod) ? ex.paymentMethod : 'UPI';
      _fromBank = ex.fromAccount ?? ex.accountName;
      _toBank = ex.toAccount;
      if (ex.repaymentForTxnId != null && ex.repaymentForTxnId!.isNotEmpty) {
        _returnMode = 'repayment';
        _selectedRepaymentTargetId = ex.repaymentForTxnId;
      } else {
        _returnMode = ex.returnDirection;
      }
      try {
        _selectedDate = DateTime.parse(ex.date);
      } catch (_) {}
      if (ex.splits.isNotEmpty) {
        _splitEnabled = true;
        for (final sp in ex.splits) {
          _splitRows.add(_SplitRowDraft(
            person: sp.person,
            amount: sp.amount.toStringAsFixed(sp.amount % 1 == 0 ? 0 : 2),
            reason: sp.reason ?? '',
            category: sp.category,
            returnDirection: sp.returnDirection,
            returnStatus: sp.returnStatus,
            returnedAmount: sp.returnedAmount,
          ));
        }
      }
    }
    _loadMeta();
  }

  @override
  void dispose() {
    _amountController.dispose();
    _merchantController.dispose();
    _reasonController.dispose();
    _balanceController.dispose();
    _bankController.dispose();
    for (final r in _splitRows) {
      r.dispose();
    }
    super.dispose();
  }

  Future<void> _loadMeta() async {
    final api = ref.read(financeApiServiceProvider);
    final cats = await api.getCategories();
    final banks = await api.getBankAccounts();
    final retSplit = await api.getPendingReturnsSplit();
    final combinedReturns = [
      ...(retSplit['to_receive'] ?? <TransactionModel>[]),
      ...(retSplit['to_return'] ?? <TransactionModel>[]),
    ];

    if (!mounted) return;
    setState(() {
      _categories = cats;
      _bankAccounts = banks;
      _pendingReturns = combinedReturns;
      for (final sc in _selectedCategories) {
        if (_categories.every((c) => c.toLowerCase() != sc.toLowerCase())) {
          _categories = [..._categories, sc];
        }
      }
      if (_bankController.text.isEmpty && banks.isNotEmpty) {
        _bankController.text = banks.first.name;
      }
      if (_fromBank == null && banks.isNotEmpty) {
        _fromBank = banks.firstWhere(
          (b) => b.name != _toBank,
          orElse: () => banks.first,
        ).name;
      }
      if (_toBank == null && banks.length > 1) {
        _toBank = banks.firstWhere(
          (b) => b.name != _fromBank,
          orElse: () => banks[1],
        ).name;
      }
      _isLoadingMeta = false;
    });
  }

  Future<void> _promptAddCategory() async {
    final ctrl = TextEditingController();
    final added = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add New Category'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
            labelText: 'Category Name',
            hintText: 'e.g. Food, Friends, Travel',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () {
              final name = ctrl.text.trim();
              if (name.isNotEmpty) Navigator.pop(ctx, name);
            },
            child: const Text('Add'),
          ),
        ],
      ),
    );
    if (added != null && added.isNotEmpty) {
      final updated = await ref.read(financeApiServiceProvider).addCategory(added);
      if (!mounted) return;
      setState(() {
        _categories = updated;
        if (_selectedCategories.every((c) => c.toLowerCase() != added.toLowerCase())) {
          _selectedCategories = [..._selectedCategories, added];
        }
      });
    }
  }

  Future<void> _promptAddBank() async {
    final nameCtrl = TextEditingController();
    final balCtrl = TextEditingController(text: '0');
    final created = await showDialog<BankAccountModel>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add Bank Account'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Bank Name', hintText: 'e.g. HDFC, SBI'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: balCtrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Current Balance', prefixText: '₹ '),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              final name = nameCtrl.text.trim();
              if (name.isEmpty) return;
              final bal = double.tryParse(balCtrl.text.trim()) ?? 0.0;
              final acc = await ref.read(financeApiServiceProvider).upsertBankAccount(name: name, balance: bal);
              if (ctx.mounted) Navigator.pop(ctx, acc);
            },
            child: const Text('Save Bank'),
          ),
        ],
      ),
    );
    if (created != null) {
      final banks = await ref.read(financeApiServiceProvider).getBankAccounts();
      if (!mounted) return;
      setState(() {
        _bankAccounts = banks;
        _bankController.text = created.name;
        _fromBank ??= created.name;
      });
    }
  }

  Future<void> _handleSave() async {
    final amount = double.tryParse(_amountController.text.trim());
    if (amount == null || amount <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Please enter a valid amount')));
      return;
    }

    final isTransfer = _type == 'transfer';
    if (isTransfer && _fromBank != null && _toBank != null && _fromBank == _toBank) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('From Bank and To Bank cannot be the same')),
      );
      return;
    }
    final merchant = isTransfer
        ? '${_fromBank ?? "Bank"} -> ${_toBank ?? "Bank"}'
        : _merchantController.text.trim();
    if (!isTransfer && merchant.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_type == 'income' ? 'Please enter received from whom' : 'Please enter paid to whom')),
      );
      return;
    }

    final bankName = isTransfer ? (_fromBank ?? _bankController.text.trim()) : _bankController.text.trim();
    final reason = _reasonController.text.trim();
    final balanceText = _balanceController.text.trim();
    final balanceWasEdited = widget.existing == null || balanceText != _initialBalanceText;
    final explicitBalance = balanceWasEdited ? double.tryParse(balanceText) : null;
    final api = ref.read(financeApiServiceProvider);

    String? confirmReturnTargetId = _returnMode == 'repayment' ? _selectedRepaymentTargetId : null;
    double? confirmSettledAmount = _returnMode == 'repayment' ? amount : null;

    // If normal transaction with same category / counterparty matching pending return, analyze & confirm!
    if (!isTransfer && _returnMode == 'none' && _pendingReturns.isNotEmpty) {
      final analysis = await api.analyzeReturnMatch(
        amount: amount,
        type: _type,
        merchant: merchant,
        category: _selectedCategories.isNotEmpty ? _selectedCategories.first : '',
        reason: reason,
      );
      if (analysis['is_return_match'] == true && mounted) {
        final matchType = analysis['match_type'] ?? 'partial';
        final question = analysis['confirmation_question']?.toString() ??
            'This looks like a $matchType return. Link and mark it?';
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(matchType == 'full' ? 'Full Return Detected' : 'Partial Return Detected'),
            content: Text(question),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('No, Normal Txn')),
              ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Yes, Confirm Return')),
            ],
          ),
        );
        if (confirmed == true) {
          confirmReturnTargetId = analysis['matched_txn_id']?.toString();
          confirmSettledAmount = (analysis['matched_amount'] as num?)?.toDouble() ?? amount;
        }
      }
    }

    setState(() => _isSaving = true);
    try {
      final dateStr = DateFormat('yyyy-MM-dd').format(_selectedDate);
      final ex = widget.existing;

      final serializedSplits = (_splitEnabled && !isTransfer)
          ? _splitRows
              .map((r) {
                final amt = double.tryParse(r.amountCtrl.text.trim()) ?? 0.0;
                final person = r.personCtrl.text.trim();
                if (amt <= 0 && person.isEmpty) return null;
                final dir = r.returnDirection;
                final st = (dir == 'to_receive' || dir == 'to_return')
                    ? (r.returnStatus == 'none' ? 'pending' : r.returnStatus)
                    : 'none';
                return <String, dynamic>{
                  'person': person.isEmpty ? 'Unknown' : person,
                  'amount': amt,
                  'category': r.category.trim(),
                  'reason': r.reasonCtrl.text.trim(),
                  'return_direction': dir,
                  'return_status': st,
                  'returned_amount': r.returnedAmount,
                };
              })
              .whereType<Map<String, dynamic>>()
              .toList()
          : <Map<String, dynamic>>[];

      final allCats = isTransfer ? const ['Inter-Bank Transfer'] : List<String>.from(_selectedCategories);
      if (!isTransfer) {
        for (final sp in serializedSplits) {
          final c = (sp['category'] ?? '').toString().trim();
          if (c.isNotEmpty && !allCats.any((x) => x.toLowerCase() == c.toLowerCase())) {
            allCats.add(c);
          }
        }
      }
      final primaryCat = isTransfer
          ? 'Inter-Bank Transfer'
          : (allCats.isNotEmpty ? allCats.first : '');

      if (ex != null && ex.isPendingClarification) {
        await api.clarifyTransaction(
          transactionId: ex.id,
          selectedCategory: primaryCat,
          selectedCategories: allCats,
          customMerchant: merchant,
          txnType: _type,
          accountName: bankName,
          accountBalanceAfter: explicitBalance,
          reason: reason,
          returnDirection: _returnMode == 'repayment' ? 'none' : _returnMode,
          confirmReturnForTxnId: confirmReturnTargetId,
          settledAmount: confirmSettledAmount,
          action: 'confirm',
        );
      } else if (ex != null) {
        await api.updateTransaction(ex.id, {
          'amount': amount,
          'merchant': merchant,
          'type': _type,
          'category': primaryCat,
          'categories': allCats,
          'payment_method': _paymentMethod,
          'account_name': bankName.isEmpty ? null : bankName,
          'account_balance_after': explicitBalance,
          'reason': reason.isEmpty ? null : reason,
          'date': dateStr,
          'is_inter_bank_transfer': isTransfer,
          'from_account': isTransfer ? _fromBank : null,
          'to_account': isTransfer ? _toBank : null,
          'return_direction': _returnMode == 'repayment' ? 'none' : _returnMode,
          'splits': serializedSplits,
        });
        if (confirmReturnTargetId != null) {
          await api.settleReturnTransaction(
            confirmReturnTargetId,
            confirmSettledAmount ?? amount,
            repaymentTxnId: ex.id,
            createSettlementTransaction: false,
          );
        }
      } else {
        await api.addTransaction({
          'amount': amount,
          'currency': 'INR',
          'merchant': merchant,
          'type': _type,
          'category': primaryCat,
          'categories': allCats,
          'payment_method': _paymentMethod,
          'account_name': bankName.isEmpty ? null : bankName,
          'account_balance_after': explicitBalance,
          'reason': reason.isEmpty ? null : reason,
          'date': dateStr,
          'time': DateFormat('HH:mm:ss').format(DateTime.now()),
          'is_inter_bank_transfer': isTransfer,
          'from_account': isTransfer ? _fromBank : null,
          'to_account': isTransfer ? _toBank : null,
          'return_direction': _returnMode == 'repayment' ? 'none' : _returnMode,
          'repayment_for_txn_id': confirmReturnTargetId,
          'settled_amount': confirmSettledAmount,
          'splits': serializedSplits,
        });
      }

      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSaving = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
    }
  }

  static const _bgLavender = Color(0xFFFAF7F2);
  static const _cardBorder = Color(0xFFEBE3DA);

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.existing != null;
    final isTransfer = _type == 'transfer';

    return SafeArea(
      child: FractionallySizedBox(
        heightFactor: 0.94,
        child: Scaffold(
          backgroundColor: _bgLavender,
          appBar: AppBar(
            backgroundColor: _bgLavender,
            elevation: 0,
            scrolledUnderElevation: 0,
            leading: IconButton(
              icon: const Icon(Icons.arrow_back_rounded, color: AppColors.textPrimary),
              onPressed: () => Navigator.pop(context),
            ),
            title: Text(
              isEdit
                  ? (widget.existing!.isPendingClarification ? 'Complete Transaction' : 'Edit Transaction')
                  : 'Record Transaction',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
            ),
            actions: [
              IconButton(
                icon: const Icon(Icons.close_rounded, color: AppColors.textPrimary),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
          body: _isLoadingMeta
              ? const Center(child: CircularProgressIndicator())
              : Column(
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // 1. Debit / Credit / Inter-Bank Pills
                            Row(
                              children: [
                                _typeBtn('expense', 'Debit (Out)', Icons.north_east_rounded, const Color(0xFFE11D48)),
                                const SizedBox(width: 8),
                                _typeBtn('income', 'Credit (In)', Icons.south_west_rounded, AppColors.income),
                                const SizedBox(width: 8),
                                _typeBtn('transfer', 'Inter-Bank', Icons.swap_horiz_rounded, const Color(0xFF9F7376)),
                              ],
                            ),
                            const SizedBox(height: 14),

                            // 2. Amount Card
                            _buildFieldCard(
                              icon: Icons.account_balance_wallet_outlined,
                              label: 'Amount *',
                              child: TextField(
                                controller: _amountController,
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                                decoration: _compactInputDecoration(prefixText: '₹ ', hintText: 'Enter amount'),
                              ),
                            ),
                            const SizedBox(height: 10),

                            if (isTransfer) ...[
                              _buildFieldCard(
                                icon: Icons.swap_horiz_rounded,
                                label: 'Transfer Between Banks *',
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: DropdownButtonFormField<String>(
                                        value: _bankAccounts.any((b) => b.name == _fromBank) ? _fromBank : null,
                                        isExpanded: true,
                                        decoration: _compactInputDecoration(hintText: 'From Bank'),
                                        items: _bankAccounts
                                            .map((b) => DropdownMenuItem(value: b.name, child: Text(b.name, overflow: TextOverflow.ellipsis)))
                                            .toList(),
                                        onChanged: (v) => setState(() {
                                          final prev = _fromBank;
                                          _fromBank = v;
                                          if (v != null && _toBank == v && _bankAccounts.length > 1) {
                                            _toBank = (prev != null && prev != v)
                                                ? prev
                                                : _bankAccounts.firstWhere((b) => b.name != v).name;
                                          }
                                        }),
                                      ),
                                    ),
                                    const Padding(
                                      padding: EdgeInsets.symmetric(horizontal: 6),
                                      child: Icon(Icons.arrow_forward_rounded, size: 18, color: Color(0xFF9F7376)),
                                    ),
                                    Expanded(
                                      child: DropdownButtonFormField<String>(
                                        value: _bankAccounts.any((b) => b.name == _toBank) ? _toBank : null,
                                        isExpanded: true,
                                        decoration: _compactInputDecoration(hintText: 'To Bank'),
                                        items: _bankAccounts
                                            .map((b) => DropdownMenuItem(value: b.name, child: Text(b.name, overflow: TextOverflow.ellipsis)))
                                            .toList(),
                                        onChanged: (v) => setState(() {
                                          final prev = _toBank;
                                          _toBank = v;
                                          if (v != null && _fromBank == v && _bankAccounts.length > 1) {
                                            _fromBank = (prev != null && prev != v)
                                                ? prev
                                                : _bankAccounts.firstWhere((b) => b.name != v).name;
                                          }
                                        }),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 10),
                            ] else ...[
                              // 3. Bank Account Name Card
                              _buildFieldCard(
                                icon: Icons.account_balance_outlined,
                                label: 'Bank Account Name *',
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: TextField(
                                            controller: _bankController,
                                            decoration: _compactInputDecoration(hintText: 'e.g. Dbs, ICICI'),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        InkWell(
                                          onTap: _promptAddBank,
                                          borderRadius: BorderRadius.circular(20),
                                          child: Container(
                                            padding: const EdgeInsets.all(8),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFFF0EDFF),
                                              shape: BoxShape.circle,
                                              border: Border.all(color: const Color(0xFFF5E9EA)),
                                            ),
                                            child: const Icon(Icons.add, size: 18, color: Color(0xFF9F7376)),
                                          ),
                                        ),
                                      ],
                                    ),
                                    if (_bankAccounts.isNotEmpty) ...[
                                      const SizedBox(height: 8),
                                      Wrap(
                                        spacing: 6,
                                        runSpacing: 6,
                                        children: _bankAccounts.map((b) {
                                          final sel = _bankController.text.trim().toLowerCase() == b.name.toLowerCase();
                                          return InkWell(
                                            onTap: () => setState(() => _bankController.text = b.name),
                                            borderRadius: BorderRadius.circular(10),
                                            child: Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                              decoration: BoxDecoration(
                                                color: sel ? AppColors.income : Colors.white,
                                                borderRadius: BorderRadius.circular(10),
                                                border: Border.all(color: sel ? AppColors.income : _cardBorder),
                                              ),
                                              child: Text(
                                                '${sel ? "✓ " : ""}${b.name} (₹${b.balance.toStringAsFixed(0)})',
                                                style: TextStyle(
                                                  fontSize: 11.5,
                                                  fontWeight: FontWeight.w700,
                                                  color: sel ? Colors.white : AppColors.textPrimary,
                                                ),
                                              ),
                                            ),
                                          );
                                        }).toList(),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              const SizedBox(height: 10),

                              // 4. To Whom / Received From Whom Card
                              _buildFieldCard(
                                icon: Icons.person_outline_rounded,
                                label: _type == 'income' ? 'Received From Whom *' : 'To Whom *',
                                child: TextField(
                                  controller: _merchantController,
                                  decoration: _compactInputDecoration(
                                    hintText: _type == 'income' ? 'Enter sender / employer' : 'Enter name / merchant / UPI ID',
                                  ),
                                ),
                              ),
                              const SizedBox(height: 10),

                              // 5. Bank Account Balance After (Optional)
                              _buildFieldCard(
                                icon: Icons.bar_chart_rounded,
                                label: 'Bank Account Balance After (Optional)',
                                child: TextField(
                                  controller: _balanceController,
                                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                  decoration: _compactInputDecoration(prefixText: '₹ ', hintText: 'Enter balance (e.g., 500)'),
                                ),
                              ),
                              const SizedBox(height: 10),

                              // 6. Category Card (Multi-Select!)
                              _buildFieldCard(
                                icon: Icons.grid_view_rounded,
                                label: 'Categories (Select 1 or more)',
                                trailing: InkWell(
                                  onTap: _promptAddCategory,
                                  child: const Text(
                                    '+ Add Category',
                                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF9F7376)),
                                  ),
                                ),
                                child: _categories.isEmpty
                                    ? const Text(
                                        'No categories yet — tap "+ Add Category" to create one.',
                                        style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                                      )
                                    : Wrap(
                                        spacing: 8,
                                        runSpacing: 6,
                                        children: _categories.map((c) {
                                          final sel = _selectedCategories.any((s) => s.toLowerCase() == c.toLowerCase());
                                          return InkWell(
                                            onTap: () {
                                              setState(() {
                                                if (sel) {
                                                  _selectedCategories.removeWhere((s) => s.toLowerCase() == c.toLowerCase());
                                                } else {
                                                  _selectedCategories = [..._selectedCategories, c];
                                                }
                                              });
                                            },
                                            borderRadius: BorderRadius.circular(10),
                                            child: Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                                              decoration: BoxDecoration(
                                                color: sel ? const Color(0xFF9F7376) : const Color(0xFFF9EBE2),
                                                borderRadius: BorderRadius.circular(10),
                                                border: Border.all(color: sel ? const Color(0xFF9F7376) : _cardBorder),
                                              ),
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Text(
                                                    sel ? '✓ $c' : c,
                                                    style: TextStyle(
                                                      fontSize: 12.5,
                                                      fontWeight: FontWeight.w600,
                                                      color: sel ? Colors.white : AppColors.textPrimary,
                                                    ),
                                                  ),
                                                  const SizedBox(width: 6),
                                                  GestureDetector(
                                                    onTap: () async {
                                                      final updated = await ref.read(financeApiServiceProvider).deleteCategory(c);
                                                      if (!mounted) return;
                                                      setState(() {
                                                        _categories = updated;
                                                        _selectedCategories.removeWhere((s) => s.toLowerCase() == c.toLowerCase());
                                                      });
                                                    },
                                                    child: Icon(
                                                      Icons.close_rounded,
                                                      size: 14,
                                                      color: sel ? Colors.white.withValues(alpha: 0.9) : AppColors.textMuted,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          );
                                        }).toList(),
                                      ),
                              ),
                              const SizedBox(height: 10),

                              // 7. Reason Card
                              _buildFieldCard(
                                icon: Icons.notes_rounded,
                                label: 'Reason',
                                child: TextField(
                                  controller: _reasonController,
                                  decoration: _compactInputDecoration(hintText: 'Add a note (optional)'),
                                ),
                              ),
                              const SizedBox(height: 10),

                              // 8. Return / Settlement Option + Payment Method (Side by side, zero overflow!)
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    flex: 3,
                                    child: _buildCompactSelectCard(
                                      icon: Icons.compare_arrows_rounded,
                                      label: 'Return Option',
                                      child: DropdownButtonFormField<String>(
                                        value: _returnMode,
                                        isExpanded: true,
                                        decoration: _compactInputDecoration(),
                                        items: const [
                                          DropdownMenuItem(value: 'none', child: Text('Normal (No Return)', overflow: TextOverflow.ellipsis)),
                                          DropdownMenuItem(value: 'to_receive', child: Text('To Receive', overflow: TextOverflow.ellipsis)),
                                          DropdownMenuItem(value: 'to_return', child: Text('To Return', overflow: TextOverflow.ellipsis)),
                                          DropdownMenuItem(value: 'repayment', child: Text('Repayment / Partial', overflow: TextOverflow.ellipsis)),
                                        ],
                                        onChanged: (v) => setState(() => _returnMode = v ?? 'none'),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    flex: 2,
                                    child: _buildCompactSelectCard(
                                      icon: Icons.credit_card_outlined,
                                      label: 'Method',
                                      child: DropdownButtonFormField<String>(
                                        value: _paymentMethod,
                                        isExpanded: true,
                                        decoration: _compactInputDecoration(),
                                        items: _paymentMethods
                                            .map((m) => DropdownMenuItem(value: m, child: Text(m, overflow: TextOverflow.ellipsis)))
                                            .toList(),
                                        onChanged: (val) => setState(() => _paymentMethod = val ?? 'UPI'),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              _buildSplitOutCard(),

                              if (_returnMode == 'repayment') ...[
                                const SizedBox(height: 10),
                                _buildFieldCard(
                                  icon: Icons.link_rounded,
                                  label: 'Select Pending Return to Settle',
                                  child: _pendingReturns.isEmpty
                                      ? const Text(
                                          'No pending returns available to link.',
                                          style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                                        )
                                      : DropdownButtonFormField<String>(
                                          value: _pendingReturns.any((p) => p.id == _selectedRepaymentTargetId)
                                              ? _selectedRepaymentTargetId
                                              : null,
                                          isExpanded: true,
                                          decoration: _compactInputDecoration(hintText: 'Choose pending return'),
                                          items: _pendingReturns.map((p) {
                                            final dir = p.returnDirection == 'to_receive' ? 'From' : 'To';
                                            return DropdownMenuItem(
                                              value: p.id,
                                              child: Text(
                                                '$dir ${p.returnCounterparty ?? p.merchant}: ₹${p.remainingReturnAmount.toStringAsFixed(0)} left',
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            );
                                          }).toList(),
                                          onChanged: (v) => setState(() => _selectedRepaymentTargetId = v),
                                        ),
                                ),
                              ],
                            ],
                          ],
                        ),
                      ),
                    ),

                    // Sticky Bottom Save Pill Button
                    Container(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                      decoration: BoxDecoration(
                        color: _bgLavender,
                        border: Border(top: BorderSide(color: _cardBorder)),
                      ),
                      child: SizedBox(
                        width: double.infinity,
                        height: 50,
                        child: ElevatedButton.icon(
                          onPressed: _isSaving ? null : _handleSave,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFFBA8F92),
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(25)),
                            elevation: 3,
                          ),
                          icon: _isSaving
                              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                              : const Icon(Icons.check_circle_outline_rounded),
                          label: Text(
                            _isSaving ? 'Saving...' : (isEdit ? 'Save Changes' : 'Save Transaction'),
                            style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }

  InputDecoration _compactInputDecoration({String? prefixText, String? hintText}) {
    return InputDecoration(
      prefixText: prefixText,
      hintText: hintText,
      isDense: true,
      filled: true,
      fillColor: const Color(0xFFF9EBE2),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: _cardBorder),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: _cardBorder),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: Color(0xFFBA8F92), width: 1.4),
      ),
    );
  }

  Widget _buildFieldCard({
    required IconData icon,
    required String label,
    required Widget child,
    Widget? trailing,
  }) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _cardBorder),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: const Color(0xFFF2EEFF),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 18, color: const Color(0xFF9F7376)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(
                      child: Text(
                        label,
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (trailing != null) trailing,
                  ],
                ),
                const SizedBox(height: 6),
                child,
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCompactSelectCard({
    required IconData icon,
    required String label,
    required Widget child,
  }) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 15, color: const Color(0xFF9F7376)),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          child,
        ],
      ),
    );
  }

  Widget _buildSplitOutCard() {
    if (_type == 'transfer') return const SizedBox.shrink();
    final total = double.tryParse(_amountController.text.trim()) ?? 0.0;
    final allocated = _splitRows.fold<double>(
      0.0,
      (s, r) => s + (double.tryParse(r.amountCtrl.text.trim()) ?? 0.0),
    );
    final remaining = total - allocated;

    return _buildFieldCard(
      icon: Icons.call_split_rounded,
      label: 'Split Out (Multiple People / Categories)',
      trailing: Switch(
        value: _splitEnabled,
        onChanged: (v) {
          setState(() {
            _splitEnabled = v;
            if (v && _splitRows.isEmpty) {
              _splitRows.add(_SplitRowDraft(
                person: _merchantController.text.trim(),
                category: _selectedCategories.isNotEmpty ? _selectedCategories.first : '',
              ));
            }
          });
        },
      ),
      child: !_splitEnabled
          ? const Text(
              'Split one amount across people, categories, or return flags (e.g. Ramya ₹2500 Clothes, Kavitha ₹2000 Return).',
              style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (total > 0)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      'Allocated: ₹${allocated.toStringAsFixed(0)} / ₹${total.toStringAsFixed(0)}  •  Remaining: ₹${remaining.toStringAsFixed(0)}',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: remaining.abs() < 0.01 ? AppColors.income : AppColors.warning,
                      ),
                    ),
                  ),
                ...List.generate(_splitRows.length, (i) {
                  final row = _splitRows[i];
                  final catOptions = <String>{
                    ..._categories,
                    if (row.category.trim().isNotEmpty) row.category.trim(),
                  }.toList();
                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppColors.background,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: _cardBorder),
                    ),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            Expanded(
                              flex: 3,
                              child: TextField(
                                controller: row.personCtrl,
                                decoration: _compactInputDecoration(hintText: 'Person (e.g. Ramya)'),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              flex: 2,
                              child: TextField(
                                controller: row.amountCtrl,
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                onChanged: (_) => setState(() {}),
                                decoration: _compactInputDecoration(prefixText: '₹ ', hintText: 'Amt'),
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.close_rounded, size: 18, color: AppColors.textMuted),
                              onPressed: () {
                                setState(() {
                                  row.dispose();
                                  _splitRows.removeAt(i);
                                  if (_splitRows.isEmpty) _splitEnabled = false;
                                });
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                value: catOptions.contains(row.category) ? row.category : null,
                                isExpanded: true,
                                decoration: _compactInputDecoration(hintText: 'Category'),
                                items: catOptions
                                    .map((c) => DropdownMenuItem(value: c, child: Text(c, overflow: TextOverflow.ellipsis)))
                                    .toList(),
                                onChanged: (v) => setState(() => row.category = v ?? ''),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                value: row.returnDirection,
                                isExpanded: true,
                                decoration: _compactInputDecoration(hintText: 'Return?'),
                                items: const [
                                  DropdownMenuItem(value: 'none', child: Text('No Return', overflow: TextOverflow.ellipsis)),
                                  DropdownMenuItem(value: 'to_return', child: Text('Have to Return', overflow: TextOverflow.ellipsis)),
                                  DropdownMenuItem(value: 'to_receive', child: Text('To Receive', overflow: TextOverflow.ellipsis)),
                                ],
                                onChanged: (v) => setState(() => row.returnDirection = v ?? 'none'),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        TextField(
                          controller: row.reasonCtrl,
                          decoration: _compactInputDecoration(hintText: 'Note / Reason (optional)'),
                        ),
                      ],
                    ),
                  );
                }),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () => setState(() => _splitRows.add(_SplitRowDraft())),
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('Add Split'),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _typeBtn(String id, String label, IconData icon, Color activeColor) {
    final selected = _type == id;
    return Expanded(
      child: InkWell(
        onTap: () => setState(() => _type = id),
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
          decoration: BoxDecoration(
            color: selected ? activeColor : Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: selected ? activeColor : _cardBorder),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 14, color: selected ? Colors.white : activeColor),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: selected ? Colors.white : AppColors.textPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
