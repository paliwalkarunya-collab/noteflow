import 'dart:async' show unawaited;

import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme_tokens.dart';
import '../../models/models.dart';
import '../../state/noteflow_controller.dart';
import '../../storage/notebook_backup.dart';
import '../editor/pdf/pdf_import_service.dart';
import '../export/notebook_export_coordinator.dart';
import '../search/global_search_dialog.dart';
import '../search/page_search_indexer.dart';
import 'bulk_action_bar.dart';
import 'library_settings_dialog.dart';
import 'library_sidebar.dart';
import 'new_notebook_dialog.dart';
import 'notebook_card.dart';

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({
    super.key,
    required this.controller,
    required this.onOpenNotebook,
    this.onOpenNotebookAtPage,
    this.searchIndexer,
  });

  final NoteflowController controller;
  final void Function(BuildContext context, String notebookId) onOpenNotebook;
  final void Function(BuildContext context, String notebookId, int pageIndex)?
      onOpenNotebookAtPage;
  final PageSearchIndexer? searchIndexer;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  static const double _wideBreakpoint = 760.0;
  static const double _sidebarWidth = 260.0;

  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  late final TextEditingController _searchController;
  late final PageSearchIndexer _searchIndexer;
  late final bool _ownsSearchIndexer;
  bool _isSidebarOpen = true;
  bool _isImportingPdf = false;
  bool _isImportingBackup = false;
  bool _isSelectionMode = false;
  final Set<String> _selectedIds = <String>{};
  int _lastCloudFeedbackSeq = 0;

  @override
  void initState() {
    super.initState();
    _lastCloudFeedbackSeq =
        widget.controller.cloudReaderFeedbackNotifier.value?.sequence ?? 0;
    widget.controller.addListener(_onControllerChanged);
    widget.controller.cloudReaderFeedbackNotifier.addListener(
      _onCloudReaderFeedback,
    );
    _searchController = TextEditingController(
      text: widget.controller.searchQuery,
    );
    _ownsSearchIndexer = widget.searchIndexer == null;
    _searchIndexer = widget.searchIndexer ??
        PageSearchIndexer(noteflowController: widget.controller);
  }

  @override
  void didUpdateWidget(covariant LibraryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_onControllerChanged);
      oldWidget.controller.cloudReaderFeedbackNotifier.removeListener(
        _onCloudReaderFeedback,
      );
      _lastCloudFeedbackSeq =
          widget.controller.cloudReaderFeedbackNotifier.value?.sequence ?? 0;
      widget.controller.addListener(_onControllerChanged);
      widget.controller.cloudReaderFeedbackNotifier.addListener(
        _onCloudReaderFeedback,
      );
    }
  }

  void _onControllerChanged() {
    if (!mounted || ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ModalRoute.of(context)?.isCurrent == true) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _onCloudReaderFeedback();
      });
    }
  }

  void _onCloudReaderFeedback() {
    final feedback = widget.controller.cloudReaderFeedbackNotifier.value;
    if (!mounted ||
        feedback == null ||
        feedback.sequence <= _lastCloudFeedbackSeq) {
      return;
    }
    if (ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    _lastCloudFeedbackSeq = feedback.sequence;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 2),
          content: Text(feedback.message),
        ),
      );
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    widget.controller.cloudReaderFeedbackNotifier.removeListener(
      _onCloudReaderFeedback,
    );
    _searchController.dispose();
    if (_ownsSearchIndexer) {
      _searchIndexer.dispose();
    }
    super.dispose();
  }

  Future<void> _openGlobalSearch(BuildContext context) async {
    final target = await showGlobalSearchDialog(
      context,
      controller: widget.controller,
      indexer: _searchIndexer,
      initialQuery: _searchController.text,
    );
    if (target == null || !context.mounted) {
      return;
    }
    widget.controller.ensureOpenNotebookTab(target.notebookId, notify: false);
    if (widget.onOpenNotebookAtPage != null) {
      widget.onOpenNotebookAtPage!(
        context,
        target.notebookId,
        target.pageIndex,
      );
    } else {
      widget.onOpenNotebook(context, target.notebookId);
    }
  }

  String _activeSectionTitle(NoteflowController controller) {
    switch (controller.filterType) {
      case LibraryFilterType.all:
        return 'All Notes';
      case LibraryFilterType.pinned:
        return 'Pinned';
      case LibraryFilterType.folder:
        final folderId = controller.selectedFolderId;
        for (final folder in controller.folders) {
          if (folder.id == folderId) {
            return folder.name;
          }
        }
        return 'Folder';
      case LibraryFilterType.tag:
        return controller.selectedTag ?? '#Tags';
      case LibraryFilterType.trash:
        return 'Trash';
    }
  }

  IconData _themeIcon(AppThemeMode mode) {
    switch (mode) {
      case AppThemeMode.lightPaper:
        return Icons.light_mode_outlined;
      case AppThemeMode.warmSepia:
        return Icons.auto_stories_outlined;
      case AppThemeMode.oledDark:
        return Icons.dark_mode_outlined;
    }
  }

  void _toggleSelectionMode() {
    setState(() {
      _isSelectionMode = !_isSelectionMode;
      if (!_isSelectionMode) {
        _selectedIds.clear();
      }
    });
  }

  void _toggleNotebookSelection(String notebookId) {
    setState(() {
      if (!_selectedIds.remove(notebookId)) {
        _selectedIds.add(notebookId);
      }
    });
  }

  void _enterSelectionWith(String notebookId) {
    setState(() {
      _isSelectionMode = true;
      _selectedIds.add(notebookId);
    });
  }

  void _selectAllVisible(List<Notebook> visibleNotebooks) {
    setState(() {
      for (final nb in visibleNotebooks) {
        _selectedIds.add(nb.id);
      }
    });
  }

  void _clearSelection() {
    setState(() {
      _selectedIds.clear();
    });
  }

  Set<String> _validSelectedIds() {
    final pool = widget.controller.filterType == LibraryFilterType.trash
        ? widget.controller.trashedNotebooks
        : widget.controller.activeNotebooks;
    final existingIds = <String>{
      for (final nb in pool) nb.id,
    };
    return _selectedIds.where(existingIds.contains).toSet();
  }

  void _moveToTrashWithUndo(BuildContext context, Notebook notebook) {
    widget.controller.moveToTrash(notebook.id);
    setState(() {
      _selectedIds.remove(notebook.id);
      if (_selectedIds.isEmpty) {
        _isSelectionMode = false;
      }
    });
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('Moved "${notebook.title}" to Trash'),
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () {
              widget.controller.restoreFromTrash(notebook.id);
            },
          ),
        ),
      );
  }

  void _bulkMoveToTrashWithUndo(BuildContext context, Set<String> ids) {
    final movedIds = ids.toList(growable: false);
    widget.controller.bulkMoveToTrash(ids);
    setState(() {
      _selectedIds.removeAll(ids);
      if (_selectedIds.isEmpty) {
        _isSelectionMode = false;
      }
    });
    final count = movedIds.length;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            count == 1 ? 'Moved 1 notebook to Trash' : 'Moved $count notebooks to Trash',
          ),
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () {
              for (final id in movedIds) {
                widget.controller.restoreFromTrash(id);
              }
            },
          ),
        ),
      );
  }

  Future<void> _confirmPermanentDelete(
    BuildContext context,
    Notebook notebook,
  ) async {
    final tokens = context.tokens;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          backgroundColor: tokens.modalSurface,
          title: Text(
            'Permanently delete "${notebook.title}"?',
            style: TextStyle(color: tokens.primaryText),
          ),
          content: Text(
            'This will permanently remove this notebook along with its pages, images, audio clips, and unused PDFs. This action cannot be undone.',
            style: TextStyle(color: tokens.secondaryText, height: 1.45),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              style: TextButton.styleFrom(
                minimumSize: Size(tokens.minHitTarget, tokens.minHitTarget),
              ),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              style: FilledButton.styleFrom(
                minimumSize: Size(tokens.minHitTarget, tokens.minHitTarget),
                backgroundColor: tokens.destructive,
                foregroundColor: const Color(0xFFFFFFFF),
              ),
              child: const Text('Delete Permanently'),
            ),
          ],
        );
      },
    );
    if (confirmed == true) {
      widget.controller.permanentlyDeleteNotebook(notebook.id);
    }
  }

  Future<void> _confirmEmptyTrash(BuildContext context) async {
    final tokens = context.tokens;
    final count = widget.controller.trashedCount;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          backgroundColor: tokens.modalSurface,
          title: Text(
            'Empty Trash?',
            style: TextStyle(color: tokens.primaryText),
          ),
          content: Text(
            count == 1
                ? 'Permanently delete 1 notebook in Trash? All of its pages, images, audio clips, and unused PDFs will be removed forever.'
                : 'Permanently delete all $count notebooks in Trash? Their pages, images, audio clips, and unused PDFs will be removed forever.',
            style: TextStyle(color: tokens.secondaryText, height: 1.45),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              style: TextButton.styleFrom(
                minimumSize: Size(tokens.minHitTarget, tokens.minHitTarget),
              ),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              style: FilledButton.styleFrom(
                minimumSize: Size(tokens.minHitTarget, tokens.minHitTarget),
                backgroundColor: tokens.destructive,
                foregroundColor: const Color(0xFFFFFFFF),
              ),
              child: const Text('Empty Trash'),
            ),
          ],
        );
      },
    );
    if (confirmed == true) {
      widget.controller.emptyTrash();
    }
  }

  Future<void> _promptTrashedNotebookTap(
    BuildContext context,
    Notebook notebook,
  ) async {
    final tokens = context.tokens;
    final action = await showDialog<String>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          backgroundColor: tokens.modalSurface,
          title: Text(
            'Notebook is in Trash',
            style: TextStyle(color: tokens.primaryText),
          ),
          content: Text(
            '"${notebook.title}" must be restored before you can open or edit it.',
            style: TextStyle(color: tokens.secondaryText, height: 1.45),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop('cancel'),
              style: TextButton.styleFrom(
                minimumSize: Size(tokens.minHitTarget, tokens.minHitTarget),
              ),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop('delete'),
              style: TextButton.styleFrom(
                minimumSize: Size(tokens.minHitTarget, tokens.minHitTarget),
                foregroundColor: tokens.destructive,
              ),
              child: const Text('Delete Permanently'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop('restore'),
              style: FilledButton.styleFrom(
                minimumSize: Size(tokens.minHitTarget, tokens.minHitTarget),
              ),
              child: const Text('Restore'),
            ),
          ],
        );
      },
    );
    if (!context.mounted) {
      return;
    }
    if (action == 'restore') {
      widget.controller.restoreFromTrash(notebook.id);
    } else if (action == 'delete') {
      await _confirmPermanentDelete(context, notebook);
    }
  }

  void _openNewNotebookModal(BuildContext context) {
    final initialFolderId =
        widget.controller.filterType == LibraryFilterType.folder
            ? widget.controller.selectedFolderId
            : null;
    showNewNotebookDialog(
      context,
      controller: widget.controller,
      initialFolderId: initialFolderId,
    );
  }

  Future<void> _importPdfAsNotebook(BuildContext context) async {
    if (_isImportingPdf) {
      return;
    }
    setState(() => _isImportingPdf = true);
    try {
      final service = PdfImportService(pdfStorage: widget.controller.pdfStorage);
      final result = await service.pickAndImportPdf();
      if (result == null || !context.mounted) {
        return;
      }
      final initialFolderId =
          widget.controller.filterType == LibraryFilterType.folder
              ? widget.controller.selectedFolderId
              : null;
      final notebook = widget.controller.createPdfNotebook(
        title: result.title,
        pages: result.pages,
        folderId: initialFolderId,
      );
      if (context.mounted) {
        widget.onOpenNotebook(context, notebook.id);
      }
    } catch (error) {
      if (!context.mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not import PDF: $error'),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isImportingPdf = false);
      }
    }
  }

  Future<void> _importBackup(BuildContext context) async {
    if (_isImportingBackup) {
      return;
    }
    setState(() => _isImportingBackup = true);
    try {
      final imported = await pickAndImportNotebookBackup(
        controller: widget.controller,
      );
      if (imported == null || !context.mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Imported "${imported.title}".'),
        ),
      );
    } on NotebookBackupException catch (error) {
      if (!context.mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(error.message),
        ),
      );
    } catch (error) {
      if (!context.mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not import backup: $error'),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isImportingBackup = false);
      }
    }
  }

  Future<void> _exportBackup(BuildContext context, Notebook notebook) async {
    try {
      final result = await exportNotebookBackup(
        notebook,
        pdfStorage: widget.controller.pdfStorage,
      );
      if (!context.mounted) {
        return;
      }
      final message = result.savedPath != null
          ? 'Exported ${result.fileName} to ${result.savedPath}'
          : 'Downloaded ${result.fileName}';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(message),
        ),
      );
    } catch (error) {
      if (!context.mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not export backup: $error'),
        ),
      );
    }
  }

  Future<void> _exportPdf(BuildContext context, Notebook notebook) async {
    await exportNotebookWithFormatPicker(
      context,
      notebook: notebook,
      imageStorage: widget.controller.imageStorage,
      pdfStorage: widget.controller.pdfStorage,
      audioStorage: widget.controller.audioStorage,
      themeTokens: context.tokens,
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final width = MediaQuery.sizeOf(context).width;
    final isWide = width >= _wideBreakpoint;
    final contentWidth =
        isWide && _isSidebarOpen ? width - _sidebarWidth : width;
    final showTopBarImportLabel = contentWidth >= 680;
    final showTopBarGlobalSearch = contentWidth >= 460;
    final notebooks = widget.controller.filteredNotebooks;
    final activeSelectedIds = _validSelectedIds();
    final selectedNotebooks = widget.controller.notebooks
        .where((Notebook nb) => activeSelectedIds.contains(nb.id))
        .toList();
    final allSelectedPinned = selectedNotebooks.isNotEmpty &&
        selectedNotebooks.every((Notebook nb) => nb.pinned);

    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: tokens.canvasBackground,
      drawer: isWide
          ? null
          : Drawer(
              width: 280,
              backgroundColor: tokens.sidebarSurface,
              child: LibrarySidebar(
                controller: widget.controller,
                onFilterSelected: () {
                  Navigator.of(context).pop();
                },
              ),
            ),
      body: Row(
        children: <Widget>[
          if (isWide && _isSidebarOpen) ...<Widget>[
            SizedBox(
              width: _sidebarWidth,
              child: LibrarySidebar(controller: widget.controller),
            ),
            VerticalDivider(
              width: tokens.hairlineWidth,
              thickness: tokens.hairlineWidth,
              color: tokens.hairlineDivider,
            ),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                _buildTopBar(
                  context,
                  isWide: isWide,
                  showImportButton: showTopBarImportLabel,
                  showGlobalSearchButton: showTopBarGlobalSearch,
                ),
                Divider(
                  height: tokens.hairlineWidth,
                  thickness: tokens.hairlineWidth,
                  color: tokens.hairlineDivider,
                ),
                Expanded(
                  child: _buildLibraryBody(
                    context,
                    notebooks,
                    showHeaderImportButton: !showTopBarImportLabel,
                    showHeaderGlobalSearch: !showTopBarGlobalSearch,
                    activeSelectedIds: activeSelectedIds,
                  ),
                ),
                if (_isSelectionMode)
                  BulkActionBar(
                    selectedCount: activeSelectedIds.length,
                    allPinned: allSelectedPinned,
                    isTrashMode:
                        widget.controller.filterType == LibraryFilterType.trash,
                    onMoveToFolder: () => showBulkMoveToFolderDialog(
                      context,
                      controller: widget.controller,
                      selectedIds: activeSelectedIds,
                    ),
                    onManageTags: () => showBulkTagsDialog(
                      context,
                      controller: widget.controller,
                      selectedNotebooks: selectedNotebooks,
                    ),
                    onTogglePin: () {
                      widget.controller.bulkSetPinned(
                        activeSelectedIds,
                        !allSelectedPinned,
                      );
                    },
                    onRestore: () {
                      for (final id in activeSelectedIds) {
                        widget.controller.restoreFromTrash(id);
                      }
                      setState(() {
                        _selectedIds.removeAll(activeSelectedIds);
                        if (_selectedIds.isEmpty) {
                          _isSelectionMode = false;
                        }
                      });
                    },
                    onDelete: () async {
                      final isTrash = widget.controller.filterType ==
                          LibraryFilterType.trash;
                      if (!isTrash) {
                        _bulkMoveToTrashWithUndo(context, activeSelectedIds);
                        return;
                      }
                      final deleted = await showBulkDeleteDialog(
                        context,
                        controller: widget.controller,
                        selectedIds: activeSelectedIds,
                      );
                      if (deleted && mounted) {
                        setState(() {
                          _selectedIds.removeAll(activeSelectedIds);
                          if (_selectedIds.isEmpty) {
                            _isSelectionMode = false;
                          }
                        });
                      }
                    },
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTopBar(
    BuildContext context, {
    required bool isWide,
    required bool showImportButton,
    required bool showGlobalSearchButton,
  }) {
    final tokens = context.tokens;
    final settings = widget.controller.settings;

    return ColoredBox(
      color: tokens.sidebarSurface,
      child: SafeArea(
        bottom: false,
        left: !isWide || !_isSidebarOpen,
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints headerConstraints) {
            final showWebReaderHeaderBadge =
                headerConstraints.maxWidth >= 600 &&
                    (widget.controller.cloudReaderSyncService.isAuthenticated ||
                        widget.controller.cloudReaderSyncService.pendingQueue
                            .isNotEmpty);
            return Container(
              constraints: const BoxConstraints(minHeight: 60),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
            children: <Widget>[
              IconButton(
                tooltip: isWide
                    ? (_isSidebarOpen ? 'Hide sidebar' : 'Show sidebar')
                    : 'Open sidebar',
                onPressed: () {
                  if (isWide) {
                    setState(() => _isSidebarOpen = !_isSidebarOpen);
                  } else {
                    _scaffoldKey.currentState?.openDrawer();
                  }
                },
                constraints: BoxConstraints(
                  minWidth: tokens.minHitTarget,
                  minHeight: tokens.minHitTarget,
                ),
                icon: Icon(
                  isWide ? Icons.view_sidebar_outlined : Icons.menu,
                  color: tokens.primaryText,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: TextField(
                    controller: _searchController,
                    onChanged: widget.controller.setSearchQuery,
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      hintText: 'Search notes or #tags...',
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 11,
                      ),
                      prefixIcon: Icon(
                        Icons.search,
                        size: 19,
                        color: tokens.mutedText,
                      ),
                      suffixIcon: _searchController.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip: 'Clear search',
                              onPressed: () {
                                _searchController.clear();
                                widget.controller.setSearchQuery('');
                                setState(() {});
                              },
                              constraints: BoxConstraints(
                                minWidth: tokens.minHitTarget,
                                minHeight: tokens.minHitTarget,
                              ),
                              icon: Icon(
                                Icons.close,
                                size: 18,
                                color: tokens.mutedText,
                              ),
                            ),
                    ),
                  ),
                ),
              ),
              if (showGlobalSearchButton) ...<Widget>[
                const SizedBox(width: 6),
                SizedBox(
                  width: tokens.minHitTarget,
                  height: tokens.minHitTarget,
                  child: IconButton(
                    key: const ValueKey<String>('library-global-search-button'),
                    tooltip: 'Global Search',
                    onPressed: () => unawaited(_openGlobalSearch(context)),
                    icon: Icon(
                      Icons.manage_search_rounded,
                      color: tokens.primaryText,
                    ),
                  ),
                ),
              ],
              if (settings.driveSyncEnabled) ...<Widget>[
                const SizedBox(width: 6),
                DriveSyncStatusBadge(
                  status: widget.controller.driveSyncService.status,
                ),
              ],
              if (showWebReaderHeaderBadge) ...<Widget>[
                const SizedBox(width: 6),
                WebReaderSyncStatusBadge(
                  status: widget.controller.cloudReaderSyncService.status,
                ),
              ],
              const SizedBox(width: 6),
              SizedBox(
                width: tokens.minHitTarget,
                height: tokens.minHitTarget,
                child: IconButton(
                  key: const ValueKey<String>('library-settings-button'),
                  tooltip: 'Settings & Drive Sync',
                  onPressed: () => showLibrarySettingsDialog(
                    context,
                    controller: widget.controller,
                  ),
                  icon: Icon(
                    Icons.settings_outlined,
                    color: tokens.primaryText,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              SizedBox(
                width: tokens.minHitTarget,
                height: tokens.minHitTarget,
                child: PopupMenuButton<String>(
                  tooltip: 'Theme',
                  icon: Icon(
                    _themeIcon(settings.themeMode),
                    color: tokens.primaryText,
                  ),
                  onSelected: (String value) {
                    switch (value) {
                      case 'lightPaper':
                        widget.controller.setThemeMode(AppThemeMode.lightPaper);
                      case 'warmSepia':
                        widget.controller.setThemeMode(AppThemeMode.warmSepia);
                      case 'oledDark':
                        widget.controller.setThemeMode(AppThemeMode.oledDark);
                      case 'toggleTrueBlack':
                        widget.controller
                            .setOledTrueBlack(!settings.oledTrueBlack);
                      case 'toggleSmartPdfDark':
                        widget.controller.setSmartPdfDarkMode(
                          !settings.smartPdfDarkMode,
                        );
                    }
                  },
                  itemBuilder: (BuildContext context) {
                    return <PopupMenuEntry<String>>[
                      CheckedPopupMenuItem<String>(
                        value: 'lightPaper',
                        checked: settings.themeMode == AppThemeMode.lightPaper,
                        child: const Text('Light Paper'),
                      ),
                      CheckedPopupMenuItem<String>(
                        value: 'warmSepia',
                        checked: settings.themeMode == AppThemeMode.warmSepia,
                        child: const Text('Warm Sepia'),
                      ),
                      CheckedPopupMenuItem<String>(
                        value: 'oledDark',
                        checked: settings.themeMode == AppThemeMode.oledDark,
                        child: const Text('OLED Dark'),
                      ),
                      if (settings.themeMode ==
                          AppThemeMode.oledDark) ...<PopupMenuEntry<String>>[
                        const PopupMenuDivider(),
                        CheckedPopupMenuItem<String>(
                          value: 'toggleTrueBlack',
                          checked: settings.oledTrueBlack,
                          child: const Text('True Black'),
                        ),
                        CheckedPopupMenuItem<String>(
                          value: 'toggleSmartPdfDark',
                          checked: settings.smartPdfDarkMode,
                          child: const Text('Smart PDF Dark Mode'),
                        ),
                      ],
                    ];
                  },
                ),
              ),
              if (showImportButton) ...<Widget>[
                const SizedBox(width: 6),
                OutlinedButton.icon(
                  onPressed: _isImportingPdf
                      ? null
                      : () => _importPdfAsNotebook(context),
                  style: OutlinedButton.styleFrom(
                    minimumSize: Size(tokens.minHitTarget, tokens.minHitTarget),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
                  label: const Text('Import PDF'),
                ),
              ],
              const SizedBox(width: 6),
              FilledButton.icon(
                onPressed: () => _openNewNotebookModal(context),
                style: FilledButton.styleFrom(
                  minimumSize: Size(tokens.minHitTarget, tokens.minHitTarget),
                  padding: EdgeInsets.symmetric(
                    horizontal: isWide ? 16 : 12,
                    vertical: 10,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                icon: const Icon(Icons.add, size: 19),
                label: Text(isWide ? 'New Notebook' : 'New'),
              ),
            ],
          ),
        );
          },
        ),
      ),
    );
  }

  Widget _buildLibraryBody(
    BuildContext context,
    List<Notebook> notebooks, {
    required bool showHeaderImportButton,
    required bool showHeaderGlobalSearch,
    required Set<String> activeSelectedIds,
  }) {
    final tokens = context.tokens;
    final textTheme = Theme.of(context).textTheme;
    final isTrashView =
        widget.controller.filterType == LibraryFilterType.trash;
    final hasActiveFilter =
        (widget.controller.filterType != LibraryFilterType.all &&
                !isTrashView) ||
            widget.controller.searchQuery.trim().isNotEmpty;
    final allVisibleSelected = notebooks.isNotEmpty &&
        notebooks.every((Notebook nb) => activeSelectedIds.contains(nb.id));

    if (widget.controller.isLoading && widget.controller.notebooks.isEmpty) {
      return Center(
        child: CircularProgressIndicator(color: tokens.accent),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      _activeSectionTitle(widget.controller),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.headlineSmall?.copyWith(
                        color: tokens.primaryText,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      isTrashView
                          ? (notebooks.length == 1
                              ? '1 item in Trash'
                              : '${notebooks.length} items in Trash')
                          : (notebooks.length == 1
                              ? '1 notebook'
                              : '${notebooks.length} notebooks'),
                      style: textTheme.bodySmall?.copyWith(
                        color: tokens.secondaryText,
                      ),
                    ),
                  ],
                ),
              ),
              if (!_isSelectionMode) ...<Widget>[
                if (showHeaderGlobalSearch)
                  IconButton(
                    key: const ValueKey<String>('library-global-search-button'),
                    tooltip: 'Global Search',
                    onPressed: () => unawaited(_openGlobalSearch(context)),
                    constraints: BoxConstraints(
                      minWidth: tokens.minHitTarget,
                      minHeight: tokens.minHitTarget,
                    ),
                    icon: Icon(
                      Icons.manage_search_rounded,
                      color: tokens.primaryText,
                    ),
                  ),
                if (showHeaderImportButton && !isTrashView)
                  IconButton(
                    tooltip: 'Import PDF',
                    onPressed: _isImportingPdf
                        ? null
                        : () => _importPdfAsNotebook(context),
                    constraints: BoxConstraints(
                      minWidth: tokens.minHitTarget,
                      minHeight: tokens.minHitTarget,
                    ),
                    icon: Icon(
                      Icons.picture_as_pdf_outlined,
                      color: tokens.primaryText,
                    ),
                  ),
                if (!isTrashView)
                  IconButton(
                    tooltip: 'Import backup',
                    onPressed: _isImportingBackup
                        ? null
                        : () => _importBackup(context),
                    constraints: BoxConstraints(
                      minWidth: tokens.minHitTarget,
                      minHeight: tokens.minHitTarget,
                    ),
                    icon: Icon(
                      Icons.upload_file_outlined,
                      color: tokens.primaryText,
                    ),
                  ),
                if (notebooks.isNotEmpty)
                  IconButton(
                    tooltip: 'Select notebooks',
                    onPressed: _toggleSelectionMode,
                    constraints: BoxConstraints(
                      minWidth: tokens.minHitTarget,
                      minHeight: tokens.minHitTarget,
                    ),
                    icon: Icon(
                      Icons.checklist_outlined,
                      color: tokens.primaryText,
                    ),
                  ),
              ] else
                TextButton(
                  onPressed: _toggleSelectionMode,
                  style: TextButton.styleFrom(
                    minimumSize: Size(tokens.minHitTarget, tokens.minHitTarget),
                  ),
                  child: const Text('Done'),
                ),
            ],
          ),
          if (_isSelectionMode || hasActiveFilter) ...<Widget>[
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                if (_isSelectionMode) ...<Widget>[
                  TextButton.icon(
                    onPressed: notebooks.isEmpty
                        ? null
                        : () {
                            if (allVisibleSelected) {
                              _clearSelection();
                            } else {
                              _selectAllVisible(notebooks);
                            }
                          },
                    style: TextButton.styleFrom(
                      minimumSize:
                          Size(tokens.minHitTarget, tokens.minHitTarget),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                    icon: Icon(
                      allVisibleSelected
                          ? Icons.deselect_outlined
                          : Icons.select_all,
                      size: 18,
                    ),
                    label: Text(
                      allVisibleSelected ? 'Clear Selection' : 'Select All',
                    ),
                  ),
                  if (activeSelectedIds.isNotEmpty && !allVisibleSelected)
                    TextButton(
                      onPressed: _clearSelection,
                      style: TextButton.styleFrom(
                        minimumSize:
                            Size(tokens.minHitTarget, tokens.minHitTarget),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                      ),
                      child: const Text('Clear'),
                    ),
                ],
                if (hasActiveFilter)
                  TextButton(
                    onPressed: () {
                      _searchController.clear();
                      widget.controller.setSearchQuery('');
                      widget.controller.setFilterAll();
                    },
                    style: TextButton.styleFrom(
                      minimumSize:
                          Size(tokens.minHitTarget, tokens.minHitTarget),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                    child: const Text('Clear filter'),
                  ),
              ],
            ),
          ],
          if (isTrashView) ...<Widget>[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: tokens.sidebarSurface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: tokens.hairlineDivider,
                  width: tokens.hairlineWidth,
                ),
              ),
              child: Wrap(
                spacing: 12,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                children: <Widget>[
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(
                        Icons.auto_delete_outlined,
                        size: 18,
                        color: tokens.secondaryText,
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          'Items in Trash are permanently deleted after 30 days.',
                          style: textTheme.bodySmall?.copyWith(
                            color: tokens.secondaryText,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (notebooks.isNotEmpty)
                    TextButton.icon(
                      key: const ValueKey<String>('empty-trash-button'),
                      onPressed: () => _confirmEmptyTrash(context),
                      style: TextButton.styleFrom(
                        minimumSize:
                            Size(tokens.minHitTarget, tokens.minHitTarget),
                        foregroundColor: tokens.destructive,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                      ),
                      icon: const Icon(Icons.delete_sweep_outlined, size: 18),
                      label: const Text('Empty Trash'),
                    ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          Expanded(
            child: notebooks.isEmpty
                ? _buildEmptyState(
                    context,
                    hasActiveFilter: hasActiveFilter,
                    isTrashView: isTrashView,
                  )
                : GridView.builder(
                    padding: EdgeInsets.only(
                      bottom: _isSelectionMode ? 12 : 24,
                    ),
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 340,
                      mainAxisSpacing: 16,
                      crossAxisSpacing: 16,
                      mainAxisExtent: 224,
                    ),
                    itemCount: notebooks.length,
                    itemBuilder: (BuildContext context, int index) {
                      final notebook = notebooks[index];
                      final isSelected =
                          activeSelectedIds.contains(notebook.id);
                      return NotebookCard(
                        notebook: notebook,
                        pdfStorage: widget.controller.pdfStorage,
                        smartPdfDarkMode:
                            widget.controller.settings.smartPdfDarkMode,
                        isSelectionMode: _isSelectionMode,
                        isSelected: isSelected,
                        isTrashMode: isTrashView,
                        trashDaysRemaining:
                            isTrashView ? notebook.trashDaysRemaining() : null,
                        onTap: () {
                          if (_isSelectionMode) {
                            _toggleNotebookSelection(notebook.id);
                          } else if (isTrashView) {
                            _promptTrashedNotebookTap(context, notebook);
                          } else {
                            widget.onOpenNotebook(context, notebook.id);
                          }
                        },
                        onLongPress: _isSelectionMode
                            ? null
                            : () => _enterSelectionWith(notebook.id),
                        onTogglePin: () =>
                            widget.controller.togglePinNotebook(notebook.id),
                        onEdit: isTrashView
                            ? null
                            : () => showEditNotebookDialog(
                                  context,
                                  controller: widget.controller,
                                  notebook: notebook,
                                ),
                        onExport: isTrashView
                            ? null
                            : () => _exportBackup(context, notebook),
                        onExportPdf: isTrashView
                            ? null
                            : () => _exportPdf(context, notebook),
                        onRestore: isTrashView
                            ? () =>
                                widget.controller.restoreFromTrash(notebook.id)
                            : null,
                        onDelete: isTrashView
                            ? () => _confirmPermanentDelete(context, notebook)
                            : () => _moveToTrashWithUndo(context, notebook),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState(
    BuildContext context, {
    required bool hasActiveFilter,
    required bool isTrashView,
  }) {
    final tokens = context.tokens;
    final textTheme = Theme.of(context).textTheme;

    if (isTrashView && !hasActiveFilter) {
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: tokens.sidebarSurface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: tokens.hairlineDivider,
                    width: tokens.hairlineWidth,
                  ),
                ),
                child: Icon(
                  Icons.delete_outline,
                  size: 26,
                  color: tokens.mutedText,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'Trash is empty',
                textAlign: TextAlign.center,
                style:
                    textTheme.titleMedium?.copyWith(color: tokens.primaryText),
              ),
              const SizedBox(height: 6),
              Text(
                'Deleted notebooks stay here for 30 days before permanent removal.',
                textAlign: TextAlign.center,
                style: textTheme.bodySmall?.copyWith(
                  color: tokens.secondaryText,
                  height: 1.45,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: tokens.sidebarSurface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: tokens.hairlineDivider,
                  width: tokens.hairlineWidth,
                ),
              ),
              child: Icon(
                hasActiveFilter ? Icons.search_off : Icons.menu_book_outlined,
                size: 26,
                color: tokens.mutedText,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              hasActiveFilter ? 'No matching notebooks' : 'No notebooks yet',
              textAlign: TextAlign.center,
              style: textTheme.titleMedium?.copyWith(color: tokens.primaryText),
            ),
            const SizedBox(height: 6),
            Text(
              hasActiveFilter
                  ? 'Try clearing your search or choosing another filter.'
                  : 'Create a notebook to begin handwriting with pen or Apple Pencil.',
              textAlign: TextAlign.center,
              style: textTheme.bodySmall?.copyWith(
                color: tokens.secondaryText,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 18),
            if (hasActiveFilter)
              OutlinedButton(
                onPressed: () {
                  _searchController.clear();
                  widget.controller.setSearchQuery('');
                  widget.controller.setFilterAll();
                },
                style: OutlinedButton.styleFrom(
                  minimumSize: Size(tokens.minHitTarget, tokens.minHitTarget),
                ),
                child: const Text('Show All Notes'),
              )
            else
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 10,
                runSpacing: 10,
                children: <Widget>[
                  FilledButton.icon(
                    onPressed: () => _openNewNotebookModal(context),
                    style: FilledButton.styleFrom(
                      minimumSize:
                          Size(tokens.minHitTarget, tokens.minHitTarget),
                    ),
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('New Notebook'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _isImportingPdf
                        ? null
                        : () => _importPdfAsNotebook(context),
                    style: OutlinedButton.styleFrom(
                      minimumSize:
                          Size(tokens.minHitTarget, tokens.minHitTarget),
                    ),
                    icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
                    label: const Text('Import PDF'),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
