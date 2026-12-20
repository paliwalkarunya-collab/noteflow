import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme_tokens.dart';

Future<({String name, String category})?> showSaveElementDialog(
  BuildContext context, {
  required String defaultName,
  List<String> existingCategories = const <String>[],
}) {
  return showDialog<({String name, String category})>(
    context: context,
    builder: (BuildContext dialogContext) {
      return _SaveElementDialog(
        defaultName: defaultName,
        existingCategories: existingCategories,
      );
    },
  );
}

class _SaveElementDialog extends StatefulWidget {
  const _SaveElementDialog({
    required this.defaultName,
    required this.existingCategories,
  });

  final String defaultName;
  final List<String> existingCategories;

  @override
  State<_SaveElementDialog> createState() => _SaveElementDialogState();
}

class _SaveElementDialogState extends State<_SaveElementDialog> {
  late final TextEditingController _nameController;
  late String _category;

  static const List<String> _baseCategories = <String>[
    'Custom',
    'Math',
    'Diagrams',
    'STEM',
  ];

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.defaultName);
    _category = 'Custom';
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final categories = <String>{
      ..._baseCategories,
      ...widget.existingCategories,
    }.toList();
    final maxWidth = math.min(340.0, MediaQuery.sizeOf(context).width - 32.0);

    return AlertDialog(
      title: const Text('Save Element'),
      content: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              TextField(
                key: const ValueKey<String>('save-element-name-input'),
                controller: _nameController,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Name',
                  hintText: 'e.g. Force Diagram',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'Category',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: tokens.secondaryText,
                    ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: <Widget>[
                  for (final cat in categories)
                    SizedBox(
                      height: 44,
                      child: ChoiceChip(
                        label: Text(cat),
                        selected: _category == cat,
                        onSelected: (_) => setState(() => _category = cat),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: <Widget>[
        SizedBox(
          height: 44,
          child: TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
        ),
        SizedBox(
          height: 44,
          child: FilledButton(
            key: const ValueKey<String>('save-element-confirm-button'),
            onPressed: () {
              final entered = _nameController.text.trim();
              Navigator.of(context).pop((
                name: entered.isEmpty ? widget.defaultName : entered,
                category: _category,
              ));
            },
            child: const Text('Save'),
          ),
        ),
      ],
    );
  }
}
