import 'package:material_ui/material_ui.dart';

import 'core/theme/app_theme.dart';
import 'core/theme/app_theme_tokens.dart';
import 'core/theme/motion_tokens.dart';
import 'features/editor/editor_screen.dart';
import 'features/library/library_screen.dart';
import 'state/noteflow_controller.dart';

Route<void> _buildEditorRoute(WidgetBuilder builder) {
  return PageRouteBuilder<void>(
    transitionDuration: MotionTokens.routeOpen,
    reverseTransitionDuration: MotionTokens.medium,
    pageBuilder: (BuildContext context, _, _) => builder(context),
    transitionsBuilder: (
      BuildContext context,
      Animation<double> animation,
      Animation<double> secondaryAnimation,
      Widget child,
    ) {
      if (MotionTokens.isDisabled(context)) {
        return child;
      }
      final curved = CurvedAnimation(
        parent: animation,
        curve: MotionTokens.power4Out,
        reverseCurve: MotionTokens.power3Out,
      );
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.97, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
  );
}

class NoteFlowApp extends StatelessWidget {
  const NoteFlowApp({
    super.key,
    required this.controller,
  });

  final NoteflowController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (BuildContext context, _) {
        final settings = controller.settings;
        final theme = AppTheme.buildTheme(
          settings.themeMode,
          oledTrueBlack: settings.oledTrueBlack,
        );

        return MaterialApp(
          title: 'NoteFlow',
          debugShowCheckedModeBanner: false,
          theme: theme,
          home: controller.isLoading
              ? const _LoadingWorkspaceScaffold()
              : LibraryScreen(
                  controller: controller,
                  onOpenNotebook: (BuildContext navContext, String notebookId) {
                    Navigator.of(navContext).push(
                      _buildEditorRoute(
                        (_) => EditorScreen(
                          controller: controller,
                          notebookId: notebookId,
                        ),
                      ),
                    );
                  },
                  onOpenNotebookAtPage: (
                    BuildContext navContext,
                    String notebookId,
                    int pageIndex,
                  ) {
                    Navigator.of(navContext).push(
                      _buildEditorRoute(
                        (_) => EditorScreen(
                          controller: controller,
                          notebookId: notebookId,
                          initialPageIndex: pageIndex,
                        ),
                      ),
                    );
                  },
                ),
        );
      },
    );
  }
}

class _LoadingWorkspaceScaffold extends StatelessWidget {
  const _LoadingWorkspaceScaffold();

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return Scaffold(
      backgroundColor: tokens.canvasBackground,
      body: SafeArea(
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              SizedBox(
                width: 28,
                height: 28,
                child: CircularProgressIndicator(
                  strokeWidth: 2.5,
                  color: tokens.accent,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'NoteFlow',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      color: tokens.primaryText,
                    ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
