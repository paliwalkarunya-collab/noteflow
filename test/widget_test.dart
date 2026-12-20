import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noteflow/app.dart';
import 'package:noteflow/core/theme/app_theme_tokens.dart';
import 'package:noteflow/features/editor/editor_screen.dart';
import 'package:noteflow/features/editor/layers_drawer.dart';
import 'package:noteflow/features/library/library_screen.dart';
import 'package:noteflow/models/models.dart';
import 'package:noteflow/state/noteflow_controller.dart';
import 'package:noteflow/storage/in_memory_storage_backend.dart';
import 'package:noteflow/storage/notebook_repository.dart';

Future<NoteflowController> _bootApp(
  WidgetTester tester, {
  Size surfaceSize = const Size(1194, 834),
}) async {
  tester.view.physicalSize = surfaceSize;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final backend = InMemoryStorageBackend();
  final repository = LocalNotebookRepository(
    backend: backend,
    debounceDuration: const Duration(milliseconds: 10),
  );
  final controller = NoteflowController(repository: repository);
  await controller.initialize();
  addTearDown(controller.dispose);

  await tester.pumpWidget(NoteFlowApp(controller: controller));
  await tester.pumpAndSettle();
  return controller;
}

void main() {
  testWidgets(
      'Library renders seeded notebook, switches themes, filters/searches, and creates a new notebook',
      (WidgetTester tester) async {
    final controller = await _bootApp(tester);

    expect(find.byType(LibraryScreen), findsOneWidget);
    expect(find.text('Welcome to NoteFlow'), findsOneWidget);
    expect(find.text('All Notes'), findsNWidgets(2));

    // Theme switcher: Light Paper -> Warm Sepia -> OLED Dark -> True Black.
    await tester.tap(find.byTooltip('Theme'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(CheckedPopupMenuItem<String>, 'Warm Sepia'),
    );
    await tester.pumpAndSettle();
    expect(controller.settings.themeMode, AppThemeMode.warmSepia);

    await tester.tap(find.byTooltip('Theme'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(CheckedPopupMenuItem<String>, 'OLED Dark'),
    );
    await tester.pumpAndSettle();
    expect(controller.settings.themeMode, AppThemeMode.oledDark);
    expect(controller.settings.oledTrueBlack, isFalse);

    await tester.tap(find.byTooltip('Theme'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(CheckedPopupMenuItem<String>, 'True Black'),
    );
    await tester.pumpAndSettle();
    expect(controller.settings.oledTrueBlack, isTrue);

    final scaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
    expect(scaffold.backgroundColor?.toARGB32(), 0xFF000000);

    // Search & filter in Library.
    final searchField = find.widgetWithText(TextField, 'Search notes or #tags...');
    expect(searchField, findsOneWidget);
    await tester.enterText(searchField, 'noteflow');
    await tester.pumpAndSettle();
    expect(find.text('Welcome to NoteFlow'), findsOneWidget);

    await tester.enterText(searchField, 'no-such-notebook-xyz');
    await tester.pumpAndSettle();
    expect(find.text('No matching notebooks'), findsOneWidget);

    await tester.tap(find.text('Show All Notes'));
    await tester.pumpAndSettle();
    expect(find.text('Welcome to NoteFlow'), findsOneWidget);

    // Open New Notebook modal and create a notebook.
    await tester.tap(find.text('New Notebook'));
    await tester.pumpAndSettle();
    expect(find.text('Create Notebook'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextField, 'Notebook title'),
      'Linear Algebra',
    );
    await tester.tap(find.text('Grid'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Initial #Tags'),
      '#math/algebra',
    );
    await tester.tap(find.text('Create Notebook'));
    await tester.pumpAndSettle();

    expect(find.text('Linear Algebra'), findsOneWidget);
    expect(find.text('#math/algebra'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'Tapping notebook navigates to EditorScreen, toolbar & layers drawer work, and Back returns to Library',
      (WidgetTester tester) async {
    final controller = await _bootApp(tester);

    await tester.tap(find.text('Welcome to NoteFlow'));
    await tester.pumpAndSettle();

    expect(find.byType(EditorScreen), findsOneWidget);
    expect(find.text('A4'), findsOneWidget);

    // Toggle Layers drawer and add a layer.
    expect(find.byType(LayersDrawer), findsNothing);
    await tester.ensureVisible(find.byTooltip('Layers'));
    await tester.tap(find.byTooltip('Layers'));
    await tester.pumpAndSettle();
    expect(find.byType(LayersDrawer), findsOneWidget);

    await tester.tap(find.byTooltip('Add Layer'));
    await tester.pumpAndSettle();
    expect(find.text('Layer 2'), findsOneWidget);

    await tester.tap(find.byTooltip('Close Layers'));
    await tester.pumpAndSettle();
    expect(find.byType(LayersDrawer), findsNothing);

    // Toggle toolbar tool & dock edge.
    await tester.ensureVisible(find.byTooltip('Highlighter'));
    await tester.tap(find.byTooltip('Highlighter'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Dock toolbar edge'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dock Bottom'));
    await tester.pumpAndSettle();
    expect(controller.settings.toolbarDockEdge, ToolbarDockEdge.bottom);

    // Tap Back to return cleanly to LibraryScreen.
    await tester.tap(find.byTooltip('Back to Library'));
    await tester.pumpAndSettle();

    expect(find.byType(EditorScreen), findsNothing);
    expect(find.byType(LibraryScreen), findsOneWidget);
    expect(find.text('Welcome to NoteFlow'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'Narrow iPad Slide Over viewport (420x800) renders Library and Editor with zero overflow errors',
      (WidgetTester tester) async {
    final controller = await _bootApp(
      tester,
      surfaceSize: const Size(420, 800),
    );

    expect(find.byType(LibraryScreen), findsOneWidget);
    expect(find.text('New'), findsOneWidget);
    expect(find.text('Welcome to NoteFlow'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Open narrow drawer sidebar.
    await tester.tap(find.byTooltip('Open sidebar'));
    await tester.pumpAndSettle();
    expect(find.text('Pinned'), findsOneWidget);
    await tester.tap(find.text('All Notes').last);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // Navigate to EditorScreen in narrow viewport and exercise toolbar/layers.
    await tester.tap(find.text('Welcome to NoteFlow'));
    await tester.pumpAndSettle();
    expect(find.byType(EditorScreen), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.ensureVisible(find.byTooltip('Layers'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Layers'));
    await tester.pumpAndSettle();
    expect(find.byType(LayersDrawer), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byTooltip('Close Layers'));
    await tester.pumpAndSettle();

    // Test left-docked toolbar in narrow viewport as well.
    await tester.ensureVisible(find.byTooltip('Dock toolbar edge'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Dock toolbar edge'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dock Left'));
    await tester.pumpAndSettle();
    expect(controller.settings.toolbarDockEdge, ToolbarDockEdge.left);
    expect(tester.takeException(), isNull);

    await tester.ensureVisible(find.byTooltip('Back to Library'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Back to Library'));
    await tester.pumpAndSettle();
    expect(find.byType(LibraryScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
