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
  const MoneyHandlingModule({super.key});

  @override
  ConsumerState<MoneyHandlingModule> createState() => MoneyHandlingModuleState();
}

class MoneyHandlingModuleState extends ConsumerState<MoneyHandlingModule> {
  int _currentIndex = 0;
  bool _checkingPrompt = true;
  bool _needsMailPrompt = false;
  int _pendingCount = 0;
  late final VoidCallback _syncListener;

  @override
  void initState() {
    super.initState();
    _syncListener = () {
      if (mounted) _loadPendingCount();
    };
    ref.read(financeApiServiceProvider).syncTick.addListener(_syncListener);
    _checkFirstOpenPrompt();
    _loadPendingCount();
  }

  @override
  void dispose() {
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
    setState(() => _currentIndex = index.clamp(0, 4));
  }

  /// Returns true if an inner tab was popped back to Overview (index 0).
  bool handleBackPress() {
    if (_currentIndex != 0) {
      setState(() => _currentIndex = 0);
      return true;
    }
    return false;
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
        onDestinationSelected: (idx) => setState(() => _currentIndex = idx),
        backgroundColor: Colors.white,
        indicatorColor: const Color(0xFFECE8FF),
        surfaceTintColor: Colors.white,
        elevation: 8,
        height: 66,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        destinations: [
          const NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home_rounded, color: Color(0xFF5B4FE9)),
            label: 'Overview',
          ),
          NavigationDestination(
            icon: Badge(
              isLabelVisible: _pendingCount > 0,
              backgroundColor: const Color(0xFFEF4444),
              label: Text('$_pendingCount'),
              child: const Icon(Icons.help_outline_rounded),
            ),
            selectedIcon: Badge(
              isLabelVisible: _pendingCount > 0,
              backgroundColor: const Color(0xFFEF4444),
              label: Text('$_pendingCount'),
              child: const Icon(Icons.help_rounded, color: Color(0xFF5B4FE9)),
            ),
            label: 'Clarify',
          ),
          const NavigationDestination(
            icon: Icon(Icons.receipt_long_outlined),
            selectedIcon: Icon(Icons.receipt_long_rounded, color: Color(0xFF5B4FE9)),
            label: 'Txns',
          ),
          const NavigationDestination(
            icon: Icon(Icons.pie_chart_outline_rounded),
            selectedIcon: Icon(Icons.pie_chart_rounded, color: Color(0xFF5B4FE9)),
            label: 'Budgets',
          ),
          const NavigationDestination(
            icon: Icon(Icons.event_repeat_outlined),
            selectedIcon: Icon(Icons.event_repeat_rounded, color: Color(0xFF5B4FE9)),
            label: 'Recurring',
          ),
        ],
      ),
    );
  }
}
