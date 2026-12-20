import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'audio_storage.dart';

AudioStorage createDefaultAudioStorage() => WebAudioStorage();

/// Browser [AudioStorage] backed by IndexedDB (`noteflow_audio` / `audio`) with
/// an in-memory cache fallback so recorded audio bytes remain available within
/// a session and persist across reloads when IndexedDB is available.
class WebAudioStorage implements AudioStorage {
  WebAudioStorage();

  static const String _dbName = 'noteflow_audio';
  static const int _dbVersion = 1;
  static const String _storeName = 'audio';

  final Map<String, Uint8List> _memoryCache = <String, Uint8List>{};
  Future<web.IDBDatabase?>? _dbFuture;

  Future<web.IDBDatabase?> _openDatabase() {
    return _dbFuture ??= _initDatabase();
  }

  Future<web.IDBDatabase?> _initDatabase() async {
    try {
      final factory = web.window.indexedDB;
      final request = factory.open(_dbName, _dbVersion);
      final completer = Completer<web.IDBDatabase?>();

      request.onupgradeneeded = (web.Event _) {
        final db = request.result as web.IDBDatabase;
        if (!db.objectStoreNames.contains(_storeName)) {
          db.createObjectStore(_storeName);
        }
      }.toJS;

      request.onsuccess = (web.Event _) {
        if (!completer.isCompleted) {
          completer.complete(request.result as web.IDBDatabase);
        }
      }.toJS;

      request.onerror = (web.Event _) {
        if (!completer.isCompleted) {
          completer.complete(null);
        }
      }.toJS;

      request.onblocked = (web.Event _) {
        if (!completer.isCompleted) {
          completer.complete(null);
        }
      }.toJS;

      return await completer.future;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> saveAudioBytes(
    String audioNoteId,
    Uint8List bytes, {
    String mimeType = 'audio/mp4',
  }) async {
    final safeId = sanitizeAudioNoteId(audioNoteId);
    final copy = Uint8List.fromList(bytes);
    _memoryCache[safeId] = copy;

    final db = await _openDatabase();
    if (db == null) {
      return;
    }
    try {
      final tx = db.transaction(_storeName.toJS, 'readwrite');
      final store = tx.objectStore(_storeName);
      final request = store.put(copy.toJS, safeId.toJS);
      final completer = Completer<void>();

      request.onsuccess = (web.Event _) {
        if (!completer.isCompleted) {
          completer.complete();
        }
      }.toJS;
      request.onerror = (web.Event _) {
        if (!completer.isCompleted) {
          completer.complete();
        }
      }.toJS;
      tx.onabort = (web.Event _) {
        if (!completer.isCompleted) {
          completer.complete();
        }
      }.toJS;

      await completer.future;
    } catch (_) {
      // Session in-memory cache already holds the audio bytes.
    }
  }

  @override
  Future<Uint8List?> loadAudioBytes(String audioNoteId) async {
    final safeId = sanitizeAudioNoteId(audioNoteId);
    final cached = _memoryCache[safeId];
    if (cached != null) {
      return Uint8List.fromList(cached);
    }

    final db = await _openDatabase();
    if (db == null) {
      return null;
    }
    try {
      final tx = db.transaction(_storeName.toJS, 'readonly');
      final store = tx.objectStore(_storeName);
      final request = store.get(safeId.toJS);
      final completer = Completer<Uint8List?>();

      request.onsuccess = (web.Event _) {
        if (completer.isCompleted) {
          return;
        }
        final result = request.result;
        if (result == null || result.isUndefinedOrNull) {
          completer.complete(null);
          return;
        }
        if (result.isA<JSUint8Array>()) {
          final bytes = (result as JSUint8Array).toDart;
          completer.complete(Uint8List.fromList(bytes));
          return;
        }
        if (result.isA<JSArrayBuffer>()) {
          final bytes = (result as JSArrayBuffer).toDart.asUint8List();
          completer.complete(Uint8List.fromList(bytes));
          return;
        }
        completer.complete(null);
      }.toJS;
      request.onerror = (web.Event _) {
        if (!completer.isCompleted) {
          completer.complete(null);
        }
      }.toJS;
      tx.onabort = (web.Event _) {
        if (!completer.isCompleted) {
          completer.complete(null);
        }
      }.toJS;

      final loaded = await completer.future;
      if (loaded != null) {
        _memoryCache[safeId] = Uint8List.fromList(loaded);
      }
      return loaded;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> deleteAudioBytes(String audioNoteId) async {
    final safeId = sanitizeAudioNoteId(audioNoteId);
    _memoryCache.remove(safeId);

    final db = await _openDatabase();
    if (db == null) {
      return;
    }
    try {
      final tx = db.transaction(_storeName.toJS, 'readwrite');
      final store = tx.objectStore(_storeName);
      final request = store.delete(safeId.toJS);
      final completer = Completer<void>();

      request.onsuccess = (web.Event _) {
        if (!completer.isCompleted) {
          completer.complete();
        }
      }.toJS;
      request.onerror = (web.Event _) {
        if (!completer.isCompleted) {
          completer.complete();
        }
      }.toJS;
      tx.onabort = (web.Event _) {
        if (!completer.isCompleted) {
          completer.complete();
        }
      }.toJS;

      await completer.future;
    } catch (_) {
      // Already evicted from the in-memory cache.
    }
  }
}
