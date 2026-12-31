import 'package:material_ui/material_ui.dart';

import 'core/theme/app_theme.dart';
import 'core/theme/app_theme_tokens.dart';
import 'core/theme/motion_tokens.dart';
import 'features/editor/editor_screen.dart';
import 'features/library/library_screen.dart';
import 'state/noteflow_controller.dart';
import 'storage/notebook_repository.dart' show WorkspaceCorruptException;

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

class NoteFlowApp extends StatefulWidget {
  const NoteFlowApp({
    super.key,
    required this.controller,
  });

  final NoteflowController controller;

  @override
  State<NoteFlowApp> createState() => _NoteFlowAppState();
}

class _NoteFlowAppState extends State<NoteFlowApp> {
  late AppThemeMode _themeMode;
  late bool _oledTrueBlack;
  late bool _isLoading;
  WorkspaceCorruptException? _workspaceLoadError;

  @override
  void initState() {
    super.initState();
    _syncSlice();
    widget.controller.addListener(_onControllerChanged);
  }

  @override
  void didUpdateWidget(covariant NoteFlowApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_onControllerChanged);
      _syncSlice();
      widget.controller.addListener(_onControllerChanged);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _syncSlice() {
    final settings = widget.controller.settings;
    _themeMode = settings.themeMode;
    _oledTrueBlack = settings.oledTrueBlack;
    _isLoading = widget.controller.isLoading;
    _workspaceLoadError = widget.controller.workspaceLoadError;
  }

  void _onControllerChanged() {
    if (!mounted) {
      return;
    }
    final settings = widget.controller.settings;
    final nextThemeMode = settings.themeMode;
    final nextOledTrueBlack = settings.oledTrueBlack;
    final nextIsLoading = widget.controller.isLoading;
    final nextError = widget.controller.workspaceLoadError;
    if (nextThemeMode == _themeMode &&
        nextOledTrueBlack == _oledTrueBlack &&
        nextIsLoading == _isLoading &&
        nextError == _workspaceLoadError) {
      return;
    }
    setState(() {
      _themeMode = nextThemeMode;
      _oledTrueBlack = nextOledTrueBlack;
      _isLoading = nextIsLoading;
      _workspaceLoadError = nextError;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.buildTheme(
      _themeMode,
      oledTrueBlack: _oledTrueBlack,
    );

    return MaterialApp(
      title: 'NoteFlow',
      debugShowCheckedModeBanner: false,
      theme: theme,
      home: _isLoading
          ? const _LoadingWorkspaceScaffold()
          : _workspaceLoadError != null
              ? _CorruptWorkspaceRecoveryScaffold(controller: widget.controller)
              : LibraryScreen(
                  controller: widget.controller,
                  onOpenNotebook: (BuildContext navContext, String notebookId) {
                    Navigator.of(navContext).push(
                      _buildEditorRoute(
                        (_) => EditorScreen(
                          controller: widget.controller,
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
                          controller: widget.controller,
                          notebookId: notebookId,
                          initialPageIndex: pageIndex,
                        ),
                      ),
                    );
                  },
                ),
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

class _CorruptWorkspaceRecoveryScaffold extends StatelessWidget {
  const _CorruptWorkspaceRecoveryScaffold({required this.controller});

  final NoteflowController controller;

  Future<void> _retryLoad(BuildContext context) async {
    try {
      await controller.initialize();
    } catch (error) {
      if (!context.mounted) {
        return;
      }
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            content: Text('Could not retry loading workspace: $error'),
          ),
        );
    }
  }

  Future<void> _confirmReset(BuildContext context) async {
    final backupKey = controller.workspaceLoadError?.backupKey;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          title: const Text('Reset workspace?'),
          content: Text(
            backupKey != null
                ? 'This creates a fresh welcome workspace. Your unreadable file backup "$backupKey" will be kept.'
                : 'This replaces the unreadable workspace data with a fresh welcome workspace.',
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Reset'),
            ),
          ],
        );
      },
    );
    if (confirmed == true && context.mounted) {
      try {
        await controller.resetWorkspaceAfterLoadError();
      } catch (error) {
        if (!context.mounted) {
          return;
        }
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              behavior: SnackBarBehavior.floating,
              content: Text('Could not reset workspace: $error'),
            ),
          );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final error = controller.workspaceLoadError;

    return Scaffold(
      backgroundColor: tokens.canvasBackground,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(
                    Icons.warning_amber_rounded,
                    size: 40,
                    color: tokens.accent,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Could not load saved workspace',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          color: tokens.primaryText,
                        ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    error?.message ??
                        'Saved workspace data could not be read and was not overwritten.',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: tokens.secondaryText,
                        ),
                  ),
                  const SizedBox(height: 24),
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    alignment: WrapAlignment.center,
                    children: <Widget>[
                      OutlinedButton(
                        onPressed: () => _retryLoad(context),
                        child: const Text('Retry Loading'),
                      ),
                      FilledButton(
                        onPressed: () => _confirmReset(context),
                        child: const Text('Reset to New Workspace'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
