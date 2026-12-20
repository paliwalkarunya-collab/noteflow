import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noteflow/app.dart';
import 'package:noteflow/features/editor/dockable_toolbar.dart';
import 'package:noteflow/features/editor/editor_controller.dart';
import 'package:noteflow/features/editor/editor_screen.dart';
import 'package:noteflow/features/editor/layers_drawer.dart';
import 'package:noteflow/features/editor/page_controls_bar.dart';
import 'package:noteflow/features/editor/workspace/hsv_color_picker.dart';
import 'package:noteflow/features/library/library_sidebar.dart';
import 'package:noteflow/models/models.dart';
import 'package:noteflow/state/noteflow_controller.dart';
import 'package:noteflow/storage/in_memory_storage_backend.dart';
import 'package:noteflow/storage/notebook_repository.dart';
import 'package:noteflow/storage/storage_backend_io.dart';

Future<({NoteflowController controller, InMemoryStorageBackend backend})>
    _bootEditorApp(
  WidgetTester tester, {
  Size surfaceSize = const Size(1194, 834),
  CanvasMode canvasMode = CanvasMode.fixedPage,
  PageSize pageSize = PageSize.a4,
}) async {
  tester.view.physicalSize = surfaceSize;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final backend = InMemoryStorageBackend();
  final repo = LocalNotebookRepository(
    backend: backend,
    debounceDuration: const Duration(milliseconds: 15),
  );
  final controller = NoteflowController(repository: repo);
  await controller.initialize();
  addTearDown(controller.dispose);

  final nb = controller.createNotebook(
    title: 'Probe Notebook',
    canvasMode: canvasMode,
    pageSize: pageSize,
    template: PaperTemplate.grid,
  );

  await tester.pumpWidget(
    NoteFlowApp(
      key: UniqueKey(),
      controller: controller,
    ),
  );
  await tester.pumpAndSettle();

  await tester.tap(find.text('Probe Notebook'));
  await tester.pumpAndSettle();
  expect(find.byType(EditorScreen), findsOneWidget);
  // Ensure we are looking at nb
  expect(controller.findNotebook(nb.id), isNotNull);

  return (controller: controller, backend: backend);
}

void main() {
  group('Gate 2 Probe 1: Canvas & Pointer Edge Cases', () {
    testWidgets(
        'Multi-pointer pinch inside canvas cancels active stroke and leaves 0 strokes',
        (WidgetTester tester) async {
      final booted = await _bootEditorApp(tester);
      final controller = booted.controller;
      final nbId = controller.notebooks
          .firstWhere((Notebook n) => n.title == 'Probe Notebook')
          .id;

      final pageId = controller.findNotebook(nbId)!.pages.first.id;
      final canvasFinder = find.byKey(
        ValueKey<String>('page-surface-$pageId'),
      );
      expect(canvasFinder, findsOneWidget);
      final ivRect = tester.getRect(find.byType(InteractiveViewer));
      final center = Offset(ivRect.center.dx, ivRect.top + 180.0);

      final g1 = await tester.startGesture(center, pointer: 1);
      await tester.pump();
      await g1.moveBy(const Offset(30, 0));
      await tester.pump();

      // Second finger touches inside canvas -> must cancel active stroke.
      final g2 = await tester.startGesture(center + const Offset(50, 50), pointer: 2);
      await tester.pump();
      await g1.moveBy(const Offset(-20, -20));
      await g2.moveBy(const Offset(20, 20));
      await tester.pump();

      await g1.up();
      await g2.up();
      await tester.pumpAndSettle();

      final nb = controller.findNotebook(nbId)!;
      expect(nb.pages.single.layers.single.strokes, isEmpty);

      // Subsequent single pointer gesture must draw normally.
      final g3 = await tester.startGesture(center, pointer: 3);
      await g3.moveBy(const Offset(60, 0));
      await g3.up();
      await tester.pumpAndSettle();
      expect(controller.findNotebook(nbId)!.pages.single.layers.single.strokes,
          hasLength(1));
    });

    testWidgets(
        'Multi-pointer pinch with 1st finger on page and 2nd finger in outer viewport margin cancels stroke',
        (WidgetTester tester) async {
      final booted = await _bootEditorApp(
        tester,
        surfaceSize: const Size(1194, 834),
        canvasMode: CanvasMode.fixedPage,
        pageSize: PageSize.a4,
      );
      final controller = booted.controller;
      final nbId = controller.notebooks
          .firstWhere((Notebook n) => n.title == 'Probe Notebook')
          .id;

      final pageId = controller.findNotebook(nbId)!.pages.first.id;
      final canvasFinder = find.byKey(
        ValueKey<String>('page-surface-$pageId'),
      );
      final pageRect = tester.getRect(canvasFinder);
      final viewportRect = tester.getRect(find.byType(InteractiveViewer));

      // Fixed page scales edge-to-edge across the available stage width.
      expect(pageRect.left, closeTo(viewportRect.left, 1.0));
      expect(pageRect.width, closeTo(viewportRect.width, 1.0));

      final touchCenter = Offset(viewportRect.center.dx, viewportRect.top + 180.0);
      final g1 = await tester.startGesture(touchCenter, pointer: 11);
      await tester.pump();
      await g1.moveBy(const Offset(25, 0));
      await tester.pump();

      // Second finger touches near the viewport edge -> must cancel active stroke.
      final edgePoint = Offset(viewportRect.left + 12, viewportRect.top + 180.0);
      final g2 = await tester.startGesture(edgePoint, pointer: 12);
      await tester.pump();
      await g1.moveBy(const Offset(20, 20));
      await g2.moveBy(const Offset(-8, -20));
      await tester.pump();
      await g1.up();
      await g2.up();
      await tester.pumpAndSettle();

      expect(
        controller.findNotebook(nbId)!.pages.single.layers.single.strokes,
        isEmpty,
        reason:
            'Two-finger pinch near viewport edge must not commit a stray stroke',
      );

      // Reverse order: 1st finger near edge, 2nd finger at center, then lift 1st and drag 2nd -> still 0 strokes;
      // after all pointers lift, a fresh single-pointer stroke draws normally.
      final gMarginFirst = await tester.startGesture(edgePoint, pointer: 13);
      await tester.pump();
      final gPageSecond = await tester.startGesture(touchCenter, pointer: 14);
      await tester.pump();
      await gMarginFirst.up();
      await gPageSecond.moveBy(const Offset(30, 0));
      await gPageSecond.up();
      await tester.pumpAndSettle();
      expect(
        controller.findNotebook(nbId)!.pages.single.layers.single.strokes,
        isEmpty,
        reason:
            'Pointer down on page while another finger is held in margin must not draw even after margin finger lifts',
      );

      final gClean = await tester.startGesture(touchCenter, pointer: 15);
      await gClean.moveBy(const Offset(40, 0));
      await gClean.up();
      await tester.pumpAndSettle();
      expect(
        controller.findNotebook(nbId)!.pages.single.layers.single.strokes,
        hasLength(1),
      );
    });

    testWidgets('onPointerCancel discards in-progress stroke on EditorScreen',
        (WidgetTester tester) async {
      final booted = await _bootEditorApp(tester);
      final controller = booted.controller;
      final nbId = controller.notebooks
          .firstWhere((Notebook n) => n.title == 'Probe Notebook')
          .id;

      final pageId = controller.findNotebook(nbId)!.pages.first.id;
      final canvasFinder = find.byKey(
        ValueKey<String>('page-surface-$pageId'),
      );
      expect(canvasFinder, findsOneWidget);
      final ivRect = tester.getRect(find.byType(InteractiveViewer));
      final center = Offset(ivRect.center.dx, ivRect.top + 180.0);

      final g = await tester.startGesture(center, pointer: 21);
      await g.moveBy(const Offset(40, 15));
      await tester.pump();
      await g.cancel();
      await tester.pumpAndSettle();

      expect(controller.findNotebook(nbId)!.pages.single.layers.single.strokes,
          isEmpty);
    });

    test('Eraser segment hit-testing tolerance boundaries & multi-layer lock/hidden rules',
        () async {
      final repo = LocalNotebookRepository(backend: InMemoryStorageBackend());
      final nf = NoteflowController(repository: repo);
      await nf.initialize();
      addTearDown(nf.dispose);

      final nb = nf.createNotebook(title: 'Eraser Test');
      final editor = EditorController(
        noteflowController: nf,
        notebookId: nb.id,
      );
      addTearDown(editor.dispose);

      // Layer 1 (default): draw a fast 2-point horizontal stroke from (0, 100) to (400, 100) with pen width 3.0.
      // Tolerance = max(3.0 * 0.5 + 8.0, 12.0) = 12.0.
      editor.startStroke(
        const Offset(0, 100),
        const PointerDownEvent(position: Offset(0, 100)),
      );
      editor.updateStroke(
        const Offset(400, 100),
        const PointerMoveEvent(position: Offset(400, 100)),
      );
      editor.endStroke();
      final layer1Id = editor.activeLayerId!;
      expect(editor.activeLayer!.strokes, hasLength(1));

      // Add Layer 2 and draw a wide highlighter stroke (width 24 -> tolerance = 20.0) at y = 200.
      editor.addLayer(name: 'Layer 2');
      final layer2Id = editor.activeLayerId!;
      editor.setActiveTool(StrokeToolType.highlighter);
      editor.setStrokeWidth(24.0);
      editor.startStroke(
        const Offset(0, 200),
        const PointerDownEvent(position: Offset(0, 200)),
      );
      editor.updateStroke(
        const Offset(300, 200),
        const PointerMoveEvent(position: Offset(300, 200)),
      );
      editor.endStroke();
      expect(editor.activeLayer!.strokes, hasLength(1));

      // Lock Layer 1 and keep Layer 2 hidden; try erasing both -> neither erased.
      editor.toggleLayerLock(layer1Id);
      editor.toggleLayerVisibility(layer2Id);
      editor.setActiveTool(StrokeToolType.eraser);
      expect(editor.eraseAt(const Offset(200, 100)), isFalse);
      expect(editor.eraseAt(const Offset(150, 200)), isFalse);

      // Make Layer 2 visible while Layer 1 stays locked and Layer 1 is active ->
      // erasing at (200, 100) misses locked Layer 1, erasing at (150, 200) misses outside 20.5px,
      // and hits at 19.5px on Layer 2 even though active layer is locked Layer 1!
      editor.toggleLayerVisibility(layer2Id);
      editor.selectActiveLayer(layer1Id);
      expect(editor.eraseAt(const Offset(200, 100)), isFalse);
      expect(editor.eraseAt(const Offset(150, 220.5)), isFalse);
      expect(editor.eraseAt(const Offset(150, 219.5)), isTrue);
      expect(
        editor.currentPage!.layers
            .firstWhere((NoteLayer l) => l.id == layer2Id)
            .strokes,
        isEmpty,
      );

      // Unlock Layer 1: test tolerance boundary 12.1 vs 11.9 at midpoint (200, 100).
      editor.toggleLayerLock(layer1Id);
      expect(editor.eraseAt(const Offset(200, 112.1)), isFalse);
      expect(editor.eraseAt(const Offset(200, 111.9)), isTrue);
      expect(
        editor.currentPage!.layers
            .firstWhere((NoteLayer l) => l.id == layer1Id)
            .strokes,
        isEmpty,
      );
    });

    testWidgets(
        'infiniteCanvas centers (2000, 2000), draws in infinite coordinates, zooms, and resets zoom',
        (WidgetTester tester) async {
      final booted = await _bootEditorApp(
        tester,
        surfaceSize: const Size(1194, 834),
        canvasMode: CanvasMode.infiniteCanvas,
      );
      final controller = booted.controller;
      final nbId = controller.notebooks
          .firstWhere((Notebook n) => n.title == 'Probe Notebook')
          .id;

      final ivFinder = find.byType(InteractiveViewer);
      final iv = tester.widget<InteractiveViewer>(ivFinder);
      final tc = iv.transformationController!;
      final viewportGlobalCenter = tester.getCenter(ivFinder);
      final viewportLocalCenter =
          tester.getRect(ivFinder).size.center(Offset.zero);

      // Initial transform should translate (2000, 2000) to viewport center.
      final mappedCenter = tc.toScene(viewportLocalCenter);
      expect(mappedCenter.dx, closeTo(2000.0, 1.0));
      expect(mappedCenter.dy, closeTo(2000.0, 1.0));

      // Draw at viewport center -> stroke points near (2000, 2000).
      final g = await tester.startGesture(viewportGlobalCenter, pointer: 31);
      await g.moveBy(const Offset(40, 20));
      await g.up();
      await tester.pumpAndSettle();

      final stroke1 = controller
          .findNotebook(nbId)!
          .pages
          .single
          .layers
          .single
          .strokes
          .single;
      expect(stroke1.points.first.x, closeTo(2000.0, 2.0));
      expect(stroke1.points.first.y, closeTo(2000.0, 2.0));
      expect(stroke1.points.last.x, closeTo(2040.0, 2.0));
      expect(stroke1.points.last.y, closeTo(2020.0, 2.0));

      // Simulate zoom to 2.0x on TransformationController.
      tc.value = Matrix4.copy(tc.value)
        ..scaleByDouble(2.0, 2.0, 1.0, 1.0);
      await tester.pumpAndSettle();
      expect(find.text('200%'), findsOneWidget);

      // Tap zoom reset badge -> resets back to 100% and centers (2000, 2000).
      await tester.ensureVisible(find.text('200%'));
      await tester.tap(find.text('200%'));
      await tester.pumpAndSettle();
      expect(find.text('100%'), findsOneWidget);
      final resetCenter = tc.toScene(viewportLocalCenter);
      expect(resetCenter.dx, closeTo(2000.0, 1.0));
      expect(resetCenter.dy, closeTo(2000.0, 1.0));
    });

    test('reorderLayer index semantics & page switching/undo activeLayerId',
        () async {
      final repo = LocalNotebookRepository(backend: InMemoryStorageBackend());
      final nf = NoteflowController(repository: repo);
      await nf.initialize();
      addTearDown(nf.dispose);

      final nb = nf.createNotebook(title: 'Reorder Test');
      final editor = EditorController(
        noteflowController: nf,
        notebookId: nb.id,
      );
      addTearDown(editor.dispose);

      final l1 = editor.activeLayerId!;
      editor.addLayer(name: 'L2');
      final l2 = editor.activeLayerId!;
      editor.addLayer(name: 'L3');
      final l3 = editor.activeLayerId!;

      expect(
        editor.currentPage!.layers.map((NoteLayer l) => l.id).toList(),
        equals(<String>[l1, l2, l3]),
      );

      // ReorderableListView semantics: 0 -> 2 moves l1 after l2 -> [l2, l1, l3]
      editor.reorderLayer(0, 2);
      expect(
        editor.currentPage!.layers.map((NoteLayer l) => l.id).toList(),
        equals(<String>[l2, l1, l3]),
      );

      // 0 -> 3 moves l2 to end -> [l1, l3, l2]
      editor.reorderLayer(0, 3);
      expect(
        editor.currentPage!.layers.map((NoteLayer l) => l.id).toList(),
        equals(<String>[l1, l3, l2]),
      );

      // 2 -> 0 moves l2 to start -> [l2, l1, l3]
      editor.reorderLayer(2, 0);
      expect(
        editor.currentPage!.layers.map((NoteLayer l) => l.id).toList(),
        equals(<String>[l2, l1, l3]),
      );

      // No-op adjacent reorder 1 -> 2 must not push a command onto undo stack.
      editor.undo(); // undoes 2 -> 0
      expect(
        editor.currentPage!.layers.map((NoteLayer l) => l.id).toList(),
        equals(<String>[l1, l3, l2]),
      );
      editor.reorderLayer(1, 2); // targetIndex = 1 == oldIndex
      editor.undo(); // should undo 0 -> 3, not a no-op
      expect(
        editor.currentPage!.layers.map((NoteLayer l) => l.id).toList(),
        equals(<String>[l2, l1, l3]),
      );

      // Switch to new page and back -> activeLayerId always valid and drawable.
      editor.addPage();
      expect(editor.currentPageIndex, 1);
      expect(editor.canDrawOnActiveLayer, isTrue);
      final page2Layer = editor.activeLayerId!;

      editor.selectPage(0);
      expect(editor.currentPageIndex, 0);
      expect(editor.activeLayerId, isNot(page2Layer));
      expect(editor.canDrawOnActiveLayer, isTrue);
    });
  });

  group('Gate 2 Probe 2: Persistence, Concurrency & State Edge Cases', () {
    test('IoStorageBackend handles 20 concurrent writes & weird key sanitization cleanly',
        () async {
      final tempDir =
          await Directory.systemTemp.createTemp('noteflow_gate2_io_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final backend = IoStorageBackend(directoryProvider: () async => tempDir);
      const weirdKey = '../bad/key:name*';
      final futures = <Future<void>>[];
      for (var i = 0; i < 20; i++) {
        futures.add(backend.writeString(weirdKey, '{"seq": $i}'));
      }
      await Future.wait(futures);

      final result = await backend.readString(weirdKey);
      expect(result, '{"seq": 19}');
    });

    test('scheduleSave after dispose is safely ignored and flush with nothing pending completes',
        () async {
      final backend = InMemoryStorageBackend();
      final repo = LocalNotebookRepository(
        backend: backend,
        debounceDuration: const Duration(milliseconds: 50),
      );
      await repo.flush();
      expect(backend.snapshot, isEmpty);

      final snap = WorkspaceSnapshot();
      repo.dispose();
      repo.scheduleSave(snap);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(backend.snapshot, isEmpty);
    });

    test('Tag normalization and prefix filtering distinguish #math from #mathematics',
        () async {
      final repo = LocalNotebookRepository(backend: InMemoryStorageBackend());
      final nf = NoteflowController(repository: repo);
      await nf.initialize();
      addTearDown(nf.dispose);

      expect(Notebook.normalizeTag('  ## math / calculus /  '), '#math/calculus');
      expect(Notebook.normalizeTag('### / / '), '');

      final nbMathSub = nf.createNotebook(
        title: 'Calc',
        tags: const <String>['  math/calculus  ', '#MATH/calculus', '###'],
      );
      final nbMathRoot = nf.createNotebook(
        title: 'Algebra',
        tags: const <String>['#math'],
      );
      final nbMathematics = nf.createNotebook(
        title: 'History of Math',
        tags: const <String>['#mathematics'],
      );

      expect(nbMathSub.tags, equals(const <String>['#math/calculus', '#MATH/calculus']));

      nf.setFilterTag('#MATH');
      final ids = nf.filteredNotebooks.map((Notebook n) => n.id).toList();
      expect(ids, containsAll(<String>[nbMathSub.id, nbMathRoot.id]));
      expect(ids, isNot(contains(nbMathematics.id)));
    });

    testWidgets('LibrarySidebar renders 3-node and self-referential folder cycles without hanging',
        (WidgetTester tester) async {
      final backend = InMemoryStorageBackend();
      final repo = LocalNotebookRepository(backend: backend);
      await repo.saveWorkspace(
        WorkspaceSnapshot(
          folders: const <NoteFolder>[
            NoteFolder(id: 'f1', name: 'Cycle 1', parentId: 'f3'),
            NoteFolder(id: 'f2', name: 'Cycle 2', parentId: 'f1'),
            NoteFolder(id: 'f3', name: 'Cycle 3', parentId: 'f2'),
            NoteFolder(id: 'f-self', name: 'Self Cycle', parentId: 'f-self'),
          ],
        ),
      );
      final nf = NoteflowController(repository: repo);
      await nf.initialize();
      addTearDown(nf.dispose);

      await tester.pumpWidget(
        NoteFlowApp(controller: nf),
      );
      await tester.pumpAndSettle();

      expect(find.byType(LibrarySidebar), findsOneWidget);
      expect(find.text('Cycle 1'), findsOneWidget);
      expect(find.text('Cycle 2'), findsOneWidget);
      expect(find.text('Cycle 3'), findsOneWidget);
      expect(find.text('Self Cycle'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Gate 2 Probe 3: Interactive Widget Probes across Edges & Viewports', () {
    testWidgets(
        'DockableToolbar across all 4 edges at 1194x834 and 420x800 has zero overflow and never overlaps PageControlsBar',
        (WidgetTester tester) async {
      for (final size in const <Size>[Size(1194, 834), Size(420, 800)]) {
        final booted = await _bootEditorApp(tester, surfaceSize: size);
        final controller = booted.controller;

        // Add up to 10 palette colors to stress toolbar width/height.
        controller.setCustomPaletteColors(const <int>[
          0xFF1C1C1E,
          0xFF2F5D8C,
          0xFFC93B32,
          0xFF2E7D5B,
          0xFFD97706,
          0xFF6B4C9A,
          0xFF48484A,
          0xFF1F6C9F,
          0xFF6B8E23,
          0xFFEAB308,
        ]);
        await tester.pumpAndSettle();

        for (final edge in ToolbarDockEdge.values) {
          controller.setToolbarDockEdge(edge);
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull,
              reason: 'Overflow or error at $size edge $edge');

          final toolbarRect = tester.getRect(find.byType(DockableToolbar));
          final pageControlsRect = tester.getRect(find.byType(PageControlsBar));
          expect(
            toolbarRect.overlaps(pageControlsRect),
            isFalse,
            reason:
                'DockableToolbar ($toolbarRect) overlaps PageControlsBar ($pageControlsRect) at $size edge $edge',
          );
        }

        // Open LayersDrawer, Custom Color dialog, and Stroke Width dialog in narrow/wide viewports.
        await tester.ensureVisible(find.byTooltip('Layers'));
        await tester.tap(find.byTooltip('Layers'));
        await tester.pumpAndSettle();
        expect(find.byType(LayersDrawer), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(find.byTooltip('Close Layers'));
        await tester.pumpAndSettle();
      }
    });

    testWidgets(
        'Narrow Slide Over (420x800): NewNotebookDialog renders without overflow',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(420, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final repo = LocalNotebookRepository(backend: InMemoryStorageBackend());
      final nf = NoteflowController(repository: repo);
      await nf.initialize();
      addTearDown(nf.dispose);
      nf.createFolder(
        name: 'Very Long Folder Name For Slide Over Ellipsis Overflow Check',
      );

      await tester.pumpWidget(NoteFlowApp(key: UniqueKey(), controller: nf));
      await tester.pumpAndSettle();

      await tester.tap(find.text('New'));
      await tester.pumpAndSettle();
      expect(find.text('Create Notebook'), findsOneWidget);
      expect(tester.takeException(), isNull,
          reason: 'NewNotebookDialog must not overflow at 420x800');

      // Also switch PageSize to Custom and select the long folder name.
      await tester.tap(find.text('A4 (595 × 842)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Custom (768 × 1024)').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('No Folder (Root)'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.text('Very Long Folder Name For Slide Over Ellipsis Overflow Check')
            .last,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull,
          reason: 'Long folder & Custom page size must not overflow at 420x800');
    });

    testWidgets(
        'Narrow Slide Over (420x800): StrokeWidthDialog renders without overflow',
        (WidgetTester tester) async {
      await _bootEditorApp(tester, surfaceSize: const Size(420, 800));

      await tester.ensureVisible(find.byTooltip('Stroke width (3.0 pt)'));
      await tester.tap(find.byTooltip('Stroke width (3.0 pt)'));
      await tester.pumpAndSettle();
      expect(find.text('Pen Width'), findsOneWidget);
      expect(tester.takeException(), isNull,
          reason: 'StrokeWidthDialog must not overflow at 420x800');
    });

    testWidgets(
        'Narrow Slide Over (420x800): CustomColorDialog renders without overflow',
        (WidgetTester tester) async {
      await _bootEditorApp(tester, surfaceSize: const Size(420, 800));

      await tester.ensureVisible(find.byTooltip('Custom color'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull,
          reason: 'Before opening color grid popover at 420x800');
      await tester.tap(find.byTooltip('Custom color'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('color-grid-matrix')), findsOneWidget);
      expect(find.text('Grid'), findsAtLeastNWidgets(1));
      expect(find.text('Wheel'), findsOneWidget);
      expect(find.text('Palettes'), findsOneWidget);
      expect(find.text('Style'), findsOneWidget);
      expect(tester.takeException(), isNull,
          reason: '12x10 Color Grid popover must not overflow at 420x800');

      // Switch through Wheel, Palettes, and Style tabs at 420x800 with zero overflow.
      await tester.tap(find.text('Wheel'));
      await tester.pumpAndSettle();
      expect(find.byType(HsvColorPickerPanel), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('Palettes'));
      await tester.pumpAndSettle();
      expect(find.text('Dark Neon'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('Style'));
      await tester.pumpAndSettle();
      expect(find.text('Stroke Width'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'Interactive pointer draw, eraser drag, undo, and LayersDrawer lock block pointer drawing on EditorScreen',
        (WidgetTester tester) async {
      final booted = await _bootEditorApp(tester);
      final controller = booted.controller;
      final nbId = controller.notebooks
          .firstWhere((Notebook n) => n.title == 'Probe Notebook')
          .id;

      final pageId = controller.findNotebook(nbId)!.pages.first.id;
      final canvasFinder = find.byKey(
        ValueKey<String>('page-surface-$pageId'),
      );
      expect(canvasFinder, findsOneWidget);
      final ivRect = tester.getRect(find.byType(InteractiveViewer));
      final center = Offset(ivRect.center.dx, ivRect.top + 180.0);

      // Draw a stroke on canvas via pointer drag.
      final drawGesture = await tester.startGesture(
        center - const Offset(50, 0),
        pointer: 41,
      );
      await drawGesture.moveBy(const Offset(100, 0));
      await drawGesture.up();
      await tester.pumpAndSettle();
      expect(
        controller.findNotebook(nbId)!.pages.single.layers.single.strokes,
        hasLength(1),
      );

      // Open LayersDrawer and lock active layer -> pointer drag must NOT add stroke.
      await tester.ensureVisible(find.byTooltip('Layers'));
      await tester.tap(find.byTooltip('Layers'));
      await tester.pumpAndSettle();
      expect(find.byType(LayersDrawer), findsOneWidget);

      await tester.tap(find.byTooltip('Lock layer'));
      await tester.pumpAndSettle();
      expect(
        controller.findNotebook(nbId)!.pages.single.layers.single.locked,
        isTrue,
      );

      final lockedDraw = await tester.startGesture(
        center + const Offset(0, 40),
        pointer: 42,
      );
      await lockedDraw.moveBy(const Offset(80, 0));
      await lockedDraw.up();
      await tester.pumpAndSettle();
      expect(
        controller.findNotebook(nbId)!.pages.single.layers.single.strokes,
        hasLength(1),
      );

      // Unlock layer, close drawer, switch to Stroke Eraser, drag across stroke -> erases it.
      await tester.tap(find.byTooltip('Unlock layer'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Close Layers'));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byTooltip('Stroke Eraser'));
      await tester.tap(find.byTooltip('Stroke Eraser'));
      await tester.pumpAndSettle();

      final eraseGesture = await tester.startGesture(
        center - const Offset(0, 20),
        pointer: 43,
      );
      await eraseGesture.moveBy(const Offset(0, 10));
      await eraseGesture.moveBy(const Offset(0, 10));
      await eraseGesture.moveBy(const Offset(0, 10));
      await eraseGesture.moveBy(const Offset(0, 10));
      await eraseGesture.up();
      await tester.pumpAndSettle();
      expect(
        controller.findNotebook(nbId)!.pages.single.layers.single.strokes,
        isEmpty,
      );

      // Undo restores erased stroke.
      await tester.ensureVisible(find.byTooltip('Undo'));
      await tester.tap(find.byTooltip('Undo'));
      await tester.pumpAndSettle();
      expect(
        controller.findNotebook(nbId)!.pages.single.layers.single.strokes,
        hasLength(1),
      );

      // Back flushes pending debounced strokes immediately to storage.
      await tester.tap(find.byTooltip('Back to Library'));
      await tester.pumpAndSettle();
      final reloaded = await LocalNotebookRepository(backend: booted.backend)
          .loadWorkspace();
      expect(
        reloaded.notebooks
            .firstWhere((Notebook n) => n.id == nbId)
            .pages
            .single
            .layers
            .single
            .strokes,
        hasLength(1),
      );
      expect(tester.takeException(), isNull);
    });
  });
}
