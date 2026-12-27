import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme_tokens.dart';
import '../../models/models.dart';
import '../../storage/pdf_storage.dart';
import '../editor/ink/layer_picture_cache.dart';
import '../editor/ink_canvas_painter.dart';
import '../editor/pdf/pdf_color_filter.dart';
import '../editor/pdf/pdf_thumbnail_cache.dart';

/// Renders a crisp miniature drafting-grid accent used by
/// [NotebookCoverStyle.cleanGridAccent] on both cards and cover preview tiles.
class CoverGridAccentPainter extends CustomPainter {
  const CoverGridAccentPainter({
    required this.lineColor,
    this.spacing = 8.0,
  });

  final Color lineColor;
  final double spacing;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = lineColor
      ..strokeWidth = 0.75
      ..style = PaintingStyle.stroke;

    for (var x = spacing; x < size.width; x += spacing) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (var y = spacing; y < size.height; y += spacing) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(covariant CoverGridAccentPainter oldDelegate) {
    return oldDelegate.lineColor != lineColor ||
        oldDelegate.spacing != spacing;
  }
}

class NotebookCard extends StatelessWidget {
  const NotebookCard({
    super.key,
    required this.notebook,
    required this.onTap,
    required this.onTogglePin,
    required this.onDelete,
    this.onEdit,
    this.onExport,
    this.onExportPdf,
    this.onLongPress,
    this.isSelectionMode = false,
    this.isSelected = false,
    this.isTrashMode = false,
    this.trashDaysRemaining,
    this.onRestore,
    this.pdfStorage,
    this.smartPdfDarkMode = false,
    this.pdfThumbnailCache,
    this.inkPictureCache,
  });

  final Notebook notebook;
  final VoidCallback onTap;
  final VoidCallback onTogglePin;
  final VoidCallback onDelete;
  final VoidCallback? onEdit;
  final VoidCallback? onExport;
  final VoidCallback? onExportPdf;
  final VoidCallback? onLongPress;
  final bool isSelectionMode;
  final bool isSelected;
  final bool isTrashMode;
  final int? trashDaysRemaining;
  final VoidCallback? onRestore;
  final PdfStorage? pdfStorage;
  final bool smartPdfDarkMode;
  final PdfThumbnailCache? pdfThumbnailCache;
  final LayerPictureCache? inkPictureCache;

  String _modeAndTemplateLabel() {
    if (notebook.pages.isEmpty) {
      return 'Fixed';
    }
    final firstPage = notebook.pages.first;
    final modeText =
        firstPage.canvasMode == CanvasMode.fixedPage ? 'Fixed' : 'Infinite';
    final templateText = switch (firstPage.template) {
      PaperTemplate.blank => 'Blank',
      PaperTemplate.dotted => 'Dotted',
      PaperTemplate.grid => 'Grid',
      PaperTemplate.lined => 'Lined',
    };
    return '$modeText · $templateText';
  }

  String _pageCountLabel() {
    final count = notebook.pages.length;
    return count == 1 ? '1 page' : '$count pages';
  }

  String _formattedDate(DateTime date) {
    const months = <String>[
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final local = date.toLocal();
    return '${months[local.month - 1]} ${local.day}';
  }

  String _daysLeftLabel(int daysLeft) {
    if (daysLeft <= 0) {
      return 'Expires today';
    }
    if (daysLeft == 1) {
      return '1 day left';
    }
    return '$daysLeft days left';
  }

  Widget? _buildPdfCoverPreview(AppThemeTokens tokens) {
    if (notebook.pages.isEmpty) {
      return null;
    }
    final firstPage = notebook.pages.first;
    final storage = pdfStorage;
    if (!firstPage.isPdfPage || storage == null) {
      return null;
    }
    return _PdfCoverPreview(
      notebookId: notebook.id,
      firstPage: firstPage,
      pdfStorage: storage,
      tokens: tokens,
      smartPdfDarkMode: smartPdfDarkMode,
      pdfThumbnailCache: pdfThumbnailCache,
      inkPictureCache: inkPictureCache,
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final textTheme = Theme.of(context).textTheme;
    final coverColor = Color(notebook.coverColorValue);
    final pdfCoverPreview = _buildPdfCoverPreview(tokens);
    final borderColor =
        isSelectionMode && isSelected ? tokens.accent : tokens.hairlineDivider;
    final borderWidth =
        isSelectionMode && isSelected ? 2.0 : tokens.hairlineWidth;

    final bodyContent = Padding(
      padding: EdgeInsets.fromLTRB(
        notebook.coverStyle == NotebookCoverStyle.subtleSpine ? 14 : 16,
        notebook.coverStyle == NotebookCoverStyle.cleanGridAccent ? 8 : 12,
        8,
        8,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    notebook.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.titleMedium?.copyWith(
                      color: tokens.primaryText,
                      height: 1.25,
                    ),
                  ),
                ),
              ),
              if (isSelectionMode)
                SizedBox(
                  width: tokens.minHitTarget,
                  height: tokens.minHitTarget,
                  child: Center(
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 140),
                      width: 24,
                      height: 24,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: isSelected ? tokens.accent : Colors.transparent,
                        border: Border.all(
                          color: isSelected ? tokens.accent : tokens.mutedText,
                          width: isSelected ? 0 : 1.5,
                        ),
                      ),
                      child: isSelected
                          ? const Icon(
                              Icons.check,
                              size: 16,
                              color: Color(0xFFFFFFFF),
                            )
                          : null,
                    ),
                  ),
                )
              else if (isTrashMode)
                Padding(
                  padding: const EdgeInsets.only(top: 6, right: 4),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.destructive.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      _daysLeftLabel(
                        trashDaysRemaining ?? notebook.trashDaysRemaining(),
                      ),
                      maxLines: 1,
                      style: textTheme.labelSmall?.copyWith(
                        color: tokens.destructive,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                )
              else
                IconButton(
                  tooltip: notebook.pinned ? 'Unpin notebook' : 'Pin notebook',
                  onPressed: onTogglePin,
                  constraints: BoxConstraints(
                    minWidth: tokens.minHitTarget,
                    minHeight: tokens.minHitTarget,
                  ),
                  icon: Icon(
                    notebook.pinned ? Icons.push_pin : Icons.push_pin_outlined,
                    size: 19,
                    color: notebook.pinned ? tokens.accent : tokens.mutedText,
                  ),
                ),
            ],
          ),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: <Widget>[
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: tokens.sidebarSurface,
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: tokens.hairlineDivider,
                                width: tokens.hairlineWidth,
                              ),
                            ),
                            child: Text(
                              _modeAndTemplateLabel(),
                              style: textTheme.labelSmall?.copyWith(
                                color: tokens.secondaryText,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                          Text(
                            _pageCountLabel(),
                            style: textTheme.labelMedium?.copyWith(
                              color: tokens.secondaryText,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Expanded(
                        child: notebook.tags.isEmpty
                            ? const SizedBox.shrink()
                            : SingleChildScrollView(
                                physics: const NeverScrollableScrollPhysics(),
                                child: Wrap(
                                  spacing: 6,
                                  runSpacing: 6,
                                  children: notebook.tags.map((String tag) {
                                    return Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: tokens.accentSoft,
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        tag,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: textTheme.labelSmall?.copyWith(
                                          color: tokens.accent,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    );
                                  }).toList(),
                                ),
                              ),
                      ),
                    ],
                  ),
                ),
                if (pdfCoverPreview != null) ...<Widget>[
                  const SizedBox(width: 8),
                  Padding(
                    padding: const EdgeInsets.only(top: 6, bottom: 2),
                    child: pdfCoverPreview,
                  ),
                ],
              ],
            ),
          ),
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  isTrashMode && notebook.deletedAt != null
                      ? 'Deleted ${_formattedDate(notebook.deletedAt!)}'
                      : 'Updated ${_formattedDate(notebook.updatedAt)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelSmall?.copyWith(
                    color: tokens.mutedText,
                  ),
                ),
              ),
              if (!isSelectionMode && isTrashMode) ...<Widget>[
                IconButton(
                  key: ValueKey<String>('trash-restore-${notebook.id}'),
                  tooltip: 'Restore notebook',
                  onPressed: onRestore,
                  constraints: BoxConstraints(
                    minWidth: tokens.minHitTarget,
                    minHeight: tokens.minHitTarget,
                  ),
                  icon: Icon(
                    Icons.restore_from_trash_outlined,
                    size: 20,
                    color: tokens.accent,
                  ),
                ),
                IconButton(
                  key: ValueKey<String>('trash-delete-forever-${notebook.id}'),
                  tooltip: 'Delete permanently',
                  onPressed: onDelete,
                  constraints: BoxConstraints(
                    minWidth: tokens.minHitTarget,
                    minHeight: tokens.minHitTarget,
                  ),
                  icon: Icon(
                    Icons.delete_forever_outlined,
                    size: 20,
                    color: tokens.destructive,
                  ),
                ),
              ] else if (!isSelectionMode)
                SizedBox(
                  width: tokens.minHitTarget,
                  height: tokens.minHitTarget,
                  child: PopupMenuButton<String>(
                    tooltip: 'Notebook options',
                    padding: EdgeInsets.zero,
                    icon: Icon(
                      Icons.more_horiz,
                      size: 19,
                      color: tokens.mutedText,
                    ),
                    onSelected: (String value) {
                      switch (value) {
                        case 'edit':
                          onEdit?.call();
                        case 'export_pdf':
                          onExportPdf?.call();
                        case 'export':
                          onExport?.call();
                        case 'delete':
                          onDelete();
                      }
                    },
                    itemBuilder: (BuildContext context) {
                      return <PopupMenuEntry<String>>[
                        if (onEdit != null)
                          const PopupMenuItem<String>(
                            value: 'edit',
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Icon(Icons.edit_outlined, size: 18),
                                SizedBox(width: 10),
                                Flexible(
                                  child: Text(
                                    'Edit cover & details',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        if (onExportPdf != null)
                          const PopupMenuItem<String>(
                            value: 'export_pdf',
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Icon(Icons.ios_share_outlined, size: 18),
                                SizedBox(width: 10),
                                Flexible(
                                  child: Text(
                                    'Export (PDF / HTML)',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        if (onExport != null)
                          const PopupMenuItem<String>(
                            value: 'export',
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Icon(Icons.download_outlined, size: 18),
                                SizedBox(width: 10),
                                Flexible(
                                  child: Text(
                                    'Export .noteflow.json',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        if (onEdit != null || onExport != null || onExportPdf != null)
                          const PopupMenuDivider(),
                        PopupMenuItem<String>(
                          value: 'delete',
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Icon(
                                Icons.delete_outline,
                                size: 18,
                                color: tokens.destructive,
                              ),
                              const SizedBox(width: 10),
                              Flexible(
                                child: Text(
                                  'Delete',
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: tokens.destructive),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ];
                    },
                  ),
                )
              else
                const SizedBox(height: 44),
            ],
          ),
        ],
      ),
    );

    final Widget innerLayout = switch (notebook.coverStyle) {
      NotebookCoverStyle.minimalSolid => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Container(height: 5, color: coverColor),
            Expanded(child: bodyContent),
          ],
        ),
      NotebookCoverStyle.subtleSpine => Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SizedBox(
              width: 11,
              child: DecoratedBox(
                decoration: BoxDecoration(color: coverColor),
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Container(
                    width: 1.5,
                    color: const Color(0x38FFFFFF),
                  ),
                ),
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Container(
                    height: 1,
                    color: coverColor.withValues(alpha: 0.25),
                  ),
                  Expanded(child: bodyContent),
                ],
              ),
            ),
          ],
        ),
      NotebookCoverStyle.cleanGridAccent => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SizedBox(
              height: 18,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: coverColor.withValues(alpha: 0.14),
                  border: Border(
                    bottom: BorderSide(
                      color: coverColor.withValues(alpha: 0.45),
                      width: 1,
                    ),
                  ),
                ),
                child: CustomPaint(
                  painter: CoverGridAccentPainter(
                    lineColor: coverColor.withValues(alpha: 0.24),
                    spacing: 9,
                  ),
                ),
              ),
            ),
            Expanded(child: bodyContent),
          ],
        ),
    };

    return RepaintBoundary(
      child: Material(
        color: isSelectionMode && isSelected
            ? tokens.accentSoft.withValues(alpha: 0.35)
            : tokens.cardSurface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: borderColor,
            width: borderWidth,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          borderRadius: BorderRadius.circular(12),
          child: innerLayout,
        ),
      ),
    );
  }
}

class _PdfCoverPreview extends StatefulWidget {
  const _PdfCoverPreview({
    required this.notebookId,
    required this.firstPage,
    required this.pdfStorage,
    required this.tokens,
    required this.smartPdfDarkMode,
    this.pdfThumbnailCache,
    this.inkPictureCache,
  });

  final String notebookId;
  final NotePage firstPage;
  final PdfStorage pdfStorage;
  final AppThemeTokens tokens;
  final bool smartPdfDarkMode;
  final PdfThumbnailCache? pdfThumbnailCache;
  final LayerPictureCache? inkPictureCache;

  @override
  State<_PdfCoverPreview> createState() => _PdfCoverPreviewState();
}

class _PdfCoverPreviewState extends State<_PdfCoverPreview> {
  static final LayerPictureCache _sharedCoverInkCache =
      LayerPictureCache(maxEntries: 28);
  static int _activeSharedCoverUsers = 0;

  bool _retainedSharedCache = false;

  @override
  void initState() {
    super.initState();
    if (widget.inkPictureCache == null) {
      _retainSharedCache();
    }
  }

  @override
  void didUpdateWidget(covariant _PdfCoverPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    final needsShared = widget.inkPictureCache == null;
    if (needsShared && !_retainedSharedCache) {
      _retainSharedCache();
    } else if (!needsShared && _retainedSharedCache) {
      _releaseSharedCache();
    }
  }

  void _retainSharedCache() {
    _retainedSharedCache = true;
    _activeSharedCoverUsers++;
  }

  void _releaseSharedCache() {
    if (!_retainedSharedCache) {
      return;
    }
    _retainedSharedCache = false;
    _activeSharedCoverUsers--;
    if (_activeSharedCoverUsers <= 0) {
      _activeSharedCoverUsers = 0;
      _sharedCoverInkCache.clear();
    }
  }

  @override
  void dispose() {
    _releaseSharedCache();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final firstPage = widget.firstPage;
    final tokens = widget.tokens;
    final logicalSize = firstPage.effectiveLogicalSize;
    final invertPdf = shouldApplySmartPdfDarkMode(
      smartPdfDarkMode: widget.smartPdfDarkMode,
      themeMode: tokens.mode,
    );
    final effectiveInkCache = (widget.inkPictureCache ?? _sharedCoverInkCache)
        .scoped('${widget.notebookId}:${firstPage.id}');

    return RepaintBoundary(
      child: Container(
        key: ValueKey<String>('notebook-pdf-cover-preview-${widget.notebookId}'),
        width: 54,
        margin: const EdgeInsets.only(right: 4),
        decoration: BoxDecoration(
          color: invertPdf ? const Color(0xFF1A1B1E) : Colors.white,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: tokens.hairlineDivider,
            width: tokens.hairlineWidth,
          ),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: tokens.shadowColor,
              blurRadius: 4,
              offset: const Offset(0, 1),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            FittedBox(
              fit: BoxFit.contain,
              child: RotatedBox(
                quarterTurns: firstPage.rotationQuarterTurns,
                child: SizedBox(
                  width: logicalSize.width,
                  height: logicalSize.height,
                  child: Stack(
                    children: <Widget>[
                      PdfPageThumbnail(
                        key: ValueKey<String>(
                          'cover-pdf-${widget.notebookId}-${firstPage.pdfDocumentId}-${firstPage.pdfPageNumber}',
                        ),
                        pdfStorage: widget.pdfStorage,
                        pdfDocumentId: firstPage.pdfDocumentId!,
                        pdfPageNumber: firstPage.pdfPageNumber!,
                        width: logicalSize.width,
                        height: logicalSize.height,
                        invertColors: invertPdf,
                        fallbackColor: invertPdf
                            ? const Color(0xFF1A1B1E)
                            : Colors.white,
                        targetMaxExtentPx: 160,
                        cache: widget.pdfThumbnailCache,
                      ),
                      CustomPaint(
                        size: logicalSize,
                        painter: InkCanvasPainter(
                          layers: firstPage.layers,
                          pictureCache: effectiveInkCache,
                          isDarkPaper: invertPdf,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              right: 3,
              bottom: 3,
              child: IgnorePointer(
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                  decoration: BoxDecoration(
                    color:
                        tokens.floatingToolbarSurface.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(3),
                    border: Border.all(
                      color: tokens.hairlineDivider.withValues(alpha: 0.7),
                    ),
                  ),
                  child: Text(
                    'PDF',
                    style: TextStyle(
                      fontSize: 7.5,
                      fontWeight: FontWeight.w600,
                      color: tokens.secondaryText,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
