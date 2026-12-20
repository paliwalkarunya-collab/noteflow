import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noteflow/app.dart';
import 'package:noteflow/features/editor/canvas_commands.dart';
import 'package:noteflow/features/editor/editor_controller.dart';
import 'package:noteflow/features/editor/editor_screen.dart';
import 'package:noteflow/features/editor/study/outline_drawer.dart';
import 'package:noteflow/features/editor/study/study_timer_pill.dart';
import 'package:noteflow/features/editor/study/tape_painter.dart';
import 'package:noteflow/models/models.dart';
import 'package:noteflow/state/noteflow_controller.dart';
import 'package:noteflow/storage/in_memory_storage_backend.dart';
import 'package:noteflow/storage/notebook_repository.dart';

void main() {
  group('StudyTape & NotePage backwards-compatible serialization', () {
    test('StudyTape round-trips JSON, defaults pattern/revealed, and hit-tests',
        () {
      for (final pattern in TapePattern.values) {
        final tape = StudyTape(
          id: 't-${pattern.name}',
          x: 24.5,
          y: 120.25,
          width: 180.0,
          height: 28.0,
          colorValue: StudyTape.defaultColors.first,
          pattern: pattern,
          revealed: pattern == TapePattern.dotted,
        );

        final decoded =
            jsonDecode(jsonEncode(tape.toJson())) as Map<String, dynamic>;
        final restored = StudyTape.fromJson(decoded);
        expect(restored, equals(tape));
        expect(restored.hashCode, equals(tape.hashCode));
      }

      // Minimal JSON with integer coords & missing optional fields.
      final minimal = StudyTape.fromJson(const <String, dynamic>{
        'id': 't-min',
        'x': 10,
        'y': 20,
        'width': 100,
        'height': 24,
        'colorValue': 0xFFE8D9B5,
      });
      expect(minimal.x, 10.0);
      expect(minimal.pattern, TapePattern.solid);
      expect(minimal.revealed, isFalse);
      expect(minimal.contains(const Offset(50, 32)), isTrue);
      expect(minimal.contains(const Offset(5, 32)), isFalse);
      expect(minimal.contains(const Offset(6, 32), slop: 5.0), isTrue);

      final unknownPattern = StudyTape.fromJson(const <String, dynamic>{
        'id': 't-unk',
        'x': 0,
        'y': 0,
        'width': 40,
        'height': 24,
        'colorValue': 0xFFE8D9B5,
        'pattern': 'zigzag',
      });
      expect(unknownPattern.pattern, TapePattern.solid);
    });

    test('NotePage.fromJson stays backwards-compatible with Phase 1 & 2 saves',
        () {
      final legacy = NotePage.fromJson(const <String, dynamic>{
        'id': 'legacy-p1',
        'index': 0,
        'canvasMode': 'fixedPage',
        'pageSize': 'a4',
        'template': 'dotted',
        'paperColorValue': 0,
        'layers': <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'legacy-l1',
            'name': 'Layer 1',
            'strokes': <dynamic>[],
          },
        ],
      });
      expect(legacy.tapes, isEmpty);
      expect(legacy.bookmarked, isFalse);
      expect(legacy.bookmarkLabel, isNull);

      final tape = StudyTape(
        id: 'tape-1',
        x: 50,
        y: 80,
        width: 140,
        height: 26,
        colorValue: StudyTape.defaultColors[1],
        pattern: TapePattern.striped,
      );
      final enriched = legacy.copyWith(
        tapes: <StudyTape>[tape],
        bookmarked: true,
        bookmarkLabel: 'Key Definitions',
      );
      final decoded =
          jsonDecode(jsonEncode(enriched.toJson())) as Map<String, dynamic>;
      final roundTripped = NotePage.fromJson(decoded);
      expect(roundTripped, equals(enriched));
      expect(roundTripped.hashCode, equals(enriched.hashCode));
      expect(() => roundTripped.tapes.add(tape), throwsUnsupportedError);

      final cleared = roundTripped.copyWith(clearBookmarkLabel: true);
      expect(cleared.bookmarkLabel, isNull);
      expect(cleared.bookmarked, isTrue);
    });
  });

  group('TapeChangeCommand and EditorController study tools', () {
    test('TapeChangeCommand preserves identical(nextPage, page) no-op guard', () {
      const t1 = StudyTape(
        id: 't1',
        x: 10,
        y: 10,
        width: 120,
        height: 24,
        colorValue: 0xFFE8D9B5,
      );
      var page = NotePage(
        id: 'p1',
        index: 0,
        layers: <NoteLayer>[NoteLayer(id: 'l1', name: 'Layer 1')],
      );
      final history = EditorCommandHistory();

      page = history.apply(
        page,
        TapeChangeCommand(
          previousTapes: page.tapes,
          nextTapes: const <StudyTape>[t1],
        ),
      );
      expect(page.tapes, hasLength(1));

      page = history.undo(page);
      expect(page.tapes, isEmpty);
      expect(history.canRedo, isTrue);

      // Applying an identical empty list must be a no-op and keep redo intact.
      final same = history.apply(
        page,
        TapeChangeCommand(
          previousTapes: page.tapes,
          nextTapes: const <StudyTape>[],
        ),
      );
      expect(identical(same, page), isTrue);
      expect(history.canUndo, isFalse);
      expect(history.canRedo, isTrue);

      page = history.redo(page);
      expect(page.tapes.single, equals(t1));
    });

    test(
        'Tape drag isolates live preview, snaps readable strip, Study Mode toggles reveal, Eraser deletes, undo/redo works',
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

      editor.selectTapeTool();
      editor.setActiveTapeColorValue(StudyTape.defaultColors[2]);
      editor.setActiveTapePattern(TapePattern.striped);

      var fullNotifyCount = 0;
      var activeTicks = 0;
      editor.addListener(() => fullNotifyCount++);
      editor.activeStrokeListenable.addListener(() => activeTicks++);

      // Drag a flat horizontal strip across text.
      editor.startStroke(
        const Offset(40, 100),
        const PointerDownEvent(position: Offset(40, 100)),
      );
      editor.updateStroke(
        const Offset(200, 104),
        const PointerMoveEvent(position: Offset(200, 104)),
      );
      expect(fullNotifyCount, 0);
      expect(activeTicks, 2);
      expect(editor.activePreviewTape, isNotNull);
      expect(editor.activePreviewTape!.width, 160.0);
      expect(editor.activePreviewTape!.height, kStudyTapeMinHeight);

      editor.endStroke();
      expect(fullNotifyCount, 1);
      expect(editor.activePreviewTape, isNull);
      expect(editor.currentPage!.tapes, hasLength(1));

      final tape = editor.currentPage!.tapes.single;
      expect(tape.pattern, TapePattern.striped);
      expect(tape.colorValue, StudyTape.defaultColors[2]);
      expect(tape.revealed, isFalse);

      // Short accidental tap does not create another tape.
      editor.startStroke(
        const Offset(10, 10),
        const PointerDownEvent(position: Offset(10, 10)),
      );
      editor.updateStroke(
        const Offset(12, 12),
        const PointerMoveEvent(position: Offset(12, 12)),
      );
      editor.endStroke();
      expect(editor.currentPage!.tapes, hasLength(1));

      // Study Mode tap toggles revealed cleanly.
      editor.setStudyMode(true);
      editor.startStroke(
        tape.rect.center,
        PointerDownEvent(position: tape.rect.center),
      );
      editor.endStroke();
      expect(editor.currentPage!.tapes.single.revealed, isTrue);

      // Undo hides it again; redo reveals it again.
      editor.undo();
      expect(editor.currentPage!.tapes.single.revealed, isFalse);
      editor.redo();
      expect(editor.currentPage!.tapes.single.revealed, isTrue);

      // Add a second tape and test Hide All / Reveal All / Clear.
      editor.addTape(
        StudyTape(
          id: 't2',
          x: 40,
          y: 200,
          width: 100,
          height: 24,
          colorValue: StudyTape.defaultColors.first,
        ),
      );
      expect(editor.hideAllTapes(), isTrue);
      expect(
        editor.currentPage!.tapes.every((StudyTape t) => !t.revealed),
        isTrue,
      );
      expect(editor.hideAllTapes(), isFalse);

      expect(editor.revealAllTapes(), isTrue);
      expect(
        editor.currentPage!.tapes.every((StudyTape t) => t.revealed),
        isTrue,
      );
      expect(editor.revealAllTapes(), isFalse);

      // Eraser tap removes the top tape cleanly as an undoable command.
      editor.setStudyMode(false);
      editor.setActiveTool(StrokeToolType.eraser);
      editor.startStroke(
        const Offset(90, 212),
        const PointerDownEvent(position: Offset(90, 212)),
      );
      editor.endStroke();
      expect(editor.currentPage!.tapes, hasLength(1));

      editor.undo();
      expect(editor.currentPage!.tapes, hasLength(2));

      expect(editor.clearAllTapes(), isTrue);
      expect(editor.currentPage!.tapes, isEmpty);
      editor.undo();
      expect(editor.currentPage!.tapes, hasLength(2));
    });

    test('Bookmark toggling, label editing, and drawer mutual exclusivity',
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

      editor.addPage();
      expect(editor.pages, hasLength(2));
      expect(editor.currentPageIndex, 1);

      editor.toggleCurrentPageBookmark();
      expect(editor.pages[1].bookmarked, isTrue);
      expect(editor.bookmarkedPages, hasLength(1));

      editor.setPageBookmarkLabel(1, '  Chapter 3 Summary  ');
      expect(editor.pages[1].bookmarkLabel, 'Chapter 3 Summary');

      editor.setPageBookmarkLabel(1, '   ');
      expect(editor.pages[1].bookmarkLabel, isNull);

      editor.toggleOutlineDrawer();
      expect(editor.isOutlineDrawerOpen, isTrue);
      expect(editor.isLayersDrawerOpen, isFalse);

      editor.toggleLayersDrawer();
      expect(editor.isLayersDrawerOpen, isTrue);
      expect(editor.isOutlineDrawerOpen, isFalse);
    });
  });

  group('StudyTimerController state transitions', () {
    test('Pomodoro 25/5 focus/break auto-switch, pause, reset, and Stopwatch',
        () {
      final timer = StudyTimerController();
      expect(timer.mode, StudyTimerMode.pomodoro);
      expect(timer.phase, PomodoroPhase.focus);
      expect(timer.displayTime, '25:00');
      expect(timer.isRunning, isFalse);

      timer.start();
      expect(timer.isRunning, isTrue);
      timer.tick(const Duration(seconds: 65));
      expect(timer.displayTime, '23:55');

      // Complete focus phase -> auto-switches to 5:00 Break.
      timer.tick(const Duration(minutes: 24));
      expect(timer.phase, PomodoroPhase.breakTime);
      expect(timer.completedFocusSessions, 1);
      expect(timer.displayTime, '04:55');

      timer.pause();
      expect(timer.isRunning, isFalse);
      timer.tick(const Duration(seconds: 30));
      expect(timer.displayTime, '04:55');

      timer.reset();
      expect(timer.displayTime, '05:00');

      timer.switchPhase();
      expect(timer.phase, PomodoroPhase.focus);
      expect(timer.displayTime, '25:00');

      // Switch to Stopwatch mode and count up past 1 hour.
      timer.toggleMode();
      expect(timer.mode, StudyTimerMode.stopwatch);
      expect(timer.displayTime, '00:00');
      timer.start();
      timer.tick(const Duration(hours: 1, minutes: 2, seconds: 3));
      expect(timer.displayTime, '01:02:03');

      timer.dispose();
    });
  });

  group('Study tools widgets: Tape popover, Timer pill, Outline drawer', () {
    testWidgets(
        'Tape popover, StudyTimerPill resize clamp, and OutlineDrawer work cleanly at 320x800 Slide Over with >= 44px targets',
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

      // 1. Open Study Timer pill, verify controls & >=44px targets, resize to 320x800.
      await tester.tap(find.byTooltip('Study Timer'));
      await tester.pumpAndSettle();
      expect(find.byType(StudyTimerPill), findsOneWidget);
      expect(find.text('25:00'), findsOneWidget);

      for (final tooltip in const <String>[
        'Start timer',
        'Reset timer',
        'Switch to Stopwatch',
        'Close Study Timer',
      ]) {
        final sz = tester.getSize(find.byTooltip(tooltip));
        expect(sz.width, greaterThanOrEqualTo(44.0));
        expect(sz.height, greaterThanOrEqualTo(44.0));
      }

      // Switch to narrow 320x800 Slide Over and verify timer pill clamps inside viewport.
      tester.view.physicalSize = const Size(320, 800);
      await tester.pumpAndSettle();
      final pillRect = tester.getRect(find.byType(StudyTimerPill));
      expect(pillRect.left, greaterThanOrEqualTo(0.0));
      expect(pillRect.right, lessThanOrEqualTo(320.0));
      expect(tester.takeException(), isNull);

      await tester.tap(find.byTooltip('Close Study Timer'));
      await tester.pumpAndSettle();
      expect(find.byType(StudyTimerPill), findsNothing);

      // 2. Open Tape popover at 320x800 (tap once to select Tape, tap again for popover).
      await tester.ensureVisible(find.byTooltip('Tape'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Tape'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Tape'));
      await tester.pumpAndSettle();
      expect(find.text('Study Tape'), findsOneWidget);
      expect(find.text('Study Mode'), findsOneWidget);
      expect(find.text('Reveal All'), findsOneWidget);
      expect(find.text('Hide All'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Verify >= 44px hit targets inside the Tape popover.
      for (final label in const <String>['Solid', 'Striped', 'Dotted']) {
        final chip = find.ancestor(
          of: find.text(label),
          matching: find.byType(InkWell),
        );
        expect(tester.getSize(chip.first).height, greaterThanOrEqualTo(44.0));
      }
      expect(
        tester.getSize(find.widgetWithText(OutlinedButton, 'Reveal All')).height,
        greaterThanOrEqualTo(44.0),
      );
      expect(
        tester.getSize(find.widgetWithText(OutlinedButton, 'Hide All')).height,
        greaterThanOrEqualTo(44.0),
      );

      // Dismiss popover by tapping outside the popover card.
      await tester.tapAt(const Offset(315, 795));
      await tester.pumpAndSettle();
      expect(find.text('Study Tape'), findsNothing);

      // 3. Expand collapsed PageControlsBar, bookmark page, and open OutlineDrawer at 320x800.
      await tester.tap(
        find.byKey(const ValueKey<String>('page-controls-collapsed-pill')),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('Bookmark page'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Bookmark page'));
      await tester.pumpAndSettle();
      expect(nf.notebooks.single.pages.single.bookmarked, isTrue);
      expect(find.byTooltip('Remove bookmark'), findsOneWidget);

      await tester.ensureVisible(find.byTooltip('Page outline'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Page outline'));
      await tester.pumpAndSettle();
      expect(find.byType(OutlineDrawer), findsOneWidget);
      expect(find.text('Bookmarked (1)'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Close OutlineDrawer cleanly.
      final closeSz = tester.getSize(find.byTooltip('Close Outline'));
      expect(closeSz.width, greaterThanOrEqualTo(44.0));
      expect(closeSz.height, greaterThanOrEqualTo(44.0));
      await tester.tap(find.byTooltip('Close Outline'));
      await tester.pumpAndSettle();
      expect(find.byType(OutlineDrawer), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
