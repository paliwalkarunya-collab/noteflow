import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme_tokens.dart';
import '../../../models/models.dart';
import '../../../state/noteflow_controller.dart';
import '../editor_controller.dart';

String _presetSpecLabel(BrushPreset preset) {
  final widthLabel = preset.baseWidth % 1 == 0
      ? '${preset.baseWidth.round()} pt'
      : '${preset.baseWidth.toStringAsFixed(1)} pt';
  if (preset.toolType == StrokeToolType.highlighter) {
    return 'Highlighter · $widthLabel · ${(preset.opacity * 100).round()}%';
  }
  final profileName = switch (preset.brushProfile) {
    BrushProfile.ballpoint => 'Ballpoint',
    BrushProfile.fountain => 'Fountain',
    BrushProfile.custom => 'Custom',
    BrushProfile.highlighter => 'Highlighter',
  };
  final patternSuffix = preset.strokePattern == StrokePattern.solid
      ? ''
      : ' · ${preset.strokePattern.name}';
  return '$profileName · $widthLabel$patternSuffix';
}

/// Compact 1-tap preset strip used inside the Pen/Highlighter popovers.
class BrushPresetStrip extends StatelessWidget {
  const BrushPresetStrip({
    super.key,
    required this.noteflowController,
    required this.editorController,
    this.filterTool,
    this.onOpenManager,
  });

  final NoteflowController noteflowController;
  final EditorController editorController;
  final StrokeToolType? filterTool;
  final VoidCallback? onOpenManager;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final allPresets = noteflowController.settings.brushPresets;
    final presets = filterTool == null
        ? allPresets
        : allPresets
            .where((BrushPreset p) => p.toolType == filterTool)
            .toList(growable: false);
    if (presets.isEmpty && onOpenManager == null) {
      return const SizedBox.shrink();
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                'Presets',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: tokens.secondaryText,
                    ),
              ),
            ),
            if (onOpenManager != null)
              TextButton(
                onPressed: onOpenManager,
                style: TextButton.styleFrom(
                  minimumSize: const Size(44, 44),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                child: const Text('Manage'),
              ),
          ],
        ),
        if (presets.isNotEmpty)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                for (var i = 0; i < presets.length; i++) ...<Widget>[
                  if (i > 0) const SizedBox(width: 6),
                  _PresetQuickChip(
                    preset: presets[i],
                    isSelected: !editorController.isPanMode &&
                        !editorController.isLassoMode &&
                        !editorController.isTapeMode &&
                        editorController.activeBrushPresetId == presets[i].id,
                    onTap: () => editorController.applyBrushPreset(presets[i]),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

class _PresetQuickChip extends StatelessWidget {
  const _PresetQuickChip({
    required this.preset,
    required this.isSelected,
    required this.onTap,
  });

  final BrushPreset preset;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final dotSize = (preset.baseWidth * 0.7 + 5.0).clamp(6.0, 16.0);
    return Material(
      color: isSelected ? tokens.accentSoft : tokens.cardSurface,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: isSelected ? tokens.accent : tokens.hairlineDivider,
                width: tokens.hairlineWidth,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Container(
                  width: dotSize,
                  height: dotSize,
                  decoration: BoxDecoration(
                    color: Color(preset.colorValue).withValues(
                      alpha: preset.opacity,
                    ),
                    shape: BoxShape.circle,
                    border: Border.all(color: tokens.hairlineDivider),
                  ),
                ),
                const SizedBox(width: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 120),
                  child: Text(
                    preset.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          color: isSelected ? tokens.accent : tokens.primaryText,
                          fontWeight:
                              isSelected ? FontWeight.w600 : FontWeight.w500,
                        ),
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

/// Opens the minimalist Brush Presets manager modal sheet.
Future<void> showBrushPresetsSheet(
  BuildContext context, {
  required NoteflowController noteflowController,
  required EditorController editorController,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (BuildContext sheetContext) {
      return _BrushPresetsSheet(
        noteflowController: noteflowController,
        editorController: editorController,
      );
    },
  );
}

enum _PresetMenuAction { moveUp, moveDown, rename, delete }

class _BrushPresetsSheet extends StatelessWidget {
  const _BrushPresetsSheet({
    required this.noteflowController,
    required this.editorController,
  });

  final NoteflowController noteflowController;
  final EditorController editorController;

  Future<void> _promptSaveCurrent(BuildContext context) async {
    final suggested = editorController.activeTool == StrokeToolType.highlighter
        ? 'Custom Highlighter'
        : switch (editorController.activePenProfile) {
            BrushProfile.ballpoint => 'Custom Ballpoint',
            BrushProfile.fountain => 'Custom Fountain',
            BrushProfile.custom => 'Custom Brush',
            BrushProfile.highlighter => 'Custom Highlighter',
          };
    final name = await _promptPresetName(
      context,
      title: 'Save Brush Preset',
      initialValue: suggested,
      confirmLabel: 'Save',
    );
    if (name == null) {
      return;
    }
    editorController.saveCurrentBrushAsPreset(name);
  }

  Future<void> _promptRename(BuildContext context, BrushPreset preset) async {
    final name = await _promptPresetName(
      context,
      title: 'Rename Preset',
      initialValue: preset.name,
      confirmLabel: 'Rename',
    );
    if (name == null) {
      return;
    }
    noteflowController.renameBrushPreset(preset.id, name);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final screenHeight = MediaQuery.sizeOf(context).height;
    final maxHeight = (screenHeight * 0.78).clamp(260.0, 620.0);

    return AnimatedBuilder(
      animation: Listenable.merge(<Listenable>[
        noteflowController,
        editorController,
      ]),
      builder: (BuildContext context, _) {
        final presets = noteflowController.settings.brushPresets;
        return Container(
          constraints: BoxConstraints(maxHeight: maxHeight, maxWidth: 520),
          decoration: BoxDecoration(
            color: tokens.modalSurface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
            border: Border.all(
              color: tokens.hairlineDivider,
              width: tokens.hairlineWidth,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            'Brush Presets',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          Text(
                            'Tap to apply immediately',
                            style:
                                Theme.of(context).textTheme.bodySmall?.copyWith(
                                      color: tokens.mutedText,
                                    ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close brush presets',
                      onPressed: () => Navigator.of(context).maybePop(),
                      constraints:
                          const BoxConstraints(minWidth: 44, minHeight: 44),
                      icon: Icon(Icons.close, color: tokens.secondaryText),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: tokens.hairlineDivider),
              Flexible(
                child: presets.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Text(
                              'No saved brush presets',
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Save your current brush or restore the starter set.',
                              textAlign: TextAlign.center,
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(color: tokens.mutedText),
                            ),
                            const SizedBox(height: 16),
                            OutlinedButton(
                              onPressed:
                                  noteflowController.restoreDefaultBrushPresets,
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(44, 44),
                              ),
                              child: const Text('Restore Defaults'),
                            ),
                          ],
                        ),
                      )
                    : LayoutBuilder(
                        builder:
                            (BuildContext context, BoxConstraints constraints) {
                          final isCompact = constraints.maxWidth < 420;
                          return ListView.separated(
                            shrinkWrap: true,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            itemCount: presets.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 8),
                            itemBuilder: (BuildContext context, int index) {
                              final preset = presets[index];
                              final isSelected = !editorController.isPanMode &&
                                  !editorController.isLassoMode &&
                                  !editorController.isTapeMode &&
                                  editorController.activeBrushPresetId ==
                                      preset.id;
                              return _PresetRowCard(
                                preset: preset,
                                isSelected: isSelected,
                                isCompact: isCompact,
                                canMoveUp: index > 0,
                                canMoveDown: index < presets.length - 1,
                                onApply: () {
                                  editorController.applyBrushPreset(preset);
                                  Navigator.of(context).maybePop();
                                },
                                onMoveUp: () => noteflowController
                                    .reorderBrushPreset(index, index - 1),
                                onMoveDown: () => noteflowController
                                    .reorderBrushPreset(index, index + 2),
                                onRename: () => _promptRename(context, preset),
                                onDelete: () => noteflowController
                                    .deleteBrushPreset(preset.id),
                              );
                            },
                          );
                        },
                      ),
              ),
              Divider(height: 1, color: tokens.hairlineDivider),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    FilledButton.icon(
                      onPressed: () => _promptSaveCurrent(context),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(44, 44),
                        backgroundColor: tokens.accent,
                      ),
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text('Save Current Brush'),
                    ),
                    if (presets.isNotEmpty)
                      TextButton(
                        onPressed:
                            noteflowController.restoreDefaultBrushPresets,
                        style: TextButton.styleFrom(
                          minimumSize: const Size(44, 44),
                        ),
                        child: const Text('Restore Defaults'),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _PresetRowCard extends StatelessWidget {
  const _PresetRowCard({
    required this.preset,
    required this.isSelected,
    required this.isCompact,
    required this.canMoveUp,
    required this.canMoveDown,
    required this.onApply,
    required this.onMoveUp,
    required this.onMoveDown,
    required this.onRename,
    required this.onDelete,
  });

  final BrushPreset preset;
  final bool isSelected;
  final bool isCompact;
  final bool canMoveUp;
  final bool canMoveDown;
  final VoidCallback onApply;
  final VoidCallback onMoveUp;
  final VoidCallback onMoveDown;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final previewHeight = (preset.baseWidth * 0.65).clamp(2.5, 16.0);

    return Material(
      color: isSelected ? tokens.accentSoft : tokens.cardSurface,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onApply,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isSelected ? tokens.accent : tokens.hairlineDivider,
              width: tokens.hairlineWidth,
            ),
          ),
          child: Row(
            children: <Widget>[
              Container(
                width: 34,
                height: 34,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: tokens.paperSurface,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: tokens.hairlineDivider),
                ),
                child: Container(
                  width: 22,
                  height: previewHeight,
                  decoration: BoxDecoration(
                    color: Color(preset.colorValue).withValues(
                      alpha: preset.opacity,
                    ),
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      preset.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                            color: isSelected
                                ? tokens.accent
                                : tokens.primaryText,
                          ),
                    ),
                    Text(
                      _presetSpecLabel(preset),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: tokens.mutedText,
                          ),
                    ),
                  ],
                ),
              ),
              if (isCompact)
                PopupMenuButton<_PresetMenuAction>(
                  tooltip: 'Preset options',
                  constraints:
                      const BoxConstraints(minWidth: 44, minHeight: 44),
                  onSelected: (_PresetMenuAction action) {
                    switch (action) {
                      case _PresetMenuAction.moveUp:
                        onMoveUp();
                      case _PresetMenuAction.moveDown:
                        onMoveDown();
                      case _PresetMenuAction.rename:
                        onRename();
                      case _PresetMenuAction.delete:
                        onDelete();
                    }
                  },
                  itemBuilder: (BuildContext context) =>
                      <PopupMenuEntry<_PresetMenuAction>>[
                    PopupMenuItem<_PresetMenuAction>(
                      value: _PresetMenuAction.moveUp,
                      enabled: canMoveUp,
                      child: const Text('Move Up'),
                    ),
                    PopupMenuItem<_PresetMenuAction>(
                      value: _PresetMenuAction.moveDown,
                      enabled: canMoveDown,
                      child: const Text('Move Down'),
                    ),
                    const PopupMenuItem<_PresetMenuAction>(
                      value: _PresetMenuAction.rename,
                      child: Text('Rename'),
                    ),
                    PopupMenuItem<_PresetMenuAction>(
                      value: _PresetMenuAction.delete,
                      child: Text(
                        'Delete',
                        style: TextStyle(color: tokens.destructive),
                      ),
                    ),
                  ],
                  child: SizedBox(
                    width: 44,
                    height: 44,
                    child: Icon(
                      Icons.more_horiz,
                      size: 20,
                      color: tokens.secondaryText,
                    ),
                  ),
                )
              else ...<Widget>[
                IconButton(
                  tooltip: 'Move preset up',
                  onPressed: canMoveUp ? onMoveUp : null,
                  padding: EdgeInsets.zero,
                  constraints:
                      const BoxConstraints(minWidth: 44, minHeight: 44),
                  icon: const Icon(Icons.arrow_upward, size: 18),
                ),
                IconButton(
                  tooltip: 'Move preset down',
                  onPressed: canMoveDown ? onMoveDown : null,
                  padding: EdgeInsets.zero,
                  constraints:
                      const BoxConstraints(minWidth: 44, minHeight: 44),
                  icon: const Icon(Icons.arrow_downward, size: 18),
                ),
                IconButton(
                  tooltip: 'Rename preset',
                  onPressed: onRename,
                  padding: EdgeInsets.zero,
                  constraints:
                      const BoxConstraints(minWidth: 44, minHeight: 44),
                  icon: const Icon(Icons.edit_outlined, size: 18),
                ),
                IconButton(
                  tooltip: 'Delete preset',
                  onPressed: onDelete,
                  padding: EdgeInsets.zero,
                  constraints:
                      const BoxConstraints(minWidth: 44, minHeight: 44),
                  icon: Icon(
                    Icons.delete_outline,
                    size: 18,
                    color: tokens.destructive,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

Future<String?> _promptPresetName(
  BuildContext context, {
  required String title,
  required String initialValue,
  required String confirmLabel,
}) async {
  final result = await showDialog<String>(
    context: context,
    builder: (BuildContext dialogContext) {
      return _PresetNameDialog(
        title: title,
        initialValue: initialValue,
        confirmLabel: confirmLabel,
      );
    },
  );
  if (result == null || result.isEmpty) {
    return null;
  }
  return result;
}

class _PresetNameDialog extends StatefulWidget {
  const _PresetNameDialog({
    required this.title,
    required this.initialValue,
    required this.confirmLabel,
  });

  final String title;
  final String initialValue;
  final String confirmLabel;

  @override
  State<_PresetNameDialog> createState() => _PresetNameDialogState();
}

class _PresetNameDialogState extends State<_PresetNameDialog> {
  late final TextEditingController _textController;

  @override
  void initState() {
    super.initState();
    _textController = TextEditingController(text: widget.initialValue);
  }

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _textController,
        autofocus: true,
        maxLength: 32,
        decoration: const InputDecoration(
          labelText: 'Preset name',
          border: OutlineInputBorder(),
        ),
        onSubmitted: (String value) {
          Navigator.of(context).pop(value.trim());
        },
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () =>
              Navigator.of(context).pop(_textController.text.trim()),
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}
