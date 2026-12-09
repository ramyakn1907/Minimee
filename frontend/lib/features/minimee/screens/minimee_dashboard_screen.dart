import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/mindful_animations.dart';
import '../../../core/widgets/mindful_illustrations.dart';
import '../../../shared/models/dashboard_model.dart';
import '../../../shared/models/todo_model.dart';
import '../../../shared/models/gmail_account_model.dart';
import '../../../shared/services/finance_api_service.dart';

class MinimeeDashboardScreen extends ConsumerStatefulWidget {
  final VoidCallback onOpenMoneyTracker;
  final VoidCallback onOpenTodo;
  final VoidCallback onOpenDiary;
  final VoidCallback onOpenSettings;

  const MinimeeDashboardScreen({
    super.key,
    required this.onOpenMoneyTracker,
    required this.onOpenTodo,
    required this.onOpenDiary,
    required this.onOpenSettings,
  });

  @override
  ConsumerState<MinimeeDashboardScreen> createState() => _MinimeeDashboardScreenState();
}

class _MinimeeDashboardScreenState extends ConsumerState<MinimeeDashboardScreen> {
  String _userName = 'Friend';
  DashboardModel? _finance;
  List<TodoItem> _todos = [];
  List<GmailAccountConfig> _mailAccounts = [];
  Map<String, dynamic> _driveStatus = {};
  bool _isLoading = true;
  MindfulMood? _todayMood;
  String? _todayMoodNote;
  late final VoidCallback _syncListener;

  @override
  void initState() {
    super.initState();
    _syncListener = () {
      if (mounted) _loadHomeData();
    };
    ref.read(financeApiServiceProvider).syncTick.addListener(_syncListener);
    _loadHomeData();
  }

  @override
  void dispose() {
    ref.read(financeApiServiceProvider).syncTick.removeListener(_syncListener);
    super.dispose();
  }

  String _todayKey() {
    final now = DateTime.now();
    return '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  }

  Future<void> _loadHomeData() async {
    setState(() => _isLoading = true);
    try {
      final api = ref.read(financeApiServiceProvider);
      final prefs = await SharedPreferences.getInstance();
      final savedMoodName = prefs.getString('mood_${_todayKey()}');
      final savedMoodNote = prefs.getString('mood_note_${_todayKey()}');
      final profile = await api.getUserProfile();
      final finance = await api.getDashboard();
      final todos = await api.getTodos();
      final mailAccs = await api.getMailAccounts();
      final drive = await api.getDriveStatus();
      if (!mounted) return;
      setState(() {
        _userName = (profile['name'] ?? 'Friend').toString();
        if (_userName.isEmpty) _userName = 'Friend';
        _finance = finance;
        _todos = todos;
        _mailAccounts = mailAccs;
        _driveStatus = drive;
        _todayMood = savedMoodName == null
            ? null
            : MindfulMood.values.where((m) => m.name == savedMoodName).firstOrNull;
        _todayMoodNote = savedMoodNote;
        _isLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _selectMood(MindfulMood mood) async {
    setState(() => _todayMood = mood);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('mood_${_todayKey()}', mood.name);
    if (!mounted) return;
    _openMoodCheckInSheet(mood);
  }

  Future<void> _openMoodCheckInSheet(MindfulMood initialMood) async {
    var activeMood = initialMood;
    final noteCtrl = TextEditingController(text: _todayMoodNote ?? '');

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final others = MindfulMood.values.where((m) => m != activeMood).toList();
          return DraggableScrollableSheet(
            initialChildSize: 0.84,
            maxChildSize: 0.94,
            minChildSize: 0.55,
            builder: (_, scrollCtrl) => ClipRRect(
              borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
              child: Material(
                color: AppColors.background,
                child: AnimatedCloudBackdrop(
                  skyHeight: 320,
                  child: ListView(
                    controller: scrollCtrl,
                    padding: EdgeInsets.fromLTRB(
                      22,
                      14,
                      22,
                      24 + MediaQuery.of(ctx).viewInsets.bottom,
                    ),
                    children: [
                      Center(
                        child: Container(
                          width: 40,
                          height: 4,
                          decoration: BoxDecoration(
                            color: AppColors.border,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          IconButton(
                            onPressed: () => Navigator.pop(ctx),
                            style: IconButton.styleFrom(
                              backgroundColor: AppColors.surface,
                              shape: const CircleBorder(),
                            ),
                            icon: const Icon(Icons.arrow_back_rounded, size: 20),
                          ),
                          const Spacer(),
                        ],
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'How are you really\nfeeling today?',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary,
                          height: 1.2,
                        ),
                      ),
                      const SizedBox(height: 18),

                      // Floating Mood Card surrounded by other pastel mood bubbles (Screen 3 reference)
                      SizedBox(
                        height: 168,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            Positioned(
                              left: 14,
                              top: 26,
                              child: GestureDetector(
                                onTap: () => setSheetState(() => activeMood = others[0]),
                                child: FloatingBob(
                                  amplitude: 4,
                                  phaseOffset: 0.5,
                                  child: MoodBubbleIcon(mood: others[0], size: 40),
                                ),
                              ),
                            ),
                            Positioned(
                              left: 0,
                              bottom: 24,
                              child: GestureDetector(
                                onTap: () => setSheetState(() => activeMood = others[1]),
                                child: FloatingBob(
                                  amplitude: 3.5,
                                  phaseOffset: 1.4,
                                  child: MoodBubbleIcon(mood: others[1], size: 34),
                                ),
                              ),
                            ),
                            Positioned(
                              right: 16,
                              top: 32,
                              child: GestureDetector(
                                onTap: () => setSheetState(() => activeMood = others[2]),
                                child: FloatingBob(
                                  amplitude: 4,
                                  phaseOffset: 2.2,
                                  child: MoodBubbleIcon(mood: others[2], size: 38),
                                ),
                              ),
                            ),
                            Positioned(
                              right: 2,
                              bottom: 20,
                              child: GestureDetector(
                                onTap: () => setSheetState(() => activeMood = others[3]),
                                child: FloatingBob(
                                  amplitude: 3.5,
                                  phaseOffset: 3.1,
                                  child: MoodBubbleIcon(mood: others[3], size: 34),
                                ),
                              ),
                            ),
                            Container(
                              width: 144,
                              height: 156,
                              decoration: BoxDecoration(
                                color: AppColors.surface,
                                borderRadius: BorderRadius.circular(26),
                                boxShadow: [
                                  BoxShadow(
                                    color: activeMood.bubbleColor.withValues(alpha: 0.45),
                                    blurRadius: 24,
                                    offset: const Offset(0, 10),
                                  ),
                                ],
                              ),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  FloatingBob(
                                    amplitude: 3,
                                    child: MoodBubbleIcon(
                                      mood: activeMood,
                                      size: 74,
                                      selected: true,
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  Text(
                                    activeMood.label,
                                    style: const TextStyle(
                                      fontSize: 17,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.textPrimary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),

                      const SizedBox(height: 18),

                      // Reflection & Journal Card
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(color: AppColors.border),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.04),
                              blurRadius: 16,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        ),
                        child: Column(
                          children: [
                            TextField(
                              controller: noteCtrl,
                              maxLines: 3,
                              decoration: InputDecoration(
                                hintText: 'Want to share what\'s on your mind?',
                                filled: true,
                                fillColor: AppColors.background,
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(16),
                                  borderSide: const BorderSide(color: AppColors.border),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(16),
                                  borderSide: const BorderSide(color: AppColors.border),
                                ),
                              ),
                            ),
                            const SizedBox(height: 12),
                            SizedBox(
                              width: double.infinity,
                              height: 46,
                              child: ElevatedButton(
                                onPressed: () async {
                                  final prefs = await SharedPreferences.getInstance();
                                  await prefs.setString('mood_${_todayKey()}', activeMood.name);
                                  await prefs.setString('mood_note_${_todayKey()}', noteCtrl.text.trim());
                                  if (!mounted) return;
                                  setState(() {
                                    _todayMood = activeMood;
                                    _todayMoodNote = noteCtrl.text.trim();
                                  });
                                  if (ctx.mounted) Navigator.pop(ctx);
                                  widget.onOpenDiary();
                                },
                                child: const Text('Journal my mood'),
                              ),
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                Expanded(
                                  child: OutlinedButton(
                                    onPressed: () {
                                      Navigator.pop(ctx);
                                      widget.onOpenTodo();
                                    },
                                    style: OutlinedButton.styleFrom(
                                      backgroundColor: AppColors.peach.withValues(alpha: 0.6),
                                      side: BorderSide.none,
                                      padding: const EdgeInsets.symmetric(vertical: 11),
                                    ),
                                    child: const Text('Review To-Dos', style: TextStyle(fontSize: 12.5)),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: OutlinedButton(
                                    onPressed: () {
                                      Navigator.pop(ctx);
                                      widget.onOpenMoneyTracker();
                                    },
                                    style: OutlinedButton.styleFrom(
                                      backgroundColor: AppColors.peach.withValues(alpha: 0.6),
                                      side: BorderSide.none,
                                      padding: const EdgeInsets.symmetric(vertical: 11),
                                    ),
                                    child: const Text('Check Finances', style: TextStyle(fontSize: 12.5)),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),

                      const SizedBox(height: 18),
                      const Text(
                        'Suggested For you',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 10),
                      BouncyTapCard(
                        onTap: () {
                          Navigator.pop(ctx);
                          widget.onOpenDiary();
                        },
                        child: Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: AppColors.surface,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: AppColors.border),
                          ),
                          child: const Row(
                            children: [
                              SpaceCardIllustration(
                                icon: Icons.spa_rounded,
                                tint: AppColors.primaryDark,
                                bg: AppColors.primaryContainer,
                              ),
                              SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Reflect for 5 mins, stillness',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 14,
                                        color: AppColors.textPrimary,
                                      ),
                                    ),
                                    SizedBox(height: 2),
                                    Text(
                                      'Capture a calm thought in Memories Diary',
                                      style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                                    ),
                                  ],
                                ),
                              ),
                              Icon(Icons.chevron_right_rounded, color: AppColors.textMuted),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  String _greetingText() {
    final hour = DateTime.now().hour;
    if (hour < 12) return 'Good Morning!!!';
    if (hour < 17) return 'Good Afternoon!';
    return 'Good Evening!';
  }

  @override
  Widget build(BuildContext context) {
    final currencyFmt = NumberFormat.currency(symbol: '₹', decimalDigits: 0);
    final pendingTodos = _todos.where((t) => !t.isCompleted).toList();
    final driveConnected = _driveStatus['connected'] == true;

    return Container(
      color: AppColors.background,
      child: RefreshIndicator(
        color: AppColors.primary,
        onRefresh: _loadHomeData,
        child: _isLoading
            ? const Center(child: CircularProgressIndicator(color: AppColors.primary))
            : ListView(
                padding: EdgeInsets.zero,
                children: [
                  // 1. Serene Botanical Greeting Header (Screen 2 Reference)
                  Container(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          AppColors.peach.withValues(alpha: 0.45),
                          AppColors.peach.withValues(alpha: 0.2),
                          AppColors.background,
                        ],
                      ),
                    ),
                    child: Stack(
                      children: [
                        const Positioned.fill(
                          child: IgnorePointer(child: AnimatedBotanicalHeaderArt()),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(22, 10, 22, 22),
                          child: Row(
                            children: [
                              const SizedBox(width: 28),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  children: [
                                    FadeSlideIn(
                                      child: Text(
                                        'Hi, $_userName',
                                        textAlign: TextAlign.center,
                                        style: const TextStyle(
                                          fontSize: 25,
                                          fontWeight: FontWeight.w800,
                                          color: AppColors.textPrimary,
                                          letterSpacing: -0.4,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    FadeSlideIn(
                                      delay: const Duration(milliseconds: 80),
                                      child: Row(
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        children: [
                                          const Icon(
                                            Icons.wb_sunny_outlined,
                                            size: 14,
                                            color: AppColors.textSecondary,
                                          ),
                                          const SizedBox(width: 5),
                                          Text(
                                            _greetingText(),
                                            style: const TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w500,
                                              color: AppColors.textSecondary,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              GestureDetector(
                                onTap: widget.onOpenSettings,
                                child: const FloatingBob(
                                  amplitude: 3,
                                  child: AnimatedMinimeeMascot(size: 44),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),

                  // 2. Main Curved Cream Content Sheet
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 2, 18, 32),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Weekly Strip & Mood Bubbles
                        FadeSlideIn(
                          delay: const Duration(milliseconds: 110),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text(
                                'How are you feeling today?',
                                style: TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                              InkWell(
                                onTap: () => _openMoodCheckInSheet(_todayMood ?? MindfulMood.calm),
                                borderRadius: BorderRadius.circular(10),
                                child: const Padding(
                                  padding: EdgeInsets.all(4),
                                  child: Icon(
                                    Icons.calendar_month_outlined,
                                    size: 19,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),

                        FadeSlideIn(
                          delay: const Duration(milliseconds: 150),
                          child: _WeeklyDayStrip(),
                        ),
                        const SizedBox(height: 14),

                        FadeSlideIn(
                          delay: const Duration(milliseconds: 190),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: MindfulMood.values.asMap().entries.map((entry) {
                              final mood = entry.value;
                              final isSelected = _todayMood == mood;
                              return GestureDetector(
                                onTap: () => _selectMood(mood),
                                child: FloatingBob(
                                  amplitude: isSelected ? 3.5 : 1.5,
                                  phaseOffset: entry.key * 0.9,
                                  child: MoodBubbleIcon(
                                    mood: mood,
                                    size: 50,
                                    selected: isSelected,
                                  ),
                                ),
                              );
                            }).toList(),
                          ),
                        ),

                        const SizedBox(height: 22),

                        // 3. 2x2 High-End Space Grid (Screen 2 Reference)
                        FadeSlideIn(
                          delay: const Duration(milliseconds: 240),
                          child: GridView.count(
                            crossAxisCount: 2,
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            crossAxisSpacing: 14,
                            mainAxisSpacing: 14,
                            childAspectRatio: 1.06,
                            children: [
                              _SpaceGridCard(
                                title: 'Money Tracker',
                                subtitle: currencyFmt.format(_finance?.totalBankBalance ?? 0),
                                icon: Icons.account_balance_wallet_rounded,
                                tint: AppColors.accent,
                                iconBg: AppColors.accentLight,
                                onTap: widget.onOpenMoneyTracker,
                              ),
                              _SpaceGridCard(
                                title: 'To-Do',
                                subtitle: pendingTodos.isEmpty
                                    ? 'All caught up'
                                    : '${pendingTodos.length} waiting',
                                icon: Icons.checklist_rounded,
                                tint: AppColors.peachAccent,
                                iconBg: AppColors.peach,
                                onTap: widget.onOpenTodo,
                              ),
                              _SpaceGridCard(
                                title: 'Memories Diary',
                                subtitle: driveConnected ? 'Drive synced' : 'Connect Drive',
                                icon: Icons.auto_stories_rounded,
                                tint: AppColors.primaryDark,
                                iconBg: AppColors.primaryContainer,
                                onTap: widget.onOpenDiary,
                              ),
                              _SpaceGridCard(
                                title: 'Sync & Backup',
                                subtitle: '${_mailAccounts.length}/5 Gmail active',
                                icon: driveConnected
                                    ? Icons.cloud_done_rounded
                                    : Icons.spa_rounded,
                                tint: AppColors.info,
                                iconBg: AppColors.infoBackground,
                                onTap: widget.onOpenSettings,
                              ),
                            ],
                          ),
                        ),

                        const SizedBox(height: 20),

                        // 4. Finance Snapshot Card (Preserves full live metrics & pending banner)
                        FadeSlideIn(
                          delay: const Duration(milliseconds: 290),
                          child: BouncyTapCard(
                            onTap: widget.onOpenMoneyTracker,
                            child: Container(
                              padding: const EdgeInsets.all(18),
                              decoration: BoxDecoration(
                                color: AppColors.surface,
                                borderRadius: BorderRadius.circular(24),
                                border: Border.all(color: AppColors.border),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.03),
                                    blurRadius: 16,
                                    offset: const Offset(0, 6),
                                  ),
                                ],
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      const Text(
                                        'Financial Calm',
                                        style: TextStyle(
                                          fontSize: 15.5,
                                          fontWeight: FontWeight.w800,
                                          color: AppColors.textPrimary,
                                        ),
                                      ),
                                      const Spacer(),
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                                        decoration: BoxDecoration(
                                          color: AppColors.primaryContainer,
                                          borderRadius: BorderRadius.circular(16),
                                        ),
                                        child: const Text(
                                          'Open →',
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w700,
                                            color: AppColors.primaryDark,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 14),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: _miniMetric(
                                          'Income',
                                          currencyFmt.format(_finance?.totalIncome ?? 0),
                                          AppColors.income,
                                          AppColors.incomeBackground,
                                          icon: Icons.arrow_upward_rounded,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: _miniMetric(
                                          'Spent',
                                          currencyFmt.format(_finance?.totalExpenses ?? 0),
                                          AppColors.expense,
                                          AppColors.expenseBackground,
                                          icon: Icons.arrow_downward_rounded,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: _miniMetric(
                                          'Balance',
                                          currencyFmt.format(_finance?.totalBankBalance ?? 0),
                                          AppColors.textPrimary,
                                          AppColors.surfaceVariant,
                                          icon: Icons.savings_outlined,
                                        ),
                                      ),
                                    ],
                                  ),
                                  if ((_finance?.pendingCount ?? 0) > 0) ...[
                                    const SizedBox(height: 12),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                                      decoration: BoxDecoration(
                                        color: AppColors.warningBackground,
                                        borderRadius: BorderRadius.circular(14),
                                      ),
                                      child: Row(
                                        children: [
                                          const Icon(
                                            Icons.chat_bubble_outline_rounded,
                                            size: 16,
                                            color: AppColors.warning,
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Text(
                                              '${_finance!.pendingCount} transaction(s) waiting for confirmation',
                                              style: const TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w600,
                                                color: AppColors.textPrimary,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ),

                        if (pendingTodos.isNotEmpty) ...[
                          const SizedBox(height: 14),
                          FadeSlideIn(
                            delay: const Duration(milliseconds: 340),
                            child: Container(
                              padding: const EdgeInsets.all(18),
                              decoration: BoxDecoration(
                                color: AppColors.surface,
                                borderRadius: BorderRadius.circular(24),
                                border: Border.all(color: AppColors.border),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.03),
                                    blurRadius: 16,
                                    offset: const Offset(0, 6),
                                  ),
                                ],
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      const Text(
                                        'Today\'s Focus',
                                        style: TextStyle(
                                          fontSize: 15.5,
                                          fontWeight: FontWeight.w800,
                                          color: AppColors.textPrimary,
                                        ),
                                      ),
                                      const Spacer(),
                                      InkWell(
                                        onTap: widget.onOpenTodo,
                                        child: Text(
                                          'See all (${pendingTodos.length})',
                                          style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                            color: AppColors.primaryDark,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 12),
                                  ...pendingTodos.take(3).map(
                                        (t) => Padding(
                                          padding: const EdgeInsets.only(bottom: 8),
                                          child: Row(
                                            children: [
                                              InkWell(
                                                onTap: () async {
                                                  await ref.read(financeApiServiceProvider).toggleTodo(t.id);
                                                  _loadHomeData();
                                                },
                                                borderRadius: BorderRadius.circular(12),
                                                child: const Icon(
                                                  Icons.radio_button_unchecked_rounded,
                                                  size: 20,
                                                  color: AppColors.primary,
                                                ),
                                              ),
                                              const SizedBox(width: 10),
                                              Expanded(
                                                child: Text(
                                                  t.title,
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontSize: 13.5,
                                                    fontWeight: FontWeight.w500,
                                                    color: AppColors.textPrimary,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _miniMetric(String label, String value, Color fg, Color bg, {IconData? icon}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          if (icon != null) ...[
            Icon(icon, size: 15, color: fg),
            const SizedBox(width: 5),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: fg)),
                const SizedBox(height: 2),
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: fg),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _WeeklyDayStrip extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    const labels = ['S', 'M', 'T', 'W', 'T', 'F', 'S'];
    // DateTime.weekday: 1=Mon .. 7=Sun -> map to 0=Sun .. 6=Sat
    final todayIdx = DateTime.now().weekday % 7;

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: List.generate(labels.length, (i) {
        final isToday = i == todayIdx;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: isToday ? AppColors.peach : AppColors.surfaceVariant.withValues(alpha: 0.6),
            border: isToday ? Border.all(color: AppColors.textPrimary, width: 1.2) : null,
          ),
          child: Center(
            child: Text(
              labels[i],
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: isToday ? FontWeight.w800 : FontWeight.w500,
                color: isToday ? AppColors.textPrimary : AppColors.textSecondary,
              ),
            ),
          ),
        );
      }),
    );
  }
}

class _SpaceGridCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final Color tint;
  final Color iconBg;
  final VoidCallback onTap;

  const _SpaceGridCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.tint,
    required this.iconBg,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return BouncyTapCard(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: AppColors.border),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.03),
              blurRadius: 14,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SpaceCardIllustration(icon: icon, tint: tint, bg: iconBg),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                color: AppColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
