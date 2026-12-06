import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/theme/app_colors.dart';
import '../../../shared/models/diary_model.dart';
import '../../../shared/services/finance_api_service.dart';

const List<String> _kMoodOptions = [
  '✨ Grateful',
  '😊 Happy',
  '😌 Calm',
  '🥰 Loved',
  '🎉 Excited',
  '💡 Inspired',
  '🌧️ Reflective',
  '😴 Tired',
];

class MemoriesDiaryScreen extends ConsumerStatefulWidget {
  const MemoriesDiaryScreen({super.key});

  @override
  ConsumerState<MemoriesDiaryScreen> createState() => _MemoriesDiaryScreenState();
}

class _MemoriesDiaryScreenState extends ConsumerState<MemoriesDiaryScreen> {
  bool _isLoading = true;
  bool _isConnected = false;
  String _driveEmail = '';
  String _gdriveToken = '';
  String _appToken = '';
  String? _errorMsg;

  // Calendar & view state
  DateTime _focusedMonth = DateTime(DateTime.now().year, DateTime.now().month);
  DateTime _selectedDate = DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day);
  bool _showAllTimeline = false;
  bool _showSharedFeed = false;
  bool _calendarExpanded = true;
  String _searchQuery = '';
  final TextEditingController _searchCtrl = TextEditingController();

  List<DiaryEntry> _entries = [];
  List<DiaryEntry> _sharedEntries = [];
  Map<String, int> _datesWithCounts = {};
  int _totalMemories = 0;

  @override
  void initState() {
    super.initState();
    _loadDiary();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  String _fmtDate(DateTime d) => DateFormat('yyyy-MM-dd').format(d);
  String _fmtMonth(DateTime d) => DateFormat('yyyy-MM').format(d);

  Future<void> _loadDiary() async {
    setState(() {
      _isLoading = true;
      _errorMsg = null;
    });
    try {
      final api = ref.read(financeApiServiceProvider);
      final driveStatus = await api.getDriveStatus();
      final diaryStatus = await api.getDiaryStatus();
      final token = await api.getDiaryGdriveToken();
      final appToken = await api.getAppAuthToken();

      List<DiaryEntry> sharedEntries = [];
      try {
        sharedEntries = await api.getSharedDiaryEntries();
      } catch (_) {}

      final connected = diaryStatus['connected'] == true && token.isNotEmpty;
      if (!connected) {
        if (!mounted) return;
        setState(() {
          _isConnected = false;
          _driveEmail = (driveStatus['email'] ?? '').toString();
          _gdriveToken = '';
          _appToken = appToken;
          _entries = [];
          _sharedEntries = sharedEntries;
          _datesWithCounts = {};
          _isLoading = false;
        });
        return;
      }

      // Fetch entries: if in timeline/search mode, fetch across all dates; otherwise filter by selected date
      // We also pass month so calendar dots for the visible month are always up-to-date.
      final res = await api.getDiaryEntries(
        date: (_showAllTimeline || _searchQuery.trim().isNotEmpty) ? null : _fmtDate(_selectedDate),
        month: (_showAllTimeline || _searchQuery.trim().isNotEmpty) ? null : _fmtMonth(_focusedMonth),
        search: _searchQuery.trim().isEmpty ? null : _searchQuery.trim(),
      );

      if (!mounted) return;
      setState(() {
        _isConnected = true;
        _driveEmail = (diaryStatus['account_email'] ?? driveStatus['email'] ?? '').toString();
        _gdriveToken = token;
        _appToken = appToken;
        _entries = res.entries;
        _sharedEntries = sharedEntries;
        _datesWithCounts = res.datesWithCounts;
        _totalMemories = res.total;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMsg = e.toString().replaceFirst('Exception: ', '');
        _isLoading = false;
      });
    }
  }

  Future<void> _connectGoogleDrive() async {
    try {
      final api = ref.read(financeApiServiceProvider);
      final session = await api.getGoogleAuthSession(purpose: 'drive_diary');
      final url = session['auth_url'] ?? '';
      final sessionId = session['session_id'] ?? '';
      final uri = Uri.parse(url);
      if (!await launchUrl(uri, mode: LaunchMode.externalApplication, webOnlyWindowName: '_self')) {
        throw Exception('Could not open browser for Google sign-in.');
      }

      // On mobile/desktop, poll backend until browser OAuth finishes and auto-unlock Diary
      if (!kIsWeb && sessionId.isNotEmpty && mounted) {
        for (var i = 0; i < 60; i++) {
          await Future.delayed(const Duration(seconds: 2));
          if (!mounted) return;
          final done = await api.pollAndSaveGoogleDriveAuth(sessionId);
          if (done) {
            if (!mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Google Drive connected for Memories Diary! 📔')),
            );
            await _loadDiary();
            return;
          }
        }
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not start Google Drive sign-in: $e')),
      );
    }
  }

  Future<void> _openEditor({DiaryEntry? existing}) async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => _MemoryEditorPage(
          initialDate: existing != null
              ? (DateTime.tryParse(existing.date) ?? _selectedDate)
              : _selectedDate,
          existing: existing,
          gdriveToken: _gdriveToken,
        ),
      ),
    );
    if (saved == true) {
      await _loadDiary();
    }
  }

  Future<void> _openReader(DiaryEntry entry) async {
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => _MemoryReaderPage(
          entry: entry,
          gdriveToken: _gdriveToken,
          appToken: _appToken,
        ),
      ),
    );
    if (changed == true) {
      await _loadDiary();
    }
  }

  String _formatRemainingShare(String expiresAtIso) {
    final exp = DateTime.tryParse(expiresAtIso);
    if (exp == null) return '24h';
    final diff = exp.difference(DateTime.now().toUtc());
    if (diff.isNegative) return 'Expired';
    if (diff.inHours >= 1) return '${diff.inHours}h left';
    final mins = diff.inMinutes.clamp(1, 59);
    return '${mins}m left';
  }

  Future<void> _deleteEntry(DiaryEntry entry) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Memory?'),
        content: Text(
          'This will permanently remove "${entry.title.isEmpty ? 'Untitled memory' : entry.title}" and its photos from your Google Drive.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.expense),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    try {
      await ref.read(financeApiServiceProvider).deleteDiaryEntry(entry.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Memory deleted from Google Drive.')),
      );
      await _loadDiary();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Delete failed: ${e.toString().replaceFirst('Exception: ', '')}')),
      );
    }
  }

  Future<void> _jumpToDatePicker() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked != null) {
      setState(() {
        _selectedDate = DateTime(picked.year, picked.month, picked.day);
        _focusedMonth = DateTime(picked.year, picked.month);
        _showAllTimeline = false;
      });
      await _loadDiary();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (!_isConnected && !_showSharedFeed) {
      return _buildDriveGate();
    }

    final displayedEntries = _showSharedFeed ? _sharedEntries : _entries;

    return Scaffold(
      backgroundColor: AppColors.background,
      floatingActionButton: _showSharedFeed
          ? null
          : Container(
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF8B5CF6), Color(0xFF9F7376)],
                ),
                borderRadius: BorderRadius.circular(28),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF9F7376).withOpacity(0.32),
                    blurRadius: 12,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(28),
                  onTap: () => _openEditor(),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 18, vertical: 13),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.playlist_add_rounded, color: Colors.white, size: 20),
                        SizedBox(width: 8),
                        Text(
                          'New Memory',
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
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color(0xFFF3ECFF),
              Color(0xFFFAF7FF),
              Color(0xFFFFFFFF),
            ],
          ),
        ),
        child: RefreshIndicator(
          onRefresh: _loadDiary,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
            children: [
            _buildNotionHeader(),
            const SizedBox(height: 12),
            _buildSearchAndViewBar(),
            const SizedBox(height: 12),
            if (_showSharedFeed) ...[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: AppColors.primaryContainer.withOpacity(0.55),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppColors.primary.withOpacity(0.25)),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.schedule_rounded, size: 18, color: AppColors.primary),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Memories shared with you are visible for 24 hours. Comments save directly to the poster\'s Google Drive.',
                        style: TextStyle(fontSize: 12.5, color: AppColors.textPrimary),
                      ),
                    ),
                  ],
                ),
              ),
            ] else if (!_showAllTimeline && _searchQuery.trim().isEmpty) ...[
              _buildCalendarCard(),
              const SizedBox(height: 16),
              _buildSelectedDateHeader(),
              const SizedBox(height: 10),
            ],
            if (_errorMsg != null)
              Container(
                padding: const EdgeInsets.all(14),
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: AppColors.expenseBackground,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppColors.expense.withOpacity(0.3)),
                ),
                child: Text(_errorMsg!, style: const TextStyle(color: AppColors.expense)),
              ),
            if (displayedEntries.isEmpty)
              _showSharedFeed
                  ? Container(
                      padding: const EdgeInsets.all(28),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: const Column(
                        children: [
                          Icon(Icons.group_outlined, size: 42, color: AppColors.textMuted),
                          SizedBox(height: 10),
                          Text(
                            'No shared memories right now',
                            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                          ),
                          SizedBox(height: 4),
                          Text(
                            'When family members share a post with your User ID, it will appear here for 24 hours.',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
                          ),
                        ],
                      ),
                    )
                  : _buildEmptyState()
            else
              ...displayedEntries.map((entry) => _buildMemoryCard(entry)),
          ],
        ),
        ),
      ),
    );
  }

  Widget _buildDriveGate() {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Container(
            padding: const EdgeInsets.all(28),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: AppColors.border),
              boxShadow: [
                BoxShadow(
                  color: AppColors.primary.withOpacity(0.08),
                  blurRadius: 24,
                  offset: const Offset(0, 10),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    color: AppColors.primaryContainer,
                    borderRadius: BorderRadius.circular(22),
                  ),
                  child: const Icon(Icons.auto_stories_rounded, size: 36, color: AppColors.primary),
                ),
                const SizedBox(height: 18),
                const Text(
                  'Memories Diary',
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'A Notion-style personal space for your thoughts, daily moments, and photos.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 14, color: AppColors.textSecondary, height: 1.45),
                ),
                const SizedBox(height: 18),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceVariant,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.cloud_done_outlined, color: AppColors.googleDriveGreen, size: 22),
                      SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Google Drive is required for Memories Diary. All your notes & photos are stored privately in your own Google Drive — never on MongoDB.',
                          style: TextStyle(fontSize: 12.5, color: AppColors.textPrimary, height: 1.4),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 22),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton.icon(
                    onPressed: _connectGoogleDrive,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                    icon: const Icon(Icons.add_to_drive_rounded),
                    label: const Text(
                      'Connect Google Drive',
                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                TextButton.icon(
                  onPressed: _loadDiary,
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text('Check Connection'),
                ),
                if (_sharedEntries.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: () => setState(() => _showSharedFeed = true),
                    icon: const Icon(Icons.group_outlined, size: 18),
                    label: Text('View ${_sharedEntries.length} Shared Memories (24h)'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildNotionHeader() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 2, 4, 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          'Memories Diary',
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            fontStyle: FontStyle.italic,
                            color: const Color(0xFF2D2927),
                            letterSpacing: -0.3,
                          ),
                        ),
                        const SizedBox(width: 5),
                        const Icon(Icons.favorite_border_rounded, size: 18, color: Color(0xFFBA8F92)),
                      ],
                    ),
                    const SizedBox(height: 3),
                    const Text(
                      '✨ Your Personal Memory Space ✨',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                        color: Color(0xFFBA8F92),
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.85),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFFE9D5FF)),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.spa_rounded, size: 18, color: Color(0xFF10B981)),
                    SizedBox(width: 5),
                    Icon(Icons.menu_book_rounded, size: 20, color: Color(0xFFEC4899)),
                    SizedBox(width: 4),
                    Icon(Icons.local_fire_department_rounded, size: 18, color: Color(0xFFF59E0B)),
                  ],
                ),
              ),
            ],
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: const Color(0xFFF5E9EA)),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFFBA8F92).withOpacity(0.06),
                blurRadius: 14,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFFFFE4E6), Color(0xFFFCE7F3)],
                  ),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Center(
                  child: Text('📔', style: TextStyle(fontSize: 24)),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Memories Diary',
                      style: TextStyle(
                        fontSize: 17.5,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                        letterSpacing: -0.2,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        const Icon(Icons.cloud_done_rounded, size: 14, color: AppColors.googleDriveGreen),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            _driveEmail.isNotEmpty
                                ? 'Drive: $_driveEmail · $_totalMemories memories'
                                : 'Google Drive Synced · $_totalMemories memories',
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: AppColors.textMuted),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSearchAndViewBar() {
    return Row(
      children: [
        Expanded(
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.03),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: TextField(
              controller: _searchCtrl,
              onChanged: (val) {
                setState(() => _searchQuery = val);
                _loadDiary();
              },
              decoration: InputDecoration(
                hintText: 'Search memories...',
                hintStyle: const TextStyle(fontSize: 13, color: AppColors.textMuted),
                prefixIcon: const Icon(Icons.search_rounded, size: 20, color: AppColors.textSecondary),
                suffixIcon: _searchQuery.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: () {
                          _searchCtrl.clear();
                          setState(() => _searchQuery = '');
                          _loadDiary();
                        },
                      )
                    : null,
                filled: true,
                fillColor: AppColors.surface,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                  borderSide: const BorderSide(color: Color(0xFFF5E9EA)),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                  borderSide: const BorderSide(color: Color(0xFFF5E9EA)),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: const Color(0xFFF5E9EA)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildViewModeTab(
                active: !_showSharedFeed && !_showAllTimeline,
                icon: Icons.calendar_today_rounded,
                onTap: () {
                  setState(() {
                    _showSharedFeed = false;
                    _showAllTimeline = false;
                  });
                  _loadDiary();
                },
              ),
              _buildViewModeTab(
                active: !_showSharedFeed && _showAllTimeline,
                icon: Icons.format_list_bulleted_rounded,
                onTap: () {
                  setState(() {
                    _showSharedFeed = false;
                    _showAllTimeline = true;
                  });
                  _loadDiary();
                },
              ),
              _buildViewModeTab(
                active: _showSharedFeed,
                icon: Icons.photo_library_outlined,
                badgeCount: _sharedEntries.length,
                onTap: () {
                  setState(() {
                    _showSharedFeed = true;
                    _showAllTimeline = false;
                  });
                  _loadDiary();
                },
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildViewModeTab({
    required bool active,
    required IconData icon,
    required VoidCallback onTap,
    int badgeCount = 0,
  }) {
    final iconWidget = Badge(
      isLabelVisible: badgeCount > 0,
      label: Text('$badgeCount'),
      child: Icon(
        icon,
        size: 18,
        color: active ? const Color(0xFF9F7376) : AppColors.textSecondary,
      ),
    );
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        decoration: BoxDecoration(
          color: active ? const Color(0xFFF5E9EA) : Colors.transparent,
          borderRadius: BorderRadius.circular(16),
        ),
        child: iconWidget,
      ),
    );
  }

  Widget _buildCalendarCard() {
    final year = _focusedMonth.year;
    final month = _focusedMonth.month;
    final firstDayOfMonth = DateTime(year, month, 1);
    final daysInMonth = DateUtils.getDaysInMonth(year, month);
    // Monday = 1 .. Sunday = 7
    final leadingEmpty = (firstDayOfMonth.weekday - 1) % 7;
    final totalCells = leadingEmpty + daysInMonth;
    final rowCount = (totalCells / 7).ceil();
    final today = DateTime.now();

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: const Color(0xFFF5E9EA)),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFFBA8F92).withOpacity(0.05),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        children: [
          Row(
            children: [
              IconButton(
                icon: const Icon(Icons.chevron_left_rounded, size: 22),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                onPressed: () {
                  setState(() {
                    _focusedMonth = DateTime(year, month - 1);
                  });
                  _loadDiary();
                },
              ),
              Expanded(
                child: InkWell(
                  onTap: _jumpToDatePicker,
                  borderRadius: BorderRadius.circular(10),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.calendar_today_rounded, size: 15, color: Color(0xFFBA8F92)),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            DateFormat('MMMM yyyy').format(_focusedMonth),
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w800,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 2),
                        const Icon(Icons.arrow_drop_down_rounded, color: AppColors.textSecondary, size: 20),
                      ],
                    ),
                  ),
                ),
              ),
              InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () {
                  final now = DateTime.now();
                  setState(() {
                    _focusedMonth = DateTime(now.year, now.month);
                    _selectedDate = DateTime(now.year, now.month, now.day);
                  });
                  _loadDiary();
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF5E9EA),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Text(
                    'Today',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF9F7376),
                    ),
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.chevron_right_rounded, size: 22),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                onPressed: () {
                  setState(() {
                    _focusedMonth = DateTime(year, month + 1);
                  });
                  _loadDiary();
                },
              ),
              IconButton(
                icon: Icon(_calendarExpanded ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 20),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 32),
                onPressed: () => setState(() => _calendarExpanded = !_calendarExpanded),
              ),
            ],
          ),
          if (_calendarExpanded) ...[
            const SizedBox(height: 10),
            Row(
              children: ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN']
                  .map(
                    (d) => Expanded(
                      child: Center(
                        child: Text(
                          d,
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: d == 'SUN' ? const Color(0xFFEC4899) : AppColors.textMuted,
                          ),
                        ),
                      ),
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 6),
            ...List.generate(rowCount, (row) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: List.generate(7, (col) {
                    final cellIndex = row * 7 + col;
                    final dayNum = cellIndex - leadingEmpty + 1;
                    if (dayNum < 1 || dayNum > daysInMonth) {
                      return const Expanded(child: SizedBox(height: 40));
                    }
                    final cellDate = DateTime(year, month, dayNum);
                    final key = _fmtDate(cellDate);
                    final postCount = _datesWithCounts[key] ?? 0;
                    final isSelected = cellDate.year == _selectedDate.year &&
                        cellDate.month == _selectedDate.month &&
                        cellDate.day == _selectedDate.day;
                    final isToday = cellDate.year == today.year &&
                        cellDate.month == today.month &&
                        cellDate.day == today.day;

                    return Expanded(
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () {
                          setState(() => _selectedDate = cellDate);
                          _loadDiary();
                        },
                        child: Container(
                          height: 40,
                          margin: const EdgeInsets.symmetric(horizontal: 2),
                          decoration: BoxDecoration(
                            gradient: isSelected
                                ? const LinearGradient(
                                    colors: [Color(0xFF9D7BF7), Color(0xFFBA8F92)],
                                  )
                                : null,
                            color: isSelected
                                ? null
                                : (postCount > 0 ? AppColors.surfaceVariant : Colors.transparent),
                            borderRadius: BorderRadius.circular(12),
                            border: isToday && !isSelected
                                ? Border.all(color: const Color(0xFFBA8F92), width: 1.5)
                                : null,
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                '$dayNum',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: isSelected || postCount > 0 ? FontWeight.w700 : FontWeight.w500,
                                  color: isSelected ? Colors.white : AppColors.textPrimary,
                                ),
                              ),
                              if (postCount > 0) ...[
                                const SizedBox(height: 2),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: List.generate(
                                    postCount > 3 ? 3 : postCount,
                                    (_) => Container(
                                      width: 4.5,
                                      height: 4.5,
                                      margin: const EdgeInsets.symmetric(horizontal: 1),
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: isSelected ? Colors.white : AppColors.peachAccent,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    );
                  }),
                ),
              );
            }),
          ],
        ],
      ),
    );
  }

  Widget _buildSelectedDateHeader() {
    final label = DateFormat('EEEE, MMM d, yyyy').format(_selectedDate);
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Text('✨ ', style: TextStyle(fontSize: 14)),
                  Flexible(
                    child: Text(
                      label,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                _entries.isEmpty
                    ? 'No memories recorded for this date yet'
                    : '${_entries.length} ${_entries.length == 1 ? 'memory' : 'memories'}',
                style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        OutlinedButton.icon(
          onPressed: () => _openEditor(),
          style: OutlinedButton.styleFrom(
            foregroundColor: const Color(0xFF5B21B6),
            backgroundColor: Colors.white,
            side: const BorderSide(color: Color(0xFFDDD6FE)),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          ),
          icon: const Icon(Icons.add_rounded, size: 17),
          label: const Text('Add Post', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
        ),
      ],
    );
  }

  Widget _buildEmptyState() {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 34, horizontal: 22),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: const Color(0xFFF5E9EA)),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFFBA8F92).withOpacity(0.05),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        children: [
          SizedBox(
            width: 88,
            height: 76,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Container(
                  width: 78,
                  height: 54,
                  decoration: BoxDecoration(
                    color: const Color(0xFFF3ECFF),
                    borderRadius: BorderRadius.circular(28),
                  ),
                ),
                Transform.rotate(
                  angle: -0.08,
                  child: Container(
                    width: 56,
                    height: 52,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFDDD6FE)),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFFBA8F92).withOpacity(0.10),
                          blurRadius: 10,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Container(
                      margin: const EdgeInsets.all(5),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [Color(0xFFFDE68A), Color(0xFFF472B6), Color(0xFFD6B2B5)],
                        ),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(Icons.landscape_rounded, color: Colors.white, size: 22),
                    ),
                  ),
                ),
                Positioned(
                  right: 10,
                  bottom: 6,
                  child: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withOpacity(0.08),
                          blurRadius: 6,
                        ),
                      ],
                    ),
                    child: const Icon(Icons.favorite_rounded, size: 12, color: Color(0xFFEC4899)),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Text(
            _searchQuery.trim().isNotEmpty
                ? 'No memories match "$_searchQuery"'
                : 'A blank page for ${DateFormat('MMM d').format(_selectedDate)}',
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Write whatever is on your mind and attach photos. You can add multiple posts on the same date!',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary, height: 1.4),
          ),
          const SizedBox(height: 18),
          Container(
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFF8B5CF6), Color(0xFF9F7376)],
              ),
              borderRadius: BorderRadius.circular(24),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF9F7376).withOpacity(0.28),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                borderRadius: BorderRadius.circular(24),
                onTap: () => _openEditor(),
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 22, vertical: 12),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.edit_rounded, color: Colors.white, size: 17),
                      SizedBox(width: 8),
                      Text(
                        'Write a Memory',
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
        ],
      ),
    );
  }

  Widget _buildMemoryCard(DiaryEntry entry) {
    final api = ref.read(financeApiServiceProvider);
    final parsedCreated = DateTime.tryParse(entry.createdAt)?.toLocal();
    final timeStr = parsedCreated != null ? DateFormat('h:mm a').format(parsedCreated) : '';

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.border),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.025),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () => _openReader(entry),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (entry.photos.isNotEmpty)
              ClipRRect(
                borderRadius: const BorderRadius.vertical(top: Radius.circular(19)),
                child: SizedBox(
                  height: 185,
                  width: double.infinity,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Image.network(
                        api.getDiaryPhotoUrl(
                          entry.photos.first.driveFileId,
                          token: entry.isShared ? _appToken : _gdriveToken,
                          ownerId: entry.isShared ? entry.ownerUserId : null,
                        ),
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => Container(
                          color: AppColors.surfaceVariant,
                          child: const Center(
                            child: Icon(Icons.broken_image_outlined, color: AppColors.textMuted),
                          ),
                        ),
                      ),
                      if (entry.photos.length > 1)
                        Positioned(
                          right: 10,
                          bottom: 10,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(
                              color: Colors.black.withOpacity(0.65),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.photo_library_rounded, color: Colors.white, size: 14),
                                const SizedBox(width: 4),
                                Text(
                                  '+${entry.photos.length - 1}',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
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
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      if (entry.isShared)
                        Container(
                          margin: const EdgeInsets.only(right: 8),
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: AppColors.peach,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            'From ${entry.ownerName} • ${_formatRemainingShare(entry.shareExpiresAt)}',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        )
                      else if (entry.sharedWith.isNotEmpty)
                        Container(
                          margin: const EdgeInsets.only(right: 8),
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: AppColors.primaryContainer,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            'Shared (${entry.sharedWith.length}) • ${_formatRemainingShare(entry.shareExpiresAt)}',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: AppColors.primary,
                            ),
                          ),
                        ),
                      if (entry.comments.isNotEmpty)
                        Container(
                          margin: const EdgeInsets.only(right: 8),
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: AppColors.surfaceVariant,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            '💬 ${entry.comments.length}',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ),
                      if (_showAllTimeline || _searchQuery.trim().isNotEmpty || entry.isShared)
                        Container(
                          margin: const EdgeInsets.only(right: 8),
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: AppColors.primaryContainer,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            entry.date,
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: AppColors.primary,
                            ),
                          ),
                        ),
                      if (entry.mood.isNotEmpty)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: AppColors.peach,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            entry.mood,
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ),
                      const Spacer(),
                      if (timeStr.isNotEmpty)
                        Text(
                          timeStr,
                          style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted),
                        ),
                      PopupMenuButton<String>(
                        icon: const Icon(Icons.more_horiz_rounded, size: 20, color: AppColors.textSecondary),
                        onSelected: (val) {
                          if (val == 'edit') _openEditor(existing: entry);
                          if (val == 'delete') _deleteEntry(entry);
                        },
                        itemBuilder: (_) => const [
                          PopupMenuItem(
                            value: 'edit',
                            child: Row(
                              children: [
                                Icon(Icons.edit_outlined, size: 18),
                                SizedBox(width: 8),
                                Text('Edit'),
                              ],
                            ),
                          ),
                          PopupMenuItem(
                            value: 'delete',
                            child: Row(
                              children: [
                                Icon(Icons.delete_outline_rounded, size: 18, color: AppColors.expense),
                                SizedBox(width: 8),
                                Text('Delete', style: TextStyle(color: AppColors.expense)),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  if (entry.title.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      entry.title,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                        letterSpacing: -0.2,
                      ),
                    ),
                  ],
                  if (entry.content.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      entry.content,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        color: AppColors.textSecondary,
                        height: 1.5,
                      ),
                    ),
                  ],
                  if (entry.tags.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: entry.tags
                          .map(
                            (t) => Container(
                              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                              decoration: BoxDecoration(
                                color: AppColors.surfaceVariant,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                '#$t',
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.primary,
                                ),
                              ),
                            ),
                          )
                          .toList(),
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
}

// =============================================================================
// NOTION-STYLE MEMORY READER PAGE
// =============================================================================
class _MemoryReaderPage extends ConsumerStatefulWidget {
  final DiaryEntry entry;
  final String gdriveToken;
  final String appToken;

  const _MemoryReaderPage({
    required this.entry,
    required this.gdriveToken,
    required this.appToken,
  });

  @override
  ConsumerState<_MemoryReaderPage> createState() => _MemoryReaderPageState();
}

class _MemoryReaderPageState extends ConsumerState<_MemoryReaderPage> {
  late List<DiaryComment> _comments;
  final TextEditingController _commentCtrl = TextEditingController();
  bool _isPostingComment = false;
  bool _changed = false;

  @override
  void initState() {
    super.initState();
    _comments = List<DiaryComment>.from(widget.entry.comments);
  }

  @override
  void dispose() {
    _commentCtrl.dispose();
    super.dispose();
  }

  Future<void> _submitComment() async {
    final text = _commentCtrl.text.trim();
    if (text.isEmpty || _isPostingComment) return;
    setState(() => _isPostingComment = true);
    try {
      final api = ref.read(financeApiServiceProvider);
      final updated = await api.addDiaryComment(
        entryId: widget.entry.id,
        text: text,
        ownerUserId: widget.entry.isShared ? widget.entry.ownerUserId : null,
      );
      if (!mounted) return;
      _commentCtrl.clear();
      setState(() {
        _comments = updated;
        _changed = true;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Comment failed: ${e.toString().replaceFirst('Exception: ', '')}')),
      );
    } finally {
      if (mounted) setState(() => _isPostingComment = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final api = ref.read(financeApiServiceProvider);
    final entry = widget.entry;
    final parsedDate = DateTime.tryParse(entry.date);
    final dateLabel = parsedDate != null
        ? DateFormat('EEEE, MMMM d, yyyy').format(parsedDate)
        : entry.date;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.pop(context, _changed);
      },
      child: Scaffold(
        backgroundColor: AppColors.surface,
        appBar: AppBar(
          backgroundColor: AppColors.surface,
          elevation: 0,
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: () => Navigator.pop(context, _changed),
          ),
          title: Text(
            dateLabel,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
          ),
          actions: entry.isShared
              ? null
              : [
                  IconButton(
                    tooltip: 'Edit Memory',
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: () async {
                      final updated = await Navigator.push<bool>(
                        context,
                        MaterialPageRoute(
                          builder: (_) => _MemoryEditorPage(
                            initialDate: parsedDate ?? DateTime.now(),
                            existing: entry,
                            gdriveToken: widget.gdriveToken,
                          ),
                        ),
                      );
                      if (updated == true && context.mounted) {
                        Navigator.pop(context, true);
                      }
                    },
                  ),
                  IconButton(
                    tooltip: 'Delete Memory',
                    icon: const Icon(Icons.delete_outline_rounded, color: AppColors.expense),
                    onPressed: () async {
                      final confirm = await showDialog<bool>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: const Text('Delete Memory?'),
                          content: const Text('This will remove this memory and its photos from Google Drive.'),
                          actions: [
                            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                            ElevatedButton(
                              style: ElevatedButton.styleFrom(backgroundColor: AppColors.expense),
                              onPressed: () => Navigator.pop(ctx, true),
                              child: const Text('Delete', style: TextStyle(color: Colors.white)),
                            ),
                          ],
                        ),
                      );
                      if (confirm != true) return;
                      await api.deleteDiaryEntry(entry.id);
                      if (context.mounted) Navigator.pop(context, true);
                    },
                  ),
                ],
        ),
        body: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 10, 22, 24),
                children: [
                  if (entry.isShared)
                    Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: AppColors.peach,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.group_outlined, size: 16),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Shared by ${entry.ownerName} • Visible for 24h',
                              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                            ),
                          ),
                        ],
                      ),
                    )
                  else if (entry.sharedWith.isNotEmpty)
                    Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: AppColors.primaryContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        'Shared for 24h with: ${entry.sharedWith.join(', ')}',
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.primary),
                      ),
                    ),
                  if (entry.mood.isNotEmpty)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(
                          color: AppColors.peach,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          entry.mood,
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                  Text(
                    entry.title.isEmpty ? 'Untitled Memory' : entry.title,
                    style: const TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.w800,
                      color: AppColors.textPrimary,
                      letterSpacing: -0.4,
                    ),
                  ),
                  if (entry.tags.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: entry.tags
                          .map(
                            (t) => Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: AppColors.surfaceVariant,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                '#$t',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.primary,
                                ),
                              ),
                            ),
                          )
                          .toList(),
                    ),
                  ],
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Divider(color: AppColors.border),
                  ),
                  if (entry.photos.isNotEmpty) ...[
                    ...entry.photos.map((photo) {
                      final url = api.getDiaryPhotoUrl(
                        photo.driveFileId,
                        token: entry.isShared ? widget.appToken : widget.gdriveToken,
                        ownerId: entry.isShared ? entry.ownerUserId : null,
                      );
                      return Container(
                        margin: const EdgeInsets.only(bottom: 16),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(15),
                          child: Image.network(
                            url,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => const SizedBox(
                              height: 180,
                              child: Center(child: Icon(Icons.broken_image_outlined)),
                            ),
                          ),
                        ),
                      );
                    }),
                    const SizedBox(height: 6),
                  ],
                  if (entry.content.isNotEmpty)
                    SelectableText(
                      entry.content,
                      style: const TextStyle(
                        fontSize: 16,
                        color: AppColors.textPrimary,
                        height: 1.7,
                      ),
                    ),
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 20),
                    child: Divider(color: AppColors.border),
                  ),
                  Text(
                    'Comments (${_comments.length})',
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (_comments.isEmpty)
                    const Text(
                      'No comments yet. Family members with 24h access can leave a comment below.',
                      style: TextStyle(fontSize: 13, color: AppColors.textMuted),
                    )
                  else
                    ..._comments.map((c) {
                      final parsedAt = DateTime.tryParse(c.createdAt)?.toLocal();
                      final timeLabel = parsedAt != null ? DateFormat('MMM d, h:mm a').format(parsedAt) : '';
                      return Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppColors.surfaceVariant,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  c.authorName,
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.primary,
                                  ),
                                ),
                                if (timeLabel.isNotEmpty)
                                  Text(
                                    timeLabel,
                                    style: const TextStyle(fontSize: 11, color: AppColors.textMuted),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              c.text,
                              style: const TextStyle(fontSize: 14, color: AppColors.textPrimary, height: 1.4),
                            ),
                          ],
                        ),
                      );
                    }),
                ],
              ),
            ),
            if (entry.isShared || entry.sharedWith.isNotEmpty || _comments.isNotEmpty)
              Container(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
                decoration: const BoxDecoration(
                  color: AppColors.surface,
                  border: Border(top: BorderSide(color: AppColors.border)),
                ),
                child: SafeArea(
                  top: false,
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _commentCtrl,
                          minLines: 1,
                          maxLines: 3,
                          decoration: InputDecoration(
                            hintText: 'Write a comment...',
                            hintStyle: const TextStyle(fontSize: 13.5, color: AppColors.textMuted),
                            isDense: true,
                            filled: true,
                            fillColor: AppColors.surfaceVariant,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: const BorderSide(color: AppColors.border),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: const BorderSide(color: AppColors.border),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton.filled(
                        onPressed: _isPostingComment ? null : _submitComment,
                        icon: _isPostingComment
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                              )
                            : const Icon(Icons.send_rounded),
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
}

// =============================================================================
// NOTION-STYLE MEMORY EDITOR PAGE (CREATE & UPDATE)
// =============================================================================
class _MemoryEditorPage extends ConsumerStatefulWidget {
  final DateTime initialDate;
  final DiaryEntry? existing;
  final String gdriveToken;

  const _MemoryEditorPage({
    required this.initialDate,
    required this.gdriveToken,
    this.existing,
  });

  @override
  ConsumerState<_MemoryEditorPage> createState() => _MemoryEditorPageState();
}

class _MemoryEditorPageState extends ConsumerState<_MemoryEditorPage> {
  late DateTime _date;
  late TextEditingController _titleCtrl;
  late TextEditingController _contentCtrl;
  late TextEditingController _tagCtrl;
  late TextEditingController _shareIdCtrl;
  String _mood = '';
  List<String> _tags = [];
  List<DiaryPhoto> _photos = [];
  List<DiaryContact> _contacts = [];
  List<String> _selectedShareIds = [];
  bool _isUploadingPhoto = false;
  bool _isAddingContact = false;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _date = widget.initialDate;
    _titleCtrl = TextEditingController(text: widget.existing?.title ?? '');
    _contentCtrl = TextEditingController(text: widget.existing?.content ?? '');
    _tagCtrl = TextEditingController();
    _shareIdCtrl = TextEditingController();
    _mood = widget.existing?.mood ?? '';
    _tags = List<String>.from(widget.existing?.tags ?? []);
    _photos = List<DiaryPhoto>.from(widget.existing?.photos ?? []);
    _selectedShareIds = List<String>.from(widget.existing?.sharedWith ?? []);
    _loadSavedContacts();
  }

  Future<void> _loadSavedContacts() async {
    try {
      final api = ref.read(financeApiServiceProvider);
      final contacts = await api.getDiaryContacts();
      if (!mounted) return;
      setState(() => _contacts = contacts);
    } catch (_) {}
  }

  Future<void> _addShareContact() async {
    final id = _shareIdCtrl.text.trim().toLowerCase();
    if (id.isEmpty || _isAddingContact) return;
    setState(() => _isAddingContact = true);
    try {
      final api = ref.read(financeApiServiceProvider);
      final updated = await api.addDiaryContact(id);
      if (!mounted) return;
      _shareIdCtrl.clear();
      setState(() {
        _contacts = updated;
        if (!_selectedShareIds.contains(id) && _selectedShareIds.length < 10) {
          _selectedShareIds.add(id);
        }
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
      );
    } finally {
      if (mounted) setState(() => _isAddingContact = false);
    }
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _contentCtrl.dispose();
    _tagCtrl.dispose();
    _shareIdCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickAndUploadPhotos() async {
    final picker = ImagePicker();
    List<XFile> picked = [];
    try {
      picked = await picker.pickMultiImage(imageQuality: 85, maxWidth: 1920);
    } catch (_) {
      final single = await picker.pickImage(source: ImageSource.gallery, imageQuality: 85, maxWidth: 1920);
      if (single != null) picked = [single];
    }
    if (picked.isEmpty) return;

    setState(() => _isUploadingPhoto = true);
    final api = ref.read(financeApiServiceProvider);
    try {
      for (final file in picked) {
        final bytes = await file.readAsBytes();
        final ext = file.name.split('.').last.toLowerCase();
        final mime = ext == 'png'
            ? 'image/png'
            : (ext == 'webp' ? 'image/webp' : 'image/jpeg');
        final uploaded = await api.uploadDiaryPhoto(
          filename: file.name.isEmpty ? 'memory.jpg' : file.name,
          mimeType: mime,
          bytes: bytes,
        );
        if (!mounted) return;
        setState(() => _photos.add(uploaded));
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Photo upload failed: ${e.toString().replaceFirst('Exception: ', '')}')),
      );
    } finally {
      if (mounted) setState(() => _isUploadingPhoto = false);
    }
  }

  void _addTag() {
    final clean = _tagCtrl.text.trim().replaceAll('#', '');
    if (clean.isEmpty) return;
    if (!_tags.any((t) => t.toLowerCase() == clean.toLowerCase())) {
      setState(() => _tags.add(clean));
    }
    _tagCtrl.clear();
  }

  Future<void> _save() async {
    if (_titleCtrl.text.trim().isEmpty && _contentCtrl.text.trim().isEmpty && _photos.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Write something or attach a photo first!')),
      );
      return;
    }

    setState(() => _isSaving = true);
    final api = ref.read(financeApiServiceProvider);
    final dateStr = DateFormat('yyyy-MM-dd').format(_date);

    try {
      if (widget.existing == null) {
        await api.createDiaryEntry(
          date: dateStr,
          title: _titleCtrl.text.trim(),
          content: _contentCtrl.text.trim(),
          mood: _mood,
          tags: _tags,
          photos: _photos,
          sharedWith: _selectedShareIds,
        );
      } else {
        await api.updateDiaryEntry(
          id: widget.existing!.id,
          date: dateStr,
          title: _titleCtrl.text.trim(),
          content: _contentCtrl.text.trim(),
          mood: _mood,
          tags: _tags,
          photos: _photos,
          sharedWith: _selectedShareIds,
        );
      }
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Save failed: ${e.toString().replaceFirst('Exception: ', '')}')),
      );
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final api = ref.read(financeApiServiceProvider);
    return Scaffold(
      backgroundColor: AppColors.surface,
      appBar: AppBar(
        backgroundColor: AppColors.surface,
        elevation: 0,
        title: Text(
          widget.existing == null ? 'New Memory' : 'Edit Memory',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: ElevatedButton.icon(
              onPressed: (_isSaving || _isUploadingPhoto) ? null : _save,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              icon: _isSaving
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.cloud_upload_outlined, size: 18),
              label: Text(_isSaving ? 'Saving...' : 'Save to Drive'),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 48),
        children: [
          // Notion-like Properties Row: Date & Photo Button
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ActionChip(
                avatar: const Icon(Icons.calendar_today_rounded, size: 16, color: AppColors.primary),
                backgroundColor: AppColors.primaryContainer,
                side: BorderSide.none,
                label: Text(
                  DateFormat('EEE, MMM d, yyyy').format(_date),
                  style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.primary),
                ),
                onPressed: () async {
                  final picked = await showDatePicker(
                    context: context,
                    initialDate: _date,
                    firstDate: DateTime(2000),
                    lastDate: DateTime(2100),
                  );
                  if (picked != null) setState(() => _date = picked);
                },
              ),
              ActionChip(
                avatar: _isUploadingPhoto
                    ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.add_photo_alternate_outlined, size: 18, color: AppColors.textPrimary),
                backgroundColor: AppColors.surfaceVariant,
                side: const BorderSide(color: AppColors.border),
                label: Text(_isUploadingPhoto ? 'Uploading to Drive...' : 'Add Photos'),
                onPressed: _isUploadingPhoto ? null : _pickAndUploadPhotos,
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Mood selector
          SizedBox(
            height: 36,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: _kMoodOptions.map((m) {
                final selected = _mood == m;
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(m, style: const TextStyle(fontSize: 12.5)),
                    selected: selected,
                    selectedColor: AppColors.peach,
                    backgroundColor: AppColors.surfaceVariant,
                    side: BorderSide(color: selected ? AppColors.peachAccent : AppColors.border),
                    onSelected: (val) => setState(() => _mood = val ? m : ''),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 16),

          // Attached Photos Strip
          if (_photos.isNotEmpty) ...[
            SizedBox(
              height: 120,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                itemCount: _photos.length,
                itemBuilder: (_, i) {
                  final p = _photos[i];
                  return Stack(
                    children: [
                      Container(
                        width: 120,
                        height: 120,
                        margin: const EdgeInsets.only(right: 10),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(13),
                          child: Image.network(
                            api.getDiaryPhotoUrl(p.driveFileId, token: widget.gdriveToken),
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.image_outlined)),
                          ),
                        ),
                      ),
                      Positioned(
                        top: 4,
                        right: 14,
                        child: InkWell(
                          onTap: () => setState(() => _photos.removeAt(i)),
                          child: Container(
                            padding: const EdgeInsets.all(4),
                            decoration: const BoxDecoration(
                              color: Colors.black54,
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(Icons.close_rounded, size: 14, color: Colors.white),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
            const SizedBox(height: 14),
          ],

          // Notion-style Title
          TextField(
            controller: _titleCtrl,
            style: const TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimary,
            ),
            decoration: const InputDecoration(
              hintText: 'Untitled memory...',
              hintStyle: TextStyle(color: AppColors.textMuted),
              border: InputBorder.none,
              contentPadding: EdgeInsets.zero,
            ),
          ),
          const Divider(color: AppColors.border),
          const SizedBox(height: 8),

          // Free-form Notion-style writing block
          TextField(
            controller: _contentCtrl,
            maxLines: null,
            minLines: 8,
            keyboardType: TextInputType.multiline,
            style: const TextStyle(
              fontSize: 15.5,
              color: AppColors.textPrimary,
              height: 1.65,
            ),
            decoration: const InputDecoration(
              hintText: 'Write whatever is on your mind...',
              hintStyle: TextStyle(color: AppColors.textMuted),
              border: InputBorder.none,
              contentPadding: EdgeInsets.zero,
            ),
          ),
          const SizedBox(height: 20),

          // Tags input
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _tagCtrl,
                  onSubmitted: (_) => _addTag(),
                  decoration: InputDecoration(
                    hintText: 'Add a tag (e.g. travel, family)',
                    hintStyle: const TextStyle(fontSize: 13, color: AppColors.textMuted),
                    isDense: true,
                    filled: true,
                    fillColor: AppColors.surfaceVariant,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: AppColors.border),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: AppColors.border),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filledTonal(
                onPressed: _addTag,
                icon: const Icon(Icons.add_rounded),
              ),
            ],
          ),
          if (_tags.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: _tags
                  .map(
                    (t) => Chip(
                      label: Text('#$t', style: const TextStyle(fontSize: 12)),
                      deleteIcon: const Icon(Icons.close_rounded, size: 15),
                      onDeleted: () => setState(() => _tags.remove(t)),
                      backgroundColor: AppColors.surfaceVariant,
                      side: const BorderSide(color: AppColors.border),
                    ),
                  )
                  .toList(),
            ),
          ],
          const SizedBox(height: 22),
          const Text(
            'Share for 24 hours (Optional • Max 10)',
            style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
          ),
          const SizedBox(height: 4),
          const Text(
            'Add a family member\'s User ID manually. Once added, you can tap to repeat next time.',
            style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _shareIdCtrl,
                  onSubmitted: (_) => _addShareContact(),
                  decoration: InputDecoration(
                    hintText: 'Enter family member User ID',
                    hintStyle: const TextStyle(fontSize: 13, color: AppColors.textMuted),
                    isDense: true,
                    filled: true,
                    fillColor: AppColors.surfaceVariant,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: AppColors.border),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: AppColors.border),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filledTonal(
                onPressed: _isAddingContact ? null : _addShareContact,
                icon: _isAddingContact
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.person_add_alt_1_rounded),
              ),
            ],
          ),
          if (_contacts.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: _contacts.map((c) {
                final selected = _selectedShareIds.contains(c.userId);
                return FilterChip(
                  label: Text('${c.name} (${c.userId})', style: const TextStyle(fontSize: 12)),
                  selected: selected,
                  selectedColor: AppColors.primaryContainer,
                  onSelected: (val) {
                    setState(() {
                      if (val) {
                        if (!_selectedShareIds.contains(c.userId) && _selectedShareIds.length < 10) {
                          _selectedShareIds.add(c.userId);
                        }
                      } else {
                        _selectedShareIds.remove(c.userId);
                      }
                    });
                  },
                );
              }).toList(),
            ),
          ],
        ],
      ),
    );
  }
}
