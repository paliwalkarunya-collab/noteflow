import 'dart:async' show unawaited;
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme_tokens.dart';
import '../../core/theme/motion_tokens.dart';
import '../../models/models.dart';
import '../../state/noteflow_controller.dart';
import '../../storage/image_storage.dart';
import '../../storage/notebook_backup.dart';
import '../../storage/pdf_storage.dart';
import 'editor_controller.dart';
import 'export/pdf_export_service.dart';
import 'ink_canvas_painter.dart';
import 'paper_template_painter.dart';
import 'pdf/pdf_color_filter.dart';
import 'pdf/pdf_thumbnail_cache.dart';
import 'study/tape_painter.dart';

class PageGridOverlay extends StatefulWidget {
  const PageGridOverlay({
    super.key,
    required this.noteflowController,
    required this.editorController,
    required this.onClose,
    this.onOpenNotebook,
    this.imageStorage,
    this.pdfStorage,
    this.pdfThumbnailCache,
  });

  final NoteflowController noteflowController;
  final EditorController editorController;
  final VoidCallback onClose;
  final ValueChanged<String>? onOpenNotebook;
  final ImageStorage? imageStorage;
  final PdfStorage? pdfStorage;
  final PdfThumbnailCache? pdfThumbnailCache;

  @override
  State<PageGridOverlay> createState() => _PageGridOverlayState();
}

class _PageGridOverlayState extends State<PageGridOverlay> {
  bool _isSelecting = false;
  final Set<String> _selectedPageIds = <String>{};
  final Map<String, Uint8List?> _imageBytesCache = <String, Uint8List?>{};
  final Set<String> _loadingImageRefs = <String>{};

  ImageStorage get _effectiveImageStorage =>
      widget.imageStorage ?? widget.noteflowController.imageStorage;

  PdfStorage get _effectivePdfStorage =>
      widget.pdfStorage ?? widget.noteflowController.pdfStorage;

  @override
  void initState() {
    super.initState();
    _prefetchPagesImages(widget.editorController.pages);
  }

  @override
  void didUpdateWidget(covariant PageGridOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imageStorage != widget.imageStorage ||
        oldWidget.noteflowController != widget.noteflowController) {
      _imageBytesCache.clear();
      _loadingImageRefs.clear();
    }
    _prefetchPagesImages(widget.editorController.pages);
  }

  void _prefetchPagesImages(List<NotePage> pages) {
    for (final page in pages) {
      for (final img in page.images) {
        final refId = img.imageRefId;
        if (_imageBytesCache.containsKey(refId) ||
            _loadingImageRefs.contains(refId)) {
          continue;
        }
        _loadingImageRefs.add(refId);
        unawaited(_loadImageBytes(refId));
      }
    }
  }

  Future<void> _loadImageBytes(String refId) async {
    try {
      final bytes = await _effectiveImageStorage.loadImageBytes(refId);
      _imageBytesCache[refId] =
          (bytes != null && bytes.isNotEmpty) ? bytes : null;
    } catch (_) {
      _imageBytesCache[refId] = null;
    } finally {
      _loadingImageRefs.remove(refId);
      if (mounted) {
        setState(() {});
      }
    }
  }

  List<int> _targetIndices(List<NotePage> pages) {
    if (_isSelecting) {
      return <int>[
        for (var i = 0; i < pages.length; i++)
          if (_selectedPageIds.contains(pages[i].id)) i,
      ];
    }
    if (pages.isEmpty) {
      return const <int>[];
    }
    return <int>[widget.editorController.currentPageIndex];
  }

  void _toggleSelectMode() {
    setState(() {
      _isSelecting = !_isSelecting;
      if (!_isSelecting) {
        _selectedPageIds.clear();
      }
    });
  }

  void _togglePageSelected(NotePage page) {
    setState(() {
      if (!_selectedPageIds.add(page.id)) {
        _selectedPageIds.remove(page.id);
      }
    });
  }

  void _showStatusSnackBar(String message, {SnackBarAction? action}) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          action: action,
        ),
      );
  }

  Future<void> _handleTagAction(List<NotePage> pages, List<int> targets) async {
    if (targets.isEmpty) {
      return;
    }
    final firstIndex = targets.first;
    final page = pages[firstIndex];
    final result = await showDialog<({bool bookmarked, String? label})>(
      context: context,
      builder: (BuildContext dialogContext) {
        return _PageTagDialog(
          pageNumber: firstIndex + 1,
          initialBookmarked: page.bookmarked,
          initialLabel: page.bookmarkLabel ?? '',
        );
      },
    );
    if (result == null || !mounted) {
      return;
    }
    for (final idx in targets) {
      widget.editorController.setPageTag(
        idx,
        bookmarked: result.bookmarked,
        label: result.label,
      );
    }
  }

  void _handleExtract(List<int> targets) {
    final created = widget.editorController.extractPagesToNotebook(targets);
    if (created == null) {
      return;
    }
    setState(() {
      _selectedPageIds.clear();
      _isSelecting = false;
    });
    final count = created.pages.length;
    _showStatusSnackBar(
      'Extracted $count ${count == 1 ? 'page' : 'pages'} to "${created.title}"',
      action: widget.onOpenNotebook == null
          ? null
          : SnackBarAction(
              label: 'Open',
              onPressed: () {
                widget.onClose();
                widget.onOpenNotebook!(created.id);
              },
            ),
    );
  }

  Future<void> _handleShare(Notebook notebook, List<int> targets) async {
    final pagesToShare = targets.isEmpty
        ? notebook.pages
        : <NotePage>[
            for (var i = 0; i < targets.length; i++)
              notebook.pages[targets[i]].copyWith(index: i),
          ];
    if (pagesToShare.isEmpty) {
      return;
    }
    final transient = notebook.copyWith(
      title: targets.length == notebook.pages.length
          ? notebook.title
          : '${notebook.title} (${pagesToShare.length}p)',
      pages: pagesToShare,
    );
    try {
      final result = await exportNotebookAsPdf(
        transient,
        imageStorage: widget.noteflowController.imageStorage,
        themeTokens: context.tokens,
      );
      if (!mounted) {
        return;
      }
      _showStatusSnackBar(
        result.savedPath != null
            ? 'Exported ${result.fileName}'
            : 'Shared ${result.fileName}',
      );
    } catch (_) {
      final jsonStr = encodeNotebookBackup(transient);
      await Clipboard.setData(ClipboardData(text: jsonStr));
      if (!mounted) {
        return;
      }
      _showStatusSnackBar(
        'Copied ${pagesToShare.length} ${pagesToShare.length == 1 ? 'page' : 'pages'} backup JSON to clipboard',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final editor = widget.editorController;

    return AnimatedBuilder(
      animation: Listenable.merge(<Listenable>[
        widget.noteflowController,
        editor,
      ]),
      builder: (BuildContext context, _) {
        final notebook = editor.notebook;
        final pages = editor.pages;
        if (notebook == null || pages.isEmpty) {
          return const SizedBox.shrink();
        }

        // Prune stale selected IDs after deletions/undo.
        final validIds = pages.map((NotePage p) => p.id).toSet();
        _selectedPageIds.removeWhere((String id) => !validIds.contains(id));
        _prefetchPagesImages(pages);

        final targets = _targetIndices(pages);
        final hasTarget = targets.isNotEmpty;
        final canRemoveTargets =
            hasTarget && (pages.length - targets.length) >= 1;
        final afterInsertIndex = targets.isNotEmpty
            ? targets.last
            : editor.currentPageIndex;

        return Material(
          color: tokens.canvasBackground,
          child: Column(
            children: <Widget>[
              // Header bar: Close (X), Undo, Redo, centered Title, Select toggle.
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: tokens.sidebarSurface,
                  border: Border(
                    bottom: BorderSide(
                      color: tokens.hairlineDivider,
                      width: tokens.hairlineWidth,
                    ),
                  ),
                ),
                child: Row(
                  children: <Widget>[
                    Tooltip(
                      message: 'Close Page Grid',
                      child: IconButton(
                        onPressed: widget.onClose,
                        constraints: const BoxConstraints(
                          minWidth: 44,
                          minHeight: 44,
                        ),
                        icon: const Icon(Icons.close, size: 22),
                      ),
                    ),
                    Tooltip(
                      message: 'Undo page action',
                      child: IconButton(
                        onPressed:
                            editor.canUndoPageList ? editor.undoPageList : null,
                        constraints: const BoxConstraints(
                          minWidth: 44,
                          minHeight: 44,
                        ),
                        icon: const Icon(Icons.undo, size: 20),
                      ),
                    ),
                    Tooltip(
                      message: 'Redo page action',
                      child: IconButton(
                        onPressed:
                            editor.canRedoPageList ? editor.redoPageList : null,
                        constraints: const BoxConstraints(
                          minWidth: 44,
                          minHeight: 44,
                        ),
                        icon: const Icon(Icons.redo, size: 20),
                      ),
                    ),
                    Expanded(
                      child: Center(
                        child: Text(
                          _isSelecting && _selectedPageIds.isNotEmpty
                              ? '${_selectedPageIds.length} Selected'
                              : notebook.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: _toggleSelectMode,
                      style: TextButton.styleFrom(
                        minimumSize: const Size(56, 44),
                        backgroundColor:
                            _isSelecting ? tokens.accentSoft : null,
                        foregroundColor:
                            _isSelecting ? tokens.accent : tokens.primaryText,
                      ),
                      child: Text(_isSelecting ? 'Done' : 'Select'),
                    ),
                  ],
                ),
              ),

              // Action ribbon: + Insert, Cut, Copy, Paste, Rotate, # Tag, Delete, Extract, Share.
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                decoration: BoxDecoration(
                  color: tokens.cardSurface,
                  border: Border(
                    bottom: BorderSide(
                      color: tokens.hairlineDivider,
                      width: tokens.hairlineWidth,
                    ),
                  ),
                ),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      _RibbonActionButton(
                        icon: Icons.add_box_outlined,
                        label: '+ Insert',
                        onPressed: () {
                          editor.insertBlankPageAfter(afterInsertIndex);
                        },
                      ),
                      _RibbonActionButton(
                        icon: Icons.content_cut,
                        label: 'Cut',
                        onPressed: canRemoveTargets
                            ? () {
                                editor.cutPages(targets);
                                setState(() => _selectedPageIds.clear());
                              }
                            : null,
                      ),
                      _RibbonActionButton(
                        icon: Icons.content_copy,
                        label: 'Copy',
                        onPressed: hasTarget
                            ? () {
                                editor.copyPages(targets);
                                _showStatusSnackBar(
                                  'Copied ${targets.length} ${targets.length == 1 ? 'page' : 'pages'}',
                                );
                              }
                            : null,
                      ),
                      _RibbonActionButton(
                        icon: Icons.content_paste,
                        label: 'Paste',
                        onPressed: editor.hasCopiedPages
                            ? () {
                                editor.pastePages(afterIndex: afterInsertIndex);
                              }
                            : null,
                      ),
                      _RibbonActionButton(
                        icon: Icons.rotate_right,
                        label: 'Rotate',
                        onPressed: hasTarget
                            ? () => editor.rotatePages(targets)
                            : null,
                      ),
                      _RibbonActionButton(
                        icon: Icons.tag,
                        label: '# Tag',
                        onPressed: hasTarget
                            ? () => unawaited(_handleTagAction(pages, targets))
                            : null,
                      ),
                      _RibbonActionButton(
                        icon: Icons.delete_outline,
                        label: 'Delete',
                        destructive: true,
                        onPressed: canRemoveTargets
                            ? () {
                                editor.deletePages(targets);
                                setState(() => _selectedPageIds.clear());
                              }
                            : null,
                      ),
                      _RibbonActionButton(
                        icon: Icons.drive_file_move_outlined,
                        label: 'Extract',
                        onPressed: hasTarget
                            ? () => _handleExtract(targets)
                            : null,
                      ),
                      _RibbonActionButton(
                        icon: Icons.ios_share,
                        label: 'Share',
                        onPressed: () =>
                            unawaited(_handleShare(notebook, targets)),
                      ),
                    ],
                  ),
                ),
              ),

              // Responsive page thumbnail grid.
              Expanded(
                child: LayoutBuilder(
                  builder: (BuildContext context, BoxConstraints constraints) {
                    final width = constraints.maxWidth;
                    final crossAxisCount = width < 520
                        ? 2
                        : (width < 760 ? 3 : 4);
                    return GridView.builder(
                      padding: const EdgeInsets.all(14),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: crossAxisCount,
                        crossAxisSpacing: 14,
                        mainAxisSpacing: 16,
                        childAspectRatio: 0.72,
                      ),
                      itemCount: pages.length,
                      itemBuilder: (BuildContext context, int index) {
                        final page = pages[index];
                        final isActive = index == editor.currentPageIndex;
                        final isSelected = _selectedPageIds.contains(page.id);
                        return _GridThumbnailEntrance(
                          key: ValueKey<String>('grid-page-${page.id}'),
                          index: index,
                          child: _DraggablePageGridCard(
                            index: index,
                            page: page,
                            imageBytesCache: _imageBytesCache,
                            pdfStorage: _effectivePdfStorage,
                            pdfThumbnailCache: widget.pdfThumbnailCache,
                            isActive: isActive,
                            isSelecting: _isSelecting,
                            isSelected: isSelected,
                            tokens: tokens,
                            smartPdfDarkMode:
                                widget.noteflowController.settings.smartPdfDarkMode,
                            onTap: () {
                              if (_isSelecting) {
                                _togglePageSelected(page);
                              } else {
                                editor.selectPage(index);
                                widget.onClose();
                              }
                            },
                            onAcceptReorder: (int oldIndex) {
                              editor.reorderPage(oldIndex, index);
                            },
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _RibbonActionButton extends StatelessWidget {
  const _RibbonActionButton({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.destructive = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final enabled = onPressed != null;
    final color = !enabled
        ? tokens.mutedText
        : (destructive ? tokens.destructive : tokens.primaryText);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(10),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 52, minHeight: 44),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Icon(icon, size: 18, color: color),
                const SizedBox(height: 2),
                Text(
                  label,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: color,
                        fontWeight: FontWeight.w500,
                      ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _GridThumbnailEntrance extends StatefulWidget {
  const _GridThumbnailEntrance({
    super.key,
    required this.index,
    required this.child,
  });

  final int index;
  final Widget child;

  @override
  State<_GridThumbnailEntrance> createState() => _GridThumbnailEntranceState();
}

class _GridThumbnailEntranceState extends State<_GridThumbnailEntrance>
    with SingleTickerProviderStateMixin {
  static const int _maxStaggeredItems = 12;
  late final AnimationController _controller;
  late final Animation<double> _curved;
  bool _hasStarted = false;

  @override
  void initState() {
    super.initState();
    final staggerIndex = math.min(widget.index, _maxStaggeredItems - 1);
    final delayMs = widget.index < _maxStaggeredItems ? staggerIndex * 18 : 0;
    const baseMs = 190;
    final totalMs = math.max(baseMs, baseMs + delayMs);
    final beginFraction = totalMs == 0 ? 0.0 : delayMs / totalMs;
    _controller = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: totalMs),
    );
    _curved = CurvedAnimation(
      parent: _controller,
      curve: Interval(
        beginFraction.clamp(0.0, 0.85),
        1.0,
        curve: MotionTokens.power3Out,
      ),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final skip =
        MotionTokens.isDisabled(context) || widget.index >= _maxStaggeredItems;
    if (skip) {
      _controller.duration = Duration.zero;
      _controller.value = 1.0;
      _hasStarted = true;
    } else if (!_hasStarted) {
      _hasStarted = true;
      _controller.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    if (_curved case final CurvedAnimation c) {
      c.dispose();
    }
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MotionTokens.isDisabled(context) ||
        widget.index >= _maxStaggeredItems) {
      return widget.child;
    }
    return FadeTransition(
      opacity: _curved,
      child: ScaleTransition(
        scale: Tween<double>(begin: 0.95, end: 1.0).animate(_curved),
        child: widget.child,
      ),
    );
  }
}

class _DraggablePageGridCard extends StatefulWidget {
  const _DraggablePageGridCard({
    required this.index,
    required this.page,
    required this.imageBytesCache,
    required this.pdfStorage,
    this.pdfThumbnailCache,
    required this.isActive,
    required this.isSelecting,
    required this.isSelected,
    required this.tokens,
    required this.smartPdfDarkMode,
    required this.onTap,
    required this.onAcceptReorder,
  });

  final int index;
  final NotePage page;
  final Map<String, Uint8List?> imageBytesCache;
  final PdfStorage pdfStorage;
  final PdfThumbnailCache? pdfThumbnailCache;
  final bool isActive;
  final bool isSelecting;
  final bool isSelected;
  final AppThemeTokens tokens;
  final bool smartPdfDarkMode;
  final VoidCallback onTap;
  final ValueChanged<int> onAcceptReorder;

  @override
  State<_DraggablePageGridCard> createState() => _DraggablePageGridCardState();
}

class _DraggablePageGridCardState extends State<_DraggablePageGridCard> {
  bool _isDragTargetHover = false;

  @override
  Widget build(BuildContext context) {
    final page = widget.page;
    final tokens = widget.tokens;
    final card = _buildCard(context, page, tokens);

    return DragTarget<int>(
      onWillAcceptWithDetails: (DragTargetDetails<int> details) {
        final accept = details.data != widget.index;
        if (accept && !_isDragTargetHover) {
          setState(() => _isDragTargetHover = true);
        }
        return accept;
      },
      onLeave: (_) {
        if (_isDragTargetHover) {
          setState(() => _isDragTargetHover = false);
        }
      },
      onAcceptWithDetails: (DragTargetDetails<int> details) {
        setState(() => _isDragTargetHover = false);
        widget.onAcceptReorder(details.data);
      },
      builder: (BuildContext context, List<int?> candidateData, _) {
        return LongPressDraggable<int>(
          data: widget.index,
          feedback: SizedBox(
            width: 140,
            height: 190,
            child: Opacity(
              opacity: 0.85,
              child: Material(
                color: Colors.transparent,
                child: card,
              ),
            ),
          ),
          childWhenDragging: Opacity(opacity: 0.35, child: card),
          child: card,
        );
      },
    );
  }

  Widget _buildCard(
    BuildContext context,
    NotePage page,
    AppThemeTokens tokens,
  ) {
    final paperColor = page.paperColorValue == kThemePaperColorSentinel
        ? tokens.paperSurface
        : Color(page.paperColorValue);
    final lineColor = page.templateLineColorValue == null
        ? tokens.templateLineColor
        : Color(page.templateLineColorValue!);
    final invertPdf = shouldApplySmartPdfDarkMode(
      smartPdfDarkMode: widget.smartPdfDarkMode,
      themeMode: tokens.mode,
    );
    final isDarkPaper = page.isPdfPage
        ? invertPdf
        : paperColor.computeLuminance() < 0.35;
    final logicalSize = page.effectiveLogicalSize;
    final highlightBorder = _isDragTargetHover ||
        (widget.isSelecting ? widget.isSelected : widget.isActive);

    return GestureDetector(
      onTap: widget.onTap,
      child: Column(
        children: <Widget>[
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: tokens.cardSurface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: highlightBorder ? tokens.accent : tokens.hairlineDivider,
                  width: highlightBorder ? 2.5 : tokens.hairlineWidth,
                ),
                boxShadow: <BoxShadow>[
                  BoxShadow(
                    color: tokens.shadowColor,
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Stack(
                  fit: StackFit.expand,
                  children: <Widget>[
                    Container(
                      color: tokens.canvasBackground,
                      padding: const EdgeInsets.all(6),
                      child: FittedBox(
                        fit: BoxFit.contain,
                        child: RotatedBox(
                          quarterTurns: page.rotationQuarterTurns,
                          child: SizedBox(
                            width: logicalSize.width,
                            height: logicalSize.height,
                            child: Stack(
                              children: <Widget>[
                                CustomPaint(
                                  size: logicalSize,
                                  painter: PaperTemplatePainter(
                                    template: page.template,
                                    paperColor: paperColor,
                                    lineColor: lineColor,
                                    spacing: page.templateSpacing,
                                    lineOpacity: page.templateLineOpacity,
                                    showMarginLine:
                                        page.canvasMode !=
                                                CanvasMode.infiniteCanvas &&
                                            page.showMarginLine,
                                  ),
                                ),
                                if (page.isPdfPage)
                                  PdfPageThumbnail(
                                    key: ValueKey<String>(
                                      'grid-page-pdf-${page.id}-${page.pdfDocumentId}-${page.pdfPageNumber}',
                                    ),
                                    pdfStorage: widget.pdfStorage,
                                    pdfDocumentId: page.pdfDocumentId!,
                                    pdfPageNumber: page.pdfPageNumber!,
                                    width: logicalSize.width,
                                    height: logicalSize.height,
                                    invertColors: invertPdf,
                                    fallbackColor: invertPdf
                                        ? const Color(0xFF1A1B1E)
                                        : Colors.white,
                                    cache: widget.pdfThumbnailCache,
                                  ),
                                for (final img in page.images)
                                  _buildThumbnailPageImage(
                                    img: img,
                                    pageId: page.id,
                                    tokens: tokens,
                                  ),
                                CustomPaint(
                                  size: logicalSize,
                                  painter: InkCanvasPainter(
                                    layers: page.layers,
                                    isDarkPaper: isDarkPaper,
                                  ),
                                ),
                                StudyTapesOverlay(
                                  tapes: page.tapes,
                                  canvasSize: logicalSize,
                                ),
                                for (final box in page.textBoxes)
                                  Positioned(
                                    left: box.x,
                                    top: box.y,
                                    child: KeyedSubtree(
                                      key: ValueKey<String>(
                                        'grid-page-textbox-${page.id}-${box.id}',
                                      ),
                                      child: SizedBox(
                                        width: box.width,
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 4,
                                          ),
                                          child: Text(
                                            box.text,
                                            style: TextStyle(
                                              color: Color(box.colorValue),
                                              fontSize: box.fontSize,
                                              fontWeight: box.bold
                                                  ? FontWeight.w700
                                                  : FontWeight.w400,
                                              fontStyle: box.italic
                                                  ? FontStyle.italic
                                                  : FontStyle.normal,
                                              height: 1.35,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (page.isPdfPage)
                      Positioned(
                        left: 6,
                        bottom: 6,
                        child: IgnorePointer(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: tokens.floatingToolbarSurface
                                  .withValues(alpha: 0.84),
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(
                                color: tokens.hairlineDivider
                                    .withValues(alpha: 0.7),
                              ),
                            ),
                            child: Text(
                              'PDF ${page.pdfPageNumber}',
                              style: Theme.of(context)
                                  .textTheme
                                  .labelSmall
                                  ?.copyWith(
                                    fontSize: 9,
                                    color: tokens.secondaryText,
                                  ),
                            ),
                          ),
                        ),
                      ),
                    if (page.bookmarked)
                      Positioned(
                        left: 6,
                        top: 6,
                        child: Icon(
                          Icons.bookmark,
                          size: 16,
                          color: tokens.accent,
                        ),
                      ),
                    if (widget.isSelecting)
                      Positioned(
                        right: 6,
                        top: 6,
                        child: Container(
                          width: 22,
                          height: 22,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: widget.isSelected
                                ? tokens.accent
                                : tokens.floatingToolbarSurface,
                            border: Border.all(
                              color: widget.isSelected
                                  ? tokens.accent
                                  : tokens.hairlineDivider,
                              width: 1.5,
                            ),
                          ),
                          child: widget.isSelected
                              ? const Icon(
                                  Icons.check,
                                  size: 14,
                                  color: Colors.white,
                                )
                              : null,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Text(
                '${widget.index + 1}',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: widget.isActive
                          ? tokens.accent
                          : tokens.primaryText,
                      fontWeight: widget.isActive
                          ? FontWeight.w700
                          : FontWeight.w500,
                    ),
              ),
              if (page.bookmarkLabel != null &&
                  page.bookmarkLabel!.isNotEmpty) ...<Widget>[
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    page.bookmarkLabel!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: tokens.accent,
                        ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildThumbnailPageImage({
    required PageImage img,
    required String pageId,
    required AppThemeTokens tokens,
  }) {
    final bytes = widget.imageBytesCache[img.imageRefId];
    final spanX =
        (img.cropRight - img.cropLeft).clamp(PageImage.minCropSpan, 1.0);
    final spanY =
        (img.cropBottom - img.cropTop).clamp(PageImage.minCropSpan, 1.0);
    final totalW = img.width / spanX;
    final totalH = img.height / spanY;

    final placeholder = DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.cardSurface.withValues(alpha: 0.7),
        border: Border.all(
          color: tokens.hairlineDivider,
          width: tokens.hairlineWidth,
        ),
      ),
      child: Center(
        child: Icon(
          Icons.image_outlined,
          size: math.min(24.0, math.min(img.width, img.height) * 0.35),
          color: tokens.mutedText,
        ),
      ),
    );

    final content = (bytes == null || bytes.isEmpty)
        ? placeholder
        : ClipRect(
            child: Stack(
              children: <Widget>[
                Positioned(
                  left: -img.cropLeft * totalW,
                  top: -img.cropTop * totalH,
                  width: totalW,
                  height: totalH,
                  child: Image.memory(
                    bytes,
                    fit: BoxFit.fill,
                    cacheWidth: 360,
                    gaplessPlayback: true,
                    errorBuilder: (
                      BuildContext context,
                      Object error,
                      StackTrace? stackTrace,
                    ) =>
                        placeholder,
                  ),
                ),
              ],
            ),
          );

    return Positioned(
      left: img.x,
      top: img.y,
      width: img.width,
      height: img.height,
      child: KeyedSubtree(
        key: ValueKey<String>('grid-page-image-$pageId-${img.id}'),
        child: content,
      ),
    );
  }
}

class _PageTagDialog extends StatefulWidget {
  const _PageTagDialog({
    required this.pageNumber,
    required this.initialBookmarked,
    required this.initialLabel,
  });

  final int pageNumber;
  final bool initialBookmarked;
  final String initialLabel;

  @override
  State<_PageTagDialog> createState() => _PageTagDialogState();
}

class _PageTagDialogState extends State<_PageTagDialog> {
  late bool _bookmarked;
  late TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _bookmarked = widget.initialBookmarked;
    _controller = TextEditingController(text: widget.initialLabel);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Tag Page ${widget.pageNumber}'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Bookmark page'),
            value: _bookmarked,
            onChanged: (bool value) => setState(() => _bookmarked = value),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _controller,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'Page tag / label',
              hintText: '#important or Lecture 2',
            ),
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            final text = _controller.text.trim();
            Navigator.of(context).pop((
              bookmarked: _bookmarked || text.isNotEmpty,
              label: text.isEmpty ? null : text,
            ));
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}
