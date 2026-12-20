import 'dart:typed_data';

/// Sanitizes an audio note identifier so it is safe to use as a file or
/// object-store key across iOS, macOS, Windows, and Web.
String sanitizeAudioNoteId(String audioNoteId) {
  final sanitized = audioNoteId.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
  return sanitized.isEmpty ? 'default' : sanitized;
}

/// Maps a MIME type to its preferred audio file extension.
String audioFileExtensionForMimeType(String mimeType) {
  final normalized = mimeType.toLowerCase();
  if (normalized.contains('webm')) {
    return 'webm';
  }
  if (normalized.contains('wav')) {
    return 'wav';
  }
  if (normalized.contains('ogg') || normalized.contains('opus')) {
    return 'ogg';
  }
  if (normalized.contains('mpeg') || normalized.contains('mp3')) {
    return 'mp3';
  }
  if (normalized.contains('aac')) {
    return 'aac';
  }
  return 'm4a';
}

/// Cross-platform persistence contract for recorded audio bytes keyed by
/// [audioNoteId].
abstract interface class AudioStorage {
  Future<void> saveAudioBytes(
    String audioNoteId,
    Uint8List bytes, {
    String mimeType = 'audio/mp4',
  });
  Future<Uint8List?> loadAudioBytes(String audioNoteId);
  Future<void> deleteAudioBytes(String audioNoteId);
}
