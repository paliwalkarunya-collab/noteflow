import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme_tokens.dart';
import '../../models/models.dart';
import '../../state/noteflow_controller.dart';

const List<int> kFolderSwatchColors = <int>[
  0xFF2F5D8C,
  0xFF8A5A36,
  0xFF2E7D5B,
  0xFFC93B32,
  0xFFD97706,
  0xFF6B4C9A,
];

Future<void> showCreateFolderDialog(
  BuildContext context, {
  required NoteflowController controller,
  String? parentId,
}) async {
  await showDialog<void>(
    context: context,
    builder: (BuildContext dialogContext) {
      return _FolderNameDialog(
        title: parentId == null ? 'New Folder' : 'New Subfolder',
        confirmLabel: 'Create',
        initialName: '',
        initialColorValue: kFolderSwatchColors.first,
        showColorPicker: true,
        onConfirm: (String name, int colorValue) {
          controller.createFolder(
            name: name,
            parentId: parentId,
            colorValue: colorValue,
          );
        },
      );
    },
  );
}

Future<void> showRenameFolderDialog(
  BuildContext context, {
  required NoteflowController controller,
  required NoteFolder folder,
}) async {
  await showDialog<void>(
    context: context,
    builder: (BuildContext dialogContext) {
      return _FolderNameDialog(
        title: 'Rename Folder',
        confirmLabel: 'Save',
        initialName: folder.name,
        initialColorValue: folder.colorValue,
        showColorPicker: false,
        onConfirm: (String name, int _) {
          controller.renameFolder(folder.id, name);
        },
      );
    },
  );
}

Future<void> showDeleteFolderDialog(
  BuildContext context, {
  required NoteflowController controller,
  required NoteFolder folder,
}) async {
  final tokens = context.tokens;
  await showDialog<void>(
    context: context,
    builder: (BuildContext dialogContext) {
      return AlertDialog(
        backgroundColor: tokens.modalSurface,
        title: Text(
          'Delete "${folder.name}"?',
          style: TextStyle(color: tokens.primaryText),
        ),
        content: Text(
          'Notebooks inside this folder will remain in All Notes, and any subfolders will move up one level.',
          style: TextStyle(color: tokens.secondaryText, height: 1.45),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            style: TextButton.styleFrom(
              minimumSize: Size(tokens.minHitTarget, tokens.minHitTarget),
            ),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              controller.deleteFolder(folder.id);
              Navigator.of(dialogContext).pop();
            },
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
}

class _FolderNameDialog extends StatefulWidget {
  const _FolderNameDialog({
    required this.title,
    required this.confirmLabel,
    required this.initialName,
    required this.initialColorValue,
    required this.showColorPicker,
    required this.onConfirm,
  });

  final String title;
  final String confirmLabel;
  final String initialName;
  final int initialColorValue;
  final bool showColorPicker;
  final void Function(String name, int colorValue) onConfirm;

  @override
  State<_FolderNameDialog> createState() => _FolderNameDialogState();
}

class _FolderNameDialogState extends State<_FolderNameDialog> {
  late final TextEditingController _nameController;
  late int _selectedColorValue;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.initialName);
    _selectedColorValue = widget.initialColorValue;
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  void _submit() {
    final trimmed = _nameController.text.trim();
    if (trimmed.isEmpty) {
      return;
    }
    widget.onConfirm(trimmed, _selectedColorValue);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final canSubmit = _nameController.text.trim().isNotEmpty;

    return AlertDialog(
      backgroundColor: tokens.modalSurface,
      title: Text(
        widget.title,
        style: TextStyle(color: tokens.primaryText),
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              TextField(
                controller: _nameController,
                autofocus: true,
                textInputAction: TextInputAction.done,
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => _submit(),
                decoration: const InputDecoration(
                  labelText: 'Folder name',
                  hintText: 'e.g. Semester 2',
                ),
              ),
              if (widget.showColorPicker) ...<Widget>[
                const SizedBox(height: 16),
                Text(
                  'Folder Color',
                  style: Theme.of(context).textTheme.labelMedium,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: kFolderSwatchColors.map((int colorValue) {
                    final isSelected = _selectedColorValue == colorValue;
                    return InkWell(
                      onTap: () =>
                          setState(() => _selectedColorValue = colorValue),
                      borderRadius: BorderRadius.circular(22),
                      child: SizedBox(
                        width: tokens.minHitTarget,
                        height: tokens.minHitTarget,
                        child: Center(
                          child: Container(
                            width: 28,
                            height: 28,
                            decoration: BoxDecoration(
                              color: Color(colorValue),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: isSelected
                                    ? tokens.primaryText
                                    : tokens.hairlineDivider,
                                width: isSelected ? 2.5 : 1,
                              ),
                            ),
                            child: isSelected
                                ? const Icon(
                                    Icons.check,
                                    size: 16,
                                    color: Color(0xFFFFFFFF),
                                  )
                                : null,
                          ),
                        ),
                      ),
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
          onPressed: () => Navigator.of(context).pop(),
          style: TextButton.styleFrom(
            minimumSize: Size(tokens.minHitTarget, tokens.minHitTarget),
          ),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: canSubmit ? _submit : null,
          style: FilledButton.styleFrom(
            minimumSize: Size(tokens.minHitTarget, tokens.minHitTarget),
          ),
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}
