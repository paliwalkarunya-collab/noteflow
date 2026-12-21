import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme_tokens.dart';
import '../../models/models.dart';
import '../../state/noteflow_controller.dart';
import 'folder_dialogs.dart';
import 'tag_tree.dart';

class LibrarySidebar extends StatefulWidget {
  const LibrarySidebar({
    super.key,
    required this.controller,
    this.onFilterSelected,
  });

  final NoteflowController controller;
  final VoidCallback? onFilterSelected;

  @override
  State<LibrarySidebar> createState() => _LibrarySidebarState();
}

class _LibrarySidebarState extends State<LibrarySidebar> {
  final Set<String> _collapsedTagKeys = <String>{};

  void _toggleTagExpanded(String fullTag) {
    final key = fullTag.toLowerCase();
    setState(() {
      if (!_collapsedTagKeys.remove(key)) {
        _collapsedTagKeys.add(key);
      }
    });
  }

  List<TagTreeNode> _flattenVisibleTags(List<TagTreeNode> roots) {
    final result = <TagTreeNode>[];
    void visit(TagTreeNode node) {
      result.add(node);
      if (node.hasChildren &&
          !_collapsedTagKeys.contains(node.fullTag.toLowerCase())) {
        for (final child in node.children) {
          visit(child);
        }
      }
    }

    for (final root in roots) {
      visit(root);
    }
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final onFilterSelected = widget.onFilterSelected;
    final tokens = context.tokens;
    final textTheme = Theme.of(context).textTheme;
    final activeNotebooks = controller.activeNotebooks;
    final totalCount = activeNotebooks.length;
    final pinnedCount =
        activeNotebooks.where((Notebook n) => n.pinned).length;
    final trashedCount = controller.trashedCount;
    final tagTree = buildTagTree(activeNotebooks);
    final visibleTagNodes = _flattenVisibleTags(tagTree);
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
                  const SizedBox(height: 2),
                  _SidebarNavRow(
                    key: const ValueKey<String>('sidebar-trash-nav'),
                    icon: Icons.delete_outline,
                    label: 'Trash',
                    countText: '$trashedCount',
                    isSelected:
                        controller.filterType == LibraryFilterType.trash,
                    onTap: () {
                      controller.setFilterTrash();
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
                  if (visibleTagNodes.isEmpty)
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
                    ...visibleTagNodes.map((TagTreeNode node) {
                      final isSelected =
                          controller.filterType == LibraryFilterType.tag &&
                              controller.selectedTag?.toLowerCase() ==
                                  node.fullTag.toLowerCase();
                      final isExpanded = !_collapsedTagKeys
                          .contains(node.fullTag.toLowerCase());
                      return _TagTreeRow(
                        node: node,
                        isSelected: isSelected,
                        isExpanded: isExpanded,
                        onToggleExpand: node.hasChildren
                            ? () => _toggleTagExpanded(node.fullTag)
                            : null,
                        onTap: () {
                          controller.setFilterTag(node.fullTag);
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
    super.key,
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

class _TagTreeRow extends StatelessWidget {
  const _TagTreeRow({
    required this.node,
    required this.isSelected,
    required this.isExpanded,
    required this.onTap,
    this.onToggleExpand,
  });

  final TagTreeNode node;
  final bool isSelected;
  final bool isExpanded;
  final VoidCallback onTap;
  final VoidCallback? onToggleExpand;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final textTheme = Theme.of(context).textTheme;
    final indent = (node.depth * 14.0).clamp(0.0, 84.0);

    return Material(
      color: isSelected ? tokens.accentSoft : Colors.transparent,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: tokens.minHitTarget),
          child: Padding(
            padding: EdgeInsets.only(
              left: node.hasChildren ? indent : 10 + indent,
              right: 10,
            ),
            child: Row(
              children: <Widget>[
                if (node.hasChildren)
                  SizedBox(
                    width: tokens.minHitTarget,
                    height: tokens.minHitTarget,
                    child: IconButton(
                      tooltip: isExpanded
                          ? 'Collapse ${node.fullTag}'
                          : 'Expand ${node.fullTag}',
                      onPressed: onToggleExpand,
                      padding: EdgeInsets.zero,
                      constraints: BoxConstraints(
                        minWidth: tokens.minHitTarget,
                        minHeight: tokens.minHitTarget,
                      ),
                      icon: Icon(
                        isExpanded
                            ? Icons.keyboard_arrow_down
                            : Icons.keyboard_arrow_right,
                        size: 18,
                        color: isSelected ? tokens.accent : tokens.mutedText,
                      ),
                    ),
                  )
                else ...<Widget>[
                  Icon(
                    Icons.tag,
                    size: 17,
                    color: isSelected ? tokens.accent : tokens.secondaryText,
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: Text(
                    node.hasChildren ? '#${node.segment}' : node.segment,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodyMedium?.copyWith(
                      color: isSelected ? tokens.accent : tokens.primaryText,
                      fontWeight:
                          isSelected ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  '${node.notebookCount}',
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
