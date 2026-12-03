class DiaryPhoto {
  final String id;
  final String driveFileId;
  final String filename;
  final String mimeType;
  final String caption;

  const DiaryPhoto({
    required this.id,
    required this.driveFileId,
    this.filename = 'memory.jpg',
    this.mimeType = 'image/jpeg',
    this.caption = '',
  });

  factory DiaryPhoto.fromJson(Map<String, dynamic> json) {
    return DiaryPhoto(
      id: (json['id'] ?? '').toString(),
      driveFileId: (json['drive_file_id'] ?? '').toString(),
      filename: (json['filename'] ?? 'memory.jpg').toString(),
      mimeType: (json['mime_type'] ?? 'image/jpeg').toString(),
      caption: (json['caption'] ?? '').toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'drive_file_id': driveFileId,
        'filename': filename,
        'mime_type': mimeType,
        'caption': caption,
      };
}

class DiaryComment {
  final String id;
  final String authorId;
  final String authorName;
  final String text;
  final String createdAt;

  const DiaryComment({
    required this.id,
    required this.authorId,
    required this.authorName,
    required this.text,
    this.createdAt = '',
  });

  factory DiaryComment.fromJson(Map<String, dynamic> json) {
    return DiaryComment(
      id: (json['id'] ?? '').toString(),
      authorId: (json['author_id'] ?? '').toString(),
      authorName: (json['author_name'] ?? json['author_id'] ?? 'Family').toString(),
      text: (json['text'] ?? '').toString(),
      createdAt: (json['created_at'] ?? '').toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'author_id': authorId,
        'author_name': authorName,
        'text': text,
        'created_at': createdAt,
      };
}

class DiaryContact {
  final String userId;
  final String name;

  const DiaryContact({
    required this.userId,
    required this.name,
  });

  factory DiaryContact.fromJson(Map<String, dynamic> json) {
    final uid = (json['user_id'] ?? '').toString();
    return DiaryContact(
      userId: uid,
      name: (json['name'] ?? uid).toString(),
    );
  }
}

class DiaryEntry {
  final String id;
  final String date; // YYYY-MM-DD
  final String title;
  final String content;
  final String mood;
  final List<String> tags;
  final List<DiaryPhoto> photos;
  final List<DiaryComment> comments;
  final List<String> sharedWith;
  final String shareExpiresAt;
  final String ownerUserId;
  final String ownerName;
  final bool isShared;
  final String createdAt;
  final String updatedAt;

  const DiaryEntry({
    required this.id,
    required this.date,
    this.title = '',
    this.content = '',
    this.mood = '',
    this.tags = const [],
    this.photos = const [],
    this.comments = const [],
    this.sharedWith = const [],
    this.shareExpiresAt = '',
    this.ownerUserId = '',
    this.ownerName = '',
    this.isShared = false,
    this.createdAt = '',
    this.updatedAt = '',
  });

  factory DiaryEntry.fromJson(Map<String, dynamic> json) {
    final rawPhotos = json['photos'] as List<dynamic>? ?? [];
    final rawTags = json['tags'] as List<dynamic>? ?? [];
    final rawComments = json['comments'] as List<dynamic>? ?? [];
    final rawSharedWith = json['shared_with'] as List<dynamic>? ?? [];
    return DiaryEntry(
      id: (json['id'] ?? '').toString(),
      date: (json['date'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      content: (json['content'] ?? '').toString(),
      mood: (json['mood'] ?? '').toString(),
      tags: rawTags.map((e) => e.toString()).where((e) => e.isNotEmpty).toList(),
      photos: rawPhotos
          .whereType<Map>()
          .map((e) => DiaryPhoto.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      comments: rawComments
          .whereType<Map>()
          .map((e) => DiaryComment.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      sharedWith: rawSharedWith.map((e) => e.toString()).where((e) => e.isNotEmpty).toList(),
      shareExpiresAt: (json['share_expires_at'] ?? '').toString(),
      ownerUserId: (json['owner_user_id'] ?? '').toString(),
      ownerName: (json['owner_name'] ?? '').toString(),
      isShared: json['is_shared'] == true,
      createdAt: (json['created_at'] ?? '').toString(),
      updatedAt: (json['updated_at'] ?? '').toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'date': date,
        'title': title,
        'content': content,
        'mood': mood,
        'tags': tags,
        'photos': photos.map((p) => p.toJson()).toList(),
        'comments': comments.map((c) => c.toJson()).toList(),
        'shared_with': sharedWith,
        'share_expires_at': shareExpiresAt,
        'owner_user_id': ownerUserId,
        'owner_name': ownerName,
        'is_shared': isShared,
        'created_at': createdAt,
        'updated_at': updatedAt,
      };
}

class DiaryListResponse {
  final List<DiaryEntry> entries;
  final Map<String, int> datesWithCounts;
  final int total;

  const DiaryListResponse({
    required this.entries,
    required this.datesWithCounts,
    required this.total,
  });

  factory DiaryListResponse.fromJson(Map<String, dynamic> json) {
    final rawEntries = json['entries'] as List<dynamic>? ?? [];
    final rawCounts = json['dates_with_counts'] as Map? ?? {};
    final counts = <String, int>{};
    rawCounts.forEach((k, v) {
      counts[k.toString()] = (v as num?)?.toInt() ?? 0;
    });
    return DiaryListResponse(
      entries: rawEntries
          .whereType<Map>()
          .map((e) => DiaryEntry.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      datesWithCounts: counts,
      total: (json['total'] as num?)?.toInt() ?? rawEntries.length,
    );
  }
}
