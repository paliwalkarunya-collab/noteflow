import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme_tokens.dart';
import '../../../models/app_settings.dart';
import '../../../state/noteflow_controller.dart';

Future<void> showCustomizeToolbarDialog(
  BuildContext context, {
  required NoteflowController controller,
}) {
  return showDialog<void>(
    context: context,
    builder: (BuildContext dialogContext) {
      return _CustomizeToolbarDialog(controller: controller);
    },
  );
}

class _CustomizeToolbarDialog extends StatelessWidget {
  const _CustomizeToolbarDialog({required this.controller});

  final NoteflowController controller;

  static ({String label, IconData icon}) _metaForTool(String id) {
    switch (id) {
      case ToolbarToolIds.hand:
        return (label: 'Hand / Pan', icon: Icons.pan_tool_outlined);
      case ToolbarToolIds.pen:
        return (label: 'Pen', icon: Icons.edit_outlined);
      case ToolbarToolIds.highlighter:
        return (label: 'Highlighter', icon: Icons.brush_outlined);
      case ToolbarToolIds.eraser:
        return (label: 'Eraser', icon: Icons.cleaning_services_outlined);
      case ToolbarToolIds.lasso:
        return (label: 'Lasso', icon: Icons.gesture_outlined);
      case ToolbarToolIds.tape:
        return (label: 'Study Tape', icon: Icons.crop_16_9_outlined);
      case ToolbarToolIds.text:
        return (label: 'Text & Paste', icon: Icons.text_fields_rounded);
      case ToolbarToolIds.elements:
        return (label: 'Elements & Stickers', icon: Icons.widgets_outlined);
      case ToolbarToolIds.image:
        return (
          label: 'Insert Image',
          icon: Icons.add_photo_alternate_outlined,
        );
      case ToolbarToolIds.scan:
        return (
          label: 'Scan Document',
          icon: Icons.document_scanner_outlined,
        );
      case ToolbarToolIds.pageAudio:
        return (label: 'Record on Page', icon: Icons.mic_none_outlined);
      default:
        return (label: id, icon: Icons.build_outlined);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final media = MediaQuery.sizeOf(context);
    final maxWidth = math.min(400.0, media.width - 24.0);
    final maxListHeight = math.min(380.0, math.max(180.0, media.height * 0.48));

    return Dialog(
      key: const ValueKey<String>('customize-toolbar-dialog'),
      backgroundColor: tokens.modalSurface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: ListenableBuilder(
          listenable: controller,
          builder: (BuildContext context, _) {
            final order = controller.settings.toolbarToolOrder;
            final hidden = controller.settings.hiddenToolbarTools.toSet();
            final visibleCount = order
                .where((String id) => !hidden.contains(id))
                .length;

            return Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Icon(Icons.tune_rounded, color: tokens.accent),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Customize Toolbar',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context)
                              .textTheme
                              .titleSmall
                              ?.copyWith(
                                color: tokens.primaryText,
                                fontWeight: FontWeight.w700,
                              ),
                        ),
                      ),
                      TextButton(
                        key: const ValueKey<String>('customize-toolbar-reset'),
                        onPressed: controller.resetToolbarCustomization,
                        style: TextButton.styleFrom(
                          minimumSize: const Size(44, 44),
                        ),
                        child: const Text('Reset to Default'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Drag to reorder tools or toggle visibility on the rail.',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: tokens.secondaryText,
                        ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    height: maxListHeight,
                    child: ReorderableListView.builder(
                      buildDefaultDragHandles: false,
                      itemCount: order.length,
                      onReorderItem: (int oldIndex, int newIndex) {
                        final targetIndex = newIndex.clamp(0, order.length - 1);
                        if (targetIndex == oldIndex) {
                          return;
                        }
                        final next = List<String>.from(order);
                        final moved = next.removeAt(oldIndex);
                        next.insert(targetIndex, moved);
                        controller.setToolbarToolOrder(next);
                      },
                      itemBuilder: (BuildContext context, int index) {
                        final id = order[index];
                        final meta = _metaForTool(id);
                        final isVisible = !hidden.contains(id);
                        final canDisable = !isVisible || visibleCount > 1;
                        return Container(
                          key: ValueKey<String>('customize-tool-row-$id'),
                          margin: const EdgeInsets.only(bottom: 6),
                          decoration: BoxDecoration(
                            color: tokens.cardSurface,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: tokens.hairlineDivider,
                              width: tokens.hairlineWidth,
                            ),
                          ),
                          child: Row(
                            children: <Widget>[
                              ReorderableDragStartListener(
                                index: index,
                                child: SizedBox(
                                  width: 44,
                                  height: 44,
                                  child: Icon(
                                    Icons.drag_handle_rounded,
                                    size: 20,
                                    color: tokens.mutedText,
                                  ),
                                ),
                              ),
                              Icon(
                                meta.icon,
                                size: 19,
                                color: isVisible
                                    ? tokens.primaryText
                                    : tokens.mutedText,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  meta.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodyMedium
                                      ?.copyWith(
                                        color: isVisible
                                            ? tokens.primaryText
                                            : tokens.mutedText,
                                      ),
                                ),
                              ),
                              Switch(
                                key: ValueKey<String>(
                                  'customize-tool-toggle-$id',
                                ),
                                value: isVisible,
                                activeThumbColor: tokens.accent,
                                onChanged: canDisable
                                    ? (_) => controller
                                        .toggleToolbarToolVisibility(id)
                                    : null,
                              ),
                              const SizedBox(width: 4),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerRight,
                    child: SizedBox(
                      height: 44,
                      child: FilledButton(
                        key: const ValueKey<String>('customize-toolbar-done'),
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('Done'),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
