import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noteflow/core/theme/app_theme.dart';
import 'package:noteflow/core/theme/app_theme_tokens.dart';
import 'package:noteflow/features/export/export_format_sheet.dart';
import 'package:noteflow/models/models.dart';

Notebook _buildNotebook({
  String title = 'Quantum Mechanics Lecture Notes',
  int pageCount = 3,
  List<AudioNote> audioNotes = const <AudioNote>[],
}) {
  final now = DateTime.utc(2026, 12, 28, 1, 0);
  return Notebook(
    id: 'nb-export-test',
    title: title,
    coverColorValue: 0xFF2F5D8C,
    createdAt: now,
    updatedAt: now,
    pages: List<NotePage>.generate(
      pageCount,
      (int index) => NotePage(
        id: 'page-$index',
        index: index,
        layers: <NoteLayer>[
          NoteLayer(id: 'page-$index-layer-0', name: 'Layer 1'),
        ],
      ),
    ),
    audioNotes: audioNotes,
  );
}

AudioNote _buildAudioNote({
  required String id,
  String? pageId,
  List<AudioBookmark> bookmarks = const <AudioBookmark>[],
}) {
  return AudioNote(
    id: id,
    title: 'Recording $id',
    createdAt: DateTime.utc(2026, 12, 28, 1, 5),
    durationMs: 42000,
    pageId: pageId,
    bookmarks: bookmarks,
  );
}

Future<void> _openPickerViaTrigger(
  WidgetTester tester, {
  required Notebook notebook,
  List<int>? pageIndices,
  AppThemeMode themeMode = AppThemeMode.lightPaper,
  bool oledTrueBlack = false,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.buildTheme(
        themeMode,
        oledTrueBlack: oledTrueBlack,
      ),
      home: Scaffold(
        body: Builder(
          builder: (BuildContext context) {
            return Center(
              child: TextButton(
                key: const ValueKey<String>('open-export-picker'),
                onPressed: () {
                  showExportFormatPicker(
                    context,
                    notebook: notebook,
                    pageIndices: pageIndices,
                  );
                },
                child: const Text('Export'),
              ),
            );
          },
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(const ValueKey<String>('open-export-picker')));
  await tester.pumpAndSettle();
  expect(find.byType(ExportFormatSheet), findsOneWidget);
}

void main() {
  group('countExportableAudioNotes', () {
    test('returns all audioNotes when pageIndices is null', () {
      final notebook = _buildNotebook(
        pageCount: 3,
        audioNotes: <AudioNote>[
          _buildAudioNote(id: 'a1', pageId: 'page-0'),
          _buildAudioNote(id: 'a2', pageId: 'page-2'),
          _buildAudioNote(id: 'a3'),
        ],
      );

      expect(countExportableAudioNotes(notebook), 3);
    });

    test('filters by note.pageId, bookmarks, and legacy page 0 rule', () {
      final notebook = _buildNotebook(
        pageCount: 4,
        audioNotes: <AudioNote>[
          _buildAudioNote(id: 'on-page-0', pageId: 'page-0'),
          _buildAudioNote(id: 'on-page-1', pageId: 'page-1'),
          _buildAudioNote(
            id: 'on-page-2-with-bm-on-3',
            pageId: 'page-2',
            bookmarks: const <AudioBookmark>[
              AudioBookmark(
                id: 'bm-1',
                pageId: 'page-3',
                pageIndex: 3,
                timestampMs: 5000,
              ),
            ],
          ),
          _buildAudioNote(id: 'legacy-null-page'),
          _buildAudioNote(
            id: 'legacy-null-with-bm-on-1',
            bookmarks: const <AudioBookmark>[
              AudioBookmark(
                id: 'bm-2',
                pageId: 'page-1',
                pageIndex: 1,
                timestampMs: 9000,
              ),
            ],
          ),
        ],
      );

      // Exporting page 0 includes direct page-0 note and both legacy pageId==null notes.
      expect(countExportableAudioNotes(notebook, pageIndices: <int>[0]), 3);

      // Exporting page 1 only includes page-1 note and the note bookmarked on page 1.
      expect(countExportableAudioNotes(notebook, pageIndices: <int>[1]), 2);

      // Exporting page 3 includes note whose bookmark targets page 3.
      expect(countExportableAudioNotes(notebook, pageIndices: <int>[3]), 1);

      // Duplicate indices do not double-count, and out-of-range indices are ignored.
      expect(
        countExportableAudioNotes(
          notebook,
          pageIndices: <int>[-1, 3, 3, 99],
        ),
        1,
      );

      // Empty or wholly invalid indices yield 0.
      expect(countExportableAudioNotes(notebook, pageIndices: <int>[]), 0);
      expect(
        countExportableAudioNotes(notebook, pageIndices: <int>[-2, 10]),
        0,
      );
    });

    test('returns 0 when notebook has no pages and pageIndices is provided',
        () {
      final emptyNotebook = _buildNotebook(
        pageCount: 0,
        audioNotes: <AudioNote>[
          _buildAudioNote(id: 'legacy'),
        ],
      );

      expect(countExportableAudioNotes(emptyNotebook), 1);
      expect(
        countExportableAudioNotes(emptyNotebook, pageIndices: <int>[0]),
        0,
      );
    });
  });

  group('showExportFormatPicker & ExportFormatSheet behavior', () {
    testWidgets('returns NotebookExportFormat.pdf when PDF option is tapped',
        (WidgetTester tester) async {
      final notebook = _buildNotebook(pageCount: 2);
      NotebookExportFormat? result = NotebookExportFormat.html;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.buildTheme(AppThemeMode.lightPaper),
          home: Scaffold(
            body: Builder(
              builder: (BuildContext context) {
                return TextButton(
                  onPressed: () async {
                    result = await showExportFormatPicker(
                      context,
                      notebook: notebook,
                    );
                  },
                  child: const Text('Open Picker'),
                );
              },
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Picker'));
      await tester.pumpAndSettle();

      expect(find.text('Export as PDF'), findsOneWidget);
      expect(find.text('.pdf'), findsOneWidget);
      expect(
        find.text(
          'Annotated PDF for printing, Google Drive preview, and standard readers.',
        ),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const ValueKey<String>('export-format-pdf-option')),
      );
      await tester.pumpAndSettle();

      expect(result, NotebookExportFormat.pdf);
      expect(find.byType(ExportFormatSheet), findsNothing);
    });

    testWidgets('returns NotebookExportFormat.html when HTML option is tapped',
        (WidgetTester tester) async {
      final notebook = _buildNotebook(pageCount: 3);
      NotebookExportFormat? result;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.buildTheme(AppThemeMode.lightPaper),
          home: Scaffold(
            body: Builder(
              builder: (BuildContext context) {
                return TextButton(
                  onPressed: () async {
                    result = await showExportFormatPicker(
                      context,
                      notebook: notebook,
                    );
                  },
                  child: const Text('Open Picker'),
                );
              },
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Picker'));
      await tester.pumpAndSettle();

      expect(find.text('Export as Interactive HTML'), findsOneWidget);
      expect(find.text('.html'), findsOneWidget);
      expect(
        find.text(
          'Self-contained single file with all pages and playable voice notes offline on any device.',
        ),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const ValueKey<String>('export-format-html-option')),
      );
      await tester.pumpAndSettle();

      expect(result, NotebookExportFormat.html);
      expect(find.byType(ExportFormatSheet), findsNothing);
    });

    testWidgets('returns null when closed via close button or scrim dismiss',
        (WidgetTester tester) async {
      final notebook = _buildNotebook(pageCount: 1);
      NotebookExportFormat? result = NotebookExportFormat.pdf;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.buildTheme(AppThemeMode.lightPaper),
          home: Scaffold(
            body: Builder(
              builder: (BuildContext context) {
                return TextButton(
                  onPressed: () async {
                    result = await showExportFormatPicker(
                      context,
                      notebook: notebook,
                    );
                  },
                  child: const Text('Open Picker'),
                );
              },
            ),
          ),
        ),
      );

      // 1. Dismiss via close button.
      await tester.tap(find.text('Open Picker'));
      await tester.pumpAndSettle();
      expect(find.text('All 1 page'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();
      expect(result, isNull);
      expect(find.byType(ExportFormatSheet), findsNothing);

      // 2. Dismiss via tapping scrim barrier outside the sheet.
      result = NotebookExportFormat.html;
      await tester.tap(find.text('Open Picker'));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(12, 12));
      await tester.pumpAndSettle();
      expect(result, isNull);
      expect(find.byType(ExportFormatSheet), findsNothing);
    });

    testWidgets('option buttons and close button meet >= 44x44px hit targets',
        (WidgetTester tester) async {
      final notebook = _buildNotebook(
        pageCount: 2,
        audioNotes: <AudioNote>[
          _buildAudioNote(id: 'a1', pageId: 'page-0'),
        ],
      );

      await _openPickerViaTrigger(tester, notebook: notebook);

      final pdfBox = tester.renderObject<RenderBox>(
        find.byKey(const ValueKey<String>('export-format-pdf-option')),
      );
      final htmlBox = tester.renderObject<RenderBox>(
        find.byKey(const ValueKey<String>('export-format-html-option')),
      );
      final closeIconButtonBox = tester.renderObject<RenderBox>(
        find.byType(IconButton),
      );
      final closeKeyBox = tester.renderObject<RenderBox>(
        find.byKey(const ValueKey<String>('export-format-close-button')),
      );

      expect(pdfBox.size.width, greaterThanOrEqualTo(44.0));
      expect(pdfBox.size.height, greaterThanOrEqualTo(44.0));
      expect(htmlBox.size.width, greaterThanOrEqualTo(44.0));
      expect(htmlBox.size.height, greaterThanOrEqualTo(44.0));
      expect(closeIconButtonBox.size.width, greaterThanOrEqualTo(44.0));
      expect(closeIconButtonBox.size.height, greaterThanOrEqualTo(44.0));
      expect(closeKeyBox.size.width, greaterThanOrEqualTo(44.0));
      expect(closeKeyBox.size.height, greaterThanOrEqualTo(44.0));
    });

    testWidgets(
        'audio badge shows singular/plural counts and omits when 0 recordings',
        (WidgetTester tester) async {
      // 0 recordings: badge omitted.
      final nbZero = _buildNotebook(pageCount: 2);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.buildTheme(AppThemeMode.lightPaper),
          home: Scaffold(body: ExportFormatSheet(notebook: nbZero)),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('plays offline in any browser'),
        findsNothing,
      );
      expect(find.byIcon(Icons.graphic_eq), findsNothing);
      expect(find.text('All 2 pages'), findsOneWidget);

      // 1 recording: singular text.
      final nbOne = _buildNotebook(
        pageCount: 2,
        audioNotes: <AudioNote>[
          _buildAudioNote(id: 'a1', pageId: 'page-0'),
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.buildTheme(AppThemeMode.lightPaper),
          home: Scaffold(body: ExportFormatSheet(notebook: nbOne)),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Includes 1 voice recording \u2014 plays offline in any browser',
        ),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.graphic_eq), findsOneWidget);

      // 2 recordings: plural text.
      final nbTwo = _buildNotebook(
        pageCount: 3,
        audioNotes: <AudioNote>[
          _buildAudioNote(id: 'a1', pageId: 'page-0'),
          _buildAudioNote(id: 'a2', pageId: 'page-2'),
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.buildTheme(AppThemeMode.lightPaper),
          home: Scaffold(body: ExportFormatSheet(notebook: nbTwo)),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Includes 2 voice recordings \u2014 plays offline in any browser',
        ),
        findsOneWidget,
      );

      // Subset of pages: pageIndices [0] filters 2 recordings down to 1.
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.buildTheme(AppThemeMode.lightPaper),
          home: Scaffold(
            body: ExportFormatSheet(
              notebook: nbTwo,
              pageIndices: const <int>[0],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('1 selected page'), findsOneWidget);
      expect(
        find.text(
          'Includes 1 voice recording \u2014 plays offline in any browser',
        ),
        findsOneWidget,
      );

      // Subset of pages with no audio: pageIndices [1] omits badge.
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.buildTheme(AppThemeMode.lightPaper),
          home: Scaffold(
            body: ExportFormatSheet(
              notebook: nbTwo,
              pageIndices: const <int>[1],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('1 selected page'), findsOneWidget);
      expect(
        find.textContaining('plays offline in any browser'),
        findsNothing,
      );
    });
  });

  group('Slide Over 320x800 and iPad theme matrix', () {
    const themes = <({
      String label,
      AppThemeMode mode,
      bool trueBlack,
      AppThemeTokens expectedTokens,
    })>[
      (
        label: 'lightPaper',
        mode: AppThemeMode.lightPaper,
        trueBlack: false,
        expectedTokens: AppThemeTokens.lightPaper,
      ),
      (
        label: 'warmSepia',
        mode: AppThemeMode.warmSepia,
        trueBlack: false,
        expectedTokens: AppThemeTokens.warmSepia,
      ),
      (
        label: 'oledDarkSoft',
        mode: AppThemeMode.oledDark,
        trueBlack: false,
        expectedTokens: AppThemeTokens.oledDarkSoft,
      ),
    ];

    for (final config in themes) {
      testWidgets(
        '${config.label} at 320x800 Slide Over has zero overflow errors',
        (WidgetTester tester) async {
          tester.view.physicalSize = const Size(320, 800);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          final notebook = _buildNotebook(
            title:
                'Very Long Quantum Field Theory & Electrodynamics Study Notebook',
            pageCount: 5,
            audioNotes: <AudioNote>[
              _buildAudioNote(id: 'a1', pageId: 'page-0'),
              _buildAudioNote(id: 'a2', pageId: 'page-1'),
            ],
          );

          await _openPickerViaTrigger(
            tester,
            notebook: notebook,
            pageIndices: const <int>[0, 1, 2],
            themeMode: config.mode,
            oledTrueBlack: config.trueBlack,
          );

          expect(tester.takeException(), isNull);
          expect(find.text('3 selected pages'), findsOneWidget);
          expect(
            find.text(
              'Includes 2 voice recordings \u2014 plays offline in any browser',
            ),
            findsOneWidget,
          );

          final sheetBox = tester.renderObject<RenderBox>(
            find.byType(ExportFormatSheet),
          );
          expect(sheetBox.size.width, lessThanOrEqualTo(320.0));

          final sheetMaterial = tester.widget<Material>(
            find
                .descendant(
                  of: find.byType(ExportFormatSheet),
                  matching: find.byType(Material),
                )
                .first,
          );
          expect(sheetMaterial.color, config.expectedTokens.modalSurface);
          expect(sheetMaterial.elevation, 0.0);

          final pdfBox = tester.renderObject<RenderBox>(
            find.byKey(const ValueKey<String>('export-format-pdf-option')),
          );
          final htmlBox = tester.renderObject<RenderBox>(
            find.byKey(const ValueKey<String>('export-format-html-option')),
          );
          final closeBox = tester.renderObject<RenderBox>(
            find.byType(IconButton),
          );
          expect(pdfBox.size.width, greaterThanOrEqualTo(44.0));
          expect(pdfBox.size.height, greaterThanOrEqualTo(44.0));
          expect(htmlBox.size.width, greaterThanOrEqualTo(44.0));
          expect(htmlBox.size.height, greaterThanOrEqualTo(44.0));
          expect(closeBox.size.width, greaterThanOrEqualTo(44.0));
          expect(closeBox.size.height, greaterThanOrEqualTo(44.0));
        },
      );
    }

    testWidgets('iPad width 1194x834 constrains sheet to maxWidth 480',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1194, 834);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final notebook = _buildNotebook(pageCount: 4);
      await _openPickerViaTrigger(tester, notebook: notebook);

      expect(tester.takeException(), isNull);
      final sheetBox = tester.renderObject<RenderBox>(
        find.byType(ExportFormatSheet),
      );
      expect(sheetBox.size.width, lessThanOrEqualTo(480.0));
      expect(sheetBox.size.width, greaterThan(320.0));
    });
  });
}
