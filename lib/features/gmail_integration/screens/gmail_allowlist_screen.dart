import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/app_colors.dart';
import '../../../shared/models/sender_model.dart';
import '../../../shared/services/finance_api_service.dart';

class GmailAllowlistScreen extends ConsumerStatefulWidget {
  const GmailAllowlistScreen({super.key});

  @override
  ConsumerState<GmailAllowlistScreen> createState() => _GmailAllowlistScreenState();
}

class _GmailAllowlistScreenState extends ConsumerState<GmailAllowlistScreen> {
  List<AllowedSenderModel> _senders = [];
  bool _isLoading = true;
  bool _isSyncing = false;

  @override
  void initState() {
    super.initState();
    _fetchSenders();
  }

  Future<void> _fetchSenders() async {
    setState(() => _isLoading = true);
    try {
      final list = await ref.read(financeApiServiceProvider).getAllowedSenders();
      setState(() {
        _senders = list;
        _isLoading = false;
      });
    } catch (e) {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _handleAddSender() async {
    final emailController = TextEditingController();
    final nameController = TextEditingController();

    final added = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add Trusted Bank Sender'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Only emails strictly matching your allowlist will be parsed for financial transactions.',
              style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: emailController,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(
                labelText: 'Sender Email Address',
                hintText: 'e.g. alerts@hdfcbank.net',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: nameController,
              decoration: const InputDecoration(
                labelText: 'Display Name (Optional)',
                hintText: 'e.g. HDFC Alerts',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              if (emailController.text.trim().isNotEmpty) {
                await ref.read(financeApiServiceProvider).addAllowedSender(
                      emailController.text.trim(),
                      displayName: nameController.text.trim().isEmpty ? null : nameController.text.trim(),
                    );
                Navigator.pop(ctx, true);
              }
            },
            child: const Text('Add Sender'),
          ),
        ],
      ),
    );

    if (added == true) {
      _fetchSenders();
    }
  }

  Future<void> _testSender(AllowedSenderModel sender) async {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(child: CircularProgressIndicator()),
    );

    try {
      final result = await ref.read(financeApiServiceProvider).testSender(sender.email);
      Navigator.pop(context); // close loader

      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Test: ${sender.displayName}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Messages found: ${result.messagesFound}'),
              Text('Has transaction keywords: ${result.hasTransactionKeywords ? "Yes" : "No"}'),
              const SizedBox(height: 10),
              if (result.sampleSubjects.isNotEmpty) ...[
                const Text('Recent Subjects:', style: TextStyle(fontWeight: FontWeight.w600)),
                ...result.sampleSubjects.map((s) => Text('• $s', style: const TextStyle(fontSize: 12))),
              ],
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
          ],
        ),
      );
    } catch (e) {
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Test failed: $e')));
    }
  }

  Future<void> _runSync() async {
    setState(() => _isSyncing = true);
    try {
      final res = await ref.read(financeApiServiceProvider).syncGmail(lookbackDays: 14);
      setState(() => _isSyncing = false);

      if (!mounted) return;
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Sync Completed'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Emails Processed: ${res['emails_processed']}'),
              Text('Transactions Extracted: ${res['transactions_extracted']}'),
              Text('Auto-Confirmed: ${res['transactions_confirmed']}'),
              Text('Pending Clarifications: ${res['transactions_pending_clarification']}'),
              Text('Duplicates Skipped: ${res['duplicates_skipped']}'),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Done')),
          ],
        ),
      );
    } catch (e) {
      setState(() => _isSyncing = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Sync error: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Gmail Sender Allowlist'),
        actions: [
          IconButton(onPressed: _handleAddSender, icon: const Icon(Icons.add_rounded)),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                // Privacy Notice Banner
                Container(
                  padding: const EdgeInsets.all(16),
                  color: AppColors.infoBackground,
                  child: const Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.shield_outlined, color: AppColors.info, size: 20),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Strict Privacy Filter: Only emails from your configured senders are ingested. Personal emails, promotional newsletters, and unselected senders are never read or stored.',
                          style: TextStyle(fontSize: 12, color: AppColors.textPrimary, height: 1.4),
                        ),
                      ),
                    ],
                  ),
                ),

                Expanded(
                  child: _senders.isEmpty
                      ? Center(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const Icon(Icons.mark_email_unread_outlined, size: 48, color: AppColors.textMuted),
                              const SizedBox(height: 12),
                              const Text('No sender addresses configured yet'),
                              const SizedBox(height: 16),
                              ElevatedButton(onPressed: _handleAddSender, child: const Text('Add Sender Address')),
                            ],
                          ),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.all(16),
                          itemCount: _senders.length,
                          itemBuilder: (ctx, idx) {
                            final sender = _senders[idx];
                            return Container(
                              margin: const EdgeInsets.only(bottom: 10),
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                              decoration: BoxDecoration(
                                color: AppColors.surface,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: AppColors.border),
                              ),
                              child: Row(
                                children: [
                                  Switch(
                                    value: sender.enabled,
                                    onChanged: (val) async {
                                      await ref.read(financeApiServiceProvider).toggleAllowedSender(sender.id, val);
                                      _fetchSenders();
                                    },
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(sender.displayName, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                                        Text(sender.email, style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
                                      ],
                                    ),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.play_circle_outline_rounded, color: AppColors.info, size: 22),
                                    tooltip: 'Test Mailbox Query',
                                    onPressed: () => _testSender(sender),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.delete_outline_rounded, color: AppColors.expense, size: 20),
                                    onPressed: () async {
                                      await ref.read(financeApiServiceProvider).removeAllowedSender(sender.id);
                                      _fetchSenders();
                                    },
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                ),

                // Sync Bar
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: const BoxDecoration(
                    color: AppColors.surface,
                    border: Border(top: BorderSide(color: AppColors.border)),
                  ),
                  child: SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: ElevatedButton.icon(
                      onPressed: _isSyncing ? null : _runSync,
                      icon: _isSyncing
                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                          : const Icon(Icons.sync_rounded),
                      label: Text(_isSyncing ? 'Syncing Allowed Senders...' : 'Sync Transactions Now'),
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}
