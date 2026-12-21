import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noteflow/app.dart';
import 'package:noteflow/core/theme/app_theme.dart';
import 'package:noteflow/core/theme/app_theme_tokens.dart';
import 'package:noteflow/core/theme/motion_tokens.dart';
import 'package:noteflow/features/editor/audio/mock_audio_services.dart';
import 'package:noteflow/features/editor/editor_screen.dart';
import 'package:noteflow/features/editor/page_controls_bar.dart';
import 'package:noteflow/features/editor/page_grid_overlay.dart';
import 'package:noteflow/models/models.dart';
import 'package:noteflow/state/noteflow_controller.dart';
import 'package:noteflow/storage/in_memory_audio_storage.dart';
import 'package:noteflow/storage/in_memory_image_storage.dart';
import 'package:noteflow/storage/in_memory_pdf_storage.dart';
import 'package:noteflow/storage/in_memory_storage_backend.dart';
import 'package:noteflow/storage/notebook_repository.dart';

Future<NoteflowController> _createController({
  InMemoryAudioStorage? audioStorage,
}) async {
  final nf = NoteflowController(
    repository: LocalNotebookRepository(backend: InMemoryStorageBackend()),
    imageStorage: InMemoryImageStorage(),
    audioStorage: audioStorage ?? InMemoryAudioStorage(),
    pdfStorage: InMemoryPdfStorage(),
  );
  await nf.initialize();
  return nf;
}

void main() {
  group('Phase 6.6: Native 120Hz GSAP-style UI motion tokens & transitions', () {
    testWidgets(
      'MotionTokens, AnchoredPopoverMotion, and TactileTapScale honor disableAnimations and leave zero pending timers on dispose',
      (WidgetTester tester) async {
        expect(MotionTokens.fast, const Duration(milliseconds: 140));
        expect(MotionTokens.medium, const Duration(milliseconds: 220));
        expect(MotionTokens.power3Out, Curves.easeOutCubic);
        expect(MotionTokens.power4Out, Curves.easeOutQuart);
        expect(MotionTokens.backOut, Curves.easeOutBack);

        // Normal animations enabled: renders FadeTransition + ScaleTransition and settles cleanly.
        await tester.pumpWidget(
          const MediaQuery(
            data: MediaQueryData(disableAnimations: false),
            child: MaterialApp(
              home: Scaffold(
                body: Center(
                  child: AnchoredPopoverMotion(
                    alignment: Alignment.centerLeft,
                    child: TactileTapScale(
                      child: SizedBox(width: 80, height: 44, child: Text('Pop')),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.byType(ScaleTransition), findsWidgets);
        await tester.pumpAndSettle();

        // Reduced motion (disableAnimations: true): skips transitions cleanly.
        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: MaterialApp(
              home: Builder(
                builder: (BuildContext ctx) {
                  expect(MotionTokens.isDisabled(ctx), isTrue);
                  expect(
                    MotionTokens.resolveDuration(ctx, MotionTokens.medium),
                    Duration.zero,
                  );
                  return const Scaffold(
                    body: Center(
                      child: AnchoredPopoverMotion(
                        child: TactileTapScale(
                          child: SizedBox(
                            width: 80,
                            height: 44,
                            child: Text('Reduced'),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.text('Reduced'), findsOneWidget);

        // Unmount leaves zero pending timers/controllers.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'Library -> Editor transition, PageGridOverlay, Color switcher, PageControlsBar, Element stamp, and Audio badge work with disableAnimations true & false without leaking timers',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1194, 834);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final audioStorage = InMemoryAudioStorage();
        final nf = await _createController(audioStorage: audioStorage);
        addTearDown(nf.dispose);

        final nb = nf.createNotebook(title: 'Motion Notebook');
        await audioStorage.saveAudioBytes(
          'm-clip-1',
          Uint8List.fromList(<int>[1, 2, 3, 4]),
        );
        nf.updateNotebook(
          nb.copyWith(
            audioNotes: <AudioNote>[
              AudioNote(
                id: 'm-clip-1',
                title: 'Clip',
                createdAt: DateTime.utc(2026),
                durationMs: 4000,
                pageId: nb.pages.first.id,
              ),
            ],
          ),
        );

        // 1. Library -> Editor smooth PageRouteBuilder route works under disableAnimations: true.
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        await tester.pumpWidget(NoteFlowApp(controller: nf));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Motion Notebook'));
        await tester.pumpAndSettle();
        expect(find.byType(EditorScreen), findsOneWidget);
        expect(find.byType(PageControlsBar), findsOneWidget);

        // 2. Color dot double-tap -> Color popover switcher (Grid <-> Wheel) settles cleanly.
        const dotKey = ValueKey<String>('rail-color-dot-0');
        await tester.ensureVisible(find.byKey(dotKey));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(dotKey));
        await tester.pump(const Duration(milliseconds: 60));
        await tester.tap(find.byKey(dotKey));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('color-grid-matrix')), findsOneWidget);

        await tester.tap(find.text('Wheel'));
        await tester.pumpAndSettle();
        expect(find.text('Grid'), findsOneWidget);

        // Dismiss Color popover.
        await tester.tapAt(const Offset(600, 400));
        await tester.pumpAndSettle();

        // 3. PageGridOverlay open & close settles cleanly.
        await tester.tap(find.byTooltip('Page Grid'));
        await tester.pumpAndSettle();
        expect(find.byType(PageGridOverlay), findsOneWidget);
        await tester.tap(find.byTooltip('Close Page Grid'));
        await tester.pumpAndSettle();
        expect(find.byType(PageGridOverlay), findsNothing);

        // 4. Stamp from Elements Tray settles cleanly.
        await tester.ensureVisible(find.byTooltip('Elements & Stickers'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Elements & Stickers'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey<String>('stamp-element-starter-callout-box')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('sticker-duplicate-button')),
          findsOneWidget,
        );

        // 5. Audio badge pulsing stays calm under disableAnimations: true and cleans up on dispose.
        final recorder = InMemoryMockAudioRecorderService();
        final player = InMemoryMockAudioPlayerService(
          defaultDuration: const Duration(seconds: 4),
        );
        addTearDown(recorder.dispose);
        addTearDown(player.dispose);

        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: false);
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

        final badge = find.byKey(
          ValueKey<String>('page-audio-badge-${nb.pages.first.id}'),
        );
        expect(badge, findsOneWidget);
        await tester.tap(badge);
        await tester.pumpAndSettle();

        // Start playback -> pulsing active ring starts; pause stops it cleanly before dispose.
        await tester.tap(
          find.byKey(const ValueKey<String>('page-audio-play-pause')),
        );
        await tester.pump(const Duration(milliseconds: 200));
        await tester.tap(
          find.byKey(const ValueKey<String>('page-audio-play-pause')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey<String>('page-audio-close')),
        );
        await tester.pumpAndSettle();

        // Unmount completely -> zero leaked tickers or timers.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );
  });
}
