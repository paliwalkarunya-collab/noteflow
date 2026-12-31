import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../models/models.dart';
import 'storage_backend.dart';
import 'storage_backend_factory.dart';

@immutable
class WorkspaceSnapshot {
  WorkspaceSnapshot({
    this.schemaVersion = 1,
    List<Notebook> notebooks = const <Notebook>[],
    List<NoteFolder> folders = const <NoteFolder>[],
    AppSettings? settings,
    List<SavedElement>? savedElements,
  })  : notebooks = List<Notebook>.unmodifiable(notebooks),
        folders = List<NoteFolder>.unmodifiable(folders),
        settings = settings ?? AppSettings(),
        savedElements = savedElements == null
            ? null
            : List<SavedElement>.unmodifiable(savedElements);

  factory WorkspaceSnapshot.fromJson(Map<String, dynamic> json) {
    final rawNotebooks = json['notebooks'] as List<dynamic>? ?? const <dynamic>[];
    final rawFolders = json['folders'] as List<dynamic>? ?? const <dynamic>[];
    final rawSettings = json['settings'];
    final rawElements = json['savedElements'] as List<dynamic>?;

    return WorkspaceSnapshot(
      schemaVersion: (json['schemaVersion'] as num?)?.toInt() ?? 1,
      notebooks: rawNotebooks
          .map((dynamic e) => Notebook.fromJson(e as Map<String, dynamic>))
          .toList(),
      folders: rawFolders
          .map((dynamic e) => NoteFolder.fromJson(e as Map<String, dynamic>))
          .toList(),
      settings: rawSettings == null
          ? AppSettings()
          : AppSettings.fromJson(rawSettings as Map<String, dynamic>),
      savedElements: rawElements
          ?.map(
            (dynamic e) => SavedElement.fromJson(e as Map<String, dynamic>),
          )
          .toList(),
    );
  }

  final int schemaVersion;
  final List<Notebook> notebooks;
  final List<NoteFolder> folders;
  final AppSettings settings;
  final List<SavedElement>? savedElements;

  WorkspaceSnapshot copyWith({
    int? schemaVersion,
    List<Notebook>? notebooks,
    List<NoteFolder>? folders,
    AppSettings? settings,
    List<SavedElement>? savedElements,
    bool clearSavedElements = false,
  }) {
    return WorkspaceSnapshot(
      schemaVersion: schemaVersion ?? this.schemaVersion,
      notebooks: notebooks ?? this.notebooks,
      folders: folders ?? this.folders,
      settings: settings ?? this.settings,
      savedElements: clearSavedElements
          ? null
          : (savedElements ?? this.savedElements),
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'schemaVersion': schemaVersion,
      'notebooks': notebooks.map((Notebook n) => n.toJson()).toList(),
      'folders': folders.map((NoteFolder f) => f.toJson()).toList(),
      'settings': settings.toJson(),
      if (savedElements != null)
        'savedElements':
            savedElements!.map((SavedElement e) => e.toJson()).toList(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is WorkspaceSnapshot &&
        other.schemaVersion == schemaVersion &&
        listEquals(other.notebooks, notebooks) &&
        listEquals(other.folders, folders) &&
        other.settings == settings &&
        listEquals(other.savedElements, savedElements);
  }

  @override
  int get hashCode => Object.hash(
        schemaVersion,
        Object.hashAll(notebooks),
        Object.hashAll(folders),
        settings,
        savedElements == null ? null : Object.hashAll(savedElements!),
      );
}

class WorkspaceCorruptException implements Exception {
  const WorkspaceCorruptException({
    required this.message,
    required this.storageKey,
    this.backupKey,
    required this.cause,
  });

  final String message;
  final String storageKey;
  final String? backupKey;
  final Object cause;

  @override
  String toString() => 'WorkspaceCorruptException: $message';
}

abstract interface class NotebookRepository {
  Future<WorkspaceSnapshot> loadWorkspace();

  Future<WorkspaceSnapshot> resetWorkspace();

  Future<void> saveWorkspace(WorkspaceSnapshot snapshot);

  void scheduleSave(WorkspaceSnapshot snapshot);

  void setWritingActive(bool active);

  void notifyWritingActivity();

  Future<void> flush();

  void dispose();
}

@immutable
class _DirtyPageEntry {
  const _DirtyPageEntry({
    required this.key,
    required this.page,
  });

  final String key;
  final NotePage page;
}

Map<String, String> _encodeDirtyPagesTask(List<_DirtyPageEntry> entries) {
  final encoded = <String, String>{};
  for (final entry in entries) {
    encoded[entry.key] = jsonEncode(entry.page.toJson());
  }
  return encoded;
}

class _ManifestHeader {
  const _ManifestHeader({
    required this.notebooks,
    required this.folders,
    required this.settings,
    required this.savedElements,
  });

  final List<({Notebook metadata, List<String> pageIds})> notebooks;
  final List<NoteFolder> folders;
  final AppSettings settings;
  final List<SavedElement>? savedElements;
}

String _shortStableHash(String input) {
  final bytes = utf8.encode(input);
  // Four independent 32-bit FNV-1a lanes (JS-safe 53-bit multiply) -> 32 hex chars.
  const seeds = <int>[0x811c9dc5, 0x050c5d1f, 0x1b873593, 0x85ebca6b];
  final buf = StringBuffer();
  for (final seed in seeds) {
    var h = seed;
    for (final b in bytes) {
      h ^= b;
      final lo = h * 0x0193;
      final hi = ((h * 0x0100) & 0xFFFF) * 0x10000;
      h = (lo + hi) & 0xFFFFFFFF;
    }
    buf.write(h.toRadixString(16).padLeft(8, '0'));
  }
  return buf.toString();
}

String _encodeKeyToken(String token) {
  final bytes = utf8.encode(token);
  final buf = StringBuffer();
  for (final b in bytes) {
    // Keep only lowercase ASCII [a-z0-9-] literal so keys stay collision-free
    // even on case-insensitive filesystems (Windows NTFS, default macOS APFS).
    final isSafe =
        (b >= 0x30 && b <= 0x39) ||
        (b >= 0x61 && b <= 0x7A) ||
        b == 0x2D;
    if (isSafe) {
      buf.writeCharCode(b);
    } else {
      buf
        ..write('.')
        ..write(b.toRadixString(16).padLeft(2, '0'));
    }
  }
  final encoded = buf.toString();
  if (encoded.length > 64) {
    return 'h-${_shortStableHash(token)}';
  }
  return encoded;
}

bool _isDecodeError(Object error) =>
    error is FormatException || error is TypeError || error is ArgumentError;

void _validateUniqueIds(List<Notebook> notebooks) {
  final seenNbIds = <String>{};
  for (final nb in notebooks) {
    if (!seenNbIds.add(nb.id)) {
      throw ArgumentError('Duplicate notebook id "${nb.id}" in workspace.');
    }
    final seenPageIds = <String>{};
    for (final p in nb.pages) {
      if (!seenPageIds.add(p.id)) {
        throw ArgumentError(
          'Duplicate page id "${p.id}" in notebook "${nb.id}".',
        );
      }
    }
  }
}

class LocalNotebookRepository implements NotebookRepository {
  LocalNotebookRepository({
    StorageBackend? backend,
    this.debounceDuration = const Duration(milliseconds: 2800),
    this.useIsolateEncoding = !kIsWeb,
    this.isolateStrokeThreshold = 24,
  })  : _backend = backend ?? createDefaultStorageBackend(),
        usesCustomBackend = backend != null;

  /// Legacy monolithic workspace key, retained untouched after migration as a
  /// permanent backup so upgrading users never lose data.
  static const String storageKey = 'noteflow_workspace_v1';
  static const String manifestStorageKey = 'noteflow_workspace_manifest_v2';
  static const String pageStorageKeyPrefix = 'noteflow_page_v2_';
  static const String manifestFormat = 'noteflow-workspace-manifest';
  static const int manifestSchemaVersion = 2;
  static const String corruptedBackupKeyPrefix =
      'noteflow_workspace_corrupt_backup_';

  /// Collision-free, cross-platform storage key for a single page.
  static String pageStorageKey(String notebookId, String pageId) {
    return '$pageStorageKeyPrefix${_encodeKeyToken(notebookId)}__${_encodeKeyToken(pageId)}';
  }

  final StorageBackend _backend;
  StorageBackend get backend => _backend;
  final bool usesCustomBackend;
  final Duration debounceDuration;
  final bool useIsolateEncoding;
  final int isolateStrokeThreshold;

  Timer? _debounceTimer;
  WorkspaceSnapshot? _pendingSnapshot;
  Future<void> _saveQueue = Future<void>.value();
  Future<void>? _inFlightSave;
  bool _writingActive = false;
  bool _disposed = false;
  bool _loadFailed = false;
  String? _lastCorruptedKey;
  String? _lastCorruptedBackupKey;

  bool get isWriteGuarded => _loadFailed;
  String? get lastCorruptedBackupKey => _lastCorruptedBackupKey;

  /// Per-page JSON cache keyed by [pageStorageKey] using [NotePage] identity
  /// so edits serialize and write only changed pages plus the tiny manifest.
  final Map<String, ({NotePage page, String json})> _pageJsonCache =
      <String, ({NotePage page, String json})>{};
  final Set<String> _savedPageKeys = <String>{};

  WorkspaceSnapshot _buildWelcomeWorkspace() {
    final now = DateTime.now();
    return WorkspaceSnapshot(
      schemaVersion: 1,
      notebooks: <Notebook>[
        Notebook(
          id: 'welcome-notebook',
          title: 'Welcome to NoteFlow',
          pinned: true,
          tags: const <String>['#noteflow/getting-started'],
          coverColorValue: 0xFF2F5D8C,
          createdAt: now,
          updatedAt: now,
          pages: <NotePage>[
            NotePage(
              id: 'welcome-page-1',
              index: 0,
              canvasMode: CanvasMode.fixedPage,
              pageSize: PageSize.a4,
              template: PaperTemplate.dotted,
              layers: <NoteLayer>[
                NoteLayer(
                  id: 'welcome-layer-1',
                  name: 'Notes',
                ),
              ],
            ),
          ],
        ),
      ],
      folders: const <NoteFolder>[],
      settings: AppSettings(),
      savedElements: SavedElement.starterElements,
    );
  }

  String _buildCorruptedBackupKey(DateTime now) {
    final stamp = now.toUtc().toIso8601String().replaceAll(RegExp(r'[:.]'), '-');
    return '$corruptedBackupKeyPrefix$stamp';
  }

  String _encodeManifestJson(WorkspaceSnapshot snapshot) {
    final notebooks = <Map<String, dynamic>>[
      for (final nb in snapshot.notebooks)
        <String, dynamic>{
          'id': nb.id,
          'title': nb.title,
          'folderId': nb.folderId,
          'tags': nb.tags,
          'pinned': nb.pinned,
          'coverColorValue': nb.coverColorValue,
          'coverStyle': nb.coverStyle.name,
          'createdAt': nb.createdAt.toIso8601String(),
          'updatedAt': nb.updatedAt.toIso8601String(),
          if (nb.deletedAt != null)
            'deletedAt': nb.deletedAt!.toUtc().toIso8601String(),
          if (nb.audioNotes.isNotEmpty)
            'audioNotes': nb.audioNotes.map((AudioNote a) => a.toJson()).toList(),
          'pageIds': <String>[for (final p in nb.pages) p.id],
        },
    ];
    return jsonEncode(<String, dynamic>{
      'format': manifestFormat,
      'schemaVersion': manifestSchemaVersion,
      'notebooks': notebooks,
      'folders': snapshot.folders.map((NoteFolder f) => f.toJson()).toList(),
      'settings': snapshot.settings.toJson(),
      if (snapshot.savedElements != null)
        'savedElements':
            snapshot.savedElements!.map((SavedElement e) => e.toJson()).toList(),
    });
  }

  _ManifestHeader _decodeManifestHeader(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Expected a JSON object at manifest root.');
    }
    final format = decoded['format'];
    if (format != manifestFormat) {
      throw const FormatException('Unexpected workspace manifest format.');
    }
    final version = (decoded['schemaVersion'] as num?)?.toInt();
    if (version != manifestSchemaVersion) {
      throw FormatException('Unsupported manifest schemaVersion: $version.');
    }
    final rawNotebooks = decoded['notebooks'];
    final rawFolders = decoded['folders'];
    if (rawNotebooks is! List<dynamic> || rawFolders is! List<dynamic>) {
      throw const FormatException('Manifest notebooks/folders must be lists.');
    }
    final rawSettings = decoded['settings'];
    final rawElements = decoded['savedElements'] as List<dynamic>?;

    final notebooks = <({Notebook metadata, List<String> pageIds})>[];
    final seenNotebookIds = <String>{};
    for (final rawEntry in rawNotebooks) {
      final entry = rawEntry as Map<String, dynamic>;
      final id = entry['id'] as String;
      if (!seenNotebookIds.add(id)) {
        throw FormatException('Duplicate notebook id "$id" in manifest.');
      }
      final rawPageIds = entry['pageIds'];
      if (rawPageIds is! List<dynamic>) {
        throw FormatException('Manifest notebook "$id" missing pageIds list.');
      }
      final pageIds = <String>[];
      final seenPageIds = <String>{};
      for (final rawPageId in rawPageIds) {
        final pageId = rawPageId as String;
        if (!seenPageIds.add(pageId)) {
          throw FormatException(
            'Duplicate page id "$pageId" in notebook "$id".',
          );
        }
        pageIds.add(pageId);
      }
      final rawTags = entry['tags'] as List<dynamic>? ?? const <dynamic>[];
      final rawAudioNotes =
          entry['audioNotes'] as List<dynamic>? ?? const <dynamic>[];
      final rawDeletedAt = (entry['deletedAt'] as String?)?.trim();
      final parsedDeletedAt =
          (rawDeletedAt != null && rawDeletedAt.isNotEmpty)
              ? DateTime.tryParse(rawDeletedAt)
              : null;

      notebooks.add((
        metadata: Notebook(
          id: id,
          title: entry['title'] as String,
          folderId: entry['folderId'] as String?,
          tags: rawTags.map((dynamic e) => e as String).toList(),
          pinned: entry['pinned'] as bool? ?? false,
          coverColorValue: (entry['coverColorValue'] as num).toInt(),
          coverStyle: parseNotebookCoverStyle(entry['coverStyle'] as String?),
          createdAt: DateTime.parse(entry['createdAt'] as String),
          updatedAt: DateTime.parse(entry['updatedAt'] as String),
          deletedAt: parsedDeletedAt,
          audioNotes: rawAudioNotes
              .map((dynamic e) => AudioNote.fromJson(e as Map<String, dynamic>))
              .toList(),
        ),
        pageIds: pageIds,
      ));
    }

    return _ManifestHeader(
      notebooks: notebooks,
      folders: rawFolders
          .map((dynamic e) => NoteFolder.fromJson(e as Map<String, dynamic>))
          .toList(),
      settings: rawSettings == null
          ? AppSettings()
          : AppSettings.fromJson(rawSettings as Map<String, dynamic>),
      savedElements: rawElements
          ?.map(
            (dynamic e) => SavedElement.fromJson(e as Map<String, dynamic>),
          )
          .toList(),
    );
  }

  Future<Never> _failCorrupt({
    required String failingKey,
    required String? rawPayload,
    required Object cause,
    required String messagePrefix,
  }) async {
    _loadFailed = true;
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _pendingSnapshot = null;

    String? savedBackupKey;
    if (rawPayload != null) {
      final existingBackupKey = _lastCorruptedBackupKey;
      if (_lastCorruptedKey == failingKey && existingBackupKey != null) {
        try {
          if (await _backend.readString(existingBackupKey) == rawPayload) {
            savedBackupKey = existingBackupKey;
          }
        } catch (_) {
          // Fall through to creating a fresh backup copy.
        }
      }
      if (savedBackupKey == null) {
        final candidateBackupKey = _buildCorruptedBackupKey(DateTime.now());
        try {
          await _backend.writeString(candidateBackupKey, rawPayload);
          savedBackupKey = candidateBackupKey;
          _lastCorruptedKey = failingKey;
          _lastCorruptedBackupKey = candidateBackupKey;
        } catch (_) {
          // Original payload remains untouched at failingKey even if backup fails.
        }
      }
    }

    final backupNote = savedBackupKey != null
        ? ' A backup was saved as "$savedBackupKey".'
        : rawPayload != null
            ? ' Creating a separate backup copy failed, but the original data was left untouched.'
            : '';
    throw WorkspaceCorruptException(
      message: '$messagePrefix$backupNote',
      storageKey: failingKey,
      backupKey: savedBackupKey,
      cause: cause,
    );
  }

  Future<WorkspaceSnapshot> _loadFromManifest(String manifestRaw) async {
    final _ManifestHeader header;
    try {
      if (manifestRaw.trim().isEmpty) {
        throw const FormatException('Workspace manifest is empty.');
      }
      header = _decodeManifestHeader(manifestRaw);
    } catch (error) {
      if (!_isDecodeError(error)) {
        rethrow;
      }
      await _failCorrupt(
        failingKey: manifestStorageKey,
        rawPayload: manifestRaw,
        cause: error,
        messagePrefix:
            'Saved workspace manifest could not be read and was NOT overwritten.',
      );
    }

    final hydratedNotebooks = <Notebook>[];
    final loadedCache = <String, ({NotePage page, String json})>{};
    final loadedKeys = <String>{};

    for (final entry in header.notebooks) {
      final nbId = entry.metadata.id;
      final pages = <NotePage>[];
      for (final pageId in entry.pageIds) {
        final key = pageStorageKey(nbId, pageId);
        final pageRaw = await _backend.readString(key);
        if (pageRaw == null || pageRaw.trim().isEmpty) {
          await _failCorrupt(
            failingKey: key,
            rawPayload: pageRaw,
            cause: FormatException('Missing page data for "$pageId".'),
            messagePrefix:
                'Saved page "$pageId" in notebook "$nbId" is missing and existing data was NOT overwritten.',
          );
        }

        final NotePage page;
        try {
          final decoded = jsonDecode(pageRaw);
          if (decoded is! Map<String, dynamic>) {
            throw const FormatException('Expected a JSON object for page.');
          }
          page = NotePage.fromJson(decoded);
          if (page.id != pageId) {
            throw FormatException(
              'Page id mismatch: expected "$pageId", got "${page.id}".',
            );
          }
        } catch (error) {
          if (!_isDecodeError(error)) {
            rethrow;
          }
          await _failCorrupt(
            failingKey: key,
            rawPayload: pageRaw,
            cause: error,
            messagePrefix:
                'Saved page "$pageId" in notebook "$nbId" could not be read and was NOT overwritten.',
          );
        }

        pages.add(page);
        loadedCache[key] = (page: page, json: pageRaw);
        loadedKeys.add(key);
      }

      hydratedNotebooks.add(entry.metadata.copyWith(pages: pages));
    }

    _pageJsonCache
      ..clear()
      ..addAll(loadedCache);
    _savedPageKeys
      ..clear()
      ..addAll(loadedKeys);
    _loadFailed = false;
    _lastCorruptedKey = null;
    _lastCorruptedBackupKey = null;

    return WorkspaceSnapshot(
      schemaVersion: 1,
      notebooks: hydratedNotebooks,
      folders: header.folders,
      settings: header.settings,
      savedElements: header.savedElements,
    );
  }

  Future<WorkspaceSnapshot> _migrateFromLegacy(String legacyRaw) async {
    final WorkspaceSnapshot legacy;
    try {
      if (legacyRaw.trim().isEmpty) {
        throw const FormatException('Legacy workspace file is empty.');
      }
      final decoded = jsonDecode(legacyRaw);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Expected a JSON object at workspace root.');
      }
      legacy = WorkspaceSnapshot.fromJson(decoded);
      _validateUniqueIds(legacy.notebooks);
    } catch (error) {
      if (!_isDecodeError(error)) {
        rethrow;
      }
      await _failCorrupt(
        failingKey: storageKey,
        rawPayload: legacyRaw,
        cause: error,
        messagePrefix:
            'Saved workspace data could not be read and was NOT overwritten.',
      );
    }

    final pageEntries = <_DirtyPageEntry>[];
    final nextCache = <String, ({NotePage page, String json})>{};
    final nextKeys = <String>{};
    for (final nb in legacy.notebooks) {
      for (final page in nb.pages) {
        final key = pageStorageKey(nb.id, page.id);
        pageEntries.add(_DirtyPageEntry(key: key, page: page));
        nextKeys.add(key);
      }
    }

    final shouldOffload =
        useIsolateEncoding &&
        _countDirtyStrokes(pageEntries) >= isolateStrokeThreshold;
    final encodedPages = shouldOffload
        ? await compute(_encodeDirtyPagesTask, pageEntries)
        : _encodeDirtyPagesTask(pageEntries);
    final manifestJson = _encodeManifestJson(legacy);

    var wroteManifest = false;
    try {
      // Write all per-page files before the manifest so a crash never exposes
      // a manifest referencing missing page files.
      for (final entry in encodedPages.entries) {
        await _backend.writeString(entry.key, entry.value);
      }
      await _backend.writeString(manifestStorageKey, manifestJson);
      wroteManifest = true;

      // Read back and verify manifest + every migrated page before switchover.
      final verifyManifestRaw = await _backend.readString(manifestStorageKey);
      if (verifyManifestRaw == null || verifyManifestRaw.trim().isEmpty) {
        throw const FormatException('Migrated manifest could not be read back.');
      }
      final verifiedHeader = _decodeManifestHeader(verifyManifestRaw);
      if (verifiedHeader.notebooks.length != legacy.notebooks.length) {
        throw const FormatException('Migrated notebook count mismatch.');
      }
      for (var i = 0; i < legacy.notebooks.length; i++) {
        final expectedNb = legacy.notebooks[i];
        final verifiedNb = verifiedHeader.notebooks[i];
        if (verifiedNb.metadata.id != expectedNb.id ||
            verifiedNb.pageIds.length != expectedNb.pages.length) {
          throw FormatException(
            'Migrated metadata mismatch for notebook "${expectedNb.id}".',
          );
        }
        for (var j = 0; j < expectedNb.pages.length; j++) {
          final expectedPage = expectedNb.pages[j];
          if (verifiedNb.pageIds[j] != expectedPage.id) {
            throw FormatException(
              'Migrated page order mismatch in notebook "${expectedNb.id}".',
            );
          }
          final key = pageStorageKey(expectedNb.id, expectedPage.id);
          final verifyPageRaw = await _backend.readString(key);
          if (verifyPageRaw == null || verifyPageRaw.trim().isEmpty) {
            throw FormatException(
              'Migrated page "${expectedPage.id}" could not be read back.',
            );
          }
          final decodedPage = NotePage.fromJson(
            jsonDecode(verifyPageRaw) as Map<String, dynamic>,
          );
          if (decodedPage != expectedPage) {
            throw FormatException(
              'Migrated page "${expectedPage.id}" failed integrity check.',
            );
          }
          nextCache[key] = (page: expectedPage, json: verifyPageRaw);
        }
      }
    } catch (error) {
      if (wroteManifest) {
        try {
          await _backend.deleteKey(manifestStorageKey);
        } catch (_) {
          // Best-effort rollback so next launch retries migration from storageKey.
        }
      }
      await _failCorrupt(
        failingKey: storageKey,
        rawPayload: legacyRaw,
        cause: error,
        messagePrefix:
            'Failed to migrate saved workspace to per-page storage. Original legacy data was NOT overwritten.',
      );
    }

    // Legacy monolithic file at storageKey stays untouched as backup.
    _pageJsonCache
      ..clear()
      ..addAll(nextCache);
    _savedPageKeys
      ..clear()
      ..addAll(nextKeys);
    _loadFailed = false;
    _lastCorruptedKey = null;
    _lastCorruptedBackupKey = null;
    return legacy;
  }

  Future<WorkspaceSnapshot> _seedAndPersistWelcomeWorkspace({
    required bool bypassGuard,
  }) async {
    final welcome = _buildWelcomeWorkspace();
    await _saveWorkspaceInternal(
      welcome,
      bypassGuard: bypassGuard,
      cleanupOrphans: bypassGuard,
    );
    return welcome;
  }

  @override
  Future<WorkspaceSnapshot> resetWorkspace() async {
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _pendingSnapshot = null;
    if (_loadFailed) {
      // Preserve any existing starter welcome page before replacing it.
      final welcomePageKey = pageStorageKey('welcome-notebook', 'welcome-page-1');
      try {
        final existingWelcomePage = await _backend.readString(welcomePageKey);
        if (existingWelcomePage != null &&
            existingWelcomePage.trim().isNotEmpty) {
          final backupKey =
              '${_buildCorruptedBackupKey(DateTime.now())}_welcome_page';
          await _backend.writeString(backupKey, existingWelcomePage);
        }
      } catch (_) {
        // Best-effort backup; user explicitly confirmed reset.
      }
    }
    final welcome = await _seedAndPersistWelcomeWorkspace(bypassGuard: true);
    _loadFailed = false;
    _lastCorruptedKey = null;
    _lastCorruptedBackupKey = null;
    return welcome;
  }

  @override
  Future<WorkspaceSnapshot> loadWorkspace() async {
    final manifestRaw = await _backend.readString(manifestStorageKey);
    if (manifestRaw != null) {
      return _loadFromManifest(manifestRaw);
    }

    final legacyRaw = await _backend.readString(storageKey);
    if (legacyRaw != null) {
      return _migrateFromLegacy(legacyRaw);
    }

    _loadFailed = false;
    return _seedAndPersistWelcomeWorkspace(bypassGuard: false);
  }

  int _countDirtyStrokes(List<_DirtyPageEntry> dirtyPages) {
    var count = 0;
    for (final entry in dirtyPages) {
      for (final layer in entry.page.layers) {
        count += layer.strokes.length;
      }
    }
    return count;
  }

  void _startDebounceTimer() {
    _debounceTimer?.cancel();
    _debounceTimer = Timer(debounceDuration, () {
      _debounceTimer = null;
      if (_writingActive || _disposed) {
        return;
      }
      unawaited(flush());
    });
  }

  @override
  void setWritingActive(bool active) {
    if (_disposed || _writingActive == active) {
      return;
    }
    _writingActive = active;
    if (active) {
      _debounceTimer?.cancel();
      _debounceTimer = null;
    } else if (_pendingSnapshot != null) {
      _startDebounceTimer();
    }
  }

  @override
  void notifyWritingActivity() {
    if (_disposed || _writingActive || _pendingSnapshot == null) {
      return;
    }
    _startDebounceTimer();
  }

  @override
  Future<void> saveWorkspace(WorkspaceSnapshot snapshot) {
    return _saveWorkspaceInternal(snapshot, bypassGuard: false);
  }

  Future<void> _saveWorkspaceInternal(
    WorkspaceSnapshot snapshot, {
    required bool bypassGuard,
    bool cleanupOrphans = true,
  }) {
    if (_loadFailed && !bypassGuard) {
      return Future<void>.error(
        StateError(
          'Refusing to overwrite "$manifestStorageKey" after workspace load failure. '
          'Call resetWorkspace() to explicitly recover.',
        ),
      );
    }

    void assertWriteAllowed() {
      if (_loadFailed && !bypassGuard) {
        throw StateError(
          'Refusing to overwrite "$manifestStorageKey" after workspace load failure. '
          'Call resetWorkspace() to explicitly recover.',
        );
      }
    }

    try {
      _validateUniqueIds(snapshot.notebooks);
    } on ArgumentError catch (error) {
      return Future<void>.error(error);
    }

    final manifestJson = _encodeManifestJson(snapshot);

    late final Future<void> tracked;
    tracked = _saveQueue.catchError((Object _) {}).then((_) async {
      assertWriteAllowed();

      // Compute dirty pages inside the queue so each save diffs against the
      // cache state committed by the save immediately before it.
      final livePageKeys = <String>{};
      final dirtyPages = <_DirtyPageEntry>[];
      final snapshotPagesByKey = <String, NotePage>{};
      for (final nb in snapshot.notebooks) {
        for (final page in nb.pages) {
          final key = pageStorageKey(nb.id, page.id);
          livePageKeys.add(key);
          snapshotPagesByKey[key] = page;
          final cached = _pageJsonCache[key];
          final isClean =
              !bypassGuard &&
              cached != null &&
              identical(cached.page, page) &&
              _savedPageKeys.contains(key);
          if (!isClean) {
            dirtyPages.add(_DirtyPageEntry(key: key, page: page));
          }
        }
      }

      final dirtyStrokes = _countDirtyStrokes(dirtyPages);
      final shouldOffload =
          useIsolateEncoding && dirtyStrokes >= isolateStrokeThreshold;
      final encodedDirty = shouldOffload
          ? await compute(_encodeDirtyPagesTask, dirtyPages)
          : _encodeDirtyPagesTask(dirtyPages);
      assertWriteAllowed();

      for (final entry in encodedDirty.entries) {
        final cached = _pageJsonCache[entry.key];
        final unchangedOnDisk =
            !bypassGuard &&
            cached != null &&
            cached.json == entry.value &&
            _savedPageKeys.contains(entry.key);
        if (unchangedOnDisk) {
          continue;
        }
        await _backend.writeString(entry.key, entry.value);
      }

      // Always persist the tiny manifest after dirty pages so explicit saves
      // and retries remain durable while untouched page files stay skipped.
      await _backend.writeString(manifestStorageKey, manifestJson);

      final orphanKeys = cleanupOrphans
          ? _savedPageKeys.difference(livePageKeys)
          : const <String>{};
      for (final orphanKey in orphanKeys) {
        try {
          await _backend.deleteKey(orphanKey);
        } catch (_) {
          // Best-effort cleanup; manifest no longer references orphanKey.
        }
      }

      if (bypassGuard) {
        _pageJsonCache.clear();
      } else {
        _pageJsonCache.removeWhere((String k, _) => !livePageKeys.contains(k));
      }
      for (final entry in encodedDirty.entries) {
        final page = snapshotPagesByKey[entry.key];
        if (page != null) {
          _pageJsonCache[entry.key] = (page: page, json: entry.value);
        }
      }
      _savedPageKeys
        ..clear()
        ..addAll(livePageKeys);
    }).whenComplete(() {
      if (identical(_inFlightSave, tracked)) {
        _inFlightSave = null;
      }
    });

    _saveQueue = tracked;
    _inFlightSave = tracked;
    return tracked;
  }

  @override
  void scheduleSave(WorkspaceSnapshot snapshot) {
    if (_disposed || _loadFailed) {
      return;
    }
    _pendingSnapshot = snapshot;
    if (_writingActive) {
      _debounceTimer?.cancel();
      _debounceTimer = null;
      return;
    }
    _startDebounceTimer();
  }

  @override
  Future<void> flush() async {
    _debounceTimer?.cancel();
    _debounceTimer = null;
    if (_loadFailed) {
      return;
    }

    while (true) {
      final inFlight = _inFlightSave;
      if (inFlight != null) {
        await inFlight;
        continue;
      }
      final snapshot = _pendingSnapshot;
      if (snapshot == null) {
        return;
      }
      _pendingSnapshot = null;
      try {
        await saveWorkspace(snapshot);
      } catch (_) {
        _pendingSnapshot ??= snapshot;
        rethrow;
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _debounceTimer?.cancel();
    _debounceTimer = null;
  }
}
