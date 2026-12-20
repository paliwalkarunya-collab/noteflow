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

  Future<void> flush();

  void dispose();
}

class LocalNotebookRepository implements NotebookRepository {
  LocalNotebookRepository({
    StorageBackend? backend,
    this.debounceDuration = const Duration(milliseconds: 400),
  }) : _backend = backend ?? createDefaultStorageBackend();

  static const String storageKey = 'noteflow_workspace_v1';

  final StorageBackend _backend;
  final Duration debounceDuration;

  Timer? _debounceTimer;
  WorkspaceSnapshot? _pendingSnapshot;
  Future<void> _saveQueue = Future<void>.value();
  Future<void>? _inFlightSave;
  bool _disposed = false;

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

  @override
  Future<void> saveWorkspace(WorkspaceSnapshot snapshot) {
    final encoded = jsonEncode(snapshot.toJson());
    late final Future<void> tracked;
    tracked = _saveQueue.catchError((Object _) {}).then((_) async {
      await _backend.writeString(storageKey, encoded);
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
    if (_disposed) {
      return;
    }
    _pendingSnapshot = snapshot;
    _debounceTimer?.cancel();
    _debounceTimer = Timer(debounceDuration, () {
      _debounceTimer = null;
      unawaited(flush());
    });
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
