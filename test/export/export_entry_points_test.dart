import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noteflow/core/theme/app_theme.dart';
import 'package:noteflow/core/theme/app_theme_tokens.dart';
import 'package:noteflow/features/editor/editor_controller.dart';
import 'package:noteflow/features/editor/editor_screen.dart';
import 'package:noteflow/features/editor/export/pdf_export_service.dart';
import 'package:noteflow/features/editor/page_grid_overlay.dart';
import 'package:noteflow/features/export/export_format_sheet.dart';
import 'package:noteflow/features/export/html_export_service.dart';
import 'package:noteflow/features/library/library_screen.dart';
import 'package:noteflow/features/library/notebook_card.dart';
import 'package:noteflow/models/models.dart';
import 'package:noteflow/state/noteflow_controller.dart';
import 'package:noteflow/storage/in_memory_audio_storage.dart';
import 'package:noteflow/storage/in_memory_pdf_storage.dart';
import 'package:noteflow/storage/in_memory_storage_backend.dart';
import 'package:noteflow/storage/notebook_repository.dart';

Future<({NoteflowController controller, Notebook notebook})> _seedController({
  required InMemoryAudioStorage audioStorage,
}) async {
  final repo = LocalNotebookRepository(backend: InMemoryStorageBackend());
  final controller = NoteflowController(
    repository: repo,
    pdfStorage: InMemoryPdfStorage(),
    audioStorage: audioStorage,
  );
  await controller.initialize();

  final base = controller.createNotebook(title: 'Bio 201 Cell Signalling');
  final p1 = base.pages.first.copyWith(
    textBoxes: <PageTextBox>[
      PageTextBox(
        id: 'tb-p1',
        text: 'Page One Summary',
        x: 40,
        y: 60,
      ),
    ],
  );
  final p2 = NotePage(
    id: 'page-2',
    index: 1,
    layers: <NoteLayer>[
      NoteLayer(
        id: 'page-2-layer-1',
        name: 'Ink',
        strokes: <Stroke>[
          Stroke(
            id: 'stroke-p2',
            toolType: StrokeToolType.pen,
            colorValue: 0xFF1C1C1E,
            baseWidth: 3.0,
            points: const <StrokePoint>[
              StrokePoint(x: 30, y: 40, pressure: 0.5, timestampMs: 1),
              StrokePoint(x: 110, y: 90, pressure: 0.5, timestampMs: 12),
            ],
          ),
        ],
      ),
    ],
    textBoxes: <PageTextBox>[
      PageTextBox(
        id: 'tb-p2',
        text: 'Second Page Only <script>safe</script>',
        x: 48,
        y: 80,
      ),
    ],
  );

  final clip1 = AudioNote(
    id: 'audio-p1',
    title: 'Intro Lecture',
    createdAt: DateTime.utc(2026, 12, 28, 1, 0),
    durationMs: 15000,
    mimeType: 'audio/mp4',
    pageId: p1.id,
  );
  final clip2 = AudioNote(
    id: 'audio-p2',
    title: 'Kinase Pathway Recap',
    createdAt: DateTime.utc(2026, 12, 28, 1, 10),
    durationMs: 24000,
    mimeType: 'audio/wav',
    pageId: p2.id,
  );

  await audioStorage.saveAudioBytes(
    clip1.id,
    Uint8List.fromList(<int>[1, 2, 3, 4]),
    mimeType: 'audio/mp4',
  );
  await audioStorage.saveAudioBytes(
    clip2.id,
    Uint8List.fromList(<int>[5, 6, 7, 8, 9]),
    mimeType: 'audio/wav',
  );

  final updated = base.copyWith(
    pages: <NotePage>[p1, p2],
    audioNotes: <AudioNote>[clip1, clip2],
  );
  controller.updateNotebook(updated);
  return (controller: controller, notebook: updated);
}

List<({String fileName, Uint8List bytes})> _installHtmlCaptureHandler() {
  final captured = <({String fileName, Uint8List bytes})>[];
  debugHtmlSaveHandler = (Uint8List bytes, String fileName) async {
    captured.add((fileName: fileName, bytes: bytes));
    return '/mock/Exports/$fileName';
  };
  addTearDown(() {
    debugHtmlSaveHandler = null;
  });
  return captured;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
      'LibraryScreen NotebookCard export menu opens PDF/HTML format picker sheet',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1194, 834);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final captured = _installHtmlCaptureHandler();
    final audioStorage = InMemoryAudioStorage();
    final seeded = await _seedController(audioStorage: audioStorage);
    addTearDown(seeded.controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.buildTheme(AppThemeMode.lightPaper),
        home: LibraryScreen(
          controller: seeded.controller,
          onOpenNotebook: (BuildContext _, String _) {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    final targetCard = find.ancestor(
      of: find.text('Bio 201 Cell Signalling'),
      matching: find.byType(NotebookCard),
    );
    expect(targetCard, findsOneWidget);

    await tester.tap(
      find.descendant(
        of: targetCard,
        matching: find.byTooltip('Notebook options'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Export (PDF / HTML)'), findsOneWidget);
    await tester.tap(find.text('Export (PDF / HTML)'));
    await tester.pumpAndSettle();

    expect(find.byType(ExportFormatSheet), findsOneWidget);
    expect(
      find.text(
        'Includes 2 voice recordings \u2014 plays offline in any browser',
      ),
      findsOneWidget,
    );
    expect(find.byKey(ExportFormatSheet.pdfOptionKey), findsOneWidget);
    expect(find.byKey(ExportFormatSheet.htmlOptionKey), findsOneWidget);

    await tester.tap(find.byKey(ExportFormatSheet.htmlOptionKey));
    await tester.pumpAndSettle();

    expect(captured, hasLength(1));
    expect(captured.single.fileName, 'Bio 201 Cell Signalling.html');
    final html = utf8.decode(captured.single.bytes);
    expect(
      html.contains('data:audio/mp4;base64,${base64Encode(<int>[1, 2, 3, 4])}'),
      isTrue,
    );
    expect(
      html.contains(
        'data:audio/wav;base64,${base64Encode(<int>[5, 6, 7, 8, 9])}',
      ),
      isTrue,
    );
    expect(html.contains('http://'), isFalse);
    expect(html.contains('https://'), isFalse);
    expect(
      find.text(
        'Exported Bio 201 Cell Signalling.html (/mock/Exports/Bio 201 Cell Signalling.html)',
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'EditorScreen More options export entry exports Interactive HTML with offline audio',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1194, 834);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final captured = _installHtmlCaptureHandler();
    final audioStorage = InMemoryAudioStorage();
    final seeded = await _seedController(audioStorage: audioStorage);
    addTearDown(seeded.controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.buildTheme(AppThemeMode.lightPaper),
        home: EditorScreen(
          controller: seeded.controller,
          notebookId: seeded.notebook.id,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('More options'));
    await tester.pumpAndSettle();

    expect(find.text('Export (PDF / HTML)'), findsOneWidget);
    await tester.tap(find.text('Export (PDF / HTML)'));
    await tester.pumpAndSettle();

    expect(find.byType(ExportFormatSheet), findsOneWidget);
    await tester.tap(find.byKey(ExportFormatSheet.htmlOptionKey));
    await tester.pumpAndSettle();

    expect(captured, hasLength(1));
    expect(captured.single.fileName, 'Bio 201 Cell Signalling.html');
    expect(
      find.text(
        'Exported Bio 201 Cell Signalling.html (/mock/Exports/Bio 201 Cell Signalling.html)',
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'PageGridOverlay Share opens format picker scoped to selected pages and respects Cancel vs HTML export',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1024, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final captured = _installHtmlCaptureHandler();
    final audioStorage = InMemoryAudioStorage();
    final seeded = await _seedController(audioStorage: audioStorage);
    addTearDown(seeded.controller.dispose);

    final editorController = EditorController(
      noteflowController: seeded.controller,
      notebookId: seeded.notebook.id,
    );
    addTearDown(editorController.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.buildTheme(AppThemeMode.lightPaper),
        home: Scaffold(
          body: PageGridOverlay(
            noteflowController: seeded.controller,
            editorController: editorController,
            onClose: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Enter Select mode and pick only Page 2.
    await tester.tap(find.text('Select'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2'));
    await tester.pumpAndSettle();

    // Trigger Share -> sheet must reflect 1 selected page and 1 voice recording.
    await tester.tap(find.text('Share'));
    await tester.pumpAndSettle();

    expect(find.byType(ExportFormatSheet), findsOneWidget);
    expect(find.text('1 selected page'), findsOneWidget);
    expect(
      find.text(
        'Includes 1 voice recording \u2014 plays offline in any browser',
      ),
      findsOneWidget,
    );

    // Dismissing must cancel cleanly without triggering export.
    await tester.tap(find.byKey(ExportFormatSheet.closeButtonKey));
    await tester.pumpAndSettle();
    expect(find.byType(ExportFormatSheet), findsNothing);
    expect(captured, isEmpty);

    // Re-open Share and export selected page 2 as Interactive HTML.
    await tester.tap(find.text('Share'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ExportFormatSheet.htmlOptionKey));
    await tester.pumpAndSettle();

    expect(captured, hasLength(1));
    expect(captured.single.fileName, 'Bio 201 Cell Signalling (1p).html');
    final html = utf8.decode(captured.single.bytes);
    expect(
      html.contains('Second Page Only &lt;script&gt;safe&lt;/script&gt;'),
      isTrue,
    );
    expect(html.contains('Page One Summary'), isFalse);
    expect(html.contains('Kinase Pathway Recap'), isTrue);
    expect(html.contains('Intro Lecture'), isFalse);
    expect(
      html.contains(
        'data:audio/wav;base64,${base64Encode(<int>[5, 6, 7, 8, 9])}',
      ),
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'EditorScreen export format picker also exports PDF when Export as PDF is chosen',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1194, 834);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final capturedPdf = <({String fileName, Uint8List bytes})>[];
    debugPdfSaveHandler = (Uint8List bytes, String fileName) async {
      capturedPdf.add((fileName: fileName, bytes: bytes));
      return '/mock/Exports/$fileName';
    };
    addTearDown(() {
      debugPdfSaveHandler = null;
    });

    final audioStorage = InMemoryAudioStorage();
    final seeded = await _seedController(audioStorage: audioStorage);
    addTearDown(seeded.controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.buildTheme(AppThemeMode.lightPaper),
        home: EditorScreen(
          controller: seeded.controller,
          notebookId: seeded.notebook.id,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('More options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Export (PDF / HTML)'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(ExportFormatSheet.pdfOptionKey));
    await tester.pumpAndSettle();

    expect(capturedPdf, hasLength(1));
    expect(capturedPdf.single.fileName, 'Bio 201 Cell Signalling.pdf');
    expect(ascii.decode(capturedPdf.single.bytes.sublist(0, 5)), '%PDF-');
    expect(tester.takeException(), isNull);
  });
}
