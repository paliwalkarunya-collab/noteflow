import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import 'audio_storage.dart';

AudioStorage createDefaultAudioStorage() => IoAudioStorage();

/// Disk-backed [AudioStorage] storing recorded audio files under
/// `<documents>/noteflow/audio/<safeId>.<ext>` with atomic temp-file writes.
class IoAudioStorage implements AudioStorage {
  IoAudioStorage({
    Future<Directory> Function()? directoryProvider,
  }) : _directoryProvider =
            directoryProvider ?? getApplicationDocumentsDirectory;

  static const List<String> _knownExtensions = <String>[
    'm4a',
    'webm',
    'wav',
    'ogg',
    'mp3',
    'aac',
  ];

  final Future<Directory> Function() _directoryProvider;
  final Map<String, Future<void>> _keyQueues = <String, Future<void>>{};

  Future<Directory> _resolveAudioDir() async {
    final baseDir = await _directoryProvider();
    final audioDir = Directory(
      '${baseDir.path}${Platform.pathSeparator}noteflow${Platform.pathSeparator}audio',
    );
    if (!await audioDir.exists()) {
      await audioDir.create(recursive: true);
    }
    return audioDir;
  }

  Future<File> _resolveFile(String audioNoteId, {String ext = 'm4a'}) async {
    final audioDir = await _resolveAudioDir();
    final safeId = sanitizeAudioNoteId(audioNoteId);
    return File('${audioDir.path}${Platform.pathSeparator}$safeId.$ext');
  }

  Future<File?> _findExistingFile(String audioNoteId) async {
    final audioDir = await _resolveAudioDir();
    final safeId = sanitizeAudioNoteId(audioNoteId);
    for (final ext in _knownExtensions) {
      final candidate =
          File('${audioDir.path}${Platform.pathSeparator}$safeId.$ext');
      if (await candidate.exists()) {
        return candidate;
      }
    }
    return null;
  }

  Future<T> _enqueue<T>(String audioNoteId, Future<T> Function() action) {
    final safeId = sanitizeAudioNoteId(audioNoteId);
    final previous = _keyQueues[safeId] ?? Future<void>.value();
    final completer = Completer<T>();

    late final Future<void> current;
    current = previous.catchError((Object _) {}).then((_) async {
      try {
        final result = await action();
        completer.complete(result);
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      } finally {
        if (identical(_keyQueues[safeId], current)) {
          _keyQueues.remove(safeId);
        }
      }
    });

    _keyQueues[safeId] = current;
    return completer.future;
  }

  @override
  Future<void> saveAudioBytes(
    String audioNoteId,
    Uint8List bytes, {
    String mimeType = 'audio/mp4',
  }) {
    return _enqueue<void>(audioNoteId, () async {
      final ext = audioFileExtensionForMimeType(mimeType);
      final audioDir = await _resolveAudioDir();
      final safeId = sanitizeAudioNoteId(audioNoteId);
      for (final otherExt in _knownExtensions) {
        if (otherExt == ext) {
          continue;
        }
        final stale =
            File('${audioDir.path}${Platform.pathSeparator}$safeId.$otherExt');
        if (await stale.exists()) {
          await stale.delete();
        }
      }
      final file = await _resolveFile(audioNoteId, ext: ext);
      final tempFile = File('${file.path}.tmp');
      await tempFile.writeAsBytes(bytes, flush: true);
      if (Platform.isWindows && await file.exists()) {
        await file.delete();
      }
      await tempFile.rename(file.path);
    });
  }

  @override
  Future<Uint8List?> loadAudioBytes(String audioNoteId) {
    return _enqueue<Uint8List?>(audioNoteId, () async {
      final file = await _findExistingFile(audioNoteId);
      if (file == null) {
        return null;
      }
      return file.readAsBytes();
    });
  }

  @override
  Future<void> deleteAudioBytes(String audioNoteId) {
    return _enqueue<void>(audioNoteId, () async {
      final audioDir = await _resolveAudioDir();
      final safeId = sanitizeAudioNoteId(audioNoteId);
      for (final ext in _knownExtensions) {
        final file =
            File('${audioDir.path}${Platform.pathSeparator}$safeId.$ext');
        if (await file.exists()) {
          await file.delete();
        }
        final tempFile = File('${file.path}.tmp');
        if (await tempFile.exists()) {
          await tempFile.delete();
        }
      }
    });
  }
}
