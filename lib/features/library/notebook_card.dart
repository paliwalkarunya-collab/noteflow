import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme_tokens.dart';
import '../../models/models.dart';

class NotebookCard extends StatelessWidget {
  const NotebookCard({
    super.key,
    required this.notebook,
    required this.onTap,
    required this.onTogglePin,
    required this.onDelete,
  });

  final Notebook notebook;
  final VoidCallback onTap;
  final VoidCallback onTogglePin;
  final VoidCallback onDelete;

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

  Future<void> _confirmDelete(BuildContext context) async {
    final tokens = context.tokens;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          backgroundColor: tokens.modalSurface,
          title: Text(
            'Delete "${notebook.title}"?',
            style: TextStyle(color: tokens.primaryText),
          ),
          content: Text(
            'This will permanently remove this notebook and all of its pages.',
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
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );
    if (confirmed == true) {
      onDelete();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final textTheme = Theme.of(context).textTheme;
    final coverColor = Color(notebook.coverColorValue);

    return Material(
      color: tokens.cardSurface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: tokens.hairlineDivider,
          width: tokens.hairlineWidth,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Container(
              height: 5,
              color: coverColor,
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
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
                        IconButton(
                          tooltip:
                              notebook.pinned ? 'Unpin notebook' : 'Pin notebook',
                          onPressed: onTogglePin,
                          constraints: BoxConstraints(
                            minWidth: tokens.minHitTarget,
                            minHeight: tokens.minHitTarget,
                          ),
                          icon: Icon(
                            notebook.pinned
                                ? Icons.push_pin
                                : Icons.push_pin_outlined,
                            size: 19,
                            color: notebook.pinned
                                ? tokens.accent
                                : tokens.mutedText,
                          ),
                        ),
                      ],
                    ),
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
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            'Updated ${_formattedDate(notebook.updatedAt)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.labelSmall?.copyWith(
                              color: tokens.mutedText,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Delete notebook',
                          onPressed: () => _confirmDelete(context),
                          constraints: BoxConstraints(
                            minWidth: tokens.minHitTarget,
                            minHeight: tokens.minHitTarget,
                          ),
                          icon: Icon(
                            Icons.delete_outline,
                            size: 19,
                            color: tokens.mutedText,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
