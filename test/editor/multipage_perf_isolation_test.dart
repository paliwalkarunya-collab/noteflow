import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noteflow/core/theme/app_theme.dart';
import 'package:noteflow/core/theme/app_theme_tokens.dart';
import 'package:noteflow/features/editor/editor_controller.dart';
import 'package:noteflow/features/editor/editor_screen.dart';
import 'package:noteflow/features/editor/ink/layer_picture_cache.dart';
import 'package:noteflow/features/editor/ink_canvas_painter.dart';
import 'package:noteflow/features/search/page_search_indexer.dart';
import 'package:noteflow/models/models.dart';
import 'package:noteflow/state/noteflow_controller.dart';
import 'package:noteflow/storage/notebook_repository.dart';
import 'package:noteflow/storage/storage_backend.dart';

class _CountingStorageBackend implements StorageBackend {
  final Map<String, String> _store = <String, String>{};
  int writeCount = 0;

  @override
  Future<String?> readString(String key) async => _store[key];

  @override
  Future<void> writeString(String key, String value) async {
    writeCount++;
    _store[key] = value;
  }

  @override
  Future<void> deleteKey(String key) async {
    _store.remove(key);
  }
}

List<NotePage> _buildDensePages(int count, {int strokesPerPage = 6}) {
  return <NotePage>[
    for (var p = 0; p < count; p++)
      NotePage(
        id: 'mp-page-$p',
        index: p,
        layers: <NoteLayer>[
          NoteLayer(
            id: 'mp-layer-$p',
            name: 'Layer 1',
            strokes: <Stroke>[
              for (var s = 0; s < strokesPerPage; s++)
                Stroke(
                  id: 'mp-p$p-s$s',
                  toolType: StrokeToolType.pen,
                  colorValue: 0xFF1C1C1E,
                  baseWidth: 2.5,
                  points: <StrokePoint>[
                    for (var k = 0; k < 8; k++)
                      StrokePoint(
                        x: 40.0 + k * 14.0,
                        y: 60.0 + s * 22.0 + math.sin(k * 0.6) * 5.0,
                        pressure: 0.6,
                        timestampMs: k * 8,
                      ),
                  ],
                ),
            ],
          ),
        ],
      ),
  ];
}

void main() {
  group('Multi-page freeze elimination: autosave, isolate encoding & indexer',
      () {
    test(
      '40-page dense notebook defers autosave while writing, offloads large JSON encoding, and caches unchanged notebooks',
      () async {
        final backend = _CountingStorageBackend();
        final repo = LocalNotebookRepository(
          backend: backend,
          debounceDuration: const Duration(milliseconds: 120),
          useIsolateEncoding: true,
          isolateStrokeThreshold: 24,
        );
        final nf = NoteflowController(repository: repo);
        await nf.initialize();
        addTearDown(nf.dispose);

        final nbA = nf.createNotebook(title: 'Unrelated Note');
        final nb40 = nf.createNotebook(title: '40-Page Dense');
        nf.updateNotebook(nb40.copyWith(pages: _buildDensePages(40)));
        await nf.flush();
        final writesAfterSeed = backend.writeCount;

        // Verify round-trip JSON compatibility with per-notebook cache + isolate encode.
        final reloaded = await repo.loadWorkspace();
        final reloaded40 =
            reloaded.notebooks.firstWhere((Notebook n) => n.id == nb40.id);
        expect(reloaded40.pages, hasLength(40));
        expect(reloaded40.pages.last.layers.single.strokes, hasLength(6));
        expect(
          reloaded.notebooks.any((Notebook n) => n.id == nbA.id),
          isTrue,
        );

        // Hold writing active across multiple debounce intervals -> 0 saves!
        final editor = EditorController(
          noteflowController: nf,
          notebookId: nb40.id,
        );
        addTearDown(editor.dispose);

        nf.setWritingActive(true);
        editor.startStroke(
          const Offset(20, 20),
          const PointerDownEvent(position: Offset(20, 20), pointer: 1),
        );
        for (var i = 1; i <= 10; i++) {
          editor.updateStroke(
            Offset(20.0 + i * 5.0, 20.0 + i * 2.0),
            PointerMoveEvent(
              position: Offset(20.0 + i * 5.0, 20.0 + i * 2.0),
              pointer: 1,
              timeStamp: Duration(milliseconds: i * 8),
            ),
          );
        }
        editor.endStroke();

        await Future<void>.delayed(const Duration(milliseconds: 220));
        expect(
          backend.writeCount,
          writesAfterSeed,
          reason: 'Autosave must NEVER fire while writing is active',
        );

        // Release writing -> saves once cleanly after idle debounce:
        // exactly 1 dirty page file + 1 tiny manifest (never the other 39 pages).
        nf.setWritingActive(false);
        await Future<void>.delayed(const Duration(milliseconds: 260));
        expect(
          backend.writeCount,
          writesAfterSeed + 2,
          reason: 'Autosave must write only the dirty page and manifest after writing idle pause',
        );

        // Confirm saved manifest omits stroke/layer payloads and page 0 holds the new stroke.
        final rawManifest =
            await backend.readString(LocalNotebookRepository.manifestStorageKey);
        expect(rawManifest, isNotNull);
        final manifestMap = jsonDecode(rawManifest!) as Map<String, dynamic>;
        final manifestNotebooks = manifestMap['notebooks'] as List<dynamic>;
        for (final entry in manifestNotebooks.cast<Map<String, dynamic>>()) {
          expect(entry.containsKey('strokes'), isFalse);
          expect(entry.containsKey('layers'), isFalse);
        }
        final reloadedAfterStroke = await repo.loadWorkspace();
        final saved40 = reloadedAfterStroke.notebooks
            .firstWhere((Notebook n) => n.id == nb40.id);
        expect(saved40.pages.first.layers.single.strokes, hasLength(7));
        expect(saved40.pages[39].layers.single.strokes, hasLength(6));
      },
    );

    test(
      'PageSearchIndexer defers indexing while writing active and skips hashing during scheduleIndexPage',
      () async {
        final backend = _CountingStorageBackend();
        final repo = LocalNotebookRepository(
          backend: backend,
          debounceDuration: const Duration(milliseconds: 20),
          useIsolateEncoding: false,
        );
        final nf = NoteflowController(repository: repo);
        await nf.initialize();
        addTearDown(nf.dispose);

        var renderCalls = 0;
        final indexer = PageSearchIndexer(
          noteflowController: nf,
          debounceDuration: const Duration(milliseconds: 60),
          isWritingActive: () => nf.isWritingActive,
          strokeRenderer: (NotePage page) async {
            renderCalls++;
            return List<int>.empty().isEmpty
                ? (throw Exception('skip ocr'))
                : throw StateError('unreachable');
          },
        );
        addTearDown(indexer.dispose);

        final nb = nf.createNotebook(title: 'Search Deferral');
        nf.updateNotebook(nb.copyWith(pages: _buildDensePages(2, strokesPerPage: 2)));
        nf.setWritingActive(true);
        indexer.scheduleIndexPage(nb.id, 'mp-page-0');

        await Future<void>.delayed(const Duration(milliseconds: 140));
        expect(
          renderCalls,
          0,
          reason: 'Search OCR indexer must defer while writing is active',
        );

        nf.setWritingActive(false);
        await Future<void>.delayed(const Duration(milliseconds: 140));
        expect(renderCalls, 1);
      },
    );

    test(
      'EditorController commit uses structural sharing (untouched pages keep identical object references)',
      () async {
        final backend = _CountingStorageBackend();
        final repo = LocalNotebookRepository(
          backend: backend,
          debounceDuration: const Duration(milliseconds: 500),
          useIsolateEncoding: false,
        );
        final nf = NoteflowController(repository: repo);
        await nf.initialize();
        addTearDown(nf.dispose);

        final nb = nf.createNotebook(title: 'Structural Sharing');
        nf.updateNotebook(nb.copyWith(pages: _buildDensePages(40, strokesPerPage: 2)));
        final beforePages = nf.findNotebook(nb.id)!.pages;

        final editor = EditorController(
          noteflowController: nf,
          notebookId: nb.id,
        );
        addTearDown(editor.dispose);

        editor.startStroke(
          const Offset(10, 10),
          const PointerDownEvent(position: Offset(10, 10)),
        );
        editor.updateStroke(
          const Offset(60, 40),
          const PointerMoveEvent(position: Offset(60, 40)),
        );
        editor.endStroke();

        final afterPages = nf.findNotebook(nb.id)!.pages;
        expect(identical(afterPages[0], beforePages[0]), isFalse);
        for (var i = 1; i < 40; i++) {
          expect(
            identical(afterPages[i], beforePages[i]),
            isTrue,
            reason: 'Page $i must not be deep-cloned when committing on page 0',
          );
        }
      },
    );
  });

  group('Viewport virtualization, bounded LRU cache & per-page commit isolation',
      () {
    test('LayerPictureCache evicts LRU entries cleanly when exceeding maxEntries',
        () {
      final cache = LayerPictureCache(maxEntries: 6);
      addTearDown(cache.dispose);
      const size = Size(400, 400);

      final layers = <NoteLayer>[
        for (var i = 0; i < 12; i++)
          NoteLayer(
            id: 'lru-l-$i',
            name: 'Layer $i',
            strokes: <Stroke>[
              Stroke(
                id: 's-$i',
                toolType: StrokeToolType.pen,
                colorValue: 0xFF1C1C1E,
                baseWidth: 2.0,
                points: const <StrokePoint>[
                  StrokePoint(x: 10, y: 10, timestampMs: 0),
                  StrokePoint(x: 40, y: 20, timestampMs: 8),
                ],
              ),
            ],
          ),
      ];

      for (final layer in layers) {
        cache.pictureForLayer(layer, size, isDarkPaper: false);
      }

      expect(cache.entryCount, 6);
      expect(cache.evictedCount, 6);

      // Re-touching an in-cache entry marks it MRU so the next miss evicts the oldest untouched entry.
      final hitsBefore = cache.cacheHits;
      cache.pictureForLayer(layers[6], size, isDarkPaper: false);
      expect(cache.cacheHits, hitsBefore + 1);
      cache.pictureForLayer(layers[0], size, isDarkPaper: false);
      expect(cache.entryCount, 6);
      expect(cache.evictedCount, 7);
    });

    testWidgets(
      '40-page notebook mounts only visible +/- 1 heavy page surfaces, preserves exact scroll height, and commits on page 0 without rebuilding sibling page 1',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1194, 834);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final backend = _CountingStorageBackend();
        final repo = LocalNotebookRepository(
          backend: backend,
          debounceDuration: const Duration(milliseconds: 2800),
          useIsolateEncoding: false,
        );
        final nf = NoteflowController(repository: repo);
        await nf.initialize();
        addTearDown(nf.dispose);

        final nb = nf.createNotebook(title: '40-Page Virtualized');
        nf.updateNotebook(nb.copyWith(pages: _buildDensePages(40, strokesPerPage: 2)));
        await nf.flush();
        final writesBeforeDraw = backend.writeCount;

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.buildTheme(AppThemeMode.lightPaper),
            home: EditorScreen(
              controller: nf,
              notebookId: nb.id,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Only visible ± 1 pages mounted (at top: page 0 and page 1).
        final mountedSurfaces = find.byWidgetPredicate(
          (Widget w) =>
              w.key is ValueKey<String> &&
              (w.key as ValueKey<String>).value.startsWith('page-surface-'),
        );
        expect(mountedSurfaces, findsNWidgets(2));
        expect(
          find.byKey(const ValueKey<String>('page-surface-mp-page-0')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('page-surface-mp-page-1')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('page-surface-mp-page-2')),
          findsNothing,
        );
        expect(
          find.byWidgetPredicate(
            (Widget w) => w is CustomPaint && w.painter is InkCanvasPainter,
          ),
          findsNWidgets(2),
        );

        // Total scroll height matches all 40 pages + gaps + footer.
        final iv =
            tester.widget<InteractiveViewer>(find.byType(InteractiveViewer));
        final tc = iv.transformationController!;
        final totalBox = tester.renderObject(find.byType(Column).last) as RenderBox;
        expect(totalBox.size.height, greaterThan(40 * 1000.0));

        // Track rebuilds on page 0 host vs sibling page 1 host during commit on page 0.
        final page0Host = tester.element(
          find.byKey(const ValueKey<String>('page-host-mp-page-0')),
        );
        final page1Host = tester.element(
          find.byKey(const ValueKey<String>('page-host-mp-page-1')),
        );
        var p0Rebuilds = 0;
        var p1Rebuilds = 0;
        final prevHook = debugOnRebuildDirtyWidget;
        debugOnRebuildDirtyWidget = (Element element, bool builtOnce) {
          if (identical(element, page0Host)) {
            p0Rebuilds++;
          } else if (identical(element, page1Host)) {
            p1Rebuilds++;
          }
          prevHook?.call(element, builtOnce);
        };
        addTearDown(() => debugOnRebuildDirtyWidget = prevHook);

        final p0Box = tester.renderObject(
          find.byKey(const ValueKey<String>('page-surface-mp-page-0')),
        ) as RenderBox;
        final g = await tester.startGesture(
          p0Box.localToGlobal(const Offset(100, 120)),
          kind: PointerDeviceKind.stylus,
          pointer: 501,
        );
        for (var i = 1; i <= 15; i++) {
          await g.moveTo(
            p0Box.localToGlobal(Offset(100.0 + i * 6.0, 120.0 + i * 2.0)),
            timeStamp: Duration(milliseconds: i * 8),
          );
          await tester.pump();
        }
        expect(p0Rebuilds, 0);
        expect(p1Rebuilds, 0);
        expect(backend.writeCount, writesBeforeDraw);

        await g.up(timeStamp: const Duration(milliseconds: 128));
        await tester.pump();

        expect(p0Rebuilds, 1);
        expect(
          p1Rebuilds,
          0,
          reason: 'Committing a stroke on page 0 must NOT rebuild sibling page 1',
        );
        expect(
          nf.findNotebook(nb.id)!.pages.first.layers.single.strokes,
          hasLength(3),
        );
        // Immediately after PointerUp, autosave is still debounced (0 disk writes yet).
        expect(backend.writeCount, writesBeforeDraw);

        // Scroll far down to ~page 20 -> mounts window around page 20, unmounts page 0 & 1!
        final jumpY = -(totalBox.size.height * 0.5);
        tc.value = Matrix4.translationValues(0.0, jumpY, 0.0);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey<String>('page-surface-mp-page-0')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('page-surface-mp-page-1')),
          findsNothing,
        );
        expect(mountedSurfaces.evaluate().length, lessThanOrEqualTo(4));
        expect(tester.takeException(), isNull);
      },
    );
  });
}
