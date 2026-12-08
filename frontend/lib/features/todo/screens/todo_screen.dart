import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/widgets/mindful_illustrations.dart';
import '../../../shared/models/planner_models.dart';
import '../../../shared/services/finance_api_service.dart';
import '../widgets/planner_dialogs.dart';
import 'todo_analytics_screen.dart';
import 'todo_chat_screen.dart';

class TodoScreen extends ConsumerStatefulWidget {
  const TodoScreen({super.key});

  @override
  ConsumerState<TodoScreen> createState() => _TodoScreenState();
}

class _TodoScreenState extends ConsumerState<TodoScreen> {
  bool _isLoading = true;
  bool _isDarkMode = false;

  late String _selectedDate; // YYYY-MM-DD
  late String _currentDay; // monday..sunday
  String _currentFilter = 'all';

  List<PlannerSection> _sections = [];
  List<RoutineTask> _routines = [];
  List<DatedTodoItem> _datedTodos = [];
  Map<String, dynamic> _logs = {};

  static const List<String> _cupTimeLabels = [
    'Wake Up',
    'Post Breakfast',
    'Mid-Morning',
    'Pre Lunch',
    'Afternoon',
    'Evening Snack',
    'Pre Dinner',
    'Bedtime',
  ];

  @override
  void initState() {
    super.initState();
    _selectedDate = _todayStr();
    _currentDay = _dayIdFromDateStr(_selectedDate);
    _loadAllData();
  }

  String _fmtDate(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  String _todayStr() => _fmtDate(DateTime.now());

  String _dayIdFromDateStr(String dateStr) {
    final dt = DateTime.tryParse(dateStr) ?? DateTime.now();
    const map = {
      DateTime.monday: 'monday',
      DateTime.tuesday: 'tuesday',
      DateTime.wednesday: 'wednesday',
      DateTime.thursday: 'thursday',
      DateTime.friday: 'friday',
      DateTime.saturday: 'saturday',
      DateTime.sunday: 'sunday',
    };
    return map[dt.weekday] ?? 'monday';
  }

  Map<String, String> _weekDateMap(String refDateStr) {
    final ref = DateTime.tryParse(refDateStr) ?? DateTime.now();
    final distFromMon = (ref.weekday - DateTime.monday) % 7;
    final monday = ref.subtract(Duration(days: distFromMon));
    final map = <String, String>{};
    for (int i = 0; i < plannerDaysList.length; i++) {
      final dayId = plannerDaysList[i]['id']!;
      map[dayId] = _fmtDate(monday.add(Duration(days: i)));
    }
    return map;
  }

  Future<void> _loadAllData() async {
    setState(() => _isLoading = true);
    final api = ref.read(financeApiServiceProvider);
    final sections = await api.getPlannerSections();
    final routines = await api.getPlannerRoutines();
    final dated = await api.getPlannerDatedTodos();
    final logs = await api.getPlannerLogs();
    final dark = await api.getPlannerDarkMode();
    if (!mounted) return;
    setState(() {
      _sections = sections;
      _routines = routines;
      _datedTodos = dated;
      _logs = logs;
      _isDarkMode = dark;
      _isLoading = false;
    });
  }

  String _routineLogKey(String dateStr, String id) => '${dateStr}_routine_$id';
  String _datedLogKey(String dateStr, String id) => '${dateStr}_dated_$id';
  String _waterLogKey(String dateStr) => '${dateStr}_water';

  bool _isChecked(String key) => _logs[key] == true;

  Future<void> _setLogValue(String key, dynamic value) async {
    setState(() {
      _logs[key] = value;
    });
    await ref.read(financeApiServiceProvider).savePlannerLogs(_logs);
  }

  List<RoutineTask> _activeRoutinesForDay(String dayId) {
    return _routines.where((item) {
      final sched = item.schedule[dayId];
      if (sched == null) return true;
      return !sched.isOff;
    }).toList();
  }

  List<DatedTodoItem> _activeDatedForDate(String dateStr) {
    return _datedTodos.where((item) {
      return item.startDate.compareTo(dateStr) <= 0 &&
          dateStr.compareTo(item.endDate) <= 0;
    }).toList();
  }

  bool _isDayComplete(String dateStr, String dayId) {
    final active = _activeRoutinesForDay(dayId);
    if (active.isEmpty) return false;
    for (final r in active) {
      if (!_isChecked(_routineLogKey(dateStr, r.id))) return false;
    }
    return true;
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final initial = DateTime.tryParse(_selectedDate) ?? now;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: now.subtract(const Duration(days: 30)),
      lastDate: now.add(const Duration(days: 60)),
    );
    if (picked != null) {
      final s = _fmtDate(picked);
      setState(() {
        _selectedDate = s;
        _currentDay = _dayIdFromDateStr(s);
      });
    }
  }

  void _jumpToday() {
    final t = _todayStr();
    setState(() {
      _selectedDate = t;
      _currentDay = _dayIdFromDateStr(t);
    });
  }

  Future<void> _markAllDone() async {
    final activeRoutines = _activeRoutinesForDay(_currentDay);
    final activeDated = _activeDatedForDate(_selectedDate);
    setState(() {
      for (final r in activeRoutines) {
        _logs[_routineLogKey(_selectedDate, r.id)] = true;
      }
      for (final d in activeDated) {
        _logs[_datedLogKey(_selectedDate, d.id)] = true;
      }
    });
    await ref.read(financeApiServiceProvider).savePlannerLogs(_logs);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('✨ All active tasks marked completed!')),
    );
  }

  Future<void> _resetSelectedDate() async {
    final confirmed = await showPlannerConfirmDialog(
      context,
      title: '🔄 Reset Selected Date',
      message: 'Reset all checkboxes and water glasses for $_selectedDateLabel?',
      confirmLabel: 'Reset Date',
    );
    if (!confirmed) return;

    setState(() {
      _logs.removeWhere((k, _) => k.startsWith('${_selectedDate}_'));
    });
    await ref.read(financeApiServiceProvider).savePlannerLogs(_logs);
  }

  Future<void> _resetToEmptyState() async {
    final confirmed = await showPlannerConfirmDialog(
      context,
      title: '⚠️ Reset to Empty State',
      message:
          'This will delete all custom routines, date-range to-dos, and reset categories to default. Continue?',
      confirmLabel: 'Reset All',
    );
    if (!confirmed) return;

    final api = ref.read(financeApiServiceProvider);
    final defaults = List<PlannerSection>.from(defaultPlannerSections);
    await api.savePlannerSections(defaults);
    await api.savePlannerRoutines([]);
    await api.savePlannerDatedTodos([]);
    await api.savePlannerLogs({});
    if (!mounted) return;
    setState(() {
      _sections = defaults;
      _routines = [];
      _datedTodos = [];
      _logs = {};
      _currentFilter = 'all';
    });
  }

  Future<void> _toggleTheme() async {
    final next = !_isDarkMode;
    setState(() => _isDarkMode = next);
    await ref.read(financeApiServiceProvider).savePlannerDarkMode(next);
  }

  Future<void> _addOrEditRoutine({RoutineTask? existing}) async {
    final saved = await showRoutineTaskDialog(
      context,
      existing: existing,
      sections: _sections,
      defaultOrder: _routines.length + 1,
    );
    if (saved == null) return;

    final updated = List<RoutineTask>.from(_routines);
    final idx = updated.indexWhere((r) => r.id == saved.id);
    if (idx >= 0) {
      updated[idx] = saved;
    } else {
      updated.add(saved);
    }
    setState(() => _routines = updated);
    await ref.read(financeApiServiceProvider).savePlannerRoutines(updated);
  }

  Future<void> _deleteRoutine(RoutineTask item) async {
    final confirmed = await showPlannerConfirmDialog(
      context,
      title: '🗑️ Delete Routine Task',
      message: 'Are you sure you want to delete "${item.category}"? This action cannot be undone.',
      confirmLabel: 'Delete Task',
    );
    if (!confirmed) return;

    final updated = _routines.where((r) => r.id != item.id).toList();
    setState(() => _routines = updated);
    await ref.read(financeApiServiceProvider).savePlannerRoutines(updated);
  }

  Future<void> _addOrEditDatedTodo({DatedTodoItem? existing}) async {
    final saved = await showDatedTodoDialog(
      context,
      existing: existing,
      selectedDate: _selectedDate,
      sections: _sections,
    );
    if (saved == null) return;

    final updated = List<DatedTodoItem>.from(_datedTodos);
    final idx = updated.indexWhere((t) => t.id == saved.id);
    if (idx >= 0) {
      updated[idx] = saved;
    } else {
      updated.add(saved);
    }
    setState(() => _datedTodos = updated);
    await ref.read(financeApiServiceProvider).savePlannerDatedTodos(updated);
  }

  Future<void> _deleteDatedTodo(DatedTodoItem item) async {
    final confirmed = await showPlannerConfirmDialog(
      context,
      title: '🗑️ Delete Date To-Do',
      message: 'Are you sure you want to delete "${item.title}"?',
      confirmLabel: 'Delete To-Do',
    );
    if (!confirmed) return;

    final updated = _datedTodos.where((t) => t.id != item.id).toList();
    setState(() => _datedTodos = updated);
    await ref.read(financeApiServiceProvider).savePlannerDatedTodos(updated);
  }

  Future<void> _copyRoutine({RoutineTask? singleTask}) async {
    final sourceRoutines = singleTask != null
        ? [singleTask]
        : _activeRoutinesForDay(_currentDay);
    if (sourceRoutines.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No active routines to copy for this day.')),
      );
      return;
    }

    final res = await showCopyRoutineDialog(
      context,
      title: singleTask != null ? singleTask.category : 'Day Routine',
      currentDay: _currentDay,
      selectedDate: _selectedDate,
    );
    if (res == null) return;

    final api = ref.read(financeApiServiceProvider);
    final updatedRoutines = List<RoutineTask>.from(_routines);
    final updatedDated = List<DatedTodoItem>.from(_datedTodos);

    for (final src in sourceRoutines) {
      final srcSched = src.schedule[_currentDay] ??
          RoutineDaySchedule(text: src.category, status: 'active', videoId: src.videoId);

      if (res.targetDays.isNotEmpty) {
        final idx = updatedRoutines.indexWhere((r) => r.id == src.id);
        if (idx >= 0) {
          final newSched = Map<String, RoutineDaySchedule>.from(updatedRoutines[idx].schedule);
          for (final dId in res.targetDays) {
            newSched[dId] = RoutineDaySchedule(
              text: srcSched.text,
              status: 'active',
              videoId: srcSched.videoId ?? src.videoId,
              note: srcSched.note,
            );
          }
          updatedRoutines[idx] = updatedRoutines[idx].copyWith(schedule: newSched);
        }
      }

      if (res.alsoCreateDatedTodo && res.datedTargetDate != null) {
        updatedDated.add(
          DatedTodoItem(
            id: 'dated_${DateTime.now().microsecondsSinceEpoch}_${src.id}',
            title: '${src.icon} ${src.category}',
            startDate: res.datedTargetDate!,
            endDate: res.datedTargetDate!,
            sectionId: src.sectionId,
            note: srcSched.text != src.category ? srcSched.text : src.note,
            createdAt: _todayStr(),
            notifyEnabled: src.notifyEnabled,
            notifyTime: src.notifyTime,
          ),
        );
      }
    }

    await api.savePlannerRoutines(updatedRoutines);
    await api.savePlannerDatedTodos(updatedDated);
    if (!mounted) return;
    setState(() {
      _routines = updatedRoutines;
      _datedTodos = updatedDated;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('📋 Routine copied successfully!')),
    );
  }

  Future<void> _openManageSections() async {
    await showManageSectionsDialog(
      context,
      initialSections: _sections,
      onSave: (updatedSections, deletedId) async {
        final api = ref.read(financeApiServiceProvider);
        List<RoutineTask> updatedRoutines = _routines;
        if (deletedId != null && updatedSections.isNotEmpty) {
          final fallbackId = updatedSections.first.id;
          updatedRoutines = _routines
              .map((r) => r.sectionId == deletedId
                  ? RoutineTask(
                      id: r.id,
                      order: r.order,
                      category: r.category,
                      icon: r.icon,
                      sectionId: fallbackId,
                      sectionName: updatedSections.first.name,
                      timeOfDay: r.timeOfDay,
                      videoId: r.videoId,
                      note: r.note,
                      notifyEnabled: r.notifyEnabled,
                      notifyTime: r.notifyTime,
                      schedule: r.schedule,
                    )
                  : r)
              .toList();
          await api.savePlannerRoutines(updatedRoutines);
        }
        await api.savePlannerSections(updatedSections);
        if (!mounted) return;
        setState(() {
          _sections = updatedSections;
          _routines = updatedRoutines;
          if (deletedId != null && _currentFilter == deletedId) {
            _currentFilter = 'all';
          }
        });
      },
    );
  }

  Future<void> _openTodoChat() async {
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => TodoChatScreen(
          selectedDate: _selectedDate,
          currentDay: _currentDay,
        ),
      ),
    );
    if (changed == true && mounted) {
      await _loadAllData();
    }
  }

  void _openAnalyticsDashboard() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => TodoAnalyticsScreen(isDarkMode: _isDarkMode),
      ),
    );
  }

  Future<void> _launchWorkoutVideo(String videoId) async {
    final uri = Uri.parse('https://www.youtube.com/watch?v=$videoId');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open YouTube video ($videoId)')),
      );
    }
  }

  String get _selectedDateLabel {
    if (_selectedDate == _todayStr()) return 'Today';
    final dt = DateTime.tryParse(_selectedDate);
    if (dt == null) return _selectedDate;
    return DateFormat('MMM d, yyyy').format(dt);
  }

  @override
  Widget build(BuildContext context) {
    final bg = _isDarkMode ? const Color(0xFF0F111A) : const Color(0xFFFAF6F5);
    final surface = _isDarkMode ? const Color(0xFF1A1D2B) : Colors.white;
    final surfaceAlt = _isDarkMode ? const Color(0xFF232738) : const Color(0xFFFFF5F7);
    final border = _isDarkMode ? const Color(0xFF2D3248) : const Color(0xFFF3DFD8);
    final textMain = _isDarkMode ? const Color(0xFFF8FAFC) : const Color(0xFF2B2D42);
    final textMuted = _isDarkMode ? const Color(0xFF94A3B8) : const Color(0xFF6C757D);
    const pinkAccent = Color(0xFFFF4D6D);
    const purpleAccent = Color(0xFF8A2BE2);

    if (_isLoading) {
      return Scaffold(
        backgroundColor: bg,
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    // Stats computation
    final activeRoutines = _activeRoutinesForDay(_currentDay);
    final activeDated = _activeDatedForDate(_selectedDate);
    int completedCount = 0;
    for (final r in activeRoutines) {
      if (_isChecked(_routineLogKey(_selectedDate, r.id))) completedCount++;
    }
    for (final d in activeDated) {
      if (_isChecked(_datedLogKey(_selectedDate, d.id))) completedCount++;
    }
    final totalCount = activeRoutines.length + activeDated.length;
    final pct = totalCount > 0 ? ((completedCount / totalCount) * 100).round() : 0;

    final weekDates = _weekDateMap(_selectedDate);
    int streakDays = 0;
    for (final d in plannerDaysList) {
      final dId = d['id']!;
      if (_isDayComplete(weekDates[dId]!, dId)) streakDays++;
    }

    // Filtered dated to-dos
    final visibleDated = activeDated.where((d) {
      return _currentFilter == 'all' || d.sectionId == _currentFilter;
    }).toList();

    // Filtered routines sorted by order
    final visibleRoutines = _routines.where((r) {
      if (r.schedule[_currentDay]?.isOff ?? false) return false; // not scheduled today
      return _currentFilter == 'all' || r.sectionId == _currentFilter;
    }).toList()
      ..sort((a, b) => a.order.compareTo(b.order));

    // Group routines by section
    final Map<String, List<RoutineTask>> grouped = {};
    for (final sec in _sections) {
      grouped[sec.id] = [];
    }
    for (final r in visibleRoutines) {
      grouped.putIfAbsent(r.sectionId, () => []).add(r);
    }

    // Water tracking
    final filledCups = (_logs[_waterLogKey(_selectedDate)] as num?)?.toInt() ?? 0;
    final currentLiters = (filledCups * 0.35).toStringAsFixed(1);

    return Scaffold(
      backgroundColor: bg,
      floatingActionButton: Container(
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [Color(0xFFA855F7), Color(0xFFEC4899)],
          ),
          borderRadius: BorderRadius.circular(28),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFFEC4899).withValues(alpha: 0.35),
              blurRadius: 12,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(28),
            onTap: _openTodoChat,
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16, vertical: 11),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  WavingAssistantBuddyIcon(size: 26, lightOnGradient: true),
                  SizedBox(width: 8),
                  Text(
                    'AI To-Do Chat',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                      fontSize: 13.5,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      body: Container(
        decoration: BoxDecoration(
          gradient: _isDarkMode
              ? null
              : const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Color(0xFFFFF0F6),
                    Color(0xFFFCF7FA),
                    Color(0xFFF5E9EA),
                  ],
                ),
          color: _isDarkMode ? bg : null,
        ),
        child: RefreshIndicator(
          onRefresh: _loadAllData,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 96),
            children: [
              // 1. Hero Card (Glow Routine Planner + 5 Quick Actions)
              Container(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
                decoration: BoxDecoration(
                  gradient: _isDarkMode
                      ? null
                      : const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [Color(0xFFFFFFFF), Color(0xFFFFF0F6)],
                        ),
                  color: _isDarkMode ? surface : null,
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(
                    color: _isDarkMode ? border : const Color(0xFFFCE7F3),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFFEC4899).withValues(alpha: _isDarkMode ? 0.05 : 0.08),
                      blurRadius: 18,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Text(
                                    'Glow',
                                    style: TextStyle(
                                      fontSize: 23,
                                      fontWeight: FontWeight.w800,
                                      fontStyle: FontStyle.italic,
                                      color: _isDarkMode
                                          ? const Color(0xFFF472B6)
                                          : const Color(0xFFDB2777),
                                      height: 1.05,
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  const Text('✨', style: TextStyle(fontSize: 18)),
                                ],
                              ),
                              Text(
                                'Routine\nPlanner',
                                style: TextStyle(
                                  fontSize: 22,
                                  fontWeight: FontWeight.w800,
                                  color: textMain,
                                  height: 1.1,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'Daily Routine, Habit,\nWorkout & To-Do Tracker',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: textMuted,
                                  height: 1.3,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  Container(
                                    width: 44,
                                    height: 1.5,
                                    color: const Color(0xFFF472B6).withValues(alpha: 0.6),
                                  ),
                                  const SizedBox(width: 6),
                                  const Icon(
                                    Icons.favorite_border_rounded,
                                    size: 14,
                                    color: Color(0xFFEC4899),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        _buildHeroIllustration(_isDarkMode),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        _buildHeroQuickAction(
                          label: 'Routine',
                          icon: Icons.wb_sunny_outlined,
                          iconColor: const Color(0xFFEC4899),
                          bgColor: _isDarkMode ? surfaceAlt : const Color(0xFFFFE4EF),
                          textColor: textMain,
                          onTap: () => _addOrEditRoutine(),
                        ),
                        _buildHeroQuickAction(
                          label: 'Progress',
                          icon: Icons.bar_chart_rounded,
                          iconColor: const Color(0xFFBA8F92),
                          bgColor: _isDarkMode ? surfaceAlt : const Color(0xFFF5E9EA),
                          textColor: textMain,
                          onTap: _openAnalyticsDashboard,
                        ),
                        _buildHeroQuickAction(
                          label: 'Notes',
                          icon: Icons.chat_bubble_outline_rounded,
                          iconColor: const Color(0xFFE11D48),
                          bgColor: _isDarkMode ? surfaceAlt : const Color(0xFFFFEAE8),
                          textColor: textMain,
                          onTap: _openTodoChat,
                        ),
                        Expanded(
                          child: PopupMenuButton<String>(
                            tooltip: 'Planner Menu',
                            onSelected: (val) {
                              if (val == 'dashboard') _openAnalyticsDashboard();
                              if (val == 'chat') _openTodoChat();
                              if (val == 'copy') _copyRoutine();
                              if (val == 'categories') _openManageSections();
                              if (val == 'reset_date') _resetSelectedDate();
                              if (val == 'reset_all') _resetToEmptyState();
                            },
                            itemBuilder: (_) => const [
                              PopupMenuItem(value: 'dashboard', child: Text('📊 Streak & Dashboard')),
                              PopupMenuItem(value: 'chat', child: Text('✨ AI To-Do Chat')),
                              PopupMenuItem(value: 'copy', child: Text('📋 Copy Routine')),
                              PopupMenuItem(value: 'categories', child: Text('🏷️ Manage Categories & Timers')),
                              PopupMenuItem(value: 'reset_date', child: Text('🔄 Reset Selected Date')),
                              PopupMenuItem(value: 'reset_all', child: Text('⚠️ Reset to Empty State')),
                            ],
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 44,
                                  height: 44,
                                  decoration: BoxDecoration(
                                    color: _isDarkMode ? surfaceAlt : const Color(0xFFF5EBFF),
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  child: Icon(Icons.more_vert_rounded, color: textMain, size: 20),
                                ),
                                const SizedBox(height: 5),
                                Text(
                                  'More',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: textMain,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        _buildHeroQuickAction(
                          label: 'Focus',
                          icon: _isDarkMode ? Icons.wb_sunny_rounded : Icons.nightlight_round,
                          iconColor: const Color(0xFFF59E0B),
                          bgColor: _isDarkMode ? surfaceAlt : const Color(0xFFFFF7E0),
                          textColor: textMain,
                          onTap: _toggleTheme,
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 12),

              // 2. Date Navigator Row
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(24),
                      onTap: _pickDate,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                        decoration: BoxDecoration(
                          color: surface,
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(color: border),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.03),
                              blurRadius: 8,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.calendar_today_rounded, size: 16, color: textMain),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '$_selectedDateLabel ($_selectedDate)',
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: textMain,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(24),
                      onTap: _jumpToday,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                        decoration: BoxDecoration(
                          color: _isDarkMode ? surface : const Color(0xFFFFF5F8),
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(color: pinkAccent.withValues(alpha: 0.5)),
                        ),
                        child: const Center(
                          child: Text(
                            'Today',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFFDB2777),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 12),

              // 3. Full-width Mark All Done CTA
              Container(
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFFFF75A0), Color(0xFFDB2777)],
                  ),
                  borderRadius: BorderRadius.circular(26),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFFDB2777).withValues(alpha: 0.30),
                      blurRadius: 12,
                      offset: const Offset(0, 5),
                    ),
                  ],
                ),
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(26),
                    onTap: _markAllDone,
                    child: const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 18, vertical: 13),
                      child: Row(
                        children: [
                          SizedBox(width: 20),
                          Expanded(
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(Icons.check_circle_outline_rounded, color: Colors.white, size: 20),
                                SizedBox(width: 8),
                                Text(
                                  '✨ Mark All Done',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Icon(Icons.auto_awesome_rounded, color: Colors.white70, size: 18),
                        ],
                      ),
                    ),
                  ),
                ),
              ),

              const SizedBox(height: 12),

              // 4. Primary Action Buttons (Add Custom Routine Task & Add Task)
              Row(
                children: [
                  Expanded(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(20),
                      onTap: () => _addOrEditRoutine(),
                      child: Container(
                        height: 58,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: _isDarkMode ? surface : const Color(0xFFFFEBF2),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: _isDarkMode ? border : const Color(0xFFFBCFE8),
                          ),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(Icons.add_rounded, color: Color(0xFFDB2777), size: 20),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                'Add Custom\nRoutine Task',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: textMain,
                                  height: 1.2,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(20),
                      onTap: () => _addOrEditDatedTodo(),
                      child: Container(
                        height: 58,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: _isDarkMode ? surface : const Color(0xFFF5E9EA),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: _isDarkMode ? border : const Color(0xFFDDD6FE),
                          ),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(Icons.event_note_rounded, color: Color(0xFF9F7376), size: 20),
                            const SizedBox(width: 8),
                            Text(
                              'Add Task',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: textMain,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 12),

              // 5. Today's Progress Card
              Container(
                padding: const EdgeInsets.all(15),
                decoration: BoxDecoration(
                  color: surface,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: border),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.03),
                      blurRadius: 10,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: _isDarkMode ? surfaceAlt : const Color(0xFFFFEBF2),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.track_changes_rounded,
                            size: 16,
                            color: Color(0xFFDB2777),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            "Today's Progress",
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: textMain,
                            ),
                          ),
                        ),
                        Text(
                          '$completedCount / $totalCount',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                            color: textMain,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: LinearProgressIndicator(
                              value: totalCount > 0 ? completedCount / totalCount : 0,
                              minHeight: 10,
                              backgroundColor: _isDarkMode ? surfaceAlt : const Color(0xFFF3ECF2),
                              valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFFEC4899)),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          '$pct%',
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFFDB2777),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 12),

              // 6. Split Stat Cards (Tasks Completed & Weekly Streak)
              Row(
                children: [
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: _isDarkMode ? surface : const Color(0xFFF6F2FF),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: _isDarkMode ? border : const Color(0xFFE9D5FF),
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 38,
                            height: 38,
                            decoration: BoxDecoration(
                              color: _isDarkMode ? surfaceAlt : const Color(0xFFF5E9EA),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.assignment_turned_in_outlined,
                              color: Color(0xFFBA8F92),
                              size: 20,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Tasks Completed\nfor $_selectedDateLabel',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: textMuted,
                                    height: 1.25,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '$completedCount / $totalCount',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w800,
                                    color: textMain,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: surface,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: border),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 38,
                            height: 38,
                            decoration: BoxDecoration(
                              color: _isDarkMode ? surfaceAlt : const Color(0xFFFFF1E6),
                              shape: BoxShape.circle,
                            ),
                            child: const Center(
                              child: Text('🔥', style: TextStyle(fontSize: 18)),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Weekly Streak',
                                  style: TextStyle(fontSize: 11, color: textMuted),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '$streakDays Days',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w800,
                                    color: textMain,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 12),

              // 7. Daily Plan Card (Mon - Sun)
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: surface,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: border),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.03),
                      blurRadius: 10,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: _isDarkMode ? surfaceAlt : const Color(0xFFFFEBF2),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Icon(
                            Icons.calendar_month_rounded,
                            size: 16,
                            color: Color(0xFFDB2777),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Daily Plan',
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                              color: textMain,
                            ),
                          ),
                        ),
                        InkWell(
                          onTap: _openAnalyticsDashboard,
                          child: const Text(
                            'View All →',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFFDB2777),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 62,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: plannerDaysList.length,
                        separatorBuilder: (_, __) => const SizedBox(width: 8),
                        itemBuilder: (ctx, i) {
                          final d = plannerDaysList[i];
                          final dayId = d['id']!;
                          final dayDateStr = weekDates[dayId]!;
                          final dt = DateTime.tryParse(dayDateStr) ?? DateTime.now();
                          final isActive = _selectedDate == dayDateStr;
                          final isDone = _isDayComplete(dayDateStr, dayId);

                          return InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: () {
                              setState(() {
                                _selectedDate = dayDateStr;
                                _currentDay = dayId;
                              });
                            },
                            child: Container(
                              width: 82,
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                              decoration: BoxDecoration(
                                gradient: isActive
                                    ? const LinearGradient(
                                        colors: [Color(0xFFFF75A0), Color(0xFFEC4899)],
                                      )
                                    : null,
                                color: isActive ? null : (_isDarkMode ? surfaceAlt : Colors.white),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: isActive ? Colors.transparent : border,
                                ),
                              ),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    '${d['short']} ${dt.day}',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w800,
                                      color: isActive ? Colors.white : textMain,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    isDone ? '✓ 100%' : d['label']!,
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: isDone ? FontWeight.w800 : FontWeight.w500,
                                      color: isActive
                                          ? Colors.white.withValues(alpha: 0.92)
                                          : (isDone ? const Color(0xFF10B981) : textMuted),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),

            const SizedBox(height: 12),

            // 5. Section Category Filter Tags
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _buildFilterPill('all', '✨ Complete View', surface, border, textMain, pinkAccent),
                  const SizedBox(width: 8),
                  ..._sections.map((sec) => Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: _buildFilterPill(sec.id, sec.name, surface, border, textMain, pinkAccent),
                      )),
                ],
              ),
            ),

            const SizedBox(height: 16),

            // 6. Active Date & Range To-Dos
            if (visibleDated.isNotEmpty) ...[
              _buildSectionBanner('📅 Active Date & Range To-Dos', visibleDated.length, surface, border, textMain, purpleAccent),
              const SizedBox(height: 10),
              ...visibleDated.map((item) => _buildDatedTodoCard(item, surface, surfaceAlt, border, textMain, textMuted)),
              const SizedBox(height: 18),
            ],

            // 7. Chronologically Ordered Routine Sections
            if (visibleRoutines.isEmpty && visibleDated.isEmpty)
              Container(
                padding: const EdgeInsets.all(28),
                decoration: BoxDecoration(
                  color: surface,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: border),
                ),
                child: Column(
                  children: [
                    const Text('✨', style: TextStyle(fontSize: 36)),
                    const SizedBox(height: 8),
                    Text(
                      'No routines in this section for ${_currentDay[0].toUpperCase()}${_currentDay.substring(1)}',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: textMain),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Tap "+ Add Custom Routine Task" above to add new routines!',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12, color: textMuted),
                    ),
                  ],
                ),
              )
            else
              ...grouped.entries.where((e) => e.value.isNotEmpty).map((entry) {
                final secObj = _sections.firstWhere(
                  (s) => s.id == entry.key,
                  orElse: () => PlannerSection(id: entry.key, name: entry.value.first.sectionName),
                );
                return Padding(
                  padding: const EdgeInsets.only(bottom: 18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildSectionBanner(
                        secObj.name,
                        entry.value.length,
                        surface,
                        border,
                        textMain,
                        pinkAccent,
                        notifyTime: secObj.notifyEnabled ? secObj.notifyTime : null,
                      ),
                      const SizedBox(height: 10),
                      ...entry.value.asMap().entries.map((e) => _buildRoutineCard(
                            e.value,
                            e.key,
                            surface,
                            surfaceAlt,
                            border,
                            textMain,
                            textMuted,
                            pinkAccent,
                          )),
                    ],
                  ),
                );
              }),

            const SizedBox(height: 8),

            // 8. Interactive Water Hydration Tracker Widget
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFF38BDF8).withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Text('💧', style: TextStyle(fontSize: 20)),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Daily Hydration Goal (2.7L – 2.9L)',
                              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: textMain),
                            ),
                            Text(
                              'Tap water glasses as you drink throughout the day',
                              style: TextStyle(fontSize: 11, color: textMuted),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0EA5E9).withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '$filledCups / 8 Glasses (~$currentLiters L)',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0284C7),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 4,
                      crossAxisSpacing: 8,
                      mainAxisSpacing: 8,
                      childAspectRatio: 0.92,
                    ),
                    itemCount: 8,
                    itemBuilder: (ctx, idx) {
                      final cupNum = idx + 1;
                      final isFilled = cupNum <= filledCups;
                      return InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () {
                          final nextCount = (cupNum == filledCups && filledCups > 0)
                              ? filledCups - 1
                              : cupNum;
                          _setLogValue(_waterLogKey(_selectedDate), nextCount);
                        },
                        child: Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: isFilled
                                ? const Color(0xFF0EA5E9).withValues(alpha: 0.18)
                                : surfaceAlt,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: isFilled ? const Color(0xFF0284C7) : border,
                            ),
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(isFilled ? '💧' : '🥛', style: const TextStyle(fontSize: 20)),
                              const SizedBox(height: 4),
                              Text(
                                _cupTimeLabels[idx],
                                textAlign: TextAlign.center,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: textMain,
                                ),
                              ),
                              Text(
                                '300 mL',
                                style: TextStyle(fontSize: 9, color: textMuted),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }

  Widget _buildHeroQuickAction({
    required String label,
    required IconData icon,
    required Color iconColor,
    required Color bgColor,
    required Color textColor,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: bgColor,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(icon, color: iconColor, size: 20),
            ),
            const SizedBox(height: 5),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: textColor,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeroIllustration(bool isDark) {
    return Container(
      width: 126,
      height: 114,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isDark
              ? [const Color(0xFF2D2338), const Color(0xFF1F2437)]
              : [const Color(0xFFFFE4F0), const Color(0xFFF3E8FF)],
        ),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned(
            top: 10,
            right: 12,
            child: Icon(
              Icons.auto_awesome_rounded,
              size: 16,
              color: const Color(0xFFEC4899).withValues(alpha: 0.45),
            ),
          ),
          // Notepad card
          Positioned(
            left: 16,
            top: 14,
            child: Container(
              width: 58,
              height: 74,
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF1A1D2B) : Colors.white,
                borderRadius: BorderRadius.circular(12),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFFEC4899).withValues(alpha: 0.14),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: List.generate(
                  3,
                  (_) => Row(
                    children: [
                      const Icon(Icons.check_rounded, size: 11, color: Color(0xFFEC4899)),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Container(
                          height: 4,
                          decoration: BoxDecoration(
                            color: const Color(0xFFFBCFE8),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          // Water bottle badge
          Positioned(
            right: 14,
            top: 16,
            child: Container(
              width: 30,
              height: 54,
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0xFFF9A8D4), Color(0xFFEC4899)],
                ),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Center(
                child: Icon(Icons.water_drop_rounded, color: Colors.white, size: 15),
              ),
            ),
          ),
          // Dumbbell & plant accents
          Positioned(
            right: 18,
            bottom: 10,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF282D42) : Colors.white,
                borderRadius: BorderRadius.circular(10),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.06),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.fitness_center_rounded, size: 14, color: Color(0xFFEC4899)),
                  SizedBox(width: 4),
                  Icon(Icons.spa_rounded, size: 14, color: Color(0xFF10B981)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterPill(
    String id,
    String label,
    Color surface,
    Color border,
    Color textMain,
    Color accent,
  ) {
    final active = _currentFilter == id;
    return ChoiceChip(
      label: Text(label),
      selected: active,
      selectedColor: accent,
      backgroundColor: surface,
      side: BorderSide(color: active ? Colors.transparent : border),
      labelStyle: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w700,
        color: active ? Colors.white : textMain,
      ),
      onSelected: (_) => setState(() => _currentFilter = id),
    );
  }

  Widget _buildSectionBanner(
    String title,
    int count,
    Color surface,
    Color border,
    Color textMain,
    Color accentColor, {
    String? notifyTime,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(14),
        border: Border(
          left: BorderSide(color: accentColor, width: 4),
          top: BorderSide(color: border),
          right: BorderSide(color: border),
          bottom: BorderSide(color: border),
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    title,
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: textMain),
                  ),
                ),
                if (notifyTime != null && notifyTime.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: const Color(0xFF8A2BE2).withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '⏰ $notifyTime',
                      style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Color(0xFF8A2BE2)),
                    ),
                  ),
                ],
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: accentColor.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              '$count Items',
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: accentColor),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDatedTodoCard(
    DatedTodoItem item,
    Color surface,
    Color surfaceAlt,
    Color border,
    Color textMain,
    Color textMuted,
  ) {
    final key = _datedLogKey(_selectedDate, item.id);
    final isChecked = _isChecked(key);
    final secObj = _sections.firstWhere(
      (s) => s.id == item.sectionId,
      orElse: () => const PlannerSection(id: '', name: 'Scheduled Task'),
    );

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: isChecked ? const Color(0xFF10B981) : border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFF8A2BE2).withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Text('📅', style: TextStyle(fontSize: 16)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  item.title,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: textMain,
                    decoration: isChecked ? TextDecoration.lineThrough : null,
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.edit_outlined, size: 18),
                color: textMuted,
                onPressed: () => _addOrEditDatedTodo(existing: item),
              ),
              IconButton(
                icon: const Icon(Icons.delete_outline_rounded, size: 18),
                color: const Color(0xFFE11D48),
                onPressed: () => _deleteDatedTodo(item),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '🗓️ ${item.startDate} to ${item.endDate}',
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF8A2BE2)),
          ),
          Text(
            'Category: ${secObj.name}',
            style: TextStyle(fontSize: 12, color: textMuted),
          ),
          if (item.notifyEnabled && item.notifyTime != null) ...[
            const SizedBox(height: 3),
            Text(
              '🔔 Reminder Timer: ${item.notifyTime}',
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF8A2BE2)),
            ),
          ],
          if (item.note != null && item.note!.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text('💡 ${item.note}', style: TextStyle(fontSize: 12, color: textMuted)),
          ],
          const SizedBox(height: 8),
          InkWell(
            onTap: () => _setLogValue(key, !isChecked),
            borderRadius: BorderRadius.circular(10),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: isChecked ? const Color(0xFF10B981).withValues(alpha: 0.14) : surfaceAlt,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    isChecked ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                    size: 18,
                    color: isChecked ? const Color(0xFF10B981) : textMuted,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    isChecked ? 'Completed' : 'Mark Done',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: isChecked ? const Color(0xFF10B981) : textMain,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRoutineCard(
    RoutineTask item,
    int index,
    Color surface,
    Color surfaceAlt,
    Color border,
    Color textMain,
    Color textMuted,
    Color pinkAccent,
  ) {
    final daySched = item.schedule[_currentDay];
    final dayText = daySched?.text ?? item.category;
    final isOffDay = daySched?.isOff ?? false;
    final videoId = (daySched?.videoId?.isNotEmpty == true)
        ? daySched!.videoId!
        : (item.videoId ?? '');
    final noteText = (daySched?.note?.isNotEmpty == true)
        ? daySched!.note!
        : (item.note ?? '');

    final key = _routineLogKey(_selectedDate, item.id);
    final isChecked = _isChecked(key);

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isOffDay ? surface.withValues(alpha: 0.7) : surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: isChecked ? const Color(0xFF10B981) : border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: surfaceAlt,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(item.icon, style: const TextStyle(fontSize: 18)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.category,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: textMain,
                        decoration: isChecked ? TextDecoration.lineThrough : null,
                      ),
                    ),
                    Text(
                      '⏰ ${item.timeOfDay}${item.notifyEnabled && item.notifyTime != null ? '  •  🔔 ${item.notifyTime}' : ''}',
                      style: TextStyle(fontSize: 11, color: textMuted),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: surfaceAlt,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '#${item.order}',
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: pinkAccent),
                ),
              ),
              IconButton(
                tooltip: 'Copy Routine to Another Day/Date',
                icon: const Icon(Icons.copy_rounded, size: 17),
                color: pinkAccent,
                onPressed: () => _copyRoutine(singleTask: item),
              ),
              IconButton(
                icon: const Icon(Icons.edit_outlined, size: 18),
                color: textMuted,
                onPressed: () => _addOrEditRoutine(existing: item),
              ),
              IconButton(
                icon: const Icon(Icons.delete_outline_rounded, size: 18),
                color: const Color(0xFFE11D48),
                onPressed: () => _deleteRoutine(item),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            dayText,
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: textMain),
          ),
          if (noteText.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text('💡 $noteText', style: TextStyle(fontSize: 12, color: textMuted)),
          ],
          if (videoId.isNotEmpty) ...[
            const SizedBox(height: 10),
            InkWell(
              onTap: () => _launchWorkoutVideo(videoId),
              borderRadius: BorderRadius.circular(14),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: Image.network(
                      'https://img.youtube.com/vi/$videoId/hqdefault.jpg',
                      height: 150,
                      width: double.infinity,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => Container(
                        height: 90,
                        color: surfaceAlt,
                        child: const Center(child: Text('🎬 Tap to Watch Workout Video')),
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.68),
                      borderRadius: BorderRadius.circular(24),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.play_arrow_rounded, color: Colors.white, size: 20),
                        SizedBox(width: 4),
                        Text(
                          'Watch Workout',
                          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 10),
          if (isOffDay)
            Text(
              'Rest / Off Day',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: textMuted),
            )
          else
            InkWell(
              onTap: () => _setLogValue(key, !isChecked),
              borderRadius: BorderRadius.circular(10),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: isChecked ? const Color(0xFF10B981).withValues(alpha: 0.14) : surfaceAlt,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isChecked ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                      size: 18,
                      color: isChecked ? const Color(0xFF10B981) : textMuted,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      isChecked ? 'Completed' : 'Mark Done',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: isChecked ? const Color(0xFF10B981) : textMain,
                      ),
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
