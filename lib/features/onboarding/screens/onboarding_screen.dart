import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/app_colors.dart';
import '../../../shared/services/finance_api_service.dart';
import '../../money_handling/money_handling_module.dart';

class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  bool _isLoading = false;
  String? _errorMessage;

  Future<void> _handleConnect({bool isDev = false}) async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final api = ref.read(financeApiServiceProvider);
      if (isDev) {
        await api.devLogin('alex.chen@gmail.com', 'Alex Chen');
      } else {
        // In real Android build, launches Google OAuth URL in custom tab or browser
        final authUrl = await api.getGoogleAuthUrl();
        // For convenience in live preview, log into user workspace
        await api.devLogin('user@example.com', 'Fintech User');
      }

      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const MoneyHandlingModule()),
      );
    } catch (e) {
      setState(() {
        _errorMessage = e.toString().replaceAll('Exception: ', '');
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 20.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 20),
              // App Logo / Icon
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: AppColors.primary,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: const Icon(Icons.account_balance_wallet_rounded, color: Colors.white, size: 28),
              ),
              const SizedBox(height: 28),

              const Text(
                'Personal Finance &\nMoney Management',
                style: TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                  height: 1.2,
                  letterSpacing: -0.5,
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'A privacy-first personal finance assistant. Your transaction records live entirely in your own Google Drive database.',
                style: TextStyle(fontSize: 15, color: AppColors.textSecondary, height: 1.5),
              ),

              const SizedBox(height: 32),

              // Feature Highlights
              _buildFeatureItem(
                icon: Icons.cloud_done_rounded,
                iconColor: AppColors.googleDriveGreen,
                title: 'User-Owned Database',
                description: 'JSON files in your dedicated Google Drive. No shared multi-tenant transaction database.',
              ),
              const SizedBox(height: 16),
              _buildFeatureItem(
                icon: Icons.mark_email_read_rounded,
                iconColor: AppColors.googleBlue,
                title: 'Gmail Transaction Sync',
                description: 'Strict sender allowlist. Only processes emails from your selected banks and providers.',
              ),
              const SizedBox(height: 16),
              _buildFeatureItem(
                icon: Icons.psychology_rounded,
                iconColor: AppColors.accent,
                title: 'BYOK Groq AI & Clarification',
                description: 'Bring your own Groq API key for smart classification, or use offline regex parsing.',
              ),

              const Spacer(),

              if (_errorMessage != null) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.expenseBackground,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.expense.withOpacity(0.3)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.error_outline, color: AppColors.expense, size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(_errorMessage!, style: const TextStyle(fontSize: 12, color: AppColors.expense)),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
              ],

              // Connect Google Account Button
              SizedBox(
                width: double.infinity,
                height: 52,
                child: ElevatedButton.icon(
                  onPressed: _isLoading ? null : () => _handleConnect(isDev: false),
                  icon: _isLoading
                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                      : Image.network(
                          'https://upload.wikimedia.org/wikipedia/commons/5/53/Google_%22G%22_Logo.svg',
                          width: 20,
                          height: 20,
                          errorBuilder: (_, __, ___) => const Icon(Icons.login, color: Colors.white, size: 20),
                        ),
                  label: Text(_isLoading ? 'Connecting...' : 'Connect Google Drive & Get Started'),
                ),
              ),
              const SizedBox(height: 12),

              // Dev / Quick Connect Button
              SizedBox(
                width: double.infinity,
                height: 48,
                child: OutlinedButton(
                  onPressed: _isLoading ? null : () => _handleConnect(isDev: true),
                  child: const Text('Try Demo Mode (Instant Setup)'),
                ),
              ),
              const SizedBox(height: 12),

              const Center(
                child: Text(
                  'Scope: drive.file (Access only to files created by MoneyAssistant)',
                  style: TextStyle(fontSize: 11, color: AppColors.textMuted),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFeatureItem({
    required IconData icon,
    required Color iconColor,
    required String title,
    required String description,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: iconColor.withOpacity(0.12),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(icon, color: iconColor, size: 20),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.textPrimary)),
              const SizedBox(height: 3),
              Text(description, style: const TextStyle(fontSize: 13, color: AppColors.textSecondary, height: 1.35)),
            ],
          ),
        ),
      ],
    );
  }
}
