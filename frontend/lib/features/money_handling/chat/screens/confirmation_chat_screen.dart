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

  // Strictly in-memory session only (no persisted chat sessions)
  final List<Map<String, String>> _messages = [];
  List<TransactionModel> _pending = [];
  List<TransactionModel> _toReceive = [];
  List<TransactionModel> _toReturn = [];
  List<String> _categories = [];
  String? _activeTxnId;
  bool _selectingReturnList = false;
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
    final dirWord = txn.isIncome ? 'Credit (Received)' : 'Debit (Spent)';
    final bank = (txn.accountName != null && txn.accountName!.isNotEmpty) ? txn.accountName! : 'Bank';
    final balLine = txn.accountBalanceAfter != null
        ? ' • Balance: ₹${txn.accountBalanceAfter!.toStringAsFixed(0)}'
        : '';
    final header = '$bank • $dirWord ₹${txn.amount.toStringAsFixed(0)}$balLine';
    final whoMissing = txn.merchant.trim().isEmpty ||
        txn.merchant == 'Unknown' ||
        txn.merchant == 'Bank Transaction';

    if (whoMissing) {
      final q = txn.isIncome
          ? 'From whom did you receive ₹${txn.amount.toStringAsFixed(0)}?'
          : 'To whom did you send ₹${txn.amount.toStringAsFixed(0)}?';
      return '$header\n\n$q';
    }
    if (txn.allCategories.isEmpty) {
      return '$header (${txn.merchant})\n\nWhich category does this belong to?';
    }
    if ((txn.reason ?? '').trim().isEmpty) {
      return '$header (${txn.merchant})\n\nWhat was the reason for this transaction?';
    }
    final retQ = txn.isIncome
        ? 'Is this returned money from someone, or do you have to return this?'
        : 'Do they need to return this to you, or are you returning money you owed?';
    return '$header (${txn.merchant})\n\n$retQ';
  }

  String _currentChatStep(TransactionModel? active) {
    if (active == null) return 'general';
    if (_selectingReturnList) return 'return_select';
    final lastAssistant = _messages.lastWhere(
      (m) => m['role'] == 'assistant',
      orElse: () => const {'content': ''},
    )['content']!
        .toLowerCase();

    if (lastAssistant.contains('returned money') ||
        lastAssistant.contains('have to return') ||
        lastAssistant.contains('need to return') ||
        lastAssistant.contains('returning money')) {
      return 'return_check';
    }
    if (lastAssistant.contains('reason') && !lastAssistant.contains('category')) {
      return 'reason';
    }
    if (lastAssistant.contains('category') || lastAssistant.contains('categories')) {
      return 'category';
    }
    if (lastAssistant.contains('from whom') || lastAssistant.contains('to whom')) {
      return 'who';
    }
    if (active.merchant.trim().isEmpty ||
        active.merchant == 'Unknown' ||
        active.merchant == 'Bank Transaction') {
      return 'who';
    }
    if (active.allCategories.isEmpty) return 'category';
    if ((active.reason ?? '').trim().isEmpty) return 'reason';
    return 'return_check';
  }

  Future<void> _initSession() async {
    setState(() => _isLoading = true);
    try {
      final api = ref.read(financeApiServiceProvider);
      final pending = await api.getTransactions(status: 'pending_clarification');
      final cats = await api.getCategories();
      final retSplit = await api.getPendingReturnsSplit();
      if (!mounted) return;

      _pending = pending;
      _categories = cats;
      _toReceive = retSplit['to_receive'] ?? [];
      _toReturn = retSplit['to_return'] ?? [];

      if (_activeTxnId == null && pending.isNotEmpty) {
        _activeTxnId = pending.first.id;
      }

      final active = _activeTxn;
      if (active != null && _messages.isEmpty) {
        _messages.add({
          'role': 'assistant',
          'content': _buildPromptForTxn(active, cats),
        });
      }
      setState(() => _isLoading = false);
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _refreshPending({bool announceNextIfSaved = false}) async {
    final prevActiveId = _activeTxnId;
    final api = ref.read(financeApiServiceProvider);
    final pending = await api.getTransactions(status: 'pending_clarification');
    final cats = await api.getCategories();
    final retSplit = await api.getPendingReturnsSplit();
    if (!mounted) return;

    final prevStillPending = prevActiveId != null && pending.any((t) => t.id == prevActiveId);
    setState(() {
      _pending = pending;
      _categories = cats;
      _toReceive = retSplit['to_receive'] ?? [];
      _toReturn = retSplit['to_return'] ?? [];
      _selectingReturnList = false;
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

    await _refreshPending(announceNextIfSaved: true);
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
        title: Text(active != null
            ? 'AI Chat • ${active.accountName ?? "Transaction"}'
            : 'Finance Assistant Chat'),
        actions: [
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

                // Contextual quick-reply chips ONLY for the current question
                if (active != null &&
                    (_currentChatStep(active) == 'category' ||
                        _currentChatStep(active) == 'return_check' ||
                        _currentChatStep(active) == 'return_select'))
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    color: AppColors.background,
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          if (_currentChatStep(active) == 'category') ...[
                            ..._categories.map((c) => Padding(
                                  padding: const EdgeInsets.only(right: 6),
                                  child: ActionChip(
                                    label: Text(c, style: const TextStyle(fontSize: 12)),
                                    onPressed: () => _sendMessage('category is $c'),
                                  ),
                                )),
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: ActionChip(
                                avatar: const Icon(Icons.add, size: 15, color: AppColors.primary),
                                label: const Text('Add Category', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                                onPressed: _promptAddCategoryInChat,
                              ),
                            ),
                          ] else if (_currentChatStep(active) == 'return_check') ...[
                            if (active.isIncome) ...[
                              Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: ActionChip(
                                  backgroundColor: AppColors.incomeBackground,
                                  label: const Text('Returned from someone', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                                  onPressed: () {
                                    if (_toReceive.isEmpty) {
                                      _sendMessage('normal, no return, save');
                                    } else {
                                      setState(() {
                                        _selectingReturnList = true;
                                        _messages.add({
                                          'role': 'user',
                                          'content': 'Returned from someone',
                                        });
                                        _messages.add({
                                          'role': 'assistant',
                                          'content': 'Select which pending amount was returned to you:',
                                        });
                                      });
                                      _scrollToBottom();
                                    }
                                  },
                                ),
                              ),
                              Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: ActionChip(
                                  label: const Text('I have to return this', style: TextStyle(fontSize: 12)),
                                  onPressed: () => _sendMessage('I have to return this, save'),
                                ),
                              ),
                              ActionChip(
                                label: const Text('Normal (No return)', style: TextStyle(fontSize: 12)),
                                onPressed: () => _sendMessage('normal, no return, save'),
                              ),
                            ] else ...[
                              Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: ActionChip(
                                  label: const Text('They have to return to me', style: TextStyle(fontSize: 12)),
                                  onPressed: () => _sendMessage('has to be returned to me, save'),
                                ),
                              ),
                              Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: ActionChip(
                                  backgroundColor: AppColors.warningBackground,
                                  label: const Text('Returning what I owed', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                                  onPressed: () {
                                    if (_toReturn.isEmpty) {
                                      _sendMessage('normal, no return, save');
                                    } else {
                                      setState(() {
                                        _selectingReturnList = true;
                                        _messages.add({
                                          'role': 'user',
                                          'content': 'Returning what I owed',
                                        });
                                        _messages.add({
                                          'role': 'assistant',
                                          'content': 'Select which pending return you are paying back:',
                                        });
                                      });
                                      _scrollToBottom();
                                    }
                                  },
                                ),
                              ),
                              ActionChip(
                                label: const Text('Normal (No return)', style: TextStyle(fontSize: 12)),
                                onPressed: () => _sendMessage('normal, no return, save'),
                              ),
                            ],
                          ] else if (_currentChatStep(active) == 'return_select') ...[
                            ...(active.isIncome ? _toReceive : _toReturn).map((p) => Padding(
                                  padding: const EdgeInsets.only(right: 6),
                                  child: ActionChip(
                                    backgroundColor: AppColors.primaryContainer,
                                    label: Text(
                                      '${p.returnCounterparty ?? p.merchant} • ₹${p.remainingReturnAmount.toStringAsFixed(0)} left',
                                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                                    ),
                                    onPressed: () {
                                      setState(() => _selectingReturnList = false);
                                      _sendMessage('confirm return id ${p.id} amount ${active.amount}');
                                    },
                                  ),
                                )),
                            ActionChip(
                              label: const Text('Cancel', style: TextStyle(fontSize: 12)),
                              onPressed: () => setState(() => _selectingReturnList = false),
                            ),
                          ],
                        ],
                      ),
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
