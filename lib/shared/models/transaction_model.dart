class TransactionModel {
  final String id;
  final String date;
  final String? time;
  final double amount;
  final String currency;
  final String merchant;
  final String type; // 'income' | 'expense'
  final String category;
  final String paymentMethod;
  final String? accountName;
  final String? description;
  final String? transactionRefId;
  final String source; // 'gmail' | 'manual' | 'statement'
  final String? sourceMessageId;
  final double confidenceScore;
  final String status; // 'confirmed' | 'pending_clarification' | 'rejected'
  final String? clarificationQuestion;
  final List<String> suggestedCategories;

  TransactionModel({
    required this.id,
    required this.date,
    this.time,
    required this.amount,
    this.currency = 'INR',
    required this.merchant,
    this.type = 'expense',
    this.category = 'Other',
    this.paymentMethod = 'UPI',
    this.accountName,
    this.description,
    this.transactionRefId,
    this.source = 'manual',
    this.sourceMessageId,
    this.confidenceScore = 1.0,
    this.status = 'confirmed',
    this.clarificationQuestion,
    this.suggestedCategories = const [],
  });

  factory TransactionModel.fromJson(Map<String, dynamic> json) {
    return TransactionModel(
      id: json['id'] ?? '',
      date: json['date'] ?? '',
      time: json['time'],
      amount: (json['amount'] as num?)?.toDouble() ?? 0.0,
      currency: json['currency'] ?? 'INR',
      merchant: json['merchant'] ?? 'Unknown',
      type: json['type'] ?? 'expense',
      category: json['category'] ?? 'Other',
      paymentMethod: json['payment_method'] ?? 'UPI',
      accountName: json['account_name'],
      description: json['description'],
      transactionRefId: json['transaction_ref_id'],
      source: json['source'] ?? 'manual',
      sourceMessageId: json['source_message_id'] ?? json['email_message_id'],
      confidenceScore: (json['confidence_score'] as num?)?.toDouble() ?? 1.0,
      status: json['status'] ?? 'confirmed',
      clarificationQuestion: json['clarification_question'],
      suggestedCategories: (json['suggested_categories'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          [],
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
      'payment_method': paymentMethod,
      'account_name': accountName,
      'description': description,
      'transaction_ref_id': transactionRefId,
      'source': source,
      'status': status,
    };
  }

  bool get isIncome => type.toLowerCase() == 'income';
  bool get isPendingClarification => status == 'pending_clarification';
}
