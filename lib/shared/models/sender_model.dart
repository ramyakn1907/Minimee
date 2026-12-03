class AllowedSenderModel {
  final String id;
  final String email;
  final String displayName;
  final bool enabled;
  final String? addedAt;

  AllowedSenderModel({
    required this.id,
    required this.email,
    required this.displayName,
    this.enabled = true,
    this.addedAt,
  });

  factory AllowedSenderModel.fromJson(Map<String, dynamic> json) {
    return AllowedSenderModel(
      id: json['id'] ?? '',
      email: json['email'] ?? '',
      displayName: json['display_name'] ?? json['email'] ?? '',
      enabled: json['enabled'] ?? true,
      addedAt: json['added_at'],
    );
  }
}

class SenderTestResultModel {
  final String sender;
  final int messagesFound;
  final bool hasTransactionKeywords;
  final List<String> sampleSubjects;
  final String? samplePreview;

  SenderTestResultModel({
    required this.sender,
    required this.messagesFound,
    required this.hasTransactionKeywords,
    this.sampleSubjects = const [],
    this.samplePreview,
  });

  factory SenderTestResultModel.fromJson(Map<String, dynamic> json) {
    return SenderTestResultModel(
      sender: json['sender'] ?? '',
      messagesFound: json['messages_found'] ?? 0,
      hasTransactionKeywords: json['has_transaction_keywords'] ?? false,
      sampleSubjects: (json['sample_subjects'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          [],
      samplePreview: json['sample_preview'],
    );
  }
}
