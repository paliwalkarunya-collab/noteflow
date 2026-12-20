import 'dart:typed_data';

import 'audio_storage.dart';

/// In-memory [AudioStorage] implementation for unit and widget tests.
class InMemoryAudioStorage implements AudioStorage {
  InMemoryAudioStorage([Map<String, Uint8List>? seed]) {
    if (seed != null) {
      for (final entry in seed.entries) {
        _store[sanitizeAudioNoteId(entry.key)] =
            Uint8List.fromList(entry.value);
      }
    }
  }

  final Map<String, Uint8List> _store = <String, Uint8List>{};

  @override
  Future<void> saveAudioBytes(
    String audioNoteId,
    Uint8List bytes, {
    String mimeType = 'audio/mp4',
  }) async {
    _store[sanitizeAudioNoteId(audioNoteId)] = Uint8List.fromList(bytes);
  }

  @override
  Future<Uint8List?> loadAudioBytes(String audioNoteId) async {
    final stored = _store[sanitizeAudioNoteId(audioNoteId)];
    if (stored == null) {
      return null;
    }
    return Uint8List.fromList(stored);
  }

  @override
  Future<void> deleteAudioBytes(String audioNoteId) async {
    _store.remove(sanitizeAudioNoteId(audioNoteId));
  }

  int get length => _store.length;
  bool contains(String audioNoteId) =>
      _store.containsKey(sanitizeAudioNoteId(audioNoteId));
}
