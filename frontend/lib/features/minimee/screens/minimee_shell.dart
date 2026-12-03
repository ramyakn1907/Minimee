import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../core/network/api_client.dart';
import '../../../core/services/notification_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../shared/services/finance_api_service.dart';
import '../../money_handling/money_handling_module.dart';
import '../../todo/screens/todo_screen.dart';
import '../../memories_diary/screens/memories_diary_screen.dart';
import '../../settings/screens/minimee_settings_screen.dart';
import '../../gmail_integration/screens/gmail_allowlist_screen.dart';
import '../../google_drive/screens/drive_workspace_screen.dart';
import 'minimee_dashboard_screen.dart';

class MinimeeShell extends ConsumerStatefulWidget {
  final int initialMenuIndex; // 0: Dashboard, 1: Money Tracker, 2: To-Do, 3: Memories Diary, 4: Settings
  final String? openSubScreen; // 'gmail_accounts' | 'drive_backup' | null
  final String? startupBanner;

  const MinimeeShell({
    super.key,
    this.initialMenuIndex = 0,
    this.openSubScreen,
    this.startupBanner,
  });

  @override
  ConsumerState<MinimeeShell> createState() => _MinimeeShellState();
}

class _MinimeeShellState extends ConsumerState<MinimeeShell> with WidgetsBindingObserver {
  late int _selectedIndex;
  final ValueNotifier<int> _moneyTabNotifier = ValueNotifier<int>(0);
  String _userName = 'Friend';
  StreamSubscription<Map<String, dynamic>>? _smsSub;
  Timer? _autoSyncTimer;

  void _switchTab(int index) {
    if (index == _selectedIndex) return;
    setState(() {
      _selectedIndex = index;
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _selectedIndex = widget.initialMenuIndex;
    _loadProfile();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (widget.startupBanner != null && widget.startupBanner!.isNotEmpty && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(widget.startupBanner!)),
        );
      }
      if (widget.openSubScreen == 'gmail_accounts' && mounted) {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const GmailAllowlistScreen()),
        );
      } else if (widget.openSubScreen == 'drive_backup' && mounted) {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const DriveWorkspaceScreen()),
        );
      }
      _attachLiveSmsListener();
      _initNotificationsAndSync();
      _autoSyncTimer ??= Timer.periodic(const Duration(seconds: 45), (_) {
        if (mounted) _runAutoSync();
      });
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _smsSub?.cancel();
    _autoSyncTimer?.cancel();
    _moneyTabNotifier.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _attachLiveSmsListener();
      _runAutoSync();
    }
  }

  static const String _pendingSmsQueueKey = 'pending_sms_queue_v1';

  Future<void> _queuePendingSms(Map<String, dynamic> smsEvent) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawList = prefs.getStringList(_pendingSmsQueueKey) ?? <String>[];
      rawList.add(jsonEncode(smsEvent));
      if (rawList.length > 50) {
        rawList.removeRange(0, rawList.length - 50);
      }
      await prefs.setStringList(_pendingSmsQueueKey, rawList);
    } catch (_) {}
  }

  Future<void> _flushPendingSmsQueue() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawList = prefs.getStringList(_pendingSmsQueueKey) ?? <String>[];
      if (rawList.isEmpty) return;
      final messages = rawList
          .map((item) => Map<String, dynamic>.from(jsonDecode(item) as Map))
          .toList();
      final res = await ref.read(financeApiServiceProvider).ingestSmsMessages(
            customMessages: messages,
          );
      await prefs.remove(_pendingSmsQueueKey);
      if (!mounted) return;
      await _handleSyncNotifications(res);
    } catch (_) {
      // Keep queued SMS intact if backend is still unreachable
    }
  }

  Future<void> _attachLiveSmsListener() async {
    final api = ref.read(financeApiServiceProvider);
    if (!api.isSmsSupportedDevice) return;
    final hasPerm = await api.hasSmsPermission();
    if (!hasPerm) return;

    _smsSub ??= api.incomingSmsStream().listen((smsEvent) async {
      final mode = await api.getTrackingMode();
      if (mode != 'sms' && mode != 'both') return;
      try {
        final res = await api.ingestSmsMessages(customMessages: [smsEvent]);
        if (!mounted) return;
        await _handleSyncNotifications(res);
      } catch (_) {
        await _queuePendingSms(smsEvent);
      }
    });
  }

  Future<void> _initNotificationsAndSync() async {
    await NotificationService.instance.init();
    await NotificationService.instance.requestPermissionIfNeeded();
    await _runAutoSync();
    await ref.read(financeApiServiceProvider).checkBudgetsAndRecurringAlerts();
    await NotificationService.instance.checkAndFirePlannerReminders();
  }

  Future<void> _runAutoSync() async {
    await NotificationService.instance.checkAndFirePlannerReminders();
    await _flushPendingSmsQueue();
    final res = await ref.read(financeApiServiceProvider).runAutoSync();
    if (!mounted || res['skipped'] == true) return;
    await _handleSyncNotifications(res);
  }

  Future<void> _handleSyncNotifications(Map<String, dynamic> res) async {
    final pendingConfirm = (res['pending_bank_confirmations'] as List<dynamic>? ?? []);
    if (pendingConfirm.isNotEmpty) {
      await _promptFirstTimeSmsBanks(pendingConfirm);
    }
    if (!mounted) return;
    final notifs = (res['notifications'] as List<dynamic>? ?? []).map((e) => e.toString()).toList();
    final newSms = (res['new_sms_txns'] as num?)?.toInt() ??
        (res['transactions_extracted'] as num?)?.toInt() ??
        0;
    final newMail = (res['new_email_txns'] as num?)?.toInt() ?? 0;

    for (final n in notifs) {
      await NotificationService.instance.notify(
        title: 'Inter-Bank Transfer Saved',
        body: n,
        category: 'transfer',
      );
    }
    if (notifs.isEmpty && newSms + newMail > 0) {
      await NotificationService.instance.notify(
        title: 'New Transaction Detected',
        body: '${newSms + newMail} new transaction(s) synced. Tap Clarify or AI Chat to add details.',
        category: 'transaction',
      );
    }

    if (!mounted) return;
    if (notifs.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(notifs.first)),
      );
    } else if (newSms + newMail > 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Auto-synced ${newSms + newMail} new transaction(s). Open Chat to review.'),
        ),
      );
    }
  }

  Future<void> _promptFirstTimeSmsBanks(List<dynamic> pendingList) async {
    final api = ref.read(financeApiServiceProvider);
    final bankAccounts = await api.getBankAccounts();
    for (final raw in pendingList) {
      if (!mounted) return;
      final item = Map<String, dynamic>.from(raw);
      final sender = (item['sender'] ?? '').toString();
      final coreCode = (item['core_code'] ?? sender).toString();
      final suggested = (item['suggested_bank_name'] ?? coreCode).toString();
      final matched = item['matched_existing_bank']?.toString();
      final txnIds = (item['transaction_ids'] as List<dynamic>? ?? []).map((e) => e.toString()).toList();
      final bankCtrl = TextEditingController(text: matched ?? suggested);

      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Confirm Bank for $sender'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('New SMS header "$sender" detected. Confirm bank account name:'),
              const SizedBox(height: 10),
              TextField(
                controller: bankCtrl,
                decoration: const InputDecoration(labelText: 'Bank Account Name'),
              ),
              if (bankAccounts.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  children: bankAccounts
                      .map((b) => ActionChip(
                            label: Text(b.name, style: const TextStyle(fontSize: 11)),
                            onPressed: () => bankCtrl.text = b.name,
                          ))
                      .toList(),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Skip')),
            ElevatedButton(
              onPressed: () async {
                final bname = bankCtrl.text.trim();
                if (bname.isEmpty) return;
                await api.confirmSmsSenderBank(
                  coreCode: coreCode,
                  bankAccountName: bname,
                  updateTransactionIds: txnIds,
                );
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('Confirm'),
            ),
          ],
        ),
      );
    }
  }

  Future<void> _showNotificationsSheet() async {
    await NotificationService.instance.markAllRead();
    final items = await NotificationService.instance.getNotifications();
    if (!mounted) return;
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.6,
          maxChildSize: 0.9,
          builder: (_, scrollCtrl) => Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Notifications', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                    if (items.isNotEmpty)
                      TextButton(
                        onPressed: () async {
                          await NotificationService.instance.clearAll();
                          items.clear();
                          setSheetState(() {});
                        },
                        child: const Text('Clear All'),
                      ),
                  ],
                ),
                const Divider(),
                Expanded(
                  child: items.isEmpty
                      ? const Center(
                          child: Text(
                            'No notifications yet.',
                            style: TextStyle(color: AppColors.textSecondary),
                          ),
                        )
                      : ListView.builder(
                          controller: scrollCtrl,
                          itemCount: items.length,
                          itemBuilder: (_, i) {
                            final n = items[i];
                            final icon = n.category == 'transfer'
                                ? Icons.swap_horiz_rounded
                                : n.category == 'budget'
                                    ? Icons.pie_chart_outline_rounded
                                    : n.category == 'recurring'
                                        ? Icons.event_repeat_rounded
                                        : Icons.notifications_active_outlined;
                            return ListTile(
                              leading: CircleAvatar(
                                backgroundColor: AppColors.primaryContainer,
                                child: Icon(icon, size: 19, color: AppColors.primary),
                              ),
                              title: Text(n.title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
                              subtitle: Text(n.body, style: const TextStyle(fontSize: 12.5)),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _loadProfile() async {
    final profile = await ref.read(financeApiServiceProvider).getUserProfile();
    if (!mounted) return;
    setState(() {
      final name = (profile['name'] ?? '').toString().trim();
      _userName = name.isEmpty ? 'Friend' : name;
    });
  }

  String _titleForIndex(int idx) {
    switch (idx) {
      case 1:
        return 'Money Tracker';
      case 2:
        return 'To-Do';
      case 3:
        return 'Memories Diary';
      case 4:
        return 'Settings & Backup';
      default:
        return 'Minimee';
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget body;
    switch (_selectedIndex) {
      case 1:
        body = MoneyHandlingModule(tabNotifier: _moneyTabNotifier);
        break;
      case 2:
        body = const TodoScreen();
        break;
      case 3:
        body = const MemoriesDiaryScreen();
        break;
      case 4:
        body = MinimeeSettingsScreen(onProfileUpdated: _loadProfile);
        break;
      default:
        body = MinimeeDashboardScreen(
          onOpenMoneyTracker: () => _switchTab(1),
          onOpenTodo: () => _switchTab(2),
          onOpenDiary: () => _switchTab(3),
          onOpenSettings: () => _switchTab(4),
        );
    }

    return PopScope(
      canPop: _selectedIndex == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_selectedIndex == 1 && _moneyTabNotifier.value != 0) {
          _moneyTabNotifier.value = 0;
          return;
        }
        if (_selectedIndex != 0) {
          setState(() => _selectedIndex = 0);
        }
      },
      child: Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFFF6F2FF),
        surfaceTintColor: Colors.transparent,
        title: Row(
          children: [
            if (_selectedIndex == 0) ...[
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: AppColors.primaryContainer,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.auto_awesome_rounded, size: 18, color: AppColors.primary),
              ),
              const SizedBox(width: 8),
            ],
            Text(_titleForIndex(_selectedIndex)),
          ],
        ),
        actions: [
          ValueListenableBuilder<int>(
            valueListenable: NotificationService.instance.unreadCount,
            builder: (_, unread, __) => IconButton(
              icon: Badge(
                isLabelVisible: unread > 0,
                backgroundColor: const Color(0xFFEF4444),
                label: Text('$unread'),
                child: const Icon(Icons.notifications_outlined),
              ),
              tooltip: 'Notifications',
              onPressed: _showNotificationsSheet,
            ),
          ),
          if (_selectedIndex != 4)
            IconButton(
              icon: const Icon(Icons.settings_outlined),
              tooltip: 'Settings & Backup',
              onPressed: () => _switchTab(4),
            ),
        ],
      ),
      drawer: Drawer(
        backgroundColor: AppColors.surface,
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Cute Minimee Menu Header
              Container(
                margin: const EdgeInsets.all(14),
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFF5B4FE9), Color(0xFF8B5CF6)],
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
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: Colors.white.withOpacity(0.2),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Icon(Icons.auto_awesome_rounded, color: Colors.white, size: 22),
                        ),
                        const SizedBox(width: 10),
                        const Text(
                          'Minimee',
                          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: Colors.white),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Hi, $_userName! ✨',
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Colors.white),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Local-First Personal Assistant',
                      style: TextStyle(fontSize: 11.5, color: Colors.white.withOpacity(0.85)),
                    ),
                  ],
                ),
              ),

              _buildMenuTile(
                index: 0,
                icon: Icons.home_rounded,
                label: 'Minimee Dashboard',
                subtitle: 'Home overview',
              ),

              const Padding(
                padding: EdgeInsets.fromLTRB(20, 14, 16, 6),
                child: Text(
                  'MENU TABS',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textMuted,
                    letterSpacing: 0.8,
                  ),
                ),
              ),

              _buildMenuTile(
                index: 1,
                icon: Icons.account_balance_wallet_rounded,
                label: 'Money Tracker',
                subtitle: 'Expenses, mail sync & budgets',
              ),
              _buildMenuTile(
                index: 2,
                icon: Icons.checklist_rounded,
                label: 'To-Do',
                subtitle: 'Tasks & reminders',
              ),
              _buildMenuTile(
                index: 3,
                icon: Icons.auto_stories_rounded,
                label: 'Memories Diary',
                subtitle: 'Notion-style journal & photos',
              ),

              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: Divider(),
              ),

              _buildMenuTile(
                index: 4,
                icon: Icons.settings_rounded,
                label: 'Settings',
                subtitle: 'Backup, Groq key & Gmail IDs',
              ),

              const Spacer(),

              const Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  'Stored locally on device storage',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 11, color: AppColors.textMuted),
                ),
              ),
            ],
          ),
        ),
      ),
      body: Column(
        children: [
          ValueListenableBuilder<bool>(
            valueListenable: ApiClient.isWakingServer,
            builder: (_, waking, __) {
              if (!waking) return const SizedBox.shrink();
              return Container(
                width: double.infinity,
                color: const Color(0xFFEDE9FE),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                child: const Row(
                  children: [
                    SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Waking up server, please wait a moment...',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF4C1D95),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
          Expanded(child: body),
        ],
      ),
      ),
    );
  }

  Widget _buildMenuTile({
    required int index,
    required IconData icon,
    required String label,
    required String subtitle,
  }) {
    final selected = _selectedIndex == index;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
      child: ListTile(
        selected: selected,
        selectedTileColor: AppColors.primaryContainer,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        leading: Icon(icon, color: selected ? AppColors.primary : AppColors.textSecondary),
        title: Text(
          label,
          style: TextStyle(
            fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
            color: selected ? AppColors.primary : AppColors.textPrimary,
          ),
        ),
        subtitle: Text(
          subtitle,
          style: const TextStyle(fontSize: 11.5, color: AppColors.textSecondary),
        ),
        onTap: () {
          _switchTab(index);
          Navigator.pop(context); // Close menu drawer
        },
      ),
    );
  }
}
