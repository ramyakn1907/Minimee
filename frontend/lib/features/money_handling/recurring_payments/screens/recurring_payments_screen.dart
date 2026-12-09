import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../shared/models/recurring_model.dart';
import '../../../../shared/services/finance_api_service.dart';

class RecurringPaymentsScreen extends ConsumerStatefulWidget {
  const RecurringPaymentsScreen({super.key});

  @override
  ConsumerState<RecurringPaymentsScreen> createState() => _RecurringPaymentsScreenState();
}

class _RecurringPaymentsScreenState extends ConsumerState<RecurringPaymentsScreen> {
  List<RecurringModel> _items = [];
  bool _isLoading = true;
  late final VoidCallback _syncListener;

  @override
  void initState() {
    super.initState();
    _syncListener = () {
      if (mounted) _loadItems();
    };
    ref.read(financeApiServiceProvider).syncTick.addListener(_syncListener);
    _loadItems();
  }

  @override
  void dispose() {
    ref.read(financeApiServiceProvider).syncTick.removeListener(_syncListener);
    super.dispose();
  }

  Future<void> _loadItems() async {
    setState(() => _isLoading = true);
    try {
      final list = await ref.read(financeApiServiceProvider).getRecurringPayments();
      if (!mounted) return;
      setState(() {
        _items = list;
        _isLoading = false;
      });
    } catch (e) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _showAddDialog() async {
    final api = ref.read(financeApiServiceProvider);
    final existingCats = await api.getCategories();
    if (!mounted) return;

    final nameController = TextEditingController();
    final categoryController = TextEditingController();
    final amountController = TextEditingController();
    int dueDay = DateTime.now().day;
    DateTime? endDate = DateTime.now().add(const Duration(days: 365));

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Add Recurring / EMI'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: nameController,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(
                    labelText: 'Commitment Name *',
                    hintText: 'e.g. Home Loan EMI, Netflix',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: categoryController,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(
                    labelText: 'Recurring Category Name *',
                    hintText: 'e.g. Home EMI (auto-created & deleted on end date)',
                  ),
                ),
                if (existingCats.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: existingCats.map((c) {
                      return ActionChip(
                        label: Text(c, style: const TextStyle(fontSize: 11.5)),
                        onPressed: () => setDialogState(() => categoryController.text = c),
                      );
                    }).toList(),
                  ),
                ],
                const SizedBox(height: 12),
                TextField(
                  controller: amountController,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText: 'Expected Amount (₹) (Optional)',
                    hintText: 'Leave blank if amount varies',
                    prefixText: '₹ ',
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<int>(
                  value: dueDay,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Monthly Due Day'),
                  items: List.generate(31, (i) => i + 1)
                      .map((d) => DropdownMenuItem(value: d, child: Text('Day $d of each month')))
                      .toList(),
                  onChanged: (val) => setDialogState(() => dueDay = val ?? 10),
                ),
                const SizedBox(height: 12),
                InkWell(
                  onTap: () async {
                    final picked = await showDatePicker(
                      context: ctx,
                      initialDate: endDate ?? DateTime.now().add(const Duration(days: 365)),
                      firstDate: DateTime.now(),
                      lastDate: DateTime(2045),
                    );
                    if (picked != null) {
                      setDialogState(() => endDate = picked);
                    }
                  },
                  child: InputDecorator(
                    decoration: const InputDecoration(
                      labelText: 'Ends On (Category auto-deletes after this date)',
                      suffixIcon: Icon(Icons.calendar_today_outlined, size: 18),
                    ),
                    child: Text(
                      endDate != null
                          ? DateFormat('dd MMM yyyy').format(endDate!)
                          : 'No end date',
                      style: const TextStyle(fontSize: 13.5),
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                final rawAmt = amountController.text.trim();
                final amt = rawAmt.isEmpty ? 0.0 : double.tryParse(rawAmt);
                final name = nameController.text.trim();
                final cat = categoryController.text.trim().isNotEmpty
                    ? categoryController.text.trim()
                    : name;
                if (amt != null && amt >= 0 && name.isNotEmpty) {
                  await ref.read(financeApiServiceProvider).saveRecurringPayment({
                    'name': name,
                    'category': cat,
                    'amount': amt,
                    'due_day': dueDay,
                    'frequency': 'monthly',
                    'end_date': endDate != null ? DateFormat('yyyy-MM-dd').format(endDate!) : null,
                    'next_due_date': '${DateFormat('yyyy-MM').format(DateTime.now())}-${dueDay.toString().padLeft(2, '0')}',
                  });
                  if (ctx.mounted) Navigator.pop(ctx, true);
                }
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );

    if (saved == true) {
      _loadItems();
    }
  }

  @override
  Widget build(BuildContext context) {
    final currencyFormat = NumberFormat.currency(symbol: '₹', decimalDigits: 0);
    final currentMonthKey = DateFormat('yyyy-MM').format(DateTime.now());
    final currentMonthLabel = DateFormat('MMM yyyy').format(DateTime.now());

    return Scaffold(
      backgroundColor: const Color(0xFFFAF7F2),
      appBar: AppBar(
        backgroundColor: const Color(0xFFFAF7F2),
        elevation: 0,
        title: const Text('Recurring & EMIs', style: TextStyle(fontWeight: FontWeight.w800)),
        actions: [
          IconButton(icon: const Icon(Icons.add_rounded), onPressed: _showAddDialog),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _loadItems,
              child: _items.isEmpty
                  ? ListView(
                      padding: const EdgeInsets.all(24),
                      children: [
                        const SizedBox(height: 70),
                        const Icon(Icons.event_repeat_rounded, size: 52, color: AppColors.textMuted),
                        const SizedBox(height: 12),
                        const Text(
                          'No recurring EMIs or bills yet',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Create a recurring commitment with its own category and end date. Tagging any transaction with that category marks that month done automatically.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary, height: 1.4),
                        ),
                        const SizedBox(height: 18),
                        Center(
                          child: ElevatedButton.icon(
                            onPressed: _showAddDialog,
                            icon: const Icon(Icons.add_rounded),
                            label: const Text('Add Recurring / EMI'),
                          ),
                        ),
                      ],
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.all(16),
                      itemCount: _items.length,
                      itemBuilder: (ctx, idx) {
                        final item = _items[idx];
                        final paidThisMonth = item.isMonthPaid(currentMonthKey);
                        return Container(
                          margin: const EdgeInsets.only(bottom: 12),
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(
                              color: paidThisMonth
                                  ? AppColors.income.withValues(alpha: 0.45)
                                  : const Color(0xFFEBE3DA),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    width: 44,
                                    height: 44,
                                    decoration: BoxDecoration(
                                      color: paidThisMonth ? AppColors.incomeBackground : const Color(0xFFF2EEFF),
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: Icon(
                                      paidThisMonth ? Icons.check_circle_rounded : Icons.event_repeat_rounded,
                                      color: paidThisMonth ? AppColors.income : const Color(0xFF9F7376),
                                      size: 22,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          item.name,
                                          style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
                                        ),
                                        const SizedBox(height: 3),
                                        Text(
                                          'Category: ${item.category} • Due Day ${item.dueDay}',
                                          style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                                        ),
                                        if (item.endDate != null && item.endDate!.isNotEmpty)
                                          Text(
                                            'Ends on ${item.endDate} (auto-deletes category)',
                                            style: const TextStyle(fontSize: 11, color: AppColors.textMuted),
                                          ),
                                      ],
                                    ),
                                  ),
                                  Text(
                                    item.amount > 0 ? currencyFormat.format(item.amount) : 'Varies',
                                    style: TextStyle(
                                      fontSize: item.amount > 0 ? 17 : 13.5,
                                      fontWeight: FontWeight.w800,
                                      color: item.amount > 0 ? AppColors.textPrimary : AppColors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: paidThisMonth ? AppColors.incomeBackground : AppColors.warningBackground,
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Text(
                                      paidThisMonth ? '✓ $currentMonthLabel Done' : '$currentMonthLabel Pending',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w700,
                                        color: paidThisMonth ? AppColors.income : AppColors.warning,
                                      ),
                                    ),
                                  ),
                                  Row(
                                    children: [
                                      if (!paidThisMonth)
                                        TextButton(
                                          onPressed: () => ref
                                              .read(financeApiServiceProvider)
                                              .markRecurringMonthPaid(item.id),
                                          child: const Text('Mark Month Done'),
                                        ),
                                      IconButton(
                                        icon: const Icon(Icons.delete_outline_rounded, size: 19, color: AppColors.expense),
                                        tooltip: 'Delete recurring & its category',
                                        onPressed: () => ref
                                            .read(financeApiServiceProvider)
                                            .deleteRecurringPayment(item.id),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
    );
  }
}
