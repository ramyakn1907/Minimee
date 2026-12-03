import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/app_colors.dart';
import '../../../shared/models/bank_account_model.dart';
import '../../../shared/services/finance_api_service.dart';
import '../../money_handling/logs/screens/ingestion_logs_screen.dart';

class SmsSyncScreen extends ConsumerStatefulWidget {
  const SmsSyncScreen({super.key});

  @override
  ConsumerState<SmsSyncScreen> createState() => _SmsSyncScreenState();
}

class _SmsSyncScreenState extends ConsumerState<SmsSyncScreen> {
  String _trackingMode = 'email'; // 'email' | 'sms' | 'both'
  bool _hasPermission = false;
  bool _isSyncing = false;
  bool _isLoading = true;
  Map<String, String> _smsMappings = {};
  List<BankAccountModel> _bankAccounts = [];

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    setState(() => _isLoading = true);
    final api = ref.read(financeApiServiceProvider);
    final mode = await api.getTrackingMode();
    final perm = await api.hasSmsPermission();
    final maps = await api.getSmsSenderMappings();
    final banks = await api.getBankAccounts();
    if (!mounted) return;
    setState(() {
      _trackingMode = mode;
      _hasPermission = perm;
      _smsMappings = maps;
      _bankAccounts = banks;
      _isLoading = false;
    });
  }

  Future<void> _setMode(String mode) async {
    await ref.read(financeApiServiceProvider).setTrackingMode(mode);
    setState(() => _trackingMode = mode);
  }

  Future<void> _requestPermission() async {
    final granted = await ref.read(financeApiServiceProvider).requestSmsPermission();
    if (!mounted) return;
    setState(() => _hasPermission = granted);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(granted ? 'SMS permissions granted.' : 'SMS permission denied or unavailable on this device.')),
    );
  }

  Future<void> _handlePendingConfirmations(List<dynamic> pendingList) async {
    for (final raw in pendingList) {
      if (!mounted) return;
      final item = Map<String, dynamic>.from(raw);
      final sender = (item['sender'] ?? '').toString();
      final coreCode = (item['core_code'] ?? sender).toString();
      final suggested = (item['suggested_bank_name'] ?? coreCode).toString();
      final matchedExisting = item['matched_existing_bank']?.toString();
      final preview = (item['sample_preview'] ?? '').toString();
      final txnIds = (item['transaction_ids'] as List<dynamic>? ?? []).map((e) => e.toString()).toList();

      final bankCtrl = TextEditingController(text: matchedExisting ?? suggested);
      final balCtrl = TextEditingController();

      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDlg) {
            final currentName = bankCtrl.text.trim();
            final isNew = currentName.isNotEmpty &&
                _bankAccounts.every((b) => b.name.toLowerCase() != currentName.toLowerCase());
            return AlertDialog(
              title: Text('Confirm Bank for $sender'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'First-time SMS sender "$sender" (core code: $coreCode). Confirm which bank account it belongs to:',
                      style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
                    ),
                    if (preview.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: AppColors.surfaceVariant,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(preview, style: const TextStyle(fontSize: 11.5)),
                      ),
                    ],
                    const SizedBox(height: 12),
                    TextField(
                      controller: bankCtrl,
                      onChanged: (_) => setDlg(() {}),
                      decoration: const InputDecoration(
                        labelText: 'Bank Account Name *',
                        hintText: 'e.g. ICICI Bank',
                      ),
                    ),
                    if (_bankAccounts.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      const Text('Or map to existing bank:', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: _bankAccounts
                            .map((b) => ActionChip(
                                  label: Text(b.name, style: const TextStyle(fontSize: 11)),
                                  onPressed: () {
                                    bankCtrl.text = b.name;
                                    setDlg(() {});
                                  },
                                ))
                            .toList(),
                      ),
                    ],
                    if (isNew) ...[
                      const SizedBox(height: 10),
                      TextField(
                        controller: balCtrl,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(
                          labelText: 'Current Bank Balance (Optional)',
                          prefixText: '₹ ',
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Skip'),
                ),
                ElevatedButton(
                  onPressed: () async {
                    final bname = bankCtrl.text.trim();
                    if (bname.isEmpty) return;
                    final bal = double.tryParse(balCtrl.text.trim());
                    await ref.read(financeApiServiceProvider).confirmSmsSenderBank(
                          coreCode: coreCode,
                          bankAccountName: bname,
                          initialBalance: bal,
                          updateTransactionIds: txnIds,
                        );
                    if (ctx.mounted) Navigator.pop(ctx);
                  },
                  child: const Text('Confirm Bank'),
                ),
              ],
            );
          },
        ),
      );
      await _loadData();
    }
  }

  Future<void> _scanSms({List<Map<String, dynamic>>? customMessages}) async {
    setState(() => _isSyncing = true);
    try {
      final res = await ref.read(financeApiServiceProvider).ingestSmsMessages(customMessages: customMessages);
      setState(() => _isSyncing = false);
      if (!mounted) return;

      final pendingConfirm = res['pending_bank_confirmations'] as List<dynamic>? ?? [];
      if (pendingConfirm.isNotEmpty) {
        await _handlePendingConfirmations(pendingConfirm);
      }

      if (!mounted) return;
      final notifs = res['notifications'] as List<dynamic>? ?? [];
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('SMS Sync Summary'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('SMS Checked: ${res['messages_received']}'),
              Text('Matched "-S" Format: ${res['messages_matched_format']}'),
              Text('Skipped Non-"-S" Format: ${res['messages_skipped_format']}'),
              Text('Blocked OTP/Password: ${res['messages_blocked_sensitive']}'),
              Text('Transactions Extracted: ${res['transactions_extracted']}'),
              Text('Inter-Bank Transfers Saved Directly: ${res['inter_bank_transfers_count'] ?? 0}'),
              if (notifs.isNotEmpty) ...[
                const SizedBox(height: 10),
                const Text('Notifications:', style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.income)),
                ...notifs.map((n) => Text('• $n', style: const TextStyle(fontSize: 12))),
              ],
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Done')),
          ],
        ),
      );
    } catch (e) {
      setState(() => _isSyncing = false);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('SMS sync error: $e')));
    }
  }

  Future<void> _showTestSmsDialog() async {
    final senderCtrl = TextEditingController(text: 'AX-ICICIT-S');
    final bodyCtrl = TextEditingController(
      text: 'Acct XX1234 debited for Rs 650.00 on 02-Dec-26 to Zomato via UPI. Avl Bal Rs 14,350.00.',
    );

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Test / Paste SMS'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: senderCtrl,
              decoration: const InputDecoration(
                labelText: 'SMS Sender Header',
                hintText: 'e.g. AX-ICICIT-S',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: bodyCtrl,
              maxLines: 3,
              decoration: const InputDecoration(labelText: 'SMS Body'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Process SMS')),
        ],
      ),
    );

    if (ok == true) {
      await _scanSms(customMessages: [
        {
          'id': 'sms_test_${DateTime.now().millisecondsSinceEpoch}',
          'sender': senderCtrl.text.trim(),
          'body': bodyCtrl.text.trim(),
          'timestamp': DateTime.now().millisecondsSinceEpoch.toString(),
        }
      ]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isAndroid = ref.read(financeApiServiceProvider).isSmsSupportedDevice;

    return Scaffold(
      appBar: AppBar(
        title: const Text('SMS Tracking & Sources'),
        actions: [
          IconButton(
            icon: const Icon(Icons.receipt_long_outlined),
            tooltip: 'Read & LLM Audit Log (500)',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const IngestionLogsScreen()),
            ),
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const Text(
                  'Transaction Tracking Source',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'email', label: Text('Email'), icon: Icon(Icons.email_outlined)),
                    ButtonSegment(value: 'sms', label: Text('SMS'), icon: Icon(Icons.sms_outlined)),
                    ButtonSegment(value: 'both', label: Text('Both'), icon: Icon(Icons.all_inclusive)),
                  ],
                  selected: {_trackingMode},
                  onSelectionChanged: (s) => _setMode(s.first),
                ),
                const SizedBox(height: 18),

                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppColors.primaryContainer,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Text(
                    'Only SMS headers matching transactional "-S" naming format (e.g. AX-ICICIT-S) are read. OTP, One Time Password, and Password SMS are strictly blocked before reaching the LLM.',
                    style: TextStyle(fontSize: 12.5, height: 1.4),
                  ),
                ),
                const SizedBox(height: 16),

                if (isAndroid) ...[
                  ListTile(
                    tileColor: AppColors.surface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: const BorderSide(color: AppColors.border),
                    ),
                    leading: Icon(
                      _hasPermission ? Icons.verified_user_rounded : Icons.sms_failed_outlined,
                      color: _hasPermission ? AppColors.income : AppColors.warning,
                    ),
                    title: Text(_hasPermission ? 'Android SMS Permission Granted' : 'Grant Android SMS Permission'),
                    subtitle: const Text('Required to scan transactional SMS from your inbox'),
                    trailing: _hasPermission
                        ? null
                        : ElevatedButton(onPressed: _requestPermission, child: const Text('Allow')),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppColors.primary.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppColors.primary.withValues(alpha: 0.25)),
                    ),
                    child: const Row(
                      children: [
                        Icon(Icons.auto_awesome_rounded, color: AppColors.primary),
                        SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Auto-Sync Active: New transactional SMS messages (-S) are read automatically as they arrive. Old messages are skipped.',
                            style: TextStyle(fontSize: 12.5, height: 1.35),
                          ),
                        ),
                      ],
                    ),
                  ),
                ] else
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppColors.warningBackground,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Text(
                      'Live SMS inbox reading runs on Android devices. You can still test/process sample SMS below.',
                      style: TextStyle(fontSize: 12.5),
                    ),
                  ),

                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: _isSyncing ? null : _showTestSmsDialog,
                  icon: const Icon(Icons.science_outlined),
                  label: const Text('Test / Paste SMS Message'),
                ),

                const SizedBox(height: 22),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Confirmed SMS Header → Bank Mappings',
                      style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                    ),
                    Text('${_smsMappings.length}', style: const TextStyle(color: AppColors.textMuted)),
                  ],
                ),
                const SizedBox(height: 8),
                if (_smsMappings.isEmpty)
                  const Text(
                    'No SMS sender mappings confirmed yet. When a new "-S" SMS arrives, you will confirm its bank name once.',
                    style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
                  )
                else
                  ..._smsMappings.entries.map((e) => Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        child: ListTile(
                          title: Text(e.key, style: const TextStyle(fontWeight: FontWeight.w700)),
                          subtitle: Text('Mapped Bank: ${e.value}'),
                          trailing: IconButton(
                            icon: const Icon(Icons.delete_outline, color: AppColors.expense),
                            onPressed: () async {
                              await ref.read(financeApiServiceProvider).deleteSmsSenderMapping(e.key);
                              _loadData();
                            },
                          ),
                        ),
                      )),

                const SizedBox(height: 16),
                OutlinedButton.icon(
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const IngestionLogsScreen()),
                  ),
                  icon: const Icon(Icons.history_rounded),
                  label: const Text('View Read Emails/SMS & LLM Audit Log (500)'),
                ),
              ],
            ),
    );
  }
}
