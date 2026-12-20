import 'package:flutter/foundation.dart';

/// A page-synced timestamp marker attached to an [AudioNote].
@immutable
class AudioBookmark {
  const AudioBookmark({
    required this.id,
    required this.pageId,
    required this.pageIndex,
    required this.timestampMs,
    this.label,
  });

  factory AudioBookmark.fromJson(Map<String, dynamic> json) {
    final rawLabel = json['label'] as String?;
    final trimmed = rawLabel?.trim();
    return AudioBookmark(
      id: json['id'] as String,
      pageId: json['pageId'] as String,
      pageIndex: (json['pageIndex'] as num? ?? 0).toInt().clamp(0, 1 << 30),
      timestampMs:
          (json['timestampMs'] as num? ?? 0).toInt().clamp(0, 1 << 40),
      label: (trimmed == null || trimmed.isEmpty) ? null : trimmed,
    );
  }

  final String id;
  final String pageId;
  final int pageIndex;
  final int timestampMs;
  final String? label;

  AudioBookmark copyWith({
    String? id,
    String? pageId,
    int? pageIndex,
    int? timestampMs,
    String? label,
    bool clearLabel = false,
  }) {
    return AudioBookmark(
      id: id ?? this.id,
      pageId: pageId ?? this.pageId,
      pageIndex: pageIndex ?? this.pageIndex,
      timestampMs: timestampMs ?? this.timestampMs,
      label: clearLabel ? null : (label ?? this.label),
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'pageId': pageId,
      'pageIndex': pageIndex,
      'timestampMs': timestampMs,
      if (label != null && label!.trim().isNotEmpty) 'label': label!.trim(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is AudioBookmark &&
        other.id == id &&
        other.pageId == pageId &&
        other.pageIndex == pageIndex &&
        other.timestampMs == timestampMs &&
        other.label == label;
  }

  @override
  int get hashCode => Object.hash(id, pageId, pageIndex, timestampMs, label);
}

/// Metadata for an audio recording synced to pages inside a notebook.
/// Raw audio bytes are stored separately via [AudioStorage] keyed by [id].
@immutable
class AudioNote {
  AudioNote({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.durationMs,
    List<AudioBookmark> bookmarks = const <AudioBookmark>[],
    this.mimeType = 'audio/mp4',
    this.pageId,
  }) : bookmarks = List<AudioBookmark>.unmodifiable(bookmarks);

  factory AudioNote.fromJson(Map<String, dynamic> json) {
    final rawBookmarks =
        json['bookmarks'] as List<dynamic>? ?? const <dynamic>[];
    final parsedBookmarks = rawBookmarks
        .map(
          (dynamic e) => AudioBookmark.fromJson(e as Map<String, dynamic>),
        )
        .toList();
    final rawMime = (json['mimeType'] as String?)?.trim();
    final rawPageId = (json['pageId'] as String?)?.trim();
    return AudioNote(
      id: json['id'] as String,
      title: (json['title'] as String?)?.trim().isNotEmpty == true
          ? (json['title'] as String).trim()
          : 'Audio Note',
      createdAt: DateTime.parse(json['createdAt'] as String),
      durationMs: (json['durationMs'] as num? ?? 0).toInt().clamp(0, 1 << 40),
      bookmarks: parsedBookmarks,
      mimeType: (rawMime == null || rawMime.isEmpty) ? 'audio/mp4' : rawMime,
      pageId: (rawPageId == null || rawPageId.isEmpty) ? null : rawPageId,
    );
  }

  final String id;
  final String title;
  final DateTime createdAt;
  final int durationMs;
  final List<AudioBookmark> bookmarks;
  final String mimeType;
  final String? pageId;

  AudioNote copyWith({
    String? id,
    String? title,
    DateTime? createdAt,
    int? durationMs,
    List<AudioBookmark>? bookmarks,
    String? mimeType,
    String? pageId,
    bool clearPageId = false,
  }) {
    return AudioNote(
      id: id ?? this.id,
      title: title ?? this.title,
      createdAt: createdAt ?? this.createdAt,
      durationMs: durationMs ?? this.durationMs,
      bookmarks: bookmarks ?? this.bookmarks,
      mimeType: mimeType ?? this.mimeType,
      pageId: clearPageId ? null : (pageId ?? this.pageId),
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'title': title,
      'createdAt': createdAt.toIso8601String(),
      'durationMs': durationMs,
      'mimeType': mimeType,
      if (pageId != null && pageId!.isNotEmpty) 'pageId': pageId,
      if (bookmarks.isNotEmpty)
        'bookmarks': bookmarks.map((AudioBookmark b) => b.toJson()).toList(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is AudioNote &&
        other.id == id &&
        other.title == title &&
        other.createdAt == createdAt &&
        other.durationMs == durationMs &&
        other.mimeType == mimeType &&
        other.pageId == pageId &&
        listEquals(other.bookmarks, bookmarks);
  }

  @override
  int get hashCode => Object.hash(
        id,
        title,
        createdAt,
        durationMs,
        mimeType,
        pageId,
        Object.hashAll(bookmarks),
      );
}
