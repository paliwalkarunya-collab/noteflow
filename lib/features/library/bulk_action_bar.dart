import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme_tokens.dart';
import '../../models/models.dart';
import '../../state/noteflow_controller.dart';

/// Floating/docked bottom bar for bulk notebook operations during Select mode.
/// Horizontally scrollable so it stays completely overflow-free at 320px width.
class BulkActionBar extends StatelessWidget {
  const BulkActionBar({
    super.key,
    required this.selectedCount,
    required this.allPinned,
    required this.onMoveToFolder,
    required this.onManageTags,
    required this.onTogglePin,
    required this.onDelete,
  });

  final int selectedCount;
  final bool allPinned;
  final VoidCallback onMoveToFolder;
  final VoidCallback onManageTags;
  final VoidCallback onTogglePin;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final textTheme = Theme.of(context).textTheme;
    final hasSelection = selectedCount > 0;

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        child: Material(
          color: tokens.floatingToolbarSurface,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(
              color: tokens.hairlineDivider,
              width: tokens.hairlineWidth,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Container(
            decoration: BoxDecoration(
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: tokens.shadowColor,
                  blurRadius: 16,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            constraints: const BoxConstraints(minHeight: 56),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Text(
                      '$selectedCount selected',
                      style: textTheme.labelLarge?.copyWith(
                        color: hasSelection
                            ? tokens.primaryText
                            : tokens.mutedText,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Container(
                    width: tokens.hairlineWidth,
                    height: 24,
                    margin: const EdgeInsets.symmetric(horizontal: 6),
                    color: tokens.hairlineDivider,
                  ),
                  _BulkActionButton(
                    icon: Icons.drive_file_move_outlined,
                    label: 'Move',
                    enabled: hasSelection,
                    onPressed: onMoveToFolder,
                  ),
                  const SizedBox(width: 4),
                  _BulkActionButton(
                    icon: Icons.tag,
                    label: 'Tags',
                    enabled: hasSelection,
                    onPressed: onManageTags,
                  ),
                  const SizedBox(width: 4),
                  _BulkActionButton(
                    icon: allPinned
                        ? Icons.push_pin_outlined
                        : Icons.push_pin,
                    label: allPinned ? 'Unpin' : 'Pin',
                    enabled: hasSelection,
                    onPressed: onTogglePin,
                  ),
                  const SizedBox(width: 4),
                  _BulkActionButton(
                    icon: Icons.delete_outline,
                    label: 'Delete',
                    enabled: hasSelection,
                    destructive: true,
                    onPressed: onDelete,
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

class _BulkActionButton extends StatelessWidget {
  const _BulkActionButton({
    required this.icon,
    required this.label,
    required this.enabled,
    required this.onPressed,
    this.destructive = false,
  });

  final IconData icon;
  final String label;
  final bool enabled;
  final VoidCallback onPressed;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final foreground = !enabled
        ? tokens.mutedText
        : (destructive ? tokens.destructive : tokens.primaryText);

    return TextButton.icon(
      onPressed: enabled ? onPressed : null,
      style: TextButton.styleFrom(
        minimumSize: Size(tokens.minHitTarget, tokens.minHitTarget),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        foregroundColor: foreground,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
        ),
      ),
      icon: Icon(icon, size: 18, color: foreground),
      label: Text(
        label,
        style: TextStyle(color: foreground, fontWeight: FontWeight.w500),
      ),
    );
  }
}

/// Shows a calm dialog allowing the user to move [selectedIds] to a folder or
/// Root (`null`).
Future<void> showBulkMoveToFolderDialog(
  BuildContext context, {
  required NoteflowController controller,
  required Set<String> selectedIds,
}) async {
  final tokens = context.tokens;
  final folders = controller.folders;
  String? targetFolderId;

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (BuildContext dialogContext) {
      return StatefulBuilder(
        builder: (BuildContext context, StateSetter setDialogState) {
          return AlertDialog(
            backgroundColor: tokens.modalSurface,
            insetPadding:
                const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
            title: Text(
              selectedIds.length == 1
                  ? 'Move 1 notebook'
                  : 'Move ${selectedIds.length} notebooks',
              style: TextStyle(color: tokens.primaryText),
            ),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: SizedBox(
                width: double.maxFinite,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      _FolderOptionTile(
                        label: 'All Notes (Root)',
                        icon: Icons.collections_bookmark_outlined,
                        iconColor: tokens.secondaryText,
                        selected: targetFolderId == null,
                        onTap: () => setDialogState(() => targetFolderId = null),
                      ),
                      ...folders.map((NoteFolder folder) {
                        return _FolderOptionTile(
                          label: folder.name,
                          icon: Icons.folder_outlined,
                          iconColor: Color(folder.colorValue),
                          selected: targetFolderId == folder.id,
                          onTap: () =>
                              setDialogState(() => targetFolderId = folder.id),
                        );
                      }),
                    ],
                  ),
                ),
              ),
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
                ),
                child: const Text('Move'),
              ),
            ],
          );
        },
      );
    },
  );

  if (confirmed == true) {
    controller.bulkMoveToFolder(selectedIds, targetFolderId);
  }
}

class _FolderOptionTile extends StatelessWidget {
  const _FolderOptionTile({
    required this.label,
    required this.icon,
    required this.iconColor,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final Color iconColor;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Material(
      color: selected ? tokens.accentSoft : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: tokens.minHitTarget),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              children: <Widget>[
                Icon(icon, size: 19, color: iconColor),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: selected ? tokens.accent : tokens.primaryText,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                ),
                if (selected)
                  Icon(Icons.check, size: 18, color: tokens.accent),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Shows a dialog to add new `#tags` and/or remove tags present across
/// [selectedNotebooks] in one batched controller mutation per action.
Future<void> showBulkTagsDialog(
  BuildContext context, {
  required NoteflowController controller,
  required List<Notebook> selectedNotebooks,
}) async {
  if (selectedNotebooks.isEmpty) {
    return;
  }
  final tokens = context.tokens;
  final selectedIds = <String>{for (final nb in selectedNotebooks) nb.id};
  final existingTags = <String>{
    for (final nb in selectedNotebooks) ...nb.tags,
  }.toList()
    ..sort((String a, String b) => a.toLowerCase().compareTo(b.toLowerCase()));

  final tagsToRemove = <String>{};
  final addController = TextEditingController();

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (BuildContext dialogContext) {
      return StatefulBuilder(
        builder: (BuildContext context, StateSetter setDialogState) {
          return AlertDialog(
            backgroundColor: tokens.modalSurface,
            insetPadding:
                const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
            title: Text(
              'Manage Tags',
              style: TextStyle(color: tokens.primaryText),
            ),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: SizedBox(
                width: double.maxFinite,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      TextField(
                        controller: addController,
                        textInputAction: TextInputAction.done,
                        decoration: const InputDecoration(
                          labelText: 'Add #tags',
                          hintText: 'e.g. #ml/transformers, #exam',
                        ),
                      ),
                      if (existingTags.isNotEmpty) ...<Widget>[
                        const SizedBox(height: 16),
                        Text(
                          'Tap a tag to remove it from selected notebooks',
                          style: Theme.of(context)
                              .textTheme
                              .labelSmall
                              ?.copyWith(color: tokens.secondaryText),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: existingTags.map((String tag) {
                            final marked = tagsToRemove.contains(tag);
                            return FilterChip(
                              label: Text(
                                tag,
                                style: TextStyle(
                                  color: marked
                                      ? tokens.destructive
                                      : tokens.primaryText,
                                  decoration: marked
                                      ? TextDecoration.lineThrough
                                      : TextDecoration.none,
                                ),
                              ),
                              selected: marked,
                              selectedColor:
                                  tokens.destructive.withValues(alpha: 0.12),
                              side: BorderSide(
                                color: marked
                                    ? tokens.destructive
                                    : tokens.hairlineDivider,
                                width: tokens.hairlineWidth,
                              ),
                              materialTapTargetSize:
                                  MaterialTapTargetSize.padded,
                              onSelected: (bool value) {
                                setDialogState(() {
                                  if (value) {
                                    tagsToRemove.add(tag);
                                  } else {
                                    tagsToRemove.remove(tag);
                                  }
                                });
                              },
                            );
                          }).toList(),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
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
                ),
                child: const Text('Apply'),
              ),
            ],
          );
        },
      );
    },
  );

  final rawAddText = addController.text;
  addController.dispose();

  if (confirmed != true) {
    return;
  }

  if (tagsToRemove.isNotEmpty) {
    controller.bulkRemoveTags(selectedIds, tagsToRemove);
  }
  final parsedAdd = rawAddText
      .split(RegExp(r'[\s,]+'))
      .map(Notebook.normalizeTag)
      .where((String t) => t.isNotEmpty)
      .toList();
  if (parsedAdd.isNotEmpty) {
    controller.bulkAddTags(selectedIds, parsedAdd);
  }
}

/// Shows a confirmation dialog before deleting [selectedIds] via
/// [NoteflowController.bulkDeleteNotebooks] (preserving orphaned PDF cleanup).
Future<bool> showBulkDeleteDialog(
  BuildContext context, {
  required NoteflowController controller,
  required Set<String> selectedIds,
}) async {
  final tokens = context.tokens;
  final count = selectedIds.length;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (BuildContext dialogContext) {
      return AlertDialog(
        backgroundColor: tokens.modalSurface,
        title: Text(
          count == 1 ? 'Delete 1 notebook?' : 'Delete $count notebooks?',
          style: TextStyle(color: tokens.primaryText),
        ),
        content: Text(
          'This will permanently remove the selected ${count == 1 ? 'notebook' : 'notebooks'} and all associated pages and unused PDFs.',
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
    controller.bulkDeleteNotebooks(selectedIds);
    return true;
  }
  return false;
}
