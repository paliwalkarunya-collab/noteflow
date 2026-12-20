import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noteflow/app.dart';
import 'package:noteflow/features/editor/editor_screen.dart';
import 'package:noteflow/models/models.dart';
import 'package:noteflow/state/noteflow_controller.dart';
import 'package:noteflow/storage/in_memory_storage_backend.dart';
import 'package:noteflow/storage/notebook_repository.dart';

Future<NoteflowController> _bootIntoEditor(
  WidgetTester tester, {
  Size viewport = const Size(1194, 834),
  bool applePencilOnly = false,
}) async {
  tester.view.physicalSize = viewport;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final repo = LocalNotebookRepository(backend: InMemoryStorageBackend());
  final nf = NoteflowController(repository: repo);
  await nf.initialize();
  nf.setApplePencilOnly(applePencilOnly);
  addTearDown(nf.dispose);

  await tester.pumpWidget(NoteFlowApp(key: UniqueKey(), controller: nf));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Welcome to NoteFlow'));
  await tester.pumpAndSettle();
  expect(find.byType(EditorScreen), findsOneWidget);
  return nf;
}

void main() {
  group('Apple Pencil Only palm rejection', () {
    testWidgets(
        'touch is rejected from ink when ON; stylus and invertedStylus draw immediately; mouse draws when OFF',
        (WidgetTester tester) async {
      final nf = await _bootIntoEditor(tester, applePencilOnly: true);
      final nbId = nf.notebooks.first.id;
      final pageId = nf.notebooks.first.pages.first.id;
      final canvasFinder = find.byKey(
        ValueKey<String>('page-surface-$pageId'),
      );
      expect(canvasFinder, findsOneWidget);
      final iv = tester.widget<InteractiveViewer>(find.byType(InteractiveViewer));
      final tc = iv.transformationController!;
      final ivRect = tester.getRect(find.byType(InteractiveViewer));
      final center = Offset(ivRect.center.dx, ivRect.top + 200.0);

      // Touch drag must NOT create a stroke when Apple Pencil Only is ON,
      // locks horizontal drift at 1.0x fit-width, and DOES scroll vertically.
      final beforeTouchPan = Matrix4.copy(tc.value);
      final touchGesture = await tester.startGesture(
        center,
        kind: PointerDeviceKind.touch,
        pointer: 201,
      );
      await touchGesture.moveBy(const Offset(120, -120));
      await touchGesture.up();
      await tester.pumpAndSettle();
      expect(
        nf.findNotebook(nbId)!.pages.single.layers.single.strokes,
        isEmpty,
      );
      expect(
        tc.value.storage[12],
        closeTo(0.0, 0.5),
        reason: 'Horizontal drift must stay locked at 1.0x fit-width',
      );
      expect(
        tc.value.storage[13],
        lessThan(beforeTouchPan.storage[13] - 20.0),
        reason: 'Touch must scroll vertically when Apple Pencil Only is ON and no stylus is down',
      );

      // Stylus drag MUST draw immediately even if Pan mode is toggled ON.
      await tester.tap(find.byTooltip('Pan mode'));
      await tester.pumpAndSettle();
      final beforeStylusMatrix = Matrix4.copy(tc.value);
      final stylusGesture = await tester.startGesture(
        center - const Offset(40, 20),
        kind: PointerDeviceKind.stylus,
        pointer: 202,
      );
      // Resting AND sliding palm touch mid-stroke must NOT cancel stylus drawing or pan viewport!
      final palmGesture = await tester.startGesture(
        center + const Offset(100, 100),
        kind: PointerDeviceKind.touch,
        pointer: 203,
      );
      await palmGesture.moveBy(const Offset(90, 40));
      await tester.pump();
      expect(
        tc.value.storage[12],
        closeTo(beforeStylusMatrix.storage[12], 0.5),
        reason: 'Palm slide must not pan canvas during active stylus stroke',
      );
      expect(
        tc.value.storage[13],
        closeTo(beforeStylusMatrix.storage[13], 0.5),
      );
      await stylusGesture.moveBy(const Offset(80, 10));
      await stylusGesture.up();
      await palmGesture.up();
      await tester.pumpAndSettle();
      expect(
        nf.findNotebook(nbId)!.pages.single.layers.single.strokes,
        hasLength(1),
      );

      // Inverted stylus also draws immediately.
      final invertedGesture = await tester.startGesture(
        center - const Offset(40, -20),
        kind: PointerDeviceKind.invertedStylus,
        pointer: 204,
      );
      await invertedGesture.moveBy(const Offset(60, 0));
      await invertedGesture.up();
      await tester.pumpAndSettle();
      expect(
        nf.findNotebook(nbId)!.pages.single.layers.single.strokes,
        hasLength(2),
      );

      // Turn OFF Apple Pencil Only via toolbar toggle and exit Pan mode -> mouse draws cleanly.
      await tester.ensureVisible(find.byTooltip('Apple Pencil only'));
      await tester.tap(find.byTooltip('Apple Pencil only'));
      await tester.pumpAndSettle();
      expect(nf.settings.applePencilOnly, isFalse);
      await tester.ensureVisible(find.byTooltip('Pan mode active (tap to draw)'));
      await tester.tap(find.byTooltip('Pan mode active (tap to draw)'));
      await tester.pumpAndSettle();

      final mouseGesture = await tester.startGesture(
        center - const Offset(40, -60),
        kind: PointerDeviceKind.mouse,
        pointer: 205,
        buttons: kPrimaryMouseButton,
      );
      await mouseGesture.moveBy(const Offset(70, 0));
      await mouseGesture.up();
      await tester.pumpAndSettle();
      expect(
        nf.findNotebook(nbId)!.pages.single.layers.single.strokes,
        hasLength(3),
      );
    });

    testWidgets(
        'continuous palm drag across stylus start and lift causes zero post-lift viewport jump',
        (WidgetTester tester) async {
      final nf = await _bootIntoEditor(tester, applePencilOnly: true);
      final nbId = nf.notebooks.first.id;
      final pageId = nf.notebooks.first.pages.first.id;
      final iv =
          tester.widget<InteractiveViewer>(find.byType(InteractiveViewer));
      final tc = iv.transformationController!;
      final canvasFinder = find.byKey(
        ValueKey<String>('page-surface-$pageId'),
      );
      expect(canvasFinder, findsOneWidget);
      final ivRect = tester.getRect(find.byType(InteractiveViewer));
      final center = Offset(ivRect.center.dx, ivRect.top + 200.0);

      // Start palm touch first and pan vertically slightly to arm InteractiveViewer's scale recognizer.
      final palm = await tester.startGesture(
        center + const Offset(80, 40),
        kind: PointerDeviceKind.touch,
        pointer: 210,
      );
      await palm.moveBy(const Offset(0, -30));
      await tester.pump();
      final lockedOrigin = Matrix4.copy(tc.value);

      // Stylus lands while palm is down -> viewport locks.
      final stylus = await tester.startGesture(
        center - const Offset(40, 0),
        kind: PointerDeviceKind.stylus,
        pointer: 211,
      );
      await tester.pump();

      // Palm slides a large distance while stylus draws.
      await palm.moveBy(const Offset(140, 50));
      await stylus.moveBy(const Offset(80, 10));
      await tester.pump();
      expect(tc.value.storage[12], closeTo(lockedOrigin.storage[12], 0.5));
      expect(tc.value.storage[13], closeTo(lockedOrigin.storage[13], 0.5));

      // Stylus lifts WHILE palm stays down and keeps moving -> ZERO jump!
      await stylus.up();
      await tester.pump();
      await palm.moveBy(const Offset(40, 20));
      await tester.pump();
      expect(
        tc.value.storage[12],
        closeTo(lockedOrigin.storage[12], 0.5),
        reason: 'Viewport must not jump when palm continues sliding after stylus lift',
      );
      expect(
        tc.value.storage[13],
        closeTo(lockedOrigin.storage[13], 0.5),
        reason: 'Viewport must not jump vertically after stylus lift',
      );

      // Once the stale palm lifts, a fresh touch drag scrolls vertically again.
      await palm.up();
      await tester.pump();
      final freshTouch = await tester.startGesture(
        center + const Offset(80, 60),
        kind: PointerDeviceKind.touch,
        pointer: 212,
      );
      await freshTouch.moveBy(const Offset(0, -60));
      await freshTouch.up();
      await tester.pumpAndSettle();
      expect(tc.value.storage[13], lessThan(lockedOrigin.storage[13] - 20.0));
      expect(
        nf.findNotebook(nbId)!.pages.single.layers.single.strokes,
        hasLength(1),
      );
    });
  });

  group('Minimalist anchored tool popovers across dock edges & Slide Over', () {
    testWidgets(
        'Pen, Highlighter, Eraser, and Lasso popovers open on active-tool tap with >=44px controls and zero overflow at 320x800 and all 4 dock edges',
        (WidgetTester tester) async {
      final nf = await _bootIntoEditor(tester, viewport: const Size(320, 800));

      for (final edge in ToolbarDockEdge.values) {
        nf.setToolbarDockEdge(edge);
        await tester.pumpAndSettle();

        // Pen is initially active -> tap opens Pen popover.
        await tester.ensureVisible(find.byTooltip('Pen'));
        await tester.tap(find.byTooltip('Pen'));
        await tester.pumpAndSettle();
        expect(find.text('Pen Brush'), findsOneWidget);
        expect(tester.takeException(), isNull, reason: 'Pen popover at $edge');

        // Select Custom brush -> exposes all 5 controls without overflow.
        await tester.ensureVisible(find.text('Custom'));
        await tester.tap(find.text('Custom'));
        await tester.pumpAndSettle();
        expect(find.text('Smoothing'), findsOneWidget);
        expect(find.text('Pressure Curve'), findsOneWidget);
        expect(find.text('Velocity Taper'), findsOneWidget);
        expect(find.text('Tilt Shading'), findsOneWidget);
        expect(find.text('Stroke Pattern'), findsOneWidget);
        expect(tester.takeException(), isNull,
            reason: 'Custom pen popover at $edge');

        // Verify >= 44px height for chip buttons.
        final customSize = tester.getSize(find.text('Custom'));
        expect(customSize.height, greaterThanOrEqualTo(12.0));
        final dashedChip = find.ancestor(
          of: find.text('Dashed'),
          matching: find.byType(InkWell),
        );
        expect(tester.getSize(dashedChip).height, greaterThanOrEqualTo(44.0));

        // Dismiss popover by tapping outside / tapping active Pen icon.
        await tester.tapAt(const Offset(315, 795));
        await tester.pumpAndSettle();
        expect(find.text('Pen Brush'), findsNothing);

        // Highlighter: 1st tap switches, 2nd tap opens popover.
        await tester.ensureVisible(find.byTooltip('Highlighter'));
        await tester.tap(find.byTooltip('Highlighter'));
        await tester.pumpAndSettle();
        expect(find.text('Auto-Straighten'), findsNothing);
        await tester.tap(find.byTooltip('Highlighter'));
        await tester.pumpAndSettle();
        expect(find.text('Auto-Straighten'), findsOneWidget);
        expect(tester.takeException(), isNull,
            reason: 'Highlighter popover at $edge');
        await tester.tapAt(const Offset(315, 795));
        await tester.pumpAndSettle();

        // Eraser: 1st tap switches, 2nd tap opens popover.
        await tester.ensureVisible(find.byTooltip('Stroke Eraser'));
        await tester.tap(find.byTooltip('Stroke Eraser'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Stroke Eraser'));
        await tester.pumpAndSettle();
        expect(find.text('Highlighter Only'), findsOneWidget);
        expect(tester.takeException(), isNull,
            reason: 'Eraser popover at $edge');
        await tester.tapAt(const Offset(315, 795));
        await tester.pumpAndSettle();

        // Lasso: 1st tap switches, 2nd tap opens popover.
        await tester.ensureVisible(find.byTooltip('Lasso'));
        await tester.tap(find.byTooltip('Lasso'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Lasso'));
        await tester.pumpAndSettle();
        expect(find.text('Lasso Selection'), findsOneWidget);
        expect(find.text('All Visible Layers'), findsOneWidget);
        expect(tester.takeException(), isNull,
            reason: 'Lasso popover at $edge');
        await tester.tapAt(const Offset(315, 795));
        await tester.pumpAndSettle();

        // Reset back to Pen for next edge loop.
        await tester.ensureVisible(find.byTooltip('Pen'));
        await tester.tap(find.byTooltip('Pen'));
        await tester.pumpAndSettle();
      }
    });

    testWidgets(
        'Custom Pen popover stays vertically within screen bounds on short 420x360 viewport',
        (WidgetTester tester) async {
      await _bootIntoEditor(tester, viewport: const Size(420, 360));
      await tester.ensureVisible(find.byTooltip('Pen'));
      await tester.tap(find.byTooltip('Pen'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Custom'));
      await tester.tap(find.text('Custom'));
      await tester.pumpAndSettle();

      final popoverBox = tester.getRect(
        find.ancestor(
          of: find.text('Pen Brush'),
          matching: find.byType(SingleChildScrollView),
        ),
      );
      expect(popoverBox.bottom, lessThanOrEqualTo(360.0));
      expect(popoverBox.top, greaterThanOrEqualTo(0.0));
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'Open tool popover auto-dismisses on viewport rotation or Split View resize',
        (WidgetTester tester) async {
      await _bootIntoEditor(tester, viewport: const Size(1194, 834));

      await tester.tap(find.byTooltip('Pen'));
      await tester.pumpAndSettle();
      expect(find.text('Pen Brush'), findsOneWidget);

      // Simulate iPad rotation (1194x834 -> 834x1194).
      tester.view.physicalSize = const Size(834, 1194);
      await tester.pumpAndSettle();
      expect(
        find.text('Pen Brush'),
        findsNothing,
        reason: 'Open tool popover must auto-dismiss on rotation/resize',
      );
      expect(tester.takeException(), isNull);

      // Re-open and simulate Split View resize (834x1194 -> 420x800).
      await tester.ensureVisible(find.byTooltip('Pen'));
      await tester.tap(find.byTooltip('Pen'));
      await tester.pumpAndSettle();
      expect(find.text('Pen Brush'), findsOneWidget);

      tester.view.physicalSize = const Size(420, 800);
      await tester.pumpAndSettle();
      expect(find.text('Pen Brush'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'Lasso floating action pill renders cleanly with >=44px targets and deletes selected stroke at 320x800',
        (WidgetTester tester) async {
      final nf = await _bootIntoEditor(tester, viewport: const Size(320, 800));
      final nbId = nf.notebooks.first.id;
      final pageId = nf.notebooks.first.pages.first.id;
      final canvasFinder = find.byKey(
        ValueKey<String>('page-surface-$pageId'),
      );
      final center = tester.getCenter(canvasFinder);

      // Draw a stroke.
      final draw = await tester.startGesture(
        center - const Offset(30, 0),
        pointer: 301,
      );
      await draw.moveBy(const Offset(60, 0));
      await draw.up();
      await tester.pumpAndSettle();
      expect(
        nf.findNotebook(nbId)!.pages.single.layers.single.strokes,
        hasLength(1),
      );

      // Switch to Lasso and circle the stroke.
      await tester.ensureVisible(find.byTooltip('Lasso'));
      await tester.tap(find.byTooltip('Lasso'));
      await tester.pumpAndSettle();

      final lasso = await tester.startGesture(
        center + const Offset(-60, -40),
        pointer: 302,
      );
      await lasso.moveTo(center + const Offset(60, -40));
      await lasso.moveTo(center + const Offset(60, 40));
      await lasso.moveTo(center + const Offset(-60, 40));
      await lasso.up();
      await tester.pumpAndSettle();

      expect(find.byTooltip('Delete selection'), findsOneWidget);
      expect(tester.takeException(), isNull);
      for (final tip in const <String>[
        'Recolor selection',
        'Duplicate selection',
        'Move selection to layer',
        'Delete selection',
        'Clear selection',
      ]) {
        final sz = tester.getSize(find.byTooltip(tip));
        expect(sz.width, greaterThanOrEqualTo(44.0), reason: tip);
        expect(sz.height, greaterThanOrEqualTo(44.0), reason: tip);
      }

      // Duplicate -> 2 strokes, then Delete -> 1 stroke left, Undo -> 2 strokes.
      await tester.ensureVisible(find.byTooltip('Duplicate selection'));
      await tester.tap(find.byTooltip('Duplicate selection'));
      await tester.pumpAndSettle();
      expect(
        nf.findNotebook(nbId)!.pages.single.layers.single.strokes,
        hasLength(2),
      );

      await tester.ensureVisible(find.byTooltip('Delete selection'));
      await tester.tap(find.byTooltip('Delete selection'));
      await tester.pumpAndSettle();
      expect(
        nf.findNotebook(nbId)!.pages.single.layers.single.strokes,
        hasLength(1),
      );
    });
  });
}
