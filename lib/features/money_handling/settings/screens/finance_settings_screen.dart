import 'package:flutter/material.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../google_drive/screens/drive_workspace_screen.dart';
import '../../../gmail_integration/screens/gmail_allowlist_screen.dart';
import 'ai_config_screen.dart';

class FinanceSettingsScreen extends StatelessWidget {
  const FinanceSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Finance Settings')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Section: Data & Storage
          _buildSectionHeader('Storage & Privacy'),
          _buildSettingsTile(
            context,
            icon: Icons.cloud_done_rounded,
            iconColor: AppColors.googleDriveGreen,
            title: 'Google Drive Workspace',
            subtitle: 'MoneyAssistant/ folder • JSON database files',
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const DriveWorkspaceScreen())),
          ),
          const SizedBox(height: 10),
          _buildSettingsTile(
            context,
            icon: Icons.mark_email_read_rounded,
            iconColor: AppColors.googleBlue,
            title: 'Gmail Sender Allowlist',
            subtitle: 'Selected bank addresses only • Strict privacy filter',
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const GmailAllowlistScreen())),
          ),

          const SizedBox(height: 24),

          // Section: Intelligence
          _buildSectionHeader('AI & Intelligence'),
          _buildSettingsTile(
            context,
            icon: Icons.vpn_key_rounded,
            iconColor: AppColors.accent,
            title: 'AI Configuration (BYOK)',
            subtitle: 'Bring Your Own Key for Groq • Llama 3.3',
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const AiConfigScreen())),
          ),

          const SizedBox(height: 24),

          // Section: Privacy Guarantees
          _buildSectionHeader('Privacy Guarantees'),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppColors.border),
            ),
            child: const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '100% User-Owned Data',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: AppColors.textPrimary),
                ),
                SizedBox(height: 6),
                Text(
                  '• All transactions and budgets reside inside your own Google Drive.\n'
                  '• The backend does not maintain a shared transaction database.\n'
                  '• Gmail access is constrained strictly to your explicitly allowed senders.\n'
                  '• Groq API keys are stored encrypted with AES-128 Fernet cipher.',
                  style: TextStyle(fontSize: 12, color: AppColors.textSecondary, height: 1.5),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        title.toUpperCase(),
        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.textMuted, letterSpacing: 0.8),
      ),
    );
  }

  Widget _buildSettingsTile(
    BuildContext context, {
    required IconData icon,
    required Color iconColor,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border),
      ),
      child: ListTile(
        onTap: onTap,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        leading: Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: iconColor.withOpacity(0.12),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, color: iconColor, size: 20),
        ),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
        subtitle: Text(subtitle, style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
        trailing: const Icon(Icons.chevron_right_rounded, color: AppColors.textMuted),
      ),
    );
  }
}
