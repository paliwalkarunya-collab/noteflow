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

abstract interface class NotebookRepository {
  Future<WorkspaceSnapshot> loadWorkspace();

  Future<void> saveWorkspace(WorkspaceSnapshot snapshot);

  void scheduleSave(WorkspaceSnapshot snapshot);

  void setWritingActive(bool active);

  void notifyWritingActivity();

  Future<void> flush();

  void dispose();
}

@immutable
class _EncodeWorkspaceRequest {
  const _EncodeWorkspaceRequest({
    required this.schemaVersion,
    required this.notebookIds,
    required this.dirtyNotebooks,
    required this.cachedNotebookJson,
    required this.folders,
    required this.settings,
    required this.savedElements,
  });

  final int schemaVersion;
  final List<String> notebookIds;
  final List<Notebook> dirtyNotebooks;
  final Map<String, String> cachedNotebookJson;
  final List<NoteFolder> folders;
  final AppSettings settings;
  final List<SavedElement>? savedElements;
}

class _EncodeWorkspaceResult {
  const _EncodeWorkspaceResult({
    required this.encoded,
    required this.encodedDirty,
  });

  final String encoded;
  final Map<String, String> encodedDirty;
}

_EncodeWorkspaceResult _encodeWorkspaceTask(_EncodeWorkspaceRequest request) {
  final encodedDirty = <String, String>{};
  for (final nb in request.dirtyNotebooks) {
    encodedDirty[nb.id] = jsonEncode(nb.toJson());
  }

  final buffer = StringBuffer()
    ..write('{"schemaVersion":')
    ..write(request.schemaVersion)
    ..write(',"notebooks":[');
  for (var i = 0; i < request.notebookIds.length; i++) {
    if (i > 0) {
      buffer.write(',');
    }
    final id = request.notebookIds[i];
    final json = encodedDirty[id] ?? request.cachedNotebookJson[id] ?? '{}';
    buffer.write(json);
  }
  buffer
    ..write('],"folders":')
    ..write(
      jsonEncode(
        request.folders.map((NoteFolder f) => f.toJson()).toList(),
      ),
    )
    ..write(',"settings":')
    ..write(jsonEncode(request.settings.toJson()));
  if (request.savedElements != null) {
    buffer
      ..write(',"savedElements":')
      ..write(
        jsonEncode(
          request.savedElements!.map((SavedElement e) => e.toJson()).toList(),
        ),
      );
  }
  buffer.write('}');

  return _EncodeWorkspaceResult(
    encoded: buffer.toString(),
    encodedDirty: encodedDirty,
  );
}

class LocalNotebookRepository implements NotebookRepository {
  LocalNotebookRepository({
    StorageBackend? backend,
    this.debounceDuration = const Duration(milliseconds: 2800),
    this.useIsolateEncoding = !kIsWeb,
    this.isolateStrokeThreshold = 24,
  })  : _backend = backend ?? createDefaultStorageBackend(),
        usesCustomBackend = backend != null;

  static const String storageKey = 'noteflow_workspace_v1';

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

  /// Caches encoded JSON per notebook ID keyed by [Notebook] reference identity
  /// so edits never re-serialize unrelated notebooks.
  final Map<String, ({Notebook notebook, String json})> _notebookJsonCache =
      <String, ({Notebook notebook, String json})>{};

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

  Future<WorkspaceSnapshot> _seedAndPersistWelcomeWorkspace() async {
    final welcome = _buildWelcomeWorkspace();
    await saveWorkspace(welcome);
    return welcome;
  }

  @override
  Future<WorkspaceSnapshot> loadWorkspace() async {
    final raw = await _backend.readString(storageKey);
    if (raw == null || raw.trim().isEmpty) {
      return _seedAndPersistWelcomeWorkspace();
    }

    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return WorkspaceSnapshot.fromJson(decoded);
      }
    } on FormatException {
      // Recover below by re-seeding the welcome workspace.
    } on TypeError {
      // Recover below by re-seeding the welcome workspace.
    } on ArgumentError {
      // Recover below by re-seeding the welcome workspace.
    }
    return _seedAndPersistWelcomeWorkspace();
  }

  int _countDirtyStrokes(List<Notebook> dirtyNotebooks) {
    var count = 0;
    for (final nb in dirtyNotebooks) {
      for (final page in nb.pages) {
        for (final layer in page.layers) {
          count += layer.strokes.length;
        }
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
    final notebookIds = <String>[];
    final dirtyNotebooks = <Notebook>[];
    final cachedNotebookJson = <String, String>{};
    for (final nb in snapshot.notebooks) {
      notebookIds.add(nb.id);
      final cached = _notebookJsonCache[nb.id];
      if (cached != null && identical(cached.notebook, nb)) {
        cachedNotebookJson[nb.id] = cached.json;
      } else {
        dirtyNotebooks.add(nb);
      }
    }
    final request = _EncodeWorkspaceRequest(
      schemaVersion: snapshot.schemaVersion,
      notebookIds: notebookIds,
      dirtyNotebooks: dirtyNotebooks,
      cachedNotebookJson: cachedNotebookJson,
      folders: snapshot.folders,
      settings: snapshot.settings,
      savedElements: snapshot.savedElements,
    );
    final dirtyStrokes = _countDirtyStrokes(dirtyNotebooks);
    final shouldOffload =
        useIsolateEncoding && dirtyStrokes >= isolateStrokeThreshold;

    void commitCache(_EncodeWorkspaceResult result) {
      final liveIds = notebookIds.toSet();
      _notebookJsonCache.removeWhere((String id, _) => !liveIds.contains(id));
      for (final nb in dirtyNotebooks) {
        final json = result.encodedDirty[nb.id];
        if (json != null) {
          _notebookJsonCache[nb.id] = (notebook: nb, json: json);
        }
      }
    }

    late final Future<void> tracked;
    if (shouldOffload) {
      tracked = _saveQueue.catchError((Object _) {}).then((_) async {
        final result = await compute(_encodeWorkspaceTask, request);
        commitCache(result);
        await _backend.writeString(storageKey, result.encoded);
      }).whenComplete(() {
        if (identical(_inFlightSave, tracked)) {
          _inFlightSave = null;
        }
      });
    } else {
      final result = _encodeWorkspaceTask(request);
      commitCache(result);
      tracked = _saveQueue.catchError((Object _) {}).then((_) async {
        await _backend.writeString(storageKey, result.encoded);
      }).whenComplete(() {
        if (identical(_inFlightSave, tracked)) {
          _inFlightSave = null;
        }
      });
    }
    _saveQueue = tracked;
    _inFlightSave = tracked;
    return tracked;
  }

  @override
  void scheduleSave(WorkspaceSnapshot snapshot) {
    if (_disposed) {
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
