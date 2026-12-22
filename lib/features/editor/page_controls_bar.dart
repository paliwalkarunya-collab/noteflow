import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme_tokens.dart';
import '../../core/theme/motion_tokens.dart';
import '../../models/note_page.dart';
import 'editor_controller.dart';
import 'workspace/paper_customizer_dialog.dart';

class PageControlsBar extends StatefulWidget {
  const PageControlsBar({
    super.key,
    required this.editorController,
    this.onInsertPdf,
    this.showSmartPdfDarkToggle = false,
    this.smartPdfDarkMode = false,
    this.onToggleSmartPdfDarkMode,
    this.initiallyExpanded = false,
  });

  final EditorController editorController;
  final VoidCallback? onInsertPdf;
  final bool showSmartPdfDarkToggle;
  final bool smartPdfDarkMode;
  final VoidCallback? onToggleSmartPdfDarkMode;
  final bool initiallyExpanded;

  @override
  State<PageControlsBar> createState() => _PageControlsBarState();
}

class _PageControlsBarState extends State<PageControlsBar> {
  late final ValueNotifier<bool> _isExpandedNotifier;

  @override
  void initState() {
    super.initState();
    _isExpandedNotifier = ValueNotifier<bool>(widget.initiallyExpanded);
    widget.editorController.isDrawingActiveNotifier.addListener(
      _onDrawingActiveChanged,
    );
  }

  @override
  void didUpdateWidget(covariant PageControlsBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.editorController != widget.editorController) {
      oldWidget.editorController.isDrawingActiveNotifier.removeListener(
        _onDrawingActiveChanged,
      );
      widget.editorController.isDrawingActiveNotifier.addListener(
        _onDrawingActiveChanged,
      );
    }
  }

  @override
  void dispose() {
    widget.editorController.isDrawingActiveNotifier.removeListener(
      _onDrawingActiveChanged,
    );
    _isExpandedNotifier.dispose();
    super.dispose();
  }

  void _onDrawingActiveChanged() {
    if (!_isExpandedNotifier.value || !mounted) {
      return;
    }
    if (widget.editorController.isDrawingActiveNotifier.value) {
      _isExpandedNotifier.value = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final editorController = widget.editorController;
    final pages = editorController.pages;
    final page = editorController.currentPage;
    if (page == null || pages.isEmpty) {
      return const SizedBox.shrink();
    }

    final duration = MotionTokens.resolveDuration(
      context,
      MotionTokens.controls,
    );

    return ValueListenableBuilder<bool>(
      valueListenable: _isExpandedNotifier,
      builder: (BuildContext context, bool isExpanded, _) {
        final Widget body = !isExpanded
            ? Tooltip(
                key: const ValueKey<String>('page-controls-collapsed-state'),
                message: 'Expand page controls',
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    key: const ValueKey<String>('page-controls-collapsed-pill'),
                    onTap: () => _isExpandedNotifier.value = true,
                    borderRadius: BorderRadius.circular(22),
                    child: Container(
                      height: 44,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      decoration: BoxDecoration(
                        color: tokens.floatingToolbarSurface
                            .withValues(alpha: 0.90),
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(
                          color: tokens.hairlineDivider,
                          width: tokens.hairlineWidth,
                        ),
                        boxShadow: <BoxShadow>[
                          BoxShadow(
                            color: tokens.shadowColor,
                            blurRadius: 10,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(
                            '${editorController.currentPageIndex + 1} / ${pages.length}',
                            style: Theme.of(context)
                                .textTheme
                                .labelMedium
                                ?.copyWith(
                                  color: tokens.primaryText,
                                  fontWeight: FontWeight.w600,
                                ),
                          ),
                          const SizedBox(width: 6),
                          Icon(
                            Icons.expand_less_rounded,
                            size: 18,
                            color: tokens.secondaryText,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              )
            : Container(
                key: const ValueKey<String>('page-controls-expanded-state'),
                decoration: BoxDecoration(
                  color: tokens.floatingToolbarSurface.withValues(alpha: 0.95),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: tokens.hairlineDivider,
                    width: tokens.hairlineWidth,
                  ),
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                      color: tokens.shadowColor,
                      blurRadius: 10,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      TextButton.icon(
                        onPressed: editorController.addPage,
                        style: TextButton.styleFrom(
                          minimumSize: const Size(44, 44),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('Page'),
                      ),
                      if (widget.onInsertPdf != null)
                        Tooltip(
                          message: 'Insert PDF pages',
                          child: IconButton(
                            onPressed: widget.onInsertPdf,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 44,
                              minHeight: 44,
                            ),
                            icon: Icon(
                              Icons.picture_as_pdf_outlined,
                              size: 19,
                              color: tokens.secondaryText,
                            ),
                          ),
                        ),
                      if (widget.showSmartPdfDarkToggle &&
                          widget.onToggleSmartPdfDarkMode != null)
                        Tooltip(
                          message: widget.smartPdfDarkMode
                              ? 'Disable Smart PDF Dark Mode'
                              : 'Enable Smart PDF Dark Mode',
                          child: IconButton(
                            onPressed: widget.onToggleSmartPdfDarkMode,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 44,
                              minHeight: 44,
                            ),
                            style: IconButton.styleFrom(
                              backgroundColor: widget.smartPdfDarkMode
                                  ? tokens.accentSoft
                                  : null,
                            ),
                            icon: Icon(
                              widget.smartPdfDarkMode
                                  ? Icons.invert_colors
                                  : Icons.invert_colors_off_outlined,
                              size: 19,
                              color: widget.smartPdfDarkMode
                                  ? tokens.accent
                                  : tokens.secondaryText,
                            ),
                          ),
                        ),
                      Container(
                        width: tokens.hairlineWidth,
                        height: 22,
                        margin: const EdgeInsets.symmetric(horizontal: 6),
                        color: tokens.hairlineDivider,
                      ),
                      Tooltip(
                        message: page.bookmarked
                            ? 'Remove bookmark'
                            : 'Bookmark page',
                        child: IconButton(
                          onPressed: editorController.toggleCurrentPageBookmark,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 44,
                            minHeight: 44,
                          ),
                          icon: Icon(
                            page.bookmarked
                                ? Icons.bookmark
                                : Icons.bookmark_border,
                            size: 20,
                            color: page.bookmarked
                                ? tokens.accent
                                : tokens.secondaryText,
                          ),
                        ),
                      ),
                      Container(
                        width: tokens.hairlineWidth,
                        height: 22,
                        margin: const EdgeInsets.symmetric(horizontal: 6),
                        color: tokens.hairlineDivider,
                      ),
                      Tooltip(
                        message: 'Customize paper',
                        child: IconButton(
                          onPressed: () => showPaperCustomizerDialog(
                            context,
                            editorController: editorController,
                          ),
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 44,
                            minHeight: 44,
                          ),
                          icon: Icon(
                            Icons.tune_outlined,
                            size: 19,
                            color: tokens.secondaryText,
                          ),
                        ),
                      ),
                      PopupMenuButton<PaperTemplate>(
                        tooltip: 'Change paper template',
                        initialValue: page.template,
                        onSelected: editorController.setCurrentPageTemplate,
                        constraints: const BoxConstraints(
                          minWidth: 44,
                          minHeight: 44,
                        ),
                        itemBuilder: (BuildContext context) {
                          return <PopupMenuEntry<PaperTemplate>>[
                            for (final template in PaperTemplate.values)
                              PopupMenuItem<PaperTemplate>(
                                value: template,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    Icon(
                                      template == page.template
                                          ? Icons.check
                                          : _templateIcon(template),
                                      size: 18,
                                      color: template == page.template
                                          ? tokens.accent
                                          : tokens.secondaryText,
                                    ),
                                    const SizedBox(width: 10),
                                    Text(_templateLabel(template)),
                                  ],
                                ),
                              ),
                          ];
                        },
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(
                            minWidth: 44,
                            minHeight: 44,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Icon(
                                  _templateIcon(page.template),
                                  size: 18,
                                  color: tokens.secondaryText,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  _templateLabel(page.template),
                                  style: Theme.of(context).textTheme.labelLarge,
                                ),
                                const SizedBox(width: 2),
                                Icon(
                                  Icons.arrow_drop_down,
                                  size: 18,
                                  color: tokens.secondaryText,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      Tooltip(
                        message: 'Collapse page controls',
                        child: IconButton(
                          key: const ValueKey<String>(
                            'page-controls-collapse-button',
                          ),
                          onPressed: () => _isExpandedNotifier.value = false,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 44,
                            minHeight: 44,
                          ),
                          icon: Icon(
                            Icons.expand_more_rounded,
                            size: 20,
                            color: tokens.secondaryText,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );

        final switcher = AnimatedSwitcher(
          duration: duration,
          switchInCurve: MotionTokens.power3Out,
          switchOutCurve: MotionTokens.power3Out,
          transitionBuilder: (Widget child, Animation<double> animation) {
            if (duration == Duration.zero) {
              return child;
            }
            return FadeTransition(
              opacity: animation,
              child: ScaleTransition(
                alignment: Alignment.bottomRight,
                scale: Tween<double>(begin: 0.96, end: 1.0).animate(animation),
                child: child,
              ),
            );
          },
          child: body,
        );
        if (duration == Duration.zero) {
          return switcher;
        }
        return AnimatedSize(
          duration: duration,
          curve: MotionTokens.power3Out,
          alignment: Alignment.bottomRight,
          child: switcher,
        );
      },
    );
  }

  static IconData _templateIcon(PaperTemplate template) {
    switch (template) {
      case PaperTemplate.blank:
        return Icons.crop_square;
      case PaperTemplate.dotted:
        return Icons.grain;
      case PaperTemplate.grid:
        return Icons.grid_4x4;
      case PaperTemplate.lined:
        return Icons.format_align_left;
    }
  }

  static String _templateLabel(PaperTemplate template) {
    switch (template) {
      case PaperTemplate.blank:
        return 'Blank';
      case PaperTemplate.dotted:
        return 'Dotted';
      case PaperTemplate.grid:
        return 'Grid';
      case PaperTemplate.lined:
        return 'Lined';
    }
  }
}
