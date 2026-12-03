import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/theme/app_theme.dart';
import 'core/network/api_client.dart';
import 'shared/services/finance_api_service.dart';
import 'features/onboarding/screens/onboarding_screen.dart';
import 'features/minimee/screens/minimee_shell.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ProviderScope(child: MinimeeApp()));
}

class MinimeeApp extends ConsumerStatefulWidget {
  const MinimeeApp({super.key});

  @override
  ConsumerState<MinimeeApp> createState() => _MinimeeAppState();
}

class _MinimeeAppState extends ConsumerState<MinimeeApp> {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  final GlobalKey<ScaffoldMessengerState> _messengerKey = GlobalKey<ScaffoldMessengerState>();
  bool _isLoading = true;
  bool _isOnboarded = false;
  bool _handlingSessionInvalidation = false;
  int _initialMenuIndex = 0;
  String? _openSubScreen;
  String? _startupBanner;

  @override
  void initState() {
    super.initState();
    ApiClient.onSessionInvalidated = _handleSessionInvalidated;
    _initializeMinimee();
  }

  Future<void> _handleSessionInvalidated() async {
    if (_handlingSessionInvalidation) return;
    _handlingSessionInvalidation = true;
    try {
      await ref.read(financeApiServiceProvider).clearLocalAccountState();
      if (!mounted) return;
      setState(() {
        _isOnboarded = false;
      });
      _navigatorKey.currentState?.pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const OnboardingScreen()),
        (route) => false,
      );
      _messengerKey.currentState?.showSnackBar(
        const SnackBar(
          content: Text('Signed out because your account was logged in on another device.'),
        ),
      );
    } finally {
      _handlingSessionInvalidation = false;
    }
  }

  Future<void> _initializeMinimee() async {
    final api = ref.read(financeApiServiceProvider);

    // Inspect OAuth return query parameters if coming back from Google login
    try {
      final uri = Uri.base;
      final token = uri.queryParameters['token'];
      final email = uri.queryParameters['email'];
      final name = uri.queryParameters['name'];
      final folderId = uri.queryParameters['folder_id'];
      final purpose = uri.queryParameters['oauth_purpose'];

      if (token != null && token.isNotEmpty && email != null && email.isNotEmpty) {
        if (purpose == 'gmail_sync') {
          await api.upsertMailAccount(
            email: email,
            displayName: name,
            oauthToken: token,
            isOAuthConnected: true,
          );
          await api.markMoneySyncPrompted(value: true);
          _initialMenuIndex = 1; // Money Tracker
          _openSubScreen = 'gmail_accounts';
          _startupBanner = 'Connected Gmail account $email for Money Tracker! ✨';
        } else if (purpose == 'drive_backup') {
          await api.updateLocalSetting('gdrive_email', email);
          await api.updateLocalSetting('gdrive_token', token);
          if (folderId != null && folderId.isNotEmpty) {
            await api.updateLocalSetting('gdrive_folder_id', folderId);
          }
          _initialMenuIndex = 4; // Settings
          _openSubScreen = 'drive_backup';
          _startupBanner = 'Google Drive ($email) ready for Backup! ☁️';
        } else if (purpose == 'drive_diary') {
          await api.updateLocalSetting('gdrive_email', email);
          await api.updateLocalSetting('gdrive_token', token);
          if (folderId != null && folderId.isNotEmpty) {
            await api.updateLocalSetting('gdrive_folder_id', folderId);
          }
          _initialMenuIndex = 3; // Memories Diary
          _startupBanner = 'Google Drive ($email) connected for Memories Diary! 📔';
        } else if (purpose == 'drive_restore') {
          try {
            await api.restoreFromGoogleDrive(
              overrideToken: token,
              overrideEmail: email,
              overrideFolderId: folderId,
            );
            _startupBanner = 'Welcome back! Restored your Minimee data from Google Drive. 🎉';
          } catch (e) {
            if (name != null && name.isNotEmpty) {
              await api.setUserName(name);
            }
            await api.updateLocalSetting('gdrive_email', email);
            await api.updateLocalSetting('gdrive_token', token);
            _startupBanner = 'Connected $email (no previous backup found yet, started fresh!).';
          }
        }
      }
    } catch (_) {}

    final profile = await api.getUserProfile();
    var loggedIn = await api.isAccountLoggedIn();
    if (loggedIn) {
      final sessionOk = await api.checkSessionActive();
      if (!sessionOk) {
        loggedIn = false;
      }
    }
    final onboarded = profile['onboarded'] == true &&
        loggedIn &&
        (profile['name'] ?? '').toString().trim().isNotEmpty;

    if (!mounted) return;
    setState(() {
      _isOnboarded = onboarded;
      _isLoading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: _navigatorKey,
      scaffoldMessengerKey: _messengerKey,
      title: 'Minimee - Personal Companion',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      home: _isLoading
          ? const Scaffold(
              body: Center(child: CircularProgressIndicator()),
            )
          : (_isOnboarded
              ? MinimeeShell(
                  initialMenuIndex: _initialMenuIndex,
                  openSubScreen: _openSubScreen,
                  startupBanner: _startupBanner,
                )
              : const OnboardingScreen()),
    );
  }
}
