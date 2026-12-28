import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme_tokens.dart';
import '../../../core/theme/paper_color_resolver.dart';
import '../../../models/note_page.dart';
import '../editor_controller.dart';
import '../paper_template_painter.dart';
import 'hsv_color_picker.dart';

const List<({String label, int colorValue})> kPaperBackgroundSwatches =
    <({String label, int colorValue})>[
  (label: 'Theme Default', colorValue: kThemePaperColorSentinel),
  (label: 'True Black', colorValue: 0xFF000000),
  (label: 'Soft Dark', colorValue: 0xFF1C1C1E),
  (label: 'Pure White', colorValue: 0xFFFFFFFF),
  (label: 'Warm Cream', colorValue: 0xFFFBF7EE),
  (label: 'Legal Yellow', colorValue: 0xFFFEF9E7),
  (label: 'Pale Blue', colorValue: 0xFFF0F6FC),
  (label: 'Sage', colorValue: 0xFFEFF6F1),
];

const List<({String label, int? colorValue})> kTemplateLineSwatches =
    <({String label, int? colorValue})>[
  (label: 'Theme Default', colorValue: null),
  (label: 'Slate', colorValue: 0xFF94A3B8),
  (label: 'Sepia', colorValue: 0xFFBFA98E),
  (label: 'Sage', colorValue: 0xFF8AA896),
  (label: 'Blueprint', colorValue: 0xFF6B9AD0),
  (label: 'Graphite', colorValue: 0xFF636366),
];

/// Opens the Paper & Template Customizer modal for the active page.
Future<void> showPaperCustomizerDialog(
  BuildContext context, {
  required EditorController editorController,
}) {
  return showDialog<void>(
    context: context,
    builder: (BuildContext dialogContext) {
      return _PaperCustomizerDialog(editorController: editorController);
    },
  );
}

class _PaperCustomizerDialog extends StatefulWidget {
  const _PaperCustomizerDialog({required this.editorController});

  final EditorController editorController;

  @override
  State<_PaperCustomizerDialog> createState() => _PaperCustomizerDialogState();
}

class _PaperCustomizerDialogState extends State<_PaperCustomizerDialog> {
  late final TextEditingController _widthController;
  late final TextEditingController _heightController;

  @override
  void initState() {
    super.initState();
    final page = widget.editorController.currentPage;
    final size = page?.effectiveLogicalSize ?? PageSize.custom.logicalSize;
    _widthController =
        TextEditingController(text: size.width.round().toString());
    _heightController =
        TextEditingController(text: size.height.round().toString());
  }

  @override
  void dispose() {
    _widthController.dispose();
    _heightController.dispose();
    super.dispose();
  }

  void _applyCustomSize() {
    final w = double.tryParse(_widthController.text.trim());
    final h = double.tryParse(_heightController.text.trim());
    if (w == null || h == null) {
      return;
    }
    widget.editorController.updateCurrentPagePaper(
      pageSize: PageSize.custom,
      customWidth: w.clamp(240.0, 2400.0).toDouble(),
      customHeight: h.clamp(240.0, 3200.0).toDouble(),
    );
  }

  Future<void> _showCustomPaperColorDialog(
    BuildContext context,
    Color currentPaperColor,
  ) async {
    var selectedColorValue = currentPaperColor.toARGB32() | 0xFF000000;
    await showDialog<void>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          title: const Text('Custom Paper Color'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 300),
            child: SingleChildScrollView(
              child: HsvColorPickerPanel(
                initialColorValue: selectedColorValue,
                showSwatchManager: false,
                onColorChanged: (int argb) {
                  selectedColorValue = argb;
                },
              ),
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                widget.editorController.updateCurrentPagePaper(
                  paperColorValue: selectedColorValue,
                );
                Navigator.of(dialogContext).pop();
              },
              child: const Text('Apply'),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return AnimatedBuilder(
      animation: widget.editorController,
      builder: (BuildContext context, _) {
        final page = widget.editorController.currentPage;
        if (page == null) {
          return const SizedBox.shrink();
        }
        final isInfinite = page.canvasMode == CanvasMode.infiniteCanvas;
        final paperColor = resolvePagePaperColor(
          page,
          brightnessForThemeTokens(tokens),
          themeTokens: tokens,
        );
        final lineColor = resolveTemplateLineColor(
          paperColor,
          page: page,
          themeTokens: tokens,
        );
        final spacing = page.effectiveTemplateSpacing;
        final defaultSpacing =
            page.template == PaperTemplate.lined ? 28.0 : 24.0;
        final showGridControls = page.template != PaperTemplate.blank;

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
            constraints: const BoxConstraints(maxWidth: 420, maxHeight: 680),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 12, 8, 10),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          'Paper & Template',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close paper customizer',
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
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: Container(
                            height: 108,
                            decoration: BoxDecoration(
                              border: Border.all(
                                color: tokens.hairlineDivider,
                                width: tokens.hairlineWidth,
                              ),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: CustomPaint(
                              painter: PaperTemplatePainter(
                                template: page.template,
                                paperColor: paperColor,
                                lineColor: lineColor,
                                spacing: page.templateSpacing,
                                lineOpacity: page.templateLineOpacity,
                                showMarginLine:
                                    !isInfinite && page.showMarginLine,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          'Template',
                          style: Theme.of(context).textTheme.labelMedium,
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: <Widget>[
                            for (final tpl in PaperTemplate.values)
                              _ChoicePill(
                                label: _templateLabel(tpl),
                                selected: page.template == tpl,
                                onTap: () => widget.editorController
                                    .updateCurrentPagePaper(template: tpl),
                              ),
                          ],
                        ),
                        if (showGridControls) ...<Widget>[
                          Divider(height: 24, color: tokens.hairlineDivider),
                          Row(
                            children: <Widget>[
                              Expanded(
                                child: Text(
                                  'Spacing',
                                  style:
                                      Theme.of(context).textTheme.labelMedium,
                                ),
                              ),
                              Text(
                                '${spacing.round()} pt',
                                style: Theme.of(context)
                                    .textTheme
                                    .labelMedium
                                    ?.copyWith(fontWeight: FontWeight.w600),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: <Widget>[
                              _ChoicePill(
                                label: 'Narrow',
                                selected: (spacing - 18.0).abs() < 1.0,
                                onTap: () => widget.editorController
                                    .updateCurrentPagePaper(
                                  templateSpacing: 18.0,
                                ),
                              ),
                              _ChoicePill(
                                label: 'Medium',
                                selected:
                                    (spacing - defaultSpacing).abs() < 1.0,
                                onTap: () => widget.editorController
                                    .updateCurrentPagePaper(
                                  clearTemplateSpacing: true,
                                ),
                              ),
                              _ChoicePill(
                                label: 'Wide',
                                selected: (spacing - 36.0).abs() < 1.0,
                                onTap: () => widget.editorController
                                    .updateCurrentPagePaper(
                                  templateSpacing: 36.0,
                                ),
                              ),
                            ],
                          ),
                          SizedBox(
                            height: 44,
                            child: Slider(
                              value: spacing,
                              min: NotePage.minTemplateSpacing,
                              max: NotePage.maxTemplateSpacing,
                              divisions: 52,
                              activeColor: tokens.accent,
                              onChanged: (double value) => widget
                                  .editorController
                                  .updateCurrentPagePaper(
                                templateSpacing: value.roundToDouble(),
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: <Widget>[
                              Expanded(
                                child: Text(
                                  'Line Opacity',
                                  style:
                                      Theme.of(context).textTheme.labelMedium,
                                ),
                              ),
                              Text(
                                '${(page.templateLineOpacity * 100).round()}%',
                                style: Theme.of(context)
                                    .textTheme
                                    .labelMedium
                                    ?.copyWith(fontWeight: FontWeight.w600),
                              ),
                            ],
                          ),
                          SizedBox(
                            height: 44,
                            child: Slider(
                              value: page.templateLineOpacity.clamp(0.15, 1.0),
                              min: 0.15,
                              max: 1.0,
                              activeColor: tokens.accent,
                              onChanged: (double value) => widget
                                  .editorController
                                  .updateCurrentPagePaper(
                                templateLineOpacity: value,
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Line Tint',
                            style: Theme.of(context).textTheme.labelMedium,
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 4,
                            runSpacing: 4,
                            children: <Widget>[
                              for (final swatch in kTemplateLineSwatches)
                                _ColorCircleSwatch(
                                  tooltip: swatch.label,
                                  color: swatch.colorValue == null
                                      ? tokens.templateLineColor
                                      : Color(swatch.colorValue!),
                                  isThemeDefault: swatch.colorValue == null,
                                  selected: page.templateLineColorValue ==
                                      swatch.colorValue,
                                  onTap: () => widget.editorController
                                      .updateCurrentPagePaper(
                                    templateLineColorValue: swatch.colorValue,
                                    clearTemplateLineColor:
                                        swatch.colorValue == null,
                                  ),
                                ),
                            ],
                          ),
                          if (page.template == PaperTemplate.lined) ...<Widget>[
                            const SizedBox(height: 8),
                            InkWell(
                              borderRadius: BorderRadius.circular(10),
                              onTap: isInfinite
                                  ? null
                                  : () => widget.editorController
                                      .updateCurrentPagePaper(
                                        showMarginLine: !page.showMarginLine,
                                      ),
                              child: ConstrainedBox(
                                constraints:
                                    const BoxConstraints(minHeight: 44),
                                child: Row(
                                  children: <Widget>[
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: <Widget>[
                                          Text(
                                            'Left Margin Guide',
                                            style: Theme.of(context)
                                                .textTheme
                                                .labelLarge,
                                          ),
                                          if (isInfinite)
                                            Text(
                                              'Available in Fixed Page mode',
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .bodySmall
                                                  ?.copyWith(
                                                    color: tokens.mutedText,
                                                  ),
                                            ),
                                        ],
                                      ),
                                    ),
                                    Switch(
                                      value: page.showMarginLine,
                                      activeThumbColor: tokens.accent,
                                      onChanged: isInfinite
                                          ? null
                                          : (bool value) => widget
                                              .editorController
                                              .updateCurrentPagePaper(
                                                showMarginLine: value,
                                              ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ],
                        Divider(height: 24, color: tokens.hairlineDivider),
                        Text(
                          'Paper Color',
                          style: Theme.of(context).textTheme.labelMedium,
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 4,
                          runSpacing: 4,
                          children: <Widget>[
                            for (final swatch in kPaperBackgroundSwatches)
                              _ColorCircleSwatch(
                                tooltip: swatch.label,
                                color: swatch.colorValue ==
                                        kThemePaperColorSentinel
                                    ? tokens.paperSurface
                                    : Color(swatch.colorValue),
                                isThemeDefault: swatch.colorValue ==
                                    kThemePaperColorSentinel,
                                selected:
                                    page.paperColorValue == swatch.colorValue,
                                onTap: () => widget.editorController
                                    .updateCurrentPagePaper(
                                  paperColorValue: swatch.colorValue,
                                ),
                              ),
                            Tooltip(
                              message: 'Custom paper color',
                              child: InkWell(
                                onTap: () => _showCustomPaperColorDialog(
                                  context,
                                  paperColor,
                                ),
                                borderRadius: BorderRadius.circular(22),
                                child: SizedBox(
                                  width: 44,
                                  height: 44,
                                  child: Center(
                                    child: Container(
                                      width: 28,
                                      height: 28,
                                      decoration: BoxDecoration(
                                        color: kPaperBackgroundSwatches.any(
                                          (s) =>
                                              s.colorValue ==
                                              page.paperColorValue,
                                        )
                                            ? tokens.cardSurface
                                            : paperColor,
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: kPaperBackgroundSwatches.any(
                                            (s) =>
                                                s.colorValue ==
                                                page.paperColorValue,
                                          )
                                              ? tokens.hairlineDivider
                                              : tokens.accent,
                                          width: kPaperBackgroundSwatches.any(
                                            (s) =>
                                                s.colorValue ==
                                                page.paperColorValue,
                                          )
                                              ? 1.0
                                              : 2.5,
                                        ),
                                      ),
                                      child: Icon(
                                        Icons.colorize_outlined,
                                        size: 14,
                                        color: tokens.secondaryText,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        Divider(height: 24, color: tokens.hairlineDivider),
                        Text(
                          'Canvas Mode',
                          style: Theme.of(context).textTheme.labelMedium,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Switching preserves all strokes, layers, tapes, and PDFs.',
                          style: Theme.of(context)
                              .textTheme
                              .bodySmall
                              ?.copyWith(color: tokens.mutedText),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: <Widget>[
                            _ChoicePill(
                              label: 'Fixed Page',
                              selected: !isInfinite,
                              onTap: () => widget.editorController
                                  .updateCurrentPagePaper(
                                canvasMode: CanvasMode.fixedPage,
                              ),
                            ),
                            _ChoicePill(
                              label: 'Infinite Canvas',
                              selected: isInfinite,
                              onTap: () => widget.editorController
                                  .updateCurrentPagePaper(
                                canvasMode: CanvasMode.infiniteCanvas,
                              ),
                            ),
                          ],
                        ),
                        if (!isInfinite) ...<Widget>[
                          const SizedBox(height: 12),
                          Text(
                            'Page Size',
                            style: Theme.of(context).textTheme.labelMedium,
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: <Widget>[
                              for (final size in PageSize.values)
                                _ChoicePill(
                                  label: _pageSizeLabel(size),
                                  selected: page.pageSize == size,
                                  onTap: () => widget.editorController
                                      .updateCurrentPagePaper(pageSize: size),
                                ),
                            ],
                          ),
                          if (page.pageSize == PageSize.custom) ...<Widget>[
                            const SizedBox(height: 10),
                            Row(
                              children: <Widget>[
                                Expanded(
                                  child: TextField(
                                    controller: _widthController,
                                    keyboardType: TextInputType.number,
                                    decoration: const InputDecoration(
                                      labelText: 'Width (pt)',
                                      isDense: true,
                                    ),
                                    onSubmitted: (_) => _applyCustomSize(),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: TextField(
                                    controller: _heightController,
                                    keyboardType: TextInputType.number,
                                    decoration: const InputDecoration(
                                      labelText: 'Height (pt)',
                                      isDense: true,
                                    ),
                                    onSubmitted: (_) => _applyCustomSize(),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                OutlinedButton(
                                  onPressed: _applyCustomSize,
                                  style: OutlinedButton.styleFrom(
                                    minimumSize: const Size(44, 44),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                    ),
                                  ),
                                  child: const Text('Apply'),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ],
                    ),
                  ),
                ),
                Divider(height: 1, color: tokens.hairlineDivider),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton(
                      onPressed: () => Navigator.of(context).maybePop(),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(64, 44),
                        backgroundColor: tokens.accent,
                      ),
                      child: const Text('Done'),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  static String _templateLabel(PaperTemplate template) {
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

  static String _pageSizeLabel(PageSize size) {
    switch (size) {
      case PageSize.a4:
        return 'A4';
      case PageSize.b5:
        return 'B5';
      case PageSize.letter:
        return 'Letter';
      case PageSize.custom:
        return 'Custom';
    }
  }
}

class _ChoicePill extends StatelessWidget {
  const _ChoicePill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Material(
      color: selected ? tokens.accentSoft : tokens.cardSurface,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: selected ? tokens.accent : tokens.hairlineDivider,
                width: tokens.hairlineWidth,
              ),
            ),
            child: Center(
              widthFactor: 1.0,
              heightFactor: 1.0,
              child: Text(
                label,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: selected ? tokens.accent : tokens.primaryText,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ColorCircleSwatch extends StatelessWidget {
  const _ColorCircleSwatch({
    required this.tooltip,
    required this.color,
    required this.selected,
    required this.onTap,
    this.isThemeDefault = false,
  });

  final String tooltip;
  final Color color;
  final bool selected;
  final bool isThemeDefault;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(22),
        child: SizedBox(
          width: 44,
          height: 44,
          child: Center(
            child: Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected ? tokens.accent : tokens.hairlineDivider,
                  width: selected ? 2.5 : 1.0,
                ),
              ),
              child: isThemeDefault
                  ? Icon(
                      Icons.auto_awesome_outlined,
                      size: 13,
                      color: color.computeLuminance() < 0.4
                          ? Colors.white70
                          : Colors.black54,
                    )
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}
