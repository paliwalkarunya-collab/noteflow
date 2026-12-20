import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme_tokens.dart';
import '../../models/note_layer.dart';
import 'editor_controller.dart';

class LayersDrawer extends StatelessWidget {
  const LayersDrawer({
    super.key,
    required this.editorController,
    this.maxWidth = drawerWidth,
  });

  final EditorController editorController;
  final double maxWidth;

  static const double drawerWidth = 290.0;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final page = editorController.currentPage;
    final layers = page?.layers ?? const <NoteLayer>[];
    final effectiveWidth = maxWidth < drawerWidth ? maxWidth : drawerWidth;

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
                    'Layers',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                Tooltip(
                  message: 'Add Layer',
                  child: IconButton(
                    onPressed: editorController.addLayer,
                    constraints: const BoxConstraints(
                      minWidth: 44,
                      minHeight: 44,
                    ),
                    icon: const Icon(Icons.add, size: 20),
                  ),
                ),
                Tooltip(
                  message: 'Close Layers',
                  child: IconButton(
                    onPressed: () =>
                        editorController.setLayersDrawerOpen(false),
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
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.all(10),
              itemCount: layers.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (BuildContext context, int index) {
                final layer = layers[index];
                final isActive = layer.id == editorController.activeLayerId;
                final canDelete = layers.length > 1;
                return _LayerTile(
                  layer: layer,
                  index: index,
                  totalLayers: layers.length,
                  isActive: isActive,
                  canDelete: canDelete,
                  onSelect: () => editorController.selectActiveLayer(layer.id),
                  onToggleVisibility: () =>
                      editorController.toggleLayerVisibility(layer.id),
                  onToggleLock: () =>
                      editorController.toggleLayerLock(layer.id),
                  onRename: () => _showRenameLayerDialog(context, layer),
                  onMoveUp: index > 0
                      ? () => editorController.reorderLayer(index, index - 1)
                      : null,
                  onMoveDown: index < layers.length - 1
                      ? () => editorController.reorderLayer(index, index + 2)
                      : null,
                  onDelete: canDelete
                      ? () => editorController.deleteLayer(layer.id)
                      : null,
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showRenameLayerDialog(
    BuildContext context,
    NoteLayer layer,
  ) async {
    await showDialog<void>(
      context: context,
      builder: (BuildContext dialogContext) {
        return _RenameLayerDialog(
          initialName: layer.name,
          onSave: (String name) {
            editorController.renameLayer(layer.id, name);
          },
        );
      },
    );
  }
}

class _RenameLayerDialog extends StatefulWidget {
  const _RenameLayerDialog({
    required this.initialName,
    required this.onSave,
  });

  final String initialName;
  final ValueChanged<String> onSave;

  @override
  State<_RenameLayerDialog> createState() => _RenameLayerDialogState();
}

class _RenameLayerDialogState extends State<_RenameLayerDialog> {
  late final TextEditingController _textController;

  @override
  void initState() {
    super.initState();
    _textController = TextEditingController(text: widget.initialName);
  }

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  void _submit(String value) {
    if (value.trim().isNotEmpty) {
      widget.onSave(value);
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Rename Layer'),
      content: TextField(
        controller: _textController,
        autofocus: true,
        decoration: const InputDecoration(
          labelText: 'Layer name',
        ),
        onSubmitted: _submit,
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => _submit(_textController.text),
          child: const Text('Save'),
        ),
      ],
    );
  }
}

class _LayerTile extends StatelessWidget {
  const _LayerTile({
    required this.layer,
    required this.index,
    required this.totalLayers,
    required this.isActive,
    required this.canDelete,
    required this.onSelect,
    required this.onToggleVisibility,
    required this.onToggleLock,
    required this.onRename,
    required this.onMoveUp,
    required this.onMoveDown,
    required this.onDelete,
  });

  final NoteLayer layer;
  final int index;
  final int totalLayers;
  final bool isActive;
  final bool canDelete;
  final VoidCallback onSelect;
  final VoidCallback onToggleVisibility;
  final VoidCallback onToggleLock;
  final VoidCallback onRename;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final strokeLabel = layer.strokes.length == 1
        ? '1 stroke'
        : '${layer.strokes.length} strokes';

    return Material(
      color: isActive ? tokens.accentSoft : tokens.cardSurface,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onSelect,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.fromLTRB(10, 6, 4, 4),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isActive ? tokens.accent : tokens.hairlineDivider,
              width: tokens.hairlineWidth,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isActive
                          ? tokens.accent
                          : tokens.mutedText.withValues(alpha: 0.4),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      layer.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            fontWeight:
                                isActive ? FontWeight.w600 : FontWeight.w500,
                            color: layer.visible
                                ? tokens.primaryText
                                : tokens.mutedText,
                          ),
                    ),
                  ),
                  Tooltip(
                    message: layer.visible ? 'Hide layer' : 'Show layer',
                    child: IconButton(
                      onPressed: onToggleVisibility,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 44,
                        minHeight: 44,
                      ),
                      icon: Icon(
                        layer.visible
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                        size: 19,
                        color: layer.visible
                            ? tokens.primaryText
                            : tokens.mutedText,
                      ),
                    ),
                  ),
                  Tooltip(
                    message: layer.locked ? 'Unlock layer' : 'Lock layer',
                    child: IconButton(
                      onPressed: onToggleLock,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 44,
                        minHeight: 44,
                      ),
                      icon: Icon(
                        layer.locked
                            ? Icons.lock_outline
                            : Icons.lock_open_outlined,
                        size: 19,
                        color: layer.locked
                            ? tokens.accent
                            : tokens.secondaryText,
                      ),
                    ),
                  ),
                ],
              ),
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      strokeLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ),
                ],
              ),
              Align(
                alignment: Alignment.centerRight,
                child: Wrap(
                  alignment: WrapAlignment.end,
                  children: <Widget>[
                    Tooltip(
                      message: 'Rename layer',
                      child: IconButton(
                        onPressed: onRename,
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
                      message: 'Move layer up',
                      child: IconButton(
                        onPressed: onMoveUp,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 44,
                          minHeight: 44,
                        ),
                        icon: Icon(
                          Icons.keyboard_arrow_up,
                          size: 20,
                          color: onMoveUp == null
                              ? tokens.mutedText
                              : tokens.secondaryText,
                        ),
                      ),
                    ),
                    Tooltip(
                      message: 'Move layer down',
                      child: IconButton(
                        onPressed: onMoveDown,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 44,
                          minHeight: 44,
                        ),
                        icon: Icon(
                          Icons.keyboard_arrow_down,
                          size: 20,
                          color: onMoveDown == null
                              ? tokens.mutedText
                              : tokens.secondaryText,
                        ),
                      ),
                    ),
                    Tooltip(
                      message: canDelete
                          ? 'Delete layer'
                          : 'At least one layer is required',
                      child: IconButton(
                        onPressed: onDelete,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 44,
                          minHeight: 44,
                        ),
                        icon: Icon(
                          Icons.delete_outline,
                          size: 18,
                          color:
                              canDelete ? tokens.destructive : tokens.mutedText,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
