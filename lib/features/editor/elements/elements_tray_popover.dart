import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme_tokens.dart';
import '../../../core/theme/motion_tokens.dart';
import '../../../models/models.dart';
import '../../../state/noteflow_controller.dart';
import '../ink/brush_engine.dart';

class ElementsTrayBody extends StatefulWidget {
  const ElementsTrayBody({
    super.key,
    required this.noteflowController,
    required this.onStampElement,
  });

  final NoteflowController noteflowController;
  final ValueChanged<SavedElement> onStampElement;

  @override
  State<ElementsTrayBody> createState() => _ElementsTrayBodyState();
}

class _ElementsTrayBodyState extends State<ElementsTrayBody> {
  String _selectedCategory = 'All';

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final allElements = widget.noteflowController.savedElements;
    final categories = <String>[
      'All',
      ...widget.noteflowController.elementCategories,
    ];
    final activeCategory = categories.contains(_selectedCategory)
        ? _selectedCategory
        : 'All';
    final visibleElements = activeCategory == 'All'
        ? allElements
        : allElements
            .where((SavedElement e) => e.category == activeCategory)
            .toList(growable: false);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                'Elements & Stickers',
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            Text(
              '${visibleElements.length}',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: tokens.mutedText,
                  ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (categories.length > 1) ...<Widget>[
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: <Widget>[
                for (final category in categories) ...<Widget>[
                  SizedBox(
                    height: 44,
                    child: ChoiceChip(
                      key: ValueKey<String>('element-cat-$category'),
                      label: Text(category),
                      selected: activeCategory == category,
                      onSelected: (_) =>
                          setState(() => _selectedCategory = category),
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
              ],
            ),
          ),
          const SizedBox(height: 10),
        ],
        if (visibleElements.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(
              'No saved elements yet.\nLasso any drawing and tap Save Element.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: tokens.secondaryText,
                    height: 1.4,
                  ),
            ),
          )
        else
          Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              for (var i = 0; i < visibleElements.length; i++) ...<Widget>[
                _ElementTile(
                  element: visibleElements[i],
                  onStamp: () => widget.onStampElement(visibleElements[i]),
                  onDelete: () => widget.noteflowController.deleteSavedElement(
                    visibleElements[i].id,
                  ),
                ),
                if (i < visibleElements.length - 1) const SizedBox(height: 8),
              ],
            ],
          ),
      ],
    );
  }
}

class _ElementTile extends StatelessWidget {
  const _ElementTile({
    required this.element,
    required this.onStamp,
    required this.onDelete,
  });

  final SavedElement element;
  final VoidCallback onStamp;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return Container(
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
          Expanded(
            child: TactileTapScale(
              child: InkWell(
                key: ValueKey<String>('stamp-element-${element.id}'),
                borderRadius: const BorderRadius.horizontal(
                  left: Radius.circular(10),
                ),
                onTap: onStamp,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Row(
                  children: <Widget>[
                    Container(
                      width: 56,
                      height: 44,
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: tokens.paperSurface,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: tokens.hairlineDivider,
                          width: tokens.hairlineWidth,
                        ),
                      ),
                      child: ElementMiniaturePreview(element: element),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(
                            element.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context)
                                .textTheme
                                .labelMedium
                                ?.copyWith(
                                  color: tokens.primaryText,
                                  fontWeight: FontWeight.w600,
                                ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            element.category,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context)
                                .textTheme
                                .labelSmall
                                ?.copyWith(color: tokens.mutedText),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            ),
          ),
          IconButton(
            key: ValueKey<String>('delete-element-${element.id}'),
            tooltip: 'Delete element',
            onPressed: onDelete,
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            icon: Icon(
              Icons.delete_outline,
              size: 18,
              color: tokens.mutedText,
            ),
          ),
        ],
      ),
    );
  }
}

class ElementMiniaturePreview extends StatelessWidget {
  const ElementMiniaturePreview({
    super.key,
    required this.element,
  });

  final SavedElement element;

  @override
  Widget build(BuildContext context) {
    final isDarkPaper = context.tokens.paperSurface.computeLuminance() < 0.35;
    return CustomPaint(
      painter: _ElementMiniaturePainter(
        element: element,
        isDarkPaper: isDarkPaper,
      ),
    );
  }
}

class _ElementMiniaturePainter extends CustomPainter {
  const _ElementMiniaturePainter({
    required this.element,
    required this.isDarkPaper,
  });

  final SavedElement element;
  final bool isDarkPaper;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) {
      return;
    }
    final elW = math.max(1.0, element.width);
    final elH = math.max(1.0, element.height);
    final scale = math.min(size.width / elW, size.height / elH);
    final dx = (size.width - elW * scale) * 0.5;
    final dy = (size.height - elH * scale) * 0.5;

    canvas.save();
    canvas.translate(dx, dy);
    canvas.scale(scale, scale);

    for (final stroke in element.strokes) {
      drawStroke(canvas, stroke, isDarkPaper: isDarkPaper);
    }

    for (final box in element.textBoxes) {
      final rect = box.approximateBounds;
      canvas.drawRect(
        rect,
        Paint()
          ..color = Color(box.colorValue).withValues(alpha: 0.25)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _ElementMiniaturePainter oldDelegate) {
    return oldDelegate.element != element ||
        oldDelegate.isDarkPaper != isDarkPaper;
  }
}
