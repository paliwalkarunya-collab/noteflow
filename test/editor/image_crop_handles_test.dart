import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noteflow/core/theme/app_theme.dart';
import 'package:noteflow/core/theme/app_theme_tokens.dart';
import 'package:noteflow/features/editor/editor_screen.dart';
import 'package:noteflow/features/editor/media/image_crop_dialog.dart';
import 'package:noteflow/models/models.dart';
import 'package:noteflow/state/noteflow_controller.dart';
import 'package:noteflow/storage/in_memory_image_storage.dart';
import 'package:noteflow/storage/in_memory_storage_backend.dart';
import 'package:noteflow/storage/notebook_repository.dart';

// Valid 1x1 transparent PNG.
final Uint8List _kSamplePngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

class _CountingNoteflowController extends NoteflowController {
  _CountingNoteflowController({
    required super.repository,
    super.imageStorage,
  });

  int updateNotebookCalls = 0;

  @override
  void updateNotebook(Notebook updated) {
    updateNotebookCalls++;
    super.updateNotebook(updated);
  }
}

void main() {
  testWidgets(
    'all 8 crop handles respond on first drag across touch, stylus, and mouse',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(900, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const handleDeltas = <CropDragTarget, Offset>{
        CropDragTarget.topLeft: Offset(30, 24),
        CropDragTarget.topRight: Offset(-30, 24),
        CropDragTarget.bottomLeft: Offset(30, -24),
        CropDragTarget.bottomRight: Offset(-30, -24),
        CropDragTarget.top: Offset(0, 28),
        CropDragTarget.bottom: Offset(0, -28),
        CropDragTarget.left: Offset(28, 0),
        CropDragTarget.right: Offset(-28, 0),
      };

      for (final kind in const <PointerDeviceKind>[
        PointerDeviceKind.touch,
        PointerDeviceKind.stylus,
        PointerDeviceKind.mouse,
      ]) {
        for (final entry in handleDeltas.entries) {
          final target = entry.key;
          final delta = entry.value;
          final cropNotifier = ValueNotifier<Rect>(
            const Rect.fromLTRB(0, 0, 1, 1),
          );
          addTearDown(cropNotifier.dispose);

          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.buildTheme(AppThemeMode.lightPaper),
              home: Scaffold(
                body: Center(
                  child: SizedBox(
                    width: 360,
                    height: 280,
                    child: ImageCropInteractiveOverlay(
                      image: Image.memory(_kSamplePngBytes, fit: BoxFit.fill),
                      imagePixelSize: const Size(400, 300),
                      cropListenable: cropNotifier,
                      onCropChanged: (Rect next) => cropNotifier.value = next,
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final handleFinder = find.byKey(
            ValueKey<String>('crop-handle-${target.name}'),
          );
          expect(handleFinder, findsOneWidget);
          final handleRect = tester.getRect(handleFinder);
          expect(handleRect.width, greaterThanOrEqualTo(44.0));
          expect(handleRect.height, greaterThanOrEqualTo(44.0));

          final start = handleRect.center;
          final g = await tester.startGesture(
            start,
            kind: kind,
            pointer: 500 + target.index + kind.index * 20,
          );
          await g.moveBy(delta);
          await g.up();
          await tester.pump();

          final crop = cropNotifier.value;
          expect(
            crop,
            isNot(equals(const Rect.fromLTRB(0, 0, 1, 1))),
            reason: 'Handle $target did not respond on first $kind drag',
          );
          switch (target) {
            case CropDragTarget.topLeft:
              expect(crop.left, greaterThan(0.05));
              expect(crop.top, greaterThan(0.05));
            case CropDragTarget.topRight:
              expect(crop.right, lessThan(0.95));
              expect(crop.top, greaterThan(0.05));
            case CropDragTarget.bottomLeft:
              expect(crop.left, greaterThan(0.05));
              expect(crop.bottom, lessThan(0.95));
            case CropDragTarget.bottomRight:
              expect(crop.right, lessThan(0.95));
              expect(crop.bottom, lessThan(0.95));
            case CropDragTarget.top:
              expect(crop.top, greaterThan(0.05));
            case CropDragTarget.bottom:
              expect(crop.bottom, lessThan(0.95));
            case CropDragTarget.left:
              expect(crop.left, greaterThan(0.05));
            case CropDragTarget.right:
              expect(crop.right, lessThan(0.95));
            case CropDragTarget.none:
            case CropDragTarget.move:
              break;
          }
        }
      }
    },
  );

  testWidgets(
    'outer quadrant of 44x44 handle outside image rect wins immediately over SingleChildScrollView',
    (WidgetTester tester) async {
      final scrollController = ScrollController();
      addTearDown(scrollController.dispose);
      final cropNotifier = ValueNotifier<Rect>(const Rect.fromLTRB(0, 0, 1, 1));
      addTearDown(cropNotifier.dispose);
      final dragging = ValueNotifier<bool>(false);
      addTearDown(dragging.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.buildTheme(AppThemeMode.lightPaper),
          home: Scaffold(
            body: ValueListenableBuilder<bool>(
              valueListenable: dragging,
              builder: (BuildContext _, bool isDragging, Widget? child) {
                return SingleChildScrollView(
                  controller: scrollController,
                  physics: isDragging
                      ? const NeverScrollableScrollPhysics()
                      : null,
                  child: child,
                );
              },
              child: Column(
                children: <Widget>[
                  SizedBox(
                    width: 340,
                    height: 260,
                    child: ImageCropInteractiveOverlay(
                      image: Image.memory(_kSamplePngBytes, fit: BoxFit.fill),
                      imagePixelSize: const Size(400, 300),
                      cropListenable: cropNotifier,
                      onCropChanged: (Rect next) => cropNotifier.value = next,
                      onDragActiveChanged: (bool v) => dragging.value = v,
                    ),
                  ),
                  const SizedBox(height: 1200),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Grab the outer top-left portion of the 44x44 handle (strictly outside the image rect).
      final handleRect = tester.getRect(
        find.byKey(const ValueKey<String>('crop-handle-topLeft')),
      );
      final outerGrab = handleRect.topLeft + const Offset(3, 3);
      final g = await tester.startGesture(
        outerGrab,
        kind: PointerDeviceKind.touch,
        pointer: 77,
      );
      // Small drag (< kTouchSlop = 18px) should still move immediately!
      await g.moveBy(const Offset(10, 12));
      await tester.pump();
      expect(scrollController.offset, 0.0);
      expect(cropNotifier.value.left, greaterThan(0.02));
      expect(cropNotifier.value.top, greaterThan(0.02));

      // Cancel resets cleanly so next drag responds on the first try.
      await g.cancel();
      await tester.pump();
      expect(dragging.value, isFalse);

      final beforeSecond = cropNotifier.value;
      final g2 = await tester.startGesture(
        tester.getRect(
          find.byKey(const ValueKey<String>('crop-handle-bottomRight')),
        ).bottomRight -
            const Offset(3, 3),
        kind: PointerDeviceKind.touch,
        pointer: 78,
      );
      await g2.moveBy(const Offset(-16, -14));
      await g2.up();
      await tester.pump();
      expect(cropNotifier.value.right, lessThan(beforeSecond.right));
      expect(cropNotifier.value.bottom, lessThan(beforeSecond.bottom));
    },
  );

  testWidgets(
    'handles keep >=44x44 screen-space hit targets and track accurately at 0.5x, 1.0x, and 2.5x zoom including near screen edge',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      for (final scale in const <double>[0.5, 1.0, 2.5]) {
        final cropNotifier = ValueNotifier<Rect>(
          const Rect.fromLTRB(0, 0, 1, 1),
        );
        addTearDown(cropNotifier.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.buildTheme(AppThemeMode.lightPaper),
            home: Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: Transform.scale(
                  scale: scale,
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: 400,
                    height: 300,
                    child: ImageCropInteractiveOverlay(
                      image: Image.memory(_kSamplePngBytes, fit: BoxFit.fill),
                      imagePixelSize: const Size(400, 300),
                      cropListenable: cropNotifier,
                      zoomScale: scale,
                      onCropChanged: (Rect next) => cropNotifier.value = next,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final tlRect = tester.getRect(
          find.byKey(const ValueKey<String>('crop-handle-topLeft')),
        );
        // Rendered screen-space hit box stays >= 44x44 at every zoom level.
        expect(tlRect.width, closeTo(44.0, 0.5));
        expect(tlRect.height, closeTo(44.0, 0.5));
        // Unclipped even when aligned at top-left screen edge (0, 0).
        expect(tlRect.left, greaterThanOrEqualTo(0.0));
        expect(tlRect.top, greaterThanOrEqualTo(0.0));

        // Grab outer corner and drag inward by 20 screen px and assert exact delta tracking.
        final imageRect = tester.getRect(find.byType(Image));
        final g = await tester.startGesture(
          tlRect.topLeft + const Offset(2, 2),
          kind: PointerDeviceKind.touch,
          pointer: 800 + (scale * 10).round(),
        );
        await g.moveBy(const Offset(20, 20));
        await g.up();
        await tester.pump();
        expect(
          cropNotifier.value.left,
          closeTo(20.0 / imageRect.width, 0.01),
          reason: 'Inaccurate horizontal tracking at ${scale}x zoom',
        );
        expect(
          cropNotifier.value.top,
          closeTo(20.0 / imageRect.height, 0.01),
          reason: 'Inaccurate vertical tracking at ${scale}x zoom',
        );
      }
    },
  );

  testWidgets(
    'ponytail-review regressions: aspect-locked vertical corner drags, Reset/preset mid-drag cancellation, small container unclipped bounds, and real EditorScreen Crop pill flow',
    (WidgetTester tester) async {
      // 1. Aspect-locked vertical corner drag moves both axes on wide, tall, and standard images.
      for (final imgSize in const <Size>[
        Size(1600, 400),
        Size(400, 1600),
        Size(400, 300),
      ]) {
        for (final preset in const <CropAspectPreset>[
          CropAspectPreset.square,
          CropAspectPreset.ratio4x3,
          CropAspectPreset.ratio16x9,
        ]) {
          final initial = computeAspectLockedCropRect(
            current: const Rect.fromLTRB(0, 0, 1, 1),
            aspectRatio: preset.aspectRatio,
            imagePixelSize: imgSize,
          );
          final cropNotifier = ValueNotifier<Rect>(initial);
          addTearDown(cropNotifier.dispose);

          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.buildTheme(AppThemeMode.lightPaper),
              home: Scaffold(
                body: Center(
                  child: SizedBox(
                    width: 400,
                    height: 320,
                    child: ImageCropInteractiveOverlay(
                      image: Image.memory(_kSamplePngBytes, fit: BoxFit.fill),
                      imagePixelSize: imgSize,
                      aspectRatio: preset.aspectRatio,
                      cropListenable: cropNotifier,
                      onCropChanged: (Rect next) => cropNotifier.value = next,
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final brRect = tester.getRect(
            find.byKey(const ValueKey<String>('crop-handle-bottomRight')),
          );
          final g = await tester.startGesture(
            brRect.center,
            kind: PointerDeviceKind.touch,
            pointer: 950,
          );
          // Drag straight UP only (zero dx!).
          await g.moveBy(const Offset(0, -40));
          await g.up();
          await tester.pump();

          expect(
            cropNotifier.value.bottom,
            lessThan(initial.bottom),
            reason: 'Vertical corner drag ignored for $imgSize / ${preset.label}',
          );
          expect(
            cropNotifier.value.right,
            lessThan(initial.right),
            reason: 'Aspect ratio did not shrink width for $imgSize / ${preset.label}',
          );
        }
      }

      // 2. Small container (60x60 at 1.0x and 100x100 at 0.5x) keeps handle boxes inside bounds.
      for (final spec in const <({Size box, double scale})>[
        (box: Size(60, 60), scale: 1.0),
        (box: Size(100, 100), scale: 0.5),
      ]) {
        final cropNotifier = ValueNotifier<Rect>(const Rect.fromLTRB(0, 0, 1, 1));
        addTearDown(cropNotifier.dispose);
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.buildTheme(AppThemeMode.lightPaper),
            home: Scaffold(
              body: Center(
                child: Transform.scale(
                  scale: spec.scale,
                  child: SizedBox(
                    width: spec.box.width,
                    height: spec.box.height,
                    child: ImageCropInteractiveOverlay(
                      image: Image.memory(_kSamplePngBytes, fit: BoxFit.fill),
                      imagePixelSize: const Size(100, 100),
                      zoomScale: spec.scale,
                      cropListenable: cropNotifier,
                      onCropChanged: (Rect next) => cropNotifier.value = next,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final overlayRect = tester.getRect(
          find.descendant(
            of: find.byType(ImageCropInteractiveOverlay),
            matching: find.byType(RawGestureDetector),
          ),
        );
        final brRect = tester.getRect(
          find.byKey(const ValueKey<String>('crop-handle-bottomRight')),
        );
        expect(brRect.right, lessThanOrEqualTo(overlayRect.right + 0.1));
        expect(brRect.bottom, lessThanOrEqualTo(overlayRect.bottom + 0.1));
        final g = await tester.startGesture(
          brRect.bottomRight - const Offset(2, 2),
          kind: PointerDeviceKind.touch,
          pointer: 960,
        );
        await g.moveBy(const Offset(-12, -12));
        await g.up();
        await tester.pump();
        expect(cropNotifier.value.right, lessThan(1.0));
      }

      // 3. Real EditorScreen Crop pill flow + Reset mid-drag must NOT snap back.
      tester.view.physicalSize = const Size(1194, 834);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final imageStorage = InMemoryImageStorage();
      await imageStorage.saveImageBytes('img-ref-pill', _kSamplePngBytes);
      final repo = LocalNotebookRepository(backend: InMemoryStorageBackend());
      final nf = _CountingNoteflowController(
        repository: repo,
        imageStorage: imageStorage,
      );
      await nf.initialize();
      addTearDown(nf.dispose);

      final nb = nf.notebooks.single;
      final seededImage = PageImage(
        id: 'img-pill',
        imageRefId: 'img-ref-pill',
        x: 100,
        y: 120,
        width: 240,
        height: 180,
      );
      nf.updateNotebook(
        nb.copyWith(
          pages: <NotePage>[
            nb.pages.single.copyWith(images: <PageImage>[seededImage]),
          ],
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.buildTheme(AppThemeMode.lightPaper),
          home: EditorScreen(controller: nf, notebookId: nb.id),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Text & Paste'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey<String>('page-image-img-pill')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey<String>('image-crop-img-pill')));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
      expect(find.byType(ImageCropInteractiveOverlay), findsOneWidget);

      final updatesBefore = nf.updateNotebookCalls;
      final tlRect = tester.getRect(
        find.byKey(const ValueKey<String>('crop-handle-topLeft')),
      );
      final finger1 = await tester.startGesture(
        tlRect.center,
        kind: PointerDeviceKind.touch,
        pointer: 970,
      );
      await finger1.moveBy(const Offset(60, 48));
      await tester.pump();
      // Tap Reset with a second touch while finger1 is still held down.
      await tester.tap(find.text('Reset'));
      await tester.pump();
      // Small jitter on finger1 MUST NOT snap back to the pre-Reset drag!
      await finger1.moveBy(const Offset(2, 2));
      await finger1.up();
      await tester.pump();
      expect(nf.updateNotebookCalls, updatesBefore);

      // Apply after Reset keeps full image (0,0,1,1) cleanly.
      await tester.tap(find.byKey(const ValueKey<String>('crop-apply-button')));
      await tester.pumpAndSettle();
      expect(nf.updateNotebookCalls, updatesBefore + 1);
      final saved = nf.findNotebook(nb.id)!.pages.single.images.single;
      expect(saved.cropLeft, closeTo(0.0, 1e-6));
      expect(saved.cropTop, closeTo(0.0, 1e-6));
    },
  );

  testWidgets(
    'crop dialog keeps draft local during rebuilds, commits once on Apply, and rolls back on Cancel',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1194, 834);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final imageStorage = InMemoryImageStorage();
      await imageStorage.saveImageBytes('img-ref-1', _kSamplePngBytes);
      final repo = LocalNotebookRepository(backend: InMemoryStorageBackend());
      final nf = _CountingNoteflowController(
        repository: repo,
        imageStorage: imageStorage,
      );
      await nf.initialize();
      addTearDown(nf.dispose);

      final nb = nf.notebooks.single;
      final seededImage = PageImage(
        id: 'img-1',
        imageRefId: 'img-ref-1',
        x: 80,
        y: 80,
        width: 240,
        height: 180,
      );
      nf.updateNotebook(
        nb.copyWith(
          pages: <NotePage>[
            nb.pages.single.copyWith(images: <PageImage>[seededImage]),
          ],
        ),
      );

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

      // Open crop dialog via showImageCropDialog with a parent rebuild mid-drag.
      final editorContext = tester.element(find.byType(EditorScreen));
      final updatesBeforeCrop = nf.updateNotebookCalls;

      Rect? dialogResult;
      final dialogFuture = showImageCropDialog(
        editorContext,
        imageBytes: _kSamplePngBytes,
        initialCrop: seededImage.normalizedCropRect,
        knownPixelSize: const Size(400, 300),
      ).then((Rect? value) => dialogResult = value);
      await tester.pumpAndSettle();

      final tlRect = tester.getRect(
        find.byKey(const ValueKey<String>('crop-handle-topLeft')),
      );
      final g = await tester.startGesture(
        tlRect.topLeft + const Offset(2, 2),
        kind: PointerDeviceKind.touch,
        pointer: 910,
      );
      await g.moveBy(const Offset(40, 30));
      await tester.pump();

      // Trigger an unrelated controller notification / rebuild mid-drag.
      nf.notifyWritingActivity();
      nf.updateNotebook(nf.findNotebook(nb.id)!.copyWith(title: 'Mid-Drag Title'));
      await tester.pump();
      // Finish drag AFTER rebuild; state must NOT have reset.
      await g.moveBy(const Offset(20, 15));
      await g.up();
      await tester.pumpAndSettle();
      // Only the unrelated title update ran during the drag.
      expect(nf.updateNotebookCalls, updatesBeforeCrop + 1);

      // Apply returns the full accumulated crop rect.
      await tester.tap(find.byKey(const ValueKey<String>('crop-apply-button')));
      await tester.pumpAndSettle();
      await dialogFuture;
      expect(dialogResult, isNotNull);
      expect(dialogResult!.left, greaterThan(0.1));
      expect(dialogResult!.top, greaterThan(0.1));

      // Cancel returns null with zero mutations.
      final cancelFuture = showImageCropDialog(
        editorContext,
        imageBytes: _kSamplePngBytes,
        initialCrop: seededImage.normalizedCropRect,
        knownPixelSize: const Size(400, 300),
      );
      await tester.pumpAndSettle();
      final brRect = tester.getRect(
        find.byKey(const ValueKey<String>('crop-handle-bottomRight')),
      );
      final gCancel = await tester.startGesture(
        brRect.center,
        kind: PointerDeviceKind.touch,
        pointer: 911,
      );
      await gCancel.moveBy(const Offset(-40, -30));
      await gCancel.up();
      await tester.pump();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(await cancelFuture, isNull);
    },
  );
}
