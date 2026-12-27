import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme_tokens.dart';
import '../../models/audio_note.dart';
import '../../models/notebook.dart';

/// Supported export formats offered by [ExportFormatSheet].
enum NotebookExportFormat { pdf, html }

/// Counts the voice recordings in [notebook] that belong to the exported pages.
///
/// When [pageIndices] is `null`, every recording in [notebook.audioNotes] is
/// included. Otherwise, only recordings linked to valid indices in
/// [notebook.pages] via `note.pageId`, a matching [AudioBookmark.pageId], or a
/// legacy `note.pageId == null` recording when page `0` is included are
/// counted.
int countExportableAudioNotes(
  Notebook notebook, {
  List<int>? pageIndices,
}) {
  if (pageIndices == null) {
    return notebook.audioNotes.length;
  }

  final exportedIds = <String>{};
  var includesPageZero = false;
  for (final idx in pageIndices) {
    if (idx >= 0 && idx < notebook.pages.length) {
      exportedIds.add(notebook.pages[idx].id);
      if (idx == 0) {
        includesPageZero = true;
      }
    }
  }
  if (exportedIds.isEmpty) {
    return 0;
  }

  var count = 0;
  for (final note in notebook.audioNotes) {
    final matchesPage =
        note.pageId != null && exportedIds.contains(note.pageId);
    final matchesBookmark = note.bookmarks.any(
      (AudioBookmark bookmark) => exportedIds.contains(bookmark.pageId),
    );
    final matchesLegacyPageZero = note.pageId == null && includesPageZero;
    if (matchesPage || matchesBookmark || matchesLegacyPageZero) {
      count += 1;
    }
  }
  return count;
}

int _countValidSelectedPages(Notebook notebook, List<int> pageIndices) {
  final validIndices = <int>{};
  for (final idx in pageIndices) {
    if (idx >= 0 && idx < notebook.pages.length) {
      validIndices.add(idx);
    }
  }
  return validIndices.length;
}

/// Presents a minimalist modal bottom sheet for choosing between PDF and
/// self-contained Interactive HTML export.
Future<NotebookExportFormat?> showExportFormatPicker(
  BuildContext context, {
  required Notebook notebook,
  List<int>? pageIndices,
}) {
  return showModalBottomSheet<NotebookExportFormat>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    elevation: 0,
    constraints: const BoxConstraints(maxWidth: 480),
    builder: (BuildContext sheetContext) {
      return ExportFormatSheet(
        notebook: notebook,
        pageIndices: pageIndices,
      );
    },
  );
}

/// Minimalist export format selector sheet aligned with NoteFlow
/// [AppThemeTokens].
class ExportFormatSheet extends StatelessWidget {
  const ExportFormatSheet({
    super.key,
    required this.notebook,
    this.pageIndices,
    this.onFormatSelected,
    this.onClose,
  });

  static const ValueKey<String> pdfOptionKey =
      ValueKey<String>('export-format-pdf-option');
  static const ValueKey<String> htmlOptionKey =
      ValueKey<String>('export-format-html-option');
  static const ValueKey<String> closeButtonKey =
      ValueKey<String>('export-format-close-button');

  final Notebook notebook;
  final List<int>? pageIndices;
  final ValueChanged<NotebookExportFormat>? onFormatSelected;
  final VoidCallback? onClose;

  AppThemeTokens _resolveTokens(BuildContext context) {
    final extensionTokens = Theme.of(context).extension<AppThemeTokens>();
    if (extensionTokens != null) {
      return extensionTokens;
    }
    return Theme.of(context).brightness == Brightness.dark
        ? AppThemeTokens.oledDarkSoft
        : AppThemeTokens.lightPaper;
  }

  String _buildPageCountSubtitle() {
    if (pageIndices == null) {
      final total = notebook.pages.length;
      return 'All $total ${total == 1 ? 'page' : 'pages'}';
    }
    final selected = _countValidSelectedPages(notebook, pageIndices!);
    return '$selected selected ${selected == 1 ? 'page' : 'pages'}';
  }

  void _handleClose(BuildContext context) {
    if (onClose != null) {
      onClose!();
      return;
    }
    final navigator = Navigator.maybeOf(context);
    if (navigator != null && navigator.canPop()) {
      navigator.pop();
    }
  }

  void _handleSelect(BuildContext context, NotebookExportFormat format) {
    if (onFormatSelected != null) {
      onFormatSelected!(format);
      return;
    }
    final navigator = Navigator.maybeOf(context);
    if (navigator != null && navigator.canPop()) {
      navigator.pop(format);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = _resolveTokens(context);
    final textTheme = Theme.of(context).textTheme;
    final audioCount = countExportableAudioNotes(
      notebook,
      pageIndices: pageIndices,
    );
    final trimmedTitle = notebook.title.trim();
    final displayTitle =
        trimmedTitle.isEmpty ? 'Untitled Notebook' : trimmedTitle;
    final pageSubtitle = _buildPageCountSubtitle();

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 480),
      child: Material(
        color: tokens.modalSurface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
          side: BorderSide(
            color: tokens.hairlineDivider,
            width: tokens.hairlineWidth,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: tokens.hairlineDivider,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 10, 10, 14),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: <Widget>[
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              'EXPORT NOTEBOOK',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.labelSmall?.copyWith(
                                color: tokens.mutedText,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.9,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              displayTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.titleMedium?.copyWith(
                                color: tokens.primaryText,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              pageSubtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.bodySmall?.copyWith(
                                color: tokens.secondaryText,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton(
                        key: closeButtonKey,
                        tooltip: 'Close',
                        onPressed: () => _handleClose(context),
                        constraints: BoxConstraints(
                          minWidth: tokens.minHitTarget,
                          minHeight: tokens.minHitTarget,
                        ),
                        style: IconButton.styleFrom(
                          minimumSize: Size(
                            tokens.minHitTarget,
                            tokens.minHitTarget,
                          ),
                          tapTargetSize: MaterialTapTargetSize.padded,
                          foregroundColor: tokens.secondaryText,
                        ),
                        icon: const Icon(Icons.close, size: 20),
                      ),
                    ],
                  ),
                ),
                Divider(
                  height: tokens.hairlineWidth,
                  thickness: tokens.hairlineWidth,
                  color: tokens.hairlineDivider,
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      if (audioCount > 0) ...<Widget>[
                        _AudioNoticeBadge(
                          audioCount: audioCount,
                          tokens: tokens,
                        ),
                        const SizedBox(height: 14),
                      ],
                      _ExportOptionCard(
                        optionKey: pdfOptionKey,
                        title: 'Export as PDF',
                        extensionBadge: '.pdf',
                        description:
                            'Annotated PDF for printing, Google Drive preview, and standard readers.',
                        icon: Icons.picture_as_pdf_outlined,
                        tokens: tokens,
                        onTap: () =>
                            _handleSelect(context, NotebookExportFormat.pdf),
                      ),
                      const SizedBox(height: 12),
                      _ExportOptionCard(
                        optionKey: htmlOptionKey,
                        title: 'Export as Interactive HTML',
                        extensionBadge: '.html',
                        description:
                            'Self-contained single file with all pages and playable voice notes offline on any device.',
                        icon: Icons.language_outlined,
                        tokens: tokens,
                        highlighted: audioCount > 0,
                        highlightFooter: audioCount > 0
                            ? _HtmlAudioHighlight(
                                audioCount: audioCount,
                                tokens: tokens,
                              )
                            : null,
                        onTap: () =>
                            _handleSelect(context, NotebookExportFormat.html),
                      ),
                    ],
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

class _AudioNoticeBadge extends StatelessWidget {
  const _AudioNoticeBadge({
    required this.audioCount,
    required this.tokens,
  });

  final int audioCount;
  final AppThemeTokens tokens;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final recordingWord = audioCount == 1 ? 'recording' : 'recordings';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: tokens.sidebarSurface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: tokens.hairlineDivider,
          width: tokens.hairlineWidth,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: tokens.accentSoft,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Icon(
              Icons.graphic_eq,
              size: 16,
              color: tokens.accent,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Includes $audioCount voice $recordingWord \u2014 plays offline in any browser',
              style: textTheme.bodySmall?.copyWith(
                color: tokens.primaryText,
                fontWeight: FontWeight.w500,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _HtmlAudioHighlight extends StatelessWidget {
  const _HtmlAudioHighlight({
    required this.audioCount,
    required this.tokens,
  });

  final int audioCount;
  final AppThemeTokens tokens;

  @override
  Widget build(BuildContext context) {
    final noteWord = audioCount == 1 ? 'note' : 'notes';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: tokens.accentSoft,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: tokens.accent.withValues(alpha: 0.25),
          width: tokens.hairlineWidth,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(
            Icons.mic_none_outlined,
            size: 14,
            color: tokens.accent,
          ),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              'With $audioCount playable voice $noteWord',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: tokens.accent,
                    fontWeight: FontWeight.w600,
                  ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ExportOptionCard extends StatelessWidget {
  const _ExportOptionCard({
    required this.optionKey,
    required this.title,
    required this.extensionBadge,
    required this.description,
    required this.icon,
    required this.tokens,
    required this.onTap,
    this.highlighted = false,
    this.highlightFooter,
  });

  final ValueKey<String> optionKey;
  final String title;
  final String extensionBadge;
  final String description;
  final IconData icon;
  final AppThemeTokens tokens;
  final VoidCallback onTap;
  final bool highlighted;
  final Widget? highlightFooter;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final borderColor = highlighted
        ? tokens.accent.withValues(alpha: 0.45)
        : tokens.hairlineDivider;

    return Semantics(
      button: true,
      label: '$title ($extensionBadge). $description',
      child: Material(
        key: optionKey,
        color: tokens.cardSurface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: borderColor,
            width: tokens.hairlineWidth,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          hoverColor: tokens.accentSoft.withValues(alpha: 0.45),
          splashColor: tokens.accentSoft,
          highlightColor: tokens.accentSoft.withValues(alpha: 0.55),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: tokens.minHitTarget,
              minHeight: tokens.minHitTarget,
            ),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: highlighted
                          ? tokens.accentSoft
                          : tokens.sidebarSurface,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: highlighted
                            ? tokens.accent.withValues(alpha: 0.25)
                            : tokens.hairlineDivider,
                        width: tokens.hairlineWidth,
                      ),
                    ),
                    child: Icon(
                      icon,
                      size: 20,
                      color: highlighted ? tokens.accent : tokens.primaryText,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          runSpacing: 4,
                          children: <Widget>[
                            Text(
                              title,
                              style: textTheme.titleSmall?.copyWith(
                                color: tokens.primaryText,
                                fontWeight: FontWeight.w600,
                                letterSpacing: -0.2,
                              ),
                            ),
                            _ExtensionBadge(
                              label: extensionBadge,
                              tokens: tokens,
                              accented: highlighted,
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          description,
                          style: textTheme.bodySmall?.copyWith(
                            color: tokens.secondaryText,
                            height: 1.4,
                          ),
                        ),
                        if (highlightFooter != null) ...<Widget>[
                          const SizedBox(height: 8),
                          highlightFooter!,
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Icon(
                      Icons.chevron_right,
                      size: 20,
                      color: tokens.mutedText,
                    ),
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

class _ExtensionBadge extends StatelessWidget {
  const _ExtensionBadge({
    required this.label,
    required this.tokens,
    this.accented = false,
  });

  final String label;
  final AppThemeTokens tokens;
  final bool accented;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: accented ? tokens.accentSoft : tokens.sidebarSurface,
        borderRadius: BorderRadius.circular(5),
        border: Border.all(
          color: accented
              ? tokens.accent.withValues(alpha: 0.35)
              : tokens.hairlineDivider,
          width: tokens.hairlineWidth,
        ),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              fontFamily: 'monospace',
              fontFamilyFallback: const <String>[
                'SF Mono',
                'JetBrains Mono',
                'Menlo',
                'Consolas',
                'monospace',
              ],
              color: accented ? tokens.accent : tokens.secondaryText,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.2,
            ),
      ),
    );
  }
}
