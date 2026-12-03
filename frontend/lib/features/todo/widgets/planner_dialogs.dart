import 'package:flutter/material.dart';
import '../../../shared/models/planner_models.dart';

/// Confirmation dialog matching sc's custom confirm modal.
Future<bool> showPlannerConfirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = 'Delete',
}) async {
  final res = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
      content: Text(message, style: const TextStyle(fontSize: 14, height: 1.45)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFFE11D48),
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return res == true;
}

/// Create / Edit Routine Task Dialog with Day-by-Day (Mon-Sun) Schedule.
Future<RoutineTask?> showRoutineTaskDialog(
  BuildContext context, {
  RoutineTask? existing,
  required List<PlannerSection> sections,
  required int defaultOrder,
}) async {
  final titleCtrl = TextEditingController(text: existing?.category ?? '');
  final iconCtrl = TextEditingController(text: existing?.icon ?? '🌸');
  final orderCtrl = TextEditingController(text: (existing?.order ?? defaultOrder).toString());
  final timeCtrl = TextEditingController(text: existing?.timeOfDay ?? '');
  final existingVideoId = existing?.schedule['monday']?.videoId ?? existing?.videoId ?? '';
  final videoCtrl = TextEditingController(
    text: existingVideoId.isNotEmpty ? 'https://www.youtube.com/watch?v=$existingVideoId' : '',
  );

  bool notifyEnabled = existing?.notifyEnabled ?? false;
  String notifyTime = existing?.notifyTime ?? '08:00';

  String sectionId = existing?.sectionId ?? (sections.isNotEmpty ? sections.first.id : 'mrng');
  if (!sections.any((s) => s.id == sectionId) && sections.isNotEmpty) {
    sectionId = sections.first.id;
  }

  final Map<String, TextEditingController> dayTextCtrls = {};
  final Map<String, bool> dayActive = {};
  for (final d in plannerDaysList) {
    final id = d['id']!;
    final sched = existing?.schedule[id];
    dayTextCtrls[id] = TextEditingController(text: sched?.text ?? existing?.category ?? '');
    dayActive[id] = sched != null ? sched.status != 'off' : true;
  }

  final result = await showDialog<RoutineTask>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDialogState) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: Text(
          existing == null ? '✨ Add Routine Task' : '✏️ Edit Routine Task',
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
        ),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: titleCtrl,
                  autofocus: existing == null,
                  decoration: const InputDecoration(
                    labelText: 'Task Name / Category Title *',
                    hintText: 'e.g. Warm Water, Hair Oil, Study',
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    SizedBox(
                      width: 90,
                      child: TextField(
                        controller: iconCtrl,
                        decoration: const InputDecoration(labelText: 'Icon Emoji'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        controller: orderCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'Order Number *'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: sectionId,
                  decoration: const InputDecoration(labelText: 'Category / Section *'),
                  items: sections
                      .map((s) => DropdownMenuItem(value: s.id, child: Text(s.name)))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setDialogState(() => sectionId = v);
                  },
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: timeCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Time of Day',
                    hintText: 'e.g. Early Morning, 7:00 AM',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: videoCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Workout YouTube URL or Video ID',
                    hintText: 'e.g. https://www.youtube.com/watch?v=S7dYZyS4Ao0',
                  ),
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFF4D6D).withValues(alpha: 0.06),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFFF4D6D).withValues(alpha: 0.25)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.notifications_active_outlined, size: 18, color: Color(0xFFFF4D6D)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Task Notification Timer', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                            Text(
                              notifyEnabled ? 'Daily alert at $notifyTime' : 'Off',
                              style: const TextStyle(fontSize: 11, color: Colors.grey),
                            ),
                          ],
                        ),
                      ),
                      if (notifyEnabled)
                        TextButton(
                          onPressed: () async {
                            final parts = notifyTime.split(':');
                            final init = TimeOfDay(
                              hour: int.tryParse(parts[0]) ?? 8,
                              minute: int.tryParse(parts.length > 1 ? parts[1] : '0') ?? 0,
                            );
                            final picked = await showTimePicker(context: ctx, initialTime: init);
                            if (picked != null) {
                              setDialogState(() {
                                notifyTime =
                                    '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}';
                              });
                            }
                          },
                          child: Text(notifyTime, style: const TextStyle(fontWeight: FontWeight.w800)),
                        ),
                      Switch(
                        value: notifyEnabled,
                        onChanged: (v) => setDialogState(() => notifyEnabled = v),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  'Day-by-Day Schedule & Custom Text (Mon - Sun)',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                ),
                const SizedBox(height: 8),
                ...plannerDaysList.map((d) {
                  final id = d['id']!;
                  final label = d['label']!;
                  final isActive = dayActive[id] ?? true;
                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: isActive ? Colors.pink.withValues(alpha: 0.04) : Colors.grey.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.grey.withValues(alpha: 0.2)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(label, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(isActive ? 'Active' : 'Rest', style: const TextStyle(fontSize: 11)),
                                Checkbox(
                                  value: isActive,
                                  visualDensity: VisualDensity.compact,
                                  onChanged: (val) => setDialogState(() => dayActive[id] = val ?? true),
                                ),
                              ],
                            ),
                          ],
                        ),
                        TextField(
                          controller: dayTextCtrls[id],
                          enabled: isActive,
                          decoration: InputDecoration(
                            isDense: true,
                            hintText: 'Task text for $label',
                            border: const OutlineInputBorder(),
                          ),
                        ),
                      ],
                    ),
                  );
                }),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFFF4D6D),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            onPressed: () {
              final category = titleCtrl.text.trim();
              if (category.isEmpty) return;

              final id = existing?.id ?? 'routine_${DateTime.now().millisecondsSinceEpoch}';
              final icon = iconCtrl.text.trim().isEmpty ? '🌸' : iconCtrl.text.trim();
              final order = int.tryParse(orderCtrl.text.trim()) ?? defaultOrder;
              final timeOfDay = timeCtrl.text.trim().isEmpty ? 'Daily Routine' : timeCtrl.text.trim();
              final videoId = extractYouTubeId(videoCtrl.text);
              final secObj = sections.firstWhere(
                (s) => s.id == sectionId,
                orElse: () => const PlannerSection(id: 'mrng', name: '🌅 Morning'),
              );

              final Map<String, RoutineDaySchedule> scheduleMap = {};
              for (final d in plannerDaysList) {
                final dId = d['id']!;
                final active = dayActive[dId] ?? true;
                final rawText = dayTextCtrls[dId]!.text.trim();
                scheduleMap[dId] = RoutineDaySchedule(
                  text: active ? (rawText.isEmpty ? category : rawText) : '❌ Rest Day',
                  status: active ? 'active' : 'off',
                  videoId: videoId.isNotEmpty ? videoId : null,
                );
              }

              Navigator.pop(
                ctx,
                RoutineTask(
                  id: id,
                  order: order,
                  category: category,
                  icon: icon,
                  sectionId: secObj.id,
                  sectionName: secObj.name,
                  timeOfDay: timeOfDay,
                  videoId: videoId.isNotEmpty ? videoId : null,
                  notifyEnabled: notifyEnabled,
                  notifyTime: notifyEnabled ? notifyTime : null,
                  schedule: scheduleMap,
                ),
              );
            },
            child: const Text('Save Routine Task'),
          ),
        ],
      ),
    ),
  );

  return result;
}

/// Create / Edit Date-Range To-Do Dialog.
Future<DatedTodoItem?> showDatedTodoDialog(
  BuildContext context, {
  DatedTodoItem? existing,
  required String selectedDate,
  required List<PlannerSection> sections,
}) async {
  final titleCtrl = TextEditingController(text: existing?.title ?? '');
  final noteCtrl = TextEditingController(text: existing?.note ?? '');

  DateTime parseDate(String s) => DateTime.tryParse(s) ?? DateTime.now();
  String fmtDate(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  DateTime startDt = existing != null ? parseDate(existing.startDate) : parseDate(selectedDate);
  DateTime endDt = existing != null
      ? parseDate(existing.endDate)
      : startDt.add(const Duration(days: 7));

  String sectionId = existing?.sectionId ?? (sections.isNotEmpty ? sections.first.id : 'mrng');
  if (!sections.any((s) => s.id == sectionId) && sections.isNotEmpty) {
    sectionId = sections.first.id;
  }
  bool notifyEnabled = existing?.notifyEnabled ?? false;
  String notifyTime = existing?.notifyTime ?? '09:00';
  String? errorMsg;

  return showDialog<DatedTodoItem>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDialogState) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: Text(
          existing == null ? '📅 Add Date-Range To-Do' : '✏️ Edit Date-Range To-Do',
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
        ),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: titleCtrl,
                  autofocus: existing == null,
                  decoration: const InputDecoration(
                    labelText: 'To-Do Task Title *',
                    hintText: 'e.g. Doctor Appointment, Exam Prep, Project Sprint',
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.date_range, size: 16),
                        label: Text('Start: ${fmtDate(startDt)}', style: const TextStyle(fontSize: 12)),
                        onPressed: () async {
                          final picked = await showDatePicker(
                            context: ctx,
                            initialDate: startDt,
                            firstDate: DateTime.now().subtract(const Duration(days: 60)),
                            lastDate: DateTime.now().add(const Duration(days: 365)),
                          );
                          if (picked != null) {
                            setDialogState(() {
                              startDt = picked;
                              errorMsg = null;
                            });
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.event_available, size: 16),
                        label: Text('End: ${fmtDate(endDt)}', style: const TextStyle(fontSize: 12)),
                        onPressed: () async {
                          final picked = await showDatePicker(
                            context: ctx,
                            initialDate: endDt.isBefore(startDt) ? startDt : endDt,
                            firstDate: DateTime.now().subtract(const Duration(days: 60)),
                            lastDate: DateTime.now().add(const Duration(days: 365)),
                          );
                          if (picked != null) {
                            setDialogState(() {
                              endDt = picked;
                              errorMsg = null;
                            });
                          }
                        },
                      ),
                    ),
                  ],
                ),
                if (errorMsg != null) ...[
                  const SizedBox(height: 8),
                  Text(errorMsg!, style: const TextStyle(color: Color(0xFFE11D48), fontSize: 12)),
                ],
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: sectionId,
                  decoration: const InputDecoration(labelText: 'Category / Section'),
                  items: sections
                      .map((s) => DropdownMenuItem(value: s.id, child: Text(s.name)))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setDialogState(() => sectionId = v);
                  },
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: noteCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Note / Instructions',
                    hintText: 'Optional notes or details...',
                  ),
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF8A2BE2).withValues(alpha: 0.06),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFF8A2BE2).withValues(alpha: 0.25)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.notifications_active_outlined, size: 18, color: Color(0xFF8A2BE2)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Task Notification Timer', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                            Text(
                              notifyEnabled ? 'Daily alert at $notifyTime' : 'Off',
                              style: const TextStyle(fontSize: 11, color: Colors.grey),
                            ),
                          ],
                        ),
                      ),
                      if (notifyEnabled)
                        TextButton(
                          onPressed: () async {
                            final parts = notifyTime.split(':');
                            final init = TimeOfDay(
                              hour: int.tryParse(parts[0]) ?? 9,
                              minute: int.tryParse(parts.length > 1 ? parts[1] : '0') ?? 0,
                            );
                            final picked = await showTimePicker(context: ctx, initialTime: init);
                            if (picked != null) {
                              setDialogState(() {
                                notifyTime =
                                    '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}';
                              });
                            }
                          },
                          child: Text(notifyTime, style: const TextStyle(fontWeight: FontWeight.w800)),
                        ),
                      Switch(
                        value: notifyEnabled,
                        onChanged: (v) => setDialogState(() => notifyEnabled = v),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF8A2BE2),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            onPressed: () {
              final title = titleCtrl.text.trim();
              if (title.isEmpty) return;
              final startStr = fmtDate(startDt);
              final endStr = fmtDate(endDt);
              if (startStr.compareTo(endStr) > 0) {
                setDialogState(() => errorMsg = 'Start Date cannot be after End Date!');
                return;
              }
              Navigator.pop(
                ctx,
                DatedTodoItem(
                  id: existing?.id ?? 'dated_${DateTime.now().millisecondsSinceEpoch}',
                  title: title,
                  startDate: startStr,
                  endDate: endStr,
                  sectionId: sectionId,
                  note: noteCtrl.text.trim().isEmpty ? null : noteCtrl.text.trim(),
                  createdAt: existing?.createdAt ?? fmtDate(DateTime.now()),
                  notifyEnabled: notifyEnabled,
                  notifyTime: notifyEnabled ? notifyTime : null,
                ),
              );
            },
            child: const Text('Save Date To-Do'),
          ),
        ],
      ),
    ),
  );
}

/// Manage Categories / Sections Dialog.
Future<void> showManageSectionsDialog(
  BuildContext context, {
  required List<PlannerSection> initialSections,
  required Future<void> Function(List<PlannerSection> updated, String? deletedSectionId) onSave,
}) async {
  final sections = List<PlannerSection>.from(initialSections);
  final addCtrl = TextEditingController();

  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDialogState) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: const Text('🏷️ Manage Categories / Sections', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
        content: SizedBox(
          width: 400,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: addCtrl,
                        decoration: const InputDecoration(
                          hintText: 'e.g. 📚 Evening Study Routine',
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFFF4D6D),
                        foregroundColor: Colors.white,
                      ),
                      onPressed: () async {
                        final name = addCtrl.text.trim();
                        if (name.isEmpty) return;
                        setDialogState(() {
                          sections.add(PlannerSection(
                            id: 'sec_${DateTime.now().millisecondsSinceEpoch}',
                            name: name,
                          ));
                          addCtrl.clear();
                        });
                        await onSave(List<PlannerSection>.from(sections), null);
                      },
                      child: const Text('+ Add'),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                const Text(
                  'Existing Categories / Sections:',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.grey),
                ),
                const SizedBox(height: 8),
                ...sections.asMap().entries.map((entry) {
                      final idx = entry.key;
                      final sec = entry.value;
                      return Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.grey.withValues(alpha: 0.25)),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(sec.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                                  Text(
                                    sec.notifyEnabled && sec.notifyTime != null
                                        ? '⏰ Timer: ${sec.notifyTime}'
                                        : '🔕 No category timer',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: sec.notifyEnabled ? const Color(0xFF8A2BE2) : Colors.grey,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              tooltip: sec.notifyEnabled ? 'Edit / Disable Timer' : 'Set Category Timer',
                              icon: Icon(
                                sec.notifyEnabled
                                    ? Icons.notifications_active_rounded
                                    : Icons.notifications_none_rounded,
                                size: 20,
                                color: sec.notifyEnabled ? const Color(0xFF8A2BE2) : Colors.grey,
                              ),
                              onPressed: () async {
                                if (sec.notifyEnabled) {
                                  final choice = await showDialog<String>(
                                    context: ctx,
                                    builder: (tCtx) => AlertDialog(
                                      title: Text('${sec.name} Timer'),
                                      content: Text('Current timer: ${sec.notifyTime ?? "08:00"}'),
                                      actions: [
                                        TextButton(
                                          onPressed: () => Navigator.pop(tCtx, 'off'),
                                          child: const Text('Disable Timer', style: TextStyle(color: Color(0xFFE11D48))),
                                        ),
                                        ElevatedButton(
                                          onPressed: () => Navigator.pop(tCtx, 'change'),
                                          child: const Text('Change Time'),
                                        ),
                                      ],
                                    ),
                                  );
                                  if (choice == 'off') {
                                    setDialogState(() {
                                      sections[idx] = sec.copyWith(notifyEnabled: false, clearNotifyTime: true);
                                    });
                                    await onSave(List<PlannerSection>.from(sections), null);
                                    return;
                                  }
                                  if (choice != 'change') return;
                                }
                                final parts = (sec.notifyTime ?? '08:00').split(':');
                                final init = TimeOfDay(
                                  hour: int.tryParse(parts[0]) ?? 8,
                                  minute: int.tryParse(parts.length > 1 ? parts[1] : '0') ?? 0,
                                );
                                if (!ctx.mounted) return;
                                final picked = await showTimePicker(context: ctx, initialTime: init);
                                if (picked != null) {
                                  final hhmm =
                                      '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}';
                                  setDialogState(() {
                                    sections[idx] = sec.copyWith(notifyEnabled: true, notifyTime: hhmm);
                                  });
                                  await onSave(List<PlannerSection>.from(sections), null);
                                }
                              },
                            ),
                            TextButton(
                              onPressed: sections.length <= 1
                                  ? null
                                  : () async {
                                      final confirmed = await showPlannerConfirmDialog(
                                        ctx,
                                        title: '🏷️ Delete Category Section',
                                        message:
                                            'Delete category section "${sec.name}"? Tasks in this section will be moved to default.',
                                        confirmLabel: 'Delete Section',
                                      );
                                      if (!confirmed) return;
                                      setDialogState(() {
                                        sections.removeWhere((s) => s.id == sec.id);
                                      });
                                      await onSave(List<PlannerSection>.from(sections), sec.id);
                                    },
                              child: const Text('Delete', style: TextStyle(color: Color(0xFFE11D48))),
                            ),
                          ],
                        ),
                      );
                    }),
              ],
            ),
          ),
        ),
        actions: [
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Done'),
          ),
        ],
      ),
    ),
  );
}

class CopyRoutineResult {
  final List<String> targetDays; // monday..sunday
  final bool alsoCreateDatedTodo;
  final String? datedTargetDate; // YYYY-MM-DD

  const CopyRoutineResult({
    required this.targetDays,
    this.alsoCreateDatedTodo = false,
    this.datedTargetDate,
  });
}

/// Dialog to copy a single routine or all active routines of a day to other days or a specific date (e.g., Tomorrow).
Future<CopyRoutineResult?> showCopyRoutineDialog(
  BuildContext context, {
  required String title,
  required String currentDay,
  required String selectedDate,
}) async {
  final baseDt = DateTime.tryParse(selectedDate) ?? DateTime.now();
  final tomorrowDt = baseDt.add(const Duration(days: 1));
  String fmtDate(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  const weekdayMap = {
    DateTime.monday: 'monday',
    DateTime.tuesday: 'tuesday',
    DateTime.wednesday: 'wednesday',
    DateTime.thursday: 'thursday',
    DateTime.friday: 'friday',
    DateTime.saturday: 'saturday',
    DateTime.sunday: 'sunday',
  };
  final tomorrowDayId = weekdayMap[tomorrowDt.weekday] ?? 'monday';
  final Set<String> selectedDays = {tomorrowDayId};
  bool createDated = false;
  DateTime targetDate = tomorrowDt;

  return showDialog<CopyRoutineResult>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDialogState) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: Text('📋 Copy $title', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
        content: SizedBox(
          width: 400,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Copy from ${currentDay[0].toUpperCase()}${currentDay.substring(1)} to:',
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: plannerDaysList.map((d) {
                    final id = d['id']!;
                    final isSel = selectedDays.contains(id);
                    return FilterChip(
                      label: Text(
                        id == tomorrowDayId ? '${d['short']} (Tomorrow)' : d['short']!,
                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                      ),
                      selected: isSel,
                      onSelected: (v) {
                        setDialogState(() {
                          if (v) {
                            selectedDays.add(id);
                          } else {
                            selectedDays.remove(id);
                          }
                        });
                      },
                    );
                  }).toList(),
                ),
                const SizedBox(height: 14),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: createDated,
                  title: const Text('Also add as Date-Specific To-Do', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  subtitle: Text('Target date: ${fmtDate(targetDate)}', style: const TextStyle(fontSize: 11)),
                  onChanged: (v) => setDialogState(() => createDated = v ?? false),
                ),
                if (createDated)
                  OutlinedButton.icon(
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: ctx,
                        initialDate: targetDate,
                        firstDate: DateTime.now().subtract(const Duration(days: 30)),
                        lastDate: DateTime.now().add(const Duration(days: 365)),
                      );
                      if (picked != null) setDialogState(() => targetDate = picked);
                    },
                    icon: const Icon(Icons.calendar_today_rounded, size: 15),
                    label: Text('Change Date (${fmtDate(targetDate)})'),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFFF4D6D),
              foregroundColor: Colors.white,
            ),
            onPressed: () {
              if (selectedDays.isEmpty && !createDated) return;
              Navigator.pop(
                ctx,
                CopyRoutineResult(
                  targetDays: selectedDays.toList(),
                  alsoCreateDatedTodo: createDated,
                  datedTargetDate: createDated ? fmtDate(targetDate) : null,
                ),
              );
            },
            child: const Text('Copy Routine'),
          ),
        ],
      ),
    ),
  );
}
