import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme_tokens.dart';
import '../../models/models.dart';
import '../../state/noteflow_controller.dart';
import 'notebook_card.dart';

const List<int> kNotebookCoverColors = <int>[
  0xFF2F5D8C,
  0xFF3E6B5C,
  0xFF8A5A36,
  0xFF5D536B,
  0xFF9C413C,
  0xFF3D434A,
];

String notebookCoverStyleLabel(NotebookCoverStyle style) {
  switch (style) {
    case NotebookCoverStyle.minimalSolid:
      return 'Minimal';
    case NotebookCoverStyle.subtleSpine:
      return 'Spine';
    case NotebookCoverStyle.cleanGridAccent:
      return 'Grid Accent';
  }
}

Future<void> showNewNotebookDialog(
  BuildContext context, {
  required NoteflowController controller,
  String? initialFolderId,
}) async {
  await showDialog<void>(
    context: context,
    builder: (BuildContext dialogContext) {
      return _NotebookDetailsDialog(
        controller: controller,
        initialFolderId: initialFolderId,
      );
    },
  );
}

Future<void> showEditNotebookDialog(
  BuildContext context, {
  required NoteflowController controller,
  required Notebook notebook,
}) async {
  await showDialog<void>(
    context: context,
    builder: (BuildContext dialogContext) {
      return _NotebookDetailsDialog(
        controller: controller,
        editingNotebook: notebook,
      );
    },
  );
}

class _NotebookDetailsDialog extends StatefulWidget {
  const _NotebookDetailsDialog({
    required this.controller,
    this.initialFolderId,
    this.editingNotebook,
  });

  final NoteflowController controller;
  final String? initialFolderId;
  final Notebook? editingNotebook;

  bool get isEditing => editingNotebook != null;

  @override
  State<_NotebookDetailsDialog> createState() => _NotebookDetailsDialogState();
}

class _NotebookDetailsDialogState extends State<_NotebookDetailsDialog> {
  late final TextEditingController _titleController;
  late final TextEditingController _tagsController;
  String? _selectedFolderId;
  int _coverColorValue = kNotebookCoverColors.first;
  NotebookCoverStyle _coverStyle = NotebookCoverStyle.minimalSolid;
  CanvasMode _canvasMode = CanvasMode.fixedPage;
  PageSize _pageSize = PageSize.a4;
  PaperTemplate _template = PaperTemplate.dotted;

  @override
  void initState() {
    super.initState();
    final existing = widget.editingNotebook;
    if (existing != null) {
      _titleController = TextEditingController(text: existing.title);
      _tagsController = TextEditingController(text: existing.tags.join(', '));
      _coverColorValue = existing.coverColorValue;
      _coverStyle = existing.coverStyle;
      final hasFolder = existing.folderId != null &&
          widget.controller.folders.any(
            (NoteFolder f) => f.id == existing.folderId,
          );
      _selectedFolderId = hasFolder ? existing.folderId : null;
    } else {
      _titleController = TextEditingController();
      _tagsController = TextEditingController();
      final hasInitialFolder = widget.initialFolderId != null &&
          widget.controller.folders.any(
            (NoteFolder f) => f.id == widget.initialFolderId,
          );
      _selectedFolderId = hasInitialFolder ? widget.initialFolderId : null;
    }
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
    final safeTitle = title.isEmpty ? 'Untitled Notebook' : title;
    final tags = _parseTags(_tagsController.text);
    final existing = widget.editingNotebook;

    if (existing != null) {
      final updated = existing.copyWith(
        title: safeTitle,
        folderId: _selectedFolderId,
        clearFolderId: _selectedFolderId == null,
        tags: tags,
        coverColorValue: _coverColorValue,
        coverStyle: _coverStyle,
      );
      widget.controller.updateNotebook(updated);
    } else {
      widget.controller.createNotebook(
        title: safeTitle,
        folderId: _selectedFolderId,
        tags: tags,
        coverColorValue: _coverColorValue,
        coverStyle: _coverStyle,
        canvasMode: _canvasMode,
        pageSize: _pageSize,
        template: _template,
      );
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final folders = widget.controller.folders;
    final isFixedPage = _canvasMode == CanvasMode.fixedPage;
    final isEditing = widget.isEditing;

    return AlertDialog(
      backgroundColor: tokens.modalSurface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      titlePadding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
      contentPadding: const EdgeInsets.fromLTRB(20, 6, 20, 6),
      actionsPadding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
      title: Text(
        isEditing ? 'Edit Notebook' : 'New Notebook',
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
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  'Cover Style',
                  style: Theme.of(context).textTheme.labelMedium,
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: NotebookCoverStyle.values
                      .map((NotebookCoverStyle style) {
                    return _CoverStyleTile(
                      style: style,
                      coverColor: Color(_coverColorValue),
                      selected: _coverStyle == style,
                      onTap: () => setState(() => _coverStyle = style),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 8),
                Text(
                  'Cover Accent',
                  style: Theme.of(context).textTheme.labelMedium,
                ),
                const SizedBox(height: 2),
                Wrap(
                  spacing: 2,
                  runSpacing: 2,
                  children: kNotebookCoverColors.map((int colorValue) {
                    final isSelected = _coverColorValue == colorValue;
                    return InkWell(
                      onTap: () =>
                          setState(() => _coverColorValue = colorValue),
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
                if (!isEditing) ...<Widget>[
                  const SizedBox(height: 10),
                  Text(
                    'Canvas Mode',
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                  const SizedBox(height: 6),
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
                  const SizedBox(height: 12),
                  DropdownButtonFormField<PageSize>(
                    initialValue: _pageSize,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: 'Page Size',
                      enabled: isFixedPage,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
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
                  const SizedBox(height: 12),
                  Text(
                    'Paper Template',
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children:
                        PaperTemplate.values.map((PaperTemplate template) {
                      final selected = _template == template;
                      return ChoiceChip(
                        label: Text(_templateLabel(template)),
                        selected: selected,
                        onSelected: (_) =>
                            setState(() => _template = template),
                        selectedColor: tokens.accentSoft,
                        side: BorderSide(
                          color: selected
                              ? tokens.accent
                              : tokens.hairlineDivider,
                          width: tokens.hairlineWidth,
                        ),
                        labelStyle: TextStyle(
                          color:
                              selected ? tokens.accent : tokens.primaryText,
                          fontWeight:
                              selected ? FontWeight.w600 : FontWeight.w400,
                        ),
                        materialTapTargetSize: MaterialTapTargetSize.padded,
                      );
                    }).toList(),
                  ),
                ],
                const SizedBox(height: 12),
                DropdownButtonFormField<String?>(
                  initialValue: _selectedFolderId,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Folder',
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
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
                  decoration: InputDecoration(
                    labelText: isEditing ? '#Tags' : 'Initial #Tags',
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
          child: Text(isEditing ? 'Save Changes' : 'Create Notebook'),
        ),
      ],
    );
  }
}

class _CoverStyleTile extends StatelessWidget {
  const _CoverStyleTile({
    required this.style,
    required this.coverColor,
    required this.selected,
    required this.onTap,
  });

  final NotebookCoverStyle style;
  final Color coverColor;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final label = notebookCoverStyleLabel(style);

    return Material(
      color: selected ? tokens.accentSoft : tokens.cardSurface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
          color: selected ? tokens.accent : tokens.hairlineDivider,
          width: selected ? 1.5 : tokens.hairlineWidth,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minWidth: 68,
            minHeight: tokens.minHitTarget,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Container(
                  width: 24,
                  height: 28,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: tokens.paperSurface,
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(
                      color: tokens.hairlineDivider,
                      width: 0.75,
                    ),
                  ),
                  child: _buildMiniatureCover(),
                ),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: selected ? tokens.accent : tokens.primaryText,
                        fontWeight:
                            selected ? FontWeight.w600 : FontWeight.w500,
                      ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMiniatureCover() {
    switch (style) {
      case NotebookCoverStyle.minimalSolid:
        return Align(
          alignment: Alignment.topCenter,
          child: Container(height: 4, color: coverColor),
        );
      case NotebookCoverStyle.subtleSpine:
        return Row(
          children: <Widget>[
            Container(
              width: 7,
              color: coverColor,
              child: Align(
                alignment: Alignment.centerRight,
                child: Container(width: 1, color: const Color(0x40FFFFFF)),
              ),
            ),
            const Expanded(child: SizedBox.shrink()),
          ],
        );
      case NotebookCoverStyle.cleanGridAccent:
        return Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            height: 11,
            width: double.infinity,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: coverColor.withValues(alpha: 0.14),
                border: Border(
                  bottom: BorderSide(
                    color: coverColor.withValues(alpha: 0.5),
                    width: 0.75,
                  ),
                ),
              ),
              child: CustomPaint(
                painter: CoverGridAccentPainter(
                  lineColor: coverColor.withValues(alpha: 0.28),
                  spacing: 6,
                ),
              ),
            ),
          ),
        );
    }
  }
}
