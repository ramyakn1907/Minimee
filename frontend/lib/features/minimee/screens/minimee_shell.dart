import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../core/network/api_client.dart';
import '../../../core/services/notification_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/mindful_illustrations.dart';
import '../../../shared/services/finance_api_service.dart';
import '../../money_handling/money_handling_module.dart';
import '../../money_handling/chat/screens/confirmation_chat_screen.dart';
import '../../todo/screens/todo_screen.dart';
import '../../todo/screens/todo_chat_screen.dart';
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
      NotificationService.instance.scheduleInAppFollowupCheck();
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
      backgroundColor: AppColors.background,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.6,
          maxChildSize: 0.9,
          builder: (_, scrollCtrl) => Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                Container(
                  width: 38,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 14),
                  decoration: BoxDecoration(
                    color: AppColors.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Notifications', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                    if (items.isNotEmpty)
                      TextButton(
                        onPressed: () async {
                          await NotificationService.instance.clearAll();
                          items.clear();
                          setSheetState(() {});
                        },
                        child: const Text('Clear All', style: TextStyle(color: AppColors.primaryDark)),
                      ),
                  ],
                ),
                const Divider(),
                Expanded(
                  child: items.isEmpty
                      ? const Center(
                          child: Text(
                            'All calm — no notifications yet.',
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
                                child: Icon(icon, size: 19, color: AppColors.primaryDark),
                              ),
                              title: Text(n.title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
                              subtitle: Text(n.body, style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
                              trailing: const Icon(Icons.chevron_right_rounded, size: 18, color: AppColors.textMuted),
                              onTap: () {
                                Navigator.pop(ctx);
                                final isTodoNotif = n.category == 'assistant_monitor' ||
                                    n.category == 'todo_category' ||
                                    n.category == 'todo_task';
                                if (isTodoNotif) {
                                  _switchTab(2);
                                  final now = DateTime.now();
                                  const weekdayMap = {
                                    DateTime.monday: 'monday',
                                    DateTime.tuesday: 'tuesday',
                                    DateTime.wednesday: 'wednesday',
                                    DateTime.thursday: 'thursday',
                                    DateTime.friday: 'friday',
                                    DateTime.saturday: 'saturday',
                                    DateTime.sunday: 'sunday',
                                  };
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => TodoChatScreen(
                                        selectedDate: DateFormat('yyyy-MM-dd').format(now),
                                        currentDay: weekdayMap[now.weekday] ?? 'monday',
                                      ),
                                    ),
                                  );
                                } else {
                                  _switchTab(1);
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => const ConfirmationChatScreen(),
                                    ),
                                  );
                                }
                              },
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
        return 'To-Do Planner';
      case 3:
        return 'Memories Diary';
      case 4:
        return 'Settings & Backup';
      default:
        return 'MINIMEE';
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget body;
    switch (_selectedIndex) {
      case 1:
        body = MoneyHandlingModule(key: const ValueKey('money'), tabNotifier: _moneyTabNotifier);
        break;
      case 2:
        body = const TodoScreen(key: ValueKey('todo'));
        break;
      case 3:
        body = const MemoriesDiaryScreen(key: ValueKey('diary'));
        break;
      case 4:
        body = MinimeeSettingsScreen(key: const ValueKey('settings'), onProfileUpdated: _loadProfile);
        break;
      default:
        body = MinimeeDashboardScreen(
          key: const ValueKey('home'),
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
        backgroundColor: AppColors.background,
        appBar: AppBar(
          backgroundColor: _selectedIndex == 0 ? AppColors.peach.withValues(alpha: 0.45) : AppColors.background,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          title: _selectedIndex == 0
              ? Text(
                  'MINIMEE',
                  style: AppTheme.displaySerif(
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 2.6,
                    color: AppColors.textPrimary,
                  ),
                )
              : Text(_titleForIndex(_selectedIndex)),
          actions: [
            ValueListenableBuilder<int>(
              valueListenable: NotificationService.instance.unreadCount,
              builder: (_, unread, __) => IconButton(
                icon: Badge(
                  isLabelVisible: unread > 0,
                  backgroundColor: AppColors.peachAccent,
                  label: Text('$unread'),
                  child: const Icon(Icons.notifications_none_rounded),
                ),
                tooltip: 'Notifications',
                onPressed: _showNotificationsSheet,
              ),
            ),
            if (_selectedIndex != 4)
              IconButton(
                icon: const Icon(Icons.tune_rounded),
                tooltip: 'Settings & Backup',
                onPressed: () => _switchTab(4),
              ),
            const SizedBox(width: 4),
          ],
        ),
        drawer: Drawer(
          backgroundColor: AppColors.background,
          child: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Serene Botanical Menu Header
                Container(
                  margin: const EdgeInsets.all(16),
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [AppColors.peach, AppColors.primaryContainer],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const AnimatedMinimeeMascot(size: 42, showHalo: false),
                          const SizedBox(width: 12),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'MINIMEE',
                                style: AppTheme.displaySerif(
                                  fontSize: 19,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 2.0,
                                ),
                              ),
                              Text(
                                'Hi, $_userName',
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      const Text(
                        'Calm, local-first personal companion',
                        style: TextStyle(fontSize: 11.5, color: AppColors.textSecondary),
                      ),
                    ],
                  ),
                ),

                _buildMenuTile(
                  index: 0,
                  icon: Icons.home_rounded,
                  label: 'Home Space',
                  subtitle: 'Mood check-in & overview',
                ),

                const Padding(
                  padding: EdgeInsets.fromLTRB(20, 14, 16, 6),
                  child: Text(
                    'YOUR SPACES',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      color: AppColors.textMuted,
                      letterSpacing: 1.1,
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
                  label: 'To-Do Planner',
                  subtitle: 'Daily routines & reminders',
                ),
                _buildMenuTile(
                  index: 3,
                  icon: Icons.auto_stories_rounded,
                  label: 'Memories Diary',
                  subtitle: 'Notion-style journal & photos',
                ),

                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                  child: Divider(),
                ),

                _buildMenuTile(
                  index: 4,
                  icon: Icons.settings_rounded,
                  label: 'Settings & Backup',
                  subtitle: 'Drive backup, Groq key & Gmail IDs',
                ),

                const Spacer(),

                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    'Stored privately on device storage',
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
                  color: AppColors.primaryContainer,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  child: const Row(
                    children: [
                      SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AppColors.primaryDark,
                        ),
                      ),
                      SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Waking up server, please wait a moment...',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
            Expanded(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 260),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                child: body,
              ),
            ),
          ],
        ),
        bottomNavigationBar: _selectedIndex == 1
            ? null
            : _SereneBottomBar(
                selectedIndex: _selectedIndex,
                onSelect: _switchTab,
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
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        leading: Icon(icon, color: selected ? AppColors.primaryDark : AppColors.textSecondary),
        title: Text(
          label,
          style: TextStyle(
            fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
            color: selected ? AppColors.textPrimary : AppColors.textPrimary,
          ),
        ),
        subtitle: Text(
          subtitle,
          style: const TextStyle(fontSize: 11.5, color: AppColors.textSecondary),
        ),
        onTap: () {
          _switchTab(index);
          Navigator.pop(context);
        },
      ),
    );
  }
}

/// High-end serene bottom navigation bar matching the reference image:
/// Home, Money, To-Do, Diary, and the animated Tangerine Buddy for Settings/Profile.
class _SereneBottomBar extends StatelessWidget {
  final int selectedIndex;
  final ValueChanged<int> onSelect;

  const _SereneBottomBar({
    required this.selectedIndex,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: const Border(top: BorderSide(color: AppColors.border, width: 0.8)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 16,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 64,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _NavItem(
                icon: Icons.home_outlined,
                selectedIcon: Icons.home_rounded,
                label: 'Home',
                selected: selectedIndex == 0,
                onTap: () => onSelect(0),
              ),
              _NavItem(
                icon: Icons.account_balance_wallet_outlined,
                selectedIcon: Icons.account_balance_wallet_rounded,
                label: 'Money',
                selected: selectedIndex == 1,
                onTap: () => onSelect(1),
              ),
              _NavItem(
                icon: Icons.check_circle_outline_rounded,
                selectedIcon: Icons.check_circle_rounded,
                label: 'To-Do',
                selected: selectedIndex == 2,
                onTap: () => onSelect(2),
              ),
              _NavItem(
                icon: Icons.menu_book_outlined,
                selectedIcon: Icons.menu_book_rounded,
                label: 'Diary',
                selected: selectedIndex == 3,
                onTap: () => onSelect(3),
              ),
              GestureDetector(
                onTap: () => onSelect(4),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: selectedIndex == 4 ? AppColors.peachAccent : Colors.transparent,
                      width: 2,
                    ),
                  ),
                  child: const AnimatedMinimeeMascot(size: 36, showHalo: false),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _NavItem({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 180),
              child: Icon(
                selected ? selectedIcon : icon,
                key: ValueKey(selected),
                size: 22,
                color: selected ? AppColors.textPrimary : AppColors.textMuted,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              label,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? AppColors.textPrimary : AppColors.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
