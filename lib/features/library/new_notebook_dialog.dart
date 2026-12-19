import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme_tokens.dart';
import '../../models/models.dart';
import '../../state/noteflow_controller.dart';

const List<int> kNotebookCoverColors = <int>[
  0xFF2F5D8C,
  0xFF3E6B5C,
  0xFF8A5A36,
  0xFF5D536B,
  0xFF9C413C,
  0xFF3D434A,
];

Future<void> showNewNotebookDialog(
  BuildContext context, {
  required NoteflowController controller,
  String? initialFolderId,
}) async {
  await showDialog<void>(
    context: context,
    builder: (BuildContext dialogContext) {
      return _NewNotebookDialog(
        controller: controller,
        initialFolderId: initialFolderId,
      );
    },
  );
}

class _NewNotebookDialog extends StatefulWidget {
  const _NewNotebookDialog({
    required this.controller,
    this.initialFolderId,
  });

  final NoteflowController controller;
  final String? initialFolderId;

  @override
  State<_NewNotebookDialog> createState() => _NewNotebookDialogState();
}

class _NewNotebookDialogState extends State<_NewNotebookDialog> {
  late final TextEditingController _titleController;
  late final TextEditingController _tagsController;
  String? _selectedFolderId;
  int _coverColorValue = kNotebookCoverColors.first;
  CanvasMode _canvasMode = CanvasMode.fixedPage;
  PageSize _pageSize = PageSize.a4;
  PaperTemplate _template = PaperTemplate.dotted;

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController();
    _tagsController = TextEditingController();

    final hasInitialFolder = widget.initialFolderId != null &&
        widget.controller.folders.any(
          (NoteFolder f) => f.id == widget.initialFolderId,
        );
    _selectedFolderId = hasInitialFolder ? widget.initialFolderId : null;
  }

  @override
  void dispose() {
    _titleController.dispose();
    _tagsController.dispose();
    super.dispose();
  }

  List<String> _parseTags(String raw) {
    final parts = raw.split(RegExp(r'[\s,]+'));
    final tags = <String>[];
    for (final part in parts) {
      final normalized = Notebook.normalizeTag(part);
      if (normalized.isNotEmpty && !tags.contains(normalized)) {
        tags.add(normalized);
      }
    }
    return tags;
  }

  String _pageSizeLabel(PageSize size) {
    switch (size) {
      case PageSize.a4:
        return 'A4 (595 × 842)';
      case PageSize.b5:
        return 'B5 (499 × 709)';
      case PageSize.letter:
        return 'Letter (612 × 792)';
      case PageSize.custom:
        return 'Custom (768 × 1024)';
    }
  }

  String _templateLabel(PaperTemplate template) {
    switch (template) {
      case PaperTemplate.blank:
        return 'Blank';
      case PaperTemplate.dotted:
        return 'Dotted';
      case PaperTemplate.grid:
        return 'Grid';
      case PaperTemplate.lined:
        return 'Lined';
    }
  }

  void _submit() {
    final title = _titleController.text.trim();
    final tags = _parseTags(_tagsController.text);
    widget.controller.createNotebook(
      title: title.isEmpty ? 'Untitled Notebook' : title,
      folderId: _selectedFolderId,
      tags: tags,
      coverColorValue: _coverColorValue,
      canvasMode: _canvasMode,
      pageSize: _pageSize,
      template: _template,
    );
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final folders = widget.controller.folders;
    final isFixedPage = _canvasMode == CanvasMode.fixedPage;

    return AlertDialog(
      backgroundColor: tokens.modalSurface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      title: Text(
        'New Notebook',
        style: TextStyle(color: tokens.primaryText),
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              TextField(
                controller: _titleController,
                autofocus: true,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'Notebook title',
                  hintText: 'e.g. Linear Algebra Notes',
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Cover Accent',
                style: Theme.of(context).textTheme.labelMedium,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: kNotebookCoverColors.map((int colorValue) {
                  final isSelected = _coverColorValue == colorValue;
                  return InkWell(
                    onTap: () => setState(() => _coverColorValue = colorValue),
                    borderRadius: BorderRadius.circular(22),
                    child: SizedBox(
                      width: tokens.minHitTarget,
                      height: tokens.minHitTarget,
                      child: Center(
                        child: Container(
                          width: 30,
                          height: 30,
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
              const SizedBox(height: 16),
              Text(
                'Canvas Mode',
                style: Theme.of(context).textTheme.labelMedium,
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<CanvasMode>(
                  segments: const <ButtonSegment<CanvasMode>>[
                    ButtonSegment<CanvasMode>(
                      value: CanvasMode.fixedPage,
                      label: Text('Fixed Page'),
                      icon: Icon(Icons.description_outlined, size: 18),
                    ),
                    ButtonSegment<CanvasMode>(
                      value: CanvasMode.infiniteCanvas,
                      label: Text('Infinite Canvas'),
                      icon: Icon(Icons.all_inclusive, size: 18),
                    ),
                  ],
                  selected: <CanvasMode>{_canvasMode},
                  onSelectionChanged: (Set<CanvasMode> selection) {
                    if (selection.isNotEmpty) {
                      setState(() => _canvasMode = selection.first);
                    }
                  },
                ),
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<PageSize>(
                initialValue: _pageSize,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: 'Page Size',
                  enabled: isFixedPage,
                ),
                onChanged: isFixedPage
                    ? (PageSize? value) {
                        if (value != null) {
                          setState(() => _pageSize = value);
                        }
                      }
                    : null,
                items: PageSize.values.map((PageSize size) {
                  return DropdownMenuItem<PageSize>(
                    value: size,
                    child: Text(
                      _pageSizeLabel(size),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 16),
              Text(
                'Paper Template',
                style: Theme.of(context).textTheme.labelMedium,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: PaperTemplate.values.map((PaperTemplate template) {
                  final selected = _template == template;
                  return ChoiceChip(
                    label: Text(_templateLabel(template)),
                    selected: selected,
                    onSelected: (_) => setState(() => _template = template),
                    selectedColor: tokens.accentSoft,
                    side: BorderSide(
                      color: selected ? tokens.accent : tokens.hairlineDivider,
                      width: tokens.hairlineWidth,
                    ),
                    labelStyle: TextStyle(
                      color: selected ? tokens.accent : tokens.primaryText,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    ),
                    materialTapTargetSize: MaterialTapTargetSize.padded,
                  );
                }).toList(),
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<String?>(
                initialValue: _selectedFolderId,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Folder',
                ),
                onChanged: (String? value) {
                  setState(() => _selectedFolderId = value);
                },
                items: <DropdownMenuItem<String?>>[
                  const DropdownMenuItem<String?>(
                    value: null,
                    child: Text(
                      'No Folder (Root)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  ...folders.map((NoteFolder folder) {
                    return DropdownMenuItem<String?>(
                      value: folder.id,
                      child: Text(
                        folder.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    );
                  }),
                ],
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _tagsController,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _submit(),
                decoration: const InputDecoration(
                  labelText: 'Initial #Tags',
                  hintText: 'e.g. #math/calculus, #lecture',
                ),
              ),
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
          onPressed: _submit,
          style: FilledButton.styleFrom(
            minimumSize: Size(tokens.minHitTarget, tokens.minHitTarget),
          ),
          child: const Text('Create Notebook'),
        ),
      ],
    );
  }
}
