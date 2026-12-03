import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../../shared/models/planner_models.dart';
import '../../../shared/services/finance_api_service.dart';

class TodoAnalyticsScreen extends ConsumerStatefulWidget {
  final bool isDarkMode;

  const TodoAnalyticsScreen({super.key, this.isDarkMode = false});

  @override
  ConsumerState<TodoAnalyticsScreen> createState() => _TodoAnalyticsScreenState();
}

class _TodoAnalyticsScreenState extends ConsumerState<TodoAnalyticsScreen> {
  bool _isLoading = true;
  int _rangeDays = 7; // 7, 14, 30
  String _sectionFilter = 'all';
  String _typeFilter = 'all'; // all, routine, dated

  List<PlannerSection> _sections = [];
  List<RoutineTask> _routines = [];
  List<DatedTodoItem> _datedTodos = [];
  Map<String, dynamic> _logs = {};

  static const _dayIdByWeekday = {
    DateTime.monday: 'monday',
    DateTime.tuesday: 'tuesday',
    DateTime.wednesday: 'wednesday',
    DateTime.thursday: 'thursday',
    DateTime.friday: 'friday',
    DateTime.saturday: 'saturday',
    DateTime.sunday: 'sunday',
  };

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    setState(() => _isLoading = true);
    final api = ref.read(financeApiServiceProvider);
    final sections = await api.getPlannerSections();
    final routines = await api.getPlannerRoutines();
    final dated = await api.getPlannerDatedTodos();
    final logs = await api.getPlannerLogs();
    if (!mounted) return;
    setState(() {
      _sections = sections;
      _routines = routines;
      _datedTodos = dated;
      _logs = logs;
      _isLoading = false;
    });
  }

  String _fmtDate(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final dark = widget.isDarkMode;
    final bg = dark ? const Color(0xFF0F111A) : const Color(0xFFFAF6F5);
    final surface = dark ? const Color(0xFF1A1D2B) : Colors.white;
    final border = dark ? const Color(0xFF2D3248) : const Color(0xFFF3DFD8);
    final textMain = dark ? const Color(0xFFF8FAFC) : const Color(0xFF2B2D42);
    final textMuted = dark ? const Color(0xFF94A3B8) : const Color(0xFF6C757D);
    const pinkAccent = Color(0xFFFF4D6D);
    const purpleAccent = Color(0xFF8A2BE2);
    const emerald = Color(0xFF10B981);

    if (_isLoading) {
      return Scaffold(
        backgroundColor: bg,
        appBar: AppBar(title: const Text('Streak & Routine Dashboard')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    // Build date list for selected range (oldest -> today)
    final today = DateTime.now();
    final dates = List.generate(
      _rangeDays,
      (i) => today.subtract(Duration(days: _rangeDays - 1 - i)),
    );

    int totalDone = 0;
    int totalExpected = 0;
    int totalWater = 0;
    int currentStreak = 0;
    int bestStreak = 0;
    int runningStreak = 0;

    final List<Map<String, dynamic>> dailyStats = [];
    final Map<String, int> secDone = {for (final s in _sections) s.id: 0};
    final Map<String, int> secExpected = {for (final s in _sections) s.id: 0};
    final Map<String, int> taskDone = {};
    final Map<String, int> taskExpected = {};

    for (final dt in dates) {
      final dStr = _fmtDate(dt);
      final dayId = _dayIdByWeekday[dt.weekday] ?? 'monday';
      int dayDone = 0;
      int dayExpected = 0;

      if (_typeFilter == 'all' || _typeFilter == 'routine') {
        for (final r in _routines) {
          if (_sectionFilter != 'all' && r.sectionId != _sectionFilter) continue;
          final sched = r.schedule[dayId];
          if (sched != null && sched.isOff) continue;

          dayExpected++;
          secExpected[r.sectionId] = (secExpected[r.sectionId] ?? 0) + 1;
          final tKey = 'r_${r.id}';
          taskExpected[tKey] = (taskExpected[tKey] ?? 0) + 1;

          if (_logs['${dStr}_routine_${r.id}'] == true) {
            dayDone++;
            secDone[r.sectionId] = (secDone[r.sectionId] ?? 0) + 1;
            taskDone[tKey] = (taskDone[tKey] ?? 0) + 1;
          }
        }
      }

      if (_typeFilter == 'all' || _typeFilter == 'dated') {
        for (final d in _datedTodos) {
          if (_sectionFilter != 'all' && d.sectionId != _sectionFilter) continue;
          if (d.startDate.compareTo(dStr) > 0 || dStr.compareTo(d.endDate) > 0) continue;

          dayExpected++;
          secExpected[d.sectionId] = (secExpected[d.sectionId] ?? 0) + 1;
          final tKey = 'd_${d.id}';
          taskExpected[tKey] = (taskExpected[tKey] ?? 0) + 1;

          if (_logs['${dStr}_dated_${d.id}'] == true) {
            dayDone++;
            secDone[d.sectionId] = (secDone[d.sectionId] ?? 0) + 1;
            taskDone[tKey] = (taskDone[tKey] ?? 0) + 1;
          }
        }
      }

      totalDone += dayDone;
      totalExpected += dayExpected;
      totalWater += (_logs['${dStr}_water'] as num?)?.toInt() ?? 0;

      final pct = dayExpected > 0 ? (dayDone / dayExpected) * 100.0 : 0.0;
      if (dayExpected > 0 && dayDone == dayExpected) {
        runningStreak++;
        if (runningStreak > bestStreak) bestStreak = runningStreak;
      } else {
        runningStreak = 0;
      }

      dailyStats.add({
        'date': dt,
        'label': DateFormat('MM/dd').format(dt),
        'done': dayDone,
        'expected': dayExpected,
        'pct': pct,
      });
    }

    // Current streak: consecutive 100% days ending at today (or yesterday if today isn't finished yet)
    int idx = dailyStats.length - 1;
    if (idx >= 0 &&
        (dailyStats[idx]['expected'] as int) > 0 &&
        (dailyStats[idx]['done'] as int) < (dailyStats[idx]['expected'] as int)) {
      idx--;
    }
    while (idx >= 0) {
      final exp = dailyStats[idx]['expected'] as int;
      final dn = dailyStats[idx]['done'] as int;
      if (exp > 0 && dn == exp) {
        currentStreak++;
        idx--;
      } else {
        break;
      }
    }

    final overallPct = totalExpected > 0 ? ((totalDone / totalExpected) * 100).round() : 0;
    final avgWater = (totalWater / _rangeDays).toStringAsFixed(1);

    // Build per-task follow-through list
    final List<Map<String, dynamic>> taskRows = [];
    if (_typeFilter == 'all' || _typeFilter == 'routine') {
      for (final r in _routines) {
        if (_sectionFilter != 'all' && r.sectionId != _sectionFilter) continue;
        final exp = taskExpected['r_${r.id}'] ?? 0;
        final dn = taskDone['r_${r.id}'] ?? 0;
        if (exp == 0) continue;
        taskRows.add({
          'icon': r.icon,
          'title': r.category,
          'kind': 'Routine',
          'done': dn,
          'expected': exp,
          'pct': (dn / exp * 100).round(),
        });
      }
    }
    if (_typeFilter == 'all' || _typeFilter == 'dated') {
      for (final d in _datedTodos) {
        if (_sectionFilter != 'all' && d.sectionId != _sectionFilter) continue;
        final exp = taskExpected['d_${d.id}'] ?? 0;
        final dn = taskDone['d_${d.id}'] ?? 0;
        if (exp == 0) continue;
        taskRows.add({
          'icon': '📅',
          'title': d.title,
          'kind': 'Date To-Do',
          'done': dn,
          'expected': exp,
          'pct': (dn / exp * 100).round(),
        });
      }
    }
    taskRows.sort((a, b) => (b['pct'] as int).compareTo(a['pct'] as int));

    // Category pie slices
    const sliceColors = [
      Color(0xFFFF4D6D),
      Color(0xFF8A2BE2),
      Color(0xFF10B981),
      Color(0xFF0EA5E9),
      Color(0xFFF59E0B),
    ];
    final activeSections = _sections.where((s) => (secDone[s.id] ?? 0) > 0).toList();

    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: surface,
        foregroundColor: textMain,
        elevation: 0.5,
        title: const Text(
          'Streak & Routine Dashboard 📊',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
        ),
      ),
      body: RefreshIndicator(
        onRefresh: _loadData,
        child: ListView(
          padding: const EdgeInsets.all(14),
          children: [
            // 1. Filter Controls
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Filters', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: textMain)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [7, 14, 30].map((d) {
                      final sel = _rangeDays == d;
                      return ChoiceChip(
                        label: Text('Last $d Days', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                        selected: sel,
                        selectedColor: pinkAccent,
                        labelStyle: TextStyle(color: sel ? Colors.white : textMain),
                        onSelected: (_) => setState(() => _rangeDays = d),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 8),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        ChoiceChip(
                          label: const Text('All Categories', style: TextStyle(fontSize: 11)),
                          selected: _sectionFilter == 'all',
                          selectedColor: purpleAccent,
                          labelStyle: TextStyle(color: _sectionFilter == 'all' ? Colors.white : textMain),
                          onSelected: (_) => setState(() => _sectionFilter = 'all'),
                        ),
                        const SizedBox(width: 6),
                        ..._sections.map((s) {
                          final sel = _sectionFilter == s.id;
                          return Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ChoiceChip(
                              label: Text(s.name, style: const TextStyle(fontSize: 11)),
                              selected: sel,
                              selectedColor: purpleAccent,
                              labelStyle: TextStyle(color: sel ? Colors.white : textMain),
                              onSelected: (_) => setState(() => _sectionFilter = s.id),
                            ),
                          );
                        }),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    children: [
                      ('all', 'All Types'),
                      ('routine', 'Routines Only'),
                      ('dated', 'Date To-Dos Only'),
                    ].map((pair) {
                      final sel = _typeFilter == pair.$1;
                      return ChoiceChip(
                        label: Text(pair.$2, style: const TextStyle(fontSize: 11)),
                        selected: sel,
                        selectedColor: emerald,
                        labelStyle: TextStyle(color: sel ? Colors.white : textMain),
                        onSelected: (_) => setState(() => _typeFilter = pair.$1),
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 12),

            // 2. Streak & Follow Summary Grid
            GridView.count(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              crossAxisCount: 2,
              crossAxisSpacing: 10,
              mainAxisSpacing: 10,
              childAspectRatio: 1.55,
              children: [
                _statCard('🔥 Current Streak', '$currentStreak Days', '100% days in a row', pinkAccent, surface, border, textMain, textMuted),
                _statCard('🏆 Best Streak', '$bestStreak Days', 'In last $_rangeDays days', purpleAccent, surface, border, textMain, textMuted),
                _statCard('✅ Followed Rate', '$overallPct%', '$totalDone / $totalExpected tasks done', emerald, surface, border, textMain, textMuted),
                _statCard('💧 Avg Hydration', '$avgWater / 8', 'Glasses per day', const Color(0xFF0EA5E9), surface, border, textMain, textMuted),
              ],
            ),

            const SizedBox(height: 14),

            // 3. Daily Completion Trend BarChart
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Daily Follow-Through (% Done)',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: textMain),
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    height: 190,
                    child: totalExpected == 0
                        ? Center(child: Text('No tasks scheduled in this filter range.', style: TextStyle(color: textMuted, fontSize: 12)))
                        : BarChart(
                            BarChartData(
                              maxY: 100,
                              gridData: FlGridData(
                                show: true,
                                drawVerticalLine: false,
                                horizontalInterval: 25,
                                getDrawingHorizontalLine: (v) => FlLine(color: border, strokeWidth: 1),
                              ),
                              borderData: FlBorderData(show: false),
                              titlesData: FlTitlesData(
                                topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                                rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                                leftTitles: AxisTitles(
                                  sideTitles: SideTitles(
                                    showTitles: true,
                                    reservedSize: 32,
                                    interval: 50,
                                    getTitlesWidget: (v, _) => Text('${v.toInt()}%', style: TextStyle(fontSize: 10, color: textMuted)),
                                  ),
                                ),
                                bottomTitles: AxisTitles(
                                  sideTitles: SideTitles(
                                    showTitles: true,
                                    reservedSize: 22,
                                    getTitlesWidget: (v, _) {
                                      final i = v.toInt();
                                      if (i < 0 || i >= dailyStats.length) return const SizedBox.shrink();
                                      final step = _rangeDays > 14 ? 5 : (_rangeDays > 7 ? 2 : 1);
                                      if (i % step != 0 && i != dailyStats.length - 1) {
                                        return const SizedBox.shrink();
                                      }
                                      return Padding(
                                        padding: const EdgeInsets.only(top: 4),
                                        child: Text(
                                          dailyStats[i]['label'].toString(),
                                          style: TextStyle(fontSize: 9, color: textMuted),
                                        ),
                                      );
                                    },
                                  ),
                                ),
                              ),
                              barGroups: dailyStats.asMap().entries.map((e) {
                                final pct = (e.value['pct'] as double);
                                final color = pct >= 99.9
                                    ? emerald
                                    : (pct >= 50 ? pinkAccent : const Color(0xFFF59E0B));
                                return BarChartGroupData(
                                  x: e.key,
                                  barRods: [
                                    BarChartRodData(
                                      toY: pct,
                                      color: color,
                                      width: _rangeDays > 14 ? 6 : 14,
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                  ],
                                );
                              }).toList(),
                            ),
                          ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 14),

            // 4. Category Breakdown Pie Chart
            if (activeSections.isNotEmpty) ...[
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: surface,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Category Follow-Through Breakdown',
                      style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: textMain),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 160,
                      child: Row(
                        children: [
                          Expanded(
                            child: PieChart(
                              PieChartData(
                                sectionsSpace: 2,
                                centerSpaceRadius: 28,
                                sections: activeSections.asMap().entries.map((e) {
                                  final dn = secDone[e.value.id] ?? 0;
                                  return PieChartSectionData(
                                    value: dn.toDouble(),
                                    title: '$dn',
                                    color: sliceColors[e.key % sliceColors.length],
                                    radius: 42,
                                    titleStyle: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 11),
                                  );
                                }).toList(),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: activeSections.asMap().entries.map((e) {
                                final sec = e.value;
                                final dn = secDone[sec.id] ?? 0;
                                final exp = secExpected[sec.id] ?? 0;
                                final pct = exp > 0 ? (dn / exp * 100).round() : 0;
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 6),
                                  child: Row(
                                    children: [
                                      Container(
                                        width: 10,
                                        height: 10,
                                        decoration: BoxDecoration(
                                          color: sliceColors[e.key % sliceColors.length],
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        child: Text(
                                          '${sec.name} ($pct%)',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: textMain),
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              }).toList(),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
            ],

            // 5. Per-Task Follow-Through List
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'How Much Each Task Was Followed',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: textMain),
                  ),
                  const SizedBox(height: 10),
                  if (taskRows.isEmpty)
                    Text('No matching tasks found.', style: TextStyle(color: textMuted, fontSize: 12))
                  else
                    ...taskRows.map((row) {
                      final pct = row['pct'] as int;
                      final barColor = pct >= 80 ? emerald : (pct >= 50 ? pinkAccent : const Color(0xFFF59E0B));
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text('${row['icon']} ', style: const TextStyle(fontSize: 15)),
                                Expanded(
                                  child: Text(
                                    '${row['title']}',
                                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: textMain),
                                  ),
                                ),
                                Text(
                                  '${row['done']}/${row['expected']} ($pct%)',
                                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12, color: barColor),
                                ),
                              ],
                            ),
                            const SizedBox(height: 5),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(6),
                              child: LinearProgressIndicator(
                                value: pct / 100.0,
                                minHeight: 7,
                                backgroundColor: border,
                                valueColor: AlwaysStoppedAnimation<Color>(barColor),
                              ),
                            ),
                          ],
                        ),
                      );
                    }),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _statCard(
    String title,
    String value,
    String sub,
    Color accent,
    Color surface,
    Color border,
    Color textMain,
    Color textMuted,
  ) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(title, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: textMuted)),
          const SizedBox(height: 4),
          Text(value, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: accent)),
          const SizedBox(height: 2),
          Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10, color: textMuted)),
        ],
      ),
    );
  }
}
