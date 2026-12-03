import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../../core/theme/app_colors.dart';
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

  @override
  void initState() {
    super.initState();
    _loadHomeData();
  }

  Future<void> _loadHomeData() async {
    setState(() => _isLoading = true);
    try {
      final api = ref.read(financeApiServiceProvider);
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
        _isLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  String _greetingText() {
    final hour = DateTime.now().hour;
    if (hour < 12) return 'Good Morning';
    if (hour < 17) return 'Good Afternoon';
    return 'Good Evening';
  }

  @override
  Widget build(BuildContext context) {
    final currencyFmt = NumberFormat.currency(symbol: '₹', decimalDigits: 0);
    final pendingTodos = _todos.where((t) => !t.isCompleted).toList();
    final driveConnected = _driveStatus['connected'] == true;

    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0xFFF4EEFF),
            Color(0xFFFAF8FF),
            Color(0xFFFFFFFF),
          ],
        ),
      ),
      child: RefreshIndicator(
        onRefresh: _loadHomeData,
        child: _isLoading
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                children: [
                  // Pastel Companion Hero Card
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFFFAF7FF), Color(0xFFEEE6FF)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(color: const Color(0xFFE9D5FF)),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFF7C3AED).withOpacity(0.08),
                          blurRadius: 16,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 52,
                          height: 52,
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              colors: [Color(0xFFA78BFA), Color(0xFF7C3AED)],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            ),
                            borderRadius: BorderRadius.circular(16),
                            boxShadow: [
                              BoxShadow(
                                color: const Color(0xFF7C3AED).withOpacity(0.25),
                                blurRadius: 8,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                          child: const Icon(Icons.auto_awesome_rounded, color: Colors.white, size: 26),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${_greetingText()},\n$_userName! ✨',
                                style: const TextStyle(
                                  fontSize: 19,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF1E1B4B),
                                  height: 1.15,
                                ),
                              ),
                              const SizedBox(height: 5),
                              Text(
                                '${pendingTodos.length} tasks waiting • ${_mailAccounts.length}/5 Gmail sync active',
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  color: AppColors.textSecondary,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                          decoration: BoxDecoration(
                            color: Colors.white.withOpacity(0.85),
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(color: const Color(0xFFE9D5FF)),
                          ),
                          child: const Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.spa_rounded, size: 18, color: Color(0xFF10B981)),
                                  SizedBox(width: 4),
                                  Icon(Icons.calendar_today_rounded, size: 16, color: Color(0xFFEC4899)),
                                ],
                              ),
                              SizedBox(height: 4),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.local_cafe_rounded, size: 16, color: Color(0xFFF59E0B)),
                                  SizedBox(width: 4),
                                  Icon(Icons.menu_book_rounded, size: 16, color: Color(0xFF8B5CF6)),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 18),

                  const Row(
                    children: [
                      Icon(Icons.grid_view_rounded, size: 17, color: Color(0xFF7C3AED)),
                      SizedBox(width: 6),
                      Text(
                        'Your Minimee Spaces',
                        style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Open Money Tracker or To-Do below, or switch anytime inside the Menu (☰).',
                    style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                  ),
                  const SizedBox(height: 14),

                  // 1. Money Tracker Space Card
                  InkWell(
                    onTap: widget.onOpenMoneyTracker,
                    borderRadius: BorderRadius.circular(22),
                    child: Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(color: const Color(0xFFEDE9FE)),
                        boxShadow: [
                          BoxShadow(
                            color: const Color(0xFF7C3AED).withOpacity(0.05),
                            blurRadius: 14,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFEDE9FE),
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: const Icon(Icons.account_balance_wallet_rounded, color: Color(0xFF7C3AED), size: 23),
                              ),
                              const SizedBox(width: 12),
                              const Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('Money Tracker', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: AppColors.textPrimary)),
                                    Text('Expenses, budgets & auto mail sync', style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
                                  ],
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF3EEFF),
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                child: const Text('Open →', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF6D28D9))),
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
                                  const Color(0xFF047857),
                                  const Color(0xFFECFDF5),
                                  icon: Icons.arrow_upward_rounded,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: _miniMetric(
                                  'Spent',
                                  currencyFmt.format(_finance?.totalExpenses ?? 0),
                                  const Color(0xFFB91C1C),
                                  const Color(0xFFFEF2F2),
                                  icon: Icons.arrow_downward_rounded,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: _miniMetric(
                                  'Balance',
                                  currencyFmt.format(_finance?.remainingBalance ?? 0),
                                  const Color(0xFF5B21B6),
                                  const Color(0xFFF3EEFF),
                                  icon: Icons.savings_outlined,
                                ),
                              ),
                            ],
                          ),
                        if ((_finance?.pendingCount ?? 0) > 0) ...[
                          const SizedBox(height: 12),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            decoration: BoxDecoration(
                              color: AppColors.warningBackground,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.chat_bubble_outline_rounded, size: 16, color: AppColors.warning),
                                const SizedBox(width: 8),
                                Text(
                                  '${_finance!.pendingCount} transaction(s) waiting for confirmation',
                                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),

                const SizedBox(height: 14),

                // 2. To-Do Space Card
                InkWell(
                  onTap: widget.onOpenTodo,
                  borderRadius: BorderRadius.circular(22),
                  child: Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(22),
                      border: Border.all(color: const Color(0xFFEDE9FE)),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFF7C3AED).withOpacity(0.05),
                          blurRadius: 14,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFEF3C7),
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: const Icon(Icons.checklist_rounded, color: Color(0xFFD97706), size: 23),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text('To-Do', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: AppColors.textPrimary)),
                                  Text(
                                    pendingTodos.isEmpty
                                        ? 'All caught up for today! 🎉'
                                        : '${pendingTodos.length} task(s) to finish',
                                    style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                                  ),
                                ],
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF3EEFF),
                                borderRadius: BorderRadius.circular(16),
                              ),
                              child: const Text('Open →', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF6D28D9))),
                            ),
                          ],
                        ),
                        if (pendingTodos.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          ...pendingTodos.take(3).map(
                                (t) => Padding(
                                  padding: const EdgeInsets.only(bottom: 6),
                                  child: Row(
                                    children: [
                                      InkWell(
                                        onTap: () async {
                                          await ref.read(financeApiServiceProvider).toggleTodo(t.id);
                                          _loadHomeData();
                                        },
                                        child: const Icon(Icons.radio_button_unchecked_rounded, size: 18, color: AppColors.primary),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Text(
                                          t.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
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
                ),

                const SizedBox(height: 14),

                // 3. Memories Diary Card
                InkWell(
                  onTap: widget.onOpenDiary,
                  borderRadius: BorderRadius.circular(22),
                  child: Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(22),
                      border: Border.all(color: const Color(0xFFEDE9FE)),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFF7C3AED).withOpacity(0.05),
                          blurRadius: 14,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEDE9FE),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: const Icon(Icons.auto_stories_rounded, color: Color(0xFF7C3AED), size: 23),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Memories Diary',
                                style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
                              ),
                              Text(
                                driveConnected
                                    ? 'Notion-style journal & photos in Google Drive'
                                    : 'Connect Google Drive to unlock your diary',
                                style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                              ),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF3EEFF),
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: const Text(
                            'Open →',
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF6D28D9)),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                const SizedBox(height: 14),

                // Local DB & Backup Card
                InkWell(
                  onTap: widget.onOpenSettings,
                  borderRadius: BorderRadius.circular(20),
                  child: Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: const Color(0xFFEDE9FE)),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFF7C3AED).withOpacity(0.04),
                          blurRadius: 12,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(9),
                          decoration: BoxDecoration(
                            color: driveConnected ? const Color(0xFFECFDF5) : const Color(0xFFF3EEFF),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Icon(
                            driveConnected ? Icons.cloud_done_rounded : Icons.smartphone_rounded,
                            color: driveConnected ? AppColors.googleDriveGreen : AppColors.primary,
                            size: 22,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                driveConnected
                                    ? 'Local DB + Google Drive Backup'
                                    : 'Stored Locally on Mobile Storage',
                                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5, color: AppColors.textPrimary),
                              ),
                              Text(
                                driveConnected
                                    ? 'Active • ${_driveStatus['email'] ?? ""}'
                                    : 'Tap to connect Google Drive backup, Groq key or Gmail IDs',
                                style: const TextStyle(fontSize: 11.5, color: AppColors.textSecondary),
                              ),
                            ],
                          ),
                        ),
                        const Icon(Icons.chevron_right_rounded, color: AppColors.textMuted),
                      ],
                    ),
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
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          if (icon != null) ...[
            Icon(icon, size: 16, color: fg),
            const SizedBox(width: 6),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: fg)),
                const SizedBox(height: 2),
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: fg),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
