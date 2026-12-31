import 'dart:async' show unawaited;

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../core/theme/app_theme_tokens.dart';
import '../core/theme/paper_color_resolver.dart';
import '../features/editor/ink/lasso_engine.dart';
import '../features/export/html_export_service.dart'
    show buildCloudAudioStoragePath;
import '../models/models.dart';
import '../storage/audio_storage.dart';
import '../storage/audio_storage_factory.dart';
import '../storage/cloud_reader_sync_service.dart';
import '../storage/drive_sync_service.dart';
import '../storage/image_storage.dart';
import '../storage/image_storage_factory.dart';
import '../storage/in_memory_storage_backend.dart';
import '../storage/notebook_repository.dart';
import '../storage/pdf_storage.dart';
import '../storage/pdf_storage_factory.dart';
import '../storage/storage_backend_factory.dart';

enum LibraryFilterType { all, pinned, folder, tag, trash }

@immutable
class CloudReaderFeedback {
  const CloudReaderFeedback({
    required this.sequence,
    required this.message,
    this.isOfflineOrError = false,
  });

  final int sequence;
  final String message;
  final bool isOfflineOrError;
}

class NoteflowController extends ChangeNotifier {
  NoteflowController({
    required this.repository,
    PdfStorage? pdfStorage,
    AudioStorage? audioStorage,
    ImageStorage? imageStorage,
    DriveSyncService? driveSyncService,
    CloudReaderSyncService? cloudReaderSyncService,
    Uuid? uuid,
  })  : _pdfStorage = pdfStorage ?? createDefaultPdfStorage(),
        _audioStorage = audioStorage ?? createDefaultAudioStorage(),
        _imageStorage = imageStorage ?? createDefaultImageStorage(),
        _uuid = uuid ?? const Uuid() {
    _driveSyncService = driveSyncService ??
        DriveSyncService(
          imageStorage: _imageStorage,
          pdfStorage: _pdfStorage,
          ownsClient: true,
        );
    _driveSyncService.addListener(_onDriveSyncChanged);
    _cloudReaderSyncService = cloudReaderSyncService ??
        CloudReaderSyncService(
          stateBackend: switch (repository) {
            final LocalNotebookRepository localRepo
                when !localRepo.usesCustomBackend ||
                    isPersistentStorageBackend(localRepo.backend) =>
              localRepo.backend,
            _ => InMemoryStorageBackend(),
          },
          audioStorage: _audioStorage,
          imageStorage: _imageStorage,
          pdfStorage: _pdfStorage,
          themeTokensProvider: () => activeThemeTokens,
          folderNameResolver: _resolveFolderNameById,
          notebookLookup: findNotebook,
          ownsClient: true,
        );
    _cloudReaderSyncService.addListener(_onCloudReaderSyncChanged);
  }

  final NotebookRepository repository;
  final PdfStorage _pdfStorage;
  final AudioStorage _audioStorage;
  final ImageStorage _imageStorage;
  late final DriveSyncService _driveSyncService;
  late final CloudReaderSyncService _cloudReaderSyncService;
  final Uuid _uuid;

  PdfStorage get pdfStorage => _pdfStorage;
  AudioStorage get audioStorage => _audioStorage;
  ImageStorage get imageStorage => _imageStorage;
  DriveSyncService get driveSyncService => _driveSyncService;
  CloudReaderSyncService get cloudReaderSyncService => _cloudReaderSyncService;

  final ValueNotifier<CloudReaderFeedback?> cloudReaderFeedbackNotifier =
      ValueNotifier<CloudReaderFeedback?>(null);
  int _cloudFeedbackSeq = 0;

  final Set<String> _dirtyCloudReaderNotebookIds = <String>{};
  bool isNotebookDirtyForCloudReader(String notebookId) =>
      _dirtyCloudReaderNotebookIds.contains(notebookId);
  Set<String> get dirtyCloudReaderNotebookIds =>
      Set<String>.unmodifiable(_dirtyCloudReaderNotebookIds);

  List<Notebook> _notebooks = <Notebook>[];
  List<NoteFolder> _folders = <NoteFolder>[];
  List<SavedElement> _savedElements = <SavedElement>[];
  final List<String> _openNotebookIds = <String>[];
  AppSettings _settings = AppSettings();
  bool _isLoading = false;
  WorkspaceCorruptException? _workspaceLoadError;
  bool _disposed = false;
  bool _isWritingActive = false;
  LibraryFilterType _filterType = LibraryFilterType.all;
  String? _selectedFolderId;
  String? _selectedTag;
  String _searchQuery = '';
  LassoClipboardData? _lassoClipboard;

  LassoClipboardData? get lassoClipboard => _lassoClipboard;
  bool get hasLassoClipboard =>
      _lassoClipboard != null && !_lassoClipboard!.isEmpty;

  void setLassoClipboard(LassoClipboardData? data) {
    if (_disposed) {
      return;
    }
    _lassoClipboard = (data == null || data.isEmpty) ? null : data;
    notifyListeners();
  }

  void incrementLassoClipboardSamePagePaste() {
    final current = _lassoClipboard;
    if (current == null || _disposed) {
      return;
    }
    _lassoClipboard = current.copyWith(
      samePagePasteCount: current.samePagePasteCount + 1,
    );
  }

  bool get isWritingActive => _isWritingActive;

  void setWritingActive(bool active) {
    if (_disposed || _isWritingActive == active) {
      return;
    }
    _isWritingActive = active;
    repository.setWritingActive(active);
    if (active) {
      _driveSyncService.deferPendingSync();
    }
  }

  void notifyWritingActivity() {
    if (_disposed) {
      return;
    }
    repository.notifyWritingActivity();
    _driveSyncService.deferPendingSync();
  }

  List<Notebook> get notebooks => List<Notebook>.unmodifiable(_notebooks);
  List<Notebook> get activeNotebooks => List<Notebook>.unmodifiable(
        _notebooks.where((Notebook n) => !n.isTrashed),
      );
  List<Notebook> get trashedNotebooks {
    final trashed =
        _notebooks.where((Notebook n) => n.isTrashed).toList(growable: false);
    trashed.sort((Notebook a, Notebook b) {
      final aTime = a.deletedAt ?? a.updatedAt;
      final bTime = b.deletedAt ?? b.updatedAt;
      return bTime.compareTo(aTime);
    });
    return List<Notebook>.unmodifiable(trashed);
  }
  int get trashedCount =>
      _notebooks.where((Notebook n) => n.isTrashed).length;
  List<NoteFolder> get folders => List<NoteFolder>.unmodifiable(_folders);
  List<SavedElement> get savedElements =>
      List<SavedElement>.unmodifiable(_savedElements);
  List<String> get elementCategories {
    final cats = <String>{};
    for (final el in _savedElements) {
      cats.add(el.category);
    }
    final sorted = cats.toList()..sort();
    return List<String>.unmodifiable(sorted);
  }
  List<String> get openNotebookIds => List<String>.unmodifiable(_openNotebookIds);
  List<Notebook> get openNotebooks => <Notebook>[
        for (final id in _openNotebookIds)
          if (findNotebook(id) case final Notebook nb when !nb.isTrashed) nb,
      ];
  AppSettings get settings => _settings;
  AppThemeTokens get activeThemeTokens => AppThemeTokens.fromMode(
        _settings.themeMode,
        oledTrueBlack: _settings.oledTrueBlack,
      );
  Brightness get activeBrightness =>
      brightnessForThemeTokens(activeThemeTokens);
  bool get isLoading => _isLoading;
  WorkspaceCorruptException? get workspaceLoadError => _workspaceLoadError;
  bool get hasWorkspaceLoadError => _workspaceLoadError != null;
  bool get isDisposed => _disposed;
  LibraryFilterType get filterType => _filterType;
  String? get selectedFolderId => _selectedFolderId;
  String? get selectedTag => _selectedTag;
  String get searchQuery => _searchQuery;

  void _applySnapshot(WorkspaceSnapshot snapshot) {
    _notebooks = List<Notebook>.from(snapshot.notebooks);
    _folders = List<NoteFolder>.from(snapshot.folders);
    _savedElements = snapshot.savedElements != null
        ? List<SavedElement>.from(snapshot.savedElements!)
        : List<SavedElement>.from(SavedElement.starterElements);
    final purged = _purgeExpiredTrashInternal();
    final validIds = _notebooks
        .where((Notebook n) => !n.isTrashed)
        .map((Notebook n) => n.id)
        .toSet();
    final validTabs = <String>[
      for (final id in snapshot.settings.openNotebookIds)
        if (validIds.contains(id) && !_openNotebookIds.contains(id)) id,
    ];
    _openNotebookIds
      ..clear()
      ..addAll(validTabs);
    final tabsChanged = !listEquals(validTabs, snapshot.settings.openNotebookIds);
    _settings = !tabsChanged
        ? snapshot.settings
        : snapshot.settings.copyWith(openNotebookIds: validTabs);
    if (purged > 0 || tabsChanged) {
      repository.scheduleSave(_currentSnapshot());
    }
  }

  Future<void> initialize() async {
    if (_isLoading) {
      return;
    }
    _isLoading = true;
    if (_workspaceLoadError != null && !_disposed) {
      notifyListeners();
    }
    try {
      await _cloudReaderSyncService.initialize();
      final snapshot = await repository.loadWorkspace();
      _workspaceLoadError = null;
      _applySnapshot(snapshot);
      if (_cloudReaderSyncService.isAuthenticated &&
          _cloudReaderSyncService.pendingQueue.isNotEmpty) {
        unawaited(
          _cloudReaderSyncService.flushPendingQueue(
            notebookLookup: findNotebook,
            folderNameLookup: _resolveFolderNameById,
          ),
        );
      }
    } on WorkspaceCorruptException catch (error) {
      _workspaceLoadError = error;
    } finally {
      _isLoading = false;
      if (!_disposed) {
        notifyListeners();
      }
    }
  }

  Future<void> resetWorkspaceAfterLoadError() async {
    if (_disposed || _isLoading) {
      return;
    }
    _isLoading = true;
    notifyListeners();
    try {
      final snapshot = await repository.resetWorkspace();
      _workspaceLoadError = null;
      _applySnapshot(snapshot);
    } finally {
      _isLoading = false;
      if (!_disposed) {
        notifyListeners();
      }
    }
  }

  WorkspaceSnapshot _currentSnapshot() {
    return WorkspaceSnapshot(
      schemaVersion: 1,
      notebooks: _notebooks,
      folders: _folders,
      settings: _settings,
      savedElements: _savedElements,
    );
  }

  void _persistAndNotify() {
    repository.scheduleSave(_currentSnapshot());
    notifyListeners();
  }

  Notebook createNotebook({
    required String title,
    String? folderId,
    List<String> tags = const <String>[],
    int coverColorValue = 0xFF2F5D8C,
    NotebookCoverStyle coverStyle = NotebookCoverStyle.minimalSolid,
    CanvasMode canvasMode = CanvasMode.fixedPage,
    PageSize pageSize = PageSize.a4,
    PaperTemplate template = PaperTemplate.dotted,
  }) {
    final trimmedTitle = title.trim();
    final safeTitle = trimmedTitle.isEmpty ? 'Untitled Notebook' : trimmedTitle;
    final now = DateTime.now();
    final notebook = Notebook(
      id: _uuid.v4(),
      title: safeTitle,
      folderId: folderId,
      tags: tags,
      pinned: false,
      coverColorValue: coverColorValue,
      coverStyle: coverStyle,
      createdAt: now,
      updatedAt: now,
      pages: <NotePage>[
        NotePage(
          id: _uuid.v4(),
          index: 0,
          canvasMode: canvasMode,
          pageSize: pageSize,
          template: template,
          paperColorValue: activeThemeTokens.paperSurface.toARGB32(),
          layers: <NoteLayer>[
            NoteLayer(
              id: _uuid.v4(),
              name: 'Layer 1',
            ),
          ],
        ),
      ],
    );
    _notebooks.add(notebook);
    _persistAndNotify();
    return notebook;
  }

  Notebook createPdfNotebook({
    required String title,
    required List<NotePage> pages,
    String? folderId,
    List<String> tags = const <String>[],
    int coverColorValue = 0xFF2F5D8C,
    NotebookCoverStyle coverStyle = NotebookCoverStyle.minimalSolid,
  }) {
    final trimmedTitle = title.trim();
    final safeTitle = trimmedTitle.isEmpty ? 'Imported PDF' : trimmedTitle;
    final now = DateTime.now();
    final indexedPages = <NotePage>[
      for (var i = 0; i < pages.length; i++) pages[i].copyWith(index: i),
    ];
    final notebook = Notebook(
      id: _uuid.v4(),
      title: safeTitle,
      folderId: folderId,
      tags: tags,
      pinned: false,
      coverColorValue: coverColorValue,
      coverStyle: coverStyle,
      createdAt: now,
      updatedAt: now,
      pages: indexedPages,
    );
    _notebooks.add(notebook);
    _persistAndNotify();
    return notebook;
  }

  void importNotebook(Notebook notebook) {
    _notebooks.add(notebook);
    _persistAndNotify();
  }

  void _syncOpenTabsToSettings({bool notify = true}) {
    _settings = _settings.copyWith(
      openNotebookIds: List<String>.unmodifiable(_openNotebookIds),
    );
    repository.scheduleSave(_currentSnapshot());
    if (notify) {
      notifyListeners();
    }
  }

  void ensureOpenNotebookTab(String notebookId, {bool notify = true}) {
    final nb = findNotebook(notebookId);
    if (nb == null || nb.isTrashed) {
      return;
    }
    if (_openNotebookIds.contains(notebookId)) {
      return;
    }
    _openNotebookIds.add(notebookId);
    _syncOpenTabsToSettings(notify: notify);
  }

  void closeOpenNotebookTab(String notebookId) {
    if (_openNotebookIds.remove(notebookId)) {
      publishNotebookOnCloseIfDirty(notebookId);
      _syncOpenTabsToSettings();
    }
  }

  void closeOtherOpenNotebookTabs(String keepNotebookId) {
    final closedIds = _openNotebookIds
        .where((String id) => id != keepNotebookId)
        .toList(growable: false);
    final next = _openNotebookIds
        .where((String id) => id == keepNotebookId)
        .toList();
    if (listEquals(next, _openNotebookIds)) {
      return;
    }
    _openNotebookIds
      ..clear()
      ..addAll(next);
    for (final closedId in closedIds) {
      publishNotebookOnCloseIfDirty(closedId);
    }
    _syncOpenTabsToSettings();
  }

  void closeAllOpenNotebookTabs() {
    if (_openNotebookIds.isEmpty) {
      return;
    }
    final closedIds = List<String>.from(_openNotebookIds);
    _openNotebookIds.clear();
    for (final closedId in closedIds) {
      publishNotebookOnCloseIfDirty(closedId);
    }
    _syncOpenTabsToSettings();
  }

  Notebook createExtractedNotebook({
    required String title,
    required List<NotePage> pages,
    String? folderId,
    List<String> tags = const <String>[],
    int coverColorValue = 0xFF2F5D8C,
    NotebookCoverStyle coverStyle = NotebookCoverStyle.minimalSolid,
  }) {
    final trimmedTitle = title.trim();
    final safeTitle = trimmedTitle.isEmpty ? 'Extracted Notebook' : trimmedTitle;
    final now = DateTime.now();
    final indexedPages = <NotePage>[
      for (var i = 0; i < pages.length; i++) pages[i].copyWith(index: i),
    ];
    final notebook = Notebook(
      id: _uuid.v4(),
      title: safeTitle,
      folderId: folderId,
      tags: tags,
      pinned: false,
      coverColorValue: coverColorValue,
      coverStyle: coverStyle,
      createdAt: now,
      updatedAt: now,
      pages: indexedPages,
    );
    _notebooks.add(notebook);
    _openNotebookIds.add(notebook.id);
    _settings = _settings.copyWith(
      openNotebookIds: List<String>.unmodifiable(_openNotebookIds),
    );
    _persistAndNotify();
    return notebook;
  }

  String? _resolveFolderNameById(String? folderId) {
    if (folderId == null) {
      return null;
    }
    for (final folder in _folders) {
      if (folder.id == folderId) {
        return folder.name;
      }
    }
    return null;
  }

  void updateNotebook(Notebook updated) {
    final index = _notebooks.indexWhere((Notebook n) => n.id == updated.id);
    if (index == -1) {
      return;
    }
    _notebooks[index] = updated.copyWith(updatedAt: DateTime.now());
    if (_openNotebookIds.contains(updated.id) && !updated.isTrashed) {
      _dirtyCloudReaderNotebookIds.add(updated.id);
    }
    _driveSyncService.queueNotebookSync(
      updated.id,
      settingsProvider: () => _settings,
      notebookLookup: findNotebook,
      isBusy: () => _isWritingActive,
    );
    _persistAndNotify();
  }

  /// Close-only Cloud Web Reader publish hook: NEVER called during active writing
  /// or timers inside an open editor; atomically consumes the per-notebook
  /// dirty flag and publishes in the background only if modified since last sync.
  void publishNotebookOnCloseIfDirty(String notebookId) {
    if (_disposed) {
      return;
    }
    final wasDirty = _dirtyCloudReaderNotebookIds.remove(notebookId);
    if (!wasDirty) {
      return;
    }
    if (!_cloudReaderSyncService.isAuthenticated ||
        !_cloudReaderSyncService.autoPublishOnClose) {
      return;
    }
    final nb = findNotebook(notebookId);
    if (nb == null || nb.isTrashed) {
      return;
    }
    final folderName = _resolveFolderNameById(nb.folderId);
    final previousHash = _cloudReaderSyncService.lastPublishedHashes[nb.id];
    final nextHash = _cloudReaderSyncService.computeHashForNotebook(
      nb,
      folderName: folderName,
    );
    if (previousHash == nextHash) {
      return;
    }
    unawaited(() async {
      final ok = await _cloudReaderSyncService.publishNotebook(
        nb,
        folderName: folderName,
      );
      if (_disposed) {
        return;
      }
      final title =
          nb.title.trim().isEmpty ? 'Untitled Notebook' : nb.title.trim();
      if (ok) {
        cloudReaderFeedbackNotifier.value = CloudReaderFeedback(
          sequence: ++_cloudFeedbackSeq,
          message: 'Published "$title" to Web Reader',
        );
      } else if (_cloudReaderSyncService.pendingQueue.isNotEmpty) {
        cloudReaderFeedbackNotifier.value = CloudReaderFeedback(
          sequence: ++_cloudFeedbackSeq,
          message: 'Saved locally — queued "$title" for Web Reader retry',
          isOfflineOrError: true,
        );
      }
    }());
  }

  Future<bool> publishAllToCloudReaderNow() async {
    final active = activeNotebooks;
    final ok = await _cloudReaderSyncService.publishAll(
      active,
      folderNameLookup: _resolveFolderNameById,
    );
    if (ok) {
      _dirtyCloudReaderNotebookIds.clear();
    }
    return ok;
  }

  void _syncCloudTrashIfConnected(String notebookId, bool isTrashed) {
    if (_disposed) {
      return;
    }
    if (_cloudReaderSyncService.isAuthenticated ||
        _cloudReaderSyncService.hasRefreshToken ||
        _cloudReaderSyncService.lastPublishedHashes.containsKey(notebookId)) {
      unawaited(_cloudReaderSyncService.syncTrashState(notebookId, isTrashed));
    }
  }

  void _deleteCloudNotebookIfConnected(
    Notebook removed,
    Set<String> stillReferencedAudioIds,
  ) {
    if (_disposed) {
      return;
    }
    final hasCloudState = _cloudReaderSyncService.isAuthenticated ||
        _cloudReaderSyncService.hasRefreshToken ||
        _cloudReaderSyncService.lastPublishedHashes.containsKey(removed.id);
    if (!hasCloudState) {
      return;
    }
    final uid = _cloudReaderSyncService.userId;
    final orphanedPaths = <String>[
      if (uid != null && uid.isNotEmpty)
        for (final note in removed.audioNotes)
          if (!stillReferencedAudioIds.contains(note.id))
            buildCloudAudioStoragePath(
              userId: uid,
              clipId: note.id,
              mimeType: note.mimeType,
            ),
    ];
    unawaited(
      _cloudReaderSyncService.deleteCloudNotebook(
        removed.id,
        clipStoragePaths: orphanedPaths,
      ),
    );
  }

  void _onCloudReaderSyncChanged() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  void _onDriveSyncChanged() {
    final syncedAt = _driveSyncService.status.lastSyncedAt;
    if (syncedAt != null &&
        _driveSyncService.status.state == DriveSyncState.synced &&
        _settings.driveLastSyncAt != syncedAt) {
      _settings = _settings.copyWith(driveLastSyncAt: syncedAt);
      repository.scheduleSave(_currentSnapshot());
    }
    notifyListeners();
  }

  void _cleanupOrphanedPdfIds(Set<String> candidatePdfIds) {
    if (candidatePdfIds.isEmpty) {
      return;
    }
    final stillReferenced = <String>{
      for (final nb in _notebooks)
        for (final p in nb.pages)
          if (p.pdfDocumentId != null) p.pdfDocumentId!,
    };
    for (final pdfId in candidatePdfIds) {
      if (!stillReferenced.contains(pdfId)) {
        unawaited(_pdfStorage.deletePdfBytes(pdfId));
      }
    }
  }

  void _cleanupOrphanedAudioIds(Set<String> candidateAudioIds) {
    if (candidateAudioIds.isEmpty) {
      return;
    }
    final stillReferenced = <String>{
      for (final nb in _notebooks)
        for (final note in nb.audioNotes) note.id,
    };
    for (final audioId in candidateAudioIds) {
      if (!stillReferenced.contains(audioId)) {
        unawaited(_audioStorage.deleteAudioBytes(audioId));
      }
    }
  }

  void cleanupOrphanedImages(Set<String> candidateImageRefIds) {
    if (candidateImageRefIds.isEmpty) {
      return;
    }
    final stillReferenced = <String>{
      for (final nb in _notebooks)
        for (final p in nb.pages)
          for (final img in p.images) img.imageRefId,
    };
    for (final refId in candidateImageRefIds) {
      if (!stillReferenced.contains(refId)) {
        unawaited(_imageStorage.deleteImageBytes(refId));
      }
    }
  }

  /// Moves [notebookId] into Trash (soft delete). Linked assets are kept
  /// intact so restoring recovers everything seamlessly.
  bool moveToTrash(String notebookId, {DateTime? now}) {
    final targetIndex = _notebooks.indexWhere((Notebook n) => n.id == notebookId);
    if (targetIndex == -1 || _notebooks[targetIndex].isTrashed) {
      return false;
    }
    final ts = (now ?? DateTime.now()).toUtc();
    _notebooks[targetIndex] = _notebooks[targetIndex].copyWith(deletedAt: ts);
    _dirtyCloudReaderNotebookIds.remove(notebookId);
    if (_openNotebookIds.remove(notebookId)) {
      _settings = _settings.copyWith(
        openNotebookIds: List<String>.unmodifiable(_openNotebookIds),
      );
    }
    _syncCloudTrashIfConnected(notebookId, true);
    _persistAndNotify();
    return true;
  }

  /// Moves every active notebook in [notebookIds] into Trash in a single batch.
  int bulkMoveToTrash(Set<String> notebookIds, {DateTime? now}) {
    if (notebookIds.isEmpty) {
      return 0;
    }
    final ts = (now ?? DateTime.now()).toUtc();
    final movedIds = <String>[];
    _notebooks = _notebooks.map((Notebook notebook) {
      if (!notebookIds.contains(notebook.id) || notebook.isTrashed) {
        return notebook;
      }
      movedIds.add(notebook.id);
      return notebook.copyWith(deletedAt: ts);
    }).toList();
    if (movedIds.isEmpty) {
      return 0;
    }
    _dirtyCloudReaderNotebookIds.removeAll(movedIds);
    final prevLen = _openNotebookIds.length;
    _openNotebookIds.removeWhere((String id) => notebookIds.contains(id));
    if (_openNotebookIds.length != prevLen) {
      _settings = _settings.copyWith(
        openNotebookIds: List<String>.unmodifiable(_openNotebookIds),
      );
    }
    for (final movedId in movedIds) {
      _syncCloudTrashIfConnected(movedId, true);
    }
    _persistAndNotify();
    return movedIds.length;
  }

  /// Restores [notebookId] from Trash. If its original folder no longer exists,
  /// moves it safely back to unfiled root.
  bool restoreFromTrash(String notebookId) {
    final targetIndex = _notebooks.indexWhere((Notebook n) => n.id == notebookId);
    if (targetIndex == -1 || !_notebooks[targetIndex].isTrashed) {
      return false;
    }
    final existing = _notebooks[targetIndex];
    final folderMissing = existing.folderId != null &&
        !_folders.any((NoteFolder f) => f.id == existing.folderId);
    _notebooks[targetIndex] = existing.copyWith(
      clearDeletedAt: true,
      clearFolderId: folderMissing,
    );
    _syncCloudTrashIfConnected(notebookId, false);
    _persistAndNotify();
    return true;
  }

  /// Permanently removes [notebookId] and cleans up any orphaned PDFs, audio
  /// clips, and images.
  void permanentlyDeleteNotebook(String notebookId) {
    final targetIndex = _notebooks.indexWhere((Notebook n) => n.id == notebookId);
    if (targetIndex == -1) {
      return;
    }
    final removed = _notebooks.removeAt(targetIndex);
    _dirtyCloudReaderNotebookIds.remove(notebookId);
    if (_openNotebookIds.remove(notebookId)) {
      _settings = _settings.copyWith(
        openNotebookIds: List<String>.unmodifiable(_openNotebookIds),
      );
    }
    final candidatePdfIds = removed.pages
        .map((NotePage p) => p.pdfDocumentId)
        .whereType<String>()
        .toSet();
    final candidateAudioIds =
        removed.audioNotes.map((AudioNote a) => a.id).toSet();
    final candidateImageIds = <String>{
      for (final p in removed.pages)
        for (final img in p.images) img.imageRefId,
    };
    final remainingAudioIds = <String>{
      for (final nb in _notebooks)
        for (final a in nb.audioNotes) a.id,
    };
    _cleanupOrphanedPdfIds(candidatePdfIds);
    _cleanupOrphanedAudioIds(candidateAudioIds);
    cleanupOrphanedImages(candidateImageIds);
    _deleteCloudNotebookIfConnected(removed, remainingAudioIds);
    _persistAndNotify();
  }

  /// Permanently deletes all notebooks currently in Trash along with their
  /// orphaned media assets.
  int emptyTrash() {
    final trashedIds = <String>{
      for (final n in _notebooks)
        if (n.isTrashed) n.id,
    };
    if (trashedIds.isEmpty) {
      return 0;
    }
    bulkDeleteNotebooks(trashedIds);
    return trashedIds.length;
  }

  int _purgeExpiredTrashInternal({
    Duration retention = const Duration(days: 30),
    DateTime? now,
  }) {
    final cutoff = (now ?? DateTime.now()).toUtc().subtract(retention);
    final expiredIds = <String>{
      for (final n in _notebooks)
        if (n.deletedAt != null && !n.deletedAt!.toUtc().isAfter(cutoff)) n.id,
    };
    if (expiredIds.isEmpty) {
      return 0;
    }
    _removeNotebooksAndCleanAssets(expiredIds);
    return expiredIds.length;
  }

  /// Permanently purges trashed notebooks older than [retention] (30 days)
  /// along with their orphaned media assets.
  int purgeExpiredTrash({
    Duration retention = const Duration(days: 30),
    DateTime? now,
  }) {
    final purged = _purgeExpiredTrashInternal(retention: retention, now: now);
    if (purged > 0) {
      _persistAndNotify();
    }
    return purged;
  }

  void deleteNotebook(String notebookId) {
    permanentlyDeleteNotebook(notebookId);
  }

  void bulkMoveToFolder(Set<String> notebookIds, String? folderId) {
    if (notebookIds.isEmpty) {
      return;
    }
    final safeFolderId = folderId != null &&
            _folders.any((NoteFolder f) => f.id == folderId)
        ? folderId
        : null;
    if (folderId != null && safeFolderId == null) {
      return;
    }
    final now = DateTime.now();
    var changed = false;
    _notebooks = _notebooks.map((Notebook notebook) {
      if (!notebookIds.contains(notebook.id) ||
          notebook.folderId == safeFolderId) {
        return notebook;
      }
      changed = true;
      return safeFolderId == null
          ? notebook.copyWith(clearFolderId: true, updatedAt: now)
          : notebook.copyWith(folderId: safeFolderId, updatedAt: now);
    }).toList();
    if (changed) {
      _persistAndNotify();
    }
  }

  void bulkAddTags(Set<String> notebookIds, Iterable<String> rawTags) {
    if (notebookIds.isEmpty) {
      return;
    }
    final normalizedToAdd = <String>[];
    final seenLower = <String>{};
    for (final raw in rawTags) {
      final normalized = Notebook.normalizeTag(raw);
      if (normalized.isNotEmpty && seenLower.add(normalized.toLowerCase())) {
        normalizedToAdd.add(normalized);
      }
    }
    if (normalizedToAdd.isEmpty) {
      return;
    }
    final now = DateTime.now();
    var changed = false;
    _notebooks = _notebooks.map((Notebook notebook) {
      if (!notebookIds.contains(notebook.id)) {
        return notebook;
      }
      final existingLower = <String>{
        for (final t in notebook.tags) t.toLowerCase(),
      };
      final nextTags = <String>[...notebook.tags];
      var nbChanged = false;
      for (final tag in normalizedToAdd) {
        if (existingLower.add(tag.toLowerCase())) {
          nextTags.add(tag);
          nbChanged = true;
        }
      }
      if (!nbChanged) {
        return notebook;
      }
      changed = true;
      return notebook.copyWith(tags: nextTags, updatedAt: now);
    }).toList();
    if (changed) {
      _persistAndNotify();
    }
  }

  void bulkRemoveTags(Set<String> notebookIds, Iterable<String> rawTags) {
    if (notebookIds.isEmpty) {
      return;
    }
    final removeLower = <String>{};
    for (final raw in rawTags) {
      final normalized = Notebook.normalizeTag(raw);
      if (normalized.isNotEmpty) {
        removeLower.add(normalized.toLowerCase());
      }
    }
    if (removeLower.isEmpty) {
      return;
    }
    final now = DateTime.now();
    var changed = false;
    _notebooks = _notebooks.map((Notebook notebook) {
      if (!notebookIds.contains(notebook.id)) {
        return notebook;
      }
      final nextTags = notebook.tags
          .where((String t) => !removeLower.contains(t.toLowerCase()))
          .toList();
      if (nextTags.length == notebook.tags.length) {
        return notebook;
      }
      changed = true;
      return notebook.copyWith(tags: nextTags, updatedAt: now);
    }).toList();
    if (changed) {
      _persistAndNotify();
    }
  }

  void bulkSetPinned(Set<String> notebookIds, bool pinned) {
    if (notebookIds.isEmpty) {
      return;
    }
    final now = DateTime.now();
    var changed = false;
    _notebooks = _notebooks.map((Notebook notebook) {
      if (!notebookIds.contains(notebook.id) || notebook.pinned == pinned) {
        return notebook;
      }
      changed = true;
      return notebook.copyWith(pinned: pinned, updatedAt: now);
    }).toList();
    if (changed) {
      _persistAndNotify();
    }
  }

  int _removeNotebooksAndCleanAssets(Set<String> notebookIds) {
    if (notebookIds.isEmpty) {
      return 0;
    }
    final candidatePdfIds = <String>{};
    final candidateAudioIds = <String>{};
    final candidateImageIds = <String>{};
    final removedNotebooks = <Notebook>[];
    final remaining = <Notebook>[];
    for (final notebook in _notebooks) {
      if (notebookIds.contains(notebook.id)) {
        removedNotebooks.add(notebook);
        for (final page in notebook.pages) {
          final pdfId = page.pdfDocumentId;
          if (pdfId != null) {
            candidatePdfIds.add(pdfId);
          }
          for (final img in page.images) {
            candidateImageIds.add(img.imageRefId);
          }
        }
        for (final audioNote in notebook.audioNotes) {
          candidateAudioIds.add(audioNote.id);
        }
      } else {
        remaining.add(notebook);
      }
    }
    if (removedNotebooks.isEmpty) {
      return 0;
    }
    _notebooks = remaining;
    _dirtyCloudReaderNotebookIds.removeAll(
      removedNotebooks.map((Notebook n) => n.id),
    );
    final prevLen = _openNotebookIds.length;
    _openNotebookIds.removeWhere((String id) => notebookIds.contains(id));
    if (_openNotebookIds.length != prevLen) {
      _settings = _settings.copyWith(
        openNotebookIds: List<String>.unmodifiable(_openNotebookIds),
      );
    }
    final remainingAudioIds = <String>{
      for (final nb in _notebooks)
        for (final a in nb.audioNotes) a.id,
    };
    _cleanupOrphanedPdfIds(candidatePdfIds);
    _cleanupOrphanedAudioIds(candidateAudioIds);
    cleanupOrphanedImages(candidateImageIds);
    for (final removed in removedNotebooks) {
      _deleteCloudNotebookIfConnected(removed, remainingAudioIds);
    }
    return removedNotebooks.length;
  }

  void bulkDeleteNotebooks(Set<String> notebookIds) {
    if (_removeNotebooksAndCleanAssets(notebookIds) > 0) {
      _persistAndNotify();
    }
  }

  void togglePinNotebook(String notebookId) {
    final index = _notebooks.indexWhere((Notebook n) => n.id == notebookId);
    if (index == -1) {
      return;
    }
    final existing = _notebooks[index];
    _notebooks[index] = existing.copyWith(
      pinned: !existing.pinned,
      updatedAt: DateTime.now(),
    );
    _persistAndNotify();
  }

  NoteFolder createFolder({
    required String name,
    String? parentId,
    int? colorValue,
  }) {
    final trimmedName = name.trim();
    final safeName = trimmedName.isEmpty ? 'Untitled Folder' : trimmedName;
    final folder = NoteFolder(
      id: _uuid.v4(),
      name: safeName,
      parentId: parentId,
      colorValue: colorValue ?? 0xFF2F5D8C,
    );
    _folders.add(folder);
    _persistAndNotify();
    return folder;
  }

  void renameFolder(String folderId, String newName) {
    final trimmed = newName.trim();
    if (trimmed.isEmpty) {
      return;
    }
    final index = _folders.indexWhere((NoteFolder f) => f.id == folderId);
    if (index == -1) {
      return;
    }
    _folders[index] = _folders[index].copyWith(name: trimmed);
    _persistAndNotify();
  }

  String? _resolveSafeParentId({
    required String deletedFolderId,
    required String childFolderId,
    required String? candidateParentId,
    required Map<String, NoteFolder> folderById,
  }) {
    if (candidateParentId == null ||
        candidateParentId == deletedFolderId ||
        candidateParentId == childFolderId ||
        !folderById.containsKey(candidateParentId)) {
      return null;
    }
    final visited = <String>{deletedFolderId, childFolderId};
    String? cursor = candidateParentId;
    while (cursor != null) {
      if (!visited.add(cursor)) {
        return null;
      }
      cursor = folderById[cursor]?.parentId;
    }
    return candidateParentId;
  }

  void deleteFolder(String folderId) {
    final targetIndex = _folders.indexWhere((NoteFolder f) => f.id == folderId);
    if (targetIndex == -1) {
      return;
    }
    final deletedFolder = _folders[targetIndex];
    final folderById = <String, NoteFolder>{
      for (final folder in _folders) folder.id: folder,
    };

    _folders = _folders
        .where((NoteFolder f) => f.id != folderId)
        .map((NoteFolder folder) {
      if (folder.parentId != folderId) {
        return folder;
      }
      final safeParent = _resolveSafeParentId(
        deletedFolderId: folderId,
        childFolderId: folder.id,
        candidateParentId: deletedFolder.parentId,
        folderById: folderById,
      );
      return safeParent == null
          ? folder.copyWith(clearParentId: true)
          : folder.copyWith(parentId: safeParent);
    }).toList();

    final now = DateTime.now();
    _notebooks = _notebooks.map((Notebook notebook) {
      if (notebook.folderId == folderId) {
        return notebook.copyWith(clearFolderId: true, updatedAt: now);
      }
      return notebook;
    }).toList();

    if (_filterType == LibraryFilterType.folder &&
        _selectedFolderId == folderId) {
      _filterType = LibraryFilterType.all;
      _selectedFolderId = null;
    }

    _persistAndNotify();
  }

  void setThemeMode(AppThemeMode mode) {
    if (_settings.themeMode == mode) {
      return;
    }
    _settings = _settings.copyWith(themeMode: mode);
    _persistAndNotify();
  }

  void setOledTrueBlack(bool enabled) {
    if (_settings.oledTrueBlack == enabled) {
      return;
    }
    _settings = _settings.copyWith(oledTrueBlack: enabled);
    _persistAndNotify();
  }

  void setToolbarDockEdge(ToolbarDockEdge edge) {
    if (_settings.toolbarDockEdge == edge) {
      return;
    }
    _settings = _settings.copyWith(toolbarDockEdge: edge);
    _persistAndNotify();
  }

  void setFloatingToolbarPosition(double x, double y) {
    final oldX = _settings.floatingToolbarX;
    final oldY = _settings.floatingToolbarY;
    if (oldX != null &&
        oldY != null &&
        (oldX - x).abs() <= 0.5 &&
        (oldY - y).abs() <= 0.5) {
      return;
    }
    _settings = _settings.copyWith(
      floatingToolbarX: x,
      floatingToolbarY: y,
    );
    _persistAndNotify();
  }

  void addBrushPreset(BrushPreset preset) {
    final current = _settings.brushPresets;
    if (current.any((BrushPreset p) => p.id == preset.id)) {
      return;
    }
    _settings = _settings.copyWith(
      brushPresets: <BrushPreset>[...current, preset],
    );
    _persistAndNotify();
  }

  BrushPreset saveBrushPresetFromCurrent({
    required String name,
    required StrokeToolType toolType,
    required BrushProfile brushProfile,
    required int colorValue,
    required double baseWidth,
    required double opacity,
    required double smoothing,
    required double pressureCurve,
    required double velocityTaper,
    required double tiltShading,
    required StrokePattern strokePattern,
  }) {
    final trimmed = name.trim();
    final safeName = trimmed.isEmpty
        ? (toolType == StrokeToolType.highlighter
            ? 'Custom Highlighter'
            : 'Custom Brush')
        : trimmed;
    final preset = BrushPreset(
      id: _uuid.v4(),
      name: safeName,
      toolType: toolType == StrokeToolType.highlighter
          ? StrokeToolType.highlighter
          : StrokeToolType.pen,
      brushProfile: toolType == StrokeToolType.highlighter
          ? BrushProfile.highlighter
          : (brushProfile == BrushProfile.highlighter
              ? BrushProfile.ballpoint
              : brushProfile),
      colorValue: colorValue,
      baseWidth: baseWidth.clamp(1.0, 40.0).toDouble(),
      opacity: opacity.clamp(0.15, 1.0).toDouble(),
      smoothing: smoothing.clamp(0.0, 1.0).toDouble(),
      pressureCurve: pressureCurve.clamp(0.3, 2.5).toDouble(),
      velocityTaper: velocityTaper.clamp(0.0, 1.0).toDouble(),
      tiltShading: tiltShading.clamp(0.0, 1.0).toDouble(),
      strokePattern: strokePattern,
    );
    _settings = _settings.copyWith(
      brushPresets: <BrushPreset>[..._settings.brushPresets, preset],
    );
    _persistAndNotify();
    return preset;
  }

  void renameBrushPreset(String presetId, String newName) {
    final trimmed = newName.trim();
    if (trimmed.isEmpty) {
      return;
    }
    var changed = false;
    final next = _settings.brushPresets.map((BrushPreset p) {
      if (p.id != presetId || p.name == trimmed) {
        return p;
      }
      changed = true;
      return p.copyWith(name: trimmed);
    }).toList();
    if (!changed) {
      return;
    }
    _settings = _settings.copyWith(brushPresets: next);
    _persistAndNotify();
  }

  void reorderBrushPreset(int oldIndex, int newIndex) {
    final current = _settings.brushPresets;
    if (oldIndex < 0 || oldIndex >= current.length) {
      return;
    }
    var targetIndex = oldIndex < newIndex ? newIndex - 1 : newIndex;
    targetIndex = targetIndex.clamp(0, current.length - 1);
    if (targetIndex == oldIndex) {
      return;
    }
    final next = List<BrushPreset>.from(current);
    final moved = next.removeAt(oldIndex);
    next.insert(targetIndex, moved);
    _settings = _settings.copyWith(brushPresets: next);
    _persistAndNotify();
  }

  void deleteBrushPreset(String presetId) {
    final next = _settings.brushPresets
        .where((BrushPreset p) => p.id != presetId)
        .toList();
    if (next.length == _settings.brushPresets.length) {
      return;
    }
    _settings = _settings.copyWith(brushPresets: next);
    _persistAndNotify();
  }

  void restoreDefaultBrushPresets() {
    _settings = _settings.copyWith(brushPresets: BrushPreset.defaultPresets);
    _persistAndNotify();
  }

  void setApplePencilOnly(bool enabled) {
    if (_settings.applePencilOnly == enabled) {
      return;
    }
    _settings = _settings.copyWith(applePencilOnly: enabled);
    _persistAndNotify();
  }

  void setPencilDoubleTapAction(ApplePencilGestureAction action) {
    if (_settings.pencilDoubleTapAction == action) {
      return;
    }
    _settings = _settings.copyWith(pencilDoubleTapAction: action);
    _persistAndNotify();
  }

  void setPencilSqueezeAction(ApplePencilGestureAction action) {
    if (_settings.pencilSqueezeAction == action) {
      return;
    }
    _settings = _settings.copyWith(pencilSqueezeAction: action);
    _persistAndNotify();
  }

  void setSmartPdfDarkMode(bool enabled) {
    if (_settings.smartPdfDarkMode == enabled) {
      return;
    }
    _settings = _settings.copyWith(smartPdfDarkMode: enabled);
    _persistAndNotify();
  }

  void setCustomPaletteColors(List<int> colors) {
    if (colors.isEmpty) {
      return;
    }
    _settings = _settings.copyWith(customPaletteColors: colors);
    _persistAndNotify();
  }

  void setToolbarToolOrder(List<String> order) {
    final normalized = ToolbarToolIds.normalizeOrder(order);
    if (listEquals(normalized, _settings.toolbarToolOrder)) {
      return;
    }
    _settings = _settings.copyWith(toolbarToolOrder: normalized);
    _persistAndNotify();
  }

  void setHiddenToolbarTools(List<String> hidden) {
    final normalized = ToolbarToolIds.normalizeHidden(
      hidden,
      order: _settings.toolbarToolOrder,
    );
    if (listEquals(normalized, _settings.hiddenToolbarTools)) {
      return;
    }
    _settings = _settings.copyWith(hiddenToolbarTools: normalized);
    _persistAndNotify();
  }

  void toggleToolbarToolVisibility(String toolId) {
    final currentHidden = List<String>.from(_settings.hiddenToolbarTools);
    if (currentHidden.contains(toolId)) {
      currentHidden.remove(toolId);
    } else {
      final visibleCount = _settings.toolbarToolOrder
          .where((String id) => !currentHidden.contains(id))
          .length;
      if (visibleCount <= 1) {
        return;
      }
      currentHidden.add(toolId);
    }
    setHiddenToolbarTools(currentHidden);
  }

  void resetToolbarCustomization() {
    _settings = _settings.copyWith(
      toolbarToolOrder: ToolbarToolIds.defaultOrder,
      hiddenToolbarTools: const <String>[],
    );
    _persistAndNotify();
  }

  void updateDriveSyncSettings({
    bool? enabled,
    DriveSyncMode? mode,
    bool? includeJsonBackup,
    String? oauthToken,
    bool clearOAuthToken = false,
    String? folderId,
    bool clearFolderId = false,
    String? appsScriptUrl,
    bool clearAppsScriptUrl = false,
    String? appsScriptSecret,
    bool clearAppsScriptSecret = false,
  }) {
    _settings = _settings.copyWith(
      driveSyncEnabled: enabled,
      driveSyncMode: mode,
      driveIncludeJsonBackup: includeJsonBackup,
      driveOAuthToken: oauthToken,
      clearDriveOAuthToken: clearOAuthToken,
      driveFolderId: folderId,
      clearDriveFolderId: clearFolderId,
      driveAppsScriptUrl: appsScriptUrl,
      clearDriveAppsScriptUrl: clearAppsScriptUrl,
      driveAppsScriptSecret: appsScriptSecret,
      clearDriveAppsScriptSecret: clearAppsScriptSecret,
    );
    _persistAndNotify();
  }

  Future<bool> syncAllToDriveNow() async {
    return _driveSyncService.syncNow(
      settings: _settings,
      notebooks: activeNotebooks,
    );
  }

  void setFilterAll() {
    _filterType = LibraryFilterType.all;
    _selectedFolderId = null;
    _selectedTag = null;
    notifyListeners();
  }

  void setFilterPinned() {
    _filterType = LibraryFilterType.pinned;
    _selectedFolderId = null;
    _selectedTag = null;
    notifyListeners();
  }

  void setFilterFolder(String folderId) {
    _filterType = LibraryFilterType.folder;
    _selectedFolderId = folderId;
    _selectedTag = null;
    notifyListeners();
  }

  void setFilterTag(String tag) {
    final normalized = Notebook.normalizeTag(tag);
    if (normalized.isEmpty) {
      setFilterAll();
      return;
    }
    _filterType = LibraryFilterType.tag;
    _selectedTag = normalized;
    _selectedFolderId = null;
    notifyListeners();
  }

  void setFilterTrash() {
    _filterType = LibraryFilterType.trash;
    _selectedFolderId = null;
    _selectedTag = null;
    notifyListeners();
  }

  void setSearchQuery(String query) {
    if (_searchQuery == query) {
      return;
    }
    _searchQuery = query;
    notifyListeners();
  }

  Set<String> _collectDescendantFolderIds(String rootFolderId) {
    final visited = <String>{rootFolderId};
    final stack = <String>[rootFolderId];
    while (stack.isNotEmpty) {
      final currentId = stack.removeLast();
      for (final folder in _folders) {
        if (folder.parentId == currentId && visited.add(folder.id)) {
          stack.add(folder.id);
        }
      }
    }
    return visited;
  }

  List<Notebook> get filteredNotebooks {
    final activePool = _notebooks.where((Notebook n) => !n.isTrashed);
    final Iterable<Notebook> base;
    switch (_filterType) {
      case LibraryFilterType.all:
        base = activePool;
      case LibraryFilterType.pinned:
        base = activePool.where((Notebook n) => n.pinned);
      case LibraryFilterType.folder:
        final folderId = _selectedFolderId;
        if (folderId == null) {
          base = activePool;
        } else {
          final allowedFolders = _collectDescendantFolderIds(folderId);
          base = activePool.where(
            (Notebook n) =>
                n.folderId != null && allowedFolders.contains(n.folderId),
          );
        }
      case LibraryFilterType.tag:
        final selected = _selectedTag?.toLowerCase();
        if (selected == null || selected.isEmpty) {
          base = activePool;
        } else {
          base = activePool.where(
            (Notebook n) => n.tags.any((String tag) {
              final lower = tag.toLowerCase();
              return lower == selected || lower.startsWith('$selected/');
            }),
          );
        }
      case LibraryFilterType.trash:
        base = _notebooks.where((Notebook n) => n.isTrashed);
    }

    final query = _searchQuery.trim().toLowerCase();
    final filtered = query.isEmpty
        ? base.toList()
        : base.where((Notebook n) {
            if (n.title.toLowerCase().contains(query)) {
              return true;
            }
            return n.tags.any((String t) => t.toLowerCase().contains(query));
          }).toList();

    if (_filterType == LibraryFilterType.trash) {
      filtered.sort((Notebook a, Notebook b) {
        final aTime = a.deletedAt ?? a.updatedAt;
        final bTime = b.deletedAt ?? b.updatedAt;
        return bTime.compareTo(aTime);
      });
    } else {
      filtered.sort((Notebook a, Notebook b) {
        if (a.pinned != b.pinned) {
          return a.pinned ? -1 : 1;
        }
        return b.updatedAt.compareTo(a.updatedAt);
      });
    }

    return List<Notebook>.unmodifiable(filtered);
  }

  List<String> get allTags {
    final tags = <String>{};
    for (final notebook in _notebooks) {
      if (!notebook.isTrashed) {
        tags.addAll(notebook.tags);
      }
    }
    final sorted = tags.toList()..sort();
    return List<String>.unmodifiable(sorted);
  }

  Notebook? findNotebook(String id) {
    for (final notebook in _notebooks) {
      if (notebook.id == id) {
        return notebook;
      }
    }
    return null;
  }

  SavedElement saveElementFromStrokes({
    required String name,
    String category = 'Custom',
    required List<Stroke> strokes,
    List<PageTextBox> textBoxes = const <PageTextBox>[],
  }) {
    final trimmedName = name.trim();
    final safeName =
        trimmedName.isEmpty ? 'Element ${_savedElements.length + 1}' : trimmedName;
    final element = SavedElement.fromSelection(
      id: _uuid.v4(),
      name: safeName,
      category: category,
      strokes: strokes,
      textBoxes: textBoxes,
    );
    _savedElements.add(element);
    _persistAndNotify();
    return element;
  }

  void addSavedElement(SavedElement element) {
    if (_savedElements.any((SavedElement e) => e.id == element.id)) {
      return;
    }
    _savedElements.add(element);
    _persistAndNotify();
  }

  bool deleteSavedElement(String elementId) {
    final next = _savedElements
        .where((SavedElement e) => e.id != elementId)
        .toList();
    if (next.length == _savedElements.length) {
      return false;
    }
    _savedElements = next;
    _persistAndNotify();
    return true;
  }

  bool updatePageSearchIndex({
    required String notebookId,
    required String pageId,
    String? indexedOcrText,
    String? indexedOcrSignature,
  }) {
    if (_disposed) {
      return false;
    }
    final nbIdx = _notebooks.indexWhere((Notebook n) => n.id == notebookId);
    if (nbIdx == -1) {
      return false;
    }
    final nb = _notebooks[nbIdx];
    final pageIdx = nb.pages.indexWhere((NotePage p) => p.id == pageId);
    if (pageIdx == -1) {
      return false;
    }
    final page = nb.pages[pageIdx];
    final nextText =
        (indexedOcrText == null || indexedOcrText.isEmpty) ? null : indexedOcrText;
    final nextSig =
        (indexedOcrSignature == null || indexedOcrSignature.isEmpty)
            ? null
            : indexedOcrSignature;
    if (page.indexedOcrText == nextText &&
        page.indexedOcrSignature == nextSig) {
      return false;
    }
    final updatedPage = page.copyWith(
      indexedOcrText: nextText,
      clearIndexedOcrText: nextText == null,
      indexedOcrSignature: nextSig,
      clearIndexedOcrSignature: nextSig == null,
    );
    final updatedPages = List<NotePage>.from(nb.pages);
    updatedPages[pageIdx] = updatedPage;
    _notebooks[nbIdx] = nb.copyWith(pages: updatedPages);
    repository.scheduleSave(_currentSnapshot());
    notifyListeners();
    return true;
  }

  Future<void> flush() async {
    await repository.flush();
    if (DriveSyncService.isConfigured(_settings) &&
        _driveSyncService.pendingNotebookIds.isNotEmpty) {
      unawaited(
        _driveSyncService.flushQueue(
          settings: _settings,
          notebookLookup: findNotebook,
        ),
      );
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _driveSyncService.removeListener(_onDriveSyncChanged);
    _driveSyncService.dispose();
    _cloudReaderSyncService.removeListener(_onCloudReaderSyncChanged);
    _cloudReaderSyncService.dispose();
    cloudReaderFeedbackNotifier.dispose();
    repository.dispose();
    super.dispose();
  }
}
