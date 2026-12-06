import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/theme/app_colors.dart';
import '../../../shared/models/gmail_account_model.dart';
import '../../../shared/models/bank_account_model.dart';
import '../../../shared/services/finance_api_service.dart';
import '../../money_handling/logs/screens/ingestion_logs_screen.dart';

class GmailAllowlistScreen extends ConsumerStatefulWidget {
  final VoidCallback? onSetupCompleted;
  final bool showDoneButton;

  const GmailAllowlistScreen({
    super.key,
    this.onSetupCompleted,
    this.showDoneButton = false,
  });

  @override
  ConsumerState<GmailAllowlistScreen> createState() => _GmailAllowlistScreenState();
}

class _GmailAllowlistScreenState extends ConsumerState<GmailAllowlistScreen> {
  List<GmailAccountConfig> _accounts = [];
  List<BankAccountModel> _bankAccounts = [];
  bool _isLoading = true;
  bool _isSyncing = false;

  static const List<Map<String, String>> _suggestedSenders = [
    {'email': 'alerts@hdfcbank.net', 'name': 'HDFC Bank'},
    {'email': 'alerts@icicibank.com', 'name': 'ICICI Bank'},
    {'email': 'alerts@axisbank.com', 'name': 'Axis Bank'},
    {'email': 'cbsalerts.sbi@alerts.sbi.co.in', 'name': 'SBI Alerts'},
    {'email': 'no-reply@amazon.in', 'name': 'Amazon'},
    {'email': 'noreply@zomato.com', 'name': 'Zomato'},
  ];

  @override
  void initState() {
    super.initState();
    _loadAccounts();
  }

  Future<void> _loadAccounts() async {
    setState(() => _isLoading = true);
    final api = ref.read(financeApiServiceProvider);
    final accounts = await api.getMailAccounts();
    final banks = await api.getBankAccounts();
    if (!mounted) return;
    setState(() {
      _accounts = accounts;
      _bankAccounts = banks;
      _isLoading = false;
    });
  }

  Future<void> _connectGoogleOAuth({String? loginHint}) async {
    try {
      final api = ref.read(financeApiServiceProvider);
      final session = await api.getGoogleAuthSession(
        purpose: 'gmail_sync',
        loginHint: loginHint,
      );
      final uri = Uri.parse(session['auth_url'] ?? '');
      final sessionId = session['session_id'] ?? '';
      if (!await launchUrl(uri, mode: LaunchMode.externalApplication, webOnlyWindowName: '_self')) {
        throw Exception('Could not open the browser for Google sign-in.');
      }

      // Mobile/desktop never get redirected back into the app, so poll the backend until the
      // browser sign-in finishes and then save the connected account.
      if (!kIsWeb && sessionId.isNotEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Finish Google sign-in in the browser, then come back here...')),
          );
        }
        for (var i = 0; i < 90; i++) {
          await Future.delayed(const Duration(seconds: 2));
          if (!mounted) return;
          final email = await api.pollAndSaveGmailAuth(sessionId);
          if (email != null) {
            await _loadAccounts();
            if (!mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Connected Gmail account $email ✨')),
            );
            return;
          }
        }
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Google sign-in was not completed. Please try again.')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not start Google OAuth: $e')),
      );
    }
  }

  Future<void> _showAddOrEditAccountDialog({GmailAccountConfig? existing}) async {
    if (existing == null && _accounts.length >= GmailAccountConfig.maxAccounts) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Maximum 5 Gmail accounts can be tracked in Money Tracker.')),
      );
      return;
    }

    final emailController = TextEditingController(text: existing?.email ?? '');
    final nameController = TextEditingController(text: existing?.displayName ?? '');

    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(existing == null ? 'Add Gmail Account (${_accounts.length}/5)' : 'Edit Gmail Account'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'You can add up to 5 Gmail accounts, each tracking up to 10 bank/app mail IDs.',
              style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: emailController,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(
                labelText: 'Gmail Address',
                hintText: 'e.g. yourname@gmail.com',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: nameController,
              decoration: const InputDecoration(
                labelText: 'Account Label (Optional)',
                hintText: 'e.g. Personal Gmail, Work Gmail',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, 'cancel'), child: const Text('Cancel')),
          if (existing == null || existing.email.trim() != emailController.text.trim())
            OutlinedButton.icon(
              onPressed: () async {
                final email = emailController.text.trim();
                if (email.isEmpty || !email.contains('@')) return;
                await ref.read(financeApiServiceProvider).upsertMailAccount(
                      accountId: existing?.id,
                      email: email,
                      displayName: nameController.text.trim(),
                    );
                if (ctx.mounted) Navigator.pop(ctx, 'oauth');
              },
              icon: const Icon(Icons.login_rounded, size: 16),
              label: const Text('Save & Authorize Google'),
            ),
          ElevatedButton(
            onPressed: () async {
              final email = emailController.text.trim();
              if (email.isEmpty || !email.contains('@')) return;
              await ref.read(financeApiServiceProvider).upsertMailAccount(
                    accountId: existing?.id,
                    email: email,
                    displayName: nameController.text.trim(),
                  );
              if (ctx.mounted) Navigator.pop(ctx, 'save');
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (action == 'oauth') {
      await _loadAccounts();
      await _connectGoogleOAuth(loginHint: emailController.text.trim());
    } else if (action == 'save') {
      await _loadAccounts();
    }
  }

  Future<void> _showAddOrEditSenderDialog(GmailAccountConfig account, {SenderMailRule? existing}) async {
    if (existing == null && account.senders.length >= GmailAccountConfig.maxSendersPerAccount) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Maximum 10 sender mail IDs allowed per Gmail account.')),
      );
      return;
    }

    final emailController = TextEditingController(text: existing?.email ?? '');
    final bankController = TextEditingController(text: existing?.bankAccountName ?? '');
    final nameController = TextEditingController(text: existing?.displayName ?? '');
    final initialBalController = TextEditingController();

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final enteredBank = bankController.text.trim();
          final isNewBank = enteredBank.isNotEmpty &&
              _bankAccounts.every((b) => b.name.toLowerCase() != enteredBank.toLowerCase());

          return AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
            title: Text(existing == null ? 'Add Sender Mail ID (${account.senders.length}/10)' : 'Edit Sender & Bank Mapping'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Account: ${account.email}',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.primary),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: emailController,
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(
                      labelText: 'Sender Email ID *',
                      hintText: 'e.g. alerts@hdfcbank.net',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: bankController,
                    onChanged: (_) => setDialogState(() {}),
                    decoration: const InputDecoration(
                      labelText: 'Mapped Bank Account Name *',
                      hintText: 'e.g. HDFC Savings, SBI, ICICI',
                      helperText: 'Required: Every mail ID must map to one bank account.',
                    ),
                  ),
                  if (_bankAccounts.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    const Text(
                      'Select existing bank:',
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.textSecondary),
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: _bankAccounts.map((b) {
                        return ActionChip(
                          label: Text('${b.name} (₹${b.balance.toStringAsFixed(0)})', style: const TextStyle(fontSize: 11)),
                          onPressed: () {
                            bankController.text = b.name;
                            if (nameController.text.trim().isEmpty) {
                              nameController.text = b.name;
                            }
                            setDialogState(() {});
                          },
                        );
                      }).toList(),
                    ),
                  ],
                  if (isNewBank) ...[
                    const SizedBox(height: 12),
                    TextField(
                      controller: initialBalController,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(
                        labelText: 'Current Balance for "$enteredBank" (₹)',
                        hintText: '0',
                        prefixText: '₹ ',
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  TextField(
                    controller: nameController,
                    decoration: const InputDecoration(
                      labelText: 'Display Label (Optional)',
                      hintText: 'Defaults to bank account name',
                    ),
                  ),
                  if (existing == null) ...[
                    const SizedBox(height: 14),
                    const Text('Quick Picks:', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.textSecondary)),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: _suggestedSenders.map((item) {
                        return ActionChip(
                          label: Text(item['name']!, style: const TextStyle(fontSize: 11)),
                          onPressed: () {
                            emailController.text = item['email']!;
                            bankController.text = item['name']!;
                            nameController.text = item['name']!;
                            setDialogState(() {});
                          },
                        );
                      }).toList(),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
              ElevatedButton(
                onPressed: () async {
                  final sender = emailController.text.trim();
                  final bank = bankController.text.trim();
                  if (sender.isEmpty || !sender.contains('@')) {
                    ScaffoldMessenger.of(ctx).showSnackBar(
                      const SnackBar(content: Text('Please enter a valid sender email address.')),
                    );
                    return;
                  }
                  if (bank.isEmpty) {
                    ScaffoldMessenger.of(ctx).showSnackBar(
                      const SnackBar(content: Text('Please enter the bank account name mapped to this mail ID.')),
                    );
                    return;
                  }
                  final initBal = double.tryParse(initialBalController.text.trim()) ?? 0.0;
                  try {
                    await ref.read(financeApiServiceProvider).addOrUpdateSenderForAccount(
                          accountId: account.id,
                          senderId: existing?.id,
                          senderEmail: sender,
                          bankAccountName: bank,
                          displayName: nameController.text.trim(),
                          initialBankBalance: initBal,
                        );
                    if (ctx.mounted) Navigator.pop(ctx, true);
                  } catch (e) {
                    if (!ctx.mounted) return;
                    ScaffoldMessenger.of(ctx).showSnackBar(
                      SnackBar(content: Text(e.toString().replaceAll('Exception: ', ''))),
                    );
                  }
                },
                child: Text(existing == null ? 'Add Mail ID' : 'Update Mail ID'),
              ),
            ],
          );
        },
      ),
    );

    if (saved == true) {
      _loadAccounts();
    }
  }

  Future<void> _testSender(GmailAccountConfig account, SenderMailRule sender) async {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(child: CircularProgressIndicator()),
    );

    try {
      final result = await ref
          .read(financeApiServiceProvider)
          .testSender(sender.email, accountToken: account.oauthToken);
      if (!mounted) return;
      Navigator.pop(context);

      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Test: ${sender.bankAccountName}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Account: ${account.email}', style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
              Text('Mapped Bank: ${sender.bankAccountName}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.primary)),
              const SizedBox(height: 8),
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
      if (!mounted) return;
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Test failed: $e')));
    }
  }

  Future<void> _runSync() async {
    setState(() => _isSyncing = true);
    try {
      final res = await ref.read(financeApiServiceProvider).syncAllGmailAccounts(lookbackDays: 14);
      setState(() => _isSyncing = false);
      if (!mounted) return;

      final notifications = (res['notifications'] as List<dynamic>? ?? []);
      final errors = (res['errors'] as List<dynamic>? ?? []);
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Gmail Sync Summary'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Accounts Checked: ${res['accounts_synced']}'),
                Text('Emails Processed: ${res['emails_processed']}'),
                Text('Transactions Extracted: ${res['transactions_extracted']}'),
                Text('Pending Your Input: ${res['transactions_pending_clarification']}'),
                Text('Inter-Bank Transfers Saved Directly: ${res['inter_bank_transfers_count'] ?? 0}'),
                Text('Duplicates Skipped: ${res['duplicates_skipped']}'),
                if (notifications.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  const Text(
                    'Inter-Bank Transfer Notifications:',
                    style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.income),
                  ),
                  const SizedBox(height: 4),
                  ...notifications.map((n) => Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text('• $n', style: const TextStyle(fontSize: 12)),
                      )),
                ],
                if (errors.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  const Text('Notes:', style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.warning)),
                  ...errors.map((e) => Text('• $e', style: const TextStyle(fontSize: 12))),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Done')),
          ],
        ),
      );
    } catch (e) {
      setState(() => _isSyncing = false);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Sync error: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text('Gmail Sync & Bank Mapping (${_accounts.length}/5)'),
        actions: [
          IconButton(
            icon: const Icon(Icons.history_rounded),
            tooltip: 'Read Emails/SMS & LLM Audit Log (500)',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const IngestionLogsScreen()),
            ),
          ),
          if (_accounts.length < GmailAccountConfig.maxAccounts)
            IconButton(
              icon: const Icon(Icons.person_add_alt_1_rounded),
              tooltip: 'Add Gmail Account (Manual / OAuth)',
              onPressed: () => _showAddOrEditAccountDialog(),
            ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                Container(
                  padding: const EdgeInsets.all(14),
                  color: AppColors.primaryContainer,
                  child: const Row(
                    children: [
                      Icon(Icons.account_balance_rounded, color: AppColors.primary, size: 22),
                      SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Map each bank/payment sender mail ID to its Bank Account Name. Inter-bank transfers are saved directly and notified; other transactions ask you for details in chat.',
                          style: TextStyle(fontSize: 12, color: AppColors.textPrimary, height: 1.4),
                        ),
                      ),
                    ],
                  ),
                ),

                Expanded(
                  child: _accounts.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(Icons.alternate_email_rounded, size: 54, color: AppColors.textMuted),
                                const SizedBox(height: 12),
                                const Text(
                                  'No Gmail Accounts Added Yet',
                                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
                                ),
                                const SizedBox(height: 6),
                                const Text(
                                  'Connect a Google account via OAuth or enter a Gmail address to map sender mail IDs to bank accounts.',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
                                ),
                                const SizedBox(height: 18),
                                ElevatedButton.icon(
                                  onPressed: () => _connectGoogleOAuth(),
                                  icon: const Icon(Icons.login_rounded),
                                  label: const Text('Connect Google Account (1/5)'),
                                ),
                                const SizedBox(height: 10),
                                OutlinedButton.icon(
                                  onPressed: () => _showAddOrEditAccountDialog(),
                                  icon: const Icon(Icons.edit_note_rounded),
                                  label: const Text('Add Account Email Manually'),
                                ),
                              ],
                            ),
                          ),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
                          itemCount: _accounts.length + (_accounts.length < GmailAccountConfig.maxAccounts ? 1 : 0),
                          itemBuilder: (ctx, idx) {
                            if (idx == _accounts.length) {
                              return Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: OutlinedButton.icon(
                                  onPressed: () => _showAddOrEditAccountDialog(),
                                  icon: const Icon(Icons.add_rounded),
                                  label: Text('Add Another Gmail Account (${_accounts.length}/${GmailAccountConfig.maxAccounts})'),
                                ),
                              );
                            }

                            final acc = _accounts[idx];
                            return Container(
                              margin: const EdgeInsets.only(bottom: 16),
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                color: AppColors.surface,
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(color: AppColors.border),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      CircleAvatar(
                                        backgroundColor: AppColors.primaryContainer,
                                        child: Text(
                                          '${idx + 1}',
                                          style: const TextStyle(color: AppColors.primary, fontWeight: FontWeight.w800),
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              acc.displayName,
                                              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                                            ),
                                            Text(
                                              acc.email,
                                              style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                                            ),
                                          ],
                                        ),
                                      ),
                                      IconButton(
                                        icon: const Icon(Icons.edit_outlined, size: 20, color: AppColors.primary),
                                        tooltip: 'Edit Gmail Account',
                                        onPressed: () => _showAddOrEditAccountDialog(existing: acc),
                                      ),
                                      IconButton(
                                        icon: const Icon(Icons.delete_outline_rounded, size: 20, color: AppColors.expense),
                                        tooltip: 'Delete Gmail Account',
                                        onPressed: () async {
                                          await ref.read(financeApiServiceProvider).deleteMailAccount(acc.id);
                                          _loadAccounts();
                                        },
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  Row(
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                        decoration: BoxDecoration(
                                          color: acc.isOAuthConnected ? AppColors.incomeBackground : AppColors.warningBackground,
                                          borderRadius: BorderRadius.circular(10),
                                        ),
                                        child: Text(
                                          acc.isOAuthConnected ? 'Google Authorized ✓' : 'Needs Google Authorization',
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                            color: acc.isOAuthConnected ? AppColors.income : AppColors.warning,
                                          ),
                                        ),
                                      ),
                                      const Spacer(),
                                      TextButton.icon(
                                        onPressed: () => _connectGoogleOAuth(loginHint: acc.email),
                                        icon: const Icon(Icons.verified_user_outlined, size: 16),
                                        label: Text(acc.isOAuthConnected ? 'Re-auth' : 'Connect Google'),
                                      ),
                                    ],
                                  ),
                                  const Divider(height: 20),

                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(
                                        'Tracked Sender IDs (${acc.senders.length}/${GmailAccountConfig.maxSendersPerAccount})',
                                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                                      ),
                                      if (acc.senders.length < GmailAccountConfig.maxSendersPerAccount)
                                        TextButton.icon(
                                          onPressed: () => _showAddOrEditSenderDialog(acc),
                                          icon: const Icon(Icons.add_circle_outline_rounded, size: 18),
                                          label: const Text('Add Mail ID'),
                                        ),
                                    ],
                                  ),
                                  if (acc.senders.isEmpty)
                                    const Padding(
                                      padding: EdgeInsets.symmetric(vertical: 8),
                                      child: Text(
                                        'No bank/app sender IDs added yet. Tap "+ Add Mail ID" and map it to a bank account.',
                                        style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                                      ),
                                    )
                                  else
                                    ...acc.senders.map((sender) => Container(
                                          margin: const EdgeInsets.only(top: 6),
                                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                          decoration: BoxDecoration(
                                            color: AppColors.background,
                                            borderRadius: BorderRadius.circular(12),
                                            border: Border.all(color: AppColors.border),
                                          ),
                                          child: Row(
                                            children: [
                                              Switch(
                                                value: sender.enabled,
                                                onChanged: (val) async {
                                                  await ref.read(financeApiServiceProvider).toggleSenderForAccount(
                                                        accountId: acc.id,
                                                        senderId: sender.id,
                                                        enabled: val,
                                                      );
                                                  _loadAccounts();
                                                },
                                              ),
                                              Expanded(
                                                child: Column(
                                                  crossAxisAlignment: CrossAxisAlignment.start,
                                                  children: [
                                                    Row(
                                                      children: [
                                                        Flexible(
                                                          child: Text(
                                                            sender.displayName,
                                                            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                                                            overflow: TextOverflow.ellipsis,
                                                          ),
                                                        ),
                                                        const SizedBox(width: 6),
                                                        Container(
                                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                          decoration: BoxDecoration(
                                                            color: AppColors.primaryContainer,
                                                            borderRadius: BorderRadius.circular(6),
                                                          ),
                                                          child: Text(
                                                            'Bank: ${sender.bankAccountName}',
                                                            style: const TextStyle(
                                                              fontSize: 10,
                                                              fontWeight: FontWeight.w700,
                                                              color: AppColors.primary,
                                                            ),
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                    Text(sender.email, style: const TextStyle(fontSize: 11.5, color: AppColors.textSecondary)),
                                                  ],
                                                ),
                                              ),
                                              IconButton(
                                                icon: const Icon(Icons.play_circle_outline_rounded, size: 20, color: AppColors.info),
                                                tooltip: 'Test Sender',
                                                onPressed: () => _testSender(acc, sender),
                                              ),
                                              IconButton(
                                                icon: const Icon(Icons.edit_outlined, size: 18, color: AppColors.primary),
                                                tooltip: 'Edit Sender & Bank Mapping',
                                                onPressed: () => _showAddOrEditSenderDialog(acc, existing: sender),
                                              ),
                                              IconButton(
                                                icon: const Icon(Icons.close_rounded, size: 18, color: AppColors.expense),
                                                tooltip: 'Remove Sender ID',
                                                onPressed: () async {
                                                  await ref.read(financeApiServiceProvider).deleteSenderForAccount(
                                                        accountId: acc.id,
                                                        senderId: sender.id,
                                                      );
                                                  _loadAccounts();
                                                },
                                              ),
                                            ],
                                          ),
                                        )),
                                ],
                              ),
                            );
                          },
                        ),
                ),

                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: const BoxDecoration(
                    color: AppColors.surface,
                    border: Border(top: BorderSide(color: AppColors.border)),
                  ),
                  child: SafeArea(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_accounts.isNotEmpty)
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: AppColors.primary.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: AppColors.primary.withValues(alpha: 0.25)),
                            ),
                            child: const Row(
                              children: [
                                Icon(Icons.auto_awesome_rounded, color: AppColors.primary, size: 20),
                                SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    'Auto-Sync Active: New emails from your mapped bank senders are synced automatically as they arrive. Old emails are skipped.',
                                    style: TextStyle(fontSize: 12, height: 1.35),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        if (widget.showDoneButton) ...[
                          const SizedBox(height: 8),
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton(
                              onPressed: widget.onSetupCompleted ?? () => Navigator.pop(context),
                              child: const Text('Continue to Money Tracker →'),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}
