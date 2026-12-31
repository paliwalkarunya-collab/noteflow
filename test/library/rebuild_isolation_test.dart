import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noteflow/app.dart';
import 'package:noteflow/core/theme/app_theme_tokens.dart';
import 'package:noteflow/features/editor/editor_screen.dart';
import 'package:noteflow/features/library/library_screen.dart';
import 'package:noteflow/state/noteflow_controller.dart';
import 'package:noteflow/storage/in_memory_storage_backend.dart';
import 'package:noteflow/storage/notebook_repository.dart';

void main() {
  testWidgets(
    'stroke and erase edits inside EditorScreen do not rebuild MaterialApp or hidden LibraryScreen until returning',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1194, 834);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final repo = LocalNotebookRepository(backend: InMemoryStorageBackend());
      final nf = NoteflowController(repository: repo);
      await nf.initialize();
      addTearDown(nf.dispose);

      await tester.pumpWidget(NoteFlowApp(controller: nf));
      await tester.pumpAndSettle();

      final nb = nf.notebooks.single;
      final pageId = nb.pages.single.id;

      // Open the welcome notebook to push EditorScreen on top of LibraryScreen.
      await tester.tap(find.text('Welcome to NoteFlow'));
      await tester.pumpAndSettle();
      expect(find.byType(EditorScreen), findsOneWidget);

      final noteFlowAppElement = tester.element(find.byType(NoteFlowApp));
      final materialAppElement = tester.element(find.byType(MaterialApp));
      final libraryElement = tester.element(
        find.byType(LibraryScreen, skipOffstage: false),
      );

      var noteFlowAppRebuilds = 0;
      var materialAppRebuilds = 0;
      var libraryRebuilds = 0;
      final prevOnRebuild = debugOnRebuildDirtyWidget;
      debugOnRebuildDirtyWidget = (Element element, bool builtOnce) {
        if (identical(element, noteFlowAppElement)) {
          noteFlowAppRebuilds++;
        } else if (identical(element, materialAppElement)) {
          materialAppRebuilds++;
        } else if (identical(element, libraryElement)) {
          libraryRebuilds++;
        }
        prevOnRebuild?.call(element, builtOnce);
      };
      addTearDown(() => debugOnRebuildDirtyWidget = prevOnRebuild);

      // Draw a stroke on the editor page via stylus pointer events.
      final pageBox = tester.renderObject(
        find.byKey(ValueKey<String>('page-surface-$pageId')),
      ) as RenderBox;
      final drawGesture = await tester.startGesture(
        pageBox.localToGlobal(const Offset(100, 120)),
        kind: PointerDeviceKind.stylus,
        pointer: 101,
      );
      await drawGesture.moveTo(
        pageBox.localToGlobal(const Offset(240, 120)),
        timeStamp: const Duration(milliseconds: 16),
      );
      await drawGesture.up(timeStamp: const Duration(milliseconds: 32));
      await tester.pumpAndSettle();

      expect(
        nf.findNotebook(nb.id)!.pages.single.layers.single.strokes,
        hasLength(1),
      );
      expect(noteFlowAppRebuilds, 0);
      expect(materialAppRebuilds, 0);
      expect(libraryRebuilds, 0);

      // Switch to Eraser tool and drag across the stroke to erase it.
      await tester.tap(find.byTooltip('Stroke Eraser'));
      await tester.pumpAndSettle();
      final eraseGesture = await tester.startGesture(
        pageBox.localToGlobal(const Offset(170, 90)),
        kind: PointerDeviceKind.stylus,
        pointer: 102,
      );
      await eraseGesture.moveTo(
        pageBox.localToGlobal(const Offset(170, 150)),
        timeStamp: const Duration(milliseconds: 16),
      );
      await eraseGesture.up(timeStamp: const Duration(milliseconds: 32));
      await tester.pumpAndSettle();

      expect(
        nf.findNotebook(nb.id)!.pages.single.layers.single.strokes,
        isEmpty,
      );
      expect(noteFlowAppRebuilds, 0);
      expect(materialAppRebuilds, 0);
      expect(libraryRebuilds, 0);

      // Mutate notebook metadata while EditorScreen is still on top.
      nf.updateNotebook(
        nf.findNotebook(nb.id)!.copyWith(title: 'Renamed While Editing'),
      );
      await tester.pumpAndSettle();
      expect(noteFlowAppRebuilds, 0);
      expect(materialAppRebuilds, 0);
      expect(libraryRebuilds, 0);

      // Pop back to LibraryScreen: library refreshes cleanly, MaterialApp still 0.
      Navigator.of(tester.element(find.byType(EditorScreen))).pop();
      await tester.pumpAndSettle();
      expect(find.byType(EditorScreen), findsNothing);
      expect(libraryRebuilds, greaterThanOrEqualTo(1));
      expect(find.text('Renamed While Editing'), findsOneWidget);
      expect(noteFlowAppRebuilds, 0);
      expect(materialAppRebuilds, 0);

      // Theme change DOES rebuild NoteFlowApp / MaterialApp cleanly.
      nf.setThemeMode(AppThemeMode.oledDark);
      await tester.pump();
      expect(noteFlowAppRebuilds, 1);
      expect(materialAppRebuilds, 1);
    },
  );
}
