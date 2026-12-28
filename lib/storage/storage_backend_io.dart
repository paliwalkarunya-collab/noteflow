import 'dart:async';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'storage_backend.dart';

StorageBackend createDefaultStorageBackend() => IoStorageBackend();

bool isPersistentStorageBackend(StorageBackend backend) =>
    backend is IoStorageBackend;

class IoStorageBackend implements StorageBackend {
  IoStorageBackend({
    Future<Directory> Function()? directoryProvider,
  }) : _directoryProvider =
            directoryProvider ?? getApplicationDocumentsDirectory;

  final Future<Directory> Function() _directoryProvider;
  final Map<String, Future<void>> _keyQueues = <String, Future<void>>{};
  int _tempSeq = 0;

  String _sanitizeKey(String key) {
    final sanitized = key.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    return sanitized.isEmpty ? 'default' : sanitized;
  }

  Future<File> _resolveFile(String key) async {
    final baseDir = await _directoryProvider();
    final storageDir = Directory('${baseDir.path}${Platform.pathSeparator}noteflow');
    if (!await storageDir.exists()) {
      await storageDir.create(recursive: true);
    }
    final safeKey = _sanitizeKey(key);
    return File('${storageDir.path}${Platform.pathSeparator}$safeKey.json');
  }

  Future<T> _enqueue<T>(String key, Future<T> Function() action) {
    final safeKey = _sanitizeKey(key);
    final previous = _keyQueues[safeKey] ?? Future<void>.value();
    final completer = Completer<T>();

    late final Future<void> current;
    current = previous.catchError((Object _) {}).then((_) async {
      try {
        final result = await action();
        completer.complete(result);
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      } finally {
        if (identical(_keyQueues[safeKey], current)) {
          _keyQueues.remove(safeKey);
        }
      }
    });

    _keyQueues[safeKey] = current;
    return completer.future;
  }

  @override
  Future<String?> readString(String key) {
    return _enqueue<String?>(key, () async {
      final file = await _resolveFile(key);
      if (!await file.exists()) {
        return null;
      }
      return file.readAsString();
    });
  }

  @override
  Future<void> writeString(String key, String value) {
    return _enqueue<void>(key, () async {
      final file = await _resolveFile(key);
      final tempFile = File('${file.path}.${_tempSeq++}.tmp');
      try {
        await tempFile.writeAsString(value, flush: true);
        if (Platform.isWindows) {
          try {
            await tempFile.rename(file.path);
          } on FileSystemException {
            // Windows AV/indexers can briefly hold a handle on newly flushed
            // temp files (ERROR_SHARING_VIOLATION / 32); fall back in-place.
            await file.writeAsString(value, flush: true);
          }
        } else {
          await tempFile.rename(file.path);
        }
      } finally {
        try {
          if (await tempFile.exists()) {
            await tempFile.delete();
          }
        } on FileSystemException {
          // Best-effort cleanup of stale temp file.
        }
      }
    });
  }

  @override
  Future<void> deleteKey(String key) {
    return _enqueue<void>(key, () async {
      final file = await _resolveFile(key);
      if (await file.exists()) {
        await file.delete();
      }
      final tempFile = File('${file.path}.tmp');
      if (await tempFile.exists()) {
        await tempFile.delete();
      }
    });
  }
}
