import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme_tokens.dart';
import '../../../models/note_page.dart';
import '../editor_controller.dart';

enum _OutlineFilter { all, bookmarked }

/// Slide-over Page Outlines & Bookmarks drawer matching [LayersDrawer].
class OutlineDrawer extends StatefulWidget {
  const OutlineDrawer({
    super.key,
    required this.editorController,
    this.maxWidth = drawerWidth,
  });

  final EditorController editorController;
  final double maxWidth;

  static const double drawerWidth = 290.0;

  @override
  State<OutlineDrawer> createState() => _OutlineDrawerState();
}

class _OutlineDrawerState extends State<OutlineDrawer> {
  _OutlineFilter _filter = _OutlineFilter.all;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final editor = widget.editorController;
    final pages = editor.pages;
    final currentIndex = editor.currentPageIndex;
    final effectiveWidth = widget.maxWidth < OutlineDrawer.drawerWidth
        ? widget.maxWidth
        : OutlineDrawer.drawerWidth;

    final bookmarkedCount = pages.where((NotePage p) => p.bookmarked).length;
    final visibleEntries = <({int pageIndex, NotePage page})>[
      for (var i = 0; i < pages.length; i++)
        if (_filter == _OutlineFilter.all || pages[i].bookmarked)
          (pageIndex: i, page: pages[i]),
    ];

    return Container(
      width: effectiveWidth,
      decoration: BoxDecoration(
        color: tokens.sidebarSurface,
        border: Border(
          left: BorderSide(
            color: tokens.hairlineDivider,
            width: tokens.hairlineWidth,
          ),
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: tokens.shadowColor,
            blurRadius: 14,
            offset: const Offset(-2, 0),
          ),
        ],
      ),
      child: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 6, 8),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    'Outline',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                Tooltip(
                  message: 'Close Outline',
                  child: IconButton(
                    onPressed: () => editor.setOutlineDrawerOpen(false),
                    constraints: const BoxConstraints(
                      minWidth: 44,
                      minHeight: 44,
                    ),
                    icon: const Icon(Icons.close, size: 20),
                  ),
                ),
              ],
            ),
          ),
          Divider(height: tokens.hairlineWidth, color: tokens.hairlineDivider),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 10, 6),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                _OutlineFilterChip(
                  label: 'All Pages (${pages.length})',
                  selected: _filter == _OutlineFilter.all,
                  onTap: () => setState(() => _filter = _OutlineFilter.all),
                ),
                _OutlineFilterChip(
                  label: 'Bookmarked ($bookmarkedCount)',
                  selected: _filter == _OutlineFilter.bookmarked,
                  onTap: () =>
                      setState(() => _filter = _OutlineFilter.bookmarked),
                ),
              ],
            ),
          ),
          if (pages.isNotEmpty) ...<Widget>[
            SizedBox(
              height: 52,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                itemCount: pages.length,
                separatorBuilder: (_, _) => const SizedBox(width: 6),
                itemBuilder: (BuildContext context, int index) {
                  final page = pages[index];
                  final isCurrent = index == currentIndex;
                  return _PageJumpChip(
                    pageNumber: index + 1,
                    isCurrent: isCurrent,
                    isBookmarked: page.bookmarked,
                    onTap: () => editor.selectPage(index),
                  );
                },
              ),
            ),
            Divider(
              height: tokens.hairlineWidth,
              color: tokens.hairlineDivider,
            ),
          ],
          Expanded(
            child: visibleEntries.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(
                            Icons.bookmark_border,
                            size: 28,
                            color: tokens.mutedText,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'No bookmarked pages yet',
                            textAlign: TextAlign.center,
                            style: Theme.of(context)
                                .textTheme
                                .bodyMedium
                                ?.copyWith(color: tokens.secondaryText),
                          ),
                          const SizedBox(height: 12),
                          TextButton(
                            onPressed: () =>
                                setState(() => _filter = _OutlineFilter.all),
                            style: TextButton.styleFrom(
                              minimumSize: const Size(44, 44),
                            ),
                            child: const Text('Show All Pages'),
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(10),
                    itemCount: visibleEntries.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (BuildContext context, int listIndex) {
                      final entry = visibleEntries[listIndex];
                      return _OutlinePageTile(
                        page: entry.page,
                        pageIndex: entry.pageIndex,
                        isCurrent: entry.pageIndex == currentIndex,
                        onJump: () => editor.selectPage(entry.pageIndex),
                        onToggleBookmark: () =>
                            editor.togglePageBookmark(entry.pageIndex),
                        onEditLabel: () => _showEditBookmarkLabelDialog(
                          context,
                          entry.pageIndex,
                          entry.page,
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Future<void> _showEditBookmarkLabelDialog(
    BuildContext context,
    int pageIndex,
    NotePage page,
  ) async {
    await showDialog<void>(
      context: context,
      builder: (BuildContext dialogContext) {
        return _BookmarkLabelDialog(
          pageIndex: pageIndex,
          initialLabel: page.bookmarkLabel ?? '',
          onSave: (String? value) {
            widget.editorController.setPageBookmarkLabel(pageIndex, value);
          },
        );
      },
    );
  }
}

class _BookmarkLabelDialog extends StatefulWidget {
  const _BookmarkLabelDialog({
    required this.pageIndex,
    required this.initialLabel,
    required this.onSave,
  });

  final int pageIndex;
  final String initialLabel;
  final ValueChanged<String?> onSave;

  @override
  State<_BookmarkLabelDialog> createState() => _BookmarkLabelDialogState();
}

class _BookmarkLabelDialogState extends State<_BookmarkLabelDialog> {
  late final TextEditingController _textController;

  @override
  void initState() {
    super.initState();
    _textController = TextEditingController(text: widget.initialLabel);
  }

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Page ${widget.pageIndex + 1} Label'),
      content: TextField(
        controller: _textController,
        autofocus: true,
        decoration: const InputDecoration(
          labelText: 'Bookmark label',
          hintText: 'e.g. Exam Formula Sheet',
        ),
        onSubmitted: (String value) {
          widget.onSave(value);
          Navigator.of(context).pop();
        },
      ),
      actions: <Widget>[
        if (widget.initialLabel.isNotEmpty)
          TextButton(
            onPressed: () {
              widget.onSave(null);
              Navigator.of(context).pop();
            },
            child: const Text('Clear'),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            widget.onSave(_textController.text);
            Navigator.of(context).pop();
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}

class _OutlineFilterChip extends StatelessWidget {
  const _OutlineFilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Material(
      color: selected ? tokens.accentSoft : tokens.cardSurface,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: selected ? tokens.accent : tokens.hairlineDivider,
                width: tokens.hairlineWidth,
              ),
            ),
            child: Center(
              widthFactor: 1.0,
              heightFactor: 1.0,
              child: Text(
                label,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: selected ? tokens.accent : tokens.primaryText,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PageJumpChip extends StatelessWidget {
  const _PageJumpChip({
    required this.pageNumber,
    required this.isCurrent,
    required this.isBookmarked,
    required this.onTap,
  });

  final int pageNumber;
  final bool isCurrent;
  final bool isBookmarked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Tooltip(
      message: 'Jump to page $pageNumber',
      child: Material(
        color: isCurrent ? tokens.accentSoft : tokens.cardSurface,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: isCurrent ? tokens.accent : tokens.hairlineDivider,
                width: tokens.hairlineWidth,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  '$pageNumber',
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: isCurrent ? tokens.accent : tokens.primaryText,
                        fontWeight:
                            isCurrent ? FontWeight.w600 : FontWeight.w500,
                      ),
                ),
                if (isBookmarked) ...<Widget>[
                  const SizedBox(width: 4),
                  Icon(
                    Icons.bookmark,
                    size: 12,
                    color: tokens.accent,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _OutlinePageTile extends StatelessWidget {
  const _OutlinePageTile({
    required this.page,
    required this.pageIndex,
    required this.isCurrent,
    required this.onJump,
    required this.onToggleBookmark,
    required this.onEditLabel,
  });

  final NotePage page;
  final int pageIndex;
  final bool isCurrent;
  final VoidCallback onJump;
  final VoidCallback onToggleBookmark;
  final VoidCallback onEditLabel;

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

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final hasLabel = (page.bookmarkLabel ?? '').trim().isNotEmpty;
    final tapeCount = page.tapes.length;
    final subtitleParts = <String>[
      _templateLabel(page.template),
      if (tapeCount > 0)
        tapeCount == 1 ? '1 tape' : '$tapeCount tapes',
    ];

    return Material(
      color: isCurrent ? tokens.accentSoft : tokens.cardSurface,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onJump,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isCurrent ? tokens.accent : tokens.hairlineDivider,
              width: tokens.hairlineWidth,
            ),
          ),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      hasLabel ? page.bookmarkLabel! : 'Page ${pageIndex + 1}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: tokens.primaryText,
                            fontWeight:
                                isCurrent ? FontWeight.w600 : FontWeight.w500,
                          ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      hasLabel
                          ? 'Page ${pageIndex + 1} · ${subtitleParts.join(' · ')}'
                          : subtitleParts.join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                            color: tokens.secondaryText,
                          ),
                    ),
                  ],
                ),
              ),
              Tooltip(
                message: 'Edit page ${pageIndex + 1} label',
                child: IconButton(
                  onPressed: onEditLabel,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 44,
                    minHeight: 44,
                  ),
                  icon: Icon(
                    Icons.edit_outlined,
                    size: 18,
                    color: tokens.secondaryText,
                  ),
                ),
              ),
              Tooltip(
                message: page.bookmarked
                    ? 'Remove bookmark on page ${pageIndex + 1}'
                    : 'Bookmark page ${pageIndex + 1}',
                child: IconButton(
                  onPressed: onToggleBookmark,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 44,
                    minHeight: 44,
                  ),
                  icon: Icon(
                    page.bookmarked ? Icons.bookmark : Icons.bookmark_border,
                    size: 19,
                    color:
                        page.bookmarked ? tokens.accent : tokens.secondaryText,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
