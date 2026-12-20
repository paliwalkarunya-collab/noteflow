import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noteflow/app.dart';
import 'package:noteflow/core/theme/app_theme_tokens.dart';
import 'package:noteflow/features/editor/dockable_toolbar.dart';
import 'package:noteflow/features/editor/editor_screen.dart';
import 'package:noteflow/features/editor/ink_canvas_painter.dart';
import 'package:noteflow/features/editor/page_controls_bar.dart';
import 'package:noteflow/features/editor/pdf/pdf_page_backdrop.dart';
import 'package:noteflow/features/editor/study/outline_drawer.dart';
import 'package:noteflow/features/editor/study/study_timer_pill.dart';
import 'package:noteflow/features/editor/study/tape_painter.dart';
import 'package:noteflow/models/models.dart';
import 'package:noteflow/state/noteflow_controller.dart';
import 'package:noteflow/storage/in_memory_pdf_storage.dart';
import 'package:noteflow/storage/in_memory_storage_backend.dart';
import 'package:noteflow/storage/notebook_repository.dart';

void main() {
  group('Phase 3A merged integration verification', () {
    test(
        'NotePage round-trips combined PDF + Study Tools fields and == / hashCode distinguish every field',
        () {
      const tape = StudyTape(
        id: 't-1',
        x: 32,
        y: 64,
        width: 160,
        height: 28,
        colorValue: 0xFFE8D9B5,
        pattern: TapePattern.dotted,
      );
      final combined = NotePage(
        id: 'p-combined',
        index: 2,
        canvasMode: CanvasMode.fixedPage,
        pageSize: PageSize.custom,
        customWidth: 800,
        customHeight: 600,
        template: PaperTemplate.blank,
        pdfDocumentId: 'doc-999',
        pdfPageNumber: 3,
        layers: <NoteLayer>[NoteLayer(id: 'l-1', name: 'Layer 1')],
        tapes: const <StudyTape>[tape],
        bookmarked: true,
        bookmarkLabel: 'Lecture 3 Proof',
      );

      final restored = NotePage.fromJson(
        jsonDecode(jsonEncode(combined.toJson())) as Map<String, dynamic>,
      );
      expect(restored, equals(combined));
      expect(restored.hashCode, equals(combined.hashCode));
      expect(restored.isPdfPage, isTrue);
      expect(restored.tapes, equals(const <StudyTape>[tape]));
      expect(restored.bookmarked, isTrue);
      expect(restored.bookmarkLabel, 'Lecture 3 Proof');

      // Equality must differentiate both PDF fields and Study Tools fields.
      expect(restored == combined.copyWith(pdfPageNumber: 4), isFalse);
      expect(restored == combined.copyWith(pdfDocumentId: 'other'), isFalse);
      expect(restored == combined.copyWith(customWidth: 900), isFalse);
      expect(restored == combined.copyWith(bookmarked: false), isFalse);
      expect(restored == combined.copyWith(bookmarkLabel: 'Other'), isFalse);
      expect(restored == combined.copyWith(tapes: const <StudyTape>[]), isFalse);
    });

    testWidgets(
        'Merged editor chrome renders without overflow across all 5 viewports and isolates Smart PDF Dark Mode strictly to PdfPageBackdrop',
        (WidgetTester tester) async {
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final pdfStorage = InMemoryPdfStorage();
      final repo = LocalNotebookRepository(backend: InMemoryStorageBackend());
      final nf = NoteflowController(repository: repo, pdfStorage: pdfStorage);
      await nf.initialize();
      addTearDown(nf.dispose);

      nf.setThemeMode(AppThemeMode.oledDark);
      nf.setSmartPdfDarkMode(true);

      final pdfNotebook = nf.createPdfNotebook(
        title: 'Merged PDF Notes',
        pages: <NotePage>[
          NotePage(
            id: 'pdf-1',
            index: 0,
            pageSize: PageSize.custom,
            customWidth: 612,
            customHeight: 792,
            template: PaperTemplate.blank,
            pdfDocumentId: 'missing-doc',
            pdfPageNumber: 1,
            layers: <NoteLayer>[NoteLayer(id: 'l-1', name: 'Layer 1')],
          ),
          NotePage(
            id: 'pdf-2',
            index: 1,
            pageSize: PageSize.a4,
            template: PaperTemplate.dotted,
            layers: <NoteLayer>[NoteLayer(id: 'l-2', name: 'Layer 1')],
          ),
        ],
      );

      final viewports = const <Size>[
        Size(1194, 834),
        Size(834, 1194),
        Size(1366, 1024),
        Size(1024, 1366),
        Size(320, 800),
      ];

      tester.view.physicalSize = viewports.first;
      await tester.pumpWidget(NoteFlowApp(controller: nf));
      await tester.pumpAndSettle();

      await tester.tap(find.text(pdfNotebook.title));
      await tester.pumpAndSettle();
      expect(find.byType(EditorScreen), findsOneWidget);
      expect(find.byType(PdfPageBackdrop), findsOneWidget);

      // InkCanvasPainter & StudyTapesOverlay must NOT sit under a ColorFiltered ancestor.
      final inkPaint = find.byWidgetPredicate(
        (Widget w) => w is CustomPaint && w.painter is InkCanvasPainter,
      );
      expect(inkPaint, findsWidgets);
      for (final elem in inkPaint.evaluate()) {
        expect(
          find.ancestor(
            of: find.byWidget(elem.widget),
            matching: find.byType(ColorFiltered),
          ),
          findsNothing,
        );
      }
      expect(
        find.ancestor(
          of: find.byType(StudyTapesOverlay),
          matching: find.byType(ColorFiltered),
        ),
        findsNothing,
      );

      // Expand collapsed PageControlsBar so page utility controls are visible.
      expect(find.text('1 / 2'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey<String>('page-controls-collapsed-pill')),
      );
      await tester.pumpAndSettle();

      // Smart PDF Dark Mode toggle visible on PDF page under OLED Dark.
      final smartDarkFinder = find.byTooltip('Disable Smart PDF Dark Mode');
      expect(smartDarkFinder, findsOneWidget);
      final insertPdfFinder = find.byTooltip('Insert PDF pages');
      expect(insertPdfFinder, findsOneWidget);

      for (final tooltip in const <String>[
        'Insert PDF pages',
        'Disable Smart PDF Dark Mode',
        'Bookmark page',
        'Page outline',
        'Study Timer',
      ]) {
        final sz = tester.getSize(find.byTooltip(tooltip));
        expect(sz.width, greaterThanOrEqualTo(44.0), reason: tooltip);
        expect(sz.height, greaterThanOrEqualTo(44.0), reason: tooltip);
      }

      // Open Study Timer pill and check zero overlap / overflow across all 5 viewports.
      await tester.tap(find.byTooltip('Study Timer'));
      await tester.pumpAndSettle();

      for (final size in viewports) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'size=$size');

        final toolbarRect = tester.getRect(find.byType(DockableToolbar));
        final pageBarRect = tester.getRect(find.byType(PageControlsBar));
        final timerRect = tester.getRect(find.byType(StudyTimerPill));

        expect(toolbarRect.overlaps(pageBarRect), isFalse, reason: 'size=$size');
        expect(timerRect.left, greaterThanOrEqualTo(0.0), reason: 'size=$size');
        expect(
          timerRect.right,
          lessThanOrEqualTo(size.width),
          reason: 'size=$size',
        );
      }

      await tester.tap(find.byTooltip('Close Study Timer'));
      await tester.pumpAndSettle();

      // Switch to Light Paper -> Smart PDF Dark Mode toggle must hide cleanly.
      nf.setThemeMode(AppThemeMode.lightPaper);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Disable Smart PDF Dark Mode'), findsNothing);
      expect(find.byTooltip('Enable Smart PDF Dark Mode'), findsNothing);

      // Restore OLED Dark and toggle Smart PDF Dark Mode off -> tooltip updates.
      nf.setThemeMode(AppThemeMode.oledDark);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('Disable Smart PDF Dark Mode'));
      await tester.tap(find.byTooltip('Disable Smart PDF Dark Mode'));
      await tester.pumpAndSettle();
      expect(nf.settings.smartPdfDarkMode, isFalse);
      expect(find.byTooltip('Enable Smart PDF Dark Mode'), findsOneWidget);

      // Collapse PageControlsBar back to compact indicator, then open OutlineDrawer.
      tester.view.physicalSize = const Size(1194, 834);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('page-controls-collapse-button')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Page outline'));
      await tester.pumpAndSettle();
      expect(find.byType(OutlineDrawer), findsOneWidget);

      // Jump to page 2, bookmark it, edit label, then filter to Bookmarked.
      await tester.tap(find.byTooltip('Jump to page 2'));
      await tester.pumpAndSettle();
      expect(find.text('2 / 2'), findsOneWidget);

      await tester.tap(find.byTooltip('Bookmark page 2'));
      await tester.pumpAndSettle();
      expect(find.text('Bookmarked (1)'), findsOneWidget);

      await tester.tap(find.byTooltip('Edit page 2 label'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Formula Sheet');
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect(find.text('Formula Sheet'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('Bookmarked (1)'));
      await tester.pumpAndSettle();
      expect(find.text('Formula Sheet'), findsOneWidget);

      // Tapping back via page-jump chip returns to page 1.
      await tester.tap(find.byTooltip('Jump to page 1'));
      await tester.pumpAndSettle();
      expect(find.text('1 / 2'), findsOneWidget);

      // Verify Slide Over 320x800 with OutlineDrawer open stays exception-free.
      tester.view.physicalSize = const Size(320, 800);
      await tester.pumpAndSettle();
      final drawerRect = tester.getRect(find.byType(OutlineDrawer));
      expect(drawerRect.left, greaterThanOrEqualTo(0.0));
      expect(drawerRect.right, lessThanOrEqualTo(320.0));
      expect(tester.takeException(), isNull);
    });
  });
}
