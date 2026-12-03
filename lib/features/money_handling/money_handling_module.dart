import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart';
import 'dashboard/screens/dashboard_screen.dart';
import 'transactions/screens/transactions_screen.dart';
import 'budgets/screens/budgets_screen.dart';
import 'recurring_payments/screens/recurring_payments_screen.dart';
import 'settings/screens/finance_settings_screen.dart';

class MoneyHandlingModule extends StatefulWidget {
  const MoneyHandlingModule({super.key});

  @override
  State<MoneyHandlingModule> createState() => _MoneyHandlingModuleState();
}

class _MoneyHandlingModuleState extends State<MoneyHandlingModule> {
  int _currentIndex = 0;

  void _navigateToTab(int index) {
    setState(() => _currentIndex = index);
  }

  @override
  Widget build(BuildContext context) {
    final List<Widget> screens = [
      DashboardScreen(onNavigateTab: _navigateToTab),
      const TransactionsScreen(),
      const BudgetsScreen(),
      const RecurringPaymentsScreen(),
      const FinanceSettingsScreen(),
    ];

    return Scaffold(
      body: IndexedStack(
        index: _currentIndex,
        children: screens,
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _currentIndex,
        onDestinationSelected: (idx) => setState(() => _currentIndex = idx),
        indicatorColor: AppColors.primary.withOpacity(0.12),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.dashboard_outlined),
            selectedIcon: Icon(Icons.dashboard_rounded, color: AppColors.primary),
            label: 'Dashboard',
          ),
          NavigationDestination(
            icon: Icon(Icons.receipt_long_outlined),
            selectedIcon: Icon(Icons.receipt_long_rounded, color: AppColors.primary),
            label: 'Transactions',
          ),
          NavigationDestination(
            icon: Icon(Icons.pie_chart_outline_rounded),
            selectedIcon: Icon(Icons.pie_chart_rounded, color: AppColors.primary),
            label: 'Budgets',
          ),
          NavigationDestination(
            icon: Icon(Icons.event_repeat_outlined),
            selectedIcon: Icon(Icons.event_repeat_rounded, color: AppColors.primary),
            label: 'Recurring',
          ),
          NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings_rounded, color: AppColors.primary),
            label: 'Settings',
          ),
        ],
      ),
    );
  }
}
