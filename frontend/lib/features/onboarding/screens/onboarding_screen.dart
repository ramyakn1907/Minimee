import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/config/api_config.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/mindful_animations.dart';
import '../../../core/widgets/mindful_illustrations.dart';
import '../../../shared/services/finance_api_service.dart';
import '../../minimee/screens/minimee_shell.dart';

class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  final TextEditingController _userIdController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _nameController = TextEditingController();
  bool _isCreateAccount = true;
  bool _obscurePassword = true;
  bool _isLoading = false;
  String? _errorMessage;

  @override
  void dispose() {
    _userIdController.dispose();
    _passwordController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _handleAuthSubmit() async {
    final userId = _userIdController.text.trim();
    final password = _passwordController.text;
    final name = _nameController.text.trim();

    if (userId.length < 3) {
      setState(() => _errorMessage = 'Please enter a User ID (at least 3 characters).');
      return;
    }
    if (password.length < 4) {
      setState(() => _errorMessage = 'Please enter a Password (at least 4 characters).');
      return;
    }
    if (_isCreateAccount && name.isEmpty) {
      setState(() => _errorMessage = 'Please enter your name to get started!');
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final api = ref.read(financeApiServiceProvider);
      if (_isCreateAccount) {
        await api.registerAccount(userId: userId, password: password, name: name);
      } else {
        await api.loginAccount(userId: userId, password: password);
      }
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const MinimeeShell()),
      );
    } catch (e) {
      final raw = e.toString().replaceAll('Exception: ', '');
      if (!_isCreateAccount && raw.toLowerCase().contains('already logged in on another device')) {
        if (!mounted) return;
        setState(() => _isLoading = false);
        await _showTakeoverDialog(userId: userId, password: password);
        return;
      }
      setState(() {
        _errorMessage = raw.contains('SocketException') ||
                raw.contains('ClientException') ||
                raw.contains('TimeoutException')
            ? 'Unable to reach the server (${ApiConfig.baseUrl}). Please check your internet connection and ensure the backend is running.'
            : raw;
        _isLoading = false;
      });
    }
  }

  Future<void> _showTakeoverDialog({
    required String userId,
    required String password,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Account Active Elsewhere'),
        content: const Text(
          'This account is currently logged in on another device or a previous installation.\n\n'
          'Do you want to log out that session and sign in on this device?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Switch to This Device'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });
    try {
      await ref.read(financeApiServiceProvider).loginAccount(
            userId: userId,
            password: password,
            forceLogin: true,
          );
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const MinimeeShell()),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = e.toString().replaceAll('Exception: ', '');
        _isLoading = false;
      });
    }
  }

  void _showForgotCredentialsDialog() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Forgot User ID or Password?'),
        content: const Text(
          'If you have backed up your data to Google Drive, your User ID and Password are saved inside your backup file:\n\n'
          '1. Open Google Drive\n'
          '2. Go to the "MoneyAssistant" folder\n'
          '3. Open "minimee_backup.json" and check the "account_credentials" section.\n\n'
          'You can also restore your data from Google Drive below.',
        ),
        actions: [
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Got it'),
          ),
        ],
      ),
    );
  }

  Future<void> _handleRestoreFromDrive() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final authUrl = await ref
          .read(financeApiServiceProvider)
          .getGoogleAuthUrl(purpose: 'drive_restore');
      final uri = Uri.parse(authUrl);
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication, webOnlyWindowName: '_self');
      } else {
        throw Exception('Could not open Google Drive sign-in.');
      }
    } catch (e) {
      setState(() {
        _errorMessage = 'Could not connect to backend for Google Drive restore: ${e.toString().replaceAll('Exception: ', '')}';
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: AnimatedCloudBackdrop(
        skyHeight: 300,
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 20.0),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    // Editorial brand wordmark matching MIND&ME reference
                    FadeSlideIn(
                      delay: const Duration(milliseconds: 60),
                      child: Text(
                        'MINIMEE',
                        style: AppTheme.displaySerif(
                          fontSize: 22,
                          fontWeight: FontWeight.w500,
                          letterSpacing: 3.2,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    FadeSlideIn(
                      delay: const Duration(milliseconds: 120),
                      child: const Text(
                        'Create Space\nfor Stillness',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 32,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF5A524E),
                          letterSpacing: -0.6,
                          height: 1.08,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    FadeSlideIn(
                      delay: const Duration(milliseconds: 180),
                      child: const FloatingBob(
                        amplitude: 5,
                        child: StillnessHeroIllustration(size: 148),
                      ),
                    ),
                    const SizedBox(height: 8),
                    FadeSlideIn(
                      delay: const Duration(milliseconds: 220),
                      child: const Text(
                        'Your calm personal space for daily To-Dos, Money Tracking & Memories — privately stored on your device.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 13,
                          color: AppColors.textSecondary,
                          height: 1.45,
                        ),
                      ),
                    ),
                    const SizedBox(height: 22),

                    // Elevated Serene Auth Card
                    FadeSlideIn(
                      delay: const Duration(milliseconds: 280),
                      child: Container(
                        padding: const EdgeInsets.all(22),
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          borderRadius: BorderRadius.circular(28),
                          border: Border.all(color: AppColors.border),
                          boxShadow: [
                            BoxShadow(
                              color: AppColors.primary.withValues(alpha: 0.08),
                              blurRadius: 24,
                              offset: const Offset(0, 10),
                            ),
                          ],
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Segmented Pill Switcher
                            Container(
                              padding: const EdgeInsets.all(4),
                              decoration: BoxDecoration(
                                color: AppColors.surfaceVariant,
                                borderRadius: BorderRadius.circular(24),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: _AuthModePill(
                                      label: 'Create Account',
                                      selected: _isCreateAccount,
                                      onTap: () => setState(() {
                                        _isCreateAccount = true;
                                        _errorMessage = null;
                                      }),
                                    ),
                                  ),
                                  Expanded(
                                    child: _AuthModePill(
                                      label: 'Sign In',
                                      selected: !_isCreateAccount,
                                      onTap: () => setState(() {
                                        _isCreateAccount = false;
                                        _errorMessage = null;
                                      }),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 16),
                            Text(
                              _isCreateAccount ? 'Begin your calm routine' : 'Welcome back',
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: AppColors.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 4),
                            const Text(
                              'Internet is required to sign in (one active device at a time). Once signed in, all features work offline too.',
                              style: TextStyle(fontSize: 11.5, color: AppColors.textSecondary, height: 1.35),
                            ),
                            const SizedBox(height: 14),
                            if (_isCreateAccount) ...[
                              TextField(
                                controller: _nameController,
                                textCapitalization: TextCapitalization.words,
                                decoration: const InputDecoration(
                                  hintText: 'Your Name (e.g. Amelia)',
                                  prefixIcon: Icon(Icons.spa_outlined, color: AppColors.primary),
                                ),
                              ),
                              const SizedBox(height: 12),
                            ],
                            TextField(
                              controller: _userIdController,
                              autocorrect: false,
                              decoration: const InputDecoration(
                                hintText: 'User ID (e.g. amelia123)',
                                prefixIcon: Icon(Icons.person_outline_rounded, color: AppColors.primary),
                              ),
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              controller: _passwordController,
                              obscureText: _obscurePassword,
                              onSubmitted: (_) => _handleAuthSubmit(),
                              decoration: InputDecoration(
                                hintText: 'Password',
                                prefixIcon: const Icon(Icons.lock_outline_rounded, color: AppColors.primary),
                                suffixIcon: IconButton(
                                  icon: Icon(
                                    _obscurePassword ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                                    size: 20,
                                    color: AppColors.textSecondary,
                                  ),
                                  onPressed: () => setState(() => _obscurePassword = !_obscurePassword),
                                ),
                              ),
                            ),
                            Align(
                              alignment: Alignment.centerRight,
                              child: TextButton(
                                onPressed: _showForgotCredentialsDialog,
                                child: const Text(
                                  'Forgot User ID / Password?',
                                  style: TextStyle(fontSize: 12, color: AppColors.primaryDark),
                                ),
                              ),
                            ),
                            if (_errorMessage != null) ...[
                              const SizedBox(height: 4),
                              Container(
                                padding: const EdgeInsets.all(11),
                                decoration: BoxDecoration(
                                  color: AppColors.expenseBackground,
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: Row(
                                  children: [
                                    const Icon(Icons.error_outline, color: AppColors.expense, size: 18),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        _errorMessage!,
                                        style: const TextStyle(color: AppColors.expense, fontSize: 12),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                            const SizedBox(height: 14),
                            BouncyTapCard(
                              onTap: _isLoading ? null : _handleAuthSubmit,
                              child: Container(
                                width: double.infinity,
                                height: 52,
                                decoration: BoxDecoration(
                                  color: _isLoading
                                      ? AppColors.primary.withValues(alpha: 0.6)
                                      : AppColors.primary,
                                  borderRadius: BorderRadius.circular(28),
                                  boxShadow: [
                                    BoxShadow(
                                      color: AppColors.primary.withValues(alpha: 0.28),
                                      blurRadius: 14,
                                      offset: const Offset(0, 6),
                                    ),
                                  ],
                                ),
                                child: Center(
                                  child: _isLoading
                                      ? const SizedBox(
                                          width: 20,
                                          height: 20,
                                          child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                                        )
                                      : Text(
                                          _isCreateAccount ? 'Start my Journey' : 'Sign In',
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontWeight: FontWeight.w700,
                                            fontSize: 15.5,
                                          ),
                                        ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),

                    const SizedBox(height: 18),

                    // Reinstall / Restore from Google Drive Option
                    FadeSlideIn(
                      delay: const Duration(milliseconds: 340),
                      child: Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: AppColors.surfaceVariant.withValues(alpha: 0.7),
                          borderRadius: BorderRadius.circular(22),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: Column(
                          children: [
                            const Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(Icons.cloud_download_outlined, size: 18, color: AppColors.googleDriveGreen),
                                SizedBox(width: 8),
                                Text(
                                  'Reinstalling Minimee?',
                                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: AppColors.textPrimary),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            const Text(
                              'Restore your saved Money Tracker, To-Dos & Settings directly from your Google Drive backup.',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 12, color: AppColors.textSecondary, height: 1.4),
                            ),
                            const SizedBox(height: 12),
                            SizedBox(
                              width: double.infinity,
                              child: OutlinedButton.icon(
                                onPressed: _isLoading ? null : _handleRestoreFromDrive,
                                icon: const Icon(Icons.add_to_drive_rounded, color: AppColors.googleDriveGreen, size: 18),
                                label: const Text('Restore Backup from Google Drive'),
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
          ),
        ),
      ),
    );
  }
}

class _AuthModePill extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _AuthModePill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: selected ? AppColors.surface : Colors.transparent,
          borderRadius: BorderRadius.circular(20),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.05),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ]
              : null,
        ),
        child: Center(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
              color: selected ? AppColors.textPrimary : AppColors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}
