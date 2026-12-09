class BankAccountModel {
  final String id;
  final String name;
  final double balance;
  final String currency;
  final String accountType;
  final String? last4;
  final String? updatedAt;

  BankAccountModel({
    required this.id,
    required this.name,
    this.balance = 0.0,
    this.currency = 'INR',
    this.accountType = 'Savings',
    this.last4,
    this.updatedAt,
  });

  BankAccountModel copyWith({
    String? id,
    String? name,
    double? balance,
    String? currency,
    String? accountType,
    String? last4,
    String? updatedAt,
  }) {
    return BankAccountModel(
      id: id ?? this.id,
      name: name ?? this.name,
      balance: balance ?? this.balance,
      currency: currency ?? this.currency,
      accountType: accountType ?? this.accountType,
      last4: last4 ?? this.last4,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  factory BankAccountModel.fromJson(Map<String, dynamic> json) {
    return BankAccountModel(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? 'Bank Account').toString(),
      balance: (json['balance'] as num?)?.toDouble() ?? 0.0,
      currency: (json['currency'] ?? 'INR').toString(),
      accountType: (json['account_type'] ?? 'Savings').toString(),
      last4: json['last4']?.toString(),
      updatedAt: json['updated_at']?.toString(),
    );
  }

  bool get isCreditCard =>
      accountType.toLowerCase() == 'credit card' ||
      accountType.toLowerCase() == 'credit_card';

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'balance': balance,
        'currency': currency,
        'account_type': accountType,
        'last4': last4,
        'updated_at': updatedAt,
      };
}
