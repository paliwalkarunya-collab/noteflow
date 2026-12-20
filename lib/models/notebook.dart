import 'package:flutter/foundation.dart';

import 'audio_note.dart';
import 'note_layer.dart';
import 'note_page.dart';

enum NotebookCoverStyle {
  minimalSolid,
  subtleSpine,
  cleanGridAccent,
}

NotebookCoverStyle parseNotebookCoverStyle(String? raw) {
  if (raw == null || raw.isEmpty) {
    return NotebookCoverStyle.minimalSolid;
  }
  try {
    return NotebookCoverStyle.values.byName(raw);
  } on ArgumentError {
    return NotebookCoverStyle.minimalSolid;
  }
}

@immutable
class Notebook {
  Notebook({
    required this.id,
    required this.title,
    this.folderId,
    List<String> tags = const <String>[],
    this.pinned = false,
    required this.coverColorValue,
    this.coverStyle = NotebookCoverStyle.minimalSolid,
    required this.createdAt,
    required this.updatedAt,
    List<NotePage> pages = const <NotePage>[],
    List<AudioNote> audioNotes = const <AudioNote>[],
  })  : tags = List<String>.unmodifiable(_normalizeTagList(tags)),
        pages = List<NotePage>.unmodifiable(pages),
        audioNotes = List<AudioNote>.unmodifiable(audioNotes);

  factory Notebook.fromJson(Map<String, dynamic> json) {
    final id = json['id'] as String;
    final rawTags = json['tags'] as List<dynamic>? ?? const <dynamic>[];
    final rawPages = json['pages'] as List<dynamic>?;
    final parsedPages = rawPages == null
        ? <NotePage>[]
        : rawPages
            .map((dynamic e) => NotePage.fromJson(e as Map<String, dynamic>))
            .toList();
    final safePages = parsedPages.isNotEmpty
        ? parsedPages
        : <NotePage>[
            NotePage(
              id: '$id-page-1',
              index: 0,
              layers: <NoteLayer>[
                NoteLayer(id: '$id-page-1-layer-1', name: 'Layer 1'),
              ],
            ),
          ];

    final rawAudioNotes =
        json['audioNotes'] as List<dynamic>? ?? const <dynamic>[];
    final parsedAudioNotes = rawAudioNotes
        .map((dynamic e) => AudioNote.fromJson(e as Map<String, dynamic>))
        .toList();

    return Notebook(
      id: id,
      title: json['title'] as String,
      folderId: json['folderId'] as String?,
      tags: rawTags.map((dynamic e) => e as String).toList(),
      pinned: json['pinned'] as bool? ?? false,
      coverColorValue: (json['coverColorValue'] as num).toInt(),
      coverStyle: parseNotebookCoverStyle(json['coverStyle'] as String?),
      createdAt: DateTime.parse(json['createdAt'] as String),
      updatedAt: DateTime.parse(json['updatedAt'] as String),
      pages: safePages,
      audioNotes: parsedAudioNotes,
    );
  }

  final String id;
  final String title;
  final String? folderId;
  final List<String> tags;
  final bool pinned;
  final int coverColorValue;
  final NotebookCoverStyle coverStyle;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<NotePage> pages;
  final List<AudioNote> audioNotes;

  static String normalizeTag(String raw) {
    var cleaned = raw.trim();
    while (cleaned.startsWith('#')) {
      cleaned = cleaned.substring(1).trimLeft();
    }
    if (cleaned.isEmpty) {
      return '';
    }
    final segments = cleaned
        .split('/')
        .map((String segment) => segment.trim())
        .where((String segment) => segment.isNotEmpty)
        .toList();
    if (segments.isEmpty) {
      return '';
    }
    return '#${segments.join('/')}';
  }

  static List<String> _normalizeTagList(Iterable<String> rawTags) {
    final seen = <String>{};
    final result = <String>[];
    for (final raw in rawTags) {
      final normalized = normalizeTag(raw);
      if (normalized.isNotEmpty && seen.add(normalized)) {
        result.add(normalized);
      }
    }
    return result;
  }

  Notebook copyWith({
    String? id,
    String? title,
    String? folderId,
    bool clearFolderId = false,
    List<String>? tags,
    bool? pinned,
    int? coverColorValue,
    NotebookCoverStyle? coverStyle,
    DateTime? createdAt,
    DateTime? updatedAt,
    List<NotePage>? pages,
    List<AudioNote>? audioNotes,
  }) {
    return Notebook(
      id: id ?? this.id,
      title: title ?? this.title,
      folderId: clearFolderId ? null : (folderId ?? this.folderId),
      tags: tags ?? this.tags,
      pinned: pinned ?? this.pinned,
      coverColorValue: coverColorValue ?? this.coverColorValue,
      coverStyle: coverStyle ?? this.coverStyle,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      pages: pages ?? this.pages,
      audioNotes: audioNotes ?? this.audioNotes,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'title': title,
      'folderId': folderId,
      'tags': tags,
      'pinned': pinned,
      'coverColorValue': coverColorValue,
      'coverStyle': coverStyle.name,
      'createdAt': createdAt.toIso8601String(),
      'updatedAt': updatedAt.toIso8601String(),
      'pages': pages.map((NotePage p) => p.toJson()).toList(),
      if (audioNotes.isNotEmpty)
        'audioNotes': audioNotes.map((AudioNote a) => a.toJson()).toList(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is Notebook &&
        other.id == id &&
        other.title == title &&
        other.folderId == folderId &&
        listEquals(other.tags, tags) &&
        other.pinned == pinned &&
        other.coverColorValue == coverColorValue &&
        other.coverStyle == coverStyle &&
        other.createdAt == createdAt &&
        other.updatedAt == updatedAt &&
        listEquals(other.pages, pages) &&
        listEquals(other.audioNotes, audioNotes);
  }

  @override
  int get hashCode => Object.hash(
        id,
        title,
        folderId,
        Object.hashAll(tags),
        pinned,
        coverColorValue,
        coverStyle,
        createdAt,
        updatedAt,
        Object.hashAll(pages),
        Object.hashAll(audioNotes),
      );
}
