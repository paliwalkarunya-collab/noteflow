import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noteflow/app.dart';
import 'package:noteflow/core/theme/app_theme.dart';
import 'package:noteflow/core/theme/app_theme_tokens.dart';
import 'package:noteflow/features/editor/editor_controller.dart';
import 'package:noteflow/features/editor/editor_screen.dart';
import 'package:noteflow/features/editor/ink_canvas_painter.dart';
import 'package:noteflow/features/editor/page_grid_overlay.dart';
import 'package:noteflow/features/editor/pdf/pdf_thumbnail_cache.dart';
import 'package:noteflow/features/library/notebook_card.dart';
import 'package:noteflow/models/models.dart';
import 'package:noteflow/state/noteflow_controller.dart';
import 'package:noteflow/storage/in_memory_image_storage.dart';
import 'package:noteflow/storage/in_memory_pdf_storage.dart';
import 'package:noteflow/storage/in_memory_storage_backend.dart';
import 'package:noteflow/storage/notebook_repository.dart';

Future<ui.Image> _createTestImage({
  int width = 24,
  int height = 32,
  Color color = const Color(0xFFE2E8F0),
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

Stroke _makeStroke(String id, Offset a, Offset b) {
  return Stroke(
    id: id,
    toolType: StrokeToolType.pen,
    colorValue: 0xFF1C1C1E,
    baseWidth: 3.0,
    points: <StrokePoint>[
      StrokePoint(x: a.dx, y: a.dy, pressure: 0.6, timestampMs: 1),
      StrokePoint(x: b.dx, y: b.dy, pressure: 0.6, timestampMs: 10),
    ],
  );
}

Future<NoteflowController> _createController({
  InMemoryPdfStorage? pdfStorage,
  InMemoryImageStorage? imageStorage,
}) async {
  final repo = LocalNotebookRepository(backend: InMemoryStorageBackend());
  final nf = NoteflowController(
    repository: repo,
    pdfStorage: pdfStorage ?? InMemoryPdfStorage(),
    imageStorage: imageStorage ?? InMemoryImageStorage(),
  );
  await nf.initialize();
  return nf;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PDF Thumbnail Cache, Page Grid & Library Cover Previews', () {
    testWidgets(
      'PdfThumbnailCache enforces bounded LRU eviction and disposes evicted ui.Image handles cleanly',
      (WidgetTester tester) async {
        final pdfStorage = InMemoryPdfStorage();
        final createdImages = <int, ui.Image>{};
        var renderCalls = 0;

        final cache = PdfThumbnailCache(
          maxEntries: 2,
          renderer: (storage, key, isCancelled) async {
            renderCalls++;
            final img = await _createTestImage(
              color: Color(0xFF102030 + key.pdfPageNumber),
            );
            createdImages[key.pdfPageNumber] = img;
            return img;
          },
        );
        addTearDown(cache.clear);

        await tester.runAsync(() async {
          final k1 = PdfThumbnailKey(
            storageIdentity: identityHashCode(pdfStorage),
            pdfDocumentId: 'doc-1',
            pdfPageNumber: 1,
            maxExtentPx: 280,
          );
          final k2 = PdfThumbnailKey(
            storageIdentity: identityHashCode(pdfStorage),
            pdfDocumentId: 'doc-1',
            pdfPageNumber: 2,
            maxExtentPx: 280,
          );
          final k3 = PdfThumbnailKey(
            storageIdentity: identityHashCode(pdfStorage),
            pdfDocumentId: 'doc-1',
            pdfPageNumber: 3,
            maxExtentPx: 280,
          );

          final h1 = await cache.loadAndAcquire(
            pdfStorage: pdfStorage,
            key: k1,
            isCancelled: () => false,
          );
          expect(h1, isNotNull);
          expect(cache.cachedCount, 1);

          final h2 = await cache.loadAndAcquire(
            pdfStorage: pdfStorage,
            key: k2,
            isCancelled: () => false,
          );
          expect(h2, isNotNull);
          expect(cache.cachedCount, 2);

          // Touch page 1 again -> cache hit, promotes k1 so k2 becomes LRU.
          final h1Hit = await cache.loadAndAcquire(
            pdfStorage: pdfStorage,
            key: k1,
            isCancelled: () => false,
          );
          expect(h1Hit, same(h1));
          expect(renderCalls, 2);

          // Release page 2 handle so it can be cleanly disposed on eviction.
          h2!.release();

          final h3 = await cache.loadAndAcquire(
            pdfStorage: pdfStorage,
            key: k3,
            isCancelled: () => false,
          );
          expect(h3, isNotNull);
          expect(cache.cachedCount, 2);
          expect(createdImages[2]!.debugDisposed, isTrue);
          expect(createdImages[1]!.debugDisposed, isFalse);
          expect(createdImages[3]!.debugDisposed, isFalse);

          // Evict still-retained k1 by loading page 4 -> disposal defers until release.
          final k4 = PdfThumbnailKey(
            storageIdentity: identityHashCode(pdfStorage),
            pdfDocumentId: 'doc-1',
            pdfPageNumber: 4,
            maxExtentPx: 280,
          );
          final h4 = await cache.loadAndAcquire(
            pdfStorage: pdfStorage,
            key: k4,
            isCancelled: () => false,
          );
          expect(h4, isNotNull);
          expect(cache.cachedCount, 2);
          // k1 was evicted from cache map, yet stays alive while retained.
          expect(createdImages[1]!.debugDisposed, isFalse);
          h1!.release();
          expect(createdImages[1]!.debugDisposed, isFalse);
          h1Hit!.release();
          expect(createdImages[1]!.debugDisposed, isTrue);

          h3!.release();
          h4!.release();
        });
      },
    );

    testWidgets(
      'PageGridOverlay renders PDF backdrop thumbnail underneath ink & text boxes and isolates Smart PDF Dark Mode',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1194, 834);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final pdfStorage = InMemoryPdfStorage();
        final nf = await _createController(pdfStorage: pdfStorage);
        addTearDown(nf.dispose);
        nf.setThemeMode(AppThemeMode.oledDark);
        nf.setSmartPdfDarkMode(true);

        final renderedImages = <ui.Image>[];
        final cache = PdfThumbnailCache(
          maxEntries: 4,
          renderer: (storage, key, isCancelled) async {
            final img = await _createTestImage(width: 30, height: 40);
            renderedImages.add(img);
            return img;
          },
        );
        addTearDown(cache.clear);

        final pdfPage = NotePage(
          id: 'pdf-grid-p1',
          index: 0,
          pageSize: PageSize.custom,
          customWidth: 612,
          customHeight: 792,
          template: PaperTemplate.blank,
          pdfDocumentId: 'doc-grid-1',
          pdfPageNumber: 1,
          textBoxes: <PageTextBox>[
            PageTextBox(
              id: 'tb-pdf-1',
              text: 'PDF Note Label',
              x: 40,
              y: 60,
            ),
          ],
          layers: <NoteLayer>[
            NoteLayer(
              id: 'l-1',
              name: 'Layer 1',
              strokes: <Stroke>[
                _makeStroke('s-1', const Offset(30, 30), const Offset(120, 90)),
              ],
            ),
          ],
        );

        final nb = nf.createPdfNotebook(
          title: 'Lecture Slides',
          pages: <NotePage>[pdfPage],
        );
        final editor = EditorController(
          noteflowController: nf,
          notebookId: nb.id,
        );
        addTearDown(editor.dispose);

        await tester.runAsync(() async {
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.buildTheme(AppThemeMode.oledDark),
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

        expect(tester.takeException(), isNull);
        expect(find.byType(PdfPageThumbnail), findsOneWidget);
        expect(find.byType(RawImage), findsOneWidget);
        expect(find.text('PDF 1'), findsOneWidget);
        expect(find.text('PDF Note Label'), findsOneWidget);
        expect(renderedImages, hasLength(1));

        // PdfPageThumbnail sits below InkCanvasPainter inside the card's Stack,
        // and ColorFiltered wraps ONLY the PDF RawImage (not InkCanvasPainter).
        final pageStack = tester.widget<Stack>(
          find
              .descendant(
                of: find.byKey(ValueKey<String>('grid-page-${pdfPage.id}')),
                matching: find.byType(Stack),
              )
              .at(1),
        );
        expect(pageStack.children[1], isA<PdfPageThumbnail>());

        expect(
          find.ancestor(
            of: find.byType(RawImage),
            matching: find.byType(ColorFiltered),
          ),
          findsOneWidget,
        );
        final inkFinder = find.byWidgetPredicate(
          (Widget w) => w is CustomPaint && w.painter is InkCanvasPainter,
        );
        expect(
          find.ancestor(
            of: inkFinder,
            matching: find.byType(ColorFiltered),
          ),
          findsNothing,
        );
      },
    );

    testWidgets(
      'NotebookCard renders Page 1 PDF cover thumbnail preview cleanly without overflow',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(320, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final pdfStorage = InMemoryPdfStorage();
        final nf = await _createController(pdfStorage: pdfStorage);
        addTearDown(nf.dispose);

        final cache = PdfThumbnailCache(
          maxEntries: 4,
          renderer: (storage, key, isCancelled) async {
            return _createTestImage(width: 24, height: 32);
          },
        );
        addTearDown(cache.clear);

        final nb = nf.createPdfNotebook(
          title: 'Organic Chemistry PDF Deck',
          pages: <NotePage>[
            NotePage(
              id: 'cover-pdf-p1',
              index: 0,
              pageSize: PageSize.custom,
              customWidth: 612,
              customHeight: 792,
              pdfDocumentId: 'doc-cover',
              pdfPageNumber: 1,
              layers: <NoteLayer>[
                NoteLayer(id: 'l-1', name: 'Layer 1'),
              ],
            ),
          ],
        );

        await tester.runAsync(() async {
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.buildTheme(AppThemeMode.lightPaper),
              home: Scaffold(
                body: SizedBox(
                  width: 290,
                  height: 224,
                  child: NotebookCard(
                    notebook: nb,
                    pdfStorage: pdfStorage,
                    pdfThumbnailCache: cache,
                    onTap: () {},
                    onTogglePin: () {},
                    onDelete: () {},
                  ),
                ),
              ),
            ),
          );
          await tester.pump(const Duration(milliseconds: 50));
          await tester.pump(const Duration(milliseconds: 50));
        });
        await tester.pump();

        expect(tester.takeException(), isNull);
        expect(
          find.byKey(ValueKey<String>('notebook-pdf-cover-preview-${nb.id}')),
          findsOneWidget,
        );
        expect(find.byType(PdfPageThumbnail), findsOneWidget);
        expect(find.byType(RawImage), findsOneWidget);
      },
    );
  });

  group('Lasso Copy-to-Clipboard, Paste, and Movable Strokes + TextBoxes', () {
    test(
      'copySelection stores strokes & text boxes without mutating page; paste selects new items; move coalesces into 1 Undo step',
      () async {
        final nf = await _createController();
        addTearDown(nf.dispose);

        final nb = nf.notebooks.first;
        final p1 = nb.pages.first.copyWith(
          textBoxes: <PageTextBox>[
            PageTextBox(
              id: 'tb-orig',
              text: 'Formula',
              x: 110,
              y: 160,
              width: 140,
            ),
          ],
          layers: <NoteLayer>[
            NoteLayer(
              id: nb.pages.first.layers.first.id,
              name: 'Layer 1',
              strokes: <Stroke>[
                _makeStroke(
                  's-orig',
                  const Offset(100, 100),
                  const Offset(180, 130),
                ),
              ],
            ),
          ],
        );
        final p2 = NotePage(
          id: 'p-2',
          index: 1,
          layers: <NoteLayer>[NoteLayer(id: 'l-p2', name: 'Layer 1')],
        );
        nf.updateNotebook(nb.copyWith(pages: <NotePage>[p1, p2]));

        final editor = EditorController(
          noteflowController: nf,
          notebookId: nb.id,
        );
        addTearDown(editor.dispose);

        editor.selectLassoTool();
        editor.selectByLassoPolygon(const <Offset>[
          Offset(80, 80),
          Offset(280, 80),
          Offset(280, 240),
          Offset(80, 240),
        ]);
        expect(editor.lassoSelection, isNotNull);
        expect(editor.lassoSelection!.strokeIds, contains('s-orig'));
        expect(editor.lassoSelection!.textBoxIds, contains('tb-orig'));

        // Copy must NOT auto-paste on Page 1.
        expect(editor.copySelection(), isTrue);
        expect(editor.hasLassoClipboard, isTrue);
        expect(editor.pages[0].layers.first.strokes, hasLength(1));
        expect(editor.pages[0].textBoxes, hasLength(1));

        // Paste onto Page 2 -> creates fresh copies inside active lasso selection.
        editor.selectPage(1);
        expect(editor.lassoSelection, isNull);
        expect(
          editor.pasteLassoClipboard(targetCenter: const Offset(300, 400)),
          isTrue,
        );
        expect(editor.isLassoMode, isTrue);
        expect(editor.lassoSelection, isNotNull);
        expect(editor.pages[1].layers.first.strokes, hasLength(1));
        expect(editor.pages[1].textBoxes, hasLength(1));
        final pastedStroke = editor.pages[1].layers.first.strokes.single;
        final pastedBox = editor.pages[1].textBoxes.single;
        expect(pastedStroke.id, isNot('s-orig'));
        expect(pastedBox.id, isNot('tb-orig'));
        expect(editor.lassoSelection!.strokeIds, contains(pastedStroke.id));
        expect(editor.lassoSelection!.textBoxIds, contains(pastedBox.id));

        final pastedStrokeStartX = pastedStroke.points.first.x;
        final pastedBoxStartX = pastedBox.x;
        final pastedBoxStartY = pastedBox.y;

        // Two drag moves in the same selection session coalesce into 1 Undo command.
        expect(editor.moveSelectionBy(const Offset(35, 20)), isTrue);
        expect(editor.moveSelectionBy(const Offset(15, 10)), isTrue);

        final movedStroke = editor.pages[1].layers.first.strokes.single;
        final movedBox = editor.pages[1].textBoxes.single;
        expect(movedStroke.points.first.x, closeTo(pastedStrokeStartX + 50, 0.1));
        expect(movedBox.x, closeTo(pastedBoxStartX + 50, 0.1));
        expect(movedBox.y, closeTo(pastedBoxStartY + 30, 0.1));

        // Tap outside clears lasso selection cleanly, preserving moved items.
        editor.clearLassoSelection();
        expect(editor.lassoSelection, isNull);
        expect(editor.pages[1].textBoxes.single.x, closeTo(pastedBoxStartX + 50, 0.1));

        // First Undo reverts the entire coalesced move in 1 step.
        editor.undo();
        expect(
          editor.pages[1].layers.first.strokes.single.points.first.x,
          closeTo(pastedStrokeStartX, 0.1),
        );
        expect(editor.pages[1].textBoxes.single.x, closeTo(pastedBoxStartX, 0.1));
        expect(editor.pages[1].textBoxes.single.y, closeTo(pastedBoxStartY, 0.1));

        // Second Undo removes the pasted items cleanly.
        editor.undo();
        expect(editor.pages[1].layers.first.strokes, isEmpty);
        expect(editor.pages[1].textBoxes, isEmpty);
      },
    );

    testWidgets(
      'EditorScreen UI: Copy does not auto-paste, Paste on Page 2 keeps items selected, finger drag moves strokes & text boxes even with Apple Pencil Only ON, tap outside commits & Undo works',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1194, 834);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final nf = await _createController();
        addTearDown(nf.dispose);
        nf.setApplePencilOnly(true);

        final nb = nf.notebooks.first;
        final p1 = nb.pages.first.copyWith(
          textBoxes: <PageTextBox>[
            PageTextBox(
              id: 'tb-ui-1',
              text: 'Move Me Together',
              x: 160,
              y: 190,
              width: 180,
            ),
          ],
          layers: <NoteLayer>[
            NoteLayer(
              id: nb.pages.first.layers.first.id,
              name: 'Layer 1',
              strokes: <Stroke>[
                _makeStroke(
                  's-ui-1',
                  const Offset(160, 150),
                  const Offset(260, 170),
                ),
              ],
            ),
          ],
        );
        final p2 = NotePage(
          id: 'page-ui-2',
          index: 1,
          layers: <NoteLayer>[NoteLayer(id: 'l-ui-2', name: 'Layer 1')],
        );
        nf.updateNotebook(nb.copyWith(pages: <NotePage>[p1, p2]));

        await tester.pumpWidget(
          NoteFlowApp(key: UniqueKey(), controller: nf),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text(nb.title));
        await tester.pumpAndSettle();
        expect(find.byType(EditorScreen), findsOneWidget);

        // Select Lasso and circle both the stroke and text box with stylus.
        await tester.tap(find.byTooltip('Lasso'));
        await tester.pumpAndSettle();

        final boxScreenRect = tester.getRect(
          find.byKey(const ValueKey<String>('page-textbox-tb-ui-1')),
        );
        final loopTopLeft = boxScreenRect.topLeft - const Offset(50, 140);
        final loopBottomRight = boxScreenRect.bottomRight + const Offset(50, 40);
        final lasso = await tester.startGesture(
          loopTopLeft,
          kind: PointerDeviceKind.stylus,
          pointer: 501,
        );
        await lasso.moveTo(Offset(loopBottomRight.dx, loopTopLeft.dy));
        await lasso.moveTo(loopBottomRight);
        await lasso.moveTo(Offset(loopTopLeft.dx, loopBottomRight.dy));
        await lasso.moveTo(loopTopLeft);
        await lasso.up();
        await tester.pumpAndSettle();

        // Tap Copy in lasso action pill -> confirms copy without duplicating on Page 1.
        expect(find.byKey(const ValueKey<String>('lasso-copy-button')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey<String>('lasso-copy-button')));
        await tester.pumpAndSettle();
        expect(find.text('Copied to clipboard'), findsOneWidget);
        expect(nf.findNotebook(nb.id)!.pages[0].layers.first.strokes, hasLength(1));
        expect(nf.findNotebook(nb.id)!.pages[0].textBoxes, hasLength(1));

        // Switch to Page 2 via Page Grid.
        await tester.tap(find.byTooltip('Page Grid'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey<String>('grid-page-${p2.id}')));
        await tester.pumpAndSettle();

        // Tap Paste pill on Page 2.
        expect(
          find.byKey(const ValueKey<String>('canvas-paste-selection-pill')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey<String>('canvas-paste-selection-pill')),
        );
        await tester.pumpAndSettle();

        final page2AfterPaste = nf.findNotebook(nb.id)!.pages[1];
        expect(page2AfterPaste.layers.first.strokes, hasLength(1));
        expect(page2AfterPaste.textBoxes, hasLength(1));
        expect(find.byTooltip('Delete selection'), findsOneWidget);

        final initialPastedStrokeX =
            page2AfterPaste.layers.first.strokes.single.points.first.x;
        final initialPastedBox = page2AfterPaste.textBoxes.single;
        final pastedBoxFinder = find.byKey(
          ValueKey<String>('page-textbox-${initialPastedBox.id}'),
        );
        expect(pastedBoxFinder, findsOneWidget);

        final iv = tester.widget<InteractiveViewer>(find.byType(InteractiveViewer));
        final tc = iv.transformationController!;
        final matrixBeforeDrag = Matrix4.copy(tc.value);

        // Drag with FINGER (touch) starting directly on top of the pasted TextBox!
        // InteractiveViewer must stay locked (no pan) and BOTH stroke & TextBox must translate.
        final boxCenter = tester.getCenter(pastedBoxFinder);
        final fingerDrag = await tester.startGesture(
          boxCenter,
          kind: PointerDeviceKind.touch,
          pointer: 502,
        );
        await fingerDrag.moveBy(const Offset(90, 50));
        await tester.pump();

        // Real-time preview moves the TextBox widget BEFORE pointer up!
        final midDragBoxCenter = tester.getCenter(pastedBoxFinder);
        expect(midDragBoxCenter.dx, greaterThan(boxCenter.dx + 40));
        expect(midDragBoxCenter.dy, greaterThan(boxCenter.dy + 20));
        expect(
          tc.value.storage[13],
          closeTo(matrixBeforeDrag.storage[13], 0.5),
          reason: 'InteractiveViewer must not pan when dragging inside active lasso box',
        );

        await fingerDrag.up();
        await tester.pumpAndSettle();

        final page2AfterMove = nf.findNotebook(nb.id)!.pages[1];
        expect(
          page2AfterMove.layers.first.strokes.single.points.first.x,
          greaterThan(initialPastedStrokeX + 35),
        );
        expect(
          page2AfterMove.textBoxes.single.x,
          greaterThan(initialPastedBox.x + 35),
        );
        expect(
          page2AfterMove.textBoxes.single.y,
          greaterThan(initialPastedBox.y + 15),
        );

        // Tap outside the active lasso box -> clears selection cleanly.
        final page2Rect = tester.getRect(
          find.byKey(ValueKey<String>('page-surface-${p2.id}')),
        );
        await tester.tapAt(page2Rect.topLeft + const Offset(20, 20));
        await tester.pumpAndSettle();
        expect(find.byTooltip('Delete selection'), findsNothing);

        // Undo reverts the moved stroke + moved text box together in 1 step.
        await tester.tap(find.byTooltip('Undo'));
        await tester.pumpAndSettle();
        final page2AfterUndo = nf.findNotebook(nb.id)!.pages[1];
        expect(
          page2AfterUndo.layers.first.strokes.single.points.first.x,
          closeTo(initialPastedStrokeX, 0.1),
        );
        expect(page2AfterUndo.textBoxes.single.x, closeTo(initialPastedBox.x, 0.1));
        expect(page2AfterUndo.textBoxes.single.y, closeTo(initialPastedBox.y, 0.1));
      },
    );
  });
}
