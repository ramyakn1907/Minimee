import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../shared/models/budget_model.dart';
import '../../../../shared/widgets/budget_progress_bar.dart';
import '../../../../shared/services/finance_api_service.dart';

class BudgetsScreen extends ConsumerStatefulWidget {
  const BudgetsScreen({super.key});

  @override
  ConsumerState<BudgetsScreen> createState() => _BudgetsScreenState();
}

class _BudgetsScreenState extends ConsumerState<BudgetsScreen> {
  List<BudgetModel> _budgets = [];
  bool _isLoading = true;
  late final VoidCallback _syncListener;

  @override
  void initState() {
    super.initState();
    _syncListener = () {
      if (mounted) _loadBudgets();
    };
    ref.read(financeApiServiceProvider).syncTick.addListener(_syncListener);
    _loadBudgets();
  }

  @override
  void dispose() {
    ref.read(financeApiServiceProvider).syncTick.removeListener(_syncListener);
    super.dispose();
  }

  Future<void> _loadBudgets() async {
    setState(() => _isLoading = true);
    try {
      final list = await ref.read(financeApiServiceProvider).getBudgets();
      setState(() {
        _budgets = list;
        _isLoading = false;
      });
    } catch (e) {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _showAddBudgetDialog() async {
    final catController = TextEditingController(text: 'Food');
    final limitController = TextEditingController();

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Set Monthly Budget Limit'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: catController,
              decoration: const InputDecoration(labelText: 'Category', hintText: 'e.g. Food, Shopping'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: limitController,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Monthly Limit (₹)', prefixText: '₹ '),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              final limit = double.tryParse(limitController.text.trim());
              if (limit != null && limit > 0) {
                await ref.read(financeApiServiceProvider).saveBudget(catController.text.trim(), limit);
                Navigator.pop(ctx, true);
              }
            },
            child: const Text('Set Budget'),
          ),
        ],
      ),
    );

    if (saved == true) {
      _loadBudgets();
    }
  }

  @override
  Widget build(BuildContext context) {
    double totalBudget = 0.0;
    double totalSpent = 0.0;
    for (final b in _budgets) {
      totalBudget += b.monthlyLimit;
      totalSpent += b.spentAmount;
    }

    return Scaffold(
      backgroundColor: const Color(0xFFFAF7F2),
      appBar: AppBar(
        title: const Text('Budgets & Limits'),
        actions: [
          IconButton(icon: const Icon(Icons.add_rounded), onPressed: _showAddBudgetDialog),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _loadBudgets,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  // Overall Budget Card
                  Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: AppColors.primary,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Total Budget Allocation', style: TextStyle(color: Colors.white70, fontSize: 13)),
                        const SizedBox(height: 6),
                        Text(
                          '₹${totalSpent.toStringAsFixed(0)} / ₹${totalBudget.toStringAsFixed(0)}',
                          style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 12),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: LinearProgressIndicator(
                            value: totalBudget > 0 ? (totalSpent / totalBudget).clamp(0.0, 1.0) : 0.0,
                            minHeight: 8,
                            backgroundColor: Colors.white24,
                            valueColor: const AlwaysStoppedAnimation<Color>(AppColors.accent),
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 24),
                  const Text(
                    'Category Limits',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                  ),
                  const SizedBox(height: 12),

                  if (_budgets.isEmpty)
                    Container(
                      padding: const EdgeInsets.all(32),
                      alignment: Alignment.center,
                      child: Column(
                        children: [
                          const Icon(Icons.pie_chart_outline, size: 48, color: AppColors.textMuted),
                          const SizedBox(height: 12),
                          const Text('No category budgets configured yet'),
                          const SizedBox(height: 16),
                          ElevatedButton(onPressed: _showAddBudgetDialog, child: const Text('Create First Budget')),
                        ],
                      ),
                    )
                  else
                    ..._budgets.map((b) => BudgetProgressBar(budget: b)),
                ],
              ),
            ),
    );
  }
}
