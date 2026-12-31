import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals, setEquals;
import 'package:material_ui/material_ui.dart';

import '../../models/models.dart';
import 'ink/brush_engine.dart';
import 'ink/lasso_engine.dart';
import 'ink/layer_picture_cache.dart';

export 'ink/brush_engine.dart'
    show
        BrushPresetDefaults,
        IncrementalStrokeBuilder,
        RibbonPolygon,
        StrokeWidthRun,
        buildRibbonPath,
        buildRibbonPolygon,
        buildSmoothStrokePath,
        computeRibbonHalfWidths,
        drawStroke,
        drawStrokePoints,
        paintBuiltStroke,
        prepareInkPoints,
        resampleCatmullRom,
        smoothStrokePoints;

class InkCanvasPainter extends CustomPainter {
  const InkCanvasPainter({
    required this.layers,
    this.pictureCache,
    this.isDarkPaper = false,
    this.hiddenStrokeIds = const <String>{},
  });

  final List<NoteLayer> layers;
  final LayerPictureCache? pictureCache;
  final bool isDarkPaper;
  final Set<String> hiddenStrokeIds;

  @override
  void paint(Canvas canvas, Size size) {
    final cache = pictureCache;
    for (final layer in layers) {
      if (!layer.visible || layer.strokes.isEmpty) {
        continue;
      }

      final hasHiddenStroke = hiddenStrokeIds.isNotEmpty &&
          layer.strokes.any((Stroke s) => hiddenStrokeIds.contains(s.id));
      if (cache != null && !hasHiddenStroke) {
        final picture = cache.pictureForLayer(
          layer,
          size,
          isDarkPaper: isDarkPaper,
        );
        canvas.drawPicture(picture);
        continue;
      }

      final needsSaveLayer = layer.opacity < 1.0;
      if (needsSaveLayer) {
        canvas.saveLayer(
          Offset.zero & size,
          Paint()
            ..color = const Color(0xFFFFFFFF).withValues(alpha: layer.opacity),
        );
      }

      for (final stroke in layer.strokes) {
        if (hiddenStrokeIds.contains(stroke.id)) {
          continue;
        }
        if (cache != null) {
          cache.drawStrokeCached(canvas, stroke, isDarkPaper: isDarkPaper);
        } else {
          drawStroke(canvas, stroke, isDarkPaper: isDarkPaper);
        }
      }

      if (needsSaveLayer) {
        canvas.restore();
      }
    }
  }

  @override
  bool shouldRepaint(covariant InkCanvasPainter oldDelegate) {
    return oldDelegate.isDarkPaper != isDarkPaper ||
        oldDelegate.pictureCache != pictureCache ||
        !setEquals(oldDelegate.hiddenStrokeIds, hiddenStrokeIds) ||
        !listEquals(oldDelegate.layers, layers);
  }
}

class ActiveStrokePainter extends CustomPainter {
  const ActiveStrokePainter({
    required Listenable repaint,
    required this.paintActiveStroke,
  }) : super(repaint: repaint);

  final void Function(Canvas canvas, Size size) paintActiveStroke;

  @override
  void paint(Canvas canvas, Size size) {
    paintActiveStroke(canvas, size);
  }

  @override
  bool shouldRepaint(covariant ActiveStrokePainter oldDelegate) {
    return oldDelegate.paintActiveStroke != paintActiveStroke;
  }
}

void drawDashedPath(
  Canvas canvas,
  List<Offset> points, {
  required Paint paint,
  bool closed = false,
  double dashLength = 6.0,
  double gapLength = 4.0,
}) {
  if (points.length < 2) {
    return;
  }
  final total = closed ? points.length : points.length - 1;
  var remaining = dashLength;
  var drawing = true;

  for (var i = 0; i < total; i++) {
    final a = points[i];
    final b = points[(i + 1) % points.length];
    final segLen = (b - a).distance;
    if (segLen <= 1e-4) {
      continue;
    }
    var consumed = 0.0;
    while (consumed < segLen - 1e-4) {
      final take = remaining < (segLen - consumed)
          ? remaining
          : (segLen - consumed);
      final t0 = consumed / segLen;
      final t1 = (consumed + take) / segLen;
      if (drawing) {
        canvas.drawLine(Offset.lerp(a, b, t0)!, Offset.lerp(a, b, t1)!, paint);
      }
      consumed += take;
      remaining -= take;
      if (remaining <= 1e-4) {
        drawing = !drawing;
        remaining = drawing ? dashLength : gapLength;
      }
    }
  }
}

void drawLassoSelectionOverlay(
  Canvas canvas, {
  required LassoSelection selection,
  required Color accentColor,
  required Color handleFillColor,
  double zoomScale = 1.0,
  Offset previewDelta = Offset.zero,
  Rect? previewFromBounds,
  Rect? previewToBounds,
}) {
  final invScale = (1.0 / zoomScale).clamp(0.25, 2.5);
  final mappedBounds = previewToBounds ?? selection.bounds.shift(previewDelta);
  final mappedLoop = <Offset>[
    for (final pt in selection.loopPoints)
      transformOffset(
        pt,
        delta: previewToBounds == null ? previewDelta : Offset.zero,
        fromBounds: previewFromBounds,
        toBounds: previewToBounds,
      ),
  ];

  // Subtle translucent fill + dashed freehand lasso loop.
  if (mappedLoop.length >= 3) {
    final loopPath = ui.Path()..moveTo(mappedLoop.first.dx, mappedLoop.first.dy);
    for (var i = 1; i < mappedLoop.length; i++) {
      loopPath.lineTo(mappedLoop[i].dx, mappedLoop[i].dy);
    }
    loopPath.close();
    canvas.drawPath(
      loopPath,
      Paint()
        ..color = accentColor.withValues(alpha: 0.06)
        ..style = PaintingStyle.fill,
    );
    drawDashedPath(
      canvas,
      mappedLoop,
      closed: true,
      dashLength: 6.0 * invScale,
      gapLength: 4.0 * invScale,
      paint: Paint()
        ..color = accentColor.withValues(alpha: 0.55)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2 * invScale
        ..strokeCap = StrokeCap.round
        ..isAntiAlias = true,
    );
  }

  // Crisp bounding box rectangle + 4 corner resize handles.
  final boxCorners = <Offset>[
    mappedBounds.topLeft,
    mappedBounds.topRight,
    mappedBounds.bottomRight,
    mappedBounds.bottomLeft,
  ];
  drawDashedPath(
    canvas,
    boxCorners,
    closed: true,
    dashLength: 5.0 * invScale,
    gapLength: 4.0 * invScale,
    paint: Paint()
      ..color = accentColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3 * invScale
      ..isAntiAlias = true,
  );

  final handleRadius = 5.5 * invScale;
  final fillPaint = Paint()
    ..color = handleFillColor
    ..style = PaintingStyle.fill
    ..isAntiAlias = true;
  final strokePaint = Paint()
    ..color = accentColor
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.6 * invScale
    ..isAntiAlias = true;

  for (final handle in LassoHandle.values) {
    final pos = handlePosition(mappedBounds, handle);
    canvas.drawCircle(pos, handleRadius, fillPaint);
    canvas.drawCircle(pos, handleRadius, strokePaint);
  }
}

void drawEraserCursor(
  Canvas canvas, {
  required Offset position,
  required double radius,
  required bool isPrecision,
  required bool highlighterOnly,
  required Color accentColor,
  required Color neutralColor,
}) {
  final ringColor = highlighterOnly ? const Color(0xFFD97706) : accentColor;
  canvas.drawCircle(
    position,
    radius,
    Paint()
      ..color = ringColor.withValues(alpha: isPrecision ? 0.12 : 0.08)
      ..style = PaintingStyle.fill,
  );
  canvas.drawCircle(
    position,
    radius,
    Paint()
      ..color = isPrecision ? ringColor : neutralColor.withValues(alpha: 0.7)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..isAntiAlias = true,
  );
}
