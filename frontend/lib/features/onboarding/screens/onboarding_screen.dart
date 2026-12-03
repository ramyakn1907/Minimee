import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/config/api_config.dart';
import '../../../core/theme/app_colors.dart';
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
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 24.0),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  // Cute Minimee Avatar Badge
                  Container(
                    width: 88,
                    height: 88,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFF6C5CE7), Color(0xFFA78BFA)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(28),
                      boxShadow: [
                        BoxShadow(
                          color: AppColors.primary.withOpacity(0.25),
                          blurRadius: 20,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: const Stack(
                      alignment: Alignment.center,
                      children: [
                        Icon(Icons.auto_awesome_rounded, color: Colors.white, size: 42),
                      ],
                    ),
                  ),
                  const SizedBox(height: 22),

                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    decoration: BoxDecoration(
                      color: AppColors.primaryContainer,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: const Text(
                      '✨ Personal Companion',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primary,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),

                  const Text(
                    'Hi! I\'m Minimee',
                    style: TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.w800,
                      color: AppColors.textPrimary,
                      letterSpacing: -0.5,
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Your cozy space for daily To-Dos and Money Tracking — stored privately on your own device.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 14, color: AppColors.textSecondary, height: 1.5),
                  ),
                  const SizedBox(height: 28),

                  // Login / Create Account Card
                  Container(
                    padding: const EdgeInsets.all(22),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(22),
                      border: Border.all(color: AppColors.border),
                      boxShadow: [
                        BoxShadow(
                          color: AppColors.primary.withOpacity(0.05),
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
                            Expanded(
                              child: ChoiceChip(
                                label: const Center(child: Text('Create Account')),
                                selected: _isCreateAccount,
                                onSelected: (_) => setState(() {
                                  _isCreateAccount = true;
                                  _errorMessage = null;
                                }),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: ChoiceChip(
                                label: const Center(child: Text('Sign In')),
                                selected: !_isCreateAccount,
                                onSelected: (_) => setState(() {
                                  _isCreateAccount = false;
                                  _errorMessage = null;
                                }),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        Text(
                          _isCreateAccount ? 'Create your Minimee account' : 'Sign in to your account',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'Internet is required to sign in (one active device at a time). Once signed in, all features work offline too.',
                          style: TextStyle(fontSize: 12, color: AppColors.textSecondary, height: 1.35),
                        ),
                        const SizedBox(height: 14),
                        if (_isCreateAccount) ...[
                          TextField(
                            controller: _nameController,
                            textCapitalization: TextCapitalization.words,
                            decoration: const InputDecoration(
                              hintText: 'Your Name (e.g. Harini)',
                              prefixIcon: Icon(Icons.face_retouching_natural_rounded, color: AppColors.primary),
                            ),
                          ),
                          const SizedBox(height: 12),
                        ],
                        TextField(
                          controller: _userIdController,
                          autocorrect: false,
                          decoration: const InputDecoration(
                            hintText: 'User ID (e.g. harini123)',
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
                              style: TextStyle(fontSize: 12),
                            ),
                          ),
                        ),
                        if (_errorMessage != null) ...[
                          const SizedBox(height: 6),
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: AppColors.expenseBackground,
                              borderRadius: BorderRadius.circular(10),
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
                        SizedBox(
                          width: double.infinity,
                          height: 50,
                          child: ElevatedButton.icon(
                            onPressed: _isLoading ? null : _handleAuthSubmit,
                            icon: _isLoading
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                                  )
                                : const Icon(Icons.arrow_forward_rounded),
                            label: Text(
                              _isLoading
                                  ? 'Connecting...'
                                  : (_isCreateAccount ? 'Create Account & Start' : 'Sign In'),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 22),

                  // Reinstall / Restore from Google Drive Option
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceVariant,
                      borderRadius: BorderRadius.circular(18),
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
                          'Restore your saved Money Tracker, To-Dos & Settings directly from your Google Drive backup to local storage.',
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
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
