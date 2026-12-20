import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noteflow/app.dart';
import 'package:noteflow/features/editor/canvas_commands.dart';
import 'package:noteflow/features/editor/dockable_toolbar.dart';
import 'package:noteflow/features/editor/editor_controller.dart';
import 'package:noteflow/features/editor/editor_screen.dart';
import 'package:noteflow/features/editor/ink_canvas_painter.dart';
import 'package:noteflow/features/editor/layers_drawer.dart';
import 'package:noteflow/features/editor/page_controls_bar.dart';
import 'package:noteflow/features/library/library_screen.dart';
import 'package:noteflow/models/models.dart';
import 'package:noteflow/state/noteflow_controller.dart';
import 'package:noteflow/storage/in_memory_storage_backend.dart';
import 'package:noteflow/storage/notebook_repository.dart';
import 'package:noteflow/storage/storage_backend.dart';

class _FlakyStorageBackend implements StorageBackend {
  final Map<String, String> _store = <String, String>{};
  bool failNextWrite = false;
  int writeAttempts = 0;

  @override
  Future<String?> readString(String key) async => _store[key];

  @override
  Future<void> writeString(String key, String value) async {
    writeAttempts++;
    if (failNextWrite) {
      failNextWrite = false;
      throw Exception('Transient storage failure');
    }
    _store[key] = value;
  }

  @override
  Future<void> deleteKey(String key) async {
    _store.remove(key);
  }
}

void main() {
  group('Audit fixes: Rebuild isolation & live stroke RepaintBoundary', () {
    test('startStroke/updateStroke do not notify EditorController listeners',
        () async {
      final repo = LocalNotebookRepository(backend: InMemoryStorageBackend());
      final nf = NoteflowController(repository: repo);
      await nf.initialize();
      addTearDown(nf.dispose);

      final editor = EditorController(
        noteflowController: nf,
        notebookId: nf.notebooks.first.id,
      );
      addTearDown(editor.dispose);

      var fullNotifyCount = 0;
      var activeStrokeTickCount = 0;
      editor.addListener(() => fullNotifyCount++);
      editor.activeStrokeListenable.addListener(() => activeStrokeTickCount++);

      editor.startStroke(
        const Offset(10, 10),
        const PointerDownEvent(position: Offset(10, 10), pressure: 0.6),
      );
      for (var i = 1; i <= 20; i++) {
        editor.updateStroke(
          Offset(10.0 + i * 5, 10.0 + i * 2),
          PointerMoveEvent(
            position: Offset(10.0 + i * 5, 10.0 + i * 2),
            pressure: 0.7,
          ),
        );
      }

      expect(fullNotifyCount, 0);
      expect(activeStrokeTickCount, 21);
      expect(editor.activeInProgressStroke!.points, hasLength(21));

      // Zoom scale updates must not trigger full EditorController rebuilds.
      editor.setZoomScale(1.75);
      expect(fullNotifyCount, 0);
      expect(editor.zoomScale, 1.75);

      // Committing notifies listeners exactly once.
      editor.endStroke();
      expect(fullNotifyCount, 1);
      expect(editor.activeInProgressStroke, isNull);
      expect(editor.activeLayer!.strokes, hasLength(1));
      expect(editor.activeLayer!.strokes.single.points, hasLength(21));
    });

    testWidgets(
        'EditorScreen separates committed InkCanvasPainter from ActiveStrokePainter inside RepaintBoundary and does not rebuild toolbar during drag',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1194, 834);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final repo = LocalNotebookRepository(backend: InMemoryStorageBackend());
      final nf = NoteflowController(repository: repo);
      await nf.initialize();
      addTearDown(nf.dispose);

      await tester.pumpWidget(NoteFlowApp(controller: nf));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Welcome to NoteFlow'));
      await tester.pumpAndSettle();

      expect(find.byType(EditorScreen), findsOneWidget);

      final activeCustomPaint = find.byWidgetPredicate(
        (Widget w) => w is CustomPaint && w.painter is ActiveStrokePainter,
      );
      final committedCustomPaint = find.byWidgetPredicate(
        (Widget w) => w is CustomPaint && w.painter is InkCanvasPainter,
      );
      expect(activeCustomPaint, findsOneWidget);
      expect(committedCustomPaint, findsOneWidget);
      expect(
        find.ancestor(
          of: activeCustomPaint,
          matching: find.byType(RepaintBoundary),
        ),
        findsWidgets,
      );
      expect(
        find.ancestor(
          of: committedCustomPaint,
          matching: find.byType(RepaintBoundary),
        ),
        findsWidgets,
      );

      final toolbarElement = tester.element(find.byType(DockableToolbar));
      final pageControlsElement = tester.element(find.byType(PageControlsBar));
      final page = nf.notebooks.single.pages.single;
      expect(
        find.byKey(ValueKey<String>('page-surface-${page.id}')),
        findsOneWidget,
      );
      final ivRect = tester.getRect(find.byType(InteractiveViewer));
      final center = Offset(ivRect.center.dx, ivRect.top + 180.0);

      final gesture = await tester.startGesture(center, pointer: 101);
      await tester.pump();
      expect(toolbarElement.dirty, isFalse);
      expect(pageControlsElement.dirty, isFalse);

      for (var i = 1; i <= 10; i++) {
        await gesture.moveBy(const Offset(6, 3));
        await tester.pump();
        expect(toolbarElement.dirty, isFalse);
        expect(pageControlsElement.dirty, isFalse);
      }

      await gesture.up();
      await tester.pumpAndSettle();
      expect(
        nf.notebooks.single.pages.single.layers.single.strokes,
        hasLength(1),
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('Audit fixes: State & autosave race safety', () {
    test('mid-stroke selectActiveLayer and toggleLayerLock cancel cleanly',
        () async {
      final repo = LocalNotebookRepository(backend: InMemoryStorageBackend());
      final nf = NoteflowController(repository: repo);
      await nf.initialize();
      addTearDown(nf.dispose);

      final editor = EditorController(
        noteflowController: nf,
        notebookId: nf.notebooks.first.id,
      );
      addTearDown(editor.dispose);

      final layer1Id = editor.activeLayerId!;
      editor.addLayer(name: 'Layer 2');
      final layer2Id = editor.activeLayerId!;

      // Switching active layer mid-stroke cancels instead of committing to layer1.
      editor.startStroke(
        const Offset(10, 10),
        const PointerDownEvent(position: Offset(10, 10)),
      );
      editor.updateStroke(
        const Offset(40, 40),
        const PointerMoveEvent(position: Offset(40, 40)),
      );
      editor.selectActiveLayer(layer1Id);
      expect(editor.activeInProgressStroke, isNull);
      editor.endStroke();
      expect(
        editor.findLayerOnCurrentPage(layer1Id)!.strokes,
        isEmpty,
      );
      expect(
        editor.findLayerOnCurrentPage(layer2Id)!.strokes,
        isEmpty,
      );

      // Locking layer mid-stroke cancels cleanly.
      editor.startStroke(
        const Offset(20, 20),
        const PointerDownEvent(position: Offset(20, 20)),
      );
      editor.toggleLayerLock(layer1Id);
      expect(editor.activeInProgressStroke, isNull);
      editor.endStroke();
      expect(
        editor.findLayerOnCurrentPage(layer1Id)!.strokes,
        isEmpty,
      );
    });

    test('EditorCommandHistory.apply ignores no-op commands without clearing redo stack',
        () {
      final s1 = Stroke(
        id: 's1',
        toolType: StrokeToolType.pen,
        colorValue: 0xFF1C1C1E,
        baseWidth: 3.0,
        points: const <StrokePoint>[
          StrokePoint(x: 0, y: 0, timestampMs: 1),
          StrokePoint(x: 10, y: 10, timestampMs: 5),
        ],
      );
      final s2 = Stroke(
        id: 's2',
        toolType: StrokeToolType.pen,
        colorValue: 0xFF1C1C1E,
        baseWidth: 3.0,
        points: const <StrokePoint>[
          StrokePoint(x: 20, y: 20, timestampMs: 1),
          StrokePoint(x: 30, y: 30, timestampMs: 5),
        ],
      );
      final lockedLayer = NoteLayer(id: 'l-lock', name: 'Locked', locked: true);
      final openLayer = NoteLayer(id: 'l-open', name: 'Open');
      var page = NotePage(
        id: 'p1',
        index: 0,
        layers: <NoteLayer>[openLayer, lockedLayer],
      );
      final history = EditorCommandHistory();

      page = history.apply(page, AddStrokeCommand(layerId: 'l-open', stroke: s1));
      page = history.undo(page);
      expect(history.canUndo, isFalse);
      expect(history.canRedo, isTrue);

      // No-op command on locked layer must NOT push onto undo or wipe redo!
      page = history.apply(page, AddStrokeCommand(layerId: 'l-lock', stroke: s2));
      expect(history.canUndo, isFalse);
      expect(history.canRedo, isTrue);
    });

    test('LocalNotebookRepository.flush retains pending snapshot when write fails',
        () async {
      final backend = _FlakyStorageBackend();
      final repo = LocalNotebookRepository(
        backend: backend,
        debounceDuration: const Duration(milliseconds: 500),
      );
      addTearDown(repo.dispose);

      final initial = await repo.loadWorkspace();
      final updated = initial.copyWith(
        settings: initial.settings.copyWith(
          toolbarDockEdge: ToolbarDockEdge.left,
        ),
      );

      backend.failNextWrite = true;
      repo.scheduleSave(updated);

      await expectLater(repo.flush(), throwsException);

      // Subsequent flush must retry the retained snapshot and persist it.
      await repo.flush();
      final reloaded = await LocalNotebookRepository(backend: backend).loadWorkspace();
      expect(reloaded.settings.toolbarDockEdge, ToolbarDockEdge.left);
    });
  });

  group('Audit fixes: iPad 11", 13", Slide Over viewports & >=44px hit targets',
      () {
    for (final viewport in const <Size>[
      Size(1194, 834), // iPad 11" landscape
      Size(834, 1194), // iPad 11" portrait
      Size(1366, 1024), // iPad 13" landscape
      Size(1024, 1366), // iPad 13" portrait
      Size(320, 800), // narrow Slide Over
    ]) {
      testWidgets('no overflow at $viewport across Library and Editor states',
          (WidgetTester tester) async {
        tester.view.physicalSize = viewport;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final repo = LocalNotebookRepository(backend: InMemoryStorageBackend());
        final nf = NoteflowController(repository: repo);
        await nf.initialize();
        addTearDown(nf.dispose);

        await tester.pumpWidget(NoteFlowApp(key: UniqueKey(), controller: nf));
        await tester.pumpAndSettle();
        expect(find.byType(LibraryScreen), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.tap(find.text('Welcome to NoteFlow'));
        await tester.pumpAndSettle();
        expect(find.byType(EditorScreen), findsOneWidget);

        for (final edge in ToolbarDockEdge.values) {
          nf.setToolbarDockEdge(edge);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull,
              reason: 'Overflow at $viewport with edge $edge');
        }

        // Open LayersDrawer on the narrowest/left-docked edge too.
        nf.setToolbarDockEdge(ToolbarDockEdge.left);
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byTooltip('Layers'));
        await tester.tap(find.byTooltip('Layers'));
        await tester.pumpAndSettle();
        expect(find.byType(LayersDrawer), findsOneWidget);
        expect(tester.takeException(), isNull,
            reason: 'LayersDrawer overflow at $viewport');

        // Verify key toolbar & drawer interactive hit targets are >= 44x44.
        for (final tooltip in const <String>[
          'Back to Library',
          'Pen',
          'Highlighter',
          'Stroke Eraser',
          'Undo',
          'Redo',
          'Layers',
          'Add Layer',
          'Close Layers',
        ]) {
          final size = tester.getSize(find.byTooltip(tooltip));
          expect(size.width, greaterThanOrEqualTo(44.0),
              reason: '$tooltip width at $viewport');
          expect(size.height, greaterThanOrEqualTo(44.0),
              reason: '$tooltip height at $viewport');
        }
      });
    }
  });
}
