import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/app_colors.dart';
import '../../../shared/services/finance_api_service.dart';
import '../../gmail_integration/screens/gmail_allowlist_screen.dart';
import '../../sms_integration/screens/sms_sync_screen.dart';

class MailSyncIntroScreen extends ConsumerStatefulWidget {
  final VoidCallback onFinished;

  const MailSyncIntroScreen({super.key, required this.onFinished});

  @override
  ConsumerState<MailSyncIntroScreen> createState() => _MailSyncIntroScreenState();
}

class _MailSyncIntroScreenState extends ConsumerState<MailSyncIntroScreen> {
  Future<void> _skipManualOnly() async {
    await ref.read(financeApiServiceProvider).markMoneySyncPrompted(value: true);
    widget.onFinished();
  }

  Future<void> _setupSmsSync() async {
    final api = ref.read(financeApiServiceProvider);
    await api.markMoneySyncPrompted(value: true);
    await api.setTrackingMode('sms');
    if (api.isSmsSupportedDevice) {
      await api.requestSmsPermission();
    }
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const SmsSyncScreen()),
    );
    if (mounted) widget.onFinished();
  }

  Future<void> _setupGmailSync() async {
    await ref.read(financeApiServiceProvider).markMoneySyncPrompted(value: true);
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => GmailAllowlistScreen(
          showDoneButton: true,
          onSetupCompleted: () {
            Navigator.pop(context);
            widget.onFinished();
          },
        ),
      ),
    );
    widget.onFinished();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: AppColors.border),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.primary.withOpacity(0.06),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 68,
                    height: 68,
                    decoration: BoxDecoration(
                      color: AppColors.primaryContainer,
                      borderRadius: BorderRadius.circular(22),
                    ),
                    child: const Icon(Icons.mark_email_read_rounded, color: AppColors.primary, size: 34),
                  ),
                  const SizedBox(height: 18),
                  const Text(
                    'Welcome to Money Tracker 💰',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'Choose how to track transactions automatically',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.primary),
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'Enable automatic "-S" bank SMS tracking on your phone, link up to 5 Gmail accounts, or track manually. Everything saves right on your local phone storage!',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13, color: AppColors.textSecondary, height: 1.45),
                  ),
                  const SizedBox(height: 24),
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: ElevatedButton.icon(
                      onPressed: _setupSmsSync,
                      icon: const Icon(Icons.sms_rounded),
                      label: const Text('Enable SMS Auto-Tracking'),
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: OutlinedButton.icon(
                      onPressed: _setupGmailSync,
                      icon: const Icon(Icons.mark_email_read_rounded),
                      label: const Text('Sync My Gmail'),
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: TextButton(
                      onPressed: _skipManualOnly,
                      child: const Text('No, Track Manually For Now'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
