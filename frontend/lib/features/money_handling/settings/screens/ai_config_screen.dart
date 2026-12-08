import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../shared/services/finance_api_service.dart';

class AiConfigScreen extends ConsumerStatefulWidget {
  const AiConfigScreen({super.key});

  @override
  ConsumerState<AiConfigScreen> createState() => _AiConfigScreenState();
}

class _AiConfigScreenState extends ConsumerState<AiConfigScreen> {
  final _keyController = TextEditingController();
  bool _isLoading = true;
  bool _isSaving = false;
  Map<String, dynamic>? _status;
  String _selectedModel = 'openai/gpt-oss-20b';
  String? _testResult;

  static const List<Map<String, String>> _groqModels = [
    {'id': 'openai/gpt-oss-20b', 'label': 'Groq: openai/gpt-oss-20b (Fast • General)'},
    {'id': 'openai/gpt-oss-120b', 'label': 'Groq: openai/gpt-oss-120b (Reasoning • Agents)'},
    {'id': 'qwen/qwen3.8-27b', 'label': 'Groq: qwen/qwen3.8-27b (Reasoning)'},
    {'id': 'openai/gpt-oss-safeguard-20b', 'label': 'Groq: openai/gpt-oss-safeguard-20b (Safety)'},
    {'id': 'gemini-2.5-flash', 'label': 'Gemini: gemini-2.5-flash (Fast • High Free Limit)'},
    {'id': 'gemini-2.5-flash-lite', 'label': 'Gemini: gemini-2.5-flash-lite (Lightest)'},
    {'id': 'gemini-2.5-pro', 'label': 'Gemini: gemini-2.5-pro (Smartest)'},
  ];

  @override
  void initState() {
    super.initState();
    _loadStatus();
  }

  Future<void> _loadStatus() async {
    setState(() => _isLoading = true);
    try {
      final res = await ref.read(financeApiServiceProvider).getAiStatus();
      setState(() {
        _status = res;
        _selectedModel = (res['model'] ?? 'openai/gpt-oss-20b').toString();
        _isLoading = false;
      });
    } catch (e) {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _handleSaveKey() async {
    final key = _keyController.text.trim();
    if (key.length < 15) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a valid Groq (gsk_...) or Gemini (AIza...) API key')),
      );
      return;
    }
    var targetModel = _selectedModel;
    if (key.startsWith('AIza') && !targetModel.startsWith('gemini')) {
      targetModel = 'gemini-2.5-flash';
    } else if (key.startsWith('gsk_') && targetModel.startsWith('gemini')) {
      targetModel = 'openai/gpt-oss-20b';
    }

    setState(() => _isSaving = true);
    try {
      await ref.read(financeApiServiceProvider).configureGroqKey(key, model: targetModel);
      _keyController.clear();
      _loadStatus();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Groq API key verified and encrypted.')),
      );
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Verification failed: $e')));
    } finally {
      setState(() => _isSaving = false);
    }
  }

  Future<void> _handleTest() async {
    setState(() => _testResult = 'Testing connection...');
    try {
      final res = await ref.read(financeApiServiceProvider).testGroqKey();
      setState(() {
        _testResult = res['success'] == true
            ? 'Success! Response latency: ${res['latency_ms']}ms'
            : 'Test failed: ${res['error_message']}';
      });
    } catch (e) {
      setState(() => _testResult = 'Error: $e');
    }
  }

  Future<void> _handleRemove() async {
    await ref.read(financeApiServiceProvider).removeGroqKey();
    _loadStatus();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Groq API key removed. Regex fallback active.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isConfigured = _status?['is_configured'] == true;

    return Scaffold(
      appBar: AppBar(title: const Text('AI Configuration (BYOK)')),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(20),
              children: [
                // Info Card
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
                      Row(
                        children: [
                          Icon(Icons.vpn_key_outlined, color: AppColors.primary, size: 20),
                          SizedBox(width: 8),
                          Text('Bring Your Own Key (Groq or Gemini)', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                        ],
                      ),
                      SizedBox(height: 8),
                      Text(
                        'Provide your personal Groq (gsk_...) or Google Gemini (AIza...) API key for AI chat and transaction understanding.',
                        style: TextStyle(fontSize: 13, color: AppColors.textSecondary, height: 1.4),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),

                // Current Status
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: isConfigured ? AppColors.incomeBackground : AppColors.surfaceVariant,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        isConfigured ? Icons.check_circle_rounded : Icons.info_outline,
                        color: isConfigured ? AppColors.income : AppColors.textSecondary,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              isConfigured ? 'Groq AI Active' : 'Offline Regex Parsing Active',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                color: isConfigured ? AppColors.income : AppColors.textPrimary,
                              ),
                            ),
                            Text(
                              isConfigured
                                  ? 'Key: ${_status?['key_preview'] ?? "***"} • $_selectedModel'
                                  : 'Transactions are tracked deterministically without AI.',
                              style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                            ),
                          ],
                        ),
                      ),
                      if (isConfigured)
                        TextButton(
                          onPressed: _handleRemove,
                          style: TextButton.styleFrom(foregroundColor: AppColors.expense),
                          child: const Text('Remove'),
                        ),
                    ],
                  ),
                ),

                const SizedBox(height: 24),
                const Text(
                  'Select AI Model (Groq / Gemini)',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  value: _groqModels.any((m) => m['id'] == _selectedModel)
                      ? _selectedModel
                      : _groqModels.first['id'],
                  isExpanded: true,
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.memory_rounded),
                    border: OutlineInputBorder(),
                  ),
                  items: _groqModels
                      .map((m) => DropdownMenuItem<String>(
                            value: m['id'],
                            child: Text(m['label']!, overflow: TextOverflow.ellipsis),
                          ))
                      .toList(),
                  onChanged: (val) async {
                    if (val == null) return;
                    setState(() => _selectedModel = val);
                    await ref.read(financeApiServiceProvider).setGroqModel(val);
                    if (!mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('AI model switched to $val')),
                    );
                  },
                ),
                const SizedBox(height: 24),
                const Text(
                  'Enter / Replace API Key',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                ),
                const SizedBox(height: 10),

                TextField(
                  controller: _keyController,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Groq or Gemini API Key',
                    hintText: 'gsk_... or AIza...',
                    prefixIcon: Icon(Icons.key),
                  ),
                ),
                const SizedBox(height: 14),

                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton(
                    onPressed: _isSaving ? null : _handleSaveKey,
                    child: Text(_isSaving ? 'Verifying Key...' : 'Save & Encrypt Key'),
                  ),
                ),

                if (isConfigured) ...[
                  const SizedBox(height: 16),
                  OutlinedButton.icon(
                    onPressed: _handleTest,
                    icon: const Icon(Icons.speed_rounded),
                    label: const Text('Test Stored Key Connection'),
                  ),
                ],

                if (_testResult != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceVariant,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(_testResult!, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500)),
                  ),
                ],
              ],
            ),
    );
  }
}
