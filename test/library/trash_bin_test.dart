import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noteflow/app.dart';
import 'package:noteflow/features/library/notebook_card.dart';
import 'package:noteflow/features/search/global_search_service.dart';
import 'package:noteflow/models/models.dart';
import 'package:noteflow/state/noteflow_controller.dart';
import 'package:noteflow/storage/in_memory_audio_storage.dart';
import 'package:noteflow/storage/in_memory_image_storage.dart';
import 'package:noteflow/storage/in_memory_pdf_storage.dart';
import 'package:noteflow/storage/in_memory_storage_backend.dart';
import 'package:noteflow/storage/notebook_repository.dart';

void main() {
  group('Trash (Recently Deleted) repository & controller behavior', () {
    test('Notebook.deletedAt JSON round-trip and backward compatibility', () {
      final legacyJson = <String, dynamic>{
        'id': 'nb-legacy',
        'title': 'Legacy Note',
        'coverColorValue': 0xFF2563EB,
        'createdAt': '2026-12-01T10:00:00.000Z',
        'updatedAt': '2026-12-01T10:00:00.000Z',
        'pages': const <Map<String, dynamic>>[],
      };

      final legacy = Notebook.fromJson(legacyJson);
      expect(legacy.deletedAt, isNull);
      expect(legacy.isTrashed, isFalse);
      expect(legacy.toJson().containsKey('deletedAt'), isFalse);

      final deletedAt = DateTime.utc(2026, 12, 10, 12, 0);
      final trashed = legacy.copyWith(deletedAt: deletedAt);
      expect(trashed.isTrashed, isTrue);
      expect(
        trashed.trashDaysRemaining(now: DateTime.utc(2026, 12, 11, 12, 0)),
        29,
      );

      final decoded = Notebook.fromJson(trashed.toJson());
      expect(decoded.deletedAt, deletedAt);
      expect(decoded.isTrashed, isTrue);

      final cleared = decoded.copyWith(clearDeletedAt: true);
      expect(cleared.deletedAt, isNull);
      expect(cleared.isTrashed, isFalse);
    });

    test(
        'moveToTrash preserves PDF/image/audio assets, closes open tab, and isolates from Library & Global Search',
        () async {
      final backend = InMemoryStorageBackend();
      final repo = LocalNotebookRepository(backend: backend);
      final pdfStorage = InMemoryPdfStorage();
      final imageStorage = InMemoryImageStorage();
      final audioStorage = InMemoryAudioStorage();
      final controller = NoteflowController(
        repository: repo,
        pdfStorage: pdfStorage,
        imageStorage: imageStorage,
        audioStorage: audioStorage,
      );
      await controller.initialize();
      addTearDown(controller.dispose);

      await pdfStorage.savePdfBytes(
        'pdf-trash-1',
        Uint8List.fromList(<int>[0x25, 0x50, 0x44, 0x46]),
      );
      await imageStorage.saveImageBytes(
        'img-trash-1',
        Uint8List.fromList(<int>[1, 2, 3]),
      );
      await audioStorage.saveAudioBytes(
        'audio-trash-1',
        Uint8List.fromList(<int>[4, 5, 6]),
      );

      final folder = controller.createFolder(name: 'Physics');
      final nb = controller.createNotebook(
        title: 'Quantum Mechanics',
        folderId: folder.id,
        tags: const <String>['#quantum'],
      );
      final enriched = nb.copyWith(
        pages: <NotePage>[
          nb.pages.first.copyWith(
            pdfDocumentId: 'pdf-trash-1',
            images: <PageImage>[
              PageImage(
                id: 'page-img-1',
                imageRefId: 'img-trash-1',
                x: 10,
                y: 10,
                width: 100,
                height: 100,
              ),
            ],
            textBoxes: <PageTextBox>[
              PageTextBox(
                id: 'tb-1',
                text: 'Hamiltonian eigenvalues',
                x: 20,
                y: 20,
                width: 200,
              ),
            ],
          ),
        ],
        audioNotes: <AudioNote>[
          AudioNote(
            id: 'audio-trash-1',
            title: 'Lecture Clip',
            createdAt: DateTime.utc(2026, 12, 20),
            durationMs: 2500,
            pageId: nb.pages.first.id,
          ),
        ],
      );
      controller.updateNotebook(enriched);
      controller.ensureOpenNotebookTab(nb.id);
      expect(
        controller.openNotebooks.any((Notebook n) => n.id == nb.id),
        isTrue,
      );

      // Search finds it before soft delete.
      expect(
        searchWorkspaceNotebooks(controller.notebooks, 'Hamiltonian'),
        hasLength(1),
      );

      controller.moveToTrash(nb.id);
      await Future<void>.delayed(Duration.zero);

      // Soft delete preserves all linked files on disk/storage.
      expect(pdfStorage.contains('pdf-trash-1'), isTrue);
      expect(imageStorage.contains('img-trash-1'), isTrue);
      expect(audioStorage.contains('audio-trash-1'), isTrue);

      // Excluded from open tabs, active library, tag lists, and Global Search.
      expect(controller.findNotebook(nb.id)!.isTrashed, isTrue);
      expect(controller.trashedCount, 1);
      expect(
        controller.openNotebooks.any((Notebook n) => n.id == nb.id),
        isFalse,
      );
      expect(
        controller.filteredNotebooks.any((Notebook n) => n.id == nb.id),
        isFalse,
      );
      expect(controller.allTags, isNot(contains('#quantum')));
      expect(
        searchWorkspaceNotebooks(controller.notebooks, 'Hamiltonian'),
        isEmpty,
      );

      // Appears only in Trash filter.
      controller.setFilterTrash();
      expect(controller.filteredNotebooks.map((Notebook n) => n.id), <String>[
        nb.id,
      ]);
    });

    test(
        'restoreFromTrash moves notebook to root if original folder was deleted',
        () async {
      final controller = NoteflowController(
        repository: LocalNotebookRepository(backend: InMemoryStorageBackend()),
      );
      await controller.initialize();
      addTearDown(controller.dispose);

      final folder = controller.createFolder(name: 'Archive');
      final nb = controller.createNotebook(
        title: 'Lab Notes',
        folderId: folder.id,
      );

      controller.moveToTrash(nb.id);
      controller.deleteFolder(folder.id);

      controller.restoreFromTrash(nb.id);

      final restored = controller.findNotebook(nb.id)!;
      expect(restored.isTrashed, isFalse);
      expect(restored.deletedAt, isNull);
      expect(restored.folderId, isNull);
    });

    test(
        'permanentlyDeleteNotebook, emptyTrash, and 30-day startup purge delete orphaned assets cleanly',
        () async {
      final backend = InMemoryStorageBackend();
      final pdfStorage = InMemoryPdfStorage();
      final imageStorage = InMemoryImageStorage();
      final audioStorage = InMemoryAudioStorage();

      await pdfStorage.savePdfBytes('pdf-exp', Uint8List.fromList(<int>[1]));
      await imageStorage.saveImageBytes('img-exp', Uint8List.fromList(<int>[2]));
      await audioStorage.saveAudioBytes('aud-exp', Uint8List.fromList(<int>[3]));
      await imageStorage.saveImageBytes('img-shared', Uint8List.fromList(<int>[4]));
      await imageStorage.saveImageBytes('img-empty', Uint8List.fromList(<int>[5]));

      final expiredNb = Notebook(
        id: 'nb-expired',
        title: 'Expired Note',
        coverColorValue: 0xFF2563EB,
        createdAt: DateTime.utc(2026, 1, 1),
        updatedAt: DateTime.utc(2026, 1, 1),
        deletedAt: DateTime.now().toUtc().subtract(const Duration(days: 31)),
        pages: <NotePage>[
          NotePage(
            id: 'p-exp',
            index: 0,
            pdfDocumentId: 'pdf-exp',
            images: <PageImage>[
              PageImage(
                id: 'pi-exp',
                imageRefId: 'img-exp',
                x: 0,
                y: 0,
                width: 50,
                height: 50,
              ),
              PageImage(
                id: 'pi-shared-1',
                imageRefId: 'img-shared',
                x: 0,
                y: 0,
                width: 50,
                height: 50,
              ),
            ],
          ),
        ],
        audioNotes: <AudioNote>[
          AudioNote(
            id: 'aud-exp',
            title: 'Old Clip',
            createdAt: DateTime.utc(2026, 1, 1),
            durationMs: 1000,
          ),
        ],
      );

      final recentTrashNb = Notebook(
        id: 'nb-recent-trash',
        title: 'Recent Trash',
        coverColorValue: 0xFF16A34A,
        createdAt: DateTime.utc(2026, 12, 18),
        updatedAt: DateTime.utc(2026, 12, 18),
        deletedAt: DateTime.now().toUtc().subtract(const Duration(days: 2)),
        pages: <NotePage>[
          NotePage(
            id: 'p-rec',
            index: 0,
            images: <PageImage>[
              PageImage(
                id: 'pi-empty',
                imageRefId: 'img-empty',
                x: 0,
                y: 0,
                width: 50,
                height: 50,
              ),
            ],
          ),
        ],
      );

      final activeNb = Notebook(
        id: 'nb-active',
        title: 'Active Note',
        coverColorValue: 0xFF9333EA,
        createdAt: DateTime.utc(2026, 12, 20),
        updatedAt: DateTime.utc(2026, 12, 20),
        pages: <NotePage>[
          NotePage(
            id: 'p-act',
            index: 0,
            images: <PageImage>[
              PageImage(
                id: 'pi-shared-2',
                imageRefId: 'img-shared',
                x: 0,
                y: 0,
                width: 50,
                height: 50,
              ),
            ],
          ),
        ],
      );

      final repo = LocalNotebookRepository(backend: backend);
      await repo.saveWorkspace(
        WorkspaceSnapshot(
          notebooks: <Notebook>[expiredNb, recentTrashNb, activeNb],
          folders: const <NoteFolder>[],
        ),
      );

      final controller = NoteflowController(
        repository: repo,
        pdfStorage: pdfStorage,
        imageStorage: imageStorage,
        audioStorage: audioStorage,
      );
      await controller.initialize();
      addTearDown(controller.dispose);
      await Future<void>.delayed(Duration.zero);

      // Expired >30d item was auto-purged on initialize, cleaning its unique assets
      // while preserving shared and non-expired assets.
      expect(controller.findNotebook('nb-expired'), isNull);
      expect(controller.findNotebook('nb-recent-trash'), isNotNull);
      expect(controller.findNotebook('nb-active'), isNotNull);
      expect(pdfStorage.contains('pdf-exp'), isFalse);
      expect(imageStorage.contains('img-exp'), isFalse);
      expect(audioStorage.contains('aud-exp'), isFalse);
      expect(imageStorage.contains('img-shared'), isTrue);
      expect(imageStorage.contains('img-empty'), isTrue);

      // Empty Trash removes recentTrashNb and cleans up its orphaned image.
      controller.emptyTrash();
      await Future<void>.delayed(Duration.zero);
      expect(controller.findNotebook('nb-recent-trash'), isNull);
      expect(controller.trashedCount, 0);
      expect(imageStorage.contains('img-empty'), isFalse);
      expect(imageStorage.contains('img-shared'), isTrue);
    });

    test(
        'permanentlyDeleteNotebook, explicit purgeExpiredTrash, and deleteFolder preserve integrity and clean orphaned assets',
        () async {
      final pdfStorage = InMemoryPdfStorage();
      final imageStorage = InMemoryImageStorage();
      final audioStorage = InMemoryAudioStorage();
      final controller = NoteflowController(
        repository: LocalNotebookRepository(backend: InMemoryStorageBackend()),
        pdfStorage: pdfStorage,
        imageStorage: imageStorage,
        audioStorage: audioStorage,
      );
      await controller.initialize();
      addTearDown(controller.dispose);

      await pdfStorage.savePdfBytes('pdf-perm', Uint8List.fromList(<int>[1]));
      await imageStorage.saveImageBytes('img-perm', Uint8List.fromList(<int>[2]));
      await audioStorage.saveAudioBytes('aud-perm', Uint8List.fromList(<int>[3]));
      await imageStorage.saveImageBytes('img-keep', Uint8List.fromList(<int>[4]));

      final folder = controller.createFolder(name: 'Projects');
      final nbKeep = controller.createNotebook(
        title: 'Keep Me',
        folderId: folder.id,
      );
      controller.updateNotebook(
        nbKeep.copyWith(
          pages: <NotePage>[
            nbKeep.pages.first.copyWith(
              images: <PageImage>[
                PageImage(
                  id: 'pi-keep',
                  imageRefId: 'img-keep',
                  x: 0,
                  y: 0,
                  width: 40,
                  height: 40,
                ),
              ],
            ),
          ],
        ),
      );

      final nbDelete = controller.createNotebook(
        title: 'Delete Forever',
        folderId: folder.id,
      );
      controller.updateNotebook(
        nbDelete.copyWith(
          pages: <NotePage>[
            nbDelete.pages.first.copyWith(
              pdfDocumentId: 'pdf-perm',
              images: <PageImage>[
                PageImage(
                  id: 'pi-perm',
                  imageRefId: 'img-perm',
                  x: 0,
                  y: 0,
                  width: 40,
                  height: 40,
                ),
                PageImage(
                  id: 'pi-shared-keep',
                  imageRefId: 'img-keep',
                  x: 50,
                  y: 0,
                  width: 40,
                  height: 40,
                ),
              ],
            ),
          ],
          audioNotes: <AudioNote>[
            AudioNote(
              id: 'aud-perm',
              title: 'Voice Memo',
              createdAt: DateTime.utc(2026, 12, 20),
              durationMs: 1200,
            ),
          ],
        ),
      );

      // Deleting folder cleanly unfiles active notebook without orphaning or trashing it.
      controller.deleteFolder(folder.id);
      expect(controller.findNotebook(nbKeep.id)!.folderId, isNull);
      expect(controller.findNotebook(nbKeep.id)!.isTrashed, isFalse);

      // Direct permanentlyDeleteNotebook removes notebook and its unique assets only.
      controller.moveToTrash(nbDelete.id);
      controller.permanentlyDeleteNotebook(nbDelete.id);
      await Future<void>.delayed(Duration.zero);
      expect(controller.findNotebook(nbDelete.id), isNull);
      expect(pdfStorage.contains('pdf-perm'), isFalse);
      expect(imageStorage.contains('img-perm'), isFalse);
      expect(audioStorage.contains('aud-perm'), isFalse);
      expect(imageStorage.contains('img-keep'), isTrue);

      // Explicit purgeExpiredTrash honors custom reference clock & 30-day retention.
      final nbOld = controller.createNotebook(title: 'Aged Trash');
      final deletedTime = DateTime.utc(2026, 11, 1);
      controller.moveToTrash(nbOld.id, now: deletedTime);
      expect(
        controller.purgeExpiredTrash(
          retention: const Duration(days: 30),
          now: deletedTime.add(const Duration(days: 29)),
        ),
        0,
      );
      expect(controller.findNotebook(nbOld.id), isNotNull);
      expect(
        controller.purgeExpiredTrash(
          retention: const Duration(days: 30),
          now: deletedTime.add(const Duration(days: 30)),
        ),
        1,
      );
      expect(controller.findNotebook(nbOld.id), isNull);
    });
  });

  group('Trash Library UI', () {
    testWidgets(
        'Move to Trash shows SnackBar Undo, Trash view shows retention banner/Empty Trash/days left/Restore/Delete Permanently and blocks editing at 320x800 Slide Over',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final controller = NoteflowController(
        repository: LocalNotebookRepository(backend: InMemoryStorageBackend()),
      );
      await controller.initialize();
      addTearDown(controller.dispose);

      final nb1 = controller.createNotebook(title: 'Calculus Notes');
      final nb2 = controller.createNotebook(title: 'Chemistry Lab');

      await tester.pumpWidget(NoteFlowApp(controller: controller));
      await tester.pumpAndSettle();

      // Move Calculus Notes to Trash via its card options menu.
      final calcCard = find.widgetWithText(NotebookCard, 'Calculus Notes');
      await tester.ensureVisible(calcCard);
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: calcCard,
          matching: find.byTooltip('Notebook options'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();

      // SnackBar appears with Undo action, restoring immediately on tap.
      expect(find.text('Moved "Calculus Notes" to Trash'), findsOneWidget);
      expect(find.text('Undo'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(controller.findNotebook(nb1.id)!.isTrashed, isFalse);

      // Trash both notebooks and open Sidebar -> Trash.
      controller.moveToTrash(nb1.id);
      controller.moveToTrash(nb2.id);
      await tester.pumpAndSettle();

      // Open drawer in 320x800 Slide Over mode.
      await tester.tap(find.byTooltip('Open sidebar'));
      await tester.pumpAndSettle();

      final trashNav = find.byKey(const ValueKey<String>('sidebar-trash-nav'));
      expect(trashNav, findsOneWidget);
      expect(
        find.descendant(of: trashNav, matching: find.text('2')),
        findsOneWidget,
      );
      await tester.tap(trashNav);
      await tester.pumpAndSettle();

      // Retention banner + Empty Trash + days left labels + >=44px hit targets.
      expect(
        find.text('Items in Trash are permanently deleted after 30 days.'),
        findsOneWidget,
      );
      final emptyTrashBtn =
          find.byKey(const ValueKey<String>('empty-trash-button'));
      expect(emptyTrashBtn, findsOneWidget);
      expect(tester.getSize(emptyTrashBtn).height, greaterThanOrEqualTo(44.0));

      expect(find.text('30 days left'), findsWidgets);

      final restoreBtn =
          find.byKey(ValueKey<String>('trash-restore-${nb1.id}'));
      final deleteForeverBtn =
          find.byKey(ValueKey<String>('trash-delete-forever-${nb1.id}'));
      expect(tester.getSize(restoreBtn).width, greaterThanOrEqualTo(44.0));
      expect(tester.getSize(restoreBtn).height, greaterThanOrEqualTo(44.0));
      expect(
        tester.getSize(deleteForeverBtn).width,
        greaterThanOrEqualTo(44.0),
      );
      expect(
        tester.getSize(deleteForeverBtn).height,
        greaterThanOrEqualTo(44.0),
      );

      // Tapping a trashed notebook does NOT open EditorScreen; prompts to restore first.
      await tester.tap(find.text('Calculus Notes'));
      await tester.pumpAndSettle();
      expect(find.text('Notebook is in Trash'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      // Restore nb1 via card Restore button.
      await tester.tap(restoreBtn);
      await tester.pumpAndSettle();
      expect(controller.findNotebook(nb1.id)!.isTrashed, isFalse);
      expect(controller.trashedCount, 1);

      // Empty Trash confirmation removes remaining trashed notebook (nb2).
      await tester.tap(emptyTrashBtn);
      await tester.pumpAndSettle();
      expect(find.text('Empty Trash?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Empty Trash'));
      await tester.pumpAndSettle();

      expect(controller.trashedCount, 0);
      expect(find.text('Trash is empty'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
