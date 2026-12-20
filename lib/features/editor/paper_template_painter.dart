import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../models/note_page.dart';

class PaperTemplatePainter extends CustomPainter {
  const PaperTemplatePainter({
    required this.template,
    required this.paperColor,
    required this.lineColor,
    this.spacing,
    this.lineOpacity = 1.0,
    this.showMarginLine = true,
  });

  final PaperTemplate template;
  final Color paperColor;
  final Color lineColor;
  final double? spacing;
  final double lineOpacity;
  final bool showMarginLine;

  static const double _gridSpacing = 24.0;
  static const double _linedSpacing = 28.0;
  static const double _marginOffset = 56.0;

  double get _effectiveSpacing {
    final raw =
        spacing ?? (template == PaperTemplate.lined ? _linedSpacing : _gridSpacing);
    return raw
        .clamp(NotePage.minTemplateSpacing, NotePage.maxTemplateSpacing)
        .toDouble();
  }

  Color get _effectiveLineColor {
    final clampedOpacity = lineOpacity.clamp(0.1, 1.0).toDouble();
    if (clampedOpacity >= 0.999) {
      return lineColor;
    }
    return lineColor.withValues(
      alpha: (lineColor.a * clampedOpacity).clamp(0.0, 1.0),
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    final backgroundPaint = Paint()..color = paperColor;
    canvas.drawRect(Offset.zero & size, backgroundPaint);

    final step = _effectiveSpacing;
    final effectiveColor = _effectiveLineColor;

    switch (template) {
      case PaperTemplate.blank:
        return;
      case PaperTemplate.dotted:
        _paintDotted(canvas, size, step, effectiveColor);
      case PaperTemplate.grid:
        _paintGrid(canvas, size, step, effectiveColor);
      case PaperTemplate.lined:
        _paintLined(canvas, size, step, effectiveColor);
    }
  }

  void _paintDotted(
    Canvas canvas,
    Size size,
    double step,
    Color effectiveColor,
  ) {
    final dotPaint = Paint()
      ..color = effectiveColor
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;

    final points = <Offset>[];
    for (double y = step; y < size.height; y += step) {
      for (double x = step; x < size.width; x += step) {
        points.add(Offset(x, y));
      }
    }
    if (points.isNotEmpty) {
      canvas.drawPoints(ui.PointMode.points, points, dotPaint);
    }
  }

  void _paintGrid(
    Canvas canvas,
    Size size,
    double step,
    Color effectiveColor,
  ) {
    final gridPaint = Paint()
      ..color = effectiveColor
      ..strokeWidth = 0.85
      ..isAntiAlias = false;

    for (double x = step; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
    }
    for (double y = step; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }
  }

  void _paintLined(
    Canvas canvas,
    Size size,
    double step,
    Color effectiveColor,
  ) {
    final rulePaint = Paint()
      ..color = effectiveColor
      ..strokeWidth = 0.9
      ..isAntiAlias = false;

    for (double y = step * 2; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), rulePaint);
    }

    if (showMarginLine && size.width > _marginOffset * 2) {
      final marginPaint = Paint()
        ..color = effectiveColor.withValues(alpha: effectiveColor.a * 0.75)
        ..strokeWidth = 1.0
        ..isAntiAlias = false;
      canvas.drawLine(
        const Offset(_marginOffset, 0),
        Offset(_marginOffset, size.height),
        marginPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant PaperTemplatePainter oldDelegate) {
    return oldDelegate.template != template ||
        oldDelegate.paperColor != paperColor ||
        oldDelegate.lineColor != lineColor ||
        oldDelegate.spacing != spacing ||
        oldDelegate.lineOpacity != lineOpacity ||
        oldDelegate.showMarginLine != showMarginLine;
  }
}
