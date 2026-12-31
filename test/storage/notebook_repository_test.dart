import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:noteflow/core/theme/app_theme_tokens.dart';
import 'package:noteflow/models/models.dart';
import 'package:noteflow/state/noteflow_controller.dart';
import 'package:noteflow/storage/in_memory_storage_backend.dart';
import 'package:noteflow/storage/notebook_repository.dart';
import 'package:noteflow/storage/storage_backend.dart';
import 'package:noteflow/storage/storage_backend_io.dart';

class _ControlledWriteBackend implements StorageBackend {
  final Map<String, String> _store = <String, String>{};
  final List<Completer<void>> pendingWrites = <Completer<void>>[];
  int writeCount = 0;

  @override
  Future<String?> readString(String key) async => _store[key];

  @override
  Future<void> writeString(String key, String value) async {
    writeCount++;
    final gate = Completer<void>();
    pendingWrites.add(gate);
    await gate.future;
    _store[key] = value;
  }

  @override
  Future<void> deleteKey(String key) async {
    _store.remove(key);
  }

  String? rawValue(String key) => _store[key];
}

class _FailingWriteBackend implements StorageBackend {
  _FailingWriteBackend(this._store);

  final Map<String, String> _store;
  bool failNextStorageKeyWrite = false;
  int writeCount = 0;

  @override
  Future<String?> readString(String key) async => _store[key];

  @override
  Future<void> writeString(String key, String value) async {
    writeCount++;
    if (failNextStorageKeyWrite && key == LocalNotebookRepository.storageKey) {
      failNextStorageKeyWrite = false;
      throw StateError('Disk full');
    }
    _store[key] = value;
  }

  @override
  Future<void> deleteKey(String key) async {
    _store.remove(key);
  }

  Map<String, String> get snapshot => Map<String, String>.unmodifiable(_store);
}

WorkspaceSnapshot _buildSampleWorkspace() {
  final created = DateTime.utc(2026, 12, 19, 9, 0);
  final updated = DateTime.utc(2026, 12, 19, 10, 30);
  return WorkspaceSnapshot(
    schemaVersion: 1,
    folders: const <NoteFolder>[
      NoteFolder(id: 'f-root', name: 'STEM'),
      NoteFolder(id: 'f-math', name: 'Mathematics', parentId: 'f-root'),
    ],
    notebooks: <Notebook>[
      Notebook(
        id: 'nb-calc',
        title: 'Calculus Notes',
        folderId: 'f-math',
        tags: const <String>['#math/calculus', '#exam'],
        pinned: true,
        coverColorValue: 0xFF2F5D8C,
        createdAt: created,
        updatedAt: updated,
        pages: <NotePage>[
          NotePage(
            id: 'p-1',
            index: 0,
            canvasMode: CanvasMode.infiniteCanvas,
            pageSize: PageSize.letter,
            template: PaperTemplate.grid,
            layers: <NoteLayer>[
              NoteLayer(
                id: 'l-1',
                name: 'Ink',
                strokes: <Stroke>[
                  Stroke(
                    id: 's-1',
                    toolType: StrokeToolType.pen,
                    colorValue: 0xFF1C1C1E,
                    baseWidth: 3.0,
                    points: const <StrokePoint>[
                      StrokePoint(x: 10, y: 20, timestampMs: 1),
                      StrokePoint(x: 40, y: 55, timestampMs: 15),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    ],
    settings: AppSettings(
      themeMode: AppThemeMode.oledDark,
      oledTrueBlack: true,
      toolbarDockEdge: ToolbarDockEdge.bottom,
      customPaletteColors: const <int>[0xFF1C1C1E, 0xFF6B9AD0],
    ),
  );
}

void main() {
  group('LocalNotebookRepository & StorageBackends', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('noteflow_repo_test_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('first-launch empty storage seeds welcome notebook ready to write on',
        () async {
      final backend = InMemoryStorageBackend();
      final repo = LocalNotebookRepository(backend: backend);
      addTearDown(repo.dispose);

      final snapshot = await repo.loadWorkspace();
      expect(snapshot.notebooks, hasLength(1));

      final welcome = snapshot.notebooks.single;
      expect(welcome.id, 'welcome-notebook');
      expect(welcome.title, 'Welcome to NoteFlow');
      expect(welcome.pinned, isTrue);
      expect(welcome.tags, equals(const <String>['#noteflow/getting-started']));
      expect(welcome.pages, hasLength(1));

      final page = welcome.pages.single;
      expect(page.canvasMode, CanvasMode.fixedPage);
      expect(page.pageSize, PageSize.a4);
      expect(page.template, PaperTemplate.dotted);
      expect(page.layers, hasLength(1));

      final layer = page.layers.single;
      expect(layer.id, 'welcome-layer-1');
      expect(layer.name, 'Notes');
      expect(layer.visible, isTrue);
      expect(layer.locked, isFalse);

      expect(
        backend.snapshot.containsKey(LocalNotebookRepository.storageKey),
        isTrue,
      );
    });

    test('save and reload round-trip works on InMemoryStorageBackend', () async {
      final backend = InMemoryStorageBackend();
      final writerRepo = LocalNotebookRepository(backend: backend);
      addTearDown(writerRepo.dispose);

      final sample = _buildSampleWorkspace();
      await writerRepo.saveWorkspace(sample);

      final readerRepo = LocalNotebookRepository(backend: backend);
      addTearDown(readerRepo.dispose);
      final reloaded = await readerRepo.loadWorkspace();

      expect(reloaded, equals(sample));
    });

    test('save and reload round-trip works on IoStorageBackend with temp dir',
        () async {
      final ioBackend = IoStorageBackend(directoryProvider: () async => tempDir);
      final writerRepo = LocalNotebookRepository(backend: ioBackend);
      addTearDown(writerRepo.dispose);

      final sample = _buildSampleWorkspace();
      await writerRepo.saveWorkspace(sample);

      final readerBackend = IoStorageBackend(
        directoryProvider: () async => tempDir,
      );
      final readerRepo = LocalNotebookRepository(backend: readerBackend);
      addTearDown(readerRepo.dispose);

      final reloaded = await readerRepo.loadWorkspace();
      expect(reloaded, equals(sample));

      // Verify deleteKey removes persisted data cleanly.
      await readerBackend.deleteKey(LocalNotebookRepository.storageKey);
      expect(
        await readerBackend.readString(LocalNotebookRepository.storageKey),
        isNull,
      );
    });

    test(
        'corrupt JSON in storage preserves raw payload, creates backup, guards saves, and allows explicit reset',
        () async {
      for (final corruptPayload in <String>[
        '{not valid json!!!',
        '[1, 2, 3]',
        '{"notebooks": "invalid-type", "folders": 42}',
      ]) {
        final backend = InMemoryStorageBackend(<String, String>{
          LocalNotebookRepository.storageKey: corruptPayload,
        });
        final repo = LocalNotebookRepository(
          backend: backend,
          debounceDuration: const Duration(milliseconds: 10),
        );
        addTearDown(repo.dispose);

        WorkspaceCorruptException? caught;
        try {
          await repo.loadWorkspace();
        } on WorkspaceCorruptException catch (error) {
          caught = error;
        }

        expect(caught, isNotNull);
        expect(caught!.backupKey, isNotNull);
        expect(
          caught.backupKey!,
          startsWith(LocalNotebookRepository.corruptedBackupKeyPrefix),
        );
        expect(repo.isWriteGuarded, isTrue);

        // Original raw payload must remain completely untouched.
        expect(
          backend.snapshot[LocalNotebookRepository.storageKey],
          corruptPayload,
        );
        // Timestamped backup holds the exact raw payload.
        expect(backend.snapshot[caught.backupKey!], corruptPayload);

        // Direct save, scheduled save, and flush must never clobber the file.
        final sample = _buildSampleWorkspace();
        await expectLater(repo.saveWorkspace(sample), throwsA(isA<StateError>()));
        repo.scheduleSave(sample);
        await Future<void>.delayed(const Duration(milliseconds: 30));
        await repo.flush();
        expect(
          backend.snapshot[LocalNotebookRepository.storageKey],
          corruptPayload,
        );

        // Explicit reset seeds a fresh welcome workspace while keeping backup.
        final reset = await repo.resetWorkspace();
        expect(reset.notebooks, hasLength(1));
        expect(reset.notebooks.single.id, 'welcome-notebook');
        expect(repo.isWriteGuarded, isFalse);
        expect(backend.snapshot[caught.backupKey!], corruptPayload);

        final reloaded = await repo.loadWorkspace();
        expect(reloaded.notebooks.single.id, 'welcome-notebook');
      }
    });

    test(
        'NoteflowController surfaces WorkspaceCorruptException without overwriting IoStorageBackend',
        () async {
      const corruptPayload = '{broken workspace';
      final ioBackend = IoStorageBackend(directoryProvider: () async => tempDir);
      await ioBackend.writeString(
        LocalNotebookRepository.storageKey,
        corruptPayload,
      );

      final repo = LocalNotebookRepository(
        backend: ioBackend,
        debounceDuration: const Duration(milliseconds: 10),
      );
      final controller = NoteflowController(repository: repo);
      addTearDown(controller.dispose);

      await controller.initialize();
      expect(controller.isLoading, isFalse);
      expect(controller.hasWorkspaceLoadError, isTrue);
      final backupKey = controller.workspaceLoadError!.backupKey;
      expect(backupKey, isNotNull);

      // Attempting mutations/saves must never overwrite the corrupt file.
      controller.createNotebook(title: 'Should Not Clobber');
      await Future<void>.delayed(const Duration(milliseconds: 30));
      await controller.flush();
      expect(
        await ioBackend.readString(LocalNotebookRepository.storageKey),
        corruptPayload,
      );
      expect(await ioBackend.readString(backupKey!), corruptPayload);

      // Explicit reset recovers and keeps backup intact.
      await controller.resetWorkspaceAfterLoadError();
      expect(controller.hasWorkspaceLoadError, isFalse);
      expect(controller.notebooks.single.id, 'welcome-notebook');
      expect(await ioBackend.readString(backupKey), corruptPayload);
    });

    test(
        'failed resetWorkspace keeps write guard armed, pre-queued saves abort after load failure, and repeated retries reuse identical backup',
        () async {
      // 1. Failed reset keeps guard armed.
      const corruptPayload = '{corrupt';
      final failingBackend = _FailingWriteBackend(<String, String>{
        LocalNotebookRepository.storageKey: corruptPayload,
      });
      final repo = LocalNotebookRepository(backend: failingBackend);
      addTearDown(repo.dispose);

      await expectLater(
        repo.loadWorkspace(),
        throwsA(isA<WorkspaceCorruptException>()),
      );
      final firstBackup = repo.lastCorruptedBackupKey;
      expect(firstBackup, isNotNull);
      final writesAfterFirstFail = failingBackend.writeCount;

      // Repeated retry on identical corrupt payload reuses existing backup key.
      await expectLater(
        repo.loadWorkspace(),
        throwsA(isA<WorkspaceCorruptException>()),
      );
      expect(repo.lastCorruptedBackupKey, firstBackup);
      expect(failingBackend.writeCount, writesAfterFirstFail);

      failingBackend.failNextStorageKeyWrite = true;
      await expectLater(repo.resetWorkspace(), throwsA(isA<StateError>()));
      expect(repo.isWriteGuarded, isTrue);
      expect(
        failingBackend.snapshot[LocalNotebookRepository.storageKey],
        corruptPayload,
      );
      await expectLater(
        repo.saveWorkspace(_buildSampleWorkspace()),
        throwsA(isA<StateError>()),
      );
      expect(
        failingBackend.snapshot[LocalNotebookRepository.storageKey],
        corruptPayload,
      );

      // 2. Pre-queued save aborts if loadWorkspace fails before queued write runs.
      final controlled = _ControlledWriteBackend();
      final queuedRepo = LocalNotebookRepository(backend: controlled);
      addTearDown(queuedRepo.dispose);

      final firstSave = queuedRepo.saveWorkspace(_buildSampleWorkspace());
      await Future<void>.delayed(Duration.zero);
      final secondSave = queuedRepo.saveWorkspace(_buildSampleWorkspace());

      // Simulate corrupt payload on disk when loadWorkspace runs while firstSave is pending.
      controlled._store[LocalNotebookRepository.storageKey] = corruptPayload;
      final loadFuture = queuedRepo.loadWorkspace();
      await Future<void>.delayed(Duration.zero);
      // Complete the corrupt backup write initiated by loadWorkspace().
      controlled.pendingWrites[1].complete();
      await expectLater(
        loadFuture,
        throwsA(isA<WorkspaceCorruptException>()),
      );
      controlled.pendingWrites[0].completeError(StateError('simulated io error'));
      await expectLater(firstSave, throwsA(isA<StateError>()));
      await expectLater(secondSave, throwsA(isA<StateError>()));
      // Only firstSave + corrupt backup write entered writeString; secondSave was blocked.
      expect(controlled.writeCount, 2);
      expect(
        controlled.rawValue(LocalNotebookRepository.storageKey),
        corruptPayload,
      );
    });

    test(
        'debounced scheduleSave + flush persists pending changes and preserves mid-flight newer snapshots',
        () async {
      final memBackend = InMemoryStorageBackend();
      final debouncedRepo = LocalNotebookRepository(
        backend: memBackend,
        debounceDuration: const Duration(milliseconds: 500),
      );
      addTearDown(debouncedRepo.dispose);

      final first = _buildSampleWorkspace();
      final second = first.copyWith(
        settings: first.settings.copyWith(themeMode: AppThemeMode.warmSepia),
      );

      debouncedRepo.scheduleSave(first);
      debouncedRepo.scheduleSave(second);
      expect(memBackend.snapshot, isEmpty);

      await debouncedRepo.flush();
      final reloaded = await debouncedRepo.loadWorkspace();
      expect(reloaded, equals(second));

      // Mid-flight write race test: scheduleSave(newer) arrives while earlier
      // save is suspended in backend.writeString.
      final controlledBackend = _ControlledWriteBackend();
      final raceRepo = LocalNotebookRepository(
        backend: controlledBackend,
        debounceDuration: const Duration(milliseconds: 20),
      );
      addTearDown(raceRepo.dispose);

      final s1 = first;
      final s2 = first.copyWith(
        settings: first.settings.copyWith(
          toolbarDockEdge: ToolbarDockEdge.right,
        ),
      );

      raceRepo.scheduleSave(s1);
      final flushFuture = raceRepo.flush();
      await Future<void>.delayed(Duration.zero);
      expect(controlledBackend.writeCount, 1);

      // Schedule newer snapshot while s1 is still writing.
      raceRepo.scheduleSave(s2);
      controlledBackend.pendingWrites[0].complete();
      await Future<void>.delayed(Duration.zero);

      // flush() sees s2 queued and initiates second write.
      expect(controlledBackend.writeCount, 2);
      controlledBackend.pendingWrites[1].complete();
      await flushFuture;

      final verifyRepo = LocalNotebookRepository(backend: controlledBackend);
      addTearDown(verifyRepo.dispose);
      final finalSnapshot = await verifyRepo.loadWorkspace();
      expect(finalSnapshot, equals(s2));
    });
  });

  group('NoteflowController CRUD, filtering, cycle guard, and settings', () {
    late InMemoryStorageBackend backend;
    late LocalNotebookRepository repository;
    late NoteflowController controller;

    setUp(() async {
      backend = InMemoryStorageBackend();
      repository = LocalNotebookRepository(
        backend: backend,
        debounceDuration: const Duration(milliseconds: 10),
      );
      controller = NoteflowController(repository: repository);
      await controller.initialize();
    });

    tearDown(() {
      controller.dispose();
    });

    test('initialize loads seeded welcome notebook and stops loading', () {
      expect(controller.isLoading, isFalse);
      expect(controller.notebooks, hasLength(1));
      expect(controller.notebooks.single.id, 'welcome-notebook');
    });

    test('notebook CRUD: create, togglePin, update, delete', () async {
      final created = controller.createNotebook(
        title: '  Physics Lab  ',
        tags: const <String>['physics/optics', '#lab'],
        canvasMode: CanvasMode.infiniteCanvas,
        pageSize: PageSize.b5,
        template: PaperTemplate.grid,
      );

      expect(created.title, 'Physics Lab');
      expect(created.tags, equals(const <String>['#physics/optics', '#lab']));
      expect(created.pages.single.canvasMode, CanvasMode.infiniteCanvas);
      expect(created.pages.single.pageSize, PageSize.b5);
      expect(created.pages.single.template, PaperTemplate.grid);
      expect(controller.findNotebook(created.id), isNotNull);

      controller.togglePinNotebook(created.id);
      expect(controller.findNotebook(created.id)?.pinned, isTrue);

      final updated = controller.findNotebook(created.id)!.copyWith(
            title: 'Optics Lab II',
          );
      controller.updateNotebook(updated);
      expect(controller.findNotebook(created.id)?.title, 'Optics Lab II');

      await controller.flush();
      final reloaded = await repository.loadWorkspace();
      expect(
        reloaded.notebooks.any((Notebook n) => n.title == 'Optics Lab II'),
        isTrue,
      );

      controller.deleteNotebook(created.id);
      expect(controller.findNotebook(created.id), isNull);
    });

    test(
        'folder CRUD: create, rename, delete re-parents child folders and unassigns notebooks',
        () {
      final root = controller.createFolder(name: 'University');
      final child = controller.createFolder(name: 'Math', parentId: root.id);
      final grandchild =
          controller.createFolder(name: 'Calculus', parentId: child.id);

      controller.renameFolder(child.id, '  Applied Math  ');
      expect(
        controller.folders
            .firstWhere((NoteFolder f) => f.id == child.id)
            .name,
        'Applied Math',
      );

      final nbInChild = controller.createNotebook(
        title: 'ODEs',
        folderId: child.id,
      );
      final nbInGrandchild = controller.createNotebook(
        title: 'Integrals',
        folderId: grandchild.id,
      );

      controller.setFilterFolder(child.id);
      expect(
        controller.filteredNotebooks.map((Notebook n) => n.id),
        containsAll(<String>[nbInChild.id, nbInGrandchild.id]),
      );

      // Deleting 'child' re-parents 'grandchild' -> 'root', unassigns nbInChild,
      // and resets active folder filter back to all.
      controller.deleteFolder(child.id);
      expect(
        controller.folders.any((NoteFolder f) => f.id == child.id),
        isFalse,
      );
      final updatedGrandchild = controller.folders
          .firstWhere((NoteFolder f) => f.id == grandchild.id);
      expect(updatedGrandchild.parentId, root.id);
      expect(controller.findNotebook(nbInChild.id)?.folderId, isNull);
      expect(
        controller.findNotebook(nbInGrandchild.id)?.folderId,
        grandchild.id,
      );
      expect(controller.filterType, LibraryFilterType.all);
      expect(controller.selectedFolderId, isNull);

      // Deleting 'root' clears 'grandchild.parentId' to null.
      controller.deleteFolder(root.id);
      final rootlessGrandchild = controller.folders
          .firstWhere((NoteFolder f) => f.id == grandchild.id);
      expect(rootlessGrandchild.parentId, isNull);
    });

    test(
        'filteredNotebooks handles all, pinned, nested folders, #tag prefix, search, and cyclic parentId safely',
        () async {
      final fParent = controller.createFolder(name: 'Courses');
      final fChild =
          controller.createFolder(name: 'Math', parentId: fParent.id);

      final nbMath = controller.createNotebook(
        title: 'Calculus III',
        folderId: fChild.id,
        tags: const <String>['#math/calculus', '#stem'],
      );
      final nbDesign = controller.createNotebook(
        title: 'UI Sketches',
        folderId: fParent.id,
        tags: const <String>['#design/ipad'],
      );
      controller.togglePinNotebook(nbDesign.id);

      // All: pinned first (welcome + nbDesign), then unpinned (nbMath).
      controller.setFilterAll();
      final allIds =
          controller.filteredNotebooks.map((Notebook n) => n.id).toList();
      expect(allIds.last, nbMath.id);

      // Pinned filter.
      controller.setFilterPinned();
      expect(
        controller.filteredNotebooks.map((Notebook n) => n.id),
        containsAll(<String>['welcome-notebook', nbDesign.id]),
      );
      expect(
        controller.filteredNotebooks.any((Notebook n) => n.id == nbMath.id),
        isFalse,
      );

      // Folder filter includes nested descendant folder notebooks.
      controller.setFilterFolder(fParent.id);
      expect(
        controller.filteredNotebooks.map((Notebook n) => n.id),
        unorderedEquals(<String>[nbMath.id, nbDesign.id]),
      );

      // Tag prefix matching: #math matches #math/calculus.
      controller.setFilterTag('math');
      expect(
        controller.filteredNotebooks.map((Notebook n) => n.id),
        equals(<String>[nbMath.id]),
      );

      // Search query matches both title and #tags across active filter.
      controller.setFilterAll();
      controller.setSearchQuery('calculus');
      expect(
        controller.filteredNotebooks.map((Notebook n) => n.id),
        equals(<String>[nbMath.id]),
      );
      controller.setSearchQuery('#design/ipad');
      expect(
        controller.filteredNotebooks.map((Notebook n) => n.id),
        equals(<String>[nbDesign.id]),
      );
      controller.setSearchQuery('');

      // allTags sorted unique.
      expect(
        controller.allTags,
        equals(const <String>[
          '#design/ipad',
          '#math/calculus',
          '#noteflow/getting-started',
          '#stem',
        ]),
      );

      // Cycle-safe parentId guard: cyclic folders A <-> B must not hang.
      final cyclicBackend = InMemoryStorageBackend();
      final cyclicRepo = LocalNotebookRepository(backend: cyclicBackend);
      addTearDown(cyclicRepo.dispose);
      await cyclicRepo.saveWorkspace(
        WorkspaceSnapshot(
          folders: const <NoteFolder>[
            NoteFolder(id: 'cyc-a', name: 'A', parentId: 'cyc-b'),
            NoteFolder(id: 'cyc-b', name: 'B', parentId: 'cyc-a'),
          ],
          notebooks: <Notebook>[
            Notebook(
              id: 'nb-cyc',
              title: 'In Cycle',
              folderId: 'cyc-b',
              coverColorValue: 0xFF2F5D8C,
              createdAt: DateTime.utc(2026, 12, 19),
              updatedAt: DateTime.utc(2026, 12, 19),
            ),
          ],
        ),
      );

      final cyclicController = NoteflowController(repository: cyclicRepo);
      addTearDown(cyclicController.dispose);
      await cyclicController.initialize();
      cyclicController.setFilterFolder('cyc-a');
      expect(
        cyclicController.filteredNotebooks.map((Notebook n) => n.id),
        equals(<String>['nb-cyc']),
      );
      cyclicController.deleteFolder('cyc-a');
      expect(
        cyclicController.folders
            .firstWhere((NoteFolder f) => f.id == 'cyc-b')
            .parentId,
        isNull,
      );
    });

    test('settings mutations persist across flush and reload', () async {
      controller.setThemeMode(AppThemeMode.oledDark);
      controller.setOledTrueBlack(true);
      controller.setToolbarDockEdge(ToolbarDockEdge.right);
      controller.setCustomPaletteColors(const <int>[0xFF111111, 0xFF2F5D8C]);

      await controller.flush();

      final nextController = NoteflowController(
        repository: LocalNotebookRepository(backend: backend),
      );
      addTearDown(nextController.dispose);
      await nextController.initialize();

      expect(nextController.settings.themeMode, AppThemeMode.oledDark);
      expect(nextController.settings.oledTrueBlack, isTrue);
      expect(nextController.settings.toolbarDockEdge, ToolbarDockEdge.right);
      expect(
        nextController.settings.customPaletteColors,
        equals(const <int>[0xFF111111, 0xFF2F5D8C]),
      );
    });
  });
}
