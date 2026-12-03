import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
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
  bool _isWorking = false;

  @override
  void initState() {
    super.initState();
    _fetchStatus();
  }

  Future<void> _fetchStatus() async {
    setState(() => _isLoading = true);
    try {
      final res = await ref.read(financeApiServiceProvider).getDriveStatus();
      if (!mounted) return;
      setState(() {
        _driveData = res;
        _isLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _connectGoogleDrive() async {
    try {
      final url = await ref.read(financeApiServiceProvider).getGoogleAuthUrl(purpose: 'drive_backup');
      final uri = Uri.parse(url);
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication, webOnlyWindowName: '_self');
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not start Google Drive sign-in: $e')));
    }
  }

  Future<void> _backupNow() async {
    setState(() => _isWorking = true);
    try {
      final res = await ref.read(financeApiServiceProvider).backupToGoogleDrive();
      await _fetchStatus();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Backup saved to Google Drive (${res['account_email']})! ✨')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Backup failed: $e')));
    } finally {
      if (mounted) setState(() => _isWorking = false);
    }
  }

  Future<void> _restoreNow() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Restore Backup to Local Storage?'),
        content: const Text(
          'This will overwrite your current local Minimee data (To-Dos, Money Tracker, Settings) with the snapshot saved in Google Drive.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Restore Now')),
        ],
      ),
    );
    if (confirm != true) return;

    setState(() => _isWorking = true);
    try {
      await ref.read(financeApiServiceProvider).restoreFromGoogleDrive();
      await _fetchStatus();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Restored backup from Google Drive to local storage! 🎉')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Restore failed: $e')));
    } finally {
      if (mounted) setState(() => _isWorking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final connected = _driveData?['connected'] == true;
    final counts = _driveData?['counts'] as Map<String, dynamic>? ?? {};
    final lastBackup = (_driveData?['last_backup_at'] ?? '').toString();

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('Google Drive Backup & Restore'),
        actions: [
          IconButton(onPressed: _fetchStatus, icon: const Icon(Icons.refresh_rounded)),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(20),
              children: [
                // Header Status Card
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFF5B4FE9), Color(0xFF7C3AED)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: Colors.white.withOpacity(0.18),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: const Icon(Icons.add_to_drive_rounded, color: Colors.white, size: 26),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Local-First + Cloud Backup',
                                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Colors.white),
                                ),
                                Text(
                                  connected
                                      ? 'Linked: ${_driveData?['email']}'
                                      : 'Not connected — Data stays local on phone',
                                  style: const TextStyle(fontSize: 12, color: Colors.white70),
                                ),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: connected ? AppColors.accent : Colors.white24,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              connected ? 'Linked' : 'Local Only',
                              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.white),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'Local records ready for backup:\n• ${counts['transactions'] ?? 0} Transactions   • ${counts['todos'] ?? 0} To-Do tasks   • ${counts['budgets'] ?? 0} Budgets',
                        style: const TextStyle(fontSize: 12.5, color: Colors.white, height: 1.5),
                      ),
                      if (lastBackup.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(
                          'Last Backup: $lastBackup',
                          style: const TextStyle(fontSize: 11, color: Colors.white70),
                        ),
                      ],
                    ],
                  ),
                ),

                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppColors.primaryContainer.withOpacity(0.55),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: const Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.info_outline_rounded, color: AppColors.primary, size: 20),
                      SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Your User ID & Password are also saved inside your Google Drive backup (minimee_backup.json → account_credentials), so you can check them there anytime if you forget.',
                          style: TextStyle(fontSize: 12, color: AppColors.textPrimary, height: 1.4),
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 20),

                if (!connected)
                  SizedBox(
                    height: 50,
                    child: ElevatedButton.icon(
                      onPressed: _connectGoogleDrive,
                      icon: const Icon(Icons.login_rounded),
                      label: const Text('Connect Google Drive for Backup'),
                    ),
                  )
                else ...[
                  SizedBox(
                    height: 50,
                    child: ElevatedButton.icon(
                      onPressed: _isWorking ? null : _backupNow,
                      icon: const Icon(Icons.cloud_upload_rounded),
                      label: Text(_isWorking ? 'Working...' : 'Backup Local Data to Google Drive'),
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 48,
                    child: OutlinedButton.icon(
                      onPressed: _isWorking ? null : _restoreNow,
                      icon: const Icon(Icons.cloud_download_rounded, color: AppColors.googleDriveGreen),
                      label: const Text('Restore from Google Drive to Local'),
                    ),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: _connectGoogleDrive,
                    icon: const Icon(Icons.swap_horiz_rounded),
                    label: const Text('Switch Google Drive Account'),
                  ),
                  const SizedBox(height: 12),
                  TextButton.icon(
                    onPressed: () async {
                      await ref.read(financeApiServiceProvider).disconnectDrive();
                      _fetchStatus();
                    },
                    icon: const Icon(Icons.link_off_rounded, color: AppColors.expense),
                    label: const Text('Disconnect Google Drive', style: TextStyle(color: AppColors.expense)),
                  ),
                ],
              ],
            ),
    );
  }
}
