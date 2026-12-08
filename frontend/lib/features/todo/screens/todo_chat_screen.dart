import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/services/notification_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/mindful_illustrations.dart';
import '../../../shared/services/finance_api_service.dart';

class TodoChatScreen extends ConsumerStatefulWidget {
  final String selectedDate;
  final String currentDay;

  const TodoChatScreen({
    super.key,
    required this.selectedDate,
    required this.currentDay,
  });

  @override
  ConsumerState<TodoChatScreen> createState() => _TodoChatScreenState();
}

class _TodoChatScreenState extends ConsumerState<TodoChatScreen> {
  final TextEditingController _msgController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  final List<Map<String, dynamic>> _messages = [];
  List<Map<String, dynamic>>? _pendingBulkItems;
  bool _isSending = false;
  bool _didMutate = false;

  @override
  void initState() {
    super.initState();
    NotificationService.instance.todoChatUpdateCounter.addListener(_onProactiveUpdate);
    _initChat();
  }

  Future<void> _initChat() async {
    await NotificationService.instance.checkAndFireAssistantMonitor();
    await _loadHistory(seedGreetingIfEmpty: true);
  }

  void _onProactiveUpdate() {
    if (mounted) _loadHistory(seedGreetingIfEmpty: false);
  }

  Future<void> _loadHistory({required bool seedGreetingIfEmpty}) async {
    final api = ref.read(financeApiServiceProvider);
    final saved = await api.getTodoChatHistory();
    if (!mounted) return;
    if (saved.isEmpty && seedGreetingIfEmpty) {
      final greeting = {
        'role': 'assistant',
        'content':
            'Hi! I\'m Blue, your personal assistant.\n\n'
            'I\'ll brief you each morning on what\'s lined up, check in with you in the evening, '
            'and reschedule or follow up at night whenever you ask. You can also ask me anything '
            'about your tasks, diary memories, or finances!',
      };
      setState(() {
        _messages
          ..clear()
          ..add(greeting);
      });
      await api.saveTodoChatHistory(_messages);
    } else {
      setState(() {
        _messages
          ..clear()
          ..addAll(saved);
      });
    }
    _scrollToBottom();
  }

  Future<void> _persistHistory() async {
    await ref.read(financeApiServiceProvider).saveTodoChatHistory(_messages);
  }

  Future<void> _clearHistory() async {
    await ref.read(financeApiServiceProvider).clearTodoChatHistory();
    await _loadHistory(seedGreetingIfEmpty: true);
  }

  @override
  void dispose() {
    NotificationService.instance.todoChatUpdateCounter.removeListener(_onProactiveUpdate);
    _msgController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent + 120,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _confirmBulkTasks() async {
    final items = _pendingBulkItems;
    if (items == null || items.isEmpty) return;

    final actions = items.map<Map<String, dynamic>>((item) {
      final kind = (item['kind'] ?? 'routine').toString();
      if (kind == 'dated_todo') {
        return {
          'action_type': 'add_dated_todo',
          'payload': {
            'title': item['title'] ?? 'Task',
            'startDate': item['startDate'] ?? widget.selectedDate,
            'endDate': item['endDate'] ?? item['startDate'] ?? widget.selectedDate,
            'sectionId': item['sectionId'] ?? 'mrng',
            'note': item['note'],
            'notifyEnabled': item['notifyEnabled'] == true,
            'notifyTime': item['notifyTime'],
          },
        };
      }
      return {
        'action_type': 'add_routine',
        'payload': {
          'category': item['title'] ?? 'Routine',
          'icon': item['icon'] ?? '🌸',
          'sectionId': item['sectionId'] ?? 'mrng',
          'timeOfDay': item['timeOfDay'] ?? 'Daily Routine',
          'activeDays': item['activeDays'],
          'notifyEnabled': item['notifyEnabled'] == true,
          'notifyTime': item['notifyTime'],
        },
      };
    }).toList();

    final count = await ref.read(financeApiServiceProvider).executeTodoChatActions(
          actions,
          selectedDate: widget.selectedDate,
          currentDay: widget.currentDay,
        );
    setState(() {
      _pendingBulkItems = null;
      _didMutate = true;
      _messages.add({
        'role': 'assistant',
        'content': '✅ Confirmed! Added **$count** arranged task(s) to your planner.',
      });
    });
    await _persistHistory();
    _scrollToBottom();
  }

  void _cancelBulkTasks() {
    setState(() {
      _pendingBulkItems = null;
      _messages.add({
        'role': 'assistant',
        'content': 'Cancelled bulk upload. Nothing was added — feel free to send another list or edit!',
      });
    });
    _persistHistory();
    _scrollToBottom();
  }

  Future<void> _sendMessage([String? preset]) async {
    final text = (preset ?? _msgController.text).trim();
    if (text.isEmpty || _isSending) return;
    if (preset == null) _msgController.clear();

    setState(() {
      _messages.add({'role': 'user', 'content': text});
      _isSending = true;
    });
    _scrollToBottom();

    // If user types yes/confirm while bulk proposal is active
    final lower = text.toLowerCase();
    if (_pendingBulkItems != null &&
        (lower == 'yes' || lower == 'confirm' || lower == 'ok' || lower == 'add all')) {
      setState(() => _isSending = false);
      await _confirmBulkTasks();
      return;
    }
    if (_pendingBulkItems != null && (lower == 'no' || lower == 'cancel')) {
      setState(() => _isSending = false);
      _cancelBulkTasks();
      return;
    }

    try {
      final history = _messages
          .map((m) => {'role': m['role'].toString(), 'content': m['content'].toString()})
          .toList();
      final res = await ref.read(financeApiServiceProvider).sendTodoChatMessage(
            text,
            history,
            selectedDate: widget.selectedDate,
            currentDay: widget.currentDay,
          );

      final reply = (res['reply'] ?? 'Done!').toString();
      final rawActions = (res['actions'] as List<dynamic>? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();

      List<Map<String, dynamic>>? proposed;
      final immediateActions = <Map<String, dynamic>>[];

      for (final act in rawActions) {
        if (act['action_type'] == 'propose_bulk_tasks') {
          final payload = Map<String, dynamic>.from(act['payload'] ?? {});
          final items = (payload['items'] as List<dynamic>? ?? [])
              .map((e) => Map<String, dynamic>.from(e as Map))
              .toList();
          if (items.isNotEmpty) proposed = items;
        } else {
          immediateActions.add(act);
        }
      }

      var saveFailed = false;
      if (immediateActions.isNotEmpty) {
        final applied = await ref.read(financeApiServiceProvider).executeTodoChatActions(
              immediateActions,
              selectedDate: widget.selectedDate,
              currentDay: widget.currentDay,
            );
        if (applied > 0) _didMutate = true;
        saveFailed = applied == 0;
      }

      if (!mounted) return;
      setState(() {
        if (proposed != null) _pendingBulkItems = proposed;
        _messages.add({
          'role': 'assistant',
          'content': saveFailed
              ? "⚠️ I couldn't save that change, so your planner is unchanged. Please tell me the task name again."
              : reply,
        });
        _isSending = false;
      });
      await _persistHistory();
      _scrollToBottom();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _messages.add({'role': 'assistant', 'content': '⚠️ Error: $e'});
        _isSending = false;
      });
      await _persistHistory();
    }
  }

  @override
  Widget build(BuildContext context) {
    const pinkAccent = AppColors.primary;
    const purpleAccent = AppColors.primaryDark;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.pop(context, _didMutate);
      },
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          backgroundColor: AppColors.background,
          foregroundColor: AppColors.textPrimary,
          elevation: 0,
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: () => Navigator.pop(context, _didMutate),
          ),
          title: const Row(
            children: [
              WavingAssistantBuddyIcon(size: 32),
              SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Blue • Personal Assistant', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                  Text('Daily Briefings • Check-ins • Planner', style: TextStyle(fontSize: 11, color: AppColors.textSecondary)),
                ],
              ),
            ],
          ),
          actions: [
            IconButton(
              icon: const Icon(Icons.delete_outline_rounded),
              tooltip: 'Clear chat history',
              onPressed: _clearHistory,
            ),
          ],
        ),
        body: Column(
          children: [
            // Quick Prompt Chips
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: Row(
                children: [
                  ActionChip(
                    label: const Text('☀️ Today\'s work', style: TextStyle(fontSize: 11)),
                    onPressed: () => _sendMessage('What work do I have for today?'),
                  ),
                  const SizedBox(width: 6),
                  ActionChip(
                    label: const Text('⏳ What\'s pending?', style: TextStyle(fontSize: 11)),
                    onPressed: () => _sendMessage('What tasks are still pending today?'),
                  ),
                  const SizedBox(width: 6),
                  ActionChip(
                    label: const Text('🌙 Come back at night', style: TextStyle(fontSize: 11)),
                    onPressed: () => _sendMessage('Come back again at night and ask me'),
                  ),
                  const SizedBox(width: 6),
                  ActionChip(
                    label: const Text('📋 Copy routine to tomorrow', style: TextStyle(fontSize: 11)),
                    onPressed: () => _sendMessage('Copy my routine to tomorrow date also'),
                  ),
                ],
              ),
            ),

            // Chat Messages
            Expanded(
              child: ListView.builder(
                controller: _scrollController,
                padding: const EdgeInsets.all(14),
                itemCount: _messages.length + (_pendingBulkItems != null ? 1 : 0),
                itemBuilder: (ctx, i) {
                  if (_pendingBulkItems != null && i == _messages.length) {
                    return _buildBulkConfirmationCard(_pendingBulkItems!, pinkAccent, purpleAccent);
                  }
                  final msg = _messages[i];
                  final isUser = msg['role'] == 'user';
                  return Align(
                    alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.82),
                      decoration: BoxDecoration(
                        color: isUser ? AppColors.primary : AppColors.surface,
                        borderRadius: BorderRadius.circular(20),
                        border: isUser ? null : Border.all(color: AppColors.border),
                      ),
                      child: Text(
                        msg['content'].toString(),
                        style: TextStyle(
                          fontSize: 13.5,
                          height: 1.45,
                          color: isUser ? Colors.white : AppColors.textPrimary,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),

            if (_isSending)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 6),
                child: LinearProgressIndicator(minHeight: 2, color: pinkAccent),
              ),

            // Input Bar (supports multi-line paste for big task lists)
            Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(top: BorderSide(color: Color(0xFFF3DFD8))),
              ),
              child: SafeArea(
                top: false,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _msgController,
                        minLines: 1,
                        maxLines: 6,
                        textInputAction: TextInputAction.newline,
                        decoration: InputDecoration(
                          hintText: 'Type a command or paste a big list of tasks...',
                          hintStyle: const TextStyle(fontSize: 13),
                          filled: true,
                          fillColor: const Color(0xFFFAF6F5),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(16),
                            borderSide: const BorderSide(color: Color(0xFFF3DFD8)),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FloatingActionButton.small(
                      backgroundColor: pinkAccent,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      onPressed: _isSending ? null : () => _sendMessage(),
                      child: const Icon(Icons.send_rounded, size: 18),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBulkConfirmationCard(
    List<Map<String, dynamic>> items,
    Color pinkAccent,
    Color purpleAccent,
  ) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: purpleAccent.withValues(alpha: 0.45), width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.playlist_add_check_rounded, color: purpleAccent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Arranged Bulk List (${items.length} tasks) — Confirm?',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ...items.asMap().entries.map((entry) {
            final idx = entry.key + 1;
            final it = entry.value;
            final isDated = it['kind'] == 'dated_todo';
            final timer = it['notifyEnabled'] == true && it['notifyTime'] != null
                ? ' • 🔔 ${it['notifyTime']}'
                : '';
            return Container(
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: const Color(0xFFFAF6F5),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Text('${it['icon'] ?? '✨'} ', style: const TextStyle(fontSize: 15)),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '$idx. ${it['title'] ?? ''}',
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                        ),
                        Text(
                          '${isDated ? 'Date To-Do (${it['startDate'] ?? ''})' : 'Routine'} • Section: ${it['sectionId'] ?? 'mrng'} • ${it['timeOfDay'] ?? 'Daily'}$timer',
                          style: const TextStyle(fontSize: 11, color: Colors.grey),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          }),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: _cancelBulkTasks,
                child: const Text('Cancel', style: TextStyle(color: Color(0xFFE11D48))),
              ),
              const SizedBox(width: 8),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF10B981),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: _confirmBulkTasks,
                icon: const Icon(Icons.check_rounded, size: 16),
                label: Text('Confirm & Add All (${items.length})'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
