import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import 'image_storage.dart';

ImageStorage createDefaultImageStorage() => IoImageStorage();

/// Disk-backed [ImageStorage] storing raw image bytes under
/// `<documents>/noteflow/images/<safeId>.bin`.
class IoImageStorage implements ImageStorage {
  IoImageStorage({
    Future<Directory> Function()? directoryProvider,
  }) : _directoryProvider =
            directoryProvider ?? getApplicationDocumentsDirectory;

  final Future<Directory> Function() _directoryProvider;
  final Map<String, Future<void>> _keyQueues = <String, Future<void>>{};

  Future<File> _resolveFile(String imageRefId) async {
    final baseDir = await _directoryProvider();
    final imagesDir = Directory(
      '${baseDir.path}${Platform.pathSeparator}noteflow${Platform.pathSeparator}images',
    );
    if (!await imagesDir.exists()) {
      await imagesDir.create(recursive: true);
    }
    final safeId = sanitizeImageRefId(imageRefId);
    return File('${imagesDir.path}${Platform.pathSeparator}$safeId.bin');
  }

  Future<T> _enqueue<T>(String imageRefId, Future<T> Function() action) {
    final safeId = sanitizeImageRefId(imageRefId);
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
  Future<void> saveImageBytes(String imageRefId, Uint8List bytes) {
    return _enqueue<void>(imageRefId, () async {
      final file = await _resolveFile(imageRefId);
      final tempFile = File('${file.path}.tmp');
      await tempFile.writeAsBytes(bytes, flush: true);
      if (Platform.isWindows && await file.exists()) {
        await file.delete();
      }
      await tempFile.rename(file.path);
    });
  }

  @override
  Future<Uint8List?> loadImageBytes(String imageRefId) {
    return _enqueue<Uint8List?>(imageRefId, () async {
      final file = await _resolveFile(imageRefId);
      if (!await file.exists()) {
        return null;
      }
      return file.readAsBytes();
    });
  }

  @override
  Future<void> deleteImageBytes(String imageRefId) {
    return _enqueue<void>(imageRefId, () async {
      final file = await _resolveFile(imageRefId);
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
