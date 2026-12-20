import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noteflow/app.dart';
import 'package:noteflow/core/theme/app_theme.dart';
import 'package:noteflow/core/theme/app_theme_tokens.dart';
import 'package:noteflow/features/library/bulk_action_bar.dart';
import 'package:noteflow/features/library/library_screen.dart';
import 'package:noteflow/features/library/new_notebook_dialog.dart';
import 'package:noteflow/features/library/notebook_card.dart';
import 'package:noteflow/features/library/tag_tree.dart';
import 'package:noteflow/models/models.dart';
import 'package:noteflow/state/noteflow_controller.dart';
import 'package:noteflow/storage/in_memory_pdf_storage.dart';
import 'package:noteflow/storage/in_memory_storage_backend.dart';
import 'package:noteflow/storage/notebook_backup.dart';
import 'package:noteflow/storage/notebook_backup_io.dart';
import 'package:noteflow/storage/notebook_repository.dart';

class _CountingNotebookRepository extends LocalNotebookRepository {
  _CountingNotebookRepository({required super.backend})
      : super(debounceDuration: const Duration(milliseconds: 5));

  int scheduleSaveCount = 0;

  @override
  void scheduleSave(WorkspaceSnapshot snapshot) {
    scheduleSaveCount++;
    super.scheduleSave(snapshot);
  }
}

Notebook _makeNotebook({
  required String id,
  required String title,
  String? folderId,
  List<String> tags = const <String>[],
  bool pinned = false,
  NotebookCoverStyle coverStyle = NotebookCoverStyle.minimalSolid,
  String? pdfDocumentId,
}) {
  final now = DateTime.utc(2026, 12, 20, 12, 0, 0);
  return Notebook(
    id: id,
    title: title,
    folderId: folderId,
    tags: tags,
    pinned: pinned,
    coverColorValue: 0xFF2F5D8C,
    coverStyle: coverStyle,
    createdAt: now,
    updatedAt: now,
    pages: <NotePage>[
      NotePage(
        id: '$id-p1',
        index: 0,
        pdfDocumentId: pdfDocumentId,
        pdfPageNumber: pdfDocumentId == null ? null : 1,
        layers: <NoteLayer>[
          NoteLayer(
            id: '$id-l1',
            name: 'Layer 1',
            strokes: <Stroke>[
              Stroke(
                id: '$id-s1',
                toolType: StrokeToolType.pen,
                colorValue: 0xFF1C1C1E,
                baseWidth: 2.5,
                points: const <StrokePoint>[
                  StrokePoint(x: 10, y: 10, timestampMs: 1),
                  StrokePoint(x: 40, y: 30, timestampMs: 20),
                ],
              ),
            ],
          ),
        ],
      ),
    ],
  );
}

void main() {
  group('Hierarchical #parent/child tag tree', () {
    test('builds sorted tree with deduplicated parent counts and ignores malformed tags',
        () {
      final notebooks = <Notebook>[
        _makeNotebook(
          id: 'nb-1',
          title: 'Gen AI',
          tags: const <String>[
            '#ml/gans',
            '#ml/transformers',
            '#ML',
            '   ',
            '###',
            '///',
          ],
        ),
        _makeNotebook(
          id: 'nb-2',
          title: 'Transformers Deep Dive',
          tags: const <String>['#ml/transformers', '#deep/a/b/c'],
        ),
        _makeNotebook(
          id: 'nb-3',
          title: 'Daily Scratchpad',
          tags: const <String>['#notes'],
        ),
      ];

      final tree = buildTagTree(notebooks);
      expect(
        tree.map((TagTreeNode n) => n.segment).toList(),
        equals(const <String>['deep', 'ml', 'notes']),
      );

      final mlNode = tree[1];
      expect(mlNode.fullTag, '#ml');
      expect(mlNode.depth, 0);
      // nb-1 has #ml/gans, #ml/transformers, and #ML — must count ONCE!
      expect(mlNode.notebookCount, 2);
      expect(mlNode.hasChildren, isTrue);
      expect(
        mlNode.children.map((TagTreeNode c) => c.fullTag).toList(),
        equals(const <String>['#ml/gans', '#ml/transformers']),
      );
      expect(mlNode.children[0].notebookCount, 1);
      expect(mlNode.children[1].notebookCount, 2);

      // Deeply nested #deep/a/b/c
      final deep = tree[0];
      expect(deep.fullTag, '#deep');
      expect(deep.notebookCount, 1);
      expect(deep.children.single.fullTag, '#deep/a');
      expect(deep.children.single.depth, 1);
      expect(deep.children.single.children.single.fullTag, '#deep/a/b');
      expect(deep.children.single.children.single.depth, 2);
      expect(
        deep.children.single.children.single.children.single.fullTag,
        '#deep/a/b/c',
      );
      expect(
        deep.children.single.children.single.children.single.depth,
        3,
      );

      // Flat tag #notes
      final notes = tree[2];
      expect(notes.fullTag, '#notes');
      expect(notes.hasChildren, isFalse);
      expect(notes.notebookCount, 1);
    });

    test('parent tag filter includes all descendants while child narrows',
        () async {
      final repo = LocalNotebookRepository(backend: InMemoryStorageBackend());
      final controller = NoteflowController(repository: repo);
      await controller.initialize();
      addTearDown(controller.dispose);

      controller.createNotebook(title: 'GANs', tags: const <String>['#ml/gans']);
      controller.createNotebook(
        title: 'Attention',
        tags: const <String>['#ml/transformers'],
      );
      controller.createNotebook(title: 'Cooking', tags: const <String>['#life']);

      controller.setFilterTag('#ml');
      expect(
        controller.filteredNotebooks.map((Notebook n) => n.title).toSet(),
        equals(const <String>{'GANs', 'Attention'}),
      );

      controller.setFilterTag('#ml/gans');
      expect(
        controller.filteredNotebooks.map((Notebook n) => n.title).toList(),
        equals(const <String>['GANs']),
      );
    });
  });

  group('Bulk actions and orphaned PDF cleanup', () {
    test(
        'bulkMoveToFolder, bulkAddTags, bulkRemoveTags, bulkSetPinned, and bulkDeleteNotebooks each persist once',
        () async {
      final backend = InMemoryStorageBackend();
      final repo = _CountingNotebookRepository(backend: backend);
      final pdfStorage = InMemoryPdfStorage(<String, Uint8List>{
        'pdf-orphan': Uint8List.fromList(const <int>[1, 2, 3]),
        'pdf-shared': Uint8List.fromList(const <int>[4, 5, 6]),
      });
      final controller = NoteflowController(
        repository: repo,
        pdfStorage: pdfStorage,
      );
      await controller.initialize();
      addTearDown(controller.dispose);

      final folder = controller.createFolder(name: 'ML Course');
      final nb1 = _makeNotebook(
        id: 'b1',
        title: 'Orphan PDF NB',
        tags: const <String>['#ml/gans', '#draft'],
        pdfDocumentId: 'pdf-orphan',
      );
      final nb2 = _makeNotebook(
        id: 'b2',
        title: 'Shared PDF NB 1',
        tags: const <String>['#draft'],
        pdfDocumentId: 'pdf-shared',
      );
      final nb3 = _makeNotebook(
        id: 'b3',
        title: 'Shared PDF NB 2',
        pdfDocumentId: 'pdf-shared',
      );
      controller.importNotebook(nb1);
      controller.importNotebook(nb2);
      controller.importNotebook(nb3);

      final targetIds = <String>{'b1', 'b2'};
      repo.scheduleSaveCount = 0;

      // Unknown folderId is a safe no-op.
      controller.bulkMoveToFolder(targetIds, 'non-existent-folder');
      expect(repo.scheduleSaveCount, 0);

      controller.bulkMoveToFolder(targetIds, folder.id);
      expect(repo.scheduleSaveCount, 1);
      expect(controller.findNotebook('b1')!.folderId, folder.id);
      expect(controller.findNotebook('b2')!.folderId, folder.id);
      expect(controller.findNotebook('b3')!.folderId, isNull);

      controller.bulkMoveToFolder(targetIds, null);
      expect(repo.scheduleSaveCount, 2);
      expect(controller.findNotebook('b1')!.folderId, isNull);
      expect(controller.findNotebook('b2')!.folderId, isNull);

      controller.bulkAddTags(targetIds, const <String>['exam', '#ML/gans', ' ']);
      expect(repo.scheduleSaveCount, 3);
      expect(controller.findNotebook('b1')!.tags, contains('#exam'));
      expect(controller.findNotebook('b1')!.tags.length, 3); // no dup #ML/gans
      expect(controller.findNotebook('b2')!.tags, contains('#exam'));
      expect(controller.findNotebook('b2')!.tags, contains('#ML/gans'));

      controller.bulkRemoveTags(targetIds, const <String>['#DRAFT']);
      expect(repo.scheduleSaveCount, 4);
      expect(controller.findNotebook('b1')!.tags, isNot(contains('#draft')));
      expect(controller.findNotebook('b2')!.tags, isNot(contains('#draft')));

      controller.bulkSetPinned(targetIds, true);
      expect(repo.scheduleSaveCount, 5);
      expect(controller.findNotebook('b1')!.pinned, isTrue);
      expect(controller.findNotebook('b2')!.pinned, isTrue);

      controller.bulkSetPinned(targetIds, false);
      expect(repo.scheduleSaveCount, 6);
      expect(controller.findNotebook('b1')!.pinned, isFalse);
      expect(controller.findNotebook('b2')!.pinned, isFalse);

      // Delete b1 + b2: pdf-orphan must be cleaned up, pdf-shared must survive.
      controller.bulkDeleteNotebooks(targetIds);
      expect(repo.scheduleSaveCount, 7);
      expect(controller.findNotebook('b1'), isNull);
      expect(controller.findNotebook('b2'), isNull);
      expect(controller.findNotebook('b3'), isNotNull);

      await Future<void>.delayed(Duration.zero);
      expect(pdfStorage.contains('pdf-orphan'), isFalse);
      expect(pdfStorage.contains('pdf-shared'), isTrue);
    });
  });

  group('NotebookCoverStyle JSON backwards compatibility', () {
    test('defaults missing/unknown coverStyle to minimalSolid and round-trips all styles',
        () {
      final legacyJson = <String, dynamic>{
        'id': 'legacy-1',
        'title': 'Legacy Note',
        'tags': <String>['#history'],
        'pinned': false,
        'coverColorValue': 0xFF2F5D8C,
        'createdAt': '2026-12-01T10:00:00.000Z',
        'updatedAt': '2026-12-01T10:00:00.000Z',
      };
      final fromLegacy = Notebook.fromJson(legacyJson);
      expect(fromLegacy.coverStyle, NotebookCoverStyle.minimalSolid);

      final fromUnknown = Notebook.fromJson(
        <String, dynamic>{...legacyJson, 'coverStyle': 'leatherGold'},
      );
      expect(fromUnknown.coverStyle, NotebookCoverStyle.minimalSolid);

      for (final style in NotebookCoverStyle.values) {
        final nb = _makeNotebook(
          id: 'nb-${style.name}',
          title: 'Style ${style.name}',
          coverStyle: style,
        );
        final decoded = Notebook.fromJson(
          jsonDecode(jsonEncode(nb.toJson())) as Map<String, dynamic>,
        );
        expect(decoded, equals(nb));
        expect(decoded.hashCode, equals(nb.hashCode));
        expect(decoded.coverStyle, style);
      }

      final a = _makeNotebook(
        id: 'eq',
        title: 'Eq',
        coverStyle: NotebookCoverStyle.minimalSolid,
      );
      final b = a.copyWith(coverStyle: NotebookCoverStyle.cleanGridAccent);
      expect(a == b, isFalse);
    });
  });

  group('.noteflow.json backup export/import', () {
    test('sanitizeBackupFileName produces clean safe filename', () {
      expect(
        sanitizeBackupFileName('Linear Algebra / Lecture #1!'),
        'linear-algebra-lecture-1.noteflow.json',
      );
      expect(sanitizeBackupFileName('   !!!   '), 'notebook.noteflow.json');
    });

    test('round-trips notebook with bundled PDF bytes and handles ID collisions safely',
        () async {
      final originalPdfBytes = Uint8List.fromList(<int>[37, 80, 68, 70, 45, 49, 46, 55]);
      final pdfStorage = InMemoryPdfStorage(<String, Uint8List>{
        'doc-orig': originalPdfBytes,
      });
      final repo = LocalNotebookRepository(backend: InMemoryStorageBackend());
      final controller = NoteflowController(
        repository: repo,
        pdfStorage: pdfStorage,
      );
      await controller.initialize();
      addTearDown(controller.dispose);

      final nb = _makeNotebook(
        id: 'nb-export',
        title: 'Exported PDF Notebook',
        tags: const <String>['#ml/gans'],
        coverStyle: NotebookCoverStyle.subtleSpine,
        pdfDocumentId: 'doc-orig',
      ).copyWith(
        pages: <NotePage>[
          NotePage(
            id: 'p-1',
            index: 0,
            pdfDocumentId: 'doc-orig',
            pdfPageNumber: 1,
            layers: <NoteLayer>[NoteLayer(id: 'l-1', name: 'Layer 1')],
          ),
          NotePage(
            id: 'p-2',
            index: 1,
            pdfDocumentId: 'doc-orig',
            pdfPageNumber: 2,
            layers: <NoteLayer>[NoteLayer(id: 'l-2', name: 'Layer 1')],
          ),
        ],
      );
      controller.importNotebook(nb);

      String? capturedFileName;
      String? capturedJson;
      final exportResult = await exportNotebookBackup(
        nb,
        pdfStorage: pdfStorage,
        exportedAt: DateTime.utc(2026, 12, 20, 12, 0, 0),
        fileWriter: (String fileName, String jsonContent) async {
          capturedFileName = fileName;
          capturedJson = jsonContent;
          return '/mock/exports/$fileName';
        },
      );

      expect(exportResult.fileName, 'exported-pdf-notebook.noteflow.json');
      expect(exportResult.savedPath, '/mock/exports/exported-pdf-notebook.noteflow.json');
      expect(capturedFileName, exportResult.fileName);
      expect(capturedJson, isNotNull);

      // Re-import into same controller -> must generate fresh notebook/page/PDF IDs
      // and remap both pages to the SAME new PDF ID without overwriting original!
      final imported = await importNotebookBackupFromBytes(
        Uint8List.fromList(utf8.encode(capturedJson!)),
        controller: controller,
      );

      expect(imported.id, isNot(nb.id));
      expect(imported.title, nb.title);
      expect(imported.coverStyle, NotebookCoverStyle.subtleSpine);
      expect(imported.tags, nb.tags);
      expect(imported.pages.length, 2);
      expect(imported.pages[0].id, isNot('p-1'));
      expect(imported.pages[1].id, isNot('p-2'));

      final newPdfId = imported.pages[0].pdfDocumentId;
      expect(newPdfId, isNotNull);
      expect(newPdfId, isNot('doc-orig'));
      expect(imported.pages[1].pdfDocumentId, newPdfId);

      // Original & imported PDFs both exist cleanly.
      expect(await pdfStorage.loadPdfBytes('doc-orig'), equals(originalPdfBytes));
      expect(await pdfStorage.loadPdfBytes(newPdfId!), equals(originalPdfBytes));
    });

    test('rejects corrupt/non-NoteFlow backup payloads without mutating library state',
        () async {
      final repo = LocalNotebookRepository(backend: InMemoryStorageBackend());
      final controller = NoteflowController(repository: repo);
      await controller.initialize();
      addTearDown(controller.dispose);
      final initialCount = controller.notebooks.length;

      final badPayloads = <String>[
        'not json at all',
        '[]',
        jsonEncode(<String, dynamic>{'format': 'other-app', 'version': 1}),
        jsonEncode(<String, dynamic>{
          'format': kNotebookBackupFormat,
          'version': 99,
          'notebook': <String, dynamic>{},
        }),
        jsonEncode(<String, dynamic>{
          'format': kNotebookBackupFormat,
          'version': 1,
          'notebook': <String, dynamic>{'id': 'missing-fields'},
        }),
        jsonEncode(<String, dynamic>{
          'format': kNotebookBackupFormat,
          'version': 1,
          'notebook': _makeNotebook(id: 'ok', title: 'OK').toJson(),
          'pdfs': <String, dynamic>{'doc-1': '!!!not-valid-base64!!!'},
        }),
      ];

      for (final payload in badPayloads) {
        await expectLater(
          () => importNotebookBackupFromBytes(
            Uint8List.fromList(utf8.encode(payload)),
            controller: controller,
          ),
          throwsA(isA<NotebookBackupException>()),
        );
      }
      expect(controller.notebooks.length, initialCount);
    });

    test('IO saveNotebookBackupFile writes to noteflow/exports directory',
        () async {
      final tempDir = await Directory.systemTemp.createTemp('noteflow_backup_test_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final path = await saveNotebookBackupFile(
        'My Notes.noteflow.json',
        '{"hello":"world"}',
        directoryProvider: () async => tempDir,
      );
      expect(path, isNotNull);
      final savedFile = File(path!);
      expect(await savedFile.exists(), isTrue);
      expect(await savedFile.readAsString(), '{"hello":"world"}');
      expect(path.contains('noteflow'), isTrue);
      expect(path.contains('exports'), isTrue);
    });
  });

  group('Library Pro widget verification', () {
    testWidgets(
        'Hierarchical #TAGS sidebar expands/collapses, shows deduplicated counts, and keeps >=44px hit targets',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1194, 834);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final repo = LocalNotebookRepository(backend: InMemoryStorageBackend());
      final controller = NoteflowController(repository: repo);
      await controller.initialize();
      addTearDown(controller.dispose);

      controller.createNotebook(
        title: 'ML Survey',
        tags: const <String>['#ml/gans', '#ml/transformers'],
      );
      controller.createNotebook(
        title: 'GAN Paper',
        tags: const <String>['#ml/gans'],
      );

      await tester.pumpWidget(NoteFlowApp(controller: controller));
      await tester.pumpAndSettle();

      expect(find.text('#ml'), findsOneWidget);
      expect(find.text('gans'), findsOneWidget);
      expect(find.text('transformers'), findsOneWidget);

      final collapseBtn = find.byTooltip('Collapse #ml');
      expect(collapseBtn, findsOneWidget);
      final btnSize = tester.getSize(collapseBtn);
      expect(btnSize.width, greaterThanOrEqualTo(44.0));
      expect(btnSize.height, greaterThanOrEqualTo(44.0));

      // Collapse #ml -> children hide cleanly.
      await tester.tap(collapseBtn);
      await tester.pumpAndSettle();
      expect(find.text('gans'), findsNothing);
      expect(find.text('transformers'), findsNothing);

      // Re-expand #ml -> children return.
      await tester.tap(find.byTooltip('Expand #ml'));
      await tester.pumpAndSettle();
      expect(find.text('gans'), findsOneWidget);
      expect(find.text('transformers'), findsOneWidget);

      // Clicking parent #ml filters both ML notebooks.
      await tester.tap(find.text('#ml'));
      await tester.pumpAndSettle();
      expect(find.text('ML Survey'), findsOneWidget);
      expect(find.text('GAN Paper'), findsOneWidget);
      expect(find.text('Welcome to NoteFlow'), findsNothing);

      // Clicking child #ml/transformers narrows to ML Survey only.
      await tester.tap(find.text('transformers'));
      await tester.pumpAndSettle();
      expect(find.text('ML Survey'), findsOneWidget);
      expect(find.text('GAN Paper'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'Select mode & BulkActionBar stay overflow-free at 320x800 Slide Over and update selection cleanly',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final repo = LocalNotebookRepository(backend: InMemoryStorageBackend());
      final controller = NoteflowController(repository: repo);
      await controller.initialize();
      addTearDown(controller.dispose);

      controller.createNotebook(
        title: 'Spine Note',
        coverStyle: NotebookCoverStyle.subtleSpine,
      );
      controller.createNotebook(
        title: 'Grid Note',
        coverStyle: NotebookCoverStyle.cleanGridAccent,
      );

      await tester.pumpWidget(NoteFlowApp(controller: controller));
      await tester.pumpAndSettle();
      expect(find.byType(LibraryScreen), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Enter Select mode.
      await tester.tap(find.byTooltip('Select notebooks'));
      await tester.pumpAndSettle();
      expect(find.byType(BulkActionBar), findsOneWidget);
      expect(find.text('0 selected'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Tapping a card selects it instead of opening EditorScreen.
      await tester.tap(find.text('Spine Note'));
      await tester.pumpAndSettle();
      expect(find.text('1 selected'), findsOneWidget);
      expect(find.byType(LibraryScreen), findsOneWidget);

      // Select All selects every visible notebook.
      await tester.tap(find.text('Select All'));
      await tester.pumpAndSettle();
      expect(find.text('3 selected'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Smart pin button pins all selected notebooks (scroll horizontally on 320px).
      await tester.ensureVisible(find.text('Pin'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pin'));
      await tester.pumpAndSettle();
      expect(controller.notebooks.every((Notebook n) => n.pinned), isTrue);
      // Button switches to Unpin now that all are pinned.
      expect(find.text('Unpin'), findsOneWidget);

      // Verify Clear Selection & Done.
      await tester.tap(find.text('Clear Selection'));
      await tester.pumpAndSettle();
      expect(find.text('0 selected'), findsOneWidget);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.byType(BulkActionBar), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'New & Edit Notebook dialogs customize cover style without overflow at 320x800',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final repo = LocalNotebookRepository(backend: InMemoryStorageBackend());
      final controller = NoteflowController(repository: repo);
      await controller.initialize();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.buildTheme(AppThemeMode.lightPaper),
          home: LibraryScreen(
            controller: controller,
            onOpenNotebook: (_, _) {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open Edit dialog for the seeded notebook directly via helper.
      final welcome = controller.notebooks.first;
      showEditNotebookDialog(
        tester.element(find.byType(LibraryScreen)),
        controller: controller,
        notebook: welcome,
      );
      await tester.pumpAndSettle();
      expect(find.text('Edit Notebook'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('Spine'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save Changes'));
      await tester.pumpAndSettle();

      expect(
        controller.findNotebook(welcome.id)!.coverStyle,
        NotebookCoverStyle.subtleSpine,
      );
      expect(find.byType(NotebookCard), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Verify Notebook options menu exposes Edit, Export, and Delete with >=44px trigger.
      final optionsBtn = find.byTooltip('Notebook options');
      final optSize = tester.getSize(optionsBtn);
      expect(optSize.width, greaterThanOrEqualTo(44.0));
      expect(optSize.height, greaterThanOrEqualTo(44.0));

      final importBackupBtn = find.byTooltip('Import backup');
      final importSize = tester.getSize(importBackupBtn);
      expect(importSize.width, greaterThanOrEqualTo(44.0));
      expect(importSize.height, greaterThanOrEqualTo(44.0));

      await tester.tap(optionsBtn);
      await tester.pumpAndSettle();
      expect(find.text('Edit cover & details'), findsOneWidget);
      expect(find.text('Export .noteflow.json'), findsOneWidget);
      expect(find.text('Delete'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'Bulk tags dialog adds and removes tags cleanly without disposing controller early',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(420, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final repo = LocalNotebookRepository(backend: InMemoryStorageBackend());
      final controller = NoteflowController(repository: repo);
      await controller.initialize();
      addTearDown(controller.dispose);

      final nbA = controller.createNotebook(
        title: 'Linear Algebra',
        tags: const <String>['#math', '#old'],
      );
      final nbB = controller.createNotebook(
        title: 'Calculus',
        tags: const <String>['#old'],
      );

      await tester.pumpWidget(NoteFlowApp(controller: controller));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Select notebooks'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Linear Algebra'));
      await tester.tap(find.text('Calculus'));
      await tester.pumpAndSettle();
      expect(find.text('2 selected'), findsOneWidget);

      await tester.ensureVisible(find.text('Tags'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tags'));
      await tester.pumpAndSettle();
      expect(find.text('Manage Tags'), findsOneWidget);

      await tester.enterText(
        find.byType(TextField).last,
        '#math/vectors, #exam',
      );
      await tester.tap(find.widgetWithText(FilterChip, '#old'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Apply'));
      // Advance through dialog closing transition to catch premature disposal.
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(
        controller.findNotebook(nbA.id)!.tags,
        containsAll(<String>['#math', '#math/vectors', '#exam']),
      );
      expect(controller.findNotebook(nbA.id)!.tags, isNot(contains('#old')));
      expect(
        controller.findNotebook(nbB.id)!.tags,
        containsAll(<String>['#math/vectors', '#exam']),
      );
      expect(controller.findNotebook(nbB.id)!.tags, isNot(contains('#old')));
    });

    test('no dart:io imports exist outside *_io.dart files', () async {
      final libDir = Directory('lib');
      final dartFiles = libDir
          .listSync(recursive: true)
          .whereType<File>()
          .where((File f) => f.path.endsWith('.dart'));
      final offending = <String>[];
      for (final file in dartFiles) {
        if (file.path.endsWith('_io.dart')) {
          continue;
        }
        final content = await file.readAsString();
        if (RegExp(r"""import\s+['"]dart:io['"]""").hasMatch(content)) {
          offending.add(file.path);
        }
      }
      expect(offending, isEmpty);
    });
  });
}
