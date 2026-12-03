import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../shared/models/ingestion_log_model.dart';
import '../../../../shared/services/finance_api_service.dart';

class IngestionLogsScreen extends ConsumerStatefulWidget {
  const IngestionLogsScreen({super.key});

  @override
  ConsumerState<IngestionLogsScreen> createState() => _IngestionLogsScreenState();
}

class _IngestionLogsScreenState extends ConsumerState<IngestionLogsScreen> {
  List<IngestionLogModel> _logs = [];
  bool _isLoading = true;
  String _filter = 'all'; // all, email, sms, llm, blocked, skipped

  @override
  void initState() {
    super.initState();
    _loadLogs();
  }

  Future<void> _loadLogs() async {
    setState(() => _isLoading = true);
    final list = await ref.read(financeApiServiceProvider).getIngestionLogs();
    if (!mounted) return;
    setState(() {
      _logs = list;
      _isLoading = false;
    });
  }

  List<IngestionLogModel> get _filteredLogs {
    return _logs.where((l) {
      switch (_filter) {
        case 'email':
          return l.source == 'email';
        case 'sms':
          return l.source == 'sms';
        case 'ai':
          return l.llmUsed || l.llmPayloadSent != null;
        default:
          return true;
      }
    }).toList();
  }

  void _showLogDetails(IngestionLogModel log) {
    const encoder = JsonEncoder.withIndent('  ');
    final payloadStr = log.llmPayloadSent != null ? encoder.convert(log.llmPayloadSent) : 'Not passed to AI.';
    final responseStr = log.llmResponse != null ? encoder.convert(log.llmResponse) : 'None';

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.78,
        maxChildSize: 0.95,
        builder: (_, scrollCtrl) => Padding(
          padding: const EdgeInsets.all(20),
          child: ListView(
            controller: scrollCtrl,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '${log.source.toUpperCase()} • ${log.sender}',
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                  IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(ctx)),
                ],
              ),
              Text('Timestamp: ${log.timestamp}', style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
              Text('Decision: ${log.decision}', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.primary)),
              if (log.mappedBank != null)
                Text('Mapped Bank: ${log.mappedBank}', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
              const Divider(height: 22),

              const Text('Message Read:', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.surfaceVariant,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: SelectableText(
                  log.messageRead,
                  style: const TextStyle(fontSize: 12.5, height: 1.4),
                ),
              ),
              const SizedBox(height: 16),

              Text(
                log.llmUsed ? 'Exact JSON Passed to AI:' : 'AI Status: Not Passed to AI',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                  color: log.llmUsed ? AppColors.primary : AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.background,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.border),
                ),
                child: SelectableText(
                  payloadStr,
                  style: const TextStyle(fontSize: 11.5, fontFamily: 'monospace'),
                ),
              ),
              if (log.llmResponse != null) ...[
                const SizedBox(height: 16),
                const Text('AI Response:', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.background,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: SelectableText(
                    responseStr,
                    style: const TextStyle(fontSize: 11.5, fontFamily: 'monospace'),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final visible = _filteredLogs;
    return Scaffold(
      appBar: AppBar(
        title: Text('Read & AI Logs (${_logs.length}/500)'),
        actions: [
          IconButton(
            icon: const Icon(Icons.delete_sweep_outlined),
            tooltip: 'Clear Audit Logs',
            onPressed: () async {
              await ref.read(financeApiServiceProvider).clearIngestionLogs();
              _loadLogs();
            },
          ),
          IconButton(icon: const Icon(Icons.refresh_rounded), onPressed: _loadLogs),
        ],
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            color: AppColors.primaryContainer,
            child: const Text(
              'Shows every Email & SMS read and the exact JSON passed to AI (up to 500 recent entries). OTP/password messages are blocked and never sent to AI.',
              style: TextStyle(fontSize: 12, color: AppColors.textPrimary, height: 1.35),
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              children: [
                _chip('all', 'All (${_logs.length})'),
                const SizedBox(width: 8),
                _chip('email', 'Email'),
                const SizedBox(width: 8),
                _chip('sms', 'SMS'),
                const SizedBox(width: 8),
                _chip('ai', 'Passed to AI'),
              ],
            ),
          ),
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : visible.isEmpty
                    ? const Center(
                        child: Text(
                          'No read logs yet. Sync Email or SMS to see activity here.',
                          style: TextStyle(color: AppColors.textSecondary),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.all(14),
                        itemCount: visible.length,
                        itemBuilder: (_, idx) {
                          final l = visible[idx];
                          final isBlocked = l.decision == 'skipped_otp_password';
                          return Card(
                            margin: const EdgeInsets.only(bottom: 10),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                            child: ListTile(
                              onTap: () => _showLogDetails(l),
                              leading: CircleAvatar(
                                backgroundColor: isBlocked
                                    ? AppColors.expenseBackground
                                    : (l.llmUsed ? AppColors.primaryContainer : AppColors.surfaceVariant),
                                child: Icon(
                                  l.source == 'sms' ? Icons.sms_outlined : Icons.email_outlined,
                                  color: isBlocked
                                      ? AppColors.expense
                                      : (l.llmUsed ? AppColors.primary : AppColors.textSecondary),
                                  size: 20,
                                ),
                              ),
                              title: Text(
                                '${l.sender}${l.mappedBank != null ? " • ${l.mappedBank}" : ""}',
                                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    l.messageRead,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                  const SizedBox(height: 4),
                                  Wrap(
                                    spacing: 6,
                                    children: [
                                      _badge(l.decision, isBlocked ? AppColors.expense : AppColors.primary),
                                      _badge(l.llmUsed ? 'LLM Called' : 'No LLM', l.llmUsed ? AppColors.income : AppColors.textMuted),
                                    ],
                                  ),
                                ],
                              ),
                              trailing: const Icon(Icons.chevron_right_rounded),
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }

  Widget _chip(String id, String label) {
    final sel = _filter == id;
    return ChoiceChip(
      label: Text(label, style: const TextStyle(fontSize: 12)),
      selected: sel,
      selectedColor: AppColors.primary,
      labelStyle: TextStyle(color: sel ? Colors.white : AppColors.textPrimary),
      onSelected: (_) => setState(() => _filter = id),
    );
  }

  Widget _badge(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withOpacity(0.12),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: color),
      ),
    );
  }
}
