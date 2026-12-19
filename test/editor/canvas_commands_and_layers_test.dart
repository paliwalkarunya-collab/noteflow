import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noteflow/features/editor/canvas_commands.dart';
import 'package:noteflow/features/editor/editor_controller.dart';
import 'package:noteflow/features/editor/ink_canvas_painter.dart';
import 'package:noteflow/models/models.dart';
import 'package:noteflow/state/noteflow_controller.dart';
import 'package:noteflow/storage/in_memory_storage_backend.dart';
import 'package:noteflow/storage/notebook_repository.dart';

Stroke _makeStroke(
  String id, {
  StrokeToolType toolType = StrokeToolType.pen,
  List<StrokePoint>? points,
}) {
  return Stroke(
    id: id,
    toolType: toolType,
    colorValue: 0xFF1C1C1E,
    baseWidth: toolType == StrokeToolType.highlighter ? 14.0 : 3.0,
    opacity: toolType == StrokeToolType.highlighter ? 0.35 : 1.0,
    points: points ??
        const <StrokePoint>[
          StrokePoint(x: 10, y: 10, timestampMs: 1),
          StrokePoint(x: 110, y: 10, timestampMs: 16),
        ],
  );
}

void main() {
  group('EditorCommandHistory and CanvasCommand implementations', () {
    test('AddStrokeCommand, EraseStrokeCommand, LayerChangeCommand execute, undo, redo, and clear redo on new command',
        () {
      final initialLayer = NoteLayer(id: 'l1', name: 'Layer 1');
      var page = NotePage(
        id: 'p1',
        index: 0,
        layers: <NoteLayer>[initialLayer],
      );
      final history = EditorCommandHistory();

      expect(history.canUndo, isFalse);
      expect(history.canRedo, isFalse);

      final s1 = _makeStroke('s1');
      final s2 = _makeStroke('s2');

      // AddStrokeCommand execute.
      page = history.apply(page, AddStrokeCommand(layerId: 'l1', stroke: s1));
      page = history.apply(page, AddStrokeCommand(layerId: 'l1', stroke: s2));
      expect(page.layers.single.strokes.map((Stroke s) => s.id),
          equals(<String>['s1', 's2']));
      expect(history.canUndo, isTrue);

      // EraseStrokeCommand removes s1; undo restores it at originalIndex 0.
      page = history.apply(
        page,
        EraseStrokeCommand(
          layerId: 'l1',
          erasedStroke: s1,
          originalIndex: 0,
        ),
      );
      expect(page.layers.single.strokes.map((Stroke s) => s.id),
          equals(<String>['s2']));

      page = history.undo(page);
      expect(page.layers.single.strokes.map((Stroke s) => s.id),
          equals(<String>['s1', 's2']));
      expect(history.canRedo, isTrue);

      page = history.redo(page);
      expect(page.layers.single.strokes.map((Stroke s) => s.id),
          equals(<String>['s2']));

      // LayerChangeCommand execute / undo / redo.
      final addedLayer = NoteLayer(id: 'l2', name: 'Overlay');
      page = history.apply(
        page,
        LayerChangeCommand(
          previousLayers: page.layers,
          nextLayers: <NoteLayer>[...page.layers, addedLayer],
          label: 'Add Overlay',
        ),
      );
      expect(page.layers, hasLength(2));

      page = history.undo(page);
      expect(page.layers, hasLength(1));
      expect(history.canRedo, isTrue);

      // Applying a new command clears the redo stack.
      final s3 = _makeStroke('s3');
      page = history.apply(page, AddStrokeCommand(layerId: 'l1', stroke: s3));
      expect(history.canRedo, isFalse);
      expect(page.layers.single.strokes.map((Stroke s) => s.id),
          equals(<String>['s2', 's3']));

      // Locked layer ignores AddStrokeCommand and EraseStrokeCommand directly.
      final lockedPage = NotePage(
        id: 'p-locked',
        index: 0,
        layers: <NoteLayer>[
          NoteLayer(id: 'l-lock', name: 'Locked', locked: true, strokes: <Stroke>[s1]),
        ],
      );
      expect(
        AddStrokeCommand(layerId: 'l-lock', stroke: s2).execute(lockedPage),
        equals(lockedPage),
      );
      expect(
        EraseStrokeCommand(
          layerId: 'l-lock',
          erasedStroke: s1,
          originalIndex: 0,
        ).execute(lockedPage),
        equals(lockedPage),
      );

      // LayerChangeCommand refuses empty nextLayers.
      expect(
        LayerChangeCommand(
          previousLayers: page.layers,
          nextLayers: const <NoteLayer>[],
        ).execute(page),
        equals(page),
      );

      history.clear();
      expect(history.canUndo, isFalse);
      expect(history.canRedo, isFalse);
    });
  });

  group('EditorController drawing, erasing, layer locks/visibility, and multi-page',
      () {
    late NoteflowController noteflowController;
    late EditorController editor;
    late String notebookId;

    setUp(() async {
      final repo = LocalNotebookRepository(
        backend: InMemoryStorageBackend(),
        debounceDuration: const Duration(milliseconds: 10),
      );
      noteflowController = NoteflowController(repository: repo);
      await noteflowController.initialize();
      notebookId = noteflowController.notebooks.first.id;
      editor = EditorController(
        noteflowController: noteflowController,
        notebookId: notebookId,
      );
    });

    tearDown(() {
      editor.dispose();
      noteflowController.dispose();
    });

    test('startStroke/updateStroke/endStroke commits stroke and cancelStroke discards',
        () {
      editor.startStroke(
        const Offset(20, 20),
        const PointerDownEvent(position: Offset(20, 20), pressure: 0.7),
      );
      editor.updateStroke(
        const Offset(80, 20),
        const PointerMoveEvent(position: Offset(80, 20), pressure: 0.8),
      );
      expect(editor.activeInProgressStroke, isNotNull);
      expect(editor.activeInProgressStroke!.points, hasLength(2));

      // cancelStroke discards in-progress stroke without committing.
      editor.cancelStroke();
      expect(editor.activeInProgressStroke, isNull);
      expect(editor.activeLayer!.strokes, isEmpty);
      expect(editor.canUndo, isFalse);

      // Commit highlighter stroke (checks single source of truth opacity/width).
      editor.setActiveTool(StrokeToolType.highlighter);
      expect(editor.strokeWidth, 14.0);

      editor.startStroke(
        const Offset(10, 40),
        const PointerDownEvent(position: Offset(10, 40)),
      );
      editor.updateStroke(
        const Offset(120, 40),
        const PointerMoveEvent(position: Offset(120, 40)),
      );
      editor.endStroke();

      expect(editor.activeInProgressStroke, isNull);
      expect(editor.activeLayer!.strokes, hasLength(1));
      final committed = editor.activeLayer!.strokes.single;
      expect(committed.toolType, StrokeToolType.highlighter);
      expect(committed.opacity, 0.35);
      expect(committed.baseWidth, 14.0);
      expect(editor.canUndo, isTrue);

      // Pan mode ignores ink capture.
      editor.setPanMode(true);
      editor.startStroke(
        const Offset(10, 80),
        const PointerDownEvent(position: Offset(10, 80)),
      );
      editor.endStroke();
      expect(editor.activeLayer!.strokes, hasLength(1));
    });

    test('locked and hidden layers block drawing and erasing; unlocking restores both',
        () {
      final layerId = editor.activeLayerId!;

      // Draw one 2-point horizontal stroke from (10, 50) to (110, 50).
      editor.startStroke(
        const Offset(10, 50),
        const PointerDownEvent(position: Offset(10, 50)),
      );
      editor.updateStroke(
        const Offset(110, 50),
        const PointerMoveEvent(position: Offset(110, 50)),
      );
      editor.endStroke();
      expect(editor.activeLayer!.strokes, hasLength(1));

      // Lock the layer.
      editor.toggleLayerLock(layerId);
      expect(editor.activeLayer!.locked, isTrue);
      expect(editor.canDrawOnActiveLayer, isFalse);

      // Drawing on locked layer adds 0 strokes.
      editor.startStroke(
        const Offset(20, 90),
        const PointerDownEvent(position: Offset(20, 90)),
      );
      editor.updateStroke(
        const Offset(60, 90),
        const PointerMoveEvent(position: Offset(60, 90)),
      );
      editor.endStroke();
      expect(editor.activeLayer!.strokes, hasLength(1));

      // Erasing on locked layer (both eraseAt and eraser drag) removes 0 strokes.
      editor.setActiveTool(StrokeToolType.eraser);
      expect(editor.eraseAt(const Offset(60, 50)), isFalse);
      editor.startStroke(
        const Offset(60, 50),
        const PointerDownEvent(position: Offset(60, 50)),
      );
      editor.updateStroke(
        const Offset(65, 50),
        const PointerMoveEvent(position: Offset(65, 50)),
      );
      editor.endStroke();
      expect(editor.activeLayer!.strokes, hasLength(1));

      // Unlock, then hide layer -> hidden layer blocks drawing and erasing.
      editor.toggleLayerLock(layerId);
      editor.toggleLayerVisibility(layerId);
      expect(editor.activeLayer!.visible, isFalse);
      expect(editor.canDrawOnActiveLayer, isFalse);

      editor.setActiveTool(StrokeToolType.pen);
      editor.startStroke(
        const Offset(20, 120),
        const PointerDownEvent(position: Offset(20, 120)),
      );
      editor.endStroke();
      expect(editor.activeLayer!.strokes, hasLength(1));

      editor.setActiveTool(StrokeToolType.eraser);
      expect(editor.eraseAt(const Offset(60, 50)), isFalse);
      expect(editor.activeLayer!.strokes, hasLength(1));

      // Make visible again -> drawing and segment-hit erasing work.
      editor.toggleLayerVisibility(layerId);
      expect(editor.canDrawOnActiveLayer, isTrue);

      editor.setActiveTool(StrokeToolType.pen);
      editor.startStroke(
        const Offset(10, 140),
        const PointerDownEvent(position: Offset(10, 140)),
      );
      editor.updateStroke(
        const Offset(110, 140),
        const PointerMoveEvent(position: Offset(110, 140)),
      );
      editor.endStroke();
      expect(editor.activeLayer!.strokes, hasLength(2));

      // Eraser drag along midpoint (60, 50) of first stroke erases it cleanly
      // via point-to-segment distance and deduplicates across drag updates.
      editor.setActiveTool(StrokeToolType.eraser);
      editor.startStroke(
        const Offset(60, 50),
        const PointerDownEvent(position: Offset(60, 50)),
      );
      editor.updateStroke(
        const Offset(64, 50),
        const PointerMoveEvent(position: Offset(64, 50)),
      );
      editor.endStroke();
      expect(editor.activeLayer!.strokes, hasLength(1));

      // Undo restores the erased stroke.
      editor.undo();
      expect(editor.activeLayer!.strokes, hasLength(2));
    });

    test('layer deletion guard preserves >= 1 layer and undo/redo normalizes activeLayerId',
        () {
      final firstLayerId = editor.activeLayerId!;
      expect(editor.currentPage!.layers, hasLength(1));

      // Cannot delete the last remaining layer.
      expect(editor.deleteLayer(firstLayerId), isFalse);
      expect(editor.currentPage!.layers, hasLength(1));

      // Add a second layer, rename, reorder, then delete.
      editor.addLayer(name: 'Annotations');
      expect(editor.currentPage!.layers, hasLength(2));
      final secondLayerId = editor.activeLayerId!;
      expect(secondLayerId, isNot(firstLayerId));

      editor.renameLayer(secondLayerId, 'Ink 2');
      expect(
        editor.currentPage!.layers
            .firstWhere((NoteLayer l) => l.id == secondLayerId)
            .name,
        'Ink 2',
      );

      // Move index 1 ('Ink 2') to index 0.
      editor.reorderLayer(1, 0);
      expect(editor.currentPage!.layers.first.id, secondLayerId);

      // Delete secondLayerId while it is active -> activeLayerId normalizes to firstLayerId.
      expect(editor.deleteLayer(secondLayerId), isTrue);
      expect(editor.currentPage!.layers, hasLength(1));
      expect(editor.activeLayerId, firstLayerId);

      // Undo deleteLayer restores secondLayerId; activeLayerId remains valid.
      editor.undo();
      expect(editor.currentPage!.layers, hasLength(2));
      expect(
        editor.currentPage!.layers.any((NoteLayer l) => l.id == editor.activeLayerId),
        isTrue,
      );

      // Undo back to initial 1 layer when secondLayerId was active -> normalizes to firstLayerId.
      editor.selectActiveLayer(secondLayerId);
      editor.undo(); // undoes reorder
      editor.undo(); // undoes rename
      editor.undo(); // undoes addLayer -> removes secondLayerId
      expect(editor.currentPage!.layers, hasLength(1));
      expect(editor.activeLayerId, firstLayerId);
      expect(editor.canDrawOnActiveLayer, isTrue);
    });

    test('multi-page operations: addPage, selectPage, setCurrentPageTemplate', () {
      expect(editor.pages, hasLength(1));
      expect(editor.currentPageIndex, 0);

      editor.setCurrentPageTemplate(PaperTemplate.grid);
      expect(editor.currentPage!.template, PaperTemplate.grid);

      editor.addPage();
      expect(editor.pages, hasLength(2));
      expect(editor.currentPageIndex, 1);
      expect(editor.currentPage!.template, PaperTemplate.grid);
      expect(editor.currentPage!.layers, hasLength(1));
      expect(editor.activeLayerId, editor.currentPage!.layers.single.id);

      editor.setCurrentPageTemplate(PaperTemplate.lined);
      expect(editor.pages[1].template, PaperTemplate.lined);
      expect(editor.pages[0].template, PaperTemplate.grid);

      // Invalid page indices are ignored.
      editor.selectPage(-1);
      expect(editor.currentPageIndex, 1);
      editor.selectPage(99);
      expect(editor.currentPageIndex, 1);

      editor.selectPage(0);
      expect(editor.currentPageIndex, 0);
      expect(editor.activeLayerId, editor.pages[0].layers.single.id);
    });
  });

  group('buildSmoothStrokePath', () {
    test('handles 0, 1, 2, and >= 3 points without throwing', () {
      final emptyPath = buildSmoothStrokePath(const <StrokePoint>[]);
      expect(emptyPath.getBounds(), Rect.zero);

      final singlePointPath = buildSmoothStrokePath(const <StrokePoint>[
        StrokePoint(x: 25, y: 35, timestampMs: 1),
      ]);
      expect(singlePointPath.contains(const Offset(25, 35)), isTrue);

      final twoPointPath = buildSmoothStrokePath(const <StrokePoint>[
        StrokePoint(x: 0, y: 0, timestampMs: 1),
        StrokePoint(x: 50, y: 25, timestampMs: 10),
      ]);
      expect(twoPointPath.getBounds(), const Rect.fromLTRB(0, 0, 50, 25));

      final multiPointPath = buildSmoothStrokePath(const <StrokePoint>[
        StrokePoint(x: 0, y: 0, timestampMs: 1),
        StrokePoint(x: 20, y: 40, timestampMs: 10),
        StrokePoint(x: 60, y: 10, timestampMs: 20),
        StrokePoint(x: 90, y: 50, timestampMs: 30),
      ]);
      final bounds = multiPointPath.getBounds();
      expect(bounds.width, greaterThan(0));
      expect(bounds.height, greaterThan(0));
    });
  });
}
