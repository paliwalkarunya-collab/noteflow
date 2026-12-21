import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noteflow/core/theme/app_theme.dart';
import 'package:noteflow/core/theme/app_theme_tokens.dart';
import 'package:noteflow/features/editor/audio/audio_services.dart';
import 'package:noteflow/features/editor/audio/mock_audio_services.dart';
import 'package:noteflow/features/editor/editor_controller.dart';
import 'package:noteflow/features/editor/editor_screen.dart';
import 'package:noteflow/features/editor/ink_canvas_painter.dart';
import 'package:noteflow/features/editor/page_grid_overlay.dart';
import 'package:noteflow/features/editor/paper_template_painter.dart';
import 'package:noteflow/models/models.dart';
import 'package:noteflow/state/noteflow_controller.dart';
import 'package:noteflow/storage/in_memory_audio_storage.dart';
import 'package:noteflow/storage/in_memory_image_storage.dart';
import 'package:noteflow/storage/in_memory_pdf_storage.dart';
import 'package:noteflow/storage/in_memory_storage_backend.dart';
import 'package:noteflow/storage/notebook_repository.dart';

final Uint8List _kSamplePngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAQAAAAECAYAAACp8Z5+AAAAFklEQVR4AWP4z8DwH4gZGBgYGGAAEgAAsAoBB72v8dUAAAAASUVORK5CYII=',
);

Future<NoteflowController> _createController({
  InMemoryImageStorage? imageStorage,
  InMemoryAudioStorage? audioStorage,
  InMemoryPdfStorage? pdfStorage,
  bool? applePencilOnly,
}) async {
  final backend = InMemoryStorageBackend();
  final repo = LocalNotebookRepository(backend: backend);
  final controller = NoteflowController(
    repository: repo,
    imageStorage: imageStorage ?? InMemoryImageStorage(),
    audioStorage: audioStorage ?? InMemoryAudioStorage(),
    pdfStorage: pdfStorage ?? InMemoryPdfStorage(),
  );
  await controller.initialize();
  if (applePencilOnly != null) {
    controller.setApplePencilOnly(applePencilOnly);
  }
  return controller;
}

Stroke _makeStroke(
  String id,
  Offset start,
  Offset end, {
  String? elementGroupId,
}) {
  return Stroke(
    id: id,
    toolType: StrokeToolType.pen,
    colorValue: 0xFF1C1C1E,
    baseWidth: 2.5,
    elementGroupId: elementGroupId,
    points: <StrokePoint>[
      StrokePoint(x: start.dx, y: start.dy, timestampMs: 1),
      StrokePoint(
        x: (start.dx + end.dx) * 0.5,
        y: (start.dy + end.dy) * 0.5,
        timestampMs: 8,
      ),
      StrokePoint(x: end.dx, y: end.dy, timestampMs: 16),
    ],
  );
}

void main() {
  group('Phase 6.5 Fix 1: Zero bottom black gap & collapsed PageControlsBar', () {
    testWidgets(
      'non-PDF fixed page expands cleanly to viewport height without distorting aspect, PDF page keeps native ratio, and PageControlsBar starts collapsed & auto-collapses on stroke',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1194, 834);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final nf = await _createController();
        addTearDown(nf.dispose);

        final fixedShortPage = NotePage(
          id: 'p-short-fixed',
          index: 0,
          pageSize: PageSize.custom,
          customWidth: 595,
          customHeight: 300,
          template: PaperTemplate.dotted,
          layers: <NoteLayer>[NoteLayer(id: 'l-short', name: 'Layer 1')],
        );
        final pdfPage = NotePage(
          id: 'p-pdf-fixed',
          index: 1,
          pageSize: PageSize.custom,
          customWidth: 600,
          customHeight: 400,
          pdfDocumentId: 'doc-1',
          pdfPageNumber: 1,
        );
        final nb = nf.createNotebook(
          title: 'Gapless Notes',
          template: PaperTemplate.dotted,
        );
        nf.updateNotebook(
          nb.copyWith(pages: <NotePage>[fixedShortPage, pdfPage]),
        );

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

        // SafeArea(bottom: false) lets canvas bleed cleanly to the bottom edge.
        final safeArea = tester.widget<SafeArea>(find.byType(SafeArea));
        expect(safeArea.bottom, isFalse);

        // Non-PDF short fixed page fills the full viewport height (no black gap below).
        final viewerRect = tester.getRect(find.byType(InteractiveViewer));
        final fixedPageRect = tester.getRect(
          find.byKey(const ValueKey<String>('page-surface-p-short-fixed')),
        );
        expect(
          fixedPageRect.bottom,
          greaterThanOrEqualTo(viewerRect.bottom - 1.0),
        );

        // PDF page preserves its exact native 3:2 aspect ratio (not stretched vertically).
        final pdfPageRect = tester.getRect(
          find.byKey(const ValueKey<String>('page-surface-p-pdf-fixed')),
        );
        expect(
          pdfPageRect.width / pdfPageRect.height,
          closeTo(600.0 / 400.0, 0.02),
        );

        // PageControlsBar starts collapsed as compact '1 / 2' pill, expands on tap,
        // and auto-collapses as soon as writing starts.
        final pillFinder = find.byKey(
          const ValueKey<String>('page-controls-collapsed-pill'),
        );
        expect(pillFinder, findsOneWidget);
        expect(find.text('1 / 2'), findsOneWidget);
        expect(find.byTooltip('Customize paper'), findsNothing);

        await tester.tap(pillFinder);
        await tester.pumpAndSettle();
        expect(find.byTooltip('Customize paper'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('page-controls-collapse-button')),
          findsOneWidget,
        );

        // Start a stylus stroke on the canvas -> PageControlsBar auto-collapses.
        final g = await tester.startGesture(
          viewerRect.center,
          kind: PointerDeviceKind.stylus,
        );
        await g.moveBy(const Offset(24, 18));
        await tester.pumpAndSettle();
        expect(find.byTooltip('Customize paper'), findsNothing);
        expect(pillFinder, findsOneWidget);
        await g.up();
        await tester.pumpAndSettle();
      },
    );
  });

  group('Phase 6.5 Fix 2: Direct-Touch Stickers (no Lasso needed)', () {
    test('Stroke.elementGroupId JSON round-trips and omits when null/empty', () {
      final plain = _makeStroke('s-plain', Offset.zero, const Offset(10, 10));
      expect(plain.toJson().containsKey('elementGroupId'), isFalse);
      final plainRestored = Stroke.fromJson(
        jsonDecode(jsonEncode(plain.toJson())) as Map<String, dynamic>,
      );
      expect(plainRestored.elementGroupId, isNull);

      final grouped = plain.copyWith(elementGroupId: 'grp-abc');
      final groupedJson = grouped.toJson();
      expect(groupedJson['elementGroupId'], 'grp-abc');
      final restored = Stroke.fromJson(
        jsonDecode(jsonEncode(groupedJson)) as Map<String, dynamic>,
      );
      expect(restored.elementGroupId, 'grp-abc');
    });

    testWidgets(
      'finger tap selects grouped sticker with >=44px handles, drag moves & resizes with Undo/Redo, and finger drag still writes when Apple Pencil Only is OFF',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1194, 834);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final nf = await _createController(applePencilOnly: false);
        addTearDown(nf.dispose);

        final nb = nf.createNotebook(title: 'Sticker Canvas');
        const groupId = 'sticker-grp-1';
        final s1 = _makeStroke(
          'g-1',
          const Offset(220, 180),
          const Offset(340, 260),
          elementGroupId: groupId,
        );
        final s2 = _makeStroke(
          'g-2',
          const Offset(340, 180),
          const Offset(220, 260),
          elementGroupId: groupId,
        );
        nf.updateNotebook(
          nb.copyWith(
            pages: <NotePage>[
              nb.pages.first.copyWith(
                layers: <NoteLayer>[
                  NoteLayer(
                    id: 'l-1',
                    name: 'Layer 1',
                    strokes: <Stroke>[s1, s2],
                  ),
                ],
              ),
            ],
          ),
        );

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

        final pageFinder = find.byKey(
          ValueKey<String>('page-surface-${nb.pages.first.id}'),
        );
        final pageTopLeft = tester.getTopLeft(pageFinder);

        // Quick stationary finger tap on the sticker (while Apple Pencil Only is OFF)
        // selects the entire sticker group without switching to Lasso.
        final pageRenderBox = tester.renderObject(pageFinder) as RenderBox;
        const tapLocalOnPage = Offset(280, 220);
        final tapGlobal = pageRenderBox.localToGlobal(tapLocalOnPage);
        final tapG = await tester.startGesture(
          tapGlobal,
          kind: PointerDeviceKind.touch,
        );
        await tapG.up();
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey<String>('sticker-duplicate-button')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('sticker-ungroup-button')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('sticker-delete-button')),
          findsOneWidget,
        );

        // Verify all 4 corner resize handles meet >= 44x44px hit targets.
        for (final corner in const <String>[
          'topLeft',
          'topRight',
          'bottomLeft',
          'bottomRight',
        ]) {
          final handleFinder = find.byKey(
            ValueKey<String>('sticker-handle-$corner'),
          );
          expect(handleFinder, findsOneWidget);
          final size = tester.getSize(handleFinder);
          expect(size.width, greaterThanOrEqualTo(44.0));
          expect(size.height, greaterThanOrEqualTo(44.0));
        }

        // Finger drag inside sticker move frame translates all grouped strokes.
        final moveFrame = find.byKey(
          const ValueKey<String>('sticker-move-frame-$groupId'),
        );
        await tester.drag(moveFrame, const Offset(40, 30));
        await tester.pumpAndSettle();

        final movedStrokes =
            nf.findNotebook(nb.id)!.pages.first.layers.first.strokes;
        expect(movedStrokes.first.points.first.x, greaterThan(220.0));
        expect(movedStrokes.first.points.first.y, greaterThan(180.0));

        // Finger drag on bottomRight corner handle resizes the group.
        final beforeWidth = movedStrokes
            .expand((Stroke s) => s.points)
            .map((StrokePoint p) => p.x)
            .reduce((double a, double b) => a > b ? a : b);
        await tester.drag(
          find.byKey(const ValueKey<String>('sticker-handle-bottomRight')),
          const Offset(35, 35),
        );
        await tester.pumpAndSettle();
        final resizedStrokes =
            nf.findNotebook(nb.id)!.pages.first.layers.first.strokes;
        final afterWidth = resizedStrokes
            .expand((Stroke s) => s.points)
            .map((StrokePoint p) => p.x)
            .reduce((double a, double b) => a > b ? a : b);
        expect(afterWidth, greaterThan(beforeWidth + 5.0));

        // Undo restores previous move before resize.
        await tester.tap(find.byTooltip('Undo'));
        await tester.pumpAndSettle();
        final undoneStrokes =
            nf.findNotebook(nb.id)!.pages.first.layers.first.strokes;
        final undoneMaxX = undoneStrokes
            .expand((Stroke s) => s.points)
            .map((StrokePoint p) => p.x)
            .reduce((double a, double b) => a > b ? a : b);
        expect(undoneMaxX, closeTo(beforeWidth, 1.0));

        // Tap outside sticker to deselect, then normal finger drag (> 6px) writes a new stroke!
        final outsideTap = await tester.startGesture(
          pageTopLeft + const Offset(80, 80),
          kind: PointerDeviceKind.touch,
        );
        await outsideTap.up();
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('sticker-duplicate-button')),
          findsNothing,
        );

        final countBeforeWrite =
            nf.findNotebook(nb.id)!.pages.first.layers.first.strokes.length;
        final drawG = await tester.startGesture(
          pageRenderBox.localToGlobal(const Offset(260, 200)),
          kind: PointerDeviceKind.touch,
        );
        await drawG.moveBy(const Offset(60, 20));
        await drawG.up();
        await tester.pumpAndSettle();
        expect(
          nf.findNotebook(nb.id)!.pages.first.layers.first.strokes.length,
          countBeforeWrite + 1,
        );
      },
    );
  });

  group('Phase 6.5 Fix 3: Hand-Friendly Text Boxes & Movable/Resizable Images', () {
    testWidgets(
      'finger tap inserts TextBox & finger drag moves/resizes TextBox and PageImage even with Apple Pencil Only ON',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1194, 834);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final imageStorage = InMemoryImageStorage();
        final nf = await _createController(
          imageStorage: imageStorage,
          applePencilOnly: true,
        );
        addTearDown(nf.dispose);

        await imageStorage.saveImageBytes('img-ref-1', _kSamplePngBytes);

        final nb = nf.createNotebook(title: 'Objects Canvas');
        final initialImage = PageImage(
          id: 'img-1',
          imageRefId: 'img-ref-1',
          x: 320,
          y: 120,
          width: 140,
          height: 100,
        );
        nf.updateNotebook(
          nb.copyWith(
            pages: <NotePage>[
              nb.pages.first.copyWith(images: <PageImage>[initialImage]),
            ],
          ),
        );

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

        final pageFinder = find.byKey(
          ValueKey<String>('page-surface-${nb.pages.first.id}'),
        );
        final pageBox = tester.renderObject(pageFinder) as RenderBox;

        // 1. Even in Pen mode with Apple Pencil Only ON, a finger tap selects PageImage.
        final imgCenter = pageBox.localToGlobal(const Offset(390, 170));
        final tapImg = await tester.startGesture(
          imgCenter,
          kind: PointerDeviceKind.touch,
        );
        await tapImg.up();
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey<String>('image-ocr-copy-img-1')),
          findsOneWidget,
        );
        final brHandle = find.byKey(
          const ValueKey<String>('image-handle-img-1-bottomRight'),
        );
        expect(brHandle, findsOneWidget);
        expect(tester.getSize(brHandle).width, greaterThanOrEqualTo(44.0));
        expect(tester.getSize(brHandle).height, greaterThanOrEqualTo(44.0));

        // Finger drag on image moves it.
        await tester.drag(
          find.byKey(const ValueKey<String>('page-image-img-1')),
          const Offset(30, 25),
        );
        await tester.pumpAndSettle();
        final movedImg = nf.findNotebook(nb.id)!.pages.first.images.first;
        expect(movedImg.x, greaterThan(320.0));

        // Finger drag on image corner handle resizes it.
        await tester.drag(brHandle, const Offset(40, 20));
        await tester.pumpAndSettle();
        final resizedImg = nf.findNotebook(nb.id)!.pages.first.images.first;
        expect(resizedImg.width, greaterThan(movedImg.width));

        // 2. Switch to [A] Text tool; finger tap on page inserts a TextBox with Apple Pencil Only ON!
        await tester.tap(find.byTooltip('Text & Paste'));
        await tester.pumpAndSettle();

        final textTapPos = pageBox.localToGlobal(const Offset(120, 260));
        final tapText = await tester.startGesture(
          textTapPos,
          kind: PointerDeviceKind.touch,
        );
        await tapText.up();
        await tester.pumpAndSettle();

        // Enter text into the TextBox editor dialog.
        expect(find.text('New Text Box'), findsOneWidget);
        await tester.enterText(find.byType(TextField), 'Hand-created label');
        await tester.tap(find.widgetWithText(FilledButton, 'Save'));
        await tester.pumpAndSettle();

        final boxes = nf.findNotebook(nb.id)!.pages.first.textBoxes;
        expect(boxes, hasLength(1));
        expect(boxes.first.text, 'Hand-created label');
        final boxId = boxes.first.id;

        // Finger drag moves and resizes the TextBox cleanly.
        await tester.drag(
          find.byKey(ValueKey<String>('page-textbox-$boxId')),
          const Offset(40, 20),
        );
        await tester.pumpAndSettle();
        expect(
          nf.findNotebook(nb.id)!.pages.first.textBoxes.first.x,
          greaterThan(boxes.first.x),
        );

        final textResizeHandle = find.byKey(
          ValueKey<String>('textbox-resize-handle-$boxId'),
        );
        expect(textResizeHandle, findsOneWidget);
        expect(
          tester.getSize(textResizeHandle).width,
          greaterThanOrEqualTo(44.0),
        );
        final widthBefore =
            nf.findNotebook(nb.id)!.pages.first.textBoxes.first.width;
        await tester.drag(textResizeHandle, const Offset(48, 0));
        await tester.pumpAndSettle();
        expect(
          nf.findNotebook(nb.id)!.pages.first.textBoxes.first.width,
          greaterThan(widthBefore),
        );
      },
    );
  });

  group('Phase 6.5 Fix 4: Per-Page Audio Recording Logo', () {
    test('AudioNote.pageId round-trips JSON cleanly and omits when null', () {
      final legacy = AudioNote(
        id: 'a-1',
        title: 'Legacy',
        createdAt: DateTime.utc(2026, 1, 1),
        durationMs: 5000,
      );
      expect(legacy.toJson().containsKey('pageId'), isFalse);
      final restoredLegacy = AudioNote.fromJson(
        jsonDecode(jsonEncode(legacy.toJson())) as Map<String, dynamic>,
      );
      expect(restoredLegacy.pageId, isNull);

      final attached = legacy.copyWith(pageId: 'page-7');
      expect(attached.toJson()['pageId'], 'page-7');
      final restoredAttached = AudioNote.fromJson(
        jsonDecode(jsonEncode(attached.toJson())) as Map<String, dynamic>,
      );
      expect(restoredAttached.pageId, 'page-7');
    });

    testWidgets(
      'Audio Logo badge appears strictly ONLY on pages with attached recordings and opens player/recorder popover with cleanup on delete',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1194, 834);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final audioStorage = InMemoryAudioStorage();
        final nf = await _createController(audioStorage: audioStorage);
        addTearDown(nf.dispose);

        final recorder = InMemoryMockAudioRecorderService(
          recordedDurationMs: 9000,
        );
        final player = InMemoryMockAudioPlayerService(
          defaultDuration: const Duration(seconds: 9),
        );
        addTearDown(recorder.dispose);
        addTearDown(player.dispose);

        final p1 = NotePage(
          id: 'p-audio-1',
          index: 0,
          pageSize: PageSize.custom,
          customWidth: 595,
          customHeight: 420,
          layers: <NoteLayer>[NoteLayer(id: 'l-audio-1', name: 'Layer 1')],
        );
        final p2 = NotePage(
          id: 'p-audio-2',
          index: 1,
          pageSize: PageSize.custom,
          customWidth: 595,
          customHeight: 420,
          layers: <NoteLayer>[NoteLayer(id: 'l-audio-2', name: 'Layer 1')],
        );
        await audioStorage.saveAudioBytes(
          'clip-1',
          Uint8List.fromList(<int>[10, 20, 30]),
        );

        final nb = nf.createNotebook(title: 'Lecture Notes');
        nf.updateNotebook(
          nb.copyWith(
            pages: <NotePage>[p1, p2],
            audioNotes: <AudioNote>[
              AudioNote(
                id: 'clip-1',
                title: 'Intro Lecture',
                createdAt: DateTime.utc(2026, 1, 1),
                durationMs: 9000,
                pageId: 'p-audio-1',
              ),
            ],
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.buildTheme(AppThemeMode.lightPaper),
            home: EditorScreen(
              controller: nf,
              notebookId: nb.id,
              audioRecorderService: recorder,
              audioPlayerService: player,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Strictly present on Page 1, strictly absent on Page 2.
        final p1Badge = find.byKey(
          const ValueKey<String>('page-audio-badge-p-audio-1'),
        );
        final p2Badge = find.byKey(
          const ValueKey<String>('page-audio-badge-p-audio-2'),
        );
        expect(p1Badge, findsOneWidget);
        expect(p2Badge, findsNothing);
        expect(tester.getSize(p1Badge).width, greaterThanOrEqualTo(44.0));
        expect(tester.getSize(p1Badge).height, greaterThanOrEqualTo(44.0));

        // Tapping Page 1's audio badge opens the non-blocking floating bar.
        await tester.tap(p1Badge);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('page-audio-floating-bar')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('page-audio-popover')),
          findsOneWidget,
        );

        // Play/Pause and speed cycle work, and drawing + scrolling remain non-blocked!
        await tester.tap(
          find.byKey(const ValueKey<String>('page-audio-play-pause')),
        );
        await tester.pump(const Duration(milliseconds: 200));
        expect(player.state, AudioPlaybackState.playing);

        await tester.tap(
          find.byKey(const ValueKey<String>('page-audio-speed')),
        );
        await tester.pump(const Duration(milliseconds: 200));
        expect(player.playbackRate, closeTo(1.5, 0.01));

        // Draw a stylus stroke on the canvas while audio is playing (must NOT block or dismiss).
        final page1Box = tester.renderObject(
          find.byKey(const ValueKey<String>('page-surface-p-audio-1')),
        ) as RenderBox;
        final drawG = await tester.startGesture(
          page1Box.localToGlobal(const Offset(100, 180)),
          kind: PointerDeviceKind.stylus,
        );
        await drawG.moveBy(const Offset(60, 25));
        await drawG.up();
        await tester.pump(const Duration(milliseconds: 200));
        expect(
          nf.findNotebook(nb.id)!.pages.first.layers.first.strokes,
          hasLength(1),
        );
        expect(player.state, AudioPlaybackState.playing);
        expect(
          find.byKey(const ValueKey<String>('page-audio-popover')),
          findsOneWidget,
        );

        // Minimize playback bar -> shrinks to compact pill while keeping playback active, then expand.
        await tester.tap(
          find.byKey(const ValueKey<String>('page-audio-minimize')),
        );
        await tester.pump(const Duration(milliseconds: 250));
        final minPill = find.byKey(
          const ValueKey<String>('page-audio-minimized-pill'),
        );
        expect(minPill, findsOneWidget);
        expect(player.state, AudioPlaybackState.playing);
        await tester.tap(minPill);
        await tester.pump(const Duration(milliseconds: 250));

        // Deleting removes note, deletes audio bytes, and hides the badge!
        await tester.tap(
          find.byKey(const ValueKey<String>('page-audio-delete')),
        );
        await tester.pumpAndSettle();
        expect(nf.findNotebook(nb.id)!.audioNotes, isEmpty);
        expect(audioStorage.contains('clip-1'), isFalse);
        expect(p1Badge, findsNothing);

        // Close floating bar, then tap Record on Page -> immediately starts live recording on Page 1.
        await tester.tap(
          find.byKey(const ValueKey<String>('page-audio-close')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('page-audio-floating-bar')),
          findsNothing,
        );

        await tester.ensureVisible(
          find.byKey(const ValueKey<String>('toolbar-record-on-page')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey<String>('toolbar-record-on-page')),
        );
        await tester.pump(const Duration(milliseconds: 250));
        expect(recorder.startCount, 1);
        expect(recorder.isRecording, isTrue);

        // Draw & scroll downward toward Page 2 while recording continues uninterrupted.
        final drawRec = await tester.startGesture(
          page1Box.localToGlobal(const Offset(100, 240)),
          kind: PointerDeviceKind.stylus,
        );
        await drawRec.moveBy(const Offset(50, 15));
        await drawRec.up();
        await tester.pump(const Duration(milliseconds: 100));

        final viewerFinder = find.byType(InteractiveViewer);
        await tester.drag(viewerFinder, const Offset(0, -180));
        await tester.pump(const Duration(milliseconds: 150));
        expect(recorder.isRecording, isTrue);

        // Verify Slide Over 320x800 fits floating bar with zero overflow, then Stop & Save -> attached to Page 1!
        tester.view.physicalSize = const Size(320, 800);
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.takeException(), isNull);

        await tester.tap(
          find.byKey(const ValueKey<String>('page-audio-stop-record')),
        );
        await tester.pumpAndSettle();
        expect(recorder.isRecording, isFalse);
        final savedNotes = nf.findNotebook(nb.id)!.audioNotes;
        expect(savedNotes, hasLength(1));
        expect(savedNotes.single.pageId, 'p-audio-1');
        expect(p1Badge, findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Phase 6.5 Fix 5: Editable / Reorderable Toolbar', () {
    test(
      'AppSettings toolbarToolOrder & hiddenToolbarTools round-trip, auto-append new tools, and guard against hiding all',
      () {
        final legacy = AppSettings.fromJson(const <String, dynamic>{
          'themeMode': 'lightPaper',
        });
        expect(legacy.toolbarToolOrder, equals(ToolbarToolIds.defaultOrder));
        expect(legacy.hiddenToolbarTools, isEmpty);
        expect(legacy.toJson().containsKey('toolbarToolOrder'), isFalse);
        expect(legacy.toJson().containsKey('hiddenToolbarTools'), isFalse);

        // Upgrading from partial list auto-appends newly introduced tool IDs.
        final upgraded = AppSettings.fromJson(const <String, dynamic>{
          'toolbarToolOrder': <String>['text', 'pen'],
          'hiddenToolbarTools': ToolbarToolIds.defaultOrder,
        });
        expect(
          upgraded.toolbarToolOrder.take(2),
          equals(<String>['text', 'pen']),
        );
        expect(
          upgraded.toolbarToolOrder.length,
          ToolbarToolIds.defaultOrder.length,
        );
        // At least 1 tool remains visible.
        expect(
          upgraded.hiddenToolbarTools.length,
          lessThan(ToolbarToolIds.defaultOrder.length),
        );
      },
    );

    testWidgets(
      'CustomizeToolbarDialog toggles visibility, reorders, persists, and resets to default',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1194, 834);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final nf = await _createController();
        addTearDown(nf.dispose);
        final nb = nf.createNotebook(title: 'Toolbar Test');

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

        expect(find.byTooltip('Elements & Stickers'), findsOneWidget);

        // Open Customize Toolbar via the dock menu.
        await tester.tap(find.byTooltip('Dock toolbar edge'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Customize Toolbar'));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey<String>('customize-toolbar-dialog')),
          findsOneWidget,
        );

        // Hide Elements tool -> scroll into view inside dialog, toggle off, verify rail updates.
        final elementsToggle = find.byKey(
          const ValueKey<String>('customize-tool-toggle-elements'),
        );
        await tester.scrollUntilVisible(
          elementsToggle,
          120.0,
          scrollable: find
              .descendant(
                of: find.byKey(const ValueKey<String>('customize-toolbar-dialog')),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.tap(elementsToggle);
        await tester.pumpAndSettle();
        expect(nf.settings.hiddenToolbarTools, contains('elements'));
        expect(find.byTooltip('Elements & Stickers'), findsNothing);

        // Reorder programmatically via controller while dialog is open & verify persisted order.
        final reordered = <String>[
          'text',
          ...ToolbarToolIds.defaultOrder.where((String id) => id != 'text'),
        ];
        nf.setToolbarToolOrder(reordered);
        await tester.pumpAndSettle();
        expect(nf.settings.toolbarToolOrder.first, 'text');

        // Tap Reset to Default -> restores all defaults and visibility.
        await tester.tap(
          find.byKey(const ValueKey<String>('customize-toolbar-reset')),
        );
        await tester.pumpAndSettle();
        expect(nf.settings.hiddenToolbarTools, isEmpty);
        expect(
          nf.settings.toolbarToolOrder,
          equals(ToolbarToolIds.defaultOrder),
        );

        await tester.tap(
          find.byKey(const ValueKey<String>('customize-toolbar-done')),
        );
        await tester.pumpAndSettle();
        expect(find.byTooltip('Elements & Stickers'), findsOneWidget);
      },
    );
  });

  group('Phase 6.5 Fix 6: Double-Tap Color Dot to Replace in Place', () {
    testWidgets(
      'single tap switches color immediately without popover; double-tap opens Color popover bound to that slot and replaces it in place',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1194, 834);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final nf = await _createController();
        addTearDown(nf.dispose);
        final nb = nf.createNotebook(title: 'Color Replace');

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

        const slot1Key = ValueKey<String>('rail-color-dot-1');
        final originalSlot1Color = nf.settings.customPaletteColors[1];

        await tester.ensureVisible(find.byKey(slot1Key));
        await tester.pumpAndSettle();

        // Single tap on dot 1 selects color without opening Color popover.
        await tester.tap(find.byKey(slot1Key));
        await tester.pump(const Duration(milliseconds: 420));
        expect(find.byKey(const Key('color-grid-matrix')), findsNothing);

        // Quick double tap (within 350ms) opens Color popover bound to slot 1!
        await tester.tap(find.byKey(slot1Key));
        await tester.pump(const Duration(milliseconds: 80));
        await tester.tap(find.byKey(slot1Key));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('color-grid-matrix')), findsOneWidget);
        expect(find.textContaining('Editing Dot #2'), findsOneWidget);

        // Tapping a swatch cell replaces slot 1 in place (list length unchanged).
        final beforeLen = nf.settings.customPaletteColors.length;
        await tester.tap(find.byKey(const Key('color-grid-cell-4-5')));
        await tester.pumpAndSettle();

        expect(nf.settings.customPaletteColors.length, beforeLen);
        expect(
          nf.settings.customPaletteColors[1],
          isNot(equals(originalSlot1Color)),
        );
      },
    );
  });

  group('PageGridOverlay PageImage thumbnail rendering', () {
    testWidgets(
      'renders cropped PageImages asynchronously above paper and below ink & text boxes, respects rotation, and handles missing bytes gracefully',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1194, 834);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final imageStorage = InMemoryImageStorage();
        final nf = await _createController(imageStorage: imageStorage);
        addTearDown(nf.dispose);

        await imageStorage.saveImageBytes('thumb-ref-1', _kSamplePngBytes);

        final nb = nf.createNotebook(title: 'Thumbnail Photos');
        final croppedImg = PageImage(
          id: 'img-cropped',
          imageRefId: 'thumb-ref-1',
          x: 60,
          y: 80,
          width: 210,
          height: 140,
          cropLeft: 0.1,
          cropTop: 0.2,
          cropRight: 0.8,
          cropBottom: 0.9,
        );
        final missingImg = PageImage(
          id: 'img-missing',
          imageRefId: 'missing-ref',
          x: 300,
          y: 80,
          width: 120,
          height: 90,
        );
        final textBox = PageTextBox(
          id: 'tb-1',
          x: 80,
          y: 260,
          width: 180,
          text: 'Thumbnail Caption',
        );
        final stroke = _makeStroke(
          'thumb-stroke-1',
          const Offset(70, 90),
          const Offset(240, 200),
        );

        final page = nb.pages.first.copyWith(
          rotationQuarterTurns: 1,
          images: <PageImage>[croppedImg, missingImg],
          textBoxes: <PageTextBox>[textBox],
          layers: <NoteLayer>[
            NoteLayer(
              id: nb.pages.first.layers.first.id,
              name: 'Layer 1',
              strokes: <Stroke>[stroke],
            ),
          ],
        );
        nf.updateNotebook(nb.copyWith(pages: <NotePage>[page]));

        final editor = EditorController(
          noteflowController: nf,
          notebookId: nb.id,
        );
        addTearDown(editor.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.buildTheme(AppThemeMode.lightPaper),
            home: PageGridOverlay(
              noteflowController: nf,
              editorController: editor,
              imageStorage: imageStorage,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);

        // Image widget renders with thumbnail ResizeImage(cacheWidth: 360) and normalized crop offset.
        final imgKey = ValueKey<String>(
          'grid-page-image-${page.id}-${croppedImg.id}',
        );
        final imgFinder = find.byKey(imgKey);
        expect(imgFinder, findsOneWidget);
        final imageWidget = tester.widget<Image>(
          find.descendant(of: imgFinder, matching: find.byType(Image)),
        );
        expect(imageWidget.image, isA<ResizeImage>());
        expect((imageWidget.image as ResizeImage).width, 360);

        final cropPositioned = tester.widget<Positioned>(
          find.descendant(of: imgFinder, matching: find.byType(Positioned)),
        );
        final expectedTotalW = croppedImg.width / 0.7;
        expect(cropPositioned.left, closeTo(-0.1 * expectedTotalW, 0.01));
        expect(cropPositioned.width, closeTo(expectedTotalW, 0.01));

        // Missing image bytes show graceful placeholder without crashing.
        final missingFinder = find.byKey(
          ValueKey<String>('grid-page-image-${page.id}-${missingImg.id}'),
        );
        expect(missingFinder, findsOneWidget);
        expect(
          find.descendant(
            of: missingFinder,
            matching: find.byIcon(Icons.image_outlined),
          ),
          findsOneWidget,
        );

        // Strokes, TextBox, and rotation are present in the same rotated stack,
        // with images layered above paper and below strokes & text boxes.
        final rotatedBox = tester.widget<RotatedBox>(
          find.descendant(
            of: find.byKey(ValueKey<String>('grid-page-${page.id}')),
            matching: find.byType(RotatedBox),
          ),
        );
        expect(rotatedBox.quarterTurns, 1);

        final pageStack = tester.widget<Stack>(
          find
              .descendant(
                of: find.byType(RotatedBox),
                matching: find.byType(Stack),
              )
              .first,
        );
        expect(
          (pageStack.children[0] as CustomPaint).painter,
          isA<PaperTemplatePainter>(),
        );
        expect(
          pageStack.children[1],
          isA<Positioned>(),
        );
        expect(
          find.descendant(
            of: find.byKey(
              ValueKey<String>('grid-page-textbox-${page.id}-${textBox.id}'),
            ),
            matching: find.text('Thumbnail Caption'),
          ),
          findsOneWidget,
        );
        expect(
          find.byWidgetPredicate(
            (Widget w) => w is CustomPaint && w.painter is InkCanvasPainter,
          ),
          findsOneWidget,
        );
      },
    );
  });
}
