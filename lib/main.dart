import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/theme/app_theme.dart';
import 'core/security/secure_storage_service.dart';
import 'features/onboarding/screens/onboarding_screen.dart';
import 'features/money_handling/money_handling_module.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ProviderScope(child: MoneyAssistantApp()));
}

class MoneyAssistantApp extends StatefulWidget {
  const MoneyAssistantApp({super.key});

  @override
  State<MoneyAssistantApp> createState() => _MoneyAssistantAppState();
}

class _MoneyAssistantAppState extends State<MoneyAssistantApp> {
  final SecureStorageService _storage = SecureStorageService();
  bool _isLoading = true;
  bool _isAuthenticated = false;

  @override
  void initState() {
    super.initState();
    _checkAuthSession();
  }

  Future<void> _checkAuthSession() async {
    final token = await _storage.getAuthToken();
    setState(() {
      _isAuthenticated = token != null && token.isNotEmpty;
      _isLoading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Money Handling - Personal Finance',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      home: _isLoading
          ? const Scaffold(
              body: Center(child: CircularProgressIndicator()),
            )
          : (_isAuthenticated ? const MoneyHandlingModule() : const OnboardingScreen()),
    );
  }
}
