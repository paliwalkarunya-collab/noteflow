import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme_tokens.dart';
import '../../models/models.dart';
import '../../state/noteflow_controller.dart';
import 'folder_dialogs.dart';

class LibrarySidebar extends StatelessWidget {
  const LibrarySidebar({
    super.key,
    required this.controller,
    this.onFilterSelected,
  });

  final NoteflowController controller;
  final VoidCallback? onFilterSelected;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final textTheme = Theme.of(context).textTheme;
    final totalCount = controller.notebooks.length;
    final pinnedCount =
        controller.notebooks.where((Notebook n) => n.pinned).length;
    final allTags = controller.allTags;
    final folderItems = _buildFlattenedFolders(controller.folders);

    return ColoredBox(
      color: tokens.sidebarSurface,
      child: SafeArea(
        right: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
              child: Row(
                children: <Widget>[
                  Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: tokens.accentSoft,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(
                      Icons.edit_note,
                      size: 18,
                      color: tokens.accent,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    'NoteFlow',
                    style: textTheme.titleMedium?.copyWith(
                      color: tokens.primaryText,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            Divider(
              height: tokens.hairlineWidth,
              thickness: tokens.hairlineWidth,
              color: tokens.hairlineDivider,
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                children: <Widget>[
                  _SidebarNavRow(
                    icon: Icons.collections_bookmark_outlined,
                    label: 'All Notes',
                    countText: '$totalCount',
                    isSelected:
                        controller.filterType == LibraryFilterType.all,
                    onTap: () {
                      controller.setFilterAll();
                      onFilterSelected?.call();
                    },
                  ),
                  const SizedBox(height: 2),
                  _SidebarNavRow(
                    icon: Icons.push_pin_outlined,
                    label: 'Pinned',
                    countText: '$pinnedCount',
                    isSelected:
                        controller.filterType == LibraryFilterType.pinned,
                    onTap: () {
                      controller.setFilterPinned();
                      onFilterSelected?.call();
                    },
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: <Widget>[
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'FOLDERS',
                          style: textTheme.labelSmall?.copyWith(
                            color: tokens.mutedText,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.7,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'New Folder',
                        onPressed: () => showCreateFolderDialog(
                          context,
                          controller: controller,
                        ),
                        constraints: BoxConstraints(
                          minWidth: tokens.minHitTarget,
                          minHeight: tokens.minHitTarget,
                        ),
                        icon: Icon(
                          Icons.add,
                          size: 20,
                          color: tokens.secondaryText,
                        ),
                      ),
                    ],
                  ),
                  if (folderItems.isEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 4, 10, 12),
                      child: Text(
                        'No folders yet',
                        style: textTheme.bodySmall?.copyWith(
                          color: tokens.mutedText,
                        ),
                      ),
                    )
                  else
                    ...folderItems.map((_FolderTreeNode node) {
                      final folder = node.folder;
                      final isSelected =
                          controller.filterType == LibraryFilterType.folder &&
                              controller.selectedFolderId == folder.id;
                      return _FolderRow(
                        folder: folder,
                        depth: node.depth,
                        isSelected: isSelected,
                        onTap: () {
                          controller.setFilterFolder(folder.id);
                          onFilterSelected?.call();
                        },
                        onAction: (String action) {
                          switch (action) {
                            case 'subfolder':
                              showCreateFolderDialog(
                                context,
                                controller: controller,
                                parentId: folder.id,
                              );
                            case 'rename':
                              showRenameFolderDialog(
                                context,
                                controller: controller,
                                folder: folder,
                              );
                            case 'delete':
                              showDeleteFolderDialog(
                                context,
                                controller: controller,
                                folder: folder,
                              );
                          }
                        },
                      );
                    }),
                  const SizedBox(height: 16),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
                    child: Text(
                      '#TAGS',
                      style: textTheme.labelSmall?.copyWith(
                        color: tokens.mutedText,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.7,
                      ),
                    ),
                  ),
                  if (allTags.isEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 4, 10, 12),
                      child: Text(
                        'No tags yet',
                        style: textTheme.bodySmall?.copyWith(
                          color: tokens.mutedText,
                        ),
                      ),
                    )
                  else
                    ...allTags.map((String tag) {
                      final isSelected =
                          controller.filterType == LibraryFilterType.tag &&
                              controller.selectedTag == tag;
                      return _SidebarNavRow(
                        icon: Icons.tag,
                        label: tag,
                        isSelected: isSelected,
                        onTap: () {
                          controller.setFilterTag(tag);
                          onFilterSelected?.call();
                        },
                      );
                    }),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<_FolderTreeNode> _buildFlattenedFolders(List<NoteFolder> folders) {
    if (folders.isEmpty) {
      return const <_FolderTreeNode>[];
    }

    final folderIds = <String>{for (final f in folders) f.id};
    final childrenByParent = <String?, List<NoteFolder>>{};

    for (final folder in folders) {
      final parentKey =
          folder.parentId != null && folderIds.contains(folder.parentId)
              ? folder.parentId
              : null;
      childrenByParent.putIfAbsent(parentKey, () => <NoteFolder>[]).add(folder);
    }

    final result = <_FolderTreeNode>[];
    final visited = <String>{};

    void visit(NoteFolder folder, int depth) {
      if (!visited.add(folder.id)) {
        return;
      }
      result.add(_FolderTreeNode(folder: folder, depth: depth));
      final children = childrenByParent[folder.id] ?? const <NoteFolder>[];
      for (final child in children) {
        visit(child, depth + 1);
      }
    }

    for (final rootFolder in childrenByParent[null] ?? const <NoteFolder>[]) {
      visit(rootFolder, 0);
    }

    // Fallback pass in case cyclic parentId relationships had no root entry.
    for (final folder in folders) {
      if (!visited.contains(folder.id)) {
        visit(folder, 0);
      }
    }

    return result;
  }
}

class _FolderTreeNode {
  const _FolderTreeNode({
    required this.folder,
    required this.depth,
  });

  final NoteFolder folder;
  final int depth;
}

class _SidebarNavRow extends StatelessWidget {
  const _SidebarNavRow({
    required this.icon,
    required this.label,
    required this.isSelected,
    required this.onTap,
    this.countText,
  });

  final IconData icon;
  final String label;
  final bool isSelected;
  final VoidCallback onTap;
  final String? countText;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final textTheme = Theme.of(context).textTheme;

    return Material(
      color: isSelected ? tokens.accentSoft : Colors.transparent,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: tokens.minHitTarget),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              children: <Widget>[
                Icon(
                  icon,
                  size: 18,
                  color: isSelected ? tokens.accent : tokens.secondaryText,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodyMedium?.copyWith(
                      color: isSelected ? tokens.accent : tokens.primaryText,
                      fontWeight:
                          isSelected ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                ),
                if (countText != null)
                  Text(
                    countText!,
                    style: textTheme.labelMedium?.copyWith(
                      color: isSelected ? tokens.accent : tokens.mutedText,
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

class _FolderRow extends StatelessWidget {
  const _FolderRow({
    required this.folder,
    required this.depth,
    required this.isSelected,
    required this.onTap,
    required this.onAction,
  });

  final NoteFolder folder;
  final int depth;
  final bool isSelected;
  final VoidCallback onTap;
  final ValueChanged<String> onAction;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final textTheme = Theme.of(context).textTheme;
    final indent = (depth * 16.0).clamp(0.0, 96.0);

    return Material(
      color: isSelected ? tokens.accentSoft : Colors.transparent,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: tokens.minHitTarget),
          child: Padding(
            padding: EdgeInsets.only(left: 10 + indent, right: 2),
            child: Row(
              children: <Widget>[
                Icon(
                  isSelected ? Icons.folder : Icons.folder_outlined,
                  size: 18,
                  color: Color(folder.colorValue),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    folder.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodyMedium?.copyWith(
                      color: isSelected ? tokens.accent : tokens.primaryText,
                      fontWeight:
                          isSelected ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                ),
                SizedBox(
                  width: tokens.minHitTarget,
                  height: tokens.minHitTarget,
                  child: PopupMenuButton<String>(
                    tooltip: 'Folder options',
                    padding: EdgeInsets.zero,
                    icon: Icon(
                      Icons.more_horiz,
                      size: 18,
                      color: tokens.mutedText,
                    ),
                    onSelected: onAction,
                    itemBuilder: (BuildContext context) =>
                        const <PopupMenuEntry<String>>[
                      PopupMenuItem<String>(
                        value: 'subfolder',
                        child: Text('New Subfolder'),
                      ),
                      PopupMenuItem<String>(
                        value: 'rename',
                        child: Text('Rename'),
                      ),
                      PopupMenuItem<String>(
                        value: 'delete',
                        child: Text('Delete'),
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
