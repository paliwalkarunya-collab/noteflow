import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:noteflow/core/theme/app_theme_tokens.dart';
import 'package:noteflow/features/export/html_export_service.dart';
import 'package:noteflow/models/models.dart';
import 'package:noteflow/storage/audio_storage.dart';
import 'package:noteflow/storage/in_memory_audio_storage.dart';
import 'package:noteflow/storage/in_memory_image_storage.dart';

final Uint8List _kSamplePngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAQAAAAECAYAAACp8Z5+AAAAFklEQVR4AWP4z8DwH4gZGBgYGGAAEgAAsAoBB72v8dUAAAAASUVORK5CYII=',
);

class _ThrowingAudioStorage implements AudioStorage {
  @override
  Future<void> deleteAudioBytes(String audioNoteId) async {}

  @override
  Future<Uint8List?> loadAudioBytes(String audioNoteId) async {
    throw StateError('Audio bytes must not be read in placeholder mode');
  }

  @override
  Future<void> saveAudioBytes(
    String audioNoteId,
    Uint8List bytes, {
    String mimeType = 'audio/mp4',
  }) async {}
}

void main() {
  test(
      'placeholder mode omits base64 audio, emits data-noteflow-audio-id and null dataUri manifest, while preserving visuals',
      () async {
    final imageStorage = InMemoryImageStorage();
    await imageStorage.saveImageBytes('img-1', _kSamplePngBytes);

    final audioStorage = InMemoryAudioStorage();
    await audioStorage.saveAudioBytes(
      'clip-1',
      Uint8List.fromList(<int>[1, 2, 3, 4, 5]),
      mimeType: 'audio/mp4',
    );
    await audioStorage.saveAudioBytes(
      'clip-2',
      Uint8List.fromList(<int>[9, 8, 7, 6]),
      mimeType: 'audio/wav',
    );

    final notebook = Notebook(
      id: 'nb-cloud-1',
      title: 'Neurobiology <Lecture 1>',
      coverColorValue: 0xFF2F5D8C,
      createdAt: DateTime.utc(2026, 4, 1),
      updatedAt: DateTime.utc(2026, 4, 2),
      pages: <NotePage>[
        NotePage(
          id: 'p1',
          index: 0,
          template: PaperTemplate.lined,
          layers: <NoteLayer>[
            NoteLayer(
              id: 'l1',
              name: 'Ink',
              strokes: <Stroke>[
                Stroke(
                  id: 's1',
                  toolType: StrokeToolType.pen,
                  colorValue: 0xFF1C1C1E,
                  baseWidth: 3.0,
                  points: const <StrokePoint>[
                    StrokePoint(x: 10, y: 20, timestampMs: 0),
                    StrokePoint(x: 80, y: 70, timestampMs: 12),
                  ],
                ),
              ],
            ),
          ],
          tapes: const <StudyTape>[
            StudyTape(
              id: 'tape-1',
              x: 40,
              y: 120,
              width: 100,
              height: 24,
              colorValue: 0xFFE8D9B5,
            ),
          ],
          images: <PageImage>[
            PageImage(
              id: 'im-1',
              imageRefId: 'img-1',
              x: 40,
              y: 180,
              width: 100,
              height: 80,
            ),
          ],
          textBoxes: <PageTextBox>[
            PageTextBox(
              id: 'tb-1',
              text: 'Synapse <escaped>',
              x: 40,
              y: 280,
            ),
          ],
        ),
        NotePage(
          id: 'p2',
          index: 1,
          pdfDocumentId: 'pdf-1',
          pdfPageNumber: 1,
        ),
      ],
      audioNotes: <AudioNote>[
        AudioNote(
          id: 'clip-1',
          title: 'Intro Clip',
          createdAt: DateTime.utc(2026, 4, 2, 10),
          durationMs: 15000,
          mimeType: 'audio/mp4',
          pageId: 'p1',
          bookmarks: const <AudioBookmark>[
            AudioBookmark(
              id: 'bm-1',
              pageId: 'p1',
              pageIndex: 0,
              timestampMs: 4000,
              label: 'Key Point',
            ),
          ],
        ),
        AudioNote(
          id: 'clip-2',
          title: 'PDF Clip',
          createdAt: DateTime.utc(2026, 4, 2, 11),
          durationMs: 22000,
          mimeType: 'audio/wav',
          pageId: 'p2',
        ),
      ],
    );

    final placeholderHtml = await buildNotebookHtmlString(
      notebook,
      imageStorage: imageStorage,
      audioStorage: _ThrowingAudioStorage(),
      themeTokens: AppThemeTokens.lightPaper,
      pdfPagePngRenderer: (_, _, _, _) async => _kSamplePngBytes,
      embedAudioAsPlaceholders: true,
    );

    // Zero base64 audio data URIs; placeholders and DOM contract intact.
    expect(placeholderHtml, isNot(contains('data:audio/')));
    expect(placeholderHtml, contains('data-noteflow-audio-id="clip-1"'));
    expect(placeholderHtml, contains('data-noteflow-audio-id="clip-2"'));
    expect(placeholderHtml, contains('data-page-index="0" data-page-id="p1" data-has-audio="true"'));
    expect(placeholderHtml, contains('data-page-index="1" data-page-id="p2" data-has-audio="true"'));
    expect(placeholderHtml, contains('<section class="page-audio-bar" data-page-id="p1"'));
    expect(placeholderHtml, contains('<span class="audio-count-badge mono">2</span>'));

    // Visual layers (PDF backdrop, image, strokes, study tape, escaped text) preserved.
    expect(placeholderHtml, contains('data:image/png;base64,'));
    expect(placeholderHtml, contains('data-tape-id="tape-1"'));
    expect(placeholderHtml, contains('Synapse &lt;escaped&gt;'));
    expect(placeholderHtml, contains('<path '));

    // Verify #noteflow-audio-manifest JSON has dataUri: null and bookmarks.
    final mStart = placeholderHtml.indexOf('id="noteflow-audio-manifest">');
    final jsonStart = placeholderHtml.indexOf('>', mStart) + 1;
    final jsonEnd = placeholderHtml.indexOf('</script>', jsonStart);
    final manifest =
        jsonDecode(placeholderHtml.substring(jsonStart, jsonEnd))
            as Map<String, dynamic>;
    expect((manifest['p1'] as List<dynamic>).single['dataUri'], isNull);
    expect((manifest['p1'] as List<dynamic>).single['id'], 'clip-1');
    expect(
      ((manifest['p1'] as List<dynamic>).single['bookmarks'] as List<dynamic>)
          .single['label'],
      'Key Point',
    );
    expect((manifest['p2'] as List<dynamic>).single['dataUri'], isNull);
    expect((manifest['p2'] as List<dynamic>).single['mimeType'], 'audio/wav');

    // Cloud manifest extraction helper matches Pass 1 table schema.
    final cloudEntries = buildCloudAudioManifestEntries(
      notebook,
      userId: 'user-uuid-1',
    );
    expect(cloudEntries, hasLength(2));
    expect(cloudEntries[0].toJson(), <String, dynamic>{
      'clipId': 'clip-1',
      'pageIndex': 0,
      'storagePath': 'user-uuid-1/audio/clip-1.m4a',
      'mimeType': 'audio/mp4',
      'durationMs': 15000,
      'title': 'Intro Clip',
    });
    expect(cloudEntries[1].toJson(), <String, dynamic>{
      'clipId': 'clip-2',
      'pageIndex': 1,
      'storagePath': 'user-uuid-1/audio/clip-2.wav',
      'mimeType': 'audio/wav',
      'durationMs': 22000,
      'title': 'PDF Clip',
    });

    // Default offline export mode remains unchanged with embedded Base64 audio.
    const service = HtmlExportService();
    final offlineResult = await service.exportHtml(
      notebook,
      imageStorage: imageStorage,
      audioStorage: audioStorage,
      saveHandler: (_, _) async => '/mock/out.html',
    );
    expect(offlineResult.embeddedAudioCount, 2);
    expect(offlineResult.missingAudioCount, 0);

    final offlineHtml = await service.buildHtmlString(
      notebook,
      imageStorage: imageStorage,
      audioStorage: audioStorage,
    );
    expect(offlineHtml, contains('data:audio/mp4;base64,'));
    expect(offlineHtml, contains('data:audio/wav;base64,'));
  });

  test('cloud placeholder mode caps PDF backdrop resolution cleanly while preserving colors, white ink, and vector SVG',
      () async {
    final offlineRenderDims = <({int w, int h})>[];
    final cloudRenderDims = <({int w, int h})>[];

    final nb = Notebook(
      id: 'nb-cloud-trim',
      title: 'Lecture Slides & Dark Ink',
      coverColorValue: 0xFF1C1C1E,
      createdAt: DateTime.utc(2026, 4, 2),
      updatedAt: DateTime.utc(2026, 4, 2),
      pages: <NotePage>[
        NotePage(
          id: 'dark-page',
          index: 0,
          paperColorValue: 0xFF1C1C1E,
          template: PaperTemplate.grid,
          layers: <NoteLayer>[
            NoteLayer(
              id: 'l-dark',
              name: 'White Ink',
              strokes: <Stroke>[
                Stroke(
                  id: 's-white',
                  toolType: StrokeToolType.pen,
                  colorValue: 0xFFFFFFFF,
                  baseWidth: 3.0,
                  points: const <StrokePoint>[
                    StrokePoint(x: 24, y: 24, timestampMs: 0),
                    StrokePoint(x: 180, y: 120, timestampMs: 12),
                  ],
                ),
              ],
            ),
          ],
        ),
        NotePage(
          id: 'pdf-slide',
          index: 1,
          pageSize: PageSize.a4,
          pdfDocumentId: 'slide-deck-1',
          pdfPageNumber: 1,
        ),
      ],
    );

    final offlineHtml = await buildNotebookHtmlString(
      nb,
      pdfPagePngRenderer: (_, _, int w, int h) async {
        offlineRenderDims.add((w: w, h: h));
        return _kSamplePngBytes;
      },
      embedAudioAsPlaceholders: false,
    );

    final cloudHtml = await buildNotebookHtmlString(
      nb,
      pdfPagePngRenderer: (_, _, int w, int h) async {
        cloudRenderDims.add((w: w, h: h));
        return _kSamplePngBytes;
      },
      embedAudioAsPlaceholders: true,
    );

    expect(offlineRenderDims.single, (w: 1190, h: 1684));
    expect(cloudRenderDims.single, (w: 768, h: 1087));
    expect(
      cloudRenderDims.single.w * cloudRenderDims.single.h,
      lessThan(offlineRenderDims.single.w * offlineRenderDims.single.h ~/ 2),
    );

    // Exact dark paper background, white ink vector SVG path, and PDF backdrop preserved.
    expect(offlineHtml, contains('fill="#1c1c1e"'));
    expect(cloudHtml, contains('fill="#1c1c1e"'));
    expect(cloudHtml, contains('fill="#ffffff"'));
    expect(cloudHtml, contains('<svg class="ink-layer"'));
    expect(cloudHtml, contains('<img class="pdf-backdrop"'));
  });
}
