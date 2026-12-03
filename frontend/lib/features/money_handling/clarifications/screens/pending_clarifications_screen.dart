import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../shared/models/transaction_model.dart';
import '../../../../shared/services/finance_api_service.dart';
import '../../../../shared/widgets/clarification_banner.dart';
import '../../chat/screens/confirmation_chat_screen.dart';

class PendingClarificationsScreen extends ConsumerStatefulWidget {
  const PendingClarificationsScreen({super.key});

  @override
  ConsumerState<PendingClarificationsScreen> createState() => _PendingClarificationsScreenState();
}

class _PendingClarificationsScreenState extends ConsumerState<PendingClarificationsScreen> {
  bool _isLoading = true;
  List<TransactionModel> _pending = [];
  late final VoidCallback _syncListener;

  @override
  void initState() {
    super.initState();
    _syncListener = () {
      if (mounted) _loadPending();
    };
    ref.read(financeApiServiceProvider).syncTick.addListener(_syncListener);
    _loadPending();
  }

  @override
  void dispose() {
    ref.read(financeApiServiceProvider).syncTick.removeListener(_syncListener);
    super.dispose();
  }

  Future<void> _loadPending() async {
    try {
      final dash = await ref.read(financeApiServiceProvider).getDashboard();
      if (!mounted) return;
      setState(() {
        _pending = dash.pendingClarifications;
        _isLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _ignore(String txnId) async {
    await ref.read(financeApiServiceProvider).clarifyTransaction(
          transactionId: txnId,
          selectedCategory: '',
          action: 'reject',
        );
    _loadPending();
  }

  Future<void> _openChat([TransactionModel? txn]) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ConfirmationChatScreen(focusTransaction: txn)),
    );
    _loadPending();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF5F3FF),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _loadPending,
              child: _pending.isEmpty
                  ? ListView(
                      padding: const EdgeInsets.all(24),
                      children: const [
                        SizedBox(height: 80),
                        Icon(Icons.check_circle_outline_rounded, size: 54, color: AppColors.income),
                        SizedBox(height: 12),
                        Text(
                          'All caught up!',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                        ),
                        SizedBox(height: 6),
                        Text(
                          'No pending transactions need your details right now.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
                        ),
                      ],
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 90),
                      itemCount: _pending.length + 1,
                      itemBuilder: (ctx, i) {
                        if (i == 0) {
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  'Needs Clarification (${_pending.length})',
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w800,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                                const Text(
                                  'Tap card for AI Chat',
                                  style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                                ),
                              ],
                            ),
                          );
                        }
                        final t = _pending[i - 1];
                        return ClarificationBanner(
                          transaction: t,
                          onReject: () => _ignore(t.id),
                          onEdit: () => _openChat(t),
                        );
                      },
                    ),
            ),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'clarify_chat_fab',
        onPressed: () => _openChat(),
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.chat_bubble_rounded, size: 19),
        label: const Text('AI Chat'),
      ),
    );
  }
}
