import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noteflow/app.dart';
import 'package:noteflow/features/editor/dockable_toolbar.dart';
import 'package:noteflow/features/editor/editor_controller.dart';
import 'package:noteflow/features/editor/editor_screen.dart';
import 'package:noteflow/features/editor/ink_canvas_painter.dart';
import 'package:noteflow/features/editor/page_grid_overlay.dart';
import 'package:noteflow/features/editor/workspace/hsv_color_picker.dart';
import 'package:noteflow/models/models.dart';
import 'package:noteflow/state/noteflow_controller.dart';
import 'package:noteflow/storage/in_memory_storage_backend.dart';
import 'package:noteflow/storage/notebook_repository.dart';

Future<NoteflowController> _bootIntoNotebook(
  WidgetTester tester, {
  Size viewport = const Size(1194, 834),
  int pageCount = 1,
}) async {
  tester.view.physicalSize = viewport;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final repo = LocalNotebookRepository(backend: InMemoryStorageBackend());
  final nf = NoteflowController(repository: repo);
  await nf.initialize();
  addTearDown(nf.dispose);

  final baseNb = nf.notebooks.first;
  if (pageCount > 1) {
    final extraPages = <NotePage>[
      ...baseNb.pages,
      for (var i = 1; i < pageCount; i++)
        NotePage(
          id: 'p-extra-$i',
          index: i,
          layers: <NoteLayer>[
            NoteLayer(id: 'l-extra-$i', name: 'Layer 1'),
          ],
        ),
    ];
    nf.updateNotebook(baseNb.copyWith(pages: extraPages));
  }

  await tester.pumpWidget(NoteFlowApp(key: UniqueKey(), controller: nf));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Welcome to NoteFlow'));
  await tester.pumpAndSettle();
  expect(find.byType(EditorScreen), findsOneWidget);
  return nf;
}

void main() {
  group('Phase 5A upgrades', () {
    testWidgets(
      '1. Edge-to-edge fit, slim left rail defaults, horizontal lock at 1.0x, and Open Notebook Tabs',
      (WidgetTester tester) async {
        final nf = await _bootIntoNotebook(tester);
        final nb2 = nf.createNotebook(title: 'Physics 101');
        nf.ensureOpenNotebookTab(nb2.id);
        await tester.pumpAndSettle();

        // Default dock edge is slim left rail with always-visible Grid, Undo, Redo.
        expect(nf.settings.toolbarDockEdge, ToolbarDockEdge.left);
        expect(find.byTooltip('Page Grid'), findsOneWidget);
        expect(find.byTooltip('Undo'), findsOneWidget);
        expect(find.byTooltip('Redo'), findsOneWidget);
        expect(tester.getRect(find.byType(DockableToolbar)).width, lessThanOrEqualTo(60.0));

        // Edge-to-edge 100% width fit in Fixed Page mode.
        final pageId = nf.notebooks.first.pages.first.id;
        final pageRect =
            tester.getRect(find.byKey(ValueKey<String>('page-surface-$pageId')));
        final ivRect = tester.getRect(find.byType(InteractiveViewer));
        expect(pageRect.left, closeTo(ivRect.left, 1.0));
        expect(pageRect.width, closeTo(ivRect.width, 1.0));

        // Horizontal drift locked at 1.0x, unlocked when zoomed > 1.0x.
        final iv = tester.widget<InteractiveViewer>(find.byType(InteractiveViewer));
        final tc = iv.transformationController!;
        tc.value = Matrix4.translationValues(45.0, 0.0, 0.0);
        expect(tc.value.storage[12], closeTo(0.0, 0.01));

        tc.value = (Matrix4.identity()..scaleByDouble(2.0, 2.0, 1.0, 1.0))
          ..setTranslationRaw(-120.0, 0.0, 0.0);
        expect(tc.value.storage[12], closeTo(-120.0, 0.01));
        await tester.pumpAndSettle();

        // Switch notebook tab via Open Notebook Tabs strip, then close tab.
        expect(find.text('Welcome to NoteFlow'), findsOneWidget);
        expect(find.text('Physics 101'), findsOneWidget);
        await tester.tap(find.text('Physics 101'));
        await tester.pumpAndSettle();
        expect(find.byKey(ValueKey<String>('page-surface-${nb2.pages.first.id}')),
            findsOneWidget);

        await tester.tap(find.byTooltip('Close tab').last);
        await tester.pumpAndSettle();
        expect(nf.openNotebookIds, isNot(contains(nb2.id)));
        expect(find.byKey(ValueKey<String>('page-surface-$pageId')), findsOneWidget);

        // Verify persisted openNotebookIds in AppSettings and tab chevron menu actions.
        final nb3 = nf.createNotebook(title: 'Chemistry');
        nf.ensureOpenNotebookTab(nb3.id);
        await tester.pumpAndSettle();
        expect(nf.settings.openNotebookIds, containsAll(<String>[nf.notebooks.first.id, nb3.id]));

        await tester.tap(find.byTooltip('Tab options'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Close Other Tabs'));
        await tester.pumpAndSettle();
        expect(nf.openNotebookIds, equals(<String>[nf.notebooks.first.id]));

        await tester.tap(find.byTooltip('Tab options'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Close All Tabs'));
        await tester.pumpAndSettle();
        expect(nf.openNotebookIds, isEmpty);
      },
    );

    testWidgets(
      '2. Continuous vertical scroll updates 1 / N badge, routes stylus ink to Page 2, and + Add Next Page inherits last page style',
      (WidgetTester tester) async {
        final nf = await _bootIntoNotebook(tester, pageCount: 2);
        final nbId = nf.notebooks.first.id;
        final pages = nf.findNotebook(nbId)!.pages;
        expect(find.text('1 / 2'), findsOneWidget);

        // Customize page 2 with Warm Cream + Lined so footer inherits it.
        nf.updateNotebook(
          nf.findNotebook(nbId)!.copyWith(
            pages: <NotePage>[
              pages[0],
              pages[1].copyWith(
                paperColorValue: 0xFFFBF7EE,
                template: PaperTemplate.lined,
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();

        // Enable Pan mode to scroll vertically to Page 2, updating badge to 2 / 2.
        await tester.tap(find.byTooltip('Pan mode'));
        await tester.pumpAndSettle();
        final iv = tester.widget<InteractiveViewer>(find.byType(InteractiveViewer));
        final tc = iv.transformationController!;
        final page2Finder =
            find.byKey(ValueKey<String>('page-surface-${pages[1].id}'));
        final page2Top = tester.getTopLeft(page2Finder).dy -
            tester.getTopLeft(find.byType(InteractiveViewer)).dy;
        tc.value = Matrix4.translationValues(0.0, -(page2Top + 80.0), 0.0);
        await tester.pumpAndSettle();
        expect(find.text('2 / 2'), findsOneWidget);

        // Stylus draws directly onto Page 2 even while Pan mode is active.
        final p2VisibleCenter = Offset(
          tester.getCenter(find.byType(InteractiveViewer)).dx,
          tester.getRect(find.byType(InteractiveViewer)).top + 160.0,
        );
        final stylus = await tester.startGesture(
          p2VisibleCenter - const Offset(30, 0),
          kind: PointerDeviceKind.stylus,
          pointer: 501,
        );
        await stylus.moveBy(const Offset(70, 15));
        await stylus.up();
        await tester.pumpAndSettle();

        final updatedPages = nf.findNotebook(nbId)!.pages;
        expect(updatedPages[0].layers.single.strokes, isEmpty);
        expect(updatedPages[1].layers.single.strokes, hasLength(1));

        // Scroll to "+ Add Next Page" footer and tap it -> Page 3 inherits Page 2 color & template.
        final ivRect = tester.getRect(find.byType(InteractiveViewer));
        final footerDy = tester.getCenter(find.text('+ Add Next Page')).dy;
        final deltaY = footerDy - (ivRect.top + ivRect.height * 0.5);
        tc.value = Matrix4.translationValues(
          0.0,
          tc.value.storage[13] - deltaY,
          0.0,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('+ Add Next Page'));
        await tester.pumpAndSettle();
        final afterAdd = nf.findNotebook(nbId)!.pages;
        expect(afterAdd, hasLength(3));
        expect(afterAdd[2].paperColorValue, 0xFFFBF7EE);
        expect(afterAdd[2].template, PaperTemplate.lined);
        expect(find.text('3 / 3'), findsOneWidget);
        // Viewport virtualization mounts only visible ± 1 pages (Pages 2 & 3).
        expect(
          find.byWidgetPredicate(
            (Widget w) => w is CustomPaint && w.painter is InkCanvasPainter,
          ),
          findsNWidgets(2),
        );
        expect(
          find.byKey(ValueKey<String>('page-surface-${afterAdd[0].id}')),
          findsNothing,
        );
        expect(
          find.byKey(ValueKey<String>('page-surface-${afterAdd[1].id}')),
          findsOneWidget,
        );
        expect(
          find.byKey(ValueKey<String>('page-surface-${afterAdd[2].id}')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      '3. Per-page paper colors & 4. HSV Color Wheel popover with Hex & quick-cycle swatches',
      (WidgetTester tester) async {
        final nf = await _bootIntoNotebook(tester, pageCount: 2);
        final nbId = nf.notebooks.first.id;

        // Expand collapsed PageControlsBar, then open Paper Customizer and verify swatches.
        await tester.tap(
          find.byKey(const ValueKey<String>('page-controls-collapsed-pill')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Customize paper'));
        await tester.pumpAndSettle();
        for (final label in const <String>[
          'True Black',
          'Soft Dark',
          'Pure White',
          'Warm Cream',
          'Legal Yellow',
          'Pale Blue',
          'Sage',
          'Custom paper color',
        ]) {
          expect(find.byTooltip(label), findsAtLeastNWidgets(1));
        }

        await tester.ensureVisible(find.byTooltip('Legal Yellow'));
        await tester.tap(find.byTooltip('Legal Yellow'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Done'));
        await tester.pumpAndSettle();

        final pages = nf.findNotebook(nbId)!.pages;
        expect(pages[0].paperColorValue, 0xFFFEF9E7);
        expect(pages[1].paperColorValue, kThemePaperColorSentinel);

        // Open 12x10 Color Grid popover from '+' button, switch to Wheel, enter Hex #12AB89, and pin to rail.
        await tester.ensureVisible(find.byTooltip('Custom color'));
        await tester.tap(find.byTooltip('Custom color'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('color-grid-matrix')), findsOneWidget);
        expect(find.byKey(const Key('color-grid-cell-0-0')), findsOneWidget);
        expect(find.byKey(const Key('color-grid-cell-9-11')), findsOneWidget);

        await tester.tap(find.text('Wheel'));
        await tester.pumpAndSettle();
        expect(find.byType(HsvColorPickerPanel), findsOneWidget);
        await tester.enterText(find.byKey(const Key('hsv-hex-input')), '#12AB89');
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Pin current color'));
        await tester.pumpAndSettle();
        expect(nf.settings.customPaletteColors, contains(0xFF12AB89));

        // Switch to Palettes tab and apply Dark Neon -> syncs rail dots live.
        await tester.tap(find.text('Palettes'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Dark Neon'));
        await tester.pumpAndSettle();
        expect(nf.settings.customPaletteColors.first, 0xFF00F5D4);
      },
    );

    test('NotePage rotationQuarterTurns round-trips JSON cleanly and preserves legacy defaults',
        () {
      final legacy = NotePage.fromJson(const <String, dynamic>{
        'id': 'p-old',
        'index': 0,
      });
      expect(legacy.rotationQuarterTurns, 0);
      expect(legacy.toJson().containsKey('rotationQuarterTurns'), isFalse);

      final rotated = legacy.copyWith(rotationQuarterTurns: 3);
      expect(rotated.displayLogicalSize, const Size(842, 595));
      final restored = NotePage.fromJson(
        jsonDecode(jsonEncode(rotated.toJson())) as Map<String, dynamic>,
      );
      expect(restored, equals(rotated));
      expect(restored.rotationQuarterTurns, 3);
    });

    testWidgets(
      '5. All-Pages Grid Preview Overlay: responsive columns, actions, rotation, extract, and Undo/Redo',
      (WidgetTester tester) async {
        final nf = await _bootIntoNotebook(tester, pageCount: 2);
        final nbId = nf.notebooks.first.id;

        // Open Page Grid from top of left rail.
        await tester.tap(find.byTooltip('Page Grid'));
        await tester.pumpAndSettle();
        expect(find.byType(PageGridOverlay), findsOneWidget);
        expect(
          tester.widget<GridView>(find.byType(GridView)).gridDelegate,
          isA<SliverGridDelegateWithFixedCrossAxisCount>().having(
            (SliverGridDelegateWithFixedCrossAxisCount d) => d.crossAxisCount,
            'crossAxisCount',
            4,
          ),
        );

        // + Insert creates a 3rd page; Undo reverts to 2; Redo restores 3.
        await tester.tap(find.text('+ Insert'));
        await tester.pumpAndSettle();
        expect(nf.findNotebook(nbId)!.pages, hasLength(3));
        await tester.tap(find.byTooltip('Undo page action'));
        await tester.pumpAndSettle();
        expect(nf.findNotebook(nbId)!.pages, hasLength(2));
        await tester.tap(find.byTooltip('Redo page action'));
        await tester.pumpAndSettle();
        expect(nf.findNotebook(nbId)!.pages, hasLength(3));

        // Rotate persists rotationQuarterTurns = 1 (90 deg).
        await tester.tap(find.text('Rotate'));
        await tester.pumpAndSettle();
        final activeIdx = nf.findNotebook(nbId)!.pages.indexWhere(
              (NotePage p) => p.rotationQuarterTurns == 1,
            );
        expect(activeIdx, isNonNegative);

        // Copy & Paste creates a fresh page ID.
        await tester.tap(find.text('Copy'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Paste'));
        await tester.pumpAndSettle();
        final afterPaste = nf.findNotebook(nbId)!.pages;
        expect(afterPaste, hasLength(4));
        expect(
          afterPaste.map((NotePage p) => p.id).toSet(),
          hasLength(4),
        );

        // Select mode -> Extract creates a new notebook.
        await tester.tap(find.text('Select'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('1').first);
        await tester.pumpAndSettle();
        final beforeNbCount = nf.notebooks.length;
        await tester.tap(find.text('Extract'));
        await tester.pumpAndSettle();
        expect(nf.notebooks.length, beforeNbCount + 1);

        // Delete keeps >= 1 page and check 2 columns on 320x800 Slide Over.
        tester.view.physicalSize = const Size(320, 800);
        await tester.pumpAndSettle();
        expect(
          tester.widget<GridView>(find.byType(GridView)).gridDelegate,
          isA<SliverGridDelegateWithFixedCrossAxisCount>().having(
            (SliverGridDelegateWithFixedCrossAxisCount d) => d.crossAxisCount,
            'crossAxisCount',
            2,
          ),
        );
        expect(tester.takeException(), isNull);

        // Tapping page 2 jumps directly to it and closes PageGridOverlay.
        await tester.tap(find.text('2').first);
        await tester.pumpAndSettle();
        expect(find.byType(PageGridOverlay), findsNothing);
        expect(find.text('2 / 4'), findsOneWidget);
      },
    );

    test('EditorController reorderPage and deletePages guard >= 1 page with Undo/Redo',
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

      expect(editor.deletePages(<int>[0]), isFalse);
      editor.addPage();
      editor.addPage();
      expect(editor.pages, hasLength(3));
      final p0 = editor.pages[0].id;
      final p2 = editor.pages[2].id;

      expect(editor.reorderPage(0, 2), isTrue);
      expect(editor.pages[2].id, p0);
      expect(editor.pages[1].id, p2);

      editor.undoPageList();
      expect(editor.pages[0].id, p0);
      editor.redoPageList();
      expect(editor.pages[2].id, p0);
    });
  });
}
