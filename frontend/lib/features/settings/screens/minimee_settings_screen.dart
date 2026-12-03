import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/app_colors.dart';
import '../../../shared/services/finance_api_service.dart';
import '../../google_drive/screens/drive_workspace_screen.dart';
import '../../gmail_integration/screens/gmail_allowlist_screen.dart';
import '../../sms_integration/screens/sms_sync_screen.dart';
import '../../money_handling/logs/screens/ingestion_logs_screen.dart';
import '../../money_handling/settings/screens/ai_config_screen.dart';
import '../../onboarding/screens/onboarding_screen.dart';

class MinimeeSettingsScreen extends ConsumerStatefulWidget {
  final VoidCallback? onProfileUpdated;

  const MinimeeSettingsScreen({super.key, this.onProfileUpdated});

  @override
  ConsumerState<MinimeeSettingsScreen> createState() => _MinimeeSettingsScreenState();
}

class _MinimeeSettingsScreenState extends ConsumerState<MinimeeSettingsScreen> {
  String _userName = '';
  String _userId = '';
  int _mailAccountCount = 0;
  bool _driveConnected = false;
  bool _isLoggingOut = false;
  String _groqPreview = 'Not configured (Offline regex active)';

  @override
  void initState() {
    super.initState();
    _loadSummary();
  }

  Future<void> _loadSummary() async {
    final api = ref.read(financeApiServiceProvider);
    final profile = await api.getUserProfile();
    final storedUserId = await api.getLoggedInUserId();
    final accs = await api.getMailAccounts();
    final drive = await api.getDriveStatus();
    final ai = await api.getAiStatus();
    if (!mounted) return;
    setState(() {
      _userName = (profile['name'] ?? '').toString();
      _userId = (storedUserId ?? profile['user_id'] ?? '').toString();
      _mailAccountCount = accs.length;
      _driveConnected = drive['connected'] == true;
      _groqPreview = ai['is_configured'] == true
          ? 'Active (${ai['key_preview']})'
          : 'Not configured (Tap to add/change)';
    });
  }

  Future<void> _handleLogout() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Log Out of Minimee?'),
        content: Text(
          'Logging out (${_userId.isNotEmpty ? _userId : "your account"}) requires an internet connection so your account can be unlocked for signing in on another device.\n\n'
          'Your local data on this device will stay safe until you clear it.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.expense),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Log Out'),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    setState(() => _isLoggingOut = true);
    try {
      await ref.read(financeApiServiceProvider).logoutAccount();
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const OnboardingScreen()),
        (route) => false,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoggingOut = false);
      final raw = e.toString().replaceAll('Exception: ', '');
      final msg = raw.contains('SocketException') ||
              raw.contains('ClientException') ||
              raw.contains('TimeoutException')
          ? 'Internet connection is required to log out and unlock your account.'
          : raw;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(msg), backgroundColor: AppColors.expense),
      );
    }
  }

  Future<void> _editNameDialog() async {
    final controller = TextEditingController(text: _userName);
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Edit Your Name'),
        content: TextField(
          controller: controller,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Your Name'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              if (controller.text.trim().isNotEmpty) {
                await ref.read(financeApiServiceProvider).setUserName(controller.text.trim());
                if (ctx.mounted) Navigator.pop(ctx, true);
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (saved == true) {
      await _loadSummary();
      widget.onProfileUpdated?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF4EEFF),
      body: Container(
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
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: [
            // Pastel Hero Banner
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFFFAF7FF), Color(0xFFEDE6FF)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: const Color(0xFFE9D5FF)),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF7C3AED).withOpacity(0.07),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Row(
                children: [
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Settings & Backup',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF4C1D95),
                          ),
                        ),
                        SizedBox(height: 5),
                        Text(
                          'Manage your account, data, and app preferences',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                            height: 1.3,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.88),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: const Color(0xFFE9D5FF)),
                    ),
                    child: const Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.cloud_upload_rounded, size: 22, color: Color(0xFF8B5CF6)),
                        SizedBox(height: 4),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.dns_rounded, size: 16, color: Color(0xFF6D28D9)),
                            SizedBox(width: 4),
                            Icon(Icons.verified_user_rounded, size: 16, color: Color(0xFF10B981)),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 18),
            _buildSectionHeader('Personal Profile', icon: Icons.person_outline_rounded),
            _buildGroupedCard([
              _buildTile(
                icon: Icons.person_outline_rounded,
                iconColor: AppColors.primary,
                title: _userName.isEmpty ? 'Set Your Name' : 'Hi, $_userName',
                subtitle: _userId.isEmpty
                    ? 'Tap to change how Minimee greets you'
                    : 'User ID: $_userId • Tap to change your name',
                onTap: _editNameDialog,
                embedded: true,
              ),
              const Divider(height: 1, indent: 64, color: Color(0xFFF3EEFF)),
              _buildTile(
                icon: Icons.logout_rounded,
                iconColor: AppColors.expense,
                title: _isLoggingOut ? 'Logging out...' : 'Log Out',
                subtitle: 'Requires internet • Unlocks your account for other devices',
                onTap: _isLoggingOut ? () {} : _handleLogout,
                embedded: true,
              ),
            ]),

            const SizedBox(height: 18),
            _buildSectionHeader('Backup & Restore', icon: Icons.cloud_outlined),
            _buildGroupedCard([
              _buildTile(
                icon: Icons.add_to_drive_rounded,
                iconColor: AppColors.googleDriveGreen,
                title: 'Google Drive Backup',
                subtitle: _driveConnected
                    ? 'Connected • Backup & Restore local storage anytime'
                    : 'Local DB active • Connect Google Drive to backup/restore',
                trailingBadge: _driveConnected ? '✓ Connected' : null,
                onTap: () async {
                  await Navigator.push(context, MaterialPageRoute(builder: (_) => const DriveWorkspaceScreen()));
                  _loadSummary();
                },
                embedded: true,
              ),
            ]),

            const SizedBox(height: 18),
            _buildSectionHeader('Money Tracking — Mail & AI', icon: Icons.mail_outline_rounded),
            _buildGroupedCard([
              _buildTile(
                icon: Icons.mark_email_read_rounded,
                iconColor: AppColors.googleBlue,
                title: 'Gmail Accounts & Sender Mail IDs',
                subtitle: '$_mailAccountCount/5 Gmail accounts • Add, change or delete accounts & up to 10 mail IDs each',
                onTap: () async {
                  await Navigator.push(context, MaterialPageRoute(builder: (_) => const GmailAllowlistScreen()));
                  _loadSummary();
                },
                embedded: true,
              ),
              const Divider(height: 1, indent: 64, color: Color(0xFFF3EEFF)),
              _buildTile(
                icon: Icons.sms_rounded,
                iconColor: AppColors.primary,
                title: 'SMS Tracking & "-S" Bank Mapping',
                subtitle: 'Switch Email/SMS/Both, scan "-S" SMS & confirm first-time banks',
                onTap: () async {
                  await Navigator.push(context, MaterialPageRoute(builder: (_) => const SmsSyncScreen()));
                  _loadSummary();
                },
                embedded: true,
              ),
              const Divider(height: 1, indent: 64, color: Color(0xFFF3EEFF)),
              _buildTile(
                icon: Icons.history_rounded,
                iconColor: AppColors.income,
                title: 'Read Emails/SMS & LLM Audit Log',
                subtitle: 'Inspect up to 500 recent messages read & exact LLM payloads',
                onTap: () async {
                  await Navigator.push(context, MaterialPageRoute(builder: (_) => const IngestionLogsScreen()));
                  _loadSummary();
                },
                embedded: true,
              ),
              const Divider(height: 1, indent: 64, color: Color(0xFFF3EEFF)),
              _buildTile(
                icon: Icons.category_outlined,
                iconColor: AppColors.primary,
                title: 'Manage Categories',
                subtitle: 'Add, rename or delete expense/income categories',
                onTap: _showCategoriesManager,
                embedded: true,
              ),
              const Divider(height: 1, indent: 64, color: Color(0xFFF3EEFF)),
              _buildTile(
                icon: Icons.vpn_key_rounded,
                iconColor: AppColors.accent,
                title: 'Groq API Key (BYOK)',
                subtitle: _groqPreview,
                onTap: () async {
                  await Navigator.push(context, MaterialPageRoute(builder: (_) => const AiConfigScreen()));
                  _loadSummary();
                },
                embedded: true,
              ),
            ]),
            const SizedBox(height: 14),
            Container(
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: const Color(0xFFFECDD3)),
              ),
              child: ListTile(
              leading: Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppColors.expenseBackground,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.delete_sweep_rounded, color: AppColors.expense),
              ),
              title: const Text(
                'Clear Money Data Only',
                style: TextStyle(fontWeight: FontWeight.w600, color: AppColors.expense),
              ),
              subtitle: const Text(
                'Remove transactions, banks, categories, budgets & logs (keeps To-Dos & others)',
                style: TextStyle(fontSize: 12),
              ),
              onTap: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('Clear Money Data?'),
                    content: const Text(
                      'This removes all Money Tracker data (transactions, bank accounts, categories, budgets, recurring, SMS/email mappings & audit logs) from this device.\n\nYour To-Dos, profile, Groq key, and Google Drive settings will be kept.',
                    ),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(backgroundColor: AppColors.expense),
                        onPressed: () => Navigator.pop(ctx, true),
                        child: const Text('Clear Money Data'),
                      ),
                    ],
                  ),
                );
                if (ok == true) {
                  await ref.read(financeApiServiceProvider).clearMoneyData();
                  await _loadSummary();
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('All Money Tracker data cleared. To-Dos and profile kept.')),
                  );
                }
              },
            ),
          ),

          const SizedBox(height: 24),
          _buildSectionHeader('Reset & Fresh Start'),
          Container(
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.border),
            ),
            child: ListTile(
              leading: Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppColors.expenseBackground,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.restart_alt_rounded, color: AppColors.expense),
              ),
              title: const Text('Reset All Local Data', style: TextStyle(fontWeight: FontWeight.w600, color: AppColors.expense)),
              subtitle: const Text('Clear local device storage and return to Welcome screen', style: TextStyle(fontSize: 12)),
              onTap: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('Reset Local App Data?'),
                    content: const Text(
                      'This clears your local To-Dos, Money Tracker, and settings on this device. Make sure you backed up to Google Drive first if you want to restore later.',
                    ),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(backgroundColor: AppColors.expense),
                        onPressed: () => Navigator.pop(ctx, true),
                        child: const Text('Reset'),
                      ),
                    ],
                  ),
                );
                if (ok == true) {
                  await ref.read(financeApiServiceProvider).resetWorkspace();
                  if (!context.mounted) return;
                  Navigator.of(context).pushAndRemoveUntil(
                    MaterialPageRoute(builder: (_) => const OnboardingScreen()),
                    (route) => false,
                  );
                }
              },
            ),
          ),
        ],
        ),
      ),
    );
  }

  Future<void> _showCategoriesManager() async {
    final api = ref.read(financeApiServiceProvider);
    var cats = await api.getCategories();
    if (!mounted) return;
    final addCtrl = TextEditingController();

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
            left: 20,
            right: 20,
            top: 20,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Manage Categories', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                  IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(ctx)),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: addCtrl,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(
                        labelText: 'New Category',
                        hintText: 'e.g. Medical, Weekly Limit',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    onPressed: () async {
                      final name = addCtrl.text.trim();
                      if (name.isEmpty) return;
                      final updated = await api.addCategory(name);
                      addCtrl.clear();
                      setSheetState(() => cats = updated);
                    },
                    child: const Text('Add'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (cats.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Text('No categories yet.', style: TextStyle(color: AppColors.textSecondary)),
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 280),
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: cats.length,
                    itemBuilder: (_, i) {
                      final cat = cats[i];
                      return ListTile(
                        dense: true,
                        title: Text(cat, style: const TextStyle(fontWeight: FontWeight.w600)),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline_rounded, color: AppColors.expense),
                          onPressed: () async {
                            final updated = await api.deleteCategory(cat);
                            setSheetState(() => cats = updated);
                          },
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSectionHeader(String title, {IconData? icon}) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Row(
        children: [
          if (icon != null) ...[
            Icon(icon, size: 17, color: const Color(0xFF6D28D9)),
            const SizedBox(width: 6),
          ],
          Text(
            title,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: Color(0xFF312E81),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildGroupedCard(List<Widget> children) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFEDE9FE)),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF7C3AED).withOpacity(0.05),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(children: children),
    );
  }

  Widget _buildTile({
    required IconData icon,
    required Color iconColor,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
    String? trailingBadge,
    bool embedded = false,
  }) {
    final tile = ListTile(
      onTap: onTap,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      leading: Container(
        padding: const EdgeInsets.all(9),
        decoration: BoxDecoration(
          color: iconColor.withOpacity(0.12),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Icon(icon, color: iconColor, size: 22),
      ),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5)),
      subtitle: Text(subtitle, style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
      trailing: trailingBadge != null
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(
                    color: const Color(0xFFDCFCE7),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    trailingBadge,
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF15803D),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                const Icon(Icons.chevron_right_rounded, color: AppColors.textMuted),
              ],
            )
          : const Icon(Icons.chevron_right_rounded, color: AppColors.textMuted),
    );

    if (embedded) return tile;
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: tile,
    );
  }
}
