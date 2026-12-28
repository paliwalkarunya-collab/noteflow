import 'dart:convert';
import 'dart:io' show zlib;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noteflow/core/theme/app_theme_tokens.dart';
import 'package:noteflow/core/theme/paper_color_resolver.dart';
import 'package:noteflow/features/editor/editor_controller.dart';
import 'package:noteflow/features/editor/export/pdf_export_service.dart';
import 'package:noteflow/features/export/html_export_service.dart';
import 'package:noteflow/models/models.dart';
import 'package:noteflow/state/noteflow_controller.dart';
import 'package:noteflow/storage/cloud_reader_sync_service.dart';
import 'package:noteflow/storage/drive_sync_service.dart';
import 'package:noteflow/storage/in_memory_image_storage.dart';
import 'package:noteflow/storage/in_memory_pdf_storage.dart';
import 'package:noteflow/storage/in_memory_storage_backend.dart';
import 'package:noteflow/storage/notebook_repository.dart';

final Uint8List _kSamplePngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAQAAAAECAYAAACp8Z5+AAAAEklEQVR4nGMwSJjwHxkzkC4AAG14IfEb+EY9AAAAAElFTkSuQmCC',
);

/// Extracts all decompressed PDF page content streams from raw PDF bytes so
/// unit tests can assert exact RGB fill/stroke operators without mocks.
List<String> _extractPdfStreams(Uint8List pdfBytes) {
  final result = <String>[];
  final markerStream = ascii.encode('stream');
  final markerEndStream = ascii.encode('endstream');

  var pos = 0;
  while (pos < pdfBytes.length) {
    final idx = _indexOfBytes(pdfBytes, markerStream, pos);
    if (idx == -1) {
      break;
    }
    var dataStart = idx + markerStream.length;
    if (dataStart < pdfBytes.length && pdfBytes[dataStart] == 0x0D) {
      dataStart++;
    }
    if (dataStart < pdfBytes.length && pdfBytes[dataStart] == 0x0A) {
      dataStart++;
    }
    final endIdx = _indexOfBytes(pdfBytes, markerEndStream, dataStart);
    if (endIdx == -1) {
      break;
    }
    var dataEnd = endIdx;
    if (dataEnd > dataStart && pdfBytes[dataEnd - 1] == 0x0A) {
      dataEnd--;
    }
    if (dataEnd > dataStart && pdfBytes[dataEnd - 1] == 0x0D) {
      dataEnd--;
    }
    final slice = pdfBytes.sublist(dataStart, dataEnd);
    try {
      final inflated = zlib.decode(slice);
      result.add(latin1.decode(inflated, allowInvalid: true));
    } catch (_) {
      result.add(latin1.decode(slice, allowInvalid: true));
    }
    pos = endIdx + markerEndStream.length;
  }
  return result;
}

int _indexOfBytes(Uint8List haystack, List<int> needle, int start) {
  outer:
  for (var i = start; i <= haystack.length - needle.length; i++) {
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) {
        continue outer;
      }
    }
    return i;
  }
  return -1;
}

String _expectedPdfRgbTriplet(Color color) {
  // Matches package:pdf PdfNum serialization (5 decimals, trailing zeros stripped).
  String fmt(double v) {
    final fixed = v.toStringAsFixed(5);
    if (!fixed.contains('.')) {
      return fixed;
    }
    return fixed
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '');
  }

  return '${fmt(color.r)} ${fmt(color.g)} ${fmt(color.b)}';
}

String _hexRgb(int argb) {
  final r = ((argb >> 16) & 0xFF).toRadixString(16).padLeft(2, '0');
  final g = ((argb >> 8) & 0xFF).toRadixString(16).padLeft(2, '0');
  final b = (argb & 0xFF).toRadixString(16).padLeft(2, '0');
  return '#$r$g$b';
}

void main() {
  group('Shared paper & template color resolution', () {
    test(
        'explicit paper colors preserve exact ARGB across PDF and HTML regardless of brightness',
        () async {
      const explicitColors = <({String name, int argb, int strokeArgb})>[
        (name: 'Cream', argb: 0xFFFBF7EE, strokeArgb: 0xFF1C1C1E),
        (name: 'Dark Charcoal', argb: 0xFF1C1C1E, strokeArgb: 0xFFF2F2F7),
        (name: 'Black', argb: 0xFF000000, strokeArgb: 0xFF00FFAA),
        (name: 'Blue', argb: 0xFFF0F6FC, strokeArgb: 0xFF1F6C9F),
        (name: 'White', argb: 0xFFFFFFFF, strokeArgb: 0xFF111111),
      ];

      final pages = <NotePage>[
        for (var i = 0; i < explicitColors.length; i++)
          NotePage(
            id: 'p-$i',
            index: i,
            template: PaperTemplate.grid,
            paperColorValue: explicitColors[i].argb,
            layers: <NoteLayer>[
              NoteLayer(
                id: 'l-$i',
                name: 'Ink',
                strokes: <Stroke>[
                  Stroke(
                    id: 's-$i',
                    toolType: StrokeToolType.pen,
                    colorValue: explicitColors[i].strokeArgb,
                    baseWidth: 3.0,
                    points: const <StrokePoint>[
                      StrokePoint(x: 24, y: 24, timestampMs: 0),
                      StrokePoint(x: 120, y: 80, timestampMs: 10),
                    ],
                  ),
                ],
              ),
            ],
          ),
      ];

      final nb = Notebook(
        id: 'nb-explicit-colors',
        title: 'Exact Colors',
        coverColorValue: 0xFF2F5D8C,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
        pages: pages,
      );

      // Export in BOTH light and dark brightness: explicit ARGB colors never shift.
      for (final brightness in <Brightness>[Brightness.light, Brightness.dark]) {
        final pdfBytes = await buildNotebookPdfBytes(
          nb,
          brightness: brightness,
        );
        final streams = _extractPdfStreams(pdfBytes).join('\n');
        final html = await buildNotebookHtmlString(
          nb,
          brightness: brightness,
        );

        for (final spec in explicitColors) {
          final color = Color(spec.argb);
          final pdfBgTriplet = _expectedPdfRgbTriplet(color);
          expect(
            streams,
            contains('$pdfBgTriplet rg 0 0 595 842 re f'),
            reason:
                '${spec.name} page must paint exact PDF background rect under $brightness',
          );
          final strokeColor = Color(spec.strokeArgb);
          expect(
            streams,
            contains('${_expectedPdfRgbTriplet(strokeColor)} RG'),
            reason:
                'Stroke on ${spec.name} must preserve exact color without override',
          );

          final expectedHex = _hexRgb(spec.argb);
          expect(
            html,
            contains('<rect x="0" y="0" width="595" height="842" fill="$expectedHex"/>'),
            reason:
                '${spec.name} page must paint exact SVG background in HTML under $brightness',
          );
          expect(
            html,
            contains('background-color:$expectedHex;'),
          );
          expect(
            html,
            contains('fill="${_hexRgb(spec.strokeArgb)}"'),
          );

          // Template line contrast matches shared resolver.
          final expectedLineHex = _hexRgb(
            resolveTemplateLineColor(color).toARGB32(),
          );
          expect(html, contains('stroke="$expectedLineHex"'));
        }
      }
    });

    test(
        'legacy paperColorValue == 0 resolves from active editor theme/brightness identically in PDF & HTML',
        () async {
      final legacyPage = NotePage(
        id: 'p-legacy',
        index: 0,
        template: PaperTemplate.lined,
        paperColorValue: kThemePaperColorSentinel,
      );
      final nb = Notebook(
        id: 'nb-legacy',
        title: 'Legacy Theme Fallback',
        coverColorValue: 0xFF2F5D8C,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
        pages: <NotePage>[legacyPage],
      );

      // Dark brightness -> 0xFF1C1C1E
      final darkPdfStreams = _extractPdfStreams(
        await buildNotebookPdfBytes(nb, brightness: Brightness.dark),
      ).join('\n');
      final darkHtml = await buildNotebookHtmlString(
        nb,
        brightness: Brightness.dark,
      );
      expect(
        darkPdfStreams,
        contains(
          '${_expectedPdfRgbTriplet(AppThemeTokens.oledDarkSoft.paperSurface)} rg 0 0 595 842 re f',
        ),
      );
      expect(darkHtml, contains('fill="#1c1c1e"'));
      expect(darkHtml, contains('stroke="#2f2f35"'));

      // OLED True Black -> 0xFF000000
      final trueBlackPdfStreams = _extractPdfStreams(
        await buildNotebookPdfBytes(
          nb,
          themeTokens: AppThemeTokens.oledDarkTrueBlack,
        ),
      ).join('\n');
      final trueBlackHtml = await buildNotebookHtmlString(
        nb,
        themeTokens: AppThemeTokens.oledDarkTrueBlack,
      );
      expect(trueBlackPdfStreams, contains('0 0 0 rg 0 0 595 842 re f'));
      expect(trueBlackHtml, contains('fill="#000000"'));

      // Light brightness -> 0xFFFFFFFF
      final lightPdfStreams = _extractPdfStreams(
        await buildNotebookPdfBytes(nb, brightness: Brightness.light),
      ).join('\n');
      final lightHtml = await buildNotebookHtmlString(
        nb,
        brightness: Brightness.light,
      );
      expect(lightPdfStreams, contains('1 1 1 rg 0 0 595 842 re f'));
      expect(lightHtml, contains('fill="#ffffff"'));
      expect(lightHtml, contains('stroke="#d1d5db"'));

      // Warm Sepia -> 0xFFFBF7EE
      final sepiaHtml = await buildNotebookHtmlString(
        nb,
        themeTokens: AppThemeTokens.warmSepia,
      );
      expect(sepiaHtml, contains('fill="#fbf7ee"'));
      expect(sepiaHtml, contains('stroke="#d9cebc"'));
    });

    test(
        'new notebooks and newly added pages persist non-zero ARGB paperColorValue while legacy loaded files remain untouched',
        () async {
      final legacyWorkspaceJson = jsonEncode(<String, dynamic>{
        'schemaVersion': 1,
        'notebooks': <Map<String, dynamic>>[
          Notebook(
            id: 'legacy-disk-nb',
            title: 'Legacy On Disk',
            coverColorValue: 0xFF2F5D8C,
            createdAt: DateTime(2026),
            updatedAt: DateTime(2026),
            pages: <NotePage>[
              NotePage(
                id: 'legacy-p0',
                index: 0,
                paperColorValue: kThemePaperColorSentinel,
              ),
            ],
          ).toJson(),
        ],
        'folders': const <dynamic>[],
        'settings': AppSettings(themeMode: AppThemeMode.oledDark).toJson(),
      });

      final backend = InMemoryStorageBackend(<String, String>{
        LocalNotebookRepository.storageKey: legacyWorkspaceJson,
      });
      final controller = NoteflowController(
        repository: LocalNotebookRepository(backend: backend),
      );
      await controller.initialize();
      addTearDown(controller.dispose);

      // Existing legacy notebook loaded from storage was NOT mutated.
      final loadedLegacy = controller.findNotebook('legacy-disk-nb')!;
      expect(loadedLegacy.pages.single.paperColorValue, kThemePaperColorSentinel);

      // Creating a notebook while OLED Soft Dark is active persists 0xFF1C1C1E.
      final darkNb = controller.createNotebook(title: 'Dark Created');
      expect(darkNb.pages.single.paperColorValue, 0xFF1C1C1E);

      // Adding a blank page to a legacy sentinel=0 notebook persists the active
      // theme ARGB color rather than 0, without mutating legacy page 0.
      final legacyEditor = EditorController(
        noteflowController: controller,
        notebookId: loadedLegacy.id,
      );
      addTearDown(legacyEditor.dispose);
      legacyEditor.addPage();
      expect(legacyEditor.pages[0].paperColorValue, 0);
      expect(legacyEditor.pages[1].paperColorValue, 0xFF1C1C1E);

      // Switch to Light Paper -> darkNb keeps its persisted original 0xFF1C1C1E!
      controller.setThemeMode(AppThemeMode.lightPaper);
      final darkHtmlAfterSwitch = await buildNotebookHtmlString(
        controller.findNotebook(darkNb.id)!,
        themeTokens: controller.activeThemeTokens,
        brightness: controller.activeBrightness,
      );
      expect(darkHtmlAfterSwitch, contains('fill="#1c1c1e"'));

      // New notebook in Light Paper persists 0xFFFFFFFF.
      final lightNb = controller.createNotebook(title: 'Light Created');
      expect(lightNb.pages.single.paperColorValue, 0xFFFFFFFF);
    });

    test(
        'imported PDF pages (pdfDocumentId != null) preserve PDF backdrop without painting an opaque fill over it',
        () async {
      final pdfPage = NotePage(
        id: 'pdf-p1',
        index: 0,
        pageSize: PageSize.custom,
        customWidth: 595,
        customHeight: 842,
        template: PaperTemplate.blank,
        paperColorValue: kThemePaperColorSentinel,
        pdfDocumentId: 'imported-doc-1',
        pdfPageNumber: 1,
        layers: <NoteLayer>[
          NoteLayer(
            id: 'pdf-ink',
            name: 'Ink',
            strokes: <Stroke>[
              Stroke(
                id: 's-pdf',
                toolType: StrokeToolType.pen,
                colorValue: 0xFF2F5D8C,
                baseWidth: 2.5,
                points: const <StrokePoint>[
                  StrokePoint(x: 40, y: 50, timestampMs: 0),
                  StrokePoint(x: 160, y: 90, timestampMs: 12),
                ],
              ),
            ],
          ),
        ],
      );
      final nb = Notebook(
        id: 'nb-imported-pdf',
        title: 'PDF Slides',
        coverColorValue: 0xFF2F5D8C,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
        pages: <NotePage>[pdfPage],
      );

      var pdfRenderCount = 0;
      Future<Uint8List?> mockRenderer(
        String docId,
        int pageNum,
        int w,
        int h,
      ) async {
        pdfRenderCount++;
        return _kSamplePngBytes;
      }

      // Even under dark theme, PDF page must preserve original PDF backdrop without
      // an opaque dark background rect.
      final pdfBytes = await buildNotebookPdfBytes(
        nb,
        pdfStorage: InMemoryPdfStorage(),
        pdfPagePngRenderer: mockRenderer,
        brightness: Brightness.dark,
        themeTokens: AppThemeTokens.oledDarkTrueBlack,
      );
      expect(pdfRenderCount, 1);
      final pdfStreams = _extractPdfStreams(pdfBytes).join('\n');
      expect(pdfStreams, contains(' Do'));
      expect(pdfStreams, isNot(contains('0 0 0 rg 0 0 595 842 re f')));
      expect(
        pdfStreams,
        isNot(contains('re f 0 0 595 842')),
      );

      final html = await buildNotebookHtmlString(
        nb,
        pdfStorage: InMemoryPdfStorage(),
        pdfPagePngRenderer: mockRenderer,
        brightness: Brightness.dark,
        themeTokens: AppThemeTokens.oledDarkTrueBlack,
      );
      expect(
        html,
        contains(
          '<img class="pdf-backdrop" src="data:image/png;base64,${base64Encode(_kSamplePngBytes)}"',
        ),
      );
      expect(html, isNot(contains('fill="#000000"')));
      expect(html, isNot(contains('fill="#1c1c1e"')));
      expect(html, contains('data-smart-pdf="off"'));
    });

    test(
        'CloudReaderSyncService uses active themeTokensProvider for legacy paperColorValue == 0 pages',
        () async {
      final uploadedHtmls = <String>[];
      final mockClient = MockClient((http.Request req) async {
        if (req.url.path.endsWith('/auth/v1/token')) {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'access_token': 'jwt-token-theme',
              'refresh_token': 'refresh-theme',
              'expires_in': 3600,
              'user': <String, dynamic>{
                'id': 'user-theme',
                'email': 'theme@example.com',
              },
            }),
            200,
          );
        }
        if (req.method == 'POST' &&
            req.url.path.contains('/notebooks/') &&
            req.url.path.endsWith('.html')) {
          uploadedHtmls.add(utf8.decode(req.bodyBytes));
        }
        return http.Response('', 200);
      });

      var activeTokens = AppThemeTokens.oledDarkSoft;
      final cloud = CloudReaderSyncService(
        client: mockClient,
        stateBackend: InMemoryStorageBackend(),
        themeTokensProvider: () => activeTokens,
      );
      addTearDown(cloud.dispose);
      await cloud.initialize();
      expect(await cloud.signIn('theme@example.com', 'secret123'), isTrue);

      final nb = Notebook(
        id: 'nb-cloud-theme',
        title: 'Legacy Cloud Note',
        coverColorValue: 0xFF2F5D8C,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
        pages: <NotePage>[
          NotePage(
            id: 'cp-0',
            index: 0,
            paperColorValue: kThemePaperColorSentinel,
          ),
        ],
      );

      expect(await cloud.publishNotebook(nb), isTrue);
      expect(uploadedHtmls.single, contains('fill="#1c1c1e"'));

      activeTokens = AppThemeTokens.lightPaper;
      expect(await cloud.publishNotebook(nb), isTrue);
      expect(uploadedHtmls.last, contains('fill="#ffffff"'));
    });
  });

  group('Google Drive Sync optional .noteflow.json backup', () {
    test('AppSettings.driveIncludeJsonBackup defaults false and round-trips',
        () {
      final legacy = AppSettings.fromJson(const <String, dynamic>{
        'themeMode': 'lightPaper',
        'driveSyncEnabled': true,
      });
      expect(legacy.driveIncludeJsonBackup, isFalse);

      final updated = legacy.copyWith(driveIncludeJsonBackup: true);
      final encoded = jsonEncode(updated.toJson());
      final restored = AppSettings.fromJson(
        jsonDecode(encoded) as Map<String, dynamic>,
      );
      expect(restored.driveIncludeJsonBackup, isTrue);
      expect(restored, equals(updated));
    });

    test(
        'DriveSyncService skips .noteflow.json when toggle is OFF and uploads both when ON with active theme paper color',
        () async {
      final requests = <({String body, Uint8List bytes})>[];
      final mockClient = MockClient((http.Request req) async {
        requests.add((
          body: latin1.decode(req.bodyBytes),
          bytes: Uint8List.fromList(req.bodyBytes),
        ));
        return http.Response('{"ok":true}', 200);
      });

      final syncService = DriveSyncService(
        client: mockClient,
        imageStorage: InMemoryImageStorage(),
      );
      addTearDown(syncService.dispose);

      final nb = Notebook(
        id: 'nb-drive-toggle',
        title: 'Calculus Notes',
        coverColorValue: 0xFF2F5D8C,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
        pages: <NotePage>[
          NotePage(
            id: 'dp-0',
            index: 0,
            paperColorValue: kThemePaperColorSentinel,
          ),
        ],
      );

      // OFF -> OAuth uploads ONLY .pdf and respects active OLED Dark theme paper color!
      final pdfOnlySettings = AppSettings(
        themeMode: AppThemeMode.oledDark,
        oledTrueBlack: true,
        driveSyncEnabled: true,
        driveSyncMode: DriveSyncMode.oauthBearer,
        driveOAuthToken: 'ya29.tok',
        driveIncludeJsonBackup: false,
      );
      expect(
        await syncService.syncNow(
          settings: pdfOnlySettings,
          notebooks: <Notebook>[nb],
        ),
        isTrue,
      );
      expect(requests, hasLength(1));
      expect(requests.single.body, contains('Calculus Notes.pdf'));
      expect(requests.single.body, isNot(contains('.noteflow.json')));
      expect(
        _extractPdfStreams(requests.single.bytes).join('\n'),
        contains('0 0 0 rg 0 0 595 842 re f'),
      );

      // ON -> OAuth uploads both .noteflow.json and .pdf.
      requests.clear();
      final jsonAndPdfSettings = pdfOnlySettings.copyWith(
        driveIncludeJsonBackup: true,
      );
      expect(
        await syncService.syncNow(
          settings: jsonAndPdfSettings,
          notebooks: <Notebook>[nb],
        ),
        isTrue,
      );
      expect(requests, hasLength(2));
      expect(requests[0].body, contains('Calculus Notes.noteflow.json'));
      expect(requests[1].body, contains('Calculus Notes.pdf'));
    });
  });
}
