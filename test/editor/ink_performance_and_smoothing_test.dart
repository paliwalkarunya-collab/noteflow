import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noteflow/core/theme/app_theme.dart';
import 'package:noteflow/core/theme/app_theme_tokens.dart';
import 'package:noteflow/features/editor/dockable_toolbar.dart';
import 'package:noteflow/features/editor/editor_controller.dart';
import 'package:noteflow/features/editor/editor_screen.dart';
import 'package:noteflow/features/editor/ink_canvas_painter.dart';
import 'package:noteflow/features/editor/page_controls_bar.dart';
import 'package:noteflow/models/models.dart';
import 'package:noteflow/state/noteflow_controller.dart';
import 'package:noteflow/storage/in_memory_storage_backend.dart';
import 'package:noteflow/storage/notebook_repository.dart';

Future<NoteflowController> _createController({
  bool applePencilOnly = true,
}) async {
  final repo = LocalNotebookRepository(backend: InMemoryStorageBackend());
  final nf = NoteflowController(repository: repo);
  await nf.initialize();
  nf.setApplePencilOnly(applePencilOnly);
  return nf;
}

void main() {
  group('120Hz ink rebuild isolation & RepaintBoundary layering', () {
    testWidgets(
      '35 PointerMoveEvents during an active stylus stroke cause 0 rebuilds of EditorScreen, toolbar, and PageControlsBar and commit exact stroke on PointerUp',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1194, 834);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final nf = await _createController(applePencilOnly: true);
        addTearDown(nf.dispose);

        final p1 = NotePage(
          id: 'p-perf-1',
          index: 0,
          layers: <NoteLayer>[NoteLayer(id: 'l-perf-1', name: 'Layer 1')],
        );
        final p2 = NotePage(
          id: 'p-perf-2',
          index: 1,
          layers: <NoteLayer>[NoteLayer(id: 'l-perf-2', name: 'Layer 1')],
        );
        final nb = nf.createNotebook(title: 'Perf Notebook');
        nf.updateNotebook(nb.copyWith(pages: <NotePage>[p1, p2]));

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

        // Expand PageControlsBar before touching pen down so we verify
        // auto-collapse also occurs without rebuilding EditorScreen.
        final expandPill = find.byKey(
          const ValueKey<String>('page-controls-collapsed-pill'),
        );
        expect(expandPill, findsOneWidget);
        await tester.tap(expandPill);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('page-controls-expanded-state')),
          findsOneWidget,
        );

        final editorElement = tester.element(find.byType(EditorScreen));
        final toolbarElement = tester.element(find.byType(DockableToolbar));
        final controlsElement = tester.element(find.byType(PageControlsBar));

        // Track widget rebuilds strictly during active drawing.
        var editorRebuilds = 0;
        var toolbarRebuilds = 0;
        var controlsRebuilds = 0;
        final prevOnRebuild = debugOnRebuildDirtyWidget;
        debugOnRebuildDirtyWidget = (Element element, bool builtOnce) {
          if (identical(element, editorElement)) {
            editorRebuilds++;
          } else if (identical(element, toolbarElement)) {
            toolbarRebuilds++;
          } else if (identical(element, controlsElement)) {
            controlsRebuilds++;
          }
          prevOnRebuild?.call(element, builtOnce);
        };
        addTearDown(() => debugOnRebuildDirtyWidget = prevOnRebuild);

        final pageBox = tester.renderObject(
          find.byKey(const ValueKey<String>('page-surface-p-perf-1')),
        ) as RenderBox;
        final startGlobal = pageBox.localToGlobal(const Offset(120, 160));

        // Touch down with stylus.
        final gesture = await tester.startGesture(
          startGlobal,
          kind: PointerDeviceKind.stylus,
          pointer: 901,
        );
        await tester.pump();

        expect(editorRebuilds, 0);
        expect(toolbarRebuilds, 0);
        expect(controlsRebuilds, 0);

        // Send 35 stylus PointerMoveEvents -> ZERO rebuilds of EditorScreen/chrome.
        const moveCount = 35;
        for (var i = 1; i <= moveCount; i++) {
          final target = pageBox.localToGlobal(
            Offset(120.0 + i * 6.0, 160.0 + math.sin(i * 0.35) * 18.0),
          );
          await gesture.moveTo(
            target,
            timeStamp: Duration(milliseconds: i * 8),
          );
          await tester.pump();
          expect(editorElement.dirty, isFalse);
          expect(toolbarElement.dirty, isFalse);
          expect(controlsElement.dirty, isFalse);
        }

        expect(editorRebuilds, 0);
        expect(toolbarRebuilds, 0);
        expect(controlsRebuilds, 0);

        // Verify PageControlsBar collapsed via its own ValueListenableBuilder.
        await tester.pump(const Duration(milliseconds: 250));
        expect(expandPill, findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('page-controls-expanded-state')),
          findsNothing,
        );
        expect(editorRebuilds, 0);

        // Lift pen -> commits exact stroke (1 down + 35 moves = 36 points).
        await gesture.up(
          timeStamp: const Duration(milliseconds: (moveCount + 1) * 8),
        );
        await tester.pumpAndSettle();

        final committed =
            nf.findNotebook(nb.id)!.pages.first.layers.first.strokes;
        expect(committed, hasLength(1));
        expect(committed.single.points, hasLength(moveCount + 1));
        expect(committed.single.points.first.x, closeTo(120.0, 0.5));
        expect(committed.single.points.first.y, closeTo(160.0, 0.5));
        expect(committed.single.points.last.x, closeTo(120.0 + moveCount * 6.0, 0.5));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'floating chrome widgets are isolated inside RepaintBoundary and per-page active listenables do not notify sibling pages',
      (WidgetTester tester) async {
        final nf = await _createController(applePencilOnly: false);
        addTearDown(nf.dispose);

        final p1 = NotePage(
          id: 'p-iso-1',
          index: 0,
          layers: <NoteLayer>[NoteLayer(id: 'l-iso-1', name: 'Layer 1')],
        );
        final p2 = NotePage(
          id: 'p-iso-2',
          index: 1,
          layers: <NoteLayer>[NoteLayer(id: 'l-iso-2', name: 'Layer 1')],
        );
        final nb = nf.createNotebook(title: 'Isolation Test');
        nf.updateNotebook(nb.copyWith(pages: <NotePage>[p1, p2]));

        final editor = EditorController(
          noteflowController: nf,
          notebookId: nb.id,
        );
        addTearDown(editor.dispose);

        var p1Ticks = 0;
        var p2Ticks = 0;
        editor.activeStrokeListenableForPage('p-iso-1').addListener(() => p1Ticks++);
        editor.activeStrokeListenableForPage('p-iso-2').addListener(() => p2Ticks++);

        editor.startStroke(
          const Offset(20, 20),
          const PointerDownEvent(position: Offset(20, 20), pointer: 1),
        );
        for (var i = 1; i <= 10; i++) {
          editor.updateStroke(
            Offset(20.0 + i * 5.0, 20.0 + i * 2.0),
            PointerMoveEvent(
              position: Offset(20.0 + i * 5.0, 20.0 + i * 2.0),
              pointer: 1,
              timeStamp: Duration(milliseconds: i * 8),
            ),
          );
        }
        expect(p1Ticks, 11);
        expect(p2Ticks, 0);
        editor.endStroke();
        expect(p1Ticks, 12);
        expect(p2Ticks, 0);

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

        expect(
          find.ancestor(
            of: find.byType(DockableToolbar),
            matching: find.byType(RepaintBoundary),
          ),
          findsWidgets,
        );
        expect(
          find.ancestor(
            of: find.byType(PageControlsBar),
            matching: find.byType(RepaintBoundary),
          ),
          findsWidgets,
        );

        // InkCanvasPainter.shouldRepaint ignores freshly allocated equal wrappers.
        final layer = p1.layers.first;
        final layersCopy = <NoteLayer>[layer];
        final painterA = InkCanvasPainter(
          layers: <NoteLayer>[layer],
          isDarkPaper: false,
          hiddenStrokeIds: <String>{'s1'},
        );
        final painterB = InkCanvasPainter(
          layers: layersCopy,
          isDarkPaper: false,
          hiddenStrokeIds: <String>{'s1'},
        );
        expect(painterA.shouldRepaint(painterB), isFalse);
      },
    );
  });

  group('IncrementalStrokeBuilder curve, jitter & width smoothing', () {
    test(
      'handles sudden dt spikes, duplicate/negative timestamps, and NaN/Inf inputs without NaN/Inf widths or blobs',
      () {
        final builder = IncrementalStrokeBuilder(
          baseWidth: 4.5,
          brushProfile: BrushProfile.fountain,
          isHighlighter: false,
          smoothing: 0.45,
          pressureCurve: 0.85,
          velocityTaper: 0.65,
          tiltShading: 0.55,
        );

        final hostilePoints = <StrokePoint>[
          const StrokePoint(x: 10, y: 10, pressure: 0.4, tilt: 0.2, timestampMs: 100),
          // Invalid non-finite sample must be safely skipped.
          const StrokePoint(
            x: double.nan,
            y: 20,
            pressure: double.infinity,
            tilt: double.nan,
            timestampMs: 108,
          ),
          // Duplicate timestamp (dt == 0).
          const StrokePoint(x: 20, y: 12, pressure: 0.5, tilt: 0.2, timestampMs: 100),
          // Backwards timestamp jump (negative delta).
          const StrokePoint(x: 32, y: 18, pressure: double.infinity, tilt: 99, timestampMs: 10),
          // Massive dropped-frame dt spike (5000ms) + sudden pressure spike.
          const StrokePoint(x: 48, y: 20, pressure: 1.0, tilt: -99, timestampMs: 5010),
          // Sudden zero pressure drop.
          const StrokePoint(x: 62, y: 19, pressure: 0.0, tilt: 0.0, timestampMs: 5011),
          const StrokePoint(x: 78, y: 22, pressure: 0.5, tilt: 0.1, timestampMs: 5019),
        ];

        var prevWidth = 0.0;
        final maxAllowedStep = math.max(0.6, 4.5 * 0.22) + 1e-6;
        for (final pt in hostilePoints) {
          final accepted = builder.addPoint(pt);
          expect(builder.currentWidth.isFinite, isTrue);
          expect(builder.currentWidth, greaterThanOrEqualTo(0.5));
          expect(builder.currentWidth, lessThanOrEqualTo(4.5 * 2.4));
          if (accepted && prevWidth > 0.0) {
            expect(
              (builder.currentWidth - prevWidth).abs(),
              lessThanOrEqualTo(maxAllowedStep),
              reason: 'Width transition must stay low-pass clamped on spikes',
            );
          }
          prevWidth = builder.currentWidth;
        }

        expect(builder.bounds.left.isFinite, isTrue);
        expect(builder.bounds.top.isFinite, isTrue);
        expect(builder.bounds.right.isFinite, isTrue);
        expect(builder.bounds.bottom.isFinite, isTrue);
        expect(builder.runs, isNotEmpty);
        for (final run in builder.runs) {
          expect(run.width.isFinite, isTrue);
          expect(run.width, greaterThanOrEqualTo(0.5));
          expect(run.path.getBounds().width.isFinite, isTrue);
          expect(run.path.getBounds().height.isFinite, isTrue);
        }

        // Non-finite baseWidth also sanitizes cleanly.
        final nanBase = IncrementalStrokeBuilder(
          baseWidth: double.nan,
          brushProfile: BrushProfile.ballpoint,
          isHighlighter: false,
          smoothing: double.infinity,
          pressureCurve: double.nan,
        );
        nanBase.addPoint(const StrokePoint(x: 0, y: 0, timestampMs: 0));
        nanBase.addPoint(const StrokePoint(x: 10, y: 0, timestampMs: 8));
        expect(nanBase.currentWidth.isFinite, isTrue);
        expect(nanBase.currentWidth, greaterThan(0.0));
      },
    );

    test(
      'preserves first point and tiny dots while filtering only sub-pixel jitter (< 0.4 logical px)',
      () {
        final builder = IncrementalStrokeBuilder(
          baseWidth: 3.0,
          brushProfile: BrushProfile.ballpoint,
          isHighlighter: false,
          smoothing: 0.25,
        );

        // First point always captured immediately.
        expect(
          builder.addPoint(const StrokePoint(x: 50, y: 60, timestampMs: 0)),
          isTrue,
        );
        expect(builder.pointCount, 1);
        expect(builder.lastPoint, const Offset(50, 60));

        // Sub-pixel jitter (< 0.4px) is filtered out.
        expect(
          builder.addPoint(const StrokePoint(x: 50.2, y: 60.1, timestampMs: 8)),
          isFalse,
        );
        expect(
          builder.addPoint(const StrokePoint(x: 50.0, y: 60.35, timestampMs: 16)),
          isFalse,
        );
        expect(builder.pointCount, 1);

        // Real small movement (>= 0.4px, e.g. tight cursive loop or dot tail) is preserved.
        expect(
          builder.addPoint(const StrokePoint(x: 50.6, y: 60.0, timestampMs: 24)),
          isTrue,
        );
        expect(builder.pointCount, 2);
        expect(builder.runs, isNotEmpty);
      },
    );

    test(
      'sharp hairpin turns remain bounded, live vs committed builders produce identical geometry, and One-Euro steadies slow tremor more than fast strokes',
      () {
        final hairpin = <StrokePoint>[
          const StrokePoint(x: 0, y: 50, pressure: 0.7, timestampMs: 0),
          const StrokePoint(x: 40, y: 50, pressure: 0.75, timestampMs: 8),
          const StrokePoint(x: 80, y: 50, pressure: 0.8, timestampMs: 16),
          const StrokePoint(x: 81, y: 51, pressure: 0.85, timestampMs: 24),
          const StrokePoint(x: 40, y: 52, pressure: 0.7, timestampMs: 32),
          const StrokePoint(x: 2, y: 53, pressure: 0.4, timestampMs: 40),
        ];

        final live = IncrementalStrokeBuilder(
          baseWidth: 4.5,
          brushProfile: BrushProfile.fountain,
          isHighlighter: false,
          smoothing: 0.45,
          pressureCurve: 0.85,
          velocityTaper: 0.65,
          tiltShading: 0.55,
        );
        for (final p in hairpin) {
          live.addPoint(p);
        }
        final committed = IncrementalStrokeBuilder.fromPoints(
          hairpin,
          baseWidth: 4.5,
          brushProfile: BrushProfile.fountain,
          isHighlighter: false,
          smoothing: 0.45,
          pressureCurve: 0.85,
          velocityTaper: 0.65,
          tiltShading: 0.55,
        );

        // Bit-for-bit identical live vs committed geometry.
        expect(live.pointCount, committed.pointCount);
        expect(live.lastPoint, committed.lastPoint);
        expect(live.lastMid, committed.lastMid);
        expect(live.currentWidth, committed.currentWidth);
        expect(live.bounds, committed.bounds);
        expect(live.runs.length, committed.runs.length);
        for (var i = 0; i < live.runs.length; i++) {
          expect(live.runs[i].width, committed.runs[i].width);
          expect(live.runs[i].path.getBounds(), committed.runs[i].path.getBounds());
        }

        // Sharp reversal stays strictly bounded without spikes.
        expect(live.bounds.left, greaterThanOrEqualTo(-1.0));
        expect(live.bounds.right, lessThanOrEqualTo(82.0));
        expect(live.bounds.top, greaterThanOrEqualTo(49.0));
        expect(live.bounds.bottom, lessThanOrEqualTo(54.0));

        // Adaptive One-Euro: slow zigzag tremor gets damped more than fast stroke.
        final slowTremor = IncrementalStrokeBuilder(
          baseWidth: 3.0,
          brushProfile: BrushProfile.fountain,
          isHighlighter: false,
          smoothing: 0.65,
        );
        final fastZigzag = IncrementalStrokeBuilder(
          baseWidth: 3.0,
          brushProfile: BrushProfile.fountain,
          isHighlighter: false,
          smoothing: 0.65,
        );
        for (var i = 0; i < 12; i++) {
          final sign = i.isEven ? 1.0 : -1.0;
          slowTremor.addPoint(
            StrokePoint(x: i * 1.0, y: 50.0 + sign * 2.0, timestampMs: i * 16),
          );
          fastZigzag.addPoint(
            StrokePoint(x: i * 24.0, y: 50.0 + sign * 2.0, timestampMs: i * 8),
          );
        }
        expect(
          slowTremor.bounds.height,
          lessThan(fastZigzag.bounds.height),
          reason: 'Adaptive smoothing must damp slow hand tremor more strongly than fast strokes',
        );
      },
    );
  });
}
