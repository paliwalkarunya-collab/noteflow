import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noteflow/app.dart';
import 'package:noteflow/core/theme/app_theme.dart';
import 'package:noteflow/core/theme/app_theme_tokens.dart';
import 'package:noteflow/features/editor/editor_screen.dart';
import 'package:noteflow/features/editor/layers_drawer.dart';
import 'package:noteflow/features/editor/page_controls_bar.dart';
import 'package:noteflow/features/editor/study/outline_drawer.dart';
import 'package:noteflow/features/editor/study/study_timer_pill.dart';
import 'package:noteflow/features/editor/workspace/floating_toolbar_host.dart';
import 'package:noteflow/features/library/bulk_action_bar.dart';
import 'package:noteflow/features/library/library_screen.dart';
import 'package:noteflow/models/models.dart';
import 'package:noteflow/state/noteflow_controller.dart';
import 'package:noteflow/storage/in_memory_storage_backend.dart';
import 'package:noteflow/storage/notebook_repository.dart';

double _contrastRatio(Color a, Color b) {
  final l1 = a.computeLuminance();
  final l2 = b.computeLuminance();
  final bright = math.max(l1, l2);
  final dark = math.min(l1, l2);
  return (bright + 0.05) / (dark + 0.05);
}

void main() {
  group('Theme tokens, hairline consistency & OLED True Black polish', () {
    test('AppTheme tokens preserve True Black chrome vs #1C1C1E elevated surfaces and crisp contrast', () {
      final light = AppThemeTokens.fromMode(AppThemeMode.lightPaper);
      final sepia = AppThemeTokens.fromMode(AppThemeMode.warmSepia);
      final darkSoft = AppThemeTokens.fromMode(AppThemeMode.oledDark);
      final darkTrue = AppThemeTokens.fromMode(
        AppThemeMode.oledDark,
        oledTrueBlack: true,
      );

      for (final tokens in <AppThemeTokens>[light, sepia, darkSoft, darkTrue]) {
        expect(tokens.hairlineWidth, 1.0);
        expect(
          _contrastRatio(tokens.primaryText, tokens.cardSurface),
          greaterThanOrEqualTo(7.0),
          reason: 'primaryText contrast on cardSurface for ${tokens.mode}',
        );
        expect(
          _contrastRatio(tokens.secondaryText, tokens.cardSurface),
          greaterThanOrEqualTo(4.5),
          reason: 'secondaryText contrast on cardSurface for ${tokens.mode}',
        );
      }

      // True Black chrome vs elevated cards/modals.
      expect(darkTrue.canvasBackground, const Color(0xFF000000));
      expect(darkTrue.paperSurface, const Color(0xFF000000));
      expect(darkTrue.sidebarSurface, const Color(0xFF000000));
      expect(darkTrue.cardSurface, const Color(0xFF1C1C1E));
      expect(darkTrue.modalSurface, const Color(0xFF1C1C1E));

      // OLED Dark mutedText must stay legible over #1C1C1E cards and #000000 chrome.
      expect(
        _contrastRatio(darkSoft.mutedText, darkSoft.cardSurface),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(darkTrue.mutedText, darkTrue.cardSurface),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(darkTrue.mutedText, darkTrue.canvasBackground),
        greaterThanOrEqualTo(4.5),
      );

      // Verify zero Material-default purple leakage in built ColorSchemes.
      for (final mode in AppThemeMode.values) {
        final theme = AppTheme.buildTheme(
          mode,
          oledTrueBlack: mode == AppThemeMode.oledDark,
        );
        final primaryHsl = HSLColor.fromColor(theme.colorScheme.primary);
        final secondaryHsl = HSLColor.fromColor(theme.colorScheme.secondary);
        expect(primaryHsl.hue, isNot(inInclusiveRange(255.0, 305.0)));
        expect(secondaryHsl.hue, isNot(inInclusiveRange(255.0, 305.0)));
      }
    });
  });

  group('Phase 4 polish: 3 themes x 5 viewports zero-overflow matrix', () {
    const viewports = <Size>[
      Size(1194, 834), // iPad 11" landscape
      Size(834, 1194), // iPad 11" portrait
      Size(1366, 1024), // iPad 13" landscape
      Size(1024, 1366), // iPad 13" portrait
      Size(320, 800), // narrow Slide Over
    ];

    const themeConfigs = <({String label, AppThemeMode mode, bool trueBlack})>[
      (label: 'lightPaper', mode: AppThemeMode.lightPaper, trueBlack: false),
      (label: 'warmSepia', mode: AppThemeMode.warmSepia, trueBlack: false),
      (label: 'oledTrueBlack', mode: AppThemeMode.oledDark, trueBlack: true),
    ];

    for (final config in themeConfigs) {
      for (final viewport in viewports) {
        testWidgets(
          '${config.label} at ${viewport.width.toInt()}x${viewport.height.toInt()}: zero overflow in Library & Editor overlays',
          (WidgetTester tester) async {
            tester.view.physicalSize = viewport;
            tester.view.devicePixelRatio = 1.0;
            addTearDown(tester.view.resetPhysicalSize);
            addTearDown(tester.view.resetDevicePixelRatio);

            final repo = LocalNotebookRepository(
              backend: InMemoryStorageBackend(),
            );
            final nf = NoteflowController(repository: repo);
            await nf.initialize();
            addTearDown(nf.dispose);

            nf.setThemeMode(config.mode);
            nf.setOledTrueBlack(config.trueBlack);
            nf.setToolbarDockEdge(ToolbarDockEdge.floating);
            final folder = nf.createFolder(name: 'Physics');
            final nb = nf.createNotebook(
              title: 'Quantum Mechanics Lecture Notes',
              folderId: folder.id,
              tags: const <String>['#physics/quantum', '#exam'],
              coverStyle: NotebookCoverStyle.cleanGridAccent,
            );

            await tester.pumpWidget(
              NoteFlowApp(key: UniqueKey(), controller: nf),
            );
            await tester.pumpAndSettle();

            // Library idle state.
            expect(find.byType(LibraryScreen), findsOneWidget);
            expect(
              tester.takeException(),
              isNull,
              reason: 'Library overflow (${config.label} @ $viewport)',
            );

            // Library Selection mode (verifies BulkActionBar + shadow wrapper).
            await tester.tap(find.byTooltip('Select notebooks'));
            await tester.pumpAndSettle();
            expect(find.byType(BulkActionBar), findsOneWidget);
            expect(
              tester.takeException(),
              isNull,
              reason: 'BulkActionBar overflow (${config.label} @ $viewport)',
            );
            await tester.tap(find.text('Done'));
            await tester.pumpAndSettle();

            // Open notebook into Editor with FloatingToolbarHost.
            await tester.tap(find.text(nb.title));
            await tester.pumpAndSettle();
            expect(find.byType(EditorScreen), findsOneWidget);
            expect(find.byType(FloatingToolbarHost), findsOneWidget);
            expect(find.byType(PageControlsBar), findsOneWidget);
            expect(
              tester.takeException(),
              isNull,
              reason: 'Editor floating overflow (${config.label} @ $viewport)',
            );

            // Toggle StudyTimerPill.
            await tester.ensureVisible(find.byTooltip('Study Timer'));
            await tester.tap(find.byTooltip('Study Timer'));
            await tester.pumpAndSettle();
            expect(find.byType(StudyTimerPill), findsOneWidget);
            expect(
              tester.takeException(),
              isNull,
              reason: 'StudyTimerPill overflow (${config.label} @ $viewport)',
            );

            // Open LayersDrawer.
            await tester.ensureVisible(find.byTooltip('Layers'));
            await tester.ensureVisible(find.byTooltip('Layers'));
        await tester.tap(find.byTooltip('Layers'));
            await tester.pumpAndSettle();
            expect(find.byType(LayersDrawer), findsOneWidget);
            expect(
              tester.takeException(),
              isNull,
              reason: 'LayersDrawer overflow (${config.label} @ $viewport)',
            );
            await tester.tap(find.byTooltip('Close Layers'));
            await tester.pumpAndSettle();

            // Open OutlineDrawer.
            await tester.ensureVisible(find.byTooltip('Page outline'));
            await tester.tap(find.byTooltip('Page outline'));
            await tester.pumpAndSettle();
            expect(find.byType(OutlineDrawer), findsOneWidget);
            expect(
              tester.takeException(),
              isNull,
              reason: 'OutlineDrawer overflow (${config.label} @ $viewport)',
            );
            await tester.tap(find.byTooltip('Close Outline'));
            await tester.pumpAndSettle();
          },
        );
      }
    }
  });

  group('Phase 4 polish: Disposal & visual defect regressions', () {
    testWidgets(
      'Rename Layer dialog disposes TextEditingController cleanly after pop animation',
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

        await tester.ensureVisible(find.byTooltip('Layers'));
        await tester.tap(find.byTooltip('Layers'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Rename layer'));
        await tester.pumpAndSettle();

        expect(find.text('Rename Layer'), findsOneWidget);
        await tester.enterText(find.byType(TextField), 'Diagrams');
        await tester.tap(find.text('Save'));

        // Pump intermediate pop-transition frames where the route is still animating out.
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('Diagrams'), findsOneWidget);
      },
    );

    testWidgets(
      'BulkActionBar renders outer BoxShadow outside clipping Material',
      (WidgetTester tester) async {
        final tokens = AppThemeTokens.fromMode(AppThemeMode.lightPaper);
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.buildTheme(AppThemeMode.lightPaper),
            home: Scaffold(
              body: BulkActionBar(
                selectedCount: 2,
                allPinned: false,
                onMoveToFolder: () {},
                onManageTags: () {},
                onTogglePin: () {},
                onDelete: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final barMaterial = find.descendant(
          of: find.byType(BulkActionBar),
          matching: find.byType(Material),
        ).first;
        final shadowAncestor = find.ancestor(
          of: barMaterial,
          matching: find.byWidgetPredicate((Widget widget) {
            if (widget is! DecoratedBox) {
              return false;
            }
            final dec = widget.decoration;
            return dec is BoxDecoration &&
                dec.boxShadow != null &&
                dec.boxShadow!.any((BoxShadow s) => s.color == tokens.shadowColor);
          }),
        );
        expect(shadowAncestor, findsOneWidget);
      },
    );

    testWidgets(
      'StudyTimerPill break phase badge preserves readable contrast in OLED Dark',
      (WidgetTester tester) async {
        final controller = StudyTimerController();
        addTearDown(controller.dispose);
        controller.switchPhase(); // Break phase

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.buildTheme(
              AppThemeMode.oledDark,
              oledTrueBlack: true,
            ),
            home: Scaffold(
              body: Stack(
                children: <Widget>[
                  StudyTimerPill(
                    controller: controller,
                    stageSize: const Size(800, 600),
                    onClose: () {},
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final breakText = tester.widget<Text>(find.text('Break'));
        final fgColor = breakText.style!.color!;
        final tokens = AppThemeTokens.fromMode(
          AppThemeMode.oledDark,
          oledTrueBlack: true,
        );
        expect(
          _contrastRatio(fgColor, tokens.floatingToolbarSurface),
          greaterThanOrEqualTo(4.5),
        );
      },
    );
  });
}
