import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/app_colors.dart';
import '../../../shared/services/finance_api_service.dart';

class DriveWorkspaceScreen extends ConsumerStatefulWidget {
  const DriveWorkspaceScreen({super.key});

  @override
  ConsumerState<DriveWorkspaceScreen> createState() => _DriveWorkspaceScreenState();
}

class _DriveWorkspaceScreenState extends ConsumerState<DriveWorkspaceScreen> {
  Map<String, dynamic>? _driveData;
  bool _isLoading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _fetchStatus();
  }

  Future<void> _fetchStatus() async {
    setState(() => _isLoading = true);
    try {
      final res = await ref.read(financeApiServiceProvider).getDriveStatus();
      setState(() {
        _driveData = res;
        _isLoading = false;
      });
    } catch (e) {
      setState(() {
        _error = e.toString();
        _isLoading = false;
      });
    }
  }

  Future<void> _handleReset() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reset Workspace?'),
        content: const Text(
          'This will re-initialize default JSON files inside your MoneyAssistant Drive folder. Your transactions will be preserved or archived.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.expense),
            child: const Text('Reset Workspace'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await ref.read(financeApiServiceProvider).resetWorkspace();
      _fetchStatus();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Workspace re-initialized successfully.')),
      );
    }
  }

  Future<void> _handleDisconnect() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Disconnect Google Drive?'),
        content: const Text(
          'The app will stop reading your financial data. Your dedicated Drive folder and files will remain safely intact in your Google account.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.expense),
            child: const Text('Disconnect'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await ref.read(financeApiServiceProvider).disconnectDrive();
      _fetchStatus();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Google Drive disconnected safely.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Google Drive Database'),
        actions: [
          IconButton(onPressed: _fetchStatus, icon: const Icon(Icons.refresh_rounded)),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _fetchStatus,
              child: ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  // Status Header Card
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: AppColors.primary,
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: Colors.white.withOpacity(0.15),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: const Icon(Icons.add_to_drive_rounded, color: Colors.white, size: 24),
                            ),
                            const SizedBox(width: 12),
                            const Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Personal Financial Database',
                                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: Colors.white),
                                  ),
                                  Text(
                                    'Encrypted • Zero Centralized Storage',
                                    style: TextStyle(fontSize: 12, color: AppColors.accentLight),
                                  ),
                                ],
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: AppColors.accent,
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: const Text(
                                'Connected',
                                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.white),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 18),
                        const Divider(color: Colors.white24),
                        const SizedBox(height: 12),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text('Drive Folder:', style: TextStyle(color: Colors.white70, fontSize: 13)),
                            Text(
                              _driveData?['folder_name'] ?? 'MoneyAssistant/',
                              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 14),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text('Folder ID:', style: TextStyle(color: Colors.white70, fontSize: 13)),
                            Text(
                              _driveData?['folder_id'] != null
                                  ? '${_driveData!['folder_id'].toString().substring(0, 14)}...'
                                  : 'Active',
                              style: const TextStyle(color: Colors.white70, fontSize: 12, fontFamily: 'monospace'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 24),
                  const Text(
                    'Workspace JSON Files',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                  ),
                  const SizedBox(height: 10),

                  // File list inside Google Drive
                  _buildFileItem('profile.json', 'User profile and configuration', Icons.person_outline),
                  _buildFileItem('transactions.json', 'Financial transactions database', Icons.receipt_long_rounded),
                  _buildFileItem('budgets.json', 'Monthly category spending limits', Icons.pie_chart_outline),
                  _buildFileItem('recurring_payments.json', 'EMIs, subscriptions and bills', Icons.event_repeat_rounded),
                  _buildFileItem('accounts.json', 'Bank accounts and payment sources', Icons.account_balance_outlined),
                  _buildFileItem('categories.json', 'Financial classification taxonomy', Icons.category_outlined),
                  _buildFileItem('settings.json', 'Allowlist and Groq BYOK configuration', Icons.settings_outlined),

                  const SizedBox(height: 28),

                  // Actions
                  OutlinedButton.icon(
                    onPressed: _handleReset,
                    icon: const Icon(Icons.restart_alt_rounded),
                    label: const Text('Reset Workspace Files'),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: _handleDisconnect,
                    style: OutlinedButton.styleFrom(foregroundColor: AppColors.expense),
                    icon: const Icon(Icons.cloud_off_rounded, color: AppColors.expense),
                    label: const Text('Disconnect Google Drive'),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _buildFileItem(String filename, String desc, IconData icon) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          Icon(icon, color: AppColors.primary, size: 20),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(filename, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13, fontFamily: 'monospace')),
                Text(desc, style: const TextStyle(fontSize: 11, color: AppColors.textSecondary)),
              ],
            ),
          ),
          const Icon(Icons.check_circle_rounded, color: AppColors.accent, size: 16),
        ],
      ),
    );
  }
}
