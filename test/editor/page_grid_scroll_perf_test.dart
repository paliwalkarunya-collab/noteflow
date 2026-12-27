import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noteflow/core/theme/app_theme.dart';
import 'package:noteflow/core/theme/app_theme_tokens.dart';
import 'package:noteflow/features/editor/editor_controller.dart';
import 'package:noteflow/features/editor/ink/layer_picture_cache.dart';
import 'package:noteflow/features/editor/ink_canvas_painter.dart';
import 'package:noteflow/features/editor/page_grid_overlay.dart';
import 'package:noteflow/features/editor/pdf/pdf_thumbnail_cache.dart';
import 'package:noteflow/features/library/notebook_card.dart';
import 'package:noteflow/models/models.dart';
import 'package:noteflow/state/noteflow_controller.dart';
import 'package:noteflow/storage/image_storage.dart';
import 'package:noteflow/storage/in_memory_pdf_storage.dart';
import 'package:noteflow/storage/in_memory_storage_backend.dart';
import 'package:noteflow/storage/notebook_repository.dart';

// 1x1 transparent PNG bytes valid for Image.memory decoding in widget tests.
final Uint8List _kTinyPngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+X2Z0AAAAASUVORK5CYII=',
);

class _CountingImageStorage implements ImageStorage {
  final Map<String, Uint8List> _store = <String, Uint8List>{};
  int loadCalls = 0;
  final List<String> loadedRefs = <String>[];

  @override
  Future<void> saveImageBytes(String imageRefId, Uint8List bytes) async {
    _store[imageRefId] = Uint8List.fromList(bytes);
  }

  @override
  Future<Uint8List?> loadImageBytes(String imageRefId) async {
    loadCalls++;
    loadedRefs.add(imageRefId);
    return _store[imageRefId];
  }

  @override
  Future<void> deleteImageBytes(String imageRefId) async {
    _store.remove(imageRefId);
  }
}

Future<ui.Image> _createTestUiImage({
  int width = 20,
  int height = 28,
  Color color = const Color(0xFFCBD5E1),
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    Paint()..color = color,
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  picture.dispose();
  return image;
}

Stroke _makeStroke(String id, {int index = 0}) {
  return Stroke(
    id: id,
    toolType: StrokeToolType.pen,
    colorValue: 0xFF1C1C1E,
    baseWidth: 3.0,
    points: <StrokePoint>[
      StrokePoint(x: 20.0 + index, y: 24.0, pressure: 0.6, timestampMs: 1),
      StrokePoint(x: 90.0 + index, y: 60.0, pressure: 0.7, timestampMs: 10),
      StrokePoint(x: 150.0 + index, y: 120.0, pressure: 0.5, timestampMs: 20),
    ],
  );
}

Future<NoteflowController> _createController({
  InMemoryPdfStorage? pdfStorage,
  ImageStorage? imageStorage,
}) async {
  final repo = LocalNotebookRepository(backend: InMemoryStorageBackend());
  final nf = NoteflowController(
    repository: repo,
    pdfStorage: pdfStorage ?? InMemoryPdfStorage(),
    imageStorage: imageStorage,
  );
  await nf.initialize();
  return nf;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PageGridOverlay 120Hz scrolling & lazy bounding', () {
    testWidgets(
      '50-page PageGridOverlay mounts only viewport+cacheExtent tiles, wraps each tile in RepaintBoundary, sets addAutomaticKeepAlives: false, loads images lazily, isolates selection rebuilds, and leaks no timers',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1194, 834);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final imageStorage = _CountingImageStorage();
        final nf = await _createController(imageStorage: imageStorage);
        addTearDown(nf.dispose);

        final pages = <NotePage>[];
        for (var i = 0; i < 50; i++) {
          final refId = 'img-ref-$i';
          await imageStorage.saveImageBytes(refId, _kTinyPngBytes);
          pages.add(
            NotePage(
              id: 'p-$i',
              index: i,
              layers: <NoteLayer>[
                NoteLayer(
                  id: 'l-$i',
                  name: 'Layer 1',
                  strokes: <Stroke>[_makeStroke('s-$i', index: i)],
                ),
              ],
              images: <PageImage>[
                PageImage(
                  id: 'pi-$i',
                  imageRefId: refId,
                  x: 30,
                  y: 40,
                  width: 120,
                  height: 90,
                ),
              ],
            ),
          );
        }

        final nb = nf.createNotebook(title: '50 Page Dense Deck');
        nf.updateNotebook(nb.copyWith(pages: pages));

        final editor = EditorController(
          noteflowController: nf,
          notebookId: nb.id,
        );
        addTearDown(editor.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.buildTheme(AppThemeMode.lightPaper),
            home: PageGridOverlay(
              noteflowController: nf,
              editorController: editor,
              imageStorage: imageStorage,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        final gridWidget = tester.widget<GridView>(find.byType(GridView));
        expect(
          gridWidget.scrollCacheExtent,
          const ScrollCacheExtent.pixels(400.0),
        );
        final sliverDelegate =
            gridWidget.childrenDelegate as SliverChildBuilderDelegate;
        expect(sliverDelegate.addAutomaticKeepAlives, isFalse);

        // Mounted tiles are strictly viewport + cacheExtent, far fewer than 50.
        final tileFinder = find.byWidgetPredicate(
          (Widget w) =>
              w.key is ValueKey<String> &&
              (w.key! as ValueKey<String>).value.startsWith('grid-page-p-'),
        );
        final mountedTileCount = tester.widgetList(tileFinder).length;
        expect(mountedTileCount, greaterThanOrEqualTo(4));
        expect(mountedTileCount, lessThan(24));

        // Every mounted tile has its own RepaintBoundary wrapper inside GridView.
        for (final element in tileFinder.evaluate()) {
          final boundary = find.ancestor(
            of: find.byWidget(element.widget),
            matching: find.byType(RepaintBoundary),
          );
          expect(boundary, findsWidgets);
          final tileKey = (element.widget.key! as ValueKey<String>).value;
          final pageId = tileKey.substring('grid-page-'.length);
          expect(
            find.byKey(ValueKey<String>('grid-tile-repaint-$pageId')),
            findsOneWidget,
          );
        }

        // Eager prefetch is gone: only mounted tiles loaded their images.
        expect(imageStorage.loadCalls, lessThan(24));
        expect(imageStorage.loadedRefs, isNot(contains('img-ref-49')));

        // Tapping Select, toggling selection, and jumping currentPageIndex must NOT
        // rebuild GridView or sibling CustomPaint(InkCanvasPainter) widgets.
        var gridRebuilds = 0;
        var inkCustomPaintRebuilds = 0;
        final gridElement = tester.element(find.byType(GridView));
        final inkFinder = find.byWidgetPredicate(
          (Widget w) => w is CustomPaint && w.painter is InkCanvasPainter,
        );
        final inkElements = inkFinder.evaluate().toSet();

        final prevOnRebuild = debugOnRebuildDirtyWidget;
        debugOnRebuildDirtyWidget = (Element element, bool builtOnce) {
          if (identical(element, gridElement)) {
            gridRebuilds++;
          } else if (inkElements.contains(element)) {
            inkCustomPaintRebuilds++;
          }
          prevOnRebuild?.call(element, builtOnce);
        };
        addTearDown(() => debugOnRebuildDirtyWidget = prevOnRebuild);

        await tester.tap(find.text('Select'));
        await tester.pump();
        expect(find.text('Done'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey<String>('grid-page-p-0')));
        await tester.pump();
        expect(find.text('1 Selected'), findsOneWidget);

        editor.selectPage(1);
        await tester.pump();

        expect(gridRebuilds, 0);
        expect(inkCustomPaintRebuilds, 0);

        await tester.tap(find.text('Done'));
        await tester.pump();

        // Scroll step-by-step through the 50-page grid so > 32 images load
        // and verify bounded LRU eviction (img-ref-0 is evicted by the end
        // and reloaded when scrolling back to page 0).
        final gridFinder = find.byType(GridView);
        for (var step = 0; step < 6; step++) {
          await tester.drag(gridFinder, const Offset(0, -800));
          await tester.pumpAndSettle();
        }

        expect(tester.takeException(), isNull);
        expect(imageStorage.loadedRefs, contains('img-ref-49'));
        expect(
          imageStorage.loadedRefs.where((String r) => r == 'img-ref-0').length,
          1,
        );

        // Scroll back to top -> img-ref-0 was evicted from the 32-entry LRU and reloads.
        for (var step = 0; step < 6; step++) {
          await tester.drag(gridFinder, const Offset(0, 800));
          await tester.pumpAndSettle();
        }
        expect(
          imageStorage.loadedRefs.where((String r) => r == 'img-ref-0').length,
          2,
        );

        // Unmount cleanly without leaving any pending timers.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );
  });

  group('Cached thumbnail ink pictureCache (PageGridOverlay & NotebookCard)',
      () {
    testWidgets(
      'PageGridOverlay InkCanvasPainter uses bounded LRU pictureCache (24-32 entries) with cache hits on repaint/scroll and clean LRU eviction',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1194, 834);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final nf = await _createController();
        addTearDown(nf.dispose);

        final pages = <NotePage>[
          for (var i = 0; i < 36; i++)
            NotePage(
              id: 'ink-page-$i',
              index: i,
              layers: <NoteLayer>[
                // Deliberately reuse identical layer id across pages to verify
                // per-page scoping avoids key collisions.
                NoteLayer(
                  id: 'shared-layer-id',
                  name: 'Layer 1',
                  strokes: <Stroke>[_makeStroke('stroke-$i', index: i)],
                ),
              ],
            ),
        ];

        final nb = nf.createNotebook(title: 'Ink Grid Cache');
        nf.updateNotebook(nb.copyWith(pages: pages));

        final editor = EditorController(
          noteflowController: nf,
          notebookId: nb.id,
        );
        addTearDown(editor.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.buildTheme(AppThemeMode.lightPaper),
            home: PageGridOverlay(
              noteflowController: nf,
              editorController: editor,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        final inkWidgets = tester
            .widgetList<CustomPaint>(
              find.byWidgetPredicate(
                (Widget w) => w is CustomPaint && w.painter is InkCanvasPainter,
              ),
            )
            .toList();
        expect(inkWidgets, isNotEmpty);

        final firstPainter = inkWidgets.first.painter! as InkCanvasPainter;
        final pictureCache = firstPainter.pictureCache;
        expect(pictureCache, isNotNull);
        expect(pictureCache!.maxEntries, inInclusiveRange(24, 32));
        expect(pictureCache.entryCount, inkWidgets.length);
        expect(pictureCache.cacheMisses, inkWidgets.length);

        // Force repaints across mounted tiles (markNeedsPaint) -> 100% cache hits.
        final missesAfterInitial = pictureCache.cacheMisses;
        final hitsBeforeRepaint = pictureCache.cacheHits;
        for (final element in find
            .byWidgetPredicate(
              (Widget w) => w is CustomPaint && w.painter is InkCanvasPainter,
            )
            .evaluate()) {
          element.renderObject?.markNeedsPaint();
        }
        await tester.pump();
        expect(pictureCache.cacheMisses, missesAfterInitial);
        expect(
          pictureCache.cacheHits,
          greaterThanOrEqualTo(hitsBeforeRepaint + inkWidgets.length),
        );

        // Scroll past all 36 pages -> LRU cache stays strictly bounded at maxEntries
        // and disposes evicted ui.Picture objects cleanly.
        for (var step = 0; step < 5; step++) {
          await tester.drag(find.byType(GridView), const Offset(0, -900));
          await tester.pumpAndSettle();
        }

        expect(pictureCache.entryCount, lessThanOrEqualTo(pictureCache.maxEntries));
        expect(pictureCache.evictedCount, greaterThan(0));
        expect(
          pictureCache.disposedPicturesCount,
          greaterThanOrEqualTo(pictureCache.evictedCount),
        );

        // Disposing PageGridOverlay disposes every remaining cached ui.Picture.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        expect(pictureCache.entryCount, 0);
        expect(
          pictureCache.disposedPicturesCount,
          pictureCache.cacheMisses,
        );
      },
    );

    testWidgets(
      'NotebookCard cover preview uses bounded LRU pictureCache with zero cross-notebook collisions and disposes cleanly on unmount',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(800, 600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final pdfStorage = InMemoryPdfStorage();
        final thumbCache = PdfThumbnailCache(
          maxEntries: 8,
          renderer: (storage, key, isCancelled) =>
              _createTestUiImage(width: 24, height: 32),
        );
        addTearDown(thumbCache.clear);

        final sharedCache = LayerPictureCache(maxEntries: 28);
        addTearDown(sharedCache.dispose);

        final nbA = Notebook(
          id: 'nb-cover-a',
          title: 'Cover A',
          coverColorValue: 0xFF335577,
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
          pages: <NotePage>[
            NotePage(
              id: 'p-1',
              index: 0,
              pdfDocumentId: 'doc-a',
              pdfPageNumber: 1,
              layers: <NoteLayer>[
                NoteLayer(
                  id: 'l-1',
                  name: 'Layer 1',
                  strokes: <Stroke>[_makeStroke('sa', index: 1)],
                ),
              ],
            ),
          ],
        );
        final nbB = Notebook(
          id: 'nb-cover-b',
          title: 'Cover B',
          coverColorValue: 0xFF553377,
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
          pages: <NotePage>[
            NotePage(
              id: 'p-1',
              index: 0,
              pdfDocumentId: 'doc-b',
              pdfPageNumber: 1,
              layers: <NoteLayer>[
                NoteLayer(
                  id: 'l-1',
                  name: 'Layer 1',
                  strokes: <Stroke>[_makeStroke('sb', index: 20)],
                ),
              ],
            ),
          ],
        );

        await tester.runAsync(() async {
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.buildTheme(AppThemeMode.lightPaper),
              home: Scaffold(
                body: Row(
                  children: <Widget>[
                    SizedBox(
                      width: 260,
                      height: 224,
                      child: NotebookCard(
                        notebook: nbA,
                        pdfStorage: pdfStorage,
                        pdfThumbnailCache: thumbCache,
                        inkPictureCache: sharedCache,
                        onTap: () {},
                        onTogglePin: () {},
                        onDelete: () {},
                      ),
                    ),
                    SizedBox(
                      width: 260,
                      height: 224,
                      child: NotebookCard(
                        notebook: nbB,
                        pdfStorage: pdfStorage,
                        pdfThumbnailCache: thumbCache,
                        inkPictureCache: sharedCache,
                        onTap: () {},
                        onTogglePin: () {},
                        onDelete: () {},
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
          await tester.pump(const Duration(milliseconds: 50));
        });
        await tester.pump();

        expect(sharedCache.entryCount, 2);
        expect(sharedCache.cacheMisses, 2);

        // Repaint both cards -> 2 cache hits, 0 misses (no l-1 collision!).
        for (final element in find
            .byWidgetPredicate(
              (Widget w) => w is CustomPaint && w.painter is InkCanvasPainter,
            )
            .evaluate()) {
          final painter =
              (element.widget as CustomPaint).painter! as InkCanvasPainter;
          expect(painter.pictureCache, isNotNull);
          expect(painter.pictureCache!.maxEntries, inInclusiveRange(24, 32));
          element.renderObject?.markNeedsPaint();
        }
        await tester.pump();

        expect(sharedCache.cacheMisses, 2);
        expect(sharedCache.cacheHits, greaterThanOrEqualTo(2));

        // Verify default shared cover cache (when inkPictureCache is omitted)
        // also provides a bounded cache and disposes cleanly when unmounted.
        await tester.runAsync(() async {
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.buildTheme(AppThemeMode.lightPaper),
              home: Scaffold(
                body: SizedBox(
                  width: 260,
                  height: 224,
                  child: NotebookCard(
                    notebook: nbA,
                    pdfStorage: pdfStorage,
                    pdfThumbnailCache: thumbCache,
                    onTap: () {},
                    onTogglePin: () {},
                    onDelete: () {},
                  ),
                ),
              ),
            ),
          );
          await tester.pump(const Duration(milliseconds: 50));
        });
        await tester.pump();

        final defaultInkPainter = tester
            .widget<CustomPaint>(
              find.byWidgetPredicate(
                (Widget w) => w is CustomPaint && w.painter is InkCanvasPainter,
              ),
            )
            .painter! as InkCanvasPainter;
        final defaultCache = defaultInkPainter.pictureCache!;
        expect(defaultCache.maxEntries, inInclusiveRange(24, 32));
        expect(defaultCache.entryCount, greaterThanOrEqualTo(1));

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        expect(defaultCache.entryCount, 0);
      },
    );
  });

  group('PDF thumbnail queue concurrency, LRU eviction & velocity deferral',
      () {
    testWidgets(
      'PdfThumbnailCache caps concurrency at 2, skips cancelled queued tiles without deadlocking subsequent waiters, preserves shared in-flight loads, and evicts LRU cleanly',
      (WidgetTester tester) async {
        final pdfStorage = InMemoryPdfStorage();
        final completers = <int, Completer<ui.Image?>>{};
        final renderedPages = <int>[];
        final createdImages = <int, ui.Image>{};

        final cache = PdfThumbnailCache(
          maxEntries: 28,
          maxConcurrentRenders: 2,
          renderer: (storage, key, isCancelled) async {
            renderedPages.add(key.pdfPageNumber);
            final completer = Completer<ui.Image?>();
            completers[key.pdfPageNumber] = completer;
            final img = await completer.future;
            if (img != null) {
              createdImages[key.pdfPageNumber] = img;
            }
            return img;
          },
        );
        addTearDown(cache.clear);

        PdfThumbnailKey keyFor(int page) => PdfThumbnailKey(
              storageIdentity: identityHashCode(pdfStorage),
              pdfDocumentId: 'doc-queue',
              pdfPageNumber: page,
              maxExtentPx: 280,
            );

        await tester.runAsync(() async {
          var cancelPage3 = false;
          var cancelPage1SubscriberA = false;

          final f1a = cache.loadAndAcquire(
            pdfStorage: pdfStorage,
            key: keyFor(1),
            isCancelled: () => cancelPage1SubscriberA,
          );
          final f1b = cache.loadAndAcquire(
            pdfStorage: pdfStorage,
            key: keyFor(1),
            isCancelled: () => false,
          );
          final f2 = cache.loadAndAcquire(
            pdfStorage: pdfStorage,
            key: keyFor(2),
            isCancelled: () => false,
          );
          final f3 = cache.loadAndAcquire(
            pdfStorage: pdfStorage,
            key: keyFor(3),
            isCancelled: () => cancelPage3,
          );
          final f4 = cache.loadAndAcquire(
            pdfStorage: pdfStorage,
            key: keyFor(4),
            isCancelled: () => false,
          );

          await Future<void>.delayed(Duration.zero);

          // Strictly capped at maxConcurrentRenders = 2, pages 3 & 4 queued.
          expect(cache.activeRenderCount, 2);
          expect(cache.queuedWaiterCount, 2);
          expect(renderedPages, equals(<int>[1, 2]));

          // Cancel page 3 while queued AND cancel only first subscriber on page 1.
          cancelPage3 = true;
          cancelPage1SubscriberA = true;

          // Complete page 1 -> subscriber B must still receive handle (shared flight
          // not aborted by A), and cancelled waiter 3 must yield slot to page 4!
          completers[1]!.complete(await _createTestUiImage());
          await Future<void>.delayed(Duration.zero);
          await Future<void>.delayed(Duration.zero);

          expect(await f1a, isNull);
          final h1b = await f1b;
          expect(h1b, isNotNull);
          expect(await f3, isNull);

          // Page 3 never called render(); page 4 immediately took the freed slot.
          expect(renderedPages, equals(<int>[1, 2, 4]));
          expect(cache.activeRenderCount, 2);

          completers[2]!.complete(await _createTestUiImage());
          completers[4]!.complete(await _createTestUiImage());

          final h2 = await f2;
          final h4 = await f4;
          expect(h2, isNotNull);
          expect(h4, isNotNull);
          expect(cache.activeRenderCount, 0);

          h1b!.release();
          h2!.release();
          h4!.release();

          // Overflow beyond 28 LRU entries evicts and disposes oldest ui.Images.
          for (var p = 5; p <= 34; p++) {
            final future = cache.loadAndAcquire(
              pdfStorage: pdfStorage,
              key: keyFor(p),
              isCancelled: () => false,
            );
            await Future<void>.delayed(Duration.zero);
            completers[p]!.complete(await _createTestUiImage());
            final handle = await future;
            handle!.release();
          }

          expect(cache.cachedCount, 28);
          expect(createdImages[1]!.debugDisposed, isTrue);
          expect(createdImages[2]!.debugDisposed, isTrue);
          expect(createdImages[34]!.debugDisposed, isFalse);
        });
      },
    );

    testWidgets(
      'PdfPageThumbnail defers loading during high-velocity fling and skips transient offscreen pages',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1194, 834);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final pdfStorage = InMemoryPdfStorage();
        final nf = await _createController(pdfStorage: pdfStorage);
        addTearDown(nf.dispose);

        final renderedPages = <int>[];
        final cache = PdfThumbnailCache(
          maxEntries: 28,
          maxConcurrentRenders: 2,
          renderer: (storage, key, isCancelled) async {
            renderedPages.add(key.pdfPageNumber);
            return _createTestUiImage();
          },
        );
        addTearDown(cache.clear);

        final pdfPages = <NotePage>[
          for (var i = 0; i < 50; i++)
            NotePage(
              id: 'pdf-p-$i',
              index: i,
              pageSize: PageSize.custom,
              customWidth: 612,
              customHeight: 792,
              template: PaperTemplate.blank,
              pdfDocumentId: 'doc-50',
              pdfPageNumber: i + 1,
              layers: <NoteLayer>[
                NoteLayer(id: 'l-$i', name: 'Layer 1'),
              ],
            ),
        ];

        final nb = nf.createPdfNotebook(
          title: '50 Page PDF',
          pages: pdfPages,
        );
        final editor = EditorController(
          noteflowController: nf,
          notebookId: nb.id,
        );
        addTearDown(editor.dispose);

        await tester.runAsync(() async {
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.buildTheme(AppThemeMode.lightPaper),
              home: PageGridOverlay(
                noteflowController: nf,
                editorController: editor,
                pdfStorage: pdfStorage,
                pdfThumbnailCache: cache,
                onClose: () {},
              ),
            ),
          );
          await tester.pump(const Duration(milliseconds: 50));
          await tester.pump(const Duration(milliseconds: 50));
        });
        await tester.pump();

        final initialRenderCount = renderedPages.length;
        expect(initialRenderCount, greaterThan(0));
        expect(initialRenderCount, lessThan(24));
        renderedPages.clear();

        // Fling fast down the 50-page grid: middle pages swept past at high
        // velocity must be deferred and skipped when scrolled offscreen.
        await tester.runAsync(() async {
          await tester.fling(
            find.byType(GridView),
            const Offset(0, -2400),
            4500,
          );
          await tester.pump(const Duration(milliseconds: 16));
          await tester.pump(const Duration(milliseconds: 16));
          // While fling is moving fast, transient pages defer rendering.
          expect(renderedPages.length, lessThan(12));

          // Let fling settle completely and flush async image creation.
          await tester.pumpAndSettle();
          await Future<void>.delayed(const Duration(milliseconds: 30));
        });
        await tester.pump();

        // Settled visible/warm pages loaded, while skipped middle pages did not
        // exhaustively render all 50 pages.
        expect(renderedPages, isNotEmpty);
        expect(renderedPages.length, lessThan(36));
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'PdfPageThumbnail explicit deferLoading notifier withholds load until settled and cancels cleanly if disposed while deferred',
      (WidgetTester tester) async {
        final pdfStorage = InMemoryPdfStorage();
        var renderCalls = 0;
        final cache = PdfThumbnailCache(
          maxEntries: 8,
          renderer: (storage, key, isCancelled) async {
            renderCalls++;
            return _createTestUiImage();
          },
        );
        addTearDown(cache.clear);

        final defer = ValueNotifier<bool>(true);
        addTearDown(defer.dispose);

        await tester.runAsync(() async {
          await tester.pumpWidget(
            MaterialApp(
              home: PdfPageThumbnail(
                pdfStorage: pdfStorage,
                pdfDocumentId: 'doc-defer',
                pdfPageNumber: 1,
                width: 100,
                height: 140,
                cache: cache,
                deferLoading: defer,
              ),
            ),
          );
          await tester.pump(const Duration(milliseconds: 30));
          expect(renderCalls, 0);

          // Dispose while still deferred -> never triggers render.
          await tester.pumpWidget(const SizedBox.shrink());
          defer.value = false;
          await tester.pump(const Duration(milliseconds: 30));
          expect(renderCalls, 0);

          // Mount new thumbnail deferred, then settle -> loads immediately.
          defer.value = true;
          await tester.pumpWidget(
            MaterialApp(
              home: PdfPageThumbnail(
                pdfStorage: pdfStorage,
                pdfDocumentId: 'doc-defer',
                pdfPageNumber: 2,
                width: 100,
                height: 140,
                cache: cache,
                deferLoading: defer,
              ),
            ),
          );
          await tester.pump(const Duration(milliseconds: 20));
          expect(renderCalls, 0);

          defer.value = false;
          await tester.pump();
          await Future<void>.delayed(const Duration(milliseconds: 40));
          await tester.pump();
          expect(renderCalls, 1);
          expect(find.byType(RawImage), findsOneWidget);
        });
      },
    );

    testWidgets(
      'NotebookCard inside scrollable GridView isolates cards with RepaintBoundary and cleanly bounds & disposes cover caches across fling scroll',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(800, 700);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final pdfStorage = InMemoryPdfStorage();
        final renderedCovers = <int>[];
        final thumbCache = PdfThumbnailCache(
          maxEntries: 28,
          maxConcurrentRenders: 2,
          renderer: (storage, key, isCancelled) async {
            renderedCovers.add(key.pdfPageNumber);
            return _createTestUiImage();
          },
        );
        addTearDown(thumbCache.clear);
        final coverInkCache = LayerPictureCache(maxEntries: 28);
        addTearDown(coverInkCache.dispose);

        final notebooks = <Notebook>[
          for (var i = 0; i < 40; i++)
            Notebook(
              id: 'lib-nb-$i',
              title: 'Deck $i',
              coverColorValue: 0xFF335577,
              createdAt: DateTime.utc(2026),
              updatedAt: DateTime.utc(2026),
              pages: <NotePage>[
                NotePage(
                  id: 'p-$i',
                  index: 0,
                  pdfDocumentId: 'doc-lib',
                  pdfPageNumber: i + 1,
                  layers: <NoteLayer>[
                    NoteLayer(
                      id: 'l-1',
                      name: 'Layer 1',
                      strokes: <Stroke>[_makeStroke('s-$i', index: i)],
                    ),
                  ],
                ),
              ],
            ),
        ];

        await tester.runAsync(() async {
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.buildTheme(AppThemeMode.lightPaper),
              home: Scaffold(
                body: GridView.builder(
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 340,
                    mainAxisSpacing: 16,
                    crossAxisSpacing: 16,
                    mainAxisExtent: 224,
                  ),
                  itemCount: notebooks.length,
                  itemBuilder: (BuildContext context, int index) {
                    return NotebookCard(
                      notebook: notebooks[index],
                      pdfStorage: pdfStorage,
                      pdfThumbnailCache: thumbCache,
                      inkPictureCache: coverInkCache,
                      onTap: () {},
                      onTogglePin: () {},
                      onDelete: () {},
                    );
                  },
                ),
              ),
            ),
          );
          await tester.pump(const Duration(milliseconds: 50));
        });
        await tester.pump();

        expect(renderedCovers.length, lessThan(20));
        expect(coverInkCache.entryCount, lessThanOrEqualTo(28));

        // Every mounted NotebookCard wraps its Material in a RepaintBoundary.
        for (final element in find.byType(NotebookCard).evaluate()) {
          expect(
            find.descendant(
              of: find.byWidget(element.widget),
              matching: find.byType(RepaintBoundary),
            ),
            findsWidgets,
          );
        }

        await tester.runAsync(() async {
          await tester.fling(
            find.byType(GridView),
            const Offset(0, -1800),
            3500,
          );
          await tester.pumpAndSettle();
          await Future<void>.delayed(const Duration(milliseconds: 40));
        });
        await tester.pump();

        expect(thumbCache.cachedCount, lessThanOrEqualTo(28));
        expect(coverInkCache.entryCount, lessThanOrEqualTo(28));
        expect(tester.takeException(), isNull);
      },
    );
  });
}
