import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart' show SystemChannels;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noteflow/core/theme/app_theme.dart';
import 'package:noteflow/core/theme/app_theme_tokens.dart';
import 'package:noteflow/features/editor/editor_controller.dart';
import 'package:noteflow/features/editor/editor_screen.dart';
import 'package:noteflow/features/editor/media/document_scanner_service.dart';
import 'package:noteflow/features/editor/media/image_ocr_service.dart';
import 'package:noteflow/features/library/library_screen.dart';
import 'package:noteflow/features/search/global_search_service.dart';
import 'package:noteflow/features/search/page_search_indexer.dart';
import 'package:noteflow/models/models.dart';
import 'package:noteflow/state/noteflow_controller.dart';
import 'package:noteflow/storage/in_memory_image_storage.dart';
import 'package:noteflow/storage/in_memory_storage_backend.dart';
import 'package:noteflow/storage/notebook_repository.dart';

final Uint8List _kSamplePngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAQAAAAECAYAAACp8Z5+AAAAFklEQVR4AWP4z8DwH4gZGBgYGGAAEgAAsAoBB72v8dUAAAAASUVORK5CYII=',
);

Future<NoteflowController> _createInitializedController({
  InMemoryStorageBackend? backend,
  InMemoryImageStorage? imageStorage,
}) async {
  final repo = LocalNotebookRepository(
    backend: backend ?? InMemoryStorageBackend(),
  );
  final nf = NoteflowController(
    repository: repo,
    imageStorage: imageStorage ?? InMemoryImageStorage(),
  );
  await nf.initialize();
  return nf;
}

Stroke _makeStroke(String id, Offset a, Offset b) {
  return Stroke(
    id: id,
    toolType: StrokeToolType.pen,
    colorValue: 0xFF1C1C1E,
    baseWidth: 3.0,
    points: <StrokePoint>[
      StrokePoint(x: a.dx, y: a.dy, pressure: 0.6, timestampMs: 1),
      StrokePoint(x: b.dx, y: b.dy, pressure: 0.6, timestampMs: 12),
    ],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Phase 6: Global Handwriting, Text & PDF Search', () {
    test('NotePage OCR index fields omit when empty and round-trip cleanly', () {
      final blank = NotePage(id: 'p-blank', index: 0);
      final blankJson = blank.toJson();
      expect(blankJson.containsKey('indexedOcrText'), isFalse);
      expect(blankJson.containsKey('indexedOcrSignature'), isFalse);

      final legacy = NotePage.fromJson(const <String, dynamic>{
        'id': 'p-legacy',
        'index': 0,
      });
      expect(legacy.indexedOcrText, isNull);
      expect(legacy.indexedOcrSignature, isNull);

      final indexed = blank.copyWith(
        indexedOcrText: 'Maxwell Equations',
        indexedOcrSignature: '0123456789abcdef',
      );
      final restored = NotePage.fromJson(
        jsonDecode(jsonEncode(indexed.toJson())) as Map<String, dynamic>,
      );
      expect(restored.indexedOcrText, 'Maxwell Equations');
      expect(restored.indexedOcrSignature, '0123456789abcdef');
    });

    test('PageSearchIndexer deduplicates via signature across handwriting OCR and PDFs',
        () async {
      final nf = await _createInitializedController();
      addTearDown(nf.dispose);

      var ocrCalls = 0;
      var pdfCalls = 0;
      final indexer = PageSearchIndexer(
        noteflowController: nf,
        ocrService: _CountingOcrService(
          onRecognize: () {
            ocrCalls++;
            return 'Eigenvalue Decomposition';
          },
        ),
        pdfTextExtractor: (String docId, int pageNo) async {
          pdfCalls++;
          return 'Linear Algebra Chapter $pageNo';
        },
        strokeRenderer: (NotePage _) async => Uint8List.fromList(<int>[1, 2, 3]),
      );
      addTearDown(indexer.dispose);

      final nb = nf.notebooks.first;
      final page = nb.pages.first.copyWith(
        pdfDocumentId: 'pdf-doc-1',
        pdfPageNumber: 2,
        layers: <NoteLayer>[
          NoteLayer(
            id: nb.pages.first.layers.first.id,
            name: 'Layer 1',
            strokes: <Stroke>[
              _makeStroke('s-hand', const Offset(40, 40), const Offset(160, 80)),
            ],
          ),
        ],
      );
      nf.updateNotebook(nb.copyWith(pages: <NotePage>[page]));

      // First index pass extracts PDF text + runs handwriting OCR.
      final firstUpdated = await indexer.indexPage(nb.id, page.id);
      expect(firstUpdated, isTrue);
      expect(ocrCalls, 1);
      expect(pdfCalls, 1);

      final indexedPage = nf.findNotebook(nb.id)!.pages.first;
      expect(indexedPage.indexedOcrText, contains('Linear Algebra Chapter 2'));
      expect(indexedPage.indexedOcrText, contains('Eigenvalue Decomposition'));
      expect(indexedPage.indexedOcrSignature, computePageSearchSignature(indexedPage));

      // Second pass on unchanged page must skip both OCR and PDF extraction.
      final secondUpdated = await indexer.indexPage(nb.id, page.id);
      expect(secondUpdated, isFalse);
      expect(ocrCalls, 1);
      expect(pdfCalls, 1);

      // Adding a stroke updates signature and triggers re-indexing.
      final editedPage = indexedPage.copyWith(
        layers: <NoteLayer>[
          indexedPage.layers.first.copyWith(
            strokes: <Stroke>[
              ...indexedPage.layers.first.strokes,
              _makeStroke('s-hand-2', const Offset(50, 120), const Offset(180, 140)),
            ],
          ),
        ],
      );
      nf.updateNotebook(nf.findNotebook(nb.id)!.copyWith(pages: <NotePage>[editedPage]));
      final thirdUpdated = await indexer.indexPage(nb.id, page.id);
      expect(thirdUpdated, isTrue);
      expect(ocrCalls, 2);
      expect(pdfCalls, 2);

      // Global search matches handwriting OCR, PDF text, text boxes, titles, and tags.
      final groups = searchWorkspaceNotebooks(nf.notebooks, 'Eigenvalue');
      expect(groups, hasLength(1));
      expect(groups.first.hits.single.locationLabel, 'Welcome to NoteFlow · Page 1');
      expect(groups.first.hits.single.matchLength, 'Eigenvalue'.length);
    });

    testWidgets(
        'Global Search modal indexes on demand, highlights snippets, and 1-tap jumps to exact notebook & page',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1194, 834);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final nf = await _createInitializedController();
      addTearDown(nf.dispose);

      final targetNb = nf.createNotebook(
        title: 'Quantum Mechanics',
        tags: const <String>['#physics'],
      );
      final page2 = NotePage(
        id: 'qm-page-2',
        index: 1,
        layers: <NoteLayer>[
          NoteLayer(
            id: 'qm-l2',
            name: 'Layer 1',
            strokes: <Stroke>[
              _makeStroke('qm-s1', const Offset(30, 30), const Offset(140, 60)),
            ],
          ),
        ],
        textBoxes: <PageTextBox>[
          PageTextBox(
            id: 'qm-tb-1',
            text: 'Hamiltonian Operator notes',
            x: 40,
            y: 120,
          ),
        ],
      );
      nf.updateNotebook(
        targetNb.copyWith(pages: <NotePage>[targetNb.pages.first, page2]),
      );

      final indexer = PageSearchIndexer(
        noteflowController: nf,
        ocrService: MockImageOcrService(response: 'Schrodinger Wave Equation'),
        strokeRenderer: (NotePage _) async => Uint8List.fromList(<int>[7, 8, 9]),
      );
      addTearDown(indexer.dispose);

      String? openedNbId;
      int? openedPageIdx;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.buildTheme(AppThemeMode.lightPaper),
          home: LibraryScreen(
            controller: nf,
            searchIndexer: indexer,
            onOpenNotebook: (BuildContext _, String id) => openedNbId = id,
            onOpenNotebookAtPage: (BuildContext _, String id, int pageIdx) {
              openedNbId = id;
              openedPageIdx = pageIdx;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey<String>('library-global-search-button')),
      );
      await tester.pumpAndSettle();

      // Trigger "Index Now" inside Global Search modal.
      await tester.tap(
        find.byKey(const ValueKey<String>('global-search-index-now')),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey<String>('global-search-input')),
        'Schrodinger',
      );
      await tester.pumpAndSettle();

      expect(find.text('Quantum Mechanics · Page 2'), findsOneWidget);

      await tester.tap(find.text('Quantum Mechanics · Page 2'));
      await tester.pumpAndSettle();

      expect(openedNbId, targetNb.id);
      expect(openedPageIdx, 1);
      expect(nf.openNotebookIds, contains(targetNb.id));
    });
  });

  group('Phase 6: Reusable Elements / Stickers Tray', () {
    test('SavedElement normalizes to (0,0), seeds 4 starters, and persists globally',
        () async {
      final rawStroke = _makeStroke(
        'raw-1',
        const Offset(120, 220),
        const Offset(200, 280),
      );
      final normalized = SavedElement.fromSelection(
        id: 'el-1',
        name: 'Diagonal',
        category: 'Math',
        strokes: <Stroke>[rawStroke],
      );
      expect(normalized.strokes.single.points.first.x, lessThan(10.0));
      expect(normalized.strokes.single.points.first.y, lessThan(10.0));
      expect(normalized.width, greaterThanOrEqualTo(80.0));
      expect(normalized.height, greaterThanOrEqualTo(60.0));

      final backend = InMemoryStorageBackend();
      final nf1 = await _createInitializedController(backend: backend);
      expect(nf1.savedElements, hasLength(4));
      expect(
        nf1.savedElements.map((SavedElement e) => e.name),
        containsAll(<String>[
          'Coordinate Axes',
          'Callout Box',
          'Flow Arrow Block',
          'Neural Node Diagram',
        ]),
      );

      final added = nf1.saveElementFromStrokes(
        name: 'My Diagram',
        category: 'Custom',
        strokes: <Stroke>[rawStroke],
      );
      await nf1.flush();
      nf1.dispose();

      final nf2 = await _createInitializedController(backend: backend);
      addTearDown(nf2.dispose);
      expect(nf2.savedElements, hasLength(5));
      expect(
        nf2.savedElements.any((SavedElement e) => e.id == added.id),
        isTrue,
      );
    });

    test('Stamping element uses fresh IDs, selects with Lasso, and supports Undo/Redo',
        () async {
      final nf = await _createInitializedController();
      addTearDown(nf.dispose);

      final editor = EditorController(
        noteflowController: nf,
        notebookId: nf.notebooks.first.id,
      );
      addTearDown(editor.dispose);

      final starter = nf.savedElements.first;
      final ok = editor.stampSavedElement(
        starter,
        center: const Offset(250, 300),
      );
      expect(ok, isTrue);
      expect(editor.selectedElementGroupId, isNotNull);
      expect(editor.isLassoMode, isFalse);
      final stampedStrokes = editor.getSelectedElementGroupStrokes();
      expect(stampedStrokes.length, starter.strokes.length);
      expect(
        stampedStrokes.every(
          (Stroke s) => s.elementGroupId == editor.selectedElementGroupId,
        ),
        isTrue,
      );

      // Fresh IDs — must not collide with starter's internal stroke IDs.
      final starterStrokeIds = starter.strokes.map((Stroke s) => s.id).toSet();
      expect(
        stampedStrokes.map((Stroke s) => s.id).toSet().intersection(starterStrokeIds),
        isEmpty,
      );

      editor.undo();
      expect(editor.currentPage!.layers.first.strokes, isEmpty);
      expect(editor.selectedElementGroupId, isNull);

      editor.redo();
      expect(
        editor.currentPage!.layers.first.strokes,
        hasLength(starter.strokes.length),
      );
    });

    testWidgets('Lasso Save Element & Elements Tray Stamp flow inside EditorScreen',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1194, 834);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final nf = await _createInitializedController();
      addTearDown(nf.dispose);

      final nb = nf.notebooks.first;
      final page = nb.pages.first.copyWith(
        layers: <NoteLayer>[
          NoteLayer(
            id: nb.pages.first.layers.first.id,
            name: 'Layer 1',
            strokes: <Stroke>[
              _makeStroke('draw-1', const Offset(120, 140), const Offset(220, 220)),
            ],
          ),
        ],
      );
      nf.updateNotebook(nb.copyWith(pages: <NotePage>[page]));

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.buildTheme(AppThemeMode.lightPaper),
          home: EditorScreen(
            controller: nf,
            notebookId: nb.id,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open Elements Tray from left tool rail, stamp Callout Box, verify strokes added.
      await tester.tap(find.byTooltip('Elements & Stickers'));
      await tester.pumpAndSettle();

      expect(find.text('Coordinate Axes'), findsOneWidget);
      expect(find.text('Callout Box'), findsOneWidget);
      expect(find.text('Flow Arrow Block'), findsOneWidget);
      expect(find.text('Neural Node Diagram'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey<String>('stamp-element-starter-callout-box')),
      );
      await tester.pumpAndSettle();

      // Stamping automatically selects the sticker directly via DirectStickerOverlay.
      expect(
        find.byKey(const ValueKey<String>('sticker-duplicate-button')),
        findsOneWidget,
      );
      final countAfterStamp =
          nf.findNotebook(nb.id)!.pages.first.layers.first.strokes.length;
      expect(countAfterStamp, greaterThan(1));

      // Switch to Lasso, circle draw-1, and save it as a custom element.
      await tester.tap(find.byTooltip('Lasso'));
      await tester.pumpAndSettle();

      final editorRect = tester.getRect(find.byType(InteractiveViewer));
      final p0 = editorRect.topLeft + const Offset(100, 120);
      final g = await tester.startGesture(p0, kind: PointerDeviceKind.stylus);
      await g.moveTo(editorRect.topLeft + const Offset(360, 120));
      await g.moveTo(editorRect.topLeft + const Offset(360, 380));
      await g.moveTo(editorRect.topLeft + const Offset(100, 380));
      await g.moveTo(p0);
      await g.up();
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('lasso-save-element-button')),
        findsOneWidget,
      );

      // Save the lassoed strokes as a custom element.
      await tester.tap(
        find.byKey(const ValueKey<String>('lasso-save-element-button')),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey<String>('save-element-name-input')),
        'Reusable Box',
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('save-element-confirm-button')),
      );
      await tester.pumpAndSettle();

      expect(
        nf.savedElements.any((SavedElement e) => e.name == 'Reusable Box'),
        isTrue,
      );
    });
  });

  group('Phase 6: In-App Camera Scan (VisionKit)', () {
    testWidgets(
        'Mocked DocumentScannerService places PageImage with Undo/Redo & immediate Copy Text Vision OCR',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1194, 834);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      String? clipboardText;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            final args = call.arguments as Map<dynamic, dynamic>;
            clipboardText = args['text'] as String?;
            return null;
          }
          if (call.method == 'Clipboard.getData') {
            return <String, dynamic>{'text': clipboardText};
          }
          return null;
        },
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        );
      });

      final imgStorage = InMemoryImageStorage();
      final nf = await _createInitializedController(imageStorage: imgStorage);
      addTearDown(nf.dispose);

      final mockScanner = MockDocumentScannerService(
        pages: <Uint8List>[_kSamplePngBytes],
        requiresManualCrop: false,
      );
      final mockOcr = MockImageOcrService(response: 'Whiteboard Agenda');

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.buildTheme(AppThemeMode.lightPaper),
          home: EditorScreen(
            controller: nf,
            notebookId: nf.notebooks.first.id,
            documentScannerService: mockScanner,
            imageOcrService: mockOcr,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey<String>('toolbar-camera-scan')),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();

      expect(mockScanner.scanCount, 1);
      final images = nf.notebooks.first.pages.first.images;
      expect(images, hasLength(1));
      final placed = images.single;
      expect(await imgStorage.loadImageBytes(placed.imageRefId), _kSamplePngBytes);

      // Immediately selected -> Copy Text Vision OCR pill is accessible without extra clicks.
      await tester.tap(
        find.byKey(ValueKey<String>('image-ocr-copy-${placed.id}')),
      );
      await tester.pumpAndSettle();
      expect(clipboardText, 'Whiteboard Agenda');

      // Undo removes the scanned image; Redo restores it.
      await tester.tap(find.byTooltip('Undo'));
      await tester.pumpAndSettle();
      expect(nf.notebooks.first.pages.first.images, isEmpty);

      await tester.tap(find.byTooltip('Redo'));
      await tester.pumpAndSettle();
      expect(nf.notebooks.first.pages.first.images, hasLength(1));
    });

    testWidgets('Global Search and Elements Tray fit cleanly at 320x800 Slide Over',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final nf = await _createInitializedController();
      addTearDown(nf.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.buildTheme(AppThemeMode.lightPaper),
          home: EditorScreen(
            controller: nf,
            notebookId: nf.notebooks.first.id,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.tap(find.byTooltip('Elements & Stickers'));
      await tester.pumpAndSettle();
      expect(find.text('Elements & Stickers'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Dismiss popover by tapping outside, then open Global Search.
      await tester.tapAt(const Offset(200, 120));
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey<String>('editor-global-search-button')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('global-search-dialog')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });
}

class _CountingOcrService implements ImageOcrService {
  _CountingOcrService({required this.onRecognize});

  final String Function() onRecognize;

  @override
  Future<String> recognizeText(Uint8List imageBytes) async => onRecognize();
}
