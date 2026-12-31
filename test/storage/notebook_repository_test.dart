import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:noteflow/core/theme/app_theme_tokens.dart';
import 'package:noteflow/models/models.dart';
import 'package:noteflow/state/noteflow_controller.dart';
import 'package:noteflow/storage/in_memory_storage_backend.dart';
import 'package:noteflow/storage/notebook_backup.dart';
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
  bool failNextManifestWrite = false;
  int writeCount = 0;

  @override
  Future<String?> readString(String key) async => _store[key];

  @override
  Future<void> writeString(String key, String value) async {
    writeCount++;
    if (failNextManifestWrite &&
        key == LocalNotebookRepository.manifestStorageKey) {
      failNextManifestWrite = false;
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

class _TrackingStorageBackend implements StorageBackend {
  _TrackingStorageBackend([Map<String, String>? initialData])
      : _store = Map<String, String>.from(initialData ?? const <String, String>{});

  final Map<String, String> _store;
  final List<String> writtenKeys = <String>[];
  final List<String> deletedKeys = <String>[];

  Map<String, String> get snapshot => Map<String, String>.unmodifiable(_store);

  void resetLogs() {
    writtenKeys.clear();
    deletedKeys.clear();
  }

  @override
  Future<String?> readString(String key) async => _store[key];

  @override
  Future<void> writeString(String key, String value) async {
    writtenKeys.add(key);
    _store[key] = value;
  }

  @override
  Future<void> deleteKey(String key) async {
    deletedKeys.add(key);
    _store.remove(key);
  }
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
        backend.snapshot.containsKey(LocalNotebookRepository.manifestStorageKey),
        isTrue,
      );
      expect(
        backend.snapshot.containsKey(
          LocalNotebookRepository.pageStorageKey(welcome.id, page.id),
        ),
        isTrue,
      );
      final manifestMap = jsonDecode(
        backend.snapshot[LocalNotebookRepository.manifestStorageKey]!,
      ) as Map<String, dynamic>;
      final manifestNotebooks = manifestMap['notebooks'] as List<dynamic>;
      expect(manifestNotebooks, hasLength(1));
      final manifestNb = manifestNotebooks.single as Map<String, dynamic>;
      expect(manifestNb.containsKey('strokes'), isFalse);
      expect(manifestNb.containsKey('layers'), isFalse);
      expect(manifestNb['pageIds'], equals(<String>[page.id]));
      expect(
        backend.snapshot.containsKey(LocalNotebookRepository.storageKey),
        isFalse,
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

      // Verify deleteKey removes persisted manifest cleanly.
      await readerBackend.deleteKey(LocalNotebookRepository.manifestStorageKey);
      expect(
        await readerBackend.readString(LocalNotebookRepository.manifestStorageKey),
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

      failingBackend.failNextManifestWrite = true;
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

      // Simulate corrupt legacy payload on disk when loadWorkspace runs while firstSave is pending.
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
      // Only firstSave page write + corrupt backup write entered writeString; secondSave was blocked.
      expect(controlled.writeCount, 2);
      expect(
        controlled.rawValue(LocalNotebookRepository.storageKey),
        corruptPayload,
      );
    });

    test(
        'migrates multi-notebook legacy workspace to manifest + per-page files, preserves backup, and verifies round-trip',
        () async {
      final created = DateTime.utc(2026, 12, 1, 8, 0);
      final updated = DateTime.utc(2026, 12, 10, 12, 0);
      final legacySnapshot = WorkspaceSnapshot(
        schemaVersion: 1,
        folders: const <NoteFolder>[NoteFolder(id: 'f-mig', name: 'Migrated')],
        notebooks: <Notebook>[
          Notebook(
            id: 'nb-mig-1',
            title: 'Notebook One',
            folderId: 'f-mig',
            tags: const <String>['#mig/one'],
            pinned: true,
            coverColorValue: 0xFF2F5D8C,
            createdAt: created,
            updatedAt: updated,
            audioNotes: <AudioNote>[
              AudioNote(
                id: 'aud-1',
                title: 'Lecture 1',
                durationMs: 12000,
                mimeType: 'audio/mp4',
                createdAt: created,
              ),
            ],
            pages: <NotePage>[
              NotePage(
                id: 'p-1',
                index: 0,
                paperColorValue: 0xFFFAF8F5,
                pdfDocumentId: 'doc-1',
                pdfPageNumber: 2,
                tapes: const <StudyTape>[
                  StudyTape(
                    id: 't-1',
                    x: 10,
                    y: 20,
                    width: 80,
                    height: 24,
                    colorValue: 0xFFFFEB3B,
                  ),
                ],
                textBoxes: <PageTextBox>[
                  PageTextBox(
                    id: 'tb-1',
                    x: 30,
                    y: 40,
                    width: 120,
                    text: 'Migrated text',
                  ),
                ],
                images: <PageImage>[
                  PageImage(
                    id: 'img-1',
                    imageRefId: 'ref-1',
                    x: 5,
                    y: 6,
                    width: 100,
                    height: 80,
                  ),
                ],
                layers: <NoteLayer>[
                  NoteLayer(
                    id: 'l-1',
                    name: 'Ink',
                    strokes: <Stroke>[
                      Stroke(
                        id: 's-mig-1',
                        toolType: StrokeToolType.pen,
                        colorValue: 0xFF1C1C1E,
                        baseWidth: 3.0,
                        points: const <StrokePoint>[
                          StrokePoint(x: 1, y: 2, timestampMs: 10),
                          StrokePoint(x: 20, y: 30, timestampMs: 25),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
              NotePage(
                id: 'p-2',
                index: 1,
                layers: <NoteLayer>[NoteLayer(id: 'l-2', name: 'Notes')],
              ),
            ],
          ),
          Notebook(
            id: 'nb-mig-2',
            title: 'Notebook Two',
            coverColorValue: 0xFF4A7C59,
            createdAt: created,
            updatedAt: updated,
            deletedAt: updated,
            pages: <NotePage>[
              NotePage(
                id: 'p-trashed',
                index: 0,
                layers: <NoteLayer>[NoteLayer(id: 'l-t', name: 'Trashed')],
              ),
            ],
          ),
        ],
        settings: AppSettings(themeMode: AppThemeMode.warmSepia),
      );
      final legacyRaw = jsonEncode(legacySnapshot.toJson());
      final backend = _TrackingStorageBackend(<String, String>{
        LocalNotebookRepository.storageKey: legacyRaw,
      });
      final repo = LocalNotebookRepository(backend: backend);
      addTearDown(repo.dispose);

      final migrated = await repo.loadWorkspace();
      expect(migrated, equals(legacySnapshot));

      // Original legacy monolithic key remains untouched as backup.
      expect(backend.snapshot[LocalNotebookRepository.storageKey], legacyRaw);
      expect(
        backend.deletedKeys,
        isNot(contains(LocalNotebookRepository.storageKey)),
      );

      // Manifest omits strokes/layers; each page sits in its own key.
      final manifestRaw =
          backend.snapshot[LocalNotebookRepository.manifestStorageKey]!;
      expect(manifestRaw, isNot(contains('"strokes"')));
      expect(manifestRaw, isNot(contains('"layers"')));
      expect(
        backend.snapshot.containsKey(
          LocalNotebookRepository.pageStorageKey('nb-mig-1', 'p-1'),
        ),
        isTrue,
      );
      expect(
        backend.snapshot.containsKey(
          LocalNotebookRepository.pageStorageKey('nb-mig-1', 'p-2'),
        ),
        isTrue,
      );
      expect(
        backend.snapshot.containsKey(
          LocalNotebookRepository.pageStorageKey('nb-mig-2', 'p-trashed'),
        ),
        isTrue,
      );

      // Second reload uses manifest + per-page files identically.
      final readerRepo = LocalNotebookRepository(backend: backend);
      addTearDown(readerRepo.dispose);
      expect(await readerRepo.loadWorkspace(), equals(legacySnapshot));

      // Backup export/import (.noteflow.json) continues to round-trip full pages.
      final encodedBackup = encodeNotebookBackup(migrated.notebooks.first);
      final parsedBackup = decodeNotebookBackup(encodedBackup);
      expect(parsedBackup.notebook, equals(migrated.notebooks.first));
    });

    test(
        'dirty-page saving writes ONLY the modified page + manifest, and permanent delete removes orphan page files',
        () async {
      final backend = _TrackingStorageBackend();
      final repo = LocalNotebookRepository(
        backend: backend,
        debounceDuration: const Duration(milliseconds: 10),
      );
      final controller = NoteflowController(repository: repo);
      await controller.initialize();
      addTearDown(controller.dispose);

      final nb = controller.createNotebook(title: 'Multi');
      final p0 = nb.pages.single;
      final p1 = NotePage(
        id: 'p-second',
        index: 1,
        layers: <NoteLayer>[NoteLayer(id: 'l-second', name: 'Layer 1')],
      );
      final p2 = NotePage(
        id: 'p-third',
        index: 2,
        layers: <NoteLayer>[NoteLayer(id: 'l-third', name: 'Layer 1')],
      );
      controller.updateNotebook(nb.copyWith(pages: <NotePage>[p0, p1, p2]));
      await controller.flush();

      // Edit ONLY p1 -> ONLY p1 key and manifest key are written.
      backend.resetLogs();
      final updatedP1 = p1.copyWith(
        layers: <NoteLayer>[
          p1.layers.single.copyWith(
            strokes: <Stroke>[
              Stroke(
                id: 's-new',
                toolType: StrokeToolType.pen,
                colorValue: 0xFF1C1C1E,
                baseWidth: 2.5,
                points: const <StrokePoint>[
                  StrokePoint(x: 5, y: 5, timestampMs: 1),
                  StrokePoint(x: 25, y: 25, timestampMs: 10),
                ],
              ),
            ],
          ),
        ],
      );
      controller.updateNotebook(
        controller.findNotebook(nb.id)!.copyWith(
          pages: <NotePage>[p0, updatedP1, p2],
        ),
      );
      await controller.flush();
      expect(
        backend.writtenKeys,
        unorderedEquals(<String>[
          LocalNotebookRepository.pageStorageKey(nb.id, p1.id),
          LocalNotebookRepository.manifestStorageKey,
        ]),
      );

      // Move to Trash keeps all page files intact for restore.
      backend.resetLogs();
      expect(controller.moveToTrash(nb.id), isTrue);
      await controller.flush();
      expect(backend.deletedKeys, isEmpty);
      expect(
        backend.snapshot.containsKey(
          LocalNotebookRepository.pageStorageKey(nb.id, p1.id),
        ),
        isTrue,
      );

      // Restore keeps everything intact.
      expect(controller.restoreFromTrash(nb.id), isTrue);
      await controller.flush();
      expect(
        controller.findNotebook(nb.id)!.pages[1].layers.single.strokes,
        hasLength(1),
      );

      // Permanently deleting notebook cleans up all 3 orphaned page files.
      backend.resetLogs();
      controller.permanentlyDeleteNotebook(nb.id);
      await controller.flush();
      expect(
        backend.deletedKeys,
        unorderedEquals(<String>[
          LocalNotebookRepository.pageStorageKey(nb.id, p0.id),
          LocalNotebookRepository.pageStorageKey(nb.id, p1.id),
          LocalNotebookRepository.pageStorageKey(nb.id, p2.id),
        ]),
      );
      expect(
        backend.snapshot.containsKey(
          LocalNotebookRepository.pageStorageKey(nb.id, p1.id),
        ),
        isFalse,
      );
    });

    test(
        'corrupt manifest triggers Task 1 recovery guard without overwriting manifest or page files',
        () async {
      const corruptManifest = '{not a valid manifest';
      final pageKey = LocalNotebookRepository.pageStorageKey('nb-safe', 'p-safe');
      const rawPage = '{"id":"p-safe","index":0,"layers":[{"id":"l1","name":"L1"}]}';
      final backend = InMemoryStorageBackend(<String, String>{
        LocalNotebookRepository.manifestStorageKey: corruptManifest,
        pageKey: rawPage,
      });
      final repo = LocalNotebookRepository(backend: backend);
      addTearDown(repo.dispose);

      await expectLater(
        repo.loadWorkspace(),
        throwsA(isA<WorkspaceCorruptException>()),
      );
      expect(repo.isWriteGuarded, isTrue);
      expect(
        backend.snapshot[LocalNotebookRepository.manifestStorageKey],
        corruptManifest,
      );
      expect(backend.snapshot[pageKey], rawPage);
      expect(
        backend.snapshot[repo.lastCorruptedBackupKey!],
        corruptManifest,
      );
      await expectLater(
        repo.saveWorkspace(_buildSampleWorkspace()),
        throwsA(isA<StateError>()),
      );
      expect(
        backend.snapshot[LocalNotebookRepository.manifestStorageKey],
        corruptManifest,
      );
      expect(backend.snapshot[pageKey], rawPage);
    });

    test(
        'ponytail-review regressions: queued revert/delete-restore, empty manifest, migration failure recovery, case/length-safe keys, duplicate IDs, and missing/corrupt pages',
        () async {
      // 1. Queued revert and delete-then-restore compare against the latest committed cache.
      final raceBackend = _ControlledWriteBackend();
      final raceRepo = LocalNotebookRepository(backend: raceBackend);
      addTearDown(raceRepo.dispose);
      final base = _buildSampleWorkspace();
      final p0v1 = base.notebooks.single.pages.single;
      final p0v2 = p0v1.copyWith(template: PaperTemplate.lined);
      final p1 = NotePage(
        id: 'p-2',
        index: 1,
        layers: <NoteLayer>[NoteLayer(id: 'l-2', name: 'L2')],
      );
      final withTwoPages = base.copyWith(
        notebooks: <Notebook>[
          base.notebooks.single.copyWith(pages: <NotePage>[p0v1, p1]),
        ],
      );
      final initSave = raceRepo.saveWorkspace(withTwoPages);
      for (var i = 0; i < 3; i++) {
        await Future<void>.delayed(Duration.zero);
        raceBackend.pendingWrites.last.complete();
      }
      await initSave;

      // s1 modifies p0 -> p0v2 and deletes p1; s2 (queued while s1 runs) reverts p0 -> p0v1 and restores p1.
      final s1 = base.copyWith(
        notebooks: <Notebook>[
          base.notebooks.single.copyWith(pages: <NotePage>[p0v2]),
        ],
      );
      final s2 = withTwoPages;
      final f1 = raceRepo.saveWorkspace(s1);
      final f2 = raceRepo.saveWorkspace(s2);
      var f1Done = false;
      var f2Done = false;
      unawaited(f1.whenComplete(() => f1Done = true));
      unawaited(f2.whenComplete(() => f2Done = true));
      var completed = 3;
      while (!f1Done || !f2Done) {
        await Future<void>.delayed(Duration.zero);
        while (completed < raceBackend.pendingWrites.length) {
          raceBackend.pendingWrites[completed++].complete();
        }
      }
      await f1;
      await f2;
      final reloadedRace =
          await LocalNotebookRepository(backend: raceBackend).loadWorkspace();
      expect(reloadedRace.notebooks.single.pages, hasLength(2));
      expect(
        reloadedRace.notebooks.single.pages.first.template,
        PaperTemplate.grid,
      );

      // 2. Empty (0-byte) manifest triggers recovery guard instead of falling back to stale legacy backup.
      final staleLegacy = jsonEncode(_buildSampleWorkspace().toJson());
      final emptyManifestBackend = InMemoryStorageBackend(<String, String>{
        LocalNotebookRepository.manifestStorageKey: '',
        LocalNotebookRepository.storageKey: staleLegacy,
      });
      final emptyManifestRepo =
          LocalNotebookRepository(backend: emptyManifestBackend);
      addTearDown(emptyManifestRepo.dispose);
      await expectLater(
        emptyManifestRepo.loadWorkspace(),
        throwsA(isA<WorkspaceCorruptException>()),
      );
      expect(emptyManifestRepo.isWriteGuarded, isTrue);
      expect(
        emptyManifestBackend.snapshot[LocalNotebookRepository.manifestStorageKey],
        '',
      );
      expect(
        emptyManifestBackend.snapshot[LocalNotebookRepository.storageKey],
        staleLegacy,
      );

      // 3. Migration write failure wraps into WorkspaceCorruptException, rolls back manifest, and leaves legacy untouched.
      final failMigBackend = _FailingWriteBackend(<String, String>{
        LocalNotebookRepository.storageKey: staleLegacy,
      })
        ..failNextManifestWrite = true;
      final failMigRepo = LocalNotebookRepository(backend: failMigBackend);
      addTearDown(failMigRepo.dispose);
      await expectLater(
        failMigRepo.loadWorkspace(),
        throwsA(isA<WorkspaceCorruptException>()),
      );
      expect(failMigRepo.isWriteGuarded, isTrue);
      expect(
        failMigBackend.snapshot[LocalNotebookRepository.storageKey],
        staleLegacy,
      );
      expect(
        failMigBackend.snapshot.containsKey(
          LocalNotebookRepository.manifestStorageKey,
        ),
        isFalse,
      );

      // 4. Case-insensitive FS collision & long Unicode ID safety on IoStorageBackend.
      final kUpper = LocalNotebookRepository.pageStorageKey('Notes', 'p1');
      final kLower = LocalNotebookRepository.pageStorageKey('notes', 'p1');
      expect(kUpper.toLowerCase(), isNot(equals(kLower.toLowerCase())));
      final longEmoji = '📘' * 50;
      final kLong = LocalNotebookRepository.pageStorageKey(longEmoji, 'p1');
      expect(kLong.length, lessThan(120));
      final ioBackend = IoStorageBackend(directoryProvider: () async => tempDir);
      final ioRepo = LocalNotebookRepository(backend: ioBackend);
      addTearDown(ioRepo.dispose);
      final mixedSnap = WorkspaceSnapshot(
        notebooks: <Notebook>[
          base.notebooks.single.copyWith(id: 'Notes'),
          base.notebooks.single.copyWith(id: 'notes'),
          base.notebooks.single.copyWith(id: longEmoji),
        ],
      );
      await ioRepo.saveWorkspace(mixedSnap);
      final reloadedMixed =
          await LocalNotebookRepository(backend: ioBackend).loadWorkspace();
      expect(
        reloadedMixed.notebooks.map((Notebook n) => n.id),
        equals(<String>['Notes', 'notes', longEmoji]),
      );

      // 5. Duplicate notebook ID or page ID rejected before writing.
      final dupBackend = _TrackingStorageBackend();
      final dupRepo = LocalNotebookRepository(backend: dupBackend);
      addTearDown(dupRepo.dispose);
      await expectLater(
        dupRepo.saveWorkspace(
          base.copyWith(
            notebooks: <Notebook>[
              base.notebooks.single,
              base.notebooks.single,
            ],
          ),
        ),
        throwsA(isA<ArgumentError>()),
      );
      await expectLater(
        dupRepo.saveWorkspace(
          base.copyWith(
            notebooks: <Notebook>[
              base.notebooks.single.copyWith(pages: <NotePage>[p0v1, p0v1]),
            ],
          ),
        ),
        throwsA(isA<ArgumentError>()),
      );
      expect(dupBackend.writtenKeys, isEmpty);

      // 6. Missing or corrupt page file triggers WorkspaceCorruptException and guards saves.
      final validBackend = InMemoryStorageBackend();
      final seedRepo = LocalNotebookRepository(backend: validBackend);
      addTearDown(seedRepo.dispose);
      await seedRepo.saveWorkspace(base);
      final targetPageKey =
          LocalNotebookRepository.pageStorageKey(base.notebooks.single.id, p0v1.id);
      await validBackend.deleteKey(targetPageKey);
      final missingPageRepo = LocalNotebookRepository(backend: validBackend);
      addTearDown(missingPageRepo.dispose);
      await expectLater(
        missingPageRepo.loadWorkspace(),
        throwsA(isA<WorkspaceCorruptException>()),
      );
      expect(missingPageRepo.isWriteGuarded, isTrue);

      await validBackend.writeString(targetPageKey, '{broken page');
      final corruptPageRepo = LocalNotebookRepository(backend: validBackend);
      addTearDown(corruptPageRepo.dispose);
      await expectLater(
        corruptPageRepo.loadWorkspace(),
        throwsA(isA<WorkspaceCorruptException>()),
      );
      expect(corruptPageRepo.isWriteGuarded, isTrue);
      expect(validBackend.snapshot[targetPageKey], '{broken page');
      expect(
        validBackend.snapshot[corruptPageRepo.lastCorruptedBackupKey!],
        '{broken page',
      );

      // 7. Resetting a corrupt workspace preserves any existing welcome-page-1 data in backup.
      final welcomePageKey =
          LocalNotebookRepository.pageStorageKey('welcome-notebook', 'welcome-page-1');
      final resetBackend = InMemoryStorageBackend(<String, String>{
        LocalNotebookRepository.manifestStorageKey: '{corrupt manifest',
        welcomePageKey: '{"id":"welcome-page-1","index":0,"layers":[{"id":"wl","name":"Saved"}]}',
      });
      final resetRepo = LocalNotebookRepository(backend: resetBackend);
      addTearDown(resetRepo.dispose);
      await expectLater(
        resetRepo.loadWorkspace(),
        throwsA(isA<WorkspaceCorruptException>()),
      );
      await resetRepo.resetWorkspace();
      expect(
        resetBackend.snapshot.keys.any(
          (String k) => k.endsWith('_welcome_page'),
        ),
        isTrue,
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
      // s1 starts writing its dirty page file first.
      expect(controlledBackend.writeCount, 1);

      // Schedule newer snapshot (settings-only change) while s1 is still writing.
      raceRepo.scheduleSave(s2);
      controlledBackend.pendingWrites[0].complete();
      await Future<void>.delayed(Duration.zero);

      // s1 now writes its manifest.
      expect(controlledBackend.writeCount, 2);
      controlledBackend.pendingWrites[1].complete();
      await Future<void>.delayed(Duration.zero);

      // flush() sees s2 queued and writes ONLY s2's manifest (skipping untouched page).
      expect(controlledBackend.writeCount, 3);
      controlledBackend.pendingWrites[2].complete();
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
