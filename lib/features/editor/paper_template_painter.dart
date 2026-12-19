import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../models/note_page.dart';

class PaperTemplatePainter extends CustomPainter {
  const PaperTemplatePainter({
    required this.template,
    required this.paperColor,
    required this.lineColor,
    this.showMarginLine = true,
  });

  final PaperTemplate template;
  final Color paperColor;
  final Color lineColor;
  final bool showMarginLine;

  static const double _gridSpacing = 24.0;
  static const double _linedSpacing = 28.0;
  static const double _marginOffset = 56.0;

  @override
  void paint(Canvas canvas, Size size) {
    final backgroundPaint = Paint()..color = paperColor;
    canvas.drawRect(Offset.zero & size, backgroundPaint);

    switch (template) {
      case PaperTemplate.blank:
        return;
      case PaperTemplate.dotted:
        _paintDotted(canvas, size);
      case PaperTemplate.grid:
        _paintGrid(canvas, size);
      case PaperTemplate.lined:
        _paintLined(canvas, size);
    }
  }

  void _paintDotted(Canvas canvas, Size size) {
    final dotPaint = Paint()
      ..color = lineColor
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;

    final points = <Offset>[];
    for (double y = _gridSpacing; y < size.height; y += _gridSpacing) {
      for (double x = _gridSpacing; x < size.width; x += _gridSpacing) {
        points.add(Offset(x, y));
      }
    }
    if (points.isNotEmpty) {
      canvas.drawPoints(ui.PointMode.points, points, dotPaint);
    }
  }

  void _paintGrid(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = lineColor
      ..strokeWidth = 0.85
      ..isAntiAlias = false;

    for (double x = _gridSpacing; x < size.width; x += _gridSpacing) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
    }
    for (double y = _gridSpacing; y < size.height; y += _gridSpacing) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }
  }

  void _paintLined(Canvas canvas, Size size) {
    final rulePaint = Paint()
      ..color = lineColor
      ..strokeWidth = 0.9
      ..isAntiAlias = false;

    for (double y = _linedSpacing * 2; y < size.height; y += _linedSpacing) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), rulePaint);
    }

    if (showMarginLine && size.width > _marginOffset * 2) {
      final marginPaint = Paint()
        ..color = lineColor.withValues(alpha: 0.75)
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
        oldDelegate.showMarginLine != showMarginLine;
  }
}
