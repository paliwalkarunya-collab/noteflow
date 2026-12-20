import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noteflow/core/theme/app_theme.dart';
import 'package:noteflow/core/theme/app_theme_tokens.dart';
import 'package:noteflow/features/editor/audio/audio_bar.dart';
import 'package:noteflow/features/editor/audio/audio_services.dart';
import 'package:noteflow/features/editor/audio/mock_audio_services.dart';
import 'package:noteflow/features/editor/editor_controller.dart';
import 'package:noteflow/features/editor/hardware/apple_pencil_service.dart';
import 'package:noteflow/features/editor/hardware/apple_pencil_settings_dialog.dart';
import 'package:noteflow/models/models.dart';
import 'package:noteflow/state/noteflow_controller.dart';
import 'package:noteflow/storage/audio_storage.dart';
import 'package:noteflow/storage/in_memory_audio_storage.dart';
import 'package:noteflow/storage/in_memory_pdf_storage.dart';
import 'package:noteflow/storage/in_memory_storage_backend.dart';
import 'package:noteflow/storage/notebook_repository.dart';

Future<NoteflowController> _createController({
  InMemoryAudioStorage? audioStorage,
}) async {
  final nf = NoteflowController(
    repository: LocalNotebookRepository(backend: InMemoryStorageBackend()),
    pdfStorage: InMemoryPdfStorage(),
    audioStorage: audioStorage ?? InMemoryAudioStorage(),
  );
  await nf.initialize();
  return nf;
}

Widget _wrapWithTheme(Widget child) {
  return MaterialApp(
    theme: AppTheme.buildTheme(AppThemeMode.lightPaper),
    home: Scaffold(body: Center(child: child)),
  );
}

void main() {
  group('Apple Pencil settings & service', () {
    test('AppSettings JSON is backwards-compatible with Phase 1-3B saves', () {
      final legacy = AppSettings.fromJson(<String, dynamic>{
        'themeMode': 'oledDark',
        'oledTrueBlack': true,
        'toolbarDockEdge': 'bottom',
        'applePencilOnly': true,
      });

      expect(legacy.pencilDoubleTapAction, ApplePencilGestureAction.toggleEraser);
      expect(
        legacy.pencilSqueezeAction,
        ApplePencilGestureAction.toggleColorPalette,
      );

      final unknown = AppSettings.fromJson(<String, dynamic>{
        'pencilDoubleTapAction': 'nonExistent',
        'pencilSqueezeAction': '',
      });
      expect(
        unknown.pencilDoubleTapAction,
        ApplePencilGestureAction.toggleEraser,
      );
      expect(
        unknown.pencilSqueezeAction,
        ApplePencilGestureAction.toggleColorPalette,
      );

      final updated = legacy.copyWith(
        pencilDoubleTapAction: ApplePencilGestureAction.switchLastTool,
        pencilSqueezeAction: ApplePencilGestureAction.undo,
      );
      final roundTripped = AppSettings.fromJson(updated.toJson());
      expect(roundTripped, equals(updated));
      expect(roundTripped.hashCode, equals(updated.hashCode));
    });

    test('ApplePencilService guards non-iOS and handles method calls cleanly',
        () async {
      final received = <ApplePencilGesture>[];
      final nonIosService = ApplePencilService(
        isIosOverride: false,
        onGesture: received.add,
      );
      nonIosService.attach();
      expect(nonIosService.isAttached, isFalse);

      // Direct handleMethodCall works deterministically on any platform.
      await nonIosService.handleMethodCall(const MethodCall('doubleTap'));
      await nonIosService.handleMethodCall(const MethodCall('squeeze'));
      await nonIosService.handleMethodCall(const MethodCall('unknown'));
      expect(received, <ApplePencilGesture>[
        ApplePencilGesture.doubleTap,
        ApplePencilGesture.squeeze,
      ]);

      nonIosService.simulateGesture(ApplePencilGesture.doubleTap);
      expect(received.last, ApplePencilGesture.doubleTap);
    });

    test('EditorController tracks lastTool and dispatches Pencil actions',
        () async {
      final nf = await _createController();
      addTearDown(nf.dispose);
      final editor = EditorController(
        noteflowController: nf,
        notebookId: nf.notebooks.first.id,
      );
      addTearDown(editor.dispose);

      // Default toggleEraser swaps pen -> eraser -> pen.
      expect(editor.activeTool, StrokeToolType.pen);
      dispatchApplePencilAction(
        ApplePencilGestureAction.toggleEraser,
        editorController: editor,
      );
      expect(editor.activeTool, StrokeToolType.eraser);
      dispatchApplePencilAction(
        ApplePencilGestureAction.toggleEraser,
        editorController: editor,
      );
      expect(editor.activeTool, StrokeToolType.pen);

      // switchLastTool swaps between highlighter and lasso.
      editor.setActiveTool(StrokeToolType.highlighter);
      editor.selectLassoTool();
      expect(editor.isLassoMode, isTrue);
      dispatchApplePencilAction(
        ApplePencilGestureAction.switchLastTool,
        editorController: editor,
      );
      expect(editor.isLassoMode, isFalse);
      expect(editor.activeTool, StrokeToolType.highlighter);

      // toggleColorPalette triggers callback.
      var paletteToggles = 0;
      dispatchApplePencilAction(
        ApplePencilGestureAction.toggleColorPalette,
        editorController: editor,
        onToggleColorPalette: () => paletteToggles++,
      );
      expect(paletteToggles, 1);

      // undo action undoes a stroke.
      editor.setActiveTool(StrokeToolType.pen);
      editor.startStroke(
        const Offset(10, 10),
        const PointerDownEvent(position: Offset(10, 10), pressure: 0.5),
      );
      editor.updateStroke(
        const Offset(40, 40),
        const PointerMoveEvent(position: Offset(40, 40), pressure: 0.6),
      );
      editor.endStroke();
      expect(editor.activeLayer!.strokes, hasLength(1));
      dispatchApplePencilAction(
        ApplePencilGestureAction.undo,
        editorController: editor,
      );
      expect(editor.activeLayer!.strokes, isEmpty);

      // none action is a no-op.
      dispatchApplePencilAction(
        ApplePencilGestureAction.none,
        editorController: editor,
        onToggleColorPalette: () => paletteToggles++,
      );
      expect(paletteToggles, 1);
    });

    testWidgets(
      'ApplePencilSettingsDialog renders cleanly at 320x800 and persists changes',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(320, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final nf = await _createController();
        addTearDown(nf.dispose);

        await tester.pumpWidget(
          _wrapWithTheme(
            Builder(
              builder: (BuildContext context) => ElevatedButton(
                onPressed: () => showApplePencilSettingsDialog(
                  context,
                  noteflowController: nf,
                ),
                child: const Text('Open Pencil Settings'),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Pencil Settings'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        expect(find.text('Apple Pencil'), findsOneWidget);
        expect(find.byKey(const Key('pencil-double-tap-dropdown')), findsOneWidget);
        expect(find.byKey(const Key('pencil-squeeze-dropdown')), findsOneWidget);

        await tester.tap(find.text('Apple Pencil Only'));
        await tester.pumpAndSettle();
        expect(nf.settings.applePencilOnly, isTrue);

        await tester.tap(find.byKey(const Key('pencil-double-tap-dropdown')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Switch to Last Tool').last);
        await tester.pumpAndSettle();
        expect(
          nf.settings.pencilDoubleTapAction,
          ApplePencilGestureAction.switchLastTool,
        );

        await tester.tap(find.text('Done'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('AudioNote serialization & orphan storage cleanup', () {
    test('AudioBookmark, AudioNote, and Notebook.audioNotes round-trip safely',
        () {
      final createdAt = DateTime.utc(2026, 12, 20, 12, 0);
      final bookmark = const AudioBookmark(
        id: 'bm-1',
        pageId: 'page-2',
        pageIndex: 1,
        timestampMs: 4250,
        label: 'Key theorem',
      );
      final note = AudioNote(
        id: 'audio-1',
        title: 'Lecture 1',
        createdAt: createdAt,
        durationMs: 18500,
        mimeType: 'audio/mp4',
        bookmarks: <AudioBookmark>[bookmark],
      );

      final bmRoundTrip = AudioBookmark.fromJson(bookmark.toJson());
      expect(bmRoundTrip, equals(bookmark));
      expect(bmRoundTrip.hashCode, equals(bookmark.hashCode));

      final noteRoundTrip = AudioNote.fromJson(note.toJson());
      expect(noteRoundTrip, equals(note));
      expect(noteRoundTrip.hashCode, equals(note.hashCode));

      final nbEmpty = Notebook(
        id: 'nb-empty',
        title: 'Legacy',
        coverColorValue: 0xFF2F5D8C,
        createdAt: createdAt,
        updatedAt: createdAt,
        pages: <NotePage>[NotePage(id: 'p1', index: 0)],
      );
      final emptyJson = nbEmpty.toJson();
      expect(emptyJson.containsKey('audioNotes'), isFalse);
      expect(Notebook.fromJson(emptyJson).audioNotes, isEmpty);

      final nbWithAudio = nbEmpty.copyWith(audioNotes: <AudioNote>[note]);
      final withAudioRoundTrip = Notebook.fromJson(nbWithAudio.toJson());
      expect(withAudioRoundTrip.audioNotes, <AudioNote>[note]);
    });

    test('sanitizeAudioNoteId and audioFileExtensionForMimeType map safely', () {
      expect(sanitizeAudioNoteId('a/b:c?d'), 'a_b_c_d');
      expect(sanitizeAudioNoteId(''), 'default');
      expect(audioFileExtensionForMimeType('audio/mp4'), 'm4a');
      expect(audioFileExtensionForMimeType('audio/webm;codecs=opus'), 'webm');
      expect(audioFileExtensionForMimeType('audio/wav'), 'wav');
      expect(audioFileExtensionForMimeType('audio/mpeg'), 'mp3');
      expect(audioFileExtensionForMimeType('audio/ogg'), 'ogg');
      expect(audioFileExtensionForMimeType('audio/aac'), 'aac');
    });

    test('deleteNotebook & bulkDeleteNotebooks clean up orphaned audio bytes',
        () async {
      final audioStorage = InMemoryAudioStorage();
      final nf = await _createController(audioStorage: audioStorage);
      addTearDown(nf.dispose);

      final nb1 = nf.createNotebook(title: 'First');
      final nb2 = nf.createNotebook(title: 'Second');
      final nb3 = nf.createNotebook(title: 'Third');

      final sharedNote = AudioNote(
        id: 'shared-audio',
        title: 'Shared',
        createdAt: DateTime.utc(2026, 12, 20),
        durationMs: 5000,
      );
      final orphan1 = AudioNote(
        id: 'orphan-1',
        title: 'Orphan 1',
        createdAt: DateTime.utc(2026, 12, 20),
        durationMs: 5000,
      );
      final orphan2 = AudioNote(
        id: 'orphan-2',
        title: 'Orphan 2',
        createdAt: DateTime.utc(2026, 12, 20),
        durationMs: 5000,
      );

      await audioStorage.saveAudioBytes(
        sharedNote.id,
        Uint8List.fromList(<int>[1, 2]),
      );
      await audioStorage.saveAudioBytes(
        orphan1.id,
        Uint8List.fromList(<int>[3, 4]),
      );
      await audioStorage.saveAudioBytes(
        orphan2.id,
        Uint8List.fromList(<int>[5, 6]),
      );

      nf.updateNotebook(nb1.copyWith(audioNotes: <AudioNote>[sharedNote, orphan1]));
      nf.updateNotebook(nb2.copyWith(audioNotes: <AudioNote>[sharedNote]));
      nf.updateNotebook(nb3.copyWith(audioNotes: <AudioNote>[orphan2]));

      nf.deleteNotebook(nb1.id);
      await Future<void>.delayed(Duration.zero);
      expect(audioStorage.contains('orphan-1'), isFalse);
      expect(audioStorage.contains('shared-audio'), isTrue);

      nf.bulkDeleteNotebooks(<String>{nb2.id, nb3.id});
      await Future<void>.delayed(Duration.zero);
      expect(audioStorage.contains('shared-audio'), isFalse);
      expect(audioStorage.contains('orphan-2'), isFalse);
    });
  });

  group('AudioBar widget & synced bookmark workflow', () {
    testWidgets(
      'records with automatic page bookmarks, plays, seeks, deletes, and fits 320x800',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(320, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final audioStorage = InMemoryAudioStorage();
        final nf = await _createController(audioStorage: audioStorage);
        addTearDown(nf.dispose);
        final editor = EditorController(
          noteflowController: nf,
          notebookId: nf.notebooks.first.id,
        );
        addTearDown(editor.dispose);
        editor.addPage();
        editor.selectPage(0);

        final recorder = InMemoryMockAudioRecorderService(
          recordedDurationMs: 12000,
        );
        final player = InMemoryMockAudioPlayerService(
          defaultDuration: const Duration(seconds: 12),
        );
        addTearDown(recorder.dispose);
        addTearDown(player.dispose);

        var closeCount = 0;
        await tester.pumpWidget(
          _wrapWithTheme(
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: AudioBar(
                editorController: editor,
                audioStorage: audioStorage,
                recorderService: recorder,
                playerService: player,
                onClose: () => closeCount++,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('No audio notes yet'), findsOneWidget);

        // Start recording -> automatically drops bookmark for Page 1.
        await tester.tap(find.byTooltip('Record audio note'));
        await tester.pumpAndSettle();
        expect(recorder.startCount, 1);
        expect(find.textContaining('Page 1'), findsOneWidget);

        // Switch page while recording -> automatically drops bookmark for Page 2.
        editor.selectPage(1);
        await tester.pumpAndSettle();
        expect(find.textContaining('Page 2'), findsOneWidget);

        // Manual bookmark drop on Page 2.
        await tester.tap(find.byTooltip('Add page bookmark'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Page 2'), findsNWidgets(2));

        // Pause & resume recording.
        await tester.tap(find.byTooltip('Pause recording'));
        await tester.pumpAndSettle();
        expect(recorder.pauseCount, 1);
        await tester.tap(find.byTooltip('Resume recording'));
        await tester.pumpAndSettle();
        expect(recorder.resumeCount, 1);

        // Stop & save recording.
        await tester.tap(find.byTooltip('Stop and save recording'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(recorder.stopCount, 1);
        expect(editor.audioNotes, hasLength(1));
        final saved = editor.audioNotes.single;
        expect(saved.bookmarks, hasLength(3));
        expect(audioStorage.contains(saved.id), isTrue);

        // Speed toggle cycles 1x -> 1.5x -> 2x -> 1x.
        expect(find.text('1x'), findsOneWidget);
        await tester.tap(find.text('1x'));
        await tester.pumpAndSettle();
        expect(find.text('1.5x'), findsOneWidget);
        expect(player.playbackRate, 1.5);

        // Play audio.
        await tester.tap(find.byTooltip('Play audio'));
        await tester.pumpAndSettle();
        expect(player.state, AudioPlaybackState.playing);
        expect(player.loadedBytes, isNotNull);

        // Tap Page 1 bookmark chip -> jumps editor to page 0 and seeks player.
        await tester.tap(find.textContaining('Page 1').first);
        await tester.pumpAndSettle();
        expect(editor.currentPageIndex, 0);
        expect(player.seekHistory, isNotEmpty);

        // Pause audio.
        await tester.tap(find.byTooltip('Pause audio'));
        await tester.pumpAndSettle();
        expect(player.state, AudioPlaybackState.paused);

        // Delete recording with confirmation removes metadata and storage bytes.
        await tester.tap(find.byTooltip('Delete recording'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Delete'));
        await tester.pumpAndSettle();
        expect(editor.audioNotes, isEmpty);
        expect(audioStorage.contains(saved.id), isFalse);

        // Close button works cleanly.
        await tester.tap(find.byTooltip('Close audio bar'));
        await tester.pump();
        expect(closeCount, 1);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('shows friendly inline error when microphone permission denied',
        (WidgetTester tester) async {
      final audioStorage = InMemoryAudioStorage();
      final nf = await _createController(audioStorage: audioStorage);
      addTearDown(nf.dispose);
      final editor = EditorController(
        noteflowController: nf,
        notebookId: nf.notebooks.first.id,
      );
      addTearDown(editor.dispose);

      final deniedRecorder = InMemoryMockAudioRecorderService(
        permissionGranted: false,
      );
      final player = InMemoryMockAudioPlayerService();
      addTearDown(deniedRecorder.dispose);
      addTearDown(player.dispose);

      await tester.pumpWidget(
        _wrapWithTheme(
          AudioBar(
            editorController: editor,
            audioStorage: audioStorage,
            recorderService: deniedRecorder,
            playerService: player,
            onClose: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Record audio note'));
      await tester.pumpAndSettle();

      expect(
        find.text('Microphone permission is required to record audio notes.'),
        findsOneWidget,
      );
      expect(editor.audioNotes, isEmpty);
    });
  });
}
