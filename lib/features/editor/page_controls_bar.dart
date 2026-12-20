import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme_tokens.dart';
import '../../models/note_page.dart';
import 'editor_controller.dart';
import 'workspace/paper_customizer_dialog.dart';

class PageControlsBar extends StatelessWidget {
  const PageControlsBar({
    super.key,
    required this.editorController,
    this.onInsertPdf,
    this.showSmartPdfDarkToggle = false,
    this.smartPdfDarkMode = false,
    this.onToggleSmartPdfDarkMode,
  });

  final EditorController editorController;
  final VoidCallback? onInsertPdf;
  final bool showSmartPdfDarkToggle;
  final bool smartPdfDarkMode;
  final VoidCallback? onToggleSmartPdfDarkMode;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final pages = editorController.pages;
    final page = editorController.currentPage;
    if (page == null || pages.isEmpty) {
      return const SizedBox.shrink();
    }

    final currentIndex = editorController.currentPageIndex;

    return Container(
      decoration: BoxDecoration(
        color: tokens.floatingToolbarSurface,
        borderRadius: BorderRadius.circular(12),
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
            Tooltip(
              message: 'Previous page',
              child: IconButton(
                onPressed: currentIndex > 0
                    ? () => editorController.selectPage(currentIndex - 1)
                    : null,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                icon: const Icon(Icons.chevron_left, size: 20),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Text(
                'Page ${currentIndex + 1} / ${pages.length}',
                style: Theme.of(context).textTheme.labelLarge,
              ),
            ),
            Tooltip(
              message: 'Next page',
              child: IconButton(
                onPressed: currentIndex < pages.length - 1
                    ? () => editorController.selectPage(currentIndex + 1)
                    : null,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                icon: const Icon(Icons.chevron_right, size: 20),
              ),
            ),
            Container(
              width: tokens.hairlineWidth,
              height: 22,
              margin: const EdgeInsets.symmetric(horizontal: 6),
              color: tokens.hairlineDivider,
            ),
            TextButton.icon(
              onPressed: editorController.addPage,
              style: TextButton.styleFrom(
                minimumSize: const Size(44, 44),
                padding: const EdgeInsets.symmetric(horizontal: 10),
              ),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Page'),
            ),
            if (onInsertPdf != null)
              Tooltip(
                message: 'Insert PDF pages',
                child: IconButton(
                  onPressed: onInsertPdf,
                  padding: EdgeInsets.zero,
                  constraints:
                      const BoxConstraints(minWidth: 44, minHeight: 44),
                  icon: Icon(
                    Icons.picture_as_pdf_outlined,
                    size: 19,
                    color: tokens.secondaryText,
                  ),
                ),
              ),
            if (showSmartPdfDarkToggle && onToggleSmartPdfDarkMode != null)
              Tooltip(
                message: smartPdfDarkMode
                    ? 'Disable Smart PDF Dark Mode'
                    : 'Enable Smart PDF Dark Mode',
                child: IconButton(
                  onPressed: onToggleSmartPdfDarkMode,
                  padding: EdgeInsets.zero,
                  constraints:
                      const BoxConstraints(minWidth: 44, minHeight: 44),
                  style: IconButton.styleFrom(
                    backgroundColor:
                        smartPdfDarkMode ? tokens.accentSoft : null,
                  ),
                  icon: Icon(
                    smartPdfDarkMode
                        ? Icons.invert_colors
                        : Icons.invert_colors_off_outlined,
                    size: 19,
                    color: smartPdfDarkMode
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
              message: page.bookmarked ? 'Remove bookmark' : 'Bookmark page',
              child: IconButton(
                onPressed: editorController.toggleCurrentPageBookmark,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                icon: Icon(
                  page.bookmarked ? Icons.bookmark : Icons.bookmark_border,
                  size: 20,
                  color: page.bookmarked ? tokens.accent : tokens.secondaryText,
                ),
              ),
            ),
            Tooltip(
              message: 'Page outline',
              child: IconButton(
                onPressed: editorController.toggleOutlineDrawer,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                icon: Icon(
                  Icons.list_alt_outlined,
                  size: 20,
                  color: editorController.isOutlineDrawerOpen
                      ? tokens.accent
                      : tokens.secondaryText,
                ),
              ),
            ),
            Tooltip(
              message: editorController.isAudioBarOpen
                  ? 'Hide audio notes'
                  : 'Audio notes',
              child: IconButton(
                onPressed: editorController.toggleAudioBar,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                style: IconButton.styleFrom(
                  backgroundColor: editorController.isAudioBarOpen
                      ? tokens.accentSoft
                      : null,
                ),
                icon: Icon(
                  editorController.isAudioBarOpen ||
                          editorController.audioNotes.isNotEmpty
                      ? Icons.mic
                      : Icons.mic_none_outlined,
                  size: 20,
                  color: editorController.isAudioBarOpen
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
                constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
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
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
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
                constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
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
          ],
        ),
      ),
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
