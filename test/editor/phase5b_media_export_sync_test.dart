import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart' show SystemChannels;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noteflow/core/theme/app_theme.dart';
import 'package:noteflow/core/theme/app_theme_tokens.dart';
import 'package:noteflow/features/editor/dockable_toolbar.dart';
import 'package:noteflow/features/editor/editor_controller.dart';
import 'package:noteflow/features/editor/editor_screen.dart';
import 'package:noteflow/features/editor/export/pdf_export_service.dart';
import 'package:noteflow/features/editor/media/image_crop_dialog.dart';
import 'package:noteflow/features/editor/media/image_ocr_service.dart';
import 'package:noteflow/features/library/library_settings_dialog.dart';
import 'package:noteflow/models/models.dart';
import 'package:noteflow/state/noteflow_controller.dart';
import 'package:noteflow/storage/drive_sync_service.dart';
import 'package:noteflow/storage/in_memory_image_storage.dart';
import 'package:noteflow/storage/in_memory_storage_backend.dart';
import 'package:noteflow/storage/notebook_repository.dart';

final Uint8List _kSamplePngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAQAAAAECAYAAACp8Z5+AAAAFklEQVR4AWP4z8DwH4gZGBgYGGAAEgAAsAoBB72v8dUAAAAASUVORK5CYII=',
);

Future<NoteflowController> _createInitializedController({
  InMemoryImageStorage? imageStorage,
  DriveSyncService? driveSyncService,
}) async {
  final repo = LocalNotebookRepository(backend: InMemoryStorageBackend());
  final nf = NoteflowController(
    repository: repo,
    imageStorage: imageStorage ?? InMemoryImageStorage(),
    driveSyncService: driveSyncService,
  );
  await nf.initialize();
  return nf;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('12x10 Color Grid matrix structure & live rail palette sync', () async {
    final matrix = buildColorGridMatrix();
    expect(matrix.length, 10);
    for (final row in matrix) {
      expect(row.length, 12);
    }
    expect(matrix.first.first, 0xFFFFFFFF);
    expect(matrix.first.last, 0xFF000000);

    final nf = await _createInitializedController();
    addTearDown(nf.dispose);
    nf.setCustomPaletteColors(<int>[0xFF111111, 0xFF222222, 0xFF333333]);
    expect(nf.settings.customPaletteColors, <int>[0xFF111111, 0xFF222222, 0xFF333333]);
  });

  test('Open notebook tabs Close / Close Others / Close All persist', () async {
    final nf = await _createInitializedController();
    addTearDown(nf.dispose);

    final nb1 = nf.notebooks.first;
    final nb2 = nf.createNotebook(title: 'Second Tab');
    final nb3 = nf.createNotebook(title: 'Third Tab');

    nf.ensureOpenNotebookTab(nb1.id);
    nf.ensureOpenNotebookTab(nb2.id);
    nf.ensureOpenNotebookTab(nb3.id);
    expect(nf.openNotebookIds, <String>[nb1.id, nb2.id, nb3.id]);

    nf.closeOpenNotebookTab(nb2.id);
    expect(nf.openNotebookIds, <String>[nb1.id, nb3.id]);

    nf.ensureOpenNotebookTab(nb2.id);
    nf.closeOtherOpenNotebookTabs(nb3.id);
    expect(nf.openNotebookIds, <String>[nb3.id]);
    expect(nf.settings.openNotebookIds, <String>[nb3.id]);

    nf.closeAllOpenNotebookTabs();
    expect(nf.openNotebookIds, isEmpty);
    expect(nf.settings.openNotebookIds, isEmpty);
  });

  test('PageImage & PageTextBox JSON round-trip + backwards compat + Undo/Redo',
      () async {
    final legacyPage = NotePage.fromJson(<String, dynamic>{
      'id': 'legacy-page',
      'index': 0,
      'layers': const <dynamic>[],
    });
    expect(legacyPage.images, isEmpty);
    expect(legacyPage.textBoxes, isEmpty);

    final nf = await _createInitializedController();
    addTearDown(nf.dispose);
    final editor = EditorController(
      noteflowController: nf,
      notebookId: nf.notebooks.first.id,
    );
    addTearDown(editor.dispose);

    final addedImg = editor.addPageImage(
      imageRefId: 'ref-1',
      x: 40,
      y: 60,
      width: 180,
      height: 120,
      cropLeft: 0.1,
      cropTop: 0.2,
      cropRight: 0.9,
      cropBottom: 0.8,
    );
    expect(addedImg, isNotNull);
    expect(editor.currentPage!.images.length, 1);

    editor.updatePageImage(addedImg!.copyWith(x: 90, y: 110));
    expect(editor.currentPage!.images.single.x, 90);

    editor.undo();
    expect(editor.currentPage!.images.single.x, 40);
    editor.redo();
    expect(editor.currentPage!.images.single.x, 90);

    final pasted = await editor.pasteClipboardTextAsBox(
      clipboardReader: () async => 'Lecture Notes Section 2',
    );
    expect(pasted, isNotNull);
    expect(pasted!.text, 'Lecture Notes Section 2');
    expect(editor.currentPage!.textBoxes.length, 1);

    final encoded = jsonEncode(editor.currentPage!.toJson());
    final decoded = NotePage.fromJson(
      jsonDecode(encoded) as Map<String, dynamic>,
    );
    expect(decoded.images.single.imageRefId, 'ref-1');
    expect(decoded.images.single.cropLeft, closeTo(0.1, 1e-6));
    expect(decoded.textBoxes.single.text, 'Lecture Notes Section 2');

    editor.undo();
    expect(editor.currentPage!.textBoxes, isEmpty);
    editor.redo();
    expect(editor.currentPage!.textBoxes.length, 1);
  });

  test('computeAspectLockedCropRect preserves ratios and bounds', () {
    final square = computeAspectLockedCropRect(
      current: const Rect.fromLTRB(0.0, 0.0, 1.0, 1.0),
      aspectRatio: 1.0,
      imagePixelSize: const Size(800, 400),
    );
    final pixelW = square.width * 800;
    final pixelH = square.height * 400;
    expect(pixelW / pixelH, closeTo(1.0, 0.01));
    expect(square.left, greaterThanOrEqualTo(0.0));
    expect(square.right, lessThanOrEqualTo(1.0));
    expect(square.top, greaterThanOrEqualTo(0.0));
    expect(square.bottom, lessThanOrEqualTo(1.0));

    final ratio16x9 = computeAspectLockedCropRect(
      current: const Rect.fromLTRB(0.2, 0.2, 0.8, 0.8),
      aspectRatio: 16.0 / 9.0,
      imagePixelSize: const Size(1200, 900),
    );
    expect(
      (ratio16x9.width * 1200) / (ratio16x9.height * 900),
      closeTo(16.0 / 9.0, 0.02),
    );
  });

  testWidgets('Mocked Vision OCR Copy Text & To Text Box inside EditorScreen',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1194, 834);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    String? clipboardText;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          final args = call.arguments as Map<dynamic, dynamic>;
          clipboardText = args['text'] as String?;
          return null;
        }
        if (call.method == 'Clipboard.getData') {
          return <String, dynamic>{'text': clipboardText};
        }
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      );
    });

    final imgStorage = InMemoryImageStorage();
    await imgStorage.saveImageBytes('ocr-img-1', _kSamplePngBytes);

    final nf = await _createInitializedController(imageStorage: imgStorage);
    addTearDown(nf.dispose);

    final nb = nf.notebooks.first;
    final pageWithImg = nb.pages.first.copyWith(
      images: <PageImage>[
        PageImage(
          id: 'img-node-1',
          imageRefId: 'ocr-img-1',
          x: 80,
          y: 120,
          width: 220,
          height: 140,
        ),
      ],
    );
    nf.updateNotebook(nb.copyWith(pages: <NotePage>[pageWithImg]));

    final mockOcr = MockImageOcrService(response: 'Offline OCR Heading');

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.light().copyWith(
          extensions: const <ThemeExtension<dynamic>>[AppThemeTokens.lightPaper],
        ),
        home: EditorScreen(
          controller: nf,
          notebookId: nb.id,
          imageOcrService: mockOcr,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Switch to [A] Text & Media tool, tap image to reveal pill, then test OCR actions.
    await tester.tap(find.byTooltip('Text & Paste'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('page-image-img-node-1')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('image-ocr-copy-img-node-1')),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('image-ocr-copy-img-node-1')),
    );
    await tester.pumpAndSettle();
    expect(clipboardText, 'Offline OCR Heading');
    expect(mockOcr.lastBytes, isNotNull);

    await tester.tap(
      find.byKey(const ValueKey<String>('image-ocr-insert-img-node-1')),
    );
    await tester.pumpAndSettle();
    expect(
      nf.findNotebook(nb.id)!.pages.first.textBoxes.single.text,
      'Offline OCR Heading',
    );
  });

  test('PDF export generates valid multi-page %PDF- document bytes', () async {
    final imgStorage = InMemoryImageStorage();
    await imgStorage.saveImageBytes('pdf-img-ref', _kSamplePngBytes);

    final nb = Notebook(
      id: 'nb-pdf-export',
      title: 'Physics Study Pack',
      coverColorValue: 0xFF2F5D8C,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
      pages: <NotePage>[
        NotePage(
          id: 'p1',
          index: 0,
          template: PaperTemplate.grid,
          paperColorValue: 0xFFFBF7EE,
          layers: <NoteLayer>[
            NoteLayer(
              id: 'l1',
              name: 'Ink',
              strokes: <Stroke>[
                Stroke(
                  id: 's1',
                  toolType: StrokeToolType.pen,
                  colorValue: 0xFF1C1C1E,
                  baseWidth: 2.5,
                  points: const <StrokePoint>[
                    StrokePoint(x: 20, y: 20, timestampMs: 0),
                    StrokePoint(x: 120, y: 80, timestampMs: 10),
                  ],
                ),
              ],
            ),
          ],
          tapes: <StudyTape>[
            const StudyTape(
              id: 't1',
              x: 40,
              y: 160,
              width: 100,
              height: 28,
              colorValue: 0xFFE8D9B5,
            ),
          ],
          images: <PageImage>[
            PageImage(
              id: 'im1',
              imageRefId: 'pdf-img-ref',
              x: 50,
              y: 220,
              width: 160,
              height: 80,
              cropLeft: 0.1,
              cropRight: 0.9,
            ),
          ],
          textBoxes: <PageTextBox>[
            PageTextBox(
              id: 'tb1',
              text: 'F = m * a',
              x: 50,
              y: 340,
              bold: true,
            ),
          ],
        ),
        NotePage(
          id: 'p2',
          index: 1,
          rotationQuarterTurns: 1,
          template: PaperTemplate.lined,
        ),
      ],
    );

    final bytes = await buildNotebookPdfBytes(
      nb,
      imageStorage: imgStorage,
      themeTokens: AppThemeTokens.lightPaper,
    );
    expect(bytes.length, greaterThan(200));
    final header = ascii.decode(bytes.sublist(0, 5), allowInvalid: true);
    expect(header, '%PDF-');
  });

  test('DriveSyncService uploads via Apps Script & OAuth and retries failures',
      () async {
    var shouldFail = true;
    final postedUrls = <String>[];
    final postedBodies = <String>[];
    final postedHeaders = <Map<String, String>>[];

    final mockClient = MockClient((http.Request req) async {
      postedUrls.add(req.url.toString());
      postedHeaders.add(Map<String, String>.from(req.headers));
      if (req.headers['Content-Type']?.contains('application/json') == true) {
        postedBodies.add(req.body);
      }
      if (shouldFail) {
        return http.Response('{"ok":false,"error":"offline"}', 503);
      }
      return http.Response('{"ok":true}', 200);
    });

    final syncService = DriveSyncService(
      client: mockClient,
      imageStorage: InMemoryImageStorage(),
    );
    addTearDown(syncService.dispose);

    final nb = Notebook(
      id: 'sync-nb-1',
      title: 'Chemistry Notes',
      coverColorValue: 0xFF2F5D8C,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
      pages: <NotePage>[NotePage(id: 'sp1', index: 0)],
    );

    // Mode A (default includeJsonBackup = false): Apps Script uploads PDF only.
    final scriptSettings = AppSettings(
      driveSyncEnabled: true,
      driveSyncMode: DriveSyncMode.appsScriptBridge,
      driveAppsScriptUrl: 'https://script.google.com/macros/s/demo/exec',
      driveAppsScriptSecret: 'sec123',
      driveFolderId: 'folder-abc',
    );

    // First attempt fails -> queued for retry.
    syncService.queueNotebookSync(
      nb.id,
      settingsProvider: () => scriptSettings,
      notebookLookup: (String id) => id == nb.id ? nb : null,
      debounce: Duration.zero,
    );
    final ok1 = await syncService.flushQueue(
      settings: scriptSettings,
      notebookLookup: (String id) => id == nb.id ? nb : null,
      retryDelay: null,
    );
    expect(ok1, isFalse);
    expect(syncService.status.state, DriveSyncState.error);
    expect(syncService.pendingNotebookIds, contains(nb.id));

    // Retry succeeds -> queue clears; PDF only (no JSON payload).
    shouldFail = false;
    final ok2 = await syncService.flushQueue(
      settings: scriptSettings,
      notebookLookup: (String id) => id == nb.id ? nb : null,
      retryDelay: null,
    );
    expect(ok2, isTrue);
    expect(syncService.status.state, DriveSyncState.synced);
    expect(syncService.pendingNotebookIds, isEmpty);
    final decoded = jsonDecode(postedBodies.last) as Map<String, dynamic>;
    expect(decoded['secret'], 'sec123');
    expect(decoded['pdfFileName'], 'Chemistry Notes.pdf');
    expect(decoded.containsKey('jsonFileName'), isFalse);
    expect(decoded.containsKey('jsonContent'), isFalse);

    // Mode B with includeJsonBackup = true: OAuth Bearer uploads both JSON & PDF.
    postedUrls.clear();
    postedHeaders.clear();
    final oauthSettings = AppSettings(
      driveSyncEnabled: true,
      driveSyncMode: DriveSyncMode.oauthBearer,
      driveOAuthToken: 'ya29.test-token',
      driveFolderId: 'drive-folder-9',
      driveIncludeJsonBackup: true,
    );
    final ok3 = await syncService.syncNow(
      settings: oauthSettings,
      notebooks: <Notebook>[nb],
    );
    expect(ok3, isTrue);
    expect(postedUrls.length, 2);
    expect(
      postedHeaders.every((h) => h['Authorization'] == 'Bearer ya29.test-token'),
      isTrue,
    );
  });

  testWidgets('LibrarySettingsDialog & Drive badge fit cleanly at 320x800',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final errors = <FlutterErrorDetails>[];
    final prevOnError = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      errors.add(details);
    };
    addTearDown(() => FlutterError.onError = prevOnError);

    final nf = await _createInitializedController();
    addTearDown(nf.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.buildTheme(AppThemeMode.lightPaper),
        home: Builder(
          builder: (BuildContext context) {
            return Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => showLibrarySettingsDialog(
                    context,
                    controller: nf,
                  ),
                  child: const Text('Open Drive Settings'),
                ),
              ),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open Drive Settings'));
    await tester.pumpAndSettle();

    expect(find.text('Google Drive Auto-Sync'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('drive-copy-script-button')),
      findsOneWidget,
    );
    final jsonSwitchFinder = find.byKey(
      const ValueKey<String>('drive-include-json-backup-switch'),
    );
    expect(jsonSwitchFinder, findsOneWidget);
    expect(tester.getSize(jsonSwitchFinder).height, greaterThanOrEqualTo(44.0));
    await tester.tap(jsonSwitchFinder);
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey<String>('drive-sync-enable-switch')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('drive-save-button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();
    expect(nf.settings.driveSyncEnabled, isTrue);
    expect(nf.settings.driveIncludeJsonBackup, isTrue);
    expect(errors, isEmpty);
  });
}
