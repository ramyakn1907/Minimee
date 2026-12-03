class SenderMailRule {
  final String id;
  final String email;
  final String displayName;
  final String bankAccountName;
  final bool enabled;

  SenderMailRule({
    required this.id,
    required this.email,
    required this.displayName,
    required this.bankAccountName,
    this.enabled = true,
  });

  SenderMailRule copyWith({
    String? id,
    String? email,
    String? displayName,
    String? bankAccountName,
    bool? enabled,
  }) {
    return SenderMailRule(
      id: id ?? this.id,
      email: email ?? this.email,
      displayName: displayName ?? this.displayName,
      bankAccountName: bankAccountName ?? this.bankAccountName,
      enabled: enabled ?? this.enabled,
    );
  }

  factory SenderMailRule.fromJson(Map<String, dynamic> json) {
    final email = (json['email'] ?? '').toString();
    final dName = (json['display_name'] ?? (email.contains('@') ? email.split('@')[0] : email)).toString();
    final bankName = (json['bank_account_name'] ?? '').toString().trim();
    return SenderMailRule(
      id: json['id'] ?? 'snd_${email.hashCode}',
      email: email,
      displayName: dName,
      bankAccountName: bankName.isNotEmpty ? bankName : dName,
      enabled: json['enabled'] ?? true,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'email': email,
        'display_name': displayName,
        'bank_account_name': bankAccountName,
        'enabled': enabled,
      };
}

class GmailAccountConfig {
  static const int maxAccounts = 5;
  static const int maxSendersPerAccount = 10;

  final String id;
  final String email;
  final String displayName;
  final String? oauthToken;
  final bool isOAuthConnected;
  final bool enabled;
  final List<SenderMailRule> senders;

  GmailAccountConfig({
    required this.id,
    required this.email,
    required this.displayName,
    this.oauthToken,
    this.isOAuthConnected = false,
    this.enabled = true,
    this.senders = const [],
  });

  GmailAccountConfig copyWith({
    String? id,
    String? email,
    String? displayName,
    String? oauthToken,
    bool? isOAuthConnected,
    bool? enabled,
    List<SenderMailRule>? senders,
  }) {
    return GmailAccountConfig(
      id: id ?? this.id,
      email: email ?? this.email,
      displayName: displayName ?? this.displayName,
      oauthToken: oauthToken ?? this.oauthToken,
      isOAuthConnected: isOAuthConnected ?? this.isOAuthConnected,
      enabled: enabled ?? this.enabled,
      senders: senders ?? this.senders,
    );
  }

  factory GmailAccountConfig.fromJson(Map<String, dynamic> json) {
    final email = (json['email'] ?? '').toString();
    final rawSenders = json['senders'] as List<dynamic>? ?? [];
    return GmailAccountConfig(
      id: json['id'] ?? 'gacc_${email.hashCode}',
      email: email,
      displayName: json['display_name'] ?? (email.contains('@') ? email.split('@')[0] : 'Gmail'),
      oauthToken: json['oauth_token'],
      isOAuthConnected: json['is_oauth_connected'] == true || (json['oauth_token'] != null && json['oauth_token'].toString().isNotEmpty),
      enabled: json['enabled'] ?? true,
      senders: rawSenders.map((e) => SenderMailRule.fromJson(Map<String, dynamic>.from(e))).toList(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'email': email,
        'display_name': displayName,
        'oauth_token': oauthToken,
        'is_oauth_connected': isOAuthConnected,
        'enabled': enabled,
        'senders': senders.map((s) => s.toJson()).toList(),
      };
}
