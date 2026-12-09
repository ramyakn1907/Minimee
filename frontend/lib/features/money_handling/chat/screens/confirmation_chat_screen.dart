import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../shared/models/transaction_model.dart';
import '../../../../shared/services/finance_api_service.dart';

class ConfirmationChatScreen extends ConsumerStatefulWidget {
  final TransactionModel? focusTransaction;

  const ConfirmationChatScreen({super.key, this.focusTransaction});

  @override
  ConsumerState<ConfirmationChatScreen> createState() => _ConfirmationChatScreenState();
}

class _ConfirmationChatScreenState extends ConsumerState<ConfirmationChatScreen> {
  final TextEditingController _msgController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  // Persisted session until user presses Delete/Clear
  final List<Map<String, String>> _messages = [];
  List<TransactionModel> _pending = [];
  List<String> _categories = [];
  String? _activeTxnId;
  bool _isLoading = true;
  bool _isSending = false;

  @override
  void initState() {
    super.initState();
    _activeTxnId = widget.focusTransaction?.id;
    _initSession();
  }

  @override
  void dispose() {
    _msgController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  TransactionModel? get _activeTxn {
    if (_pending.isEmpty) return null;
    if (_activeTxnId != null) {
      final hit = _pending.where((t) => t.id == _activeTxnId).toList();
      if (hit.isNotEmpty) return hit.first;
    }
    return _pending.first;
  }

  String _buildPromptForTxn(TransactionModel txn, List<String> cats) {
    final dirWord = txn.isIncome ? 'received' : 'spent';
    final bank = (txn.accountName != null && txn.accountName!.isNotEmpty) ? txn.accountName! : 'Bank';
    final who = (txn.merchant.trim().isEmpty || txn.merchant == 'Unknown' || txn.merchant == 'Bank Transaction')
        ? ''
        : ' (${txn.merchant})';
    return 'Hey! I see an unconfirmed $bank transaction where you $dirWord ₹${txn.amount.toStringAsFixed(0)}$who. Tell me what it was for (or if it\'s split/returnable) and I\'ll sort it out!';
  }

  Future<void> _initSession() async {
    setState(() => _isLoading = true);
    try {
      final api = ref.read(financeApiServiceProvider);
      final pending = await api.getTransactions(status: 'pending_clarification');
      final cats = await api.getCategories();
      final savedHistory = await api.getMoneyChatHistory();
      if (!mounted) return;

      _pending = pending;
      _categories = cats;

      if (_activeTxnId == null && pending.isNotEmpty) {
        _activeTxnId = pending.first.id;
      }

      final active = _activeTxn;
      _messages
        ..clear()
        ..addAll(savedHistory);
      if (_messages.isEmpty) {
        _messages.add({
          'role': 'assistant',
          'content': active != null
              ? 'Hey! I\'m Blue 😊\n\n${_buildPromptForTxn(active, cats)}\n\nOr ask me anything about your balances, spending, splits, or returns!'
              : 'Hey! I\'m Blue, your money buddy 😊\n\nAsk me anything about your balances, spending, splits, returns, or just tell me what you spent/received and I\'ll log it.',
        });
        await api.saveMoneyChatHistory(_messages);
      }
      setState(() => _isLoading = false);
      _scrollToBottom();
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _refreshPending({bool announceNextIfSaved = false}) async {
    final prevActiveId = _activeTxnId;
    final api = ref.read(financeApiServiceProvider);
    final pending = await api.getTransactions(status: 'pending_clarification');
    final cats = await api.getCategories();
    if (!mounted) return;

    final prevStillPending = prevActiveId != null && pending.any((t) => t.id == prevActiveId);
    setState(() {
      _pending = pending;
      _categories = cats;
      if (!prevStillPending) {
        _activeTxnId = pending.isNotEmpty ? pending.first.id : null;
      }
    });

    if (announceNextIfSaved && !prevStillPending && _activeTxn != null) {
      setState(() {
        _messages.add({
          'role': 'assistant',
          'content': 'Next pending transaction:\n\n${_buildPromptForTxn(_activeTxn!, cats)}',
        });
      });
    }
  }

  void _switchActiveTxn(TransactionModel txn) {
    setState(() {
      _activeTxnId = txn.id;
      _messages.add({
        'role': 'assistant',
        'content': _buildPromptForTxn(txn, _categories),
      });
    });
    _scrollToBottom();
  }

  Future<void> _sendMessage([String? presetText]) async {
    final text = (presetText ?? _msgController.text).trim();
    if (text.isEmpty || _isSending) return;
    if (presetText == null) _msgController.clear();

    final api = ref.read(financeApiServiceProvider);
    final historyBefore = List<Map<String, String>>.from(_messages);

    setState(() {
      _messages.add({'role': 'user', 'content': text});
      _isSending = true;
    });
    _scrollToBottom();

    final res = await api.sendChatMessage(
      text,
      historyBefore,
      activeTransactionId: _activeTxnId,
    );
    final reply = (res['reply'] ?? 'Done.').toString();

    if (!mounted) return;
    setState(() {
      _messages.add({'role': 'assistant', 'content': reply});
      _isSending = false;
    });
    await api.saveMoneyChatHistory(_messages);

    await _refreshPending(announceNextIfSaved: false);
    _scrollToBottom();
  }

  void _scrollToBottom() {
    Future.delayed(const Duration(milliseconds: 100), () {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _promptAddCategoryInChat() async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add Category'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Category Name', hintText: 'e.g. Food, Friends'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () {
              if (ctrl.text.trim().isNotEmpty) Navigator.pop(ctx, ctrl.text.trim());
            },
            child: const Text('Add & Use'),
          ),
        ],
      ),
    );
    if (name != null && name.isNotEmpty) {
      final updated = await ref.read(financeApiServiceProvider).addCategory(name);
      if (mounted) setState(() => _categories = updated);
      await _sendMessage('category is $name');
    }
  }

  @override
  Widget build(BuildContext context) {
    final active = _activeTxn;

    return Scaffold(
      appBar: AppBar(
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Blue • Money Assistant', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            Text('Spending • Splits • Returns • Balances', style: TextStyle(fontSize: 11, color: AppColors.textSecondary)),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.delete_outline_rounded),
            tooltip: 'Clear chat',
            onPressed: () async {
              final api = ref.read(financeApiServiceProvider);
              await api.clearMoneyChatHistory();
              final greeting = {
                'role': 'assistant',
                'content': 'Fresh start! What would you like to check or log?',
              };
              if (!mounted) return;
              setState(() {
                _messages
                  ..clear()
                  ..add(greeting);
              });
              await api.saveMoneyChatHistory(_messages);
            },
          ),
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Reload Pending',
            onPressed: () => _refreshPending(),
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                  child: Row(
                    children: [
                      ActionChip(
                        label: const Text('💰 Balances', style: TextStyle(fontSize: 11)),
                        onPressed: () => _sendMessage('What are my current bank balances?'),
                      ),
                      const SizedBox(width: 6),
                      ActionChip(
                        label: const Text('📊 This month', style: TextStyle(fontSize: 11)),
                        onPressed: () => _sendMessage('Summarize my spending by category this month'),
                      ),
                      const SizedBox(width: 6),
                      ActionChip(
                        label: const Text('⏳ Returns', style: TextStyle(fontSize: 11)),
                        onPressed: () => _sendMessage('Show my pending returns'),
                      ),
                      const SizedBox(width: 6),
                      ActionChip(
                        label: const Text('🏷️ Categories', style: TextStyle(fontSize: 11)),
                        onPressed: () => _sendMessage('List my categories'),
                      ),
                    ],
                  ),
                ),
                // Compact selector bar when pending clarifications exist
                if (_pending.isNotEmpty)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: const BoxDecoration(
                      color: AppColors.surfaceVariant,
                      border: Border(bottom: BorderSide(color: AppColors.border)),
                    ),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: _pending.map((txn) {
                          final isSelected = active?.id == txn.id;
                          return Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              selected: isSelected,
                              selectedColor: AppColors.primary,
                              label: Text(
                                '${txn.accountName ?? "Bank"} • ₹${txn.amount.toStringAsFixed(0)} (${txn.merchant})',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: isSelected ? Colors.white : AppColors.textPrimary,
                                ),
                              ),
                              onSelected: (_) => _switchActiveTxn(txn),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  ),

                // In-memory Chat Messages
                Expanded(
                  child: _messages.isEmpty
                      ? ListView(
                          padding: const EdgeInsets.all(20),
                          children: [
                            const CircleAvatar(
                              radius: 26,
                              backgroundColor: AppColors.primaryContainer,
                              child: Icon(Icons.auto_awesome_rounded, size: 26, color: AppColors.primaryDark),
                            ),
                            const SizedBox(height: 12),
                            const Text(
                              'Hi, I\'m Blue — All Caught Up!',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                            ),
                            const SizedBox(height: 8),
                            const Text(
                              'Ask me anytime about your balances, adding or editing transactions, categories, or pending returns.',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 13, color: AppColors.textSecondary, height: 1.45),
                            ),
                            const SizedBox(height: 18),
                            Wrap(
                              alignment: WrapAlignment.center,
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                ActionChip(
                                  label: const Text('list categories'),
                                  onPressed: () => _sendMessage('list categories'),
                                ),
                                ActionChip(
                                  label: const Text('what is my balance?'),
                                  onPressed: () => _sendMessage('what is my balance?'),
                                ),
                                ActionChip(
                                  label: const Text('show pending returns'),
                                  onPressed: () => _sendMessage('show pending returns'),
                                ),
                              ],
                            ),
                          ],
                        )
                      : ListView.builder(
                          controller: _scrollController,
                          padding: const EdgeInsets.all(14),
                          itemCount: _messages.length,
                          itemBuilder: (_, idx) {
                            final msg = _messages[idx];
                            final isUser = msg['role'] == 'user';
                            return Align(
                              alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
                              child: Container(
                                margin: const EdgeInsets.only(bottom: 10),
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                constraints: BoxConstraints(
                                  maxWidth: MediaQuery.of(context).size.width * 0.82,
                                ),
                                decoration: BoxDecoration(
                                  color: isUser ? AppColors.primary : AppColors.surface,
                                  borderRadius: BorderRadius.circular(20),
                                  border: isUser ? null : Border.all(color: AppColors.border),
                                ),
                                child: Text(
                                  msg['content'] ?? '',
                                  style: TextStyle(
                                    color: isUser ? Colors.white : AppColors.textPrimary,
                                    fontSize: 13.5,
                                    height: 1.4,
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                ),

                // Message Input Bar
                Container(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                  decoration: const BoxDecoration(
                    color: AppColors.surface,
                    border: Border(top: BorderSide(color: AppColors.border)),
                  ),
                  child: SafeArea(
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _msgController,
                            textInputAction: TextInputAction.send,
                            onSubmitted: (_) => _sendMessage(),
                            decoration: InputDecoration(
                              hintText: active != null
                                  ? 'Reply (e.g. to Rahul for dinner, category Friends)...'
                                  : 'Ask or command (e.g. paid 500 to Rahul for dinner)...',
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton.filled(
                          onPressed: _isSending ? null : () => _sendMessage(),
                          icon: _isSending
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                                )
                              : const Icon(Icons.send_rounded),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}
