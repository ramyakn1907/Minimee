class TransactionSplit {
  final String person;
  final double amount;
  final String category;
  final String? reason;
  final String returnDirection; // 'none' | 'to_receive' | 'to_return'
  final String returnStatus; // 'none' | 'pending' | 'partial' | 'settled'
  final double returnedAmount;

  const TransactionSplit({
    required this.person,
    required this.amount,
    this.category = '',
    this.reason,
    this.returnDirection = 'none',
    this.returnStatus = 'none',
    this.returnedAmount = 0.0,
  });

  factory TransactionSplit.fromJson(Map<String, dynamic> json) {
    final dir = (json['return_direction'] ?? 'none').toString();
    final defaultStatus = (dir == 'to_receive' || dir == 'to_return') ? 'pending' : 'none';
    return TransactionSplit(
      person: (json['person'] ?? 'Unknown').toString(),
      amount: (json['amount'] as num?)?.toDouble() ?? 0.0,
      category: (json['category'] ?? '').toString(),
      reason: (json['reason'] ?? json['note'])?.toString(),
      returnDirection: dir,
      returnStatus: (json['return_status'] ?? defaultStatus).toString(),
      returnedAmount: (json['returned_amount'] as num?)?.toDouble() ?? 0.0,
    );
  }

  Map<String, dynamic> toJson() => {
        'person': person,
        'amount': amount,
        'category': category,
        'reason': reason,
        'return_direction': returnDirection,
        'return_status': returnStatus,
        'returned_amount': returnedAmount,
      };

  double get remainingAmount {
    final rem = amount - returnedAmount;
    return rem < 0 ? 0.0 : rem;
  }

  bool get isReturnPending =>
      (returnDirection == 'to_receive' || returnDirection == 'to_return') &&
      (returnStatus == 'pending' || returnStatus == 'partial') &&
      remainingAmount > 0.01;
}

class TransactionModel {
  final String id;
  final String date;
  final String? time;
  final double amount;
  final String currency;
  final String merchant; // To whom / received from whom
  final String type; // 'income' | 'expense' | 'transfer'
  final String category;
  final List<String> categories;
  final String paymentMethod;
  final String? accountName; // Bank name
  final double? accountBalanceAfter;
  final double? totalBalanceAfter;
  final String? reason;
  final String? description;
  final String? transactionRefId;
  final String source; // 'gmail' | 'manual' | 'statement' | 'chat'
  final String? sourceMessageId;
  final double confidenceScore;
  final String status; // 'confirmed' | 'pending_clarification' | 'rejected'
  final String? clarificationQuestion;
  final List<String> suggestedCategories;
  final List<String> missingFields;

  // Inter-bank transfer
  final bool isInterBankTransfer;
  final String? fromAccount;
  final String? toAccount;

  // Return tracking
  final String returnDirection; // 'none' | 'to_receive' | 'to_return'
  final String returnStatus; // 'none' | 'pending' | 'partial' | 'settled'
  final double returnedAmount;
  final String? returnCounterparty;
  final String? repaymentForTxnId;
  final List<String> linkedReturnTxnIds;
  final Map<String, dynamic>? suggestedReturnMatch;
  final List<TransactionSplit> splits;

  TransactionModel({
    required this.id,
    required this.date,
    this.time,
    required this.amount,
    this.currency = 'INR',
    required this.merchant,
    this.type = 'expense',
    this.category = '',
    this.categories = const [],
    this.paymentMethod = 'UPI',
    this.accountName,
    this.accountBalanceAfter,
    this.totalBalanceAfter,
    this.reason,
    this.description,
    this.transactionRefId,
    this.source = 'manual',
    this.sourceMessageId,
    this.confidenceScore = 1.0,
    this.status = 'confirmed',
    this.clarificationQuestion,
    this.suggestedCategories = const [],
    this.missingFields = const [],
    this.isInterBankTransfer = false,
    this.fromAccount,
    this.toAccount,
    this.returnDirection = 'none',
    this.returnStatus = 'none',
    this.returnedAmount = 0.0,
    this.returnCounterparty,
    this.repaymentForTxnId,
    this.linkedReturnTxnIds = const [],
    this.suggestedReturnMatch,
    this.splits = const [],
  });

  factory TransactionModel.fromJson(Map<String, dynamic> json) {
    return TransactionModel(
      id: (json['id'] ?? '').toString(),
      date: (json['date'] ?? '').toString(),
      time: json['time']?.toString(),
      amount: (json['amount'] as num?)?.toDouble() ?? 0.0,
      currency: (json['currency'] ?? 'INR').toString(),
      merchant: (json['merchant'] ?? 'Unknown').toString(),
      type: (json['type'] ?? 'expense').toString(),
      category: (json['category'] ?? '').toString(),
      categories: (json['categories'] as List<dynamic>?)
              ?.map((e) => e.toString().trim())
              .where((e) => e.isNotEmpty)
              .toList() ??
          ((json['category'] ?? '').toString().trim().isNotEmpty
              ? [(json['category'] ?? '').toString().trim()]
              : []),
      paymentMethod: (json['payment_method'] ?? 'UPI').toString(),
      accountName: json['account_name']?.toString(),
      accountBalanceAfter: (json['account_balance_after'] as num?)?.toDouble(),
      totalBalanceAfter: (json['total_balance_after'] as num?)?.toDouble(),
      reason: json['reason']?.toString(),
      description: json['description']?.toString(),
      transactionRefId: json['transaction_ref_id']?.toString(),
      source: (json['source'] ?? 'manual').toString(),
      sourceMessageId: (json['source_message_id'] ?? json['email_message_id'])?.toString(),
      confidenceScore: (json['confidence_score'] as num?)?.toDouble() ?? 1.0,
      status: (json['status'] ?? 'confirmed').toString(),
      clarificationQuestion: json['clarification_question']?.toString(),
      suggestedCategories: (json['suggested_categories'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          [],
      missingFields: (json['missing_fields'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          [],
      isInterBankTransfer: json['is_inter_bank_transfer'] == true,
      fromAccount: json['from_account']?.toString(),
      toAccount: json['to_account']?.toString(),
      returnDirection: (json['return_direction'] ?? 'none').toString(),
      returnStatus: (json['return_status'] ?? 'none').toString(),
      returnedAmount: (json['returned_amount'] as num?)?.toDouble() ?? 0.0,
      returnCounterparty: json['return_counterparty']?.toString(),
      repaymentForTxnId: json['repayment_for_txn_id']?.toString(),
      linkedReturnTxnIds: (json['linked_return_txn_ids'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          [],
      suggestedReturnMatch: json['suggested_return_match'] is Map
          ? Map<String, dynamic>.from(json['suggested_return_match'])
          : null,
      splits: (json['splits'] as List<dynamic>?)
              ?.whereType<Map>()
              .map((e) => TransactionSplit.fromJson(Map<String, dynamic>.from(e)))
              .toList() ??
          const [],
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'date': date,
      'time': time,
      'amount': amount,
      'currency': currency,
      'merchant': merchant,
      'type': type,
      'category': category,
      'categories': allCategories,
      'payment_method': paymentMethod,
      'account_name': accountName,
      'account_balance_after': accountBalanceAfter,
      'total_balance_after': totalBalanceAfter,
      'reason': reason,
      'description': description,
      'transaction_ref_id': transactionRefId,
      'source': source,
      'source_message_id': sourceMessageId,
      'confidence_score': confidenceScore,
      'status': status,
      'clarification_question': clarificationQuestion,
      'suggested_categories': suggestedCategories,
      'missing_fields': missingFields,
      'is_inter_bank_transfer': isInterBankTransfer,
      'from_account': fromAccount,
      'to_account': toAccount,
      'return_direction': returnDirection,
      'return_status': returnStatus,
      'returned_amount': returnedAmount,
      'return_counterparty': returnCounterparty,
      'repayment_for_txn_id': repaymentForTxnId,
      'linked_return_txn_ids': linkedReturnTxnIds,
      'suggested_return_match': suggestedReturnMatch,
      'splits': splits.map((s) => s.toJson()).toList(),
    };
  }

  List<String> get allCategories {
    if (categories.isNotEmpty) return categories;
    if (category.trim().isNotEmpty) return [category.trim()];
    return const [];
  }

  String get categoryDisplay => allCategories.isEmpty ? 'Uncategorized' : allCategories.join(' • ');

  bool get isIncome => type.toLowerCase() == 'income';
  bool get isTransfer => isInterBankTransfer || type.toLowerCase() == 'transfer';
  bool get isPendingClarification => status == 'pending_clarification';
  double get remainingReturnAmount {
    final rem = amount - returnedAmount;
    return rem < 0 ? 0.0 : rem;
  }

  bool get isReturnPending =>
      (returnDirection == 'to_receive' || returnDirection == 'to_return') &&
      (returnStatus == 'pending' || returnStatus == 'partial') &&
      remainingReturnAmount > 0.01;
}
