import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_colors.dart';
import '../../shared/services/finance_api_service.dart';
import 'dashboard/screens/dashboard_screen.dart';
import 'transactions/screens/transactions_screen.dart';
import 'budgets/screens/budgets_screen.dart';
import 'clarifications/screens/pending_clarifications_screen.dart';
import 'recurring_payments/screens/recurring_payments_screen.dart';
import 'widgets/mail_sync_intro_screen.dart';

class MoneyHandlingModule extends ConsumerStatefulWidget {
  final ValueNotifier<int>? tabNotifier;

  const MoneyHandlingModule({super.key, this.tabNotifier});

  @override
  ConsumerState<MoneyHandlingModule> createState() => _MoneyHandlingModuleState();
}

class _MoneyHandlingModuleState extends ConsumerState<MoneyHandlingModule> {
  int _currentIndex = 0;
  bool _checkingPrompt = true;
  bool _needsMailPrompt = false;
  int _pendingCount = 0;
  late final VoidCallback _syncListener;
  VoidCallback? _tabNotifierListener;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.tabNotifier?.value ?? 0;
    if (widget.tabNotifier != null) {
      _tabNotifierListener = () {
        if (mounted && _currentIndex != widget.tabNotifier!.value) {
          setState(() => _currentIndex = widget.tabNotifier!.value);
        }
      };
      widget.tabNotifier!.addListener(_tabNotifierListener!);
    }
    _syncListener = () {
      if (mounted) _loadPendingCount();
    };
    ref.read(financeApiServiceProvider).syncTick.addListener(_syncListener);
    _checkFirstOpenPrompt();
    _loadPendingCount();
  }

  @override
  void dispose() {
    if (_tabNotifierListener != null) {
      widget.tabNotifier?.removeListener(_tabNotifierListener!);
    }
    ref.read(financeApiServiceProvider).syncTick.removeListener(_syncListener);
    super.dispose();
  }

  Future<void> _loadPendingCount() async {
    try {
      final dash = await ref.read(financeApiServiceProvider).getDashboard();
      if (mounted) setState(() => _pendingCount = dash.pendingCount);
    } catch (_) {}
  }

  Future<void> _checkFirstOpenPrompt() async {
    final profile = await ref.read(financeApiServiceProvider).getUserProfile();
    if (!mounted) return;
    setState(() {
      _needsMailPrompt = profile['money_sync_prompted'] != true;
      _checkingPrompt = false;
    });
  }

  void _navigateToTab(int index) {
    final clamped = index.clamp(0, 4);
    setState(() => _currentIndex = clamped);
    if (widget.tabNotifier != null && widget.tabNotifier!.value != clamped) {
      widget.tabNotifier!.value = clamped;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_checkingPrompt) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_needsMailPrompt) {
      return MailSyncIntroScreen(
        onFinished: () {
          setState(() => _needsMailPrompt = false);
        },
      );
    }

    final List<Widget> screens = [
      DashboardScreen(onNavigateTab: _navigateToTab),
      const PendingClarificationsScreen(),
      const TransactionsScreen(),
      const BudgetsScreen(),
      const RecurringPaymentsScreen(),
    ];

    return Scaffold(
      body: IndexedStack(
        index: _currentIndex,
        children: screens,
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _currentIndex,
        onDestinationSelected: _navigateToTab,
        backgroundColor: AppColors.surface,
        indicatorColor: AppColors.primaryContainer,
        surfaceTintColor: Colors.transparent,
        elevation: 4,
        height: 66,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        destinations: [
          const NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home_rounded, color: AppColors.primaryDark),
            label: 'Overview',
          ),
          NavigationDestination(
            icon: Badge(
              isLabelVisible: _pendingCount > 0,
              backgroundColor: AppColors.peachAccent,
              label: Text('$_pendingCount'),
              child: const Icon(Icons.help_outline_rounded),
            ),
            selectedIcon: Badge(
              isLabelVisible: _pendingCount > 0,
              backgroundColor: AppColors.peachAccent,
              label: Text('$_pendingCount'),
              child: const Icon(Icons.help_rounded, color: AppColors.primaryDark),
            ),
            label: 'Clarify',
          ),
          const NavigationDestination(
            icon: Icon(Icons.receipt_long_outlined),
            selectedIcon: Icon(Icons.receipt_long_rounded, color: AppColors.primaryDark),
            label: 'Txns',
          ),
          const NavigationDestination(
            icon: Icon(Icons.pie_chart_outline_rounded),
            selectedIcon: Icon(Icons.pie_chart_rounded, color: AppColors.primaryDark),
            label: 'Budgets',
          ),
          const NavigationDestination(
            icon: Icon(Icons.event_repeat_outlined),
            selectedIcon: Icon(Icons.event_repeat_rounded, color: AppColors.primaryDark),
            label: 'Recurring',
          ),
        ],
      ),
    );
  }
}
