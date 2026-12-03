import 'package:flutter/material.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../settings/screens/minimee_settings_screen.dart';

class FinanceSettingsScreen extends StatelessWidget {
  const FinanceSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('Settings & Backup')),
      body: const MinimeeSettingsScreen(),
    );
  }
}
