import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme_tokens.dart';
import '../../../models/app_settings.dart';
import '../../../state/noteflow_controller.dart';
import 'apple_pencil_service.dart';

/// Opens a calm, compact Apple Pencil hardware gesture settings dialog.
/// Fits cleanly inside `320x800` Slide Over with >= 44x44px hit targets.
Future<void> showApplePencilSettingsDialog(
  BuildContext context, {
  required NoteflowController noteflowController,
}) {
  return showDialog<void>(
    context: context,
    builder: (BuildContext dialogContext) {
      return _ApplePencilSettingsDialog(
        noteflowController: noteflowController,
      );
    },
  );
}

class _ApplePencilSettingsDialog extends StatelessWidget {
  const _ApplePencilSettingsDialog({
    required this.noteflowController,
  });

  final NoteflowController noteflowController;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return AnimatedBuilder(
      animation: noteflowController,
      builder: (BuildContext context, _) {
        final settings = noteflowController.settings;

        return Dialog(
          backgroundColor: tokens.modalSurface,
          insetPadding:
              const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(
              color: tokens.hairlineDivider,
              width: tokens.hairlineWidth,
            ),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Icon(
                        Icons.edit_attributes_outlined,
                        size: 20,
                        color: tokens.accent,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Apple Pencil',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close',
                        onPressed: () => Navigator.of(context).pop(),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 44,
                          minHeight: 44,
                        ),
                        icon: const Icon(Icons.close, size: 18),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Divider(
                    height: 1,
                    thickness: tokens.hairlineWidth,
                    color: tokens.hairlineDivider,
                  ),
                  const SizedBox(height: 12),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Apple Pencil Only'),
                    subtitle: Text(
                      'Ignore finger drawing while panning with touch.',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: tokens.secondaryText,
                          ),
                    ),
                    value: settings.applePencilOnly,
                    activeThumbColor: tokens.accent,
                    onChanged: noteflowController.setApplePencilOnly,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Double-Tap Gesture',
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          color: tokens.secondaryText,
                        ),
                  ),
                  const SizedBox(height: 6),
                  _GestureActionDropdown(
                    key: const Key('pencil-double-tap-dropdown'),
                    value: settings.pencilDoubleTapAction,
                    onChanged: noteflowController.setPencilDoubleTapAction,
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Squeeze Gesture (Pencil Pro)',
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          color: tokens.secondaryText,
                        ),
                  ),
                  const SizedBox(height: 6),
                  _GestureActionDropdown(
                    key: const Key('pencil-squeeze-dropdown'),
                    value: settings.pencilSqueezeAction,
                    onChanged: noteflowController.setPencilSqueezeAction,
                  ),
                  const SizedBox(height: 14),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: const Size(64, 44),
                      ),
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Done'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _GestureActionDropdown extends StatelessWidget {
  const _GestureActionDropdown({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final ApplePencilGestureAction value;
  final ValueChanged<ApplePencilGestureAction> onChanged;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return Container(
      constraints: const BoxConstraints(minHeight: 44),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: tokens.canvasBackground,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: tokens.hairlineDivider,
          width: tokens.hairlineWidth,
        ),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<ApplePencilGestureAction>(
          value: value,
          isExpanded: true,
          dropdownColor: tokens.modalSurface,
          borderRadius: BorderRadius.circular(12),
          items: <DropdownMenuItem<ApplePencilGestureAction>>[
            for (final action in ApplePencilGestureAction.values)
              DropdownMenuItem<ApplePencilGestureAction>(
                value: action,
                child: Text(
                  applePencilGestureActionLabel(action),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (ApplePencilGestureAction? next) {
            if (next != null) {
              onChanged(next);
            }
          },
        ),
      ),
    );
  }
}
