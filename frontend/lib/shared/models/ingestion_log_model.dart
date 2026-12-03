class IngestionLogModel {
  final String id;
  final String timestamp;
  final String source; // 'email' | 'sms'
  final String sender;
  final String? mappedBank;
  final String subjectOrHeader;
  final String messageRead;
  final String decision;
  final bool llmUsed;
  final Map<String, dynamic>? llmPayloadSent;
  final Map<String, dynamic>? llmResponse;
  final String? transactionId;

  IngestionLogModel({
    required this.id,
    required this.timestamp,
    required this.source,
    required this.sender,
    this.mappedBank,
    required this.subjectOrHeader,
    required this.messageRead,
    required this.decision,
    this.llmUsed = false,
    this.llmPayloadSent,
    this.llmResponse,
    this.transactionId,
  });

  factory IngestionLogModel.fromJson(Map<String, dynamic> json) {
    return IngestionLogModel(
      id: (json['id'] ?? '').toString(),
      timestamp: (json['timestamp'] ?? '').toString(),
      source: (json['source'] ?? 'email').toString(),
      sender: (json['sender'] ?? '').toString(),
      mappedBank: json['mapped_bank']?.toString(),
      subjectOrHeader: (json['subject_or_header'] ?? '').toString(),
      messageRead: (json['message_read'] ?? '').toString(),
      decision: (json['decision'] ?? '').toString(),
      llmUsed: json['llm_used'] == true,
      llmPayloadSent: json['llm_payload_sent'] is Map
          ? Map<String, dynamic>.from(json['llm_payload_sent'])
          : null,
      llmResponse: json['llm_response'] is Map
          ? Map<String, dynamic>.from(json['llm_response'])
          : null,
      transactionId: json['transaction_id']?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'timestamp': timestamp,
        'source': source,
        'sender': sender,
        'mapped_bank': mappedBank,
        'subject_or_header': subjectOrHeader,
        'message_read': messageRead,
        'decision': decision,
        'llm_used': llmUsed,
        'llm_payload_sent': llmPayloadSent,
        'llm_response': llmResponse,
        'transaction_id': transactionId,
      };
}
