import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noteflow/app.dart';
import 'package:noteflow/features/editor/dockable_toolbar.dart';
import 'package:noteflow/features/editor/editor_controller.dart';
import 'package:noteflow/features/editor/editor_screen.dart';
import 'package:noteflow/features/editor/paper_template_painter.dart';
import 'package:noteflow/features/editor/workspace/floating_toolbar_host.dart';
import 'package:noteflow/models/models.dart';
import 'package:noteflow/state/noteflow_controller.dart';
import 'package:noteflow/storage/in_memory_pdf_storage.dart';
import 'package:noteflow/storage/in_memory_storage_backend.dart';
import 'package:noteflow/storage/notebook_repository.dart';

Future<NoteflowController> _createController() async {
  final repo = LocalNotebookRepository(backend: InMemoryStorageBackend());
  final controller = NoteflowController(
    repository: repo,
    pdfStorage: InMemoryPdfStorage(),
  );
  await controller.initialize();
  return controller;
}

void main() {
  group('BrushPreset model, legacy JSON compatibility, and CRUD', () {
    test('legacy AppSettings JSON defaults to 4 starter presets and null floating position', () {
      final legacy = AppSettings.fromJson(const <String, dynamic>{
        'themeMode': 'lightPaper',
        'oledTrueBlack': false,
        'toolbarDockEdge': 'top',
        'customPaletteColors': <int>[0xFF1C1C1E],
      });

      expect(legacy.floatingToolbarX, isNull);
      expect(legacy.floatingToolbarY, isNull);
      expect(legacy.brushPresets.length, 4);
      expect(
        legacy.brushPresets.map((BrushPreset p) => p.name).toList(),
        equals(const <String>[
          'Fine Ballpoint',
          'Calligraphy Fountain',
          'Soft Yellow Highlighter',
          'Accent Red',
        ]),
      );

      final emptyPresets = AppSettings.fromJson(const <String, dynamic>{
        'themeMode': 'lightPaper',
        'brushPresets': <dynamic>[],
      });
      expect(emptyPresets.brushPresets.length, 4);
    });

    test('BrushPreset round-trips JSON, clamps ranges, and distinguishes equality', () {
      const preset = BrushPreset(
        id: 'bp-1',
        name: 'Sketch Dashed',
        toolType: StrokeToolType.pen,
        brushProfile: BrushProfile.custom,
        colorValue: 0xFF2E7D5B,
        baseWidth: 5.5,
        opacity: 0.9,
        smoothing: 0.6,
        pressureCurve: 1.75,
        velocityTaper: 0.4,
        tiltShading: 0.3,
        strokePattern: StrokePattern.dashed,
      );

      final restored = BrushPreset.fromJson(
        jsonDecode(jsonEncode(preset.toJson())) as Map<String, dynamic>,
      );
      expect(restored, equals(preset));
      expect(restored.hashCode, equals(preset.hashCode));
      expect(restored == preset.copyWith(name: 'Other'), isFalse);
      expect(restored == preset.copyWith(strokePattern: StrokePattern.dotted), isFalse);

      // Invalid toolType falls back cleanly to pen and clamps numbers.
      final sanitized = BrushPreset.fromJson(const <String, dynamic>{
        'id': 'bp-san',
        'name': '  ',
        'toolType': 'eraser',
        'brushProfile': 'highlighter',
        'colorValue': 0xFF112233,
        'baseWidth': 999,
        'opacity': 0.01,
        'smoothing': -2,
        'pressureCurve': 9,
        'velocityTaper': 3,
        'tiltShading': -1,
      });
      expect(sanitized.name, 'Brush Preset');
      expect(sanitized.toolType, StrokeToolType.pen);
      expect(sanitized.brushProfile, BrushProfile.ballpoint);
      expect(sanitized.baseWidth, 40.0);
      expect(sanitized.opacity, 0.15);
      expect(sanitized.smoothing, 0.0);
      expect(sanitized.pressureCurve, 2.5);
      expect(sanitized.velocityTaper, 1.0);
      expect(sanitized.tiltShading, 0.0);
    });

    test('NoteflowController brush preset CRUD and EditorController apply/save', () async {
      final nf = await _createController();
      addTearDown(nf.dispose);
      final nb = nf.createNotebook(title: 'Brushes');
      final editor = EditorController(noteflowController: nf, notebookId: nb.id);
      addTearDown(editor.dispose);

      expect(nf.settings.brushPresets.length, 4);

      const custom = BrushPreset(
        id: 'bp-custom',
        name: 'Dashed Ink',
        toolType: StrokeToolType.pen,
        brushProfile: BrushProfile.ballpoint,
        colorValue: 0xFF6B4C9A,
        baseWidth: 7.5,
        opacity: 0.85,
        smoothing: 0.72,
        pressureCurve: 1.9,
        velocityTaper: 0.55,
        tiltShading: 0.4,
        strokePattern: StrokePattern.dashed,
      );
      nf.addBrushPreset(custom);
      expect(nf.settings.brushPresets.length, 5);

      // Apply preset and verify every parameter reaches committed stroke.
      editor.applyBrushPreset(custom);
      expect(editor.activeTool, StrokeToolType.pen);
      expect(editor.activePenProfile, BrushProfile.ballpoint);
      expect(editor.activeColorValue, 0xFF6B4C9A);
      expect(editor.strokeWidth, 7.5);
      expect(editor.activeBrushPresetId, custom.id);

      editor.startStroke(
        const Offset(20, 20),
        const PointerDownEvent(position: Offset(20, 20), pressure: 0.8),
      );
      final activeStroke = editor.activeInProgressStroke;
      expect(activeStroke, isNotNull);
      expect(activeStroke!.colorValue, 0xFF6B4C9A);
      expect(activeStroke.baseWidth, 7.5);
      expect(activeStroke.opacity, 0.85);
      expect(activeStroke.smoothing, 0.72);
      expect(activeStroke.pressureCurve, 1.9);
      expect(activeStroke.velocityTaper, 0.55);
      expect(activeStroke.tiltShading, 0.4);
      expect(activeStroke.strokePattern, StrokePattern.dashed);
      editor.endStroke();

      // Save current brush as a new preset.
      final saved = editor.saveCurrentBrushAsPreset('My Violet');
      expect(saved.name, 'My Violet');
      expect(saved.colorValue, 0xFF6B4C9A);
      expect(nf.settings.brushPresets.last.id, saved.id);

      // Rename, reorder, delete, and restore defaults.
      nf.renameBrushPreset(saved.id, 'Violet Marker');
      expect(nf.settings.brushPresets.last.name, 'Violet Marker');

      final oldLastId = nf.settings.brushPresets.last.id;
      nf.reorderBrushPreset(nf.settings.brushPresets.length - 1, 0);
      expect(nf.settings.brushPresets.first.id, oldLastId);

      // Delete all presets -> graceful empty list, then restore defaults.
      for (final p in List<BrushPreset>.from(nf.settings.brushPresets)) {
        nf.deleteBrushPreset(p.id);
      }
      expect(nf.settings.brushPresets, isEmpty);

      nf.restoreDefaultBrushPresets();
      expect(nf.settings.brushPresets.length, 4);
    });
  });

  group('Floating toolbar clamping and persistence', () {
    test('clampFloatingToolbarOffset enforces >= 8px margins and handles extremes', () {
      const stage = Size(320, 740);
      const pill = Size(280, 52);

      expect(
        clampFloatingToolbarOffset(
          raw: const Offset(-50, -100),
          stageSize: stage,
          toolbarSize: pill,
        ),
        const Offset(8, 8),
      );
      expect(
        clampFloatingToolbarOffset(
          raw: const Offset(999, 999),
          stageSize: stage,
          toolbarSize: pill,
        ),
        const Offset(32, 680),
      );
      expect(
        clampFloatingToolbarOffset(
          raw: const Offset(double.nan, double.infinity),
          stageSize: stage,
          toolbarSize: pill,
        ),
        const Offset(8, 8),
      );

      final centered = defaultFloatingToolbarOffset(
        stageSize: const Size(1194, 780),
        toolbarSize: const Size(500, 52),
      );
      expect(centered.dx, closeTo(347.0, 0.5));
      expect(centered.dy, 12.0);
    });

    testWidgets('floating toolbar drags, clamps on 320x800, closes popover, and snaps back', (WidgetTester tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1194, 834);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final nf = await _createController();
      addTearDown(nf.dispose);
      final nb = nf.createNotebook(title: 'Float Notes');

      await tester.pumpWidget(NoteFlowApp(controller: nf));
      await tester.pumpAndSettle();
      await tester.tap(find.text(nb.title));
      await tester.pumpAndSettle();

      // Switch to Float over canvas via dock edge popup menu.
      await tester.tap(find.byTooltip('Dock toolbar edge'));
      await tester.pumpAndSettle();
      expect(find.text('Float over canvas'), findsOneWidget);
      await tester.tap(find.text('Float over canvas'));
      await tester.pumpAndSettle();

      expect(nf.settings.toolbarDockEdge, ToolbarDockEdge.floating);
      expect(find.byType(FloatingToolbarHost), findsOneWidget);
      final handleFinder = find.byTooltip('Drag toolbar');
      expect(handleFinder, findsOneWidget);
      expect(tester.getSize(handleFinder).width, greaterThanOrEqualTo(44.0));
      expect(tester.getSize(handleFinder).height, greaterThanOrEqualTo(44.0));

      // Open pen popover, then start dragging -> popover must close.
      await tester.tap(find.byTooltip('Pen'));
      await tester.pumpAndSettle();
      expect(find.text('Pen Brush'), findsOneWidget);

      final startRect = tester.getRect(find.byType(DockableToolbar));
      await tester.drag(handleFinder, const Offset(140, 120));
      await tester.pumpAndSettle();

      expect(find.text('Pen Brush'), findsNothing);
      final movedRect = tester.getRect(find.byType(DockableToolbar));
      expect(movedRect.top, greaterThan(startRect.top));
      expect(nf.settings.floatingToolbarX, isNotNull);
      expect(nf.settings.floatingToolbarY, isNotNull);

      // Resize down to 320x800 Slide Over -> toolbar strictly clamped inside bounds.
      tester.view.physicalSize = const Size(320, 800);
      await tester.pumpAndSettle();
      final slideOverRect = tester.getRect(find.byType(DockableToolbar));
      expect(slideOverRect.left, greaterThanOrEqualTo(8.0));
      expect(slideOverRect.right, lessThanOrEqualTo(312.0));
      expect(slideOverRect.top, greaterThanOrEqualTo(8.0));
      expect(slideOverRect.bottom, lessThanOrEqualTo(792.0));
      expect(tester.takeException(), isNull);

      // Snap back to Top.
      await tester.ensureVisible(find.byTooltip('Dock toolbar edge'));
      await tester.tap(find.byTooltip('Dock toolbar edge'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Dock Top'));
      await tester.pumpAndSettle();
      expect(nf.settings.toolbarDockEdge, ToolbarDockEdge.top);
      expect(find.byType(FloatingToolbarHost), findsNothing);
    });
  });

  group('Paper & Template Customizer model, painter, and non-destructive mode switch', () {
    test('NotePage paper customization round-trips JSON and preserves legacy defaults', () {
      final legacyPage = NotePage.fromJson(const <String, dynamic>{
        'id': 'p-legacy',
        'index': 0,
        'template': 'lined',
      });
      expect(legacyPage.templateSpacing, isNull);
      expect(legacyPage.effectiveTemplateSpacing, 28.0);
      expect(legacyPage.templateLineOpacity, 1.0);
      expect(legacyPage.templateLineColorValue, isNull);
      expect(legacyPage.showMarginLine, isTrue);

      final json = legacyPage.toJson();
      expect(json.containsKey('templateSpacing'), isFalse);
      expect(json.containsKey('templateLineOpacity'), isFalse);
      expect(json.containsKey('templateLineColorValue'), isFalse);
      expect(json.containsKey('showMarginLine'), isFalse);

      final customized = legacyPage.copyWith(
        templateSpacing: 36.0,
        templateLineOpacity: 0.45,
        templateLineColorValue: 0xFF6B9AD0,
        showMarginLine: false,
      );
      final restored = NotePage.fromJson(
        jsonDecode(jsonEncode(customized.toJson())) as Map<String, dynamic>,
      );
      expect(restored, equals(customized));
      expect(restored.hashCode, equals(customized.hashCode));
      expect(restored == customized.copyWith(templateSpacing: 20.0), isFalse);
      expect(restored == customized.copyWith(templateLineOpacity: 0.8), isFalse);
      expect(restored == customized.copyWith(showMarginLine: true), isFalse);
      expect(restored == customized.copyWith(clearTemplateLineColor: true), isFalse);
    });

    test('PaperTemplatePainter.shouldRepaint reacts to spacing and lineOpacity', () {
      const base = PaperTemplatePainter(
        template: PaperTemplate.grid,
        paperColor: Colors.white,
        lineColor: Colors.grey,
      );
      const same = PaperTemplatePainter(
        template: PaperTemplate.grid,
        paperColor: Colors.white,
        lineColor: Colors.grey,
      );
      const diffSpacing = PaperTemplatePainter(
        template: PaperTemplate.grid,
        paperColor: Colors.white,
        lineColor: Colors.grey,
        spacing: 32.0,
      );
      const diffOpacity = PaperTemplatePainter(
        template: PaperTemplate.grid,
        paperColor: Colors.white,
        lineColor: Colors.grey,
        lineOpacity: 0.5,
      );

      expect(same.shouldRepaint(base), isFalse);
      expect(diffSpacing.shouldRepaint(base), isTrue);
      expect(diffOpacity.shouldRepaint(base), isTrue);
    });

    test('updateCurrentPagePaper switches Fixed Page <-> Infinite Canvas without losing strokes, layers, tapes, or PDF ref', () async {
      final nf = await _createController();
      addTearDown(nf.dispose);
      final stroke = Stroke(
        id: 's-keep',
        toolType: StrokeToolType.pen,
        colorValue: 0xFF1C1C1E,
        baseWidth: 3.0,
        points: const <StrokePoint>[
          StrokePoint(x: 10, y: 10, timestampMs: 1),
          StrokePoint(x: 80, y: 60, timestampMs: 20),
        ],
      );
      const tape = StudyTape(
        id: 't-keep',
        x: 20,
        y: 20,
        width: 100,
        height: 28,
        colorValue: 0xFFE8D9B5,
        pattern: TapePattern.solid,
      );
      final nb = nf.createPdfNotebook(
        title: 'Safe Switch',
        pages: <NotePage>[
          NotePage(
            id: 'p-1',
            index: 0,
            canvasMode: CanvasMode.fixedPage,
            pageSize: PageSize.a4,
            template: PaperTemplate.lined,
            pdfDocumentId: 'doc-keep',
            pdfPageNumber: 2,
            layers: <NoteLayer>[
              NoteLayer(id: 'l-1', name: 'Base', strokes: <Stroke>[stroke]),
              NoteLayer(id: 'l-2', name: 'Overlay'),
            ],
            tapes: const <StudyTape>[tape],
            bookmarked: true,
            bookmarkLabel: 'Important',
          ),
        ],
      );

      final editor = EditorController(noteflowController: nf, notebookId: nb.id);
      addTearDown(editor.dispose);

      editor.updateCurrentPagePaper(
        canvasMode: CanvasMode.infiniteCanvas,
        templateSpacing: 36.0,
        templateLineOpacity: 0.5,
        paperColorValue: 0xFFFBF7EE,
        showMarginLine: false,
      );

      var page = editor.currentPage!;
      expect(page.canvasMode, CanvasMode.infiniteCanvas);
      expect(page.templateSpacing, 36.0);
      expect(page.templateLineOpacity, 0.5);
      expect(page.paperColorValue, 0xFFFBF7EE);
      expect(page.showMarginLine, isFalse);
      expect(page.layers.length, 2);
      expect(page.layers.first.strokes, equals(<Stroke>[stroke]));
      expect(page.tapes, equals(const <StudyTape>[tape]));
      expect(page.pdfDocumentId, 'doc-keep');
      expect(page.pdfPageNumber, 2);
      expect(page.bookmarked, isTrue);
      expect(page.bookmarkLabel, 'Important');

      // Switch back to Fixed Page with B5 size.
      editor.updateCurrentPagePaper(
        canvasMode: CanvasMode.fixedPage,
        pageSize: PageSize.b5,
      );
      page = editor.currentPage!;
      expect(page.canvasMode, CanvasMode.fixedPage);
      expect(page.pageSize, PageSize.b5);
      expect(page.layers.first.strokes, equals(<Stroke>[stroke]));
      expect(page.tapes, equals(const <StudyTape>[tape]));
      expect(page.pdfDocumentId, 'doc-keep');
    });

    testWidgets('Paper Customizer dialog and Brush Presets sheet render cleanly on 320x800 Slide Over', (WidgetTester tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(320, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final nf = await _createController();
      addTearDown(nf.dispose);
      final nb = nf.createNotebook(title: 'Studio Mobile');

      await tester.pumpWidget(NoteFlowApp(controller: nf));
      await tester.pumpAndSettle();
      await tester.tap(find.text(nb.title));
      await tester.pumpAndSettle();
      expect(find.byType(EditorScreen), findsOneWidget);

      // Open Brush Presets sheet and apply a starter preset.
      await tester.ensureVisible(find.byTooltip('Brush Presets'));
      await tester.tap(find.byTooltip('Brush Presets'));
      await tester.pumpAndSettle();
      expect(find.text('Calligraphy Fountain'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Calligraphy Fountain'));
      await tester.pumpAndSettle();

      // Expand collapsed PageControlsBar, then open Paper Customizer dialog.
      await tester.tap(
        find.byKey(const ValueKey<String>('page-controls-collapsed-pill')),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('Customize paper'));
      await tester.tap(find.byTooltip('Customize paper'));
      await tester.pumpAndSettle();
      expect(find.text('Paper & Template'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.ensureVisible(find.text('Lined'));
      await tester.tap(find.text('Lined'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Wide'));
      await tester.tap(find.text('Wide'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Infinite Canvas'));
      await tester.tap(find.text('Infinite Canvas'));
      await tester.pumpAndSettle();

      final updated = nf.findNotebook(nb.id)!.pages.first;
      expect(updated.template, PaperTemplate.lined);
      expect(updated.templateSpacing, 36.0);
      expect(updated.canvasMode, CanvasMode.infiniteCanvas);
      expect(tester.takeException(), isNull);

      await tester.tap(find.widgetWithText(FilledButton, 'Done'));
      await tester.pumpAndSettle();
    });
  });
}
