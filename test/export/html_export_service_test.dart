import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:noteflow/core/theme/app_theme_tokens.dart';
import 'package:noteflow/features/export/html_export_service.dart';
import 'package:noteflow/models/models.dart';
import 'package:noteflow/storage/audio_storage.dart';
import 'package:noteflow/storage/image_storage.dart';
import 'package:noteflow/storage/in_memory_audio_storage.dart';
import 'package:noteflow/storage/in_memory_image_storage.dart';
import 'package:noteflow/storage/in_memory_pdf_storage.dart';

final Uint8List _kSamplePngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAQAAAAECAYAAACp8Z5+AAAAFklEQVR4AWP4z8DwH4gZGBgYGGAAEgAAsAoBB72v8dUAAAAASUVORK5CYII=',
);

final Uint8List _kSampleJpegBytes = Uint8List.fromList(<int>[
  0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x01,
]);

class _FlakyAudioStorage implements AudioStorage {
  _FlakyAudioStorage(this._delegate, {this.throwIds = const <String>{}});

  final InMemoryAudioStorage _delegate;
  final Set<String> throwIds;

  @override
  Future<void> deleteAudioBytes(String audioNoteId) =>
      _delegate.deleteAudioBytes(audioNoteId);

  @override
  Future<Uint8List?> loadAudioBytes(String audioNoteId) async {
    if (throwIds.contains(audioNoteId)) {
      throw StateError('Simulated audio read failure for $audioNoteId');
    }
    return _delegate.loadAudioBytes(audioNoteId);
  }

  @override
  Future<void> saveAudioBytes(
    String audioNoteId,
    Uint8List bytes, {
    String mimeType = 'audio/mp4',
  }) =>
      _delegate.saveAudioBytes(audioNoteId, bytes, mimeType: mimeType);
}

class _ThrowingImageStorage implements ImageStorage {
  @override
  Future<void> deleteImageBytes(String imageRefId) async {}

  @override
  Future<Uint8List?> loadImageBytes(String imageRefId) async {
    throw StateError('Simulated image read failure');
  }

  @override
  Future<void> saveImageBytes(String imageRefId, Uint8List bytes) async {}
}

void main() {
  test('buildHtmlExportFileName sanitizes invalid chars and handles empty titles',
      () {
    expect(buildHtmlExportFileName(''), 'NoteFlow_Notebook.html');
    expect(buildHtmlExportFileName('   '), 'NoteFlow_Notebook.html');
    expect(
      buildHtmlExportFileName('Physics: Lecture <1>/2?'),
      'Physics_ Lecture _1_2_.html',
    );
    expect(buildHtmlExportFileName('Already.html'), 'Already.html');
    expect(buildHtmlExportFileName('Upper.HTML'), 'Upper.HTML');
  });

  test(
      'full self-contained HTML output has zero external URLs and faithful page/audio/SVG fidelity',
      () async {
    final imageStorage = InMemoryImageStorage();
    await imageStorage.saveImageBytes('img-png', _kSamplePngBytes);
    await imageStorage.saveImageBytes('img-jpg', _kSampleJpegBytes);

    final audioStorage = InMemoryAudioStorage();
    final mp4Bytes = Uint8List.fromList(<int>[0, 0, 0, 24, 102, 116, 121, 112]);
    final wavBytes = Uint8List.fromList(<int>[
      0x52, 0x49, 0x46, 0x46, 0x24, 0x00, 0x00, 0x00, 0x57, 0x41, 0x56, 0x45,
    ]);
    await audioStorage.saveAudioBytes('aud-1', mp4Bytes, mimeType: 'audio/mp4');
    await audioStorage.saveAudioBytes('aud-2', wavBytes, mimeType: 'audio/wav');

    final renderCalls = <({String docId, int pageNum, int w, int h})>[];
    Future<Uint8List?> mockPdfRenderer(
      String docId,
      int pageNum,
      int targetWidth,
      int targetHeight,
    ) async {
      renderCalls.add((
        docId: docId,
        pageNum: pageNum,
        w: targetWidth,
        h: targetHeight,
      ));
      return _kSamplePngBytes;
    }

    final notebook = Notebook(
      id: 'nb-1',
      title: 'Linear Algebra Notes',
      tags: const <String>['math/eigen', 'exam'],
      coverColorValue: 0xFF2F5D8C,
      createdAt: DateTime(2026, 3, 1),
      updatedAt: DateTime(2026, 3, 10),
      pages: <NotePage>[
        NotePage(
          id: 'p1',
          index: 0,
          template: PaperTemplate.lined,
          showMarginLine: true,
          bookmarked: true,
          bookmarkLabel: 'Key Theorem',
          layers: <NoteLayer>[
            NoteLayer(
              id: 'l-visible',
              name: 'Ink',
              opacity: 0.9,
              strokes: <Stroke>[
                Stroke(
                  id: 's-pen',
                  toolType: StrokeToolType.pen,
                  brushProfile: BrushProfile.fountain,
                  colorValue: 0xFF1C1C1E,
                  baseWidth: 3.5,
                  points: const <StrokePoint>[
                    StrokePoint(x: 20, y: 20, pressure: 0.4, timestampMs: 0),
                    StrokePoint(x: 90, y: 65, pressure: 0.85, timestampMs: 16),
                    StrokePoint(x: 160, y: 95, pressure: 0.6, timestampMs: 32),
                  ],
                ),
                Stroke(
                  id: 's-dot',
                  toolType: StrokeToolType.pen,
                  colorValue: 0xFF2F5D8C,
                  baseWidth: 4.0,
                  points: const <StrokePoint>[
                    StrokePoint(x: 50, y: 50, timestampMs: 0),
                  ],
                ),
                Stroke(
                  id: 's-highlighter',
                  toolType: StrokeToolType.highlighter,
                  colorValue: 0xFFFDE047,
                  baseWidth: 14.0,
                  opacity: 0.35,
                  points: const <StrokePoint>[
                    StrokePoint(x: 40, y: 140, timestampMs: 0),
                    StrokePoint(x: 220, y: 140, timestampMs: 25),
                  ],
                ),
                Stroke(
                  id: 's-arrow',
                  toolType: StrokeToolType.pen,
                  colorValue: 0xFF111111,
                  baseWidth: 2.5,
                  shapeKind: SnappedShapeKind.arrow,
                  points: const <StrokePoint>[
                    StrokePoint(x: 60, y: 200, timestampMs: 0),
                    StrokePoint(x: 180, y: 220, timestampMs: 20),
                  ],
                ),
                Stroke(
                  id: 's-dashed-rect',
                  toolType: StrokeToolType.pen,
                  colorValue: 0xFF1F6C9F,
                  baseWidth: 2.0,
                  strokePattern: StrokePattern.dashed,
                  shapeKind: SnappedShapeKind.rectangle,
                  points: const <StrokePoint>[
                    StrokePoint(x: 40, y: 250, timestampMs: 0),
                    StrokePoint(x: 140, y: 250, timestampMs: 10),
                    StrokePoint(x: 140, y: 310, timestampMs: 20),
                    StrokePoint(x: 40, y: 310, timestampMs: 30),
                  ],
                ),
                Stroke(
                  id: 's-triangle',
                  toolType: StrokeToolType.pen,
                  colorValue: 0xFF346538,
                  baseWidth: 2.0,
                  shapeKind: SnappedShapeKind.triangle,
                  points: const <StrokePoint>[
                    StrokePoint(x: 100, y: 100, timestampMs: 0),
                    StrokePoint(x: 140, y: 160, timestampMs: 10),
                    StrokePoint(x: 60, y: 160, timestampMs: 20),
                  ],
                ),
                Stroke(
                  id: 's-ellipse',
                  toolType: StrokeToolType.pen,
                  colorValue: 0xFF346538,
                  baseWidth: 2.0,
                  shapeKind: SnappedShapeKind.ellipse,
                  points: const <StrokePoint>[
                    StrokePoint(x: 200, y: 250, timestampMs: 0),
                    StrokePoint(x: 290, y: 310, timestampMs: 15),
                  ],
                ),
                Stroke(
                  id: 's-dotted-freehand',
                  toolType: StrokeToolType.pen,
                  colorValue: 0xFF9F2F2D,
                  baseWidth: 2.5,
                  strokePattern: StrokePattern.dotted,
                  elementGroupId: 'sticker-1',
                  points: const <StrokePoint>[
                    StrokePoint(x: 300, y: 100, timestampMs: 0),
                    StrokePoint(x: 350, y: 130, timestampMs: 12),
                  ],
                ),
                Stroke(
                  id: 's-eraser',
                  toolType: StrokeToolType.eraser,
                  colorValue: 0xFFFFFFFF,
                  baseWidth: 20.0,
                  points: const <StrokePoint>[
                    StrokePoint(x: 10, y: 10, timestampMs: 0),
                    StrokePoint(x: 25, y: 25, timestampMs: 10),
                  ],
                ),
              ],
            ),
            NoteLayer(
              id: 'l-hidden',
              name: 'Hidden Layer',
              visible: false,
              strokes: <Stroke>[
                Stroke(
                  id: 's-hidden-line',
                  toolType: StrokeToolType.pen,
                  colorValue: 0xFFFF00FF,
                  baseWidth: 3.0,
                  shapeKind: SnappedShapeKind.line,
                  points: const <StrokePoint>[
                    StrokePoint(x: 10, y: 500, timestampMs: 0),
                    StrokePoint(x: 400, y: 500, timestampMs: 10),
                  ],
                ),
              ],
            ),
          ],
          tapes: <StudyTape>[
            const StudyTape(
              id: 'tape-solid',
              x: 190,
              y: 350,
              width: 80,
              height: 26,
              colorValue: 0xFFC9D9EA,
              pattern: TapePattern.solid,
              revealed: false,
            ),
            const StudyTape(
              id: 'tape-striped',
              x: 40,
              y: 350,
              width: 140,
              height: 30,
              colorValue: 0xFFE8D9B5,
              pattern: TapePattern.striped,
              revealed: false,
            ),
            const StudyTape(
              id: 'tape-dotted',
              x: 280,
              y: 350,
              width: 90,
              height: 26,
              colorValue: 0xFFD9D4E7,
              pattern: TapePattern.dotted,
              revealed: false,
            ),
            const StudyTape(
              id: 'tape-already-revealed',
              x: 40,
              y: 400,
              width: 140,
              height: 30,
              colorValue: 0xFFC7DFD3,
              pattern: TapePattern.dotted,
              revealed: true,
            ),
          ],
          images: <PageImage>[
            PageImage(
              id: 'im-png',
              imageRefId: 'img-png',
              x: 200,
              y: 360,
              width: 120,
              height: 80,
              cropLeft: 0.25,
              cropTop: 0.1,
              cropRight: 0.75,
              cropBottom: 0.9,
            ),
            PageImage(
              id: 'im-jpg',
              imageRefId: 'img-jpg',
              x: 340,
              y: 360,
              width: 100,
              height: 80,
            ),
          ],
          textBoxes: <PageTextBox>[
            PageTextBox(
              id: 'tb-1',
              text: 'A v = lambda v\nLine 2',
              x: 48,
              y: 480,
              width: 240,
              fontSize: 18,
              colorValue: 0xFF1C1C1E,
              bold: true,
              italic: true,
            ),
          ],
        ),
        NotePage(
          id: 'p2',
          index: 1,
          template: PaperTemplate.blank,
          rotationQuarterTurns: 1,
          pdfDocumentId: 'pdf-doc-1',
          pdfPageNumber: 2,
        ),
        NotePage(
          id: 'p3',
          index: 2,
          template: PaperTemplate.dotted,
          rotationQuarterTurns: 2,
        ),
        NotePage(
          id: 'p4',
          index: 3,
          template: PaperTemplate.grid,
          rotationQuarterTurns: 3,
        ),
      ],
      audioNotes: <AudioNote>[
        AudioNote(
          id: 'aud-1',
          title: 'Part 1 Intro',
          createdAt: DateTime(2026, 3, 10, 9),
          durationMs: 95000,
          mimeType: 'audio/mp4',
          pageId: 'p1',
          bookmarks: const <AudioBookmark>[
            AudioBookmark(
              id: 'bm-1',
              pageId: 'p1',
              pageIndex: 0,
              timestampMs: 42000,
              label: 'Eigenvalue Proof',
            ),
          ],
        ),
        AudioNote(
          id: 'aud-2',
          title: 'Part 2 Recap',
          createdAt: DateTime(2026, 3, 10, 10),
          durationMs: 12000,
          mimeType: 'audio/wav',
          pageId: null,
          bookmarks: const <AudioBookmark>[
            AudioBookmark(
              id: 'bm-2',
              pageId: 'p1',
              pageIndex: 0,
              timestampMs: 5000,
              label: 'Summary',
            ),
          ],
        ),
      ],
    );

    final html = await buildNotebookHtmlString(
      notebook,
      imageStorage: imageStorage,
      audioStorage: audioStorage,
      themeTokens: AppThemeTokens.lightPaper,
      pdfPagePngRenderer: mockPdfRenderer,
    );

    // Zero external URLs or external resource tags.
    expect(html.contains('http://'), isFalse);
    expect(html.contains('https://'), isFalse);
    expect(html.contains('<link '), isFalse);
    expect(html.contains('<script src='), isFalse);

    // Self-contained assets: PNG, JPEG, PDF PNG backdrop, Base64 MP4 & WAV audio.
    expect(
      html,
      contains('data:image/png;base64,${base64Encode(_kSamplePngBytes)}'),
    );
    expect(
      html,
      contains('data:image/jpeg;base64,${base64Encode(_kSampleJpegBytes)}'),
    );
    expect(
      html,
      contains('data:audio/mp4;base64,${base64Encode(mp4Bytes)}'),
    );
    expect(
      html,
      contains('data:audio/wav;base64,${base64Encode(wavBytes)}'),
    );

    // PDF render dimensions match ~1190px width with A4 proportional height.
    expect(renderCalls.length, 1);
    expect(renderCalls.single.docId, 'pdf-doc-1');
    expect(renderCalls.single.pageNum, 2);
    expect(renderCalls.single.w, 1190);
    expect(renderCalls.single.h, 1684);

    // Paper templates & rotation framing.
    expect(html, contains('x1="56" y1="0" x2="56"')); // Lined margin line on p1
    expect(html, contains('id="tpl-dot-2"')); // Dotted template pattern on p3
    expect(html, contains('stroke-width="0.85"')); // Grid template path on p4
    expect(html, contains('data-base-w="842" data-base-h="595"')); // Rotated p2/p4
    expect(html, contains('rotate(90deg)'));
    expect(html, contains('rotate(180deg)'));
    expect(html, contains('rotate(270deg)'));

    // Ink, highlighter blend mode, shapes, hidden layer omitted, eraser omitted.
    expect(html, contains('mix-blend-mode:multiply'));
    expect(html, contains('<ellipse '));
    expect(html, isNot(contains('#ff00ff')));

    // Cropped image sizing math: width 120 / (0.75 - 0.25) = 240, left -0.25 * 240 = -60.
    expect(html, contains('left:-60px;top:-10px;width:240px;height:100px;'));

    // Study tape: unrevealed present & interactive, already-revealed omitted.
    expect(html, contains('data-tape-id="tape-solid"'));
    expect(html, contains('data-tape-id="tape-striped"'));
    expect(html, contains('data-tape-id="tape-dotted"'));
    expect(html, isNot(contains('data-tape-id="tape-already-revealed"')));

    // Text box CSS styling + pre-wrap.
    expect(html, contains('white-space: pre-wrap;'));
    expect(
      html,
      contains(
        'left:48px;top:480px;width:240px;font-size:18px;color:#1c1c1e;font-weight:700;font-style:italic;',
      ),
    );
    expect(html, contains('A v = lambda v\nLine 2'));

    // Audio player controls, speed rates, clip switcher, bookmarks, single-player auto-pause.
    expect(html, contains('class="audio-clip-pill'));
    expect(html, contains('class="audio-scrubber"'));
    expect(html, contains('00:00 / 01:35'));
    expect(html, contains("['1x', '1.25x', '1.5x', '2x']"));
    expect(html, contains('audioEl.playbackRate = RATES[rateIndex]'));
    expect(html, contains('pauseAllOtherAudio'));
    expect(html, contains('Eigenvalue Proof'));

    // Reader UX controls & dark/light theme tokens.
    expect(html, contains('Pages with Audio'));
    expect(html, contains('<span class="audio-count-badge mono">2</span>'));
    expect(html, contains('id="zoom-out-btn"'));
    expect(html, contains('id="zoom-reset-btn"'));
    expect(html, contains('id="zoom-in-btn"'));
    expect(html, contains('id="theme-toggle-btn"'));
    expect(html, contains('id="page-jump-select"'));
    expect(html, contains('Page 1 of 4'));
    expect(html, contains('#F7F6F3'));
    expect(html, contains('#111113'));
    expect(html, contains('invert(1) hue-rotate(180deg)'));
  });

  test('strict HTML and JSON script escaping prevents all XSS vectors',
      () async {
    const xssScript = '</script><script>alert(1)</script>';
    const xssAttr = '"><img src=x onerror=alert(1)>';

    final audioStorage = InMemoryAudioStorage();
    await audioStorage.saveAudioBytes(
      'aud-xss',
      Uint8List.fromList(<int>[1, 2, 3, 4]),
    );

    final notebook = Notebook(
      id: 'nb-xss',
      title: 'Title $xssScript $xssAttr',
      tags: <String>['#tag$xssScript'],
      coverColorValue: 0xFF111111,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
      pages: <NotePage>[
        NotePage(
          id: 'p-xss',
          index: 0,
          bookmarked: true,
          bookmarkLabel: 'BM $xssAttr',
          textBoxes: <PageTextBox>[
            PageTextBox(
              id: 'tb-xss',
              text: 'Box $xssScript $xssAttr',
              x: 20,
              y: 20,
            ),
          ],
        ),
      ],
      audioNotes: <AudioNote>[
        AudioNote(
          id: 'aud-xss',
          title: 'Audio $xssScript $xssAttr',
          createdAt: DateTime(2026),
          durationMs: 5000,
          pageId: 'p-xss',
          bookmarks: const <AudioBookmark>[
            AudioBookmark(
              id: 'bm-xss',
              pageId: 'p-xss',
              pageIndex: 0,
              timestampMs: 1000,
              label: 'Jump $xssScript $xssAttr',
            ),
          ],
        ),
      ],
    );

    final html = await buildNotebookHtmlString(
      notebook,
      audioStorage: audioStorage,
    );

    expect(html, isNot(contains('<script>alert(1)</script>')));
    expect(html, isNot(contains('<img src=x onerror=alert(1)>')));
    expect(
      html,
      contains('&lt;/script&gt;&lt;script&gt;alert(1)&lt;/script&gt;'),
    );
    expect(
      html,
      contains('&quot;&gt;&lt;img src=x onerror=alert(1)&gt;'),
    );

    // Inspect the embedded JSON manifest block directly to confirm </script> is escaped.
    final manifestStart = html.indexOf('id="noteflow-audio-manifest">');
    expect(manifestStart, greaterThan(-1));
    final jsonStart = html.indexOf('>', manifestStart) + 1;
    final jsonEnd = html.indexOf('</script>', jsonStart);
    final rawManifestJson = html.substring(jsonStart, jsonEnd);
    expect(rawManifestJson, isNot(contains('<')));
    expect(rawManifestJson, isNot(contains('>')));
    expect(rawManifestJson, contains(r'\u003c/script\u003e'));
  });

  test(
      'resilient handling for missing/failing audio, images, and PDFs without crashing',
      () async {
    final audioBacking = InMemoryAudioStorage();
    await audioBacking.saveAudioBytes(
      'aud-ok',
      Uint8List.fromList(<int>[9, 8, 7]),
    );
    final flakyAudio = _FlakyAudioStorage(
      audioBacking,
      throwIds: const <String>{'aud-throw'},
    );

    final notebook = Notebook(
      id: 'nb-resilient',
      title: 'Resilience Test',
      coverColorValue: 0xFF2F5D8C,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
      pages: <NotePage>[
        NotePage(
          id: 'p1',
          index: 0,
          pdfDocumentId: 'missing-pdf',
          pdfPageNumber: 1,
          images: <PageImage>[
            PageImage(
              id: 'im-missing',
              imageRefId: 'missing-img',
              x: 30,
              y: 40,
              width: 120,
              height: 90,
            ),
          ],
        ),
      ],
      audioNotes: <AudioNote>[
        AudioNote(
          id: 'aud-missing',
          title: 'Missing Clip',
          createdAt: DateTime(2026),
          durationMs: 15000,
          pageId: 'p1',
        ),
        AudioNote(
          id: 'aud-throw',
          title: 'Corrupt Clip',
          createdAt: DateTime(2026),
          durationMs: 20000,
          pageId: 'p1',
        ),
        AudioNote(
          id: 'aud-ok',
          title: 'Working Clip',
          createdAt: DateTime(2026),
          durationMs: 5000,
          pageId: 'p1',
        ),
      ],
    );

    late Uint8List savedBytes;
    late String savedFileName;
    final result = await exportNotebookAsHtml(
      notebook,
      imageStorage: _ThrowingImageStorage(),
      audioStorage: flakyAudio,
      pdfPagePngRenderer: (_, _, _, _) async => throw Exception('boom'),
      saveHandler: (Uint8List bytes, String fileName) async {
        savedBytes = bytes;
        savedFileName = fileName;
        return '/tmp/Exports/$fileName';
      },
    );

    expect(result.fileName, 'Resilience Test.html');
    expect(savedFileName, 'Resilience Test.html');
    expect(result.savedPath, '/tmp/Exports/Resilience Test.html');
    expect(result.byteLength, savedBytes.length);
    expect(result.exportedPageCount, 1);
    expect(result.embeddedAudioCount, 1);
    expect(result.missingAudioCount, 2);

    final decodedHtml = utf8.decode(savedBytes);
    expect(decodedHtml, contains('Audio recording unavailable offline'));
    expect(decodedHtml, contains('Missing Clip'));
    expect(decodedHtml, contains('Corrupt Clip'));
    expect(decodedHtml, contains('Working Clip'));
    expect(decodedHtml, contains('Image unavailable'));
    expect(decodedHtml, contains('PDF page 1 unavailable offline'));
  });

  test('pageIndices filters pages, legacy fallback, and audio associations',
      () async {
    final audioStorage = InMemoryAudioStorage();
    await audioStorage.saveAudioBytes('a-p0', Uint8List.fromList(<int>[1]));
    await audioStorage.saveAudioBytes('a-p1', Uint8List.fromList(<int>[2]));
    await audioStorage.saveAudioBytes('a-bm-p1', Uint8List.fromList(<int>[3]));
    await audioStorage.saveAudioBytes(
      'a-legacy-orphan',
      Uint8List.fromList(<int>[4]),
    );

    final notebook = Notebook(
      id: 'nb-subset',
      title: 'Subset Export',
      coverColorValue: 0xFF2F5D8C,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
      pages: <NotePage>[
        NotePage(id: 'p0', index: 0),
        NotePage(id: 'p1', index: 1),
        NotePage(id: 'p2', index: 2),
      ],
      audioNotes: <AudioNote>[
        AudioNote(
          id: 'a-p0',
          title: 'Page 0 Clip',
          createdAt: DateTime(2026),
          durationMs: 3000,
          pageId: 'p0',
        ),
        AudioNote(
          id: 'a-p1',
          title: 'Page 1 Clip',
          createdAt: DateTime(2026),
          durationMs: 4000,
          pageId: 'p1',
        ),
        AudioNote(
          id: 'a-bm-p1',
          title: 'Cross-page Bookmark Clip',
          createdAt: DateTime(2026),
          durationMs: 6000,
          pageId: 'p2',
          bookmarks: const <AudioBookmark>[
            AudioBookmark(
              id: 'bm-on-p1',
              pageId: 'p1',
              pageIndex: 1,
              timestampMs: 2000,
              label: 'Jump P1',
            ),
          ],
        ),
        AudioNote(
          id: 'a-legacy-orphan',
          title: 'Legacy No-Page Clip',
          createdAt: DateTime(2026),
          durationMs: 7000,
          pageId: null,
        ),
      ],
    );

    // Subset exporting only page index 1 (ignores duplicate & out-of-bounds).
    final subsetResult = await exportNotebookAsHtml(
      notebook,
      audioStorage: audioStorage,
      pageIndices: const <int>[1, 1, 99, -1],
      saveHandler: (_, _) async => null,
    );
    expect(subsetResult.exportedPageCount, 1);
    expect(subsetResult.embeddedAudioCount, 2);
    expect(subsetResult.missingAudioCount, 0);

    final subsetBytes = await buildNotebookHtmlBytes(
      notebook,
      audioStorage: audioStorage,
      pageIndices: const <int>[1],
    );
    final subsetHtml = utf8.decode(subsetBytes);
    expect(subsetHtml, contains('Page 1 Clip'));
    expect(subsetHtml, contains('Cross-page Bookmark Clip'));
    expect(subsetHtml, isNot(contains('Page 0 Clip')));
    expect(subsetHtml, isNot(contains('Legacy No-Page Clip')));
    expect(subsetHtml, contains('1 page'));

    // Full export includes legacy orphan on first exported page.
    final fullHtml = await buildNotebookHtmlString(
      notebook,
      audioStorage: audioStorage,
      themeTokens: AppThemeTokens.oledDarkSoft,
    );
    expect(fullHtml, contains('Legacy No-Page Clip'));
    expect(fullHtml, contains('data-theme="dark"'));
  });

  test(
      'handles empty selection, audio MIME variants, showMarginLine=false, and missing PDF storage doc',
      () async {
    final audioStorage = InMemoryAudioStorage();
    final sample = Uint8List.fromList(<int>[1, 2, 3, 4]);
    await audioStorage.saveAudioBytes('a-webm', sample, mimeType: 'audio/webm');
    await audioStorage.saveAudioBytes('a-ogg', sample, mimeType: 'audio/ogg');
    await audioStorage.saveAudioBytes('a-mp3', sample, mimeType: 'audio/mpeg');
    await audioStorage.saveAudioBytes('a-aac', sample, mimeType: 'audio/aac');

    final notebook = Notebook(
      id: 'nb-variants',
      title: 'Variants',
      coverColorValue: 0xFF2F5D8C,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
      pages: <NotePage>[
        NotePage(
          id: 'p-lined-nomargin',
          index: 0,
          template: PaperTemplate.lined,
          showMarginLine: false,
          pdfDocumentId: 'absent-pdf-id',
          pdfPageNumber: 1,
        ),
      ],
      audioNotes: <AudioNote>[
        AudioNote(
          id: 'a-webm',
          title: 'WebM',
          createdAt: DateTime(2026),
          durationMs: 1000,
          mimeType: 'audio/webm',
          pageId: 'p-lined-nomargin',
        ),
        AudioNote(
          id: 'a-ogg',
          title: 'OGG',
          createdAt: DateTime(2026),
          durationMs: 1000,
          mimeType: 'audio/ogg',
          pageId: 'p-lined-nomargin',
        ),
        AudioNote(
          id: 'a-mp3',
          title: 'MP3',
          createdAt: DateTime(2026),
          durationMs: 1000,
          mimeType: 'audio/mpeg',
          pageId: 'p-lined-nomargin',
        ),
        AudioNote(
          id: 'a-aac',
          title: 'AAC',
          createdAt: DateTime(2026),
          durationMs: 1000,
          mimeType: 'audio/aac',
          pageId: 'p-lined-nomargin',
        ),
      ],
    );

    final html = await buildNotebookHtmlString(
      notebook,
      pdfStorage: InMemoryPdfStorage(),
      audioStorage: audioStorage,
    );

    expect(html, isNot(contains('x1="56" y1="0" x2="56"')));
    expect(html, contains('PDF page 1 unavailable offline'));
    expect(html, contains('data:audio/webm;base64,'));
    expect(html, contains('data:audio/ogg;base64,'));
    expect(html, contains('data:audio/mpeg;base64,'));
    expect(html, contains('data:audio/aac;base64,'));

    final emptyHtml = await buildNotebookHtmlString(
      notebook,
      pageIndices: const <int>[],
    );
    expect(emptyHtml, contains('No pages selected for export.'));
    expect(emptyHtml, contains('Page 0 of 0'));
  });
}
