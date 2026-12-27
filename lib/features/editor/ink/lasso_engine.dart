import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart' show immutable;

import '../../../models/page_text_box.dart';
import '../../../models/stroke.dart';
import 'brush_engine.dart';

enum LassoHandle { topLeft, topRight, bottomLeft, bottomRight }

@immutable
class LassoSelection {
  LassoSelection({
    Set<String> strokeIds = const <String>{},
    Map<String, String> strokeLayerIds = const <String, String>{},
    Set<String> textBoxIds = const <String>{},
    required this.bounds,
    required List<Offset> loopPoints,
  })  : strokeIds = Set<String>.unmodifiable(strokeIds),
        strokeLayerIds = Map<String, String>.unmodifiable(strokeLayerIds),
        textBoxIds = Set<String>.unmodifiable(textBoxIds),
        loopPoints = List<Offset>.unmodifiable(loopPoints);

  final Set<String> strokeIds;
  final Map<String, String> strokeLayerIds;
  final Set<String> textBoxIds;
  final Rect bounds;
  final List<Offset> loopPoints;

  bool get isEmpty => strokeIds.isEmpty && textBoxIds.isEmpty;

  LassoSelection copyWith({
    Set<String>? strokeIds,
    Map<String, String>? strokeLayerIds,
    Set<String>? textBoxIds,
    Rect? bounds,
    List<Offset>? loopPoints,
  }) {
    return LassoSelection(
      strokeIds: strokeIds ?? this.strokeIds,
      strokeLayerIds: strokeLayerIds ?? this.strokeLayerIds,
      textBoxIds: textBoxIds ?? this.textBoxIds,
      bounds: bounds ?? this.bounds,
      loopPoints: loopPoints ?? this.loopPoints,
    );
  }
}

@immutable
class LassoClipboardData {
  LassoClipboardData({
    List<Stroke> strokes = const <Stroke>[],
    List<PageTextBox> textBoxes = const <PageTextBox>[],
    required this.bounds,
    this.sourcePageId,
    this.samePagePasteCount = 0,
  })  : strokes = List<Stroke>.unmodifiable(strokes),
        textBoxes = List<PageTextBox>.unmodifiable(textBoxes);

  final List<Stroke> strokes;
  final List<PageTextBox> textBoxes;
  final Rect bounds;
  final String? sourcePageId;
  final int samePagePasteCount;

  bool get isEmpty => strokes.isEmpty && textBoxes.isEmpty;

  LassoClipboardData copyWith({
    List<Stroke>? strokes,
    List<PageTextBox>? textBoxes,
    Rect? bounds,
    String? sourcePageId,
    int? samePagePasteCount,
  }) {
    return LassoClipboardData(
      strokes: strokes ?? this.strokes,
      textBoxes: textBoxes ?? this.textBoxes,
      bounds: bounds ?? this.bounds,
      sourcePageId: sourcePageId ?? this.sourcePageId,
      samePagePasteCount: samePagePasteCount ?? this.samePagePasteCount,
    );
  }
}

bool pointInPolygon(Offset point, List<Offset> polygon) {
  if (polygon.length < 3) {
    return false;
  }
  var inside = false;
  for (var i = 0, j = polygon.length - 1; i < polygon.length; j = i++) {
    final pi = polygon[i];
    final pj = polygon[j];
    final intersects = ((pi.dy > point.dy) != (pj.dy > point.dy)) &&
        (point.dx <
            (pj.dx - pi.dx) * (point.dy - pi.dy) / (pj.dy - pi.dy) + pi.dx);
    if (intersects) {
      inside = !inside;
    }
  }
  return inside;
}

double _orientation(Offset p, Offset q, Offset r) {
  return (q.dy - p.dy) * (r.dx - q.dx) - (q.dx - p.dx) * (r.dy - q.dy);
}

bool _onSegment(Offset p, Offset q, Offset r) {
  return q.dx <= math.max(p.dx, r.dx) + 1e-6 &&
      q.dx >= math.min(p.dx, r.dx) - 1e-6 &&
      q.dy <= math.max(p.dy, r.dy) + 1e-6 &&
      q.dy >= math.min(p.dy, r.dy) - 1e-6;
}

bool segmentsIntersect(Offset a, Offset b, Offset c, Offset d) {
  final o1 = _orientation(a, b, c);
  final o2 = _orientation(a, b, d);
  final o3 = _orientation(c, d, a);
  final o4 = _orientation(c, d, b);

  if (((o1 > 0 && o2 < 0) || (o1 < 0 && o2 > 0)) &&
      ((o3 > 0 && o4 < 0) || (o3 < 0 && o4 > 0))) {
    return true;
  }

  const eps = 1e-6;
  if (o1.abs() <= eps && _onSegment(a, c, b)) return true;
  if (o2.abs() <= eps && _onSegment(a, d, b)) return true;
  if (o3.abs() <= eps && _onSegment(c, a, d)) return true;
  if (o4.abs() <= eps && _onSegment(c, b, d)) return true;
  return false;
}

bool strokeMatchesLasso(Stroke stroke, List<Offset> lassoPolygon) {
  if (stroke.points.isEmpty || lassoPolygon.length < 3) {
    return false;
  }

  for (final p in stroke.points) {
    if (pointInPolygon(Offset(p.x, p.y), lassoPolygon)) {
      return true;
    }
  }

  final polyCount = lassoPolygon.length;
  for (var i = 0; i < stroke.points.length - 1; i++) {
    final a = Offset(stroke.points[i].x, stroke.points[i].y);
    final b = Offset(stroke.points[i + 1].x, stroke.points[i + 1].y);
    for (var j = 0; j < polyCount; j++) {
      final c = lassoPolygon[j];
      final d = lassoPolygon[(j + 1) % polyCount];
      if (segmentsIntersect(a, b, c, d)) {
        return true;
      }
    }
  }

  if (stroke.shapeKind == SnappedShapeKind.arrow && stroke.points.length >= 2) {
    final wings = arrowHeadSegments(
      Offset(stroke.points.first.x, stroke.points.first.y),
      Offset(stroke.points.last.x, stroke.points.last.y),
      stroke.baseWidth,
    );
    for (final wing in wings) {
      if (pointInPolygon(wing.b, lassoPolygon)) {
        return true;
      }
      for (var j = 0; j < polyCount; j++) {
        final c = lassoPolygon[j];
        final d = lassoPolygon[(j + 1) % polyCount];
        if (segmentsIntersect(wing.a, wing.b, c, d)) {
          return true;
        }
      }
    }
  }
  return false;
}

bool isTapOnlyLassoLoop(List<Offset> loop, {double minSpan = 10.0}) {
  if (loop.length < 3) {
    return true;
  }
  var minX = loop.first.dx;
  var maxX = loop.first.dx;
  var minY = loop.first.dy;
  var maxY = loop.first.dy;
  for (var i = 1; i < loop.length; i++) {
    final p = loop[i];
    if (p.dx < minX) minX = p.dx;
    if (p.dx > maxX) maxX = p.dx;
    if (p.dy < minY) minY = p.dy;
    if (p.dy > maxY) maxY = p.dy;
  }
  return (maxX - minX) < minSpan && (maxY - minY) < minSpan;
}

bool textBoxMatchesLasso(PageTextBox box, List<Offset> lassoPolygon) {
  if (lassoPolygon.length < 3) {
    return false;
  }
  final rect = box.approximateBounds;
  final testPoints = <Offset>[
    rect.center,
    rect.topLeft,
    rect.topRight,
    rect.bottomRight,
    rect.bottomLeft,
  ];
  for (final pt in testPoints) {
    if (pointInPolygon(pt, lassoPolygon)) {
      return true;
    }
  }

  for (final pt in lassoPolygon) {
    if (rect.contains(pt)) {
      return true;
    }
  }

  final rectEdges = <({Offset a, Offset b})>[
    (a: rect.topLeft, b: rect.topRight),
    (a: rect.topRight, b: rect.bottomRight),
    (a: rect.bottomRight, b: rect.bottomLeft),
    (a: rect.bottomLeft, b: rect.topLeft),
  ];
  final polyCount = lassoPolygon.length;
  for (final edge in rectEdges) {
    for (var j = 0; j < polyCount; j++) {
      final c = lassoPolygon[j];
      final d = lassoPolygon[(j + 1) % polyCount];
      if (segmentsIntersect(edge.a, edge.b, c, d)) {
        return true;
      }
    }
  }
  return false;
}

Rect? computeTextBoxesBounds(Iterable<PageTextBox> textBoxes) {
  Rect? union;
  for (final box in textBoxes) {
    final b = box.approximateBounds;
    union = union == null ? b : union.expandToInclude(b);
  }
  return union;
}

Rect? computeLassoSelectionBounds({
  Iterable<Stroke> strokes = const <Stroke>[],
  Iterable<PageTextBox> textBoxes = const <PageTextBox>[],
}) {
  final strokeBounds = computeStrokesBounds(strokes);
  final boxBounds = computeTextBoxesBounds(textBoxes);
  if (strokeBounds == null) {
    return boxBounds;
  }
  if (boxBounds == null) {
    return strokeBounds;
  }
  return strokeBounds.expandToInclude(boxBounds);
}

PageTextBox transformTextBox(
  PageTextBox box, {
  Offset delta = Offset.zero,
  Rect? fromBounds,
  Rect? toBounds,
}) {
  if (fromBounds != null && toBounds != null) {
    final sx = fromBounds.width.abs() > 1e-4
        ? (toBounds.width / fromBounds.width).abs()
        : 1.0;
    final sy = fromBounds.height.abs() > 1e-4
        ? (toBounds.height / fromBounds.height).abs()
        : 1.0;
    final mappedTopLeft = transformOffset(
      Offset(box.x, box.y),
      delta: delta,
      fromBounds: fromBounds,
      toBounds: toBounds,
    );
    return box.copyWith(
      x: mappedTopLeft.dx,
      y: mappedTopLeft.dy,
      width: (box.width * sx).clamp(PageTextBox.minWidth, 2000.0).toDouble(),
      fontSize: (box.fontSize * ((sx + sy) * 0.5))
          .clamp(PageTextBox.minFontSize, PageTextBox.maxFontSize)
          .toDouble(),
    );
  }
  return box.copyWith(
    x: box.x + delta.dx,
    y: box.y + delta.dy,
  );
}

Rect? computeStrokesBounds(Iterable<Stroke> strokes) {
  var initialized = false;
  var minX = 0.0;
  var maxX = 0.0;
  var minY = 0.0;
  var maxY = 0.0;

  for (final stroke in strokes) {
    final pad = math.max(stroke.baseWidth * 0.5, 2.0);
    for (final p in stroke.points) {
      if (!initialized) {
        minX = p.x - pad;
        maxX = p.x + pad;
        minY = p.y - pad;
        maxY = p.y + pad;
        initialized = true;
      } else {
        if (p.x - pad < minX) minX = p.x - pad;
        if (p.x + pad > maxX) maxX = p.x + pad;
        if (p.y - pad < minY) minY = p.y - pad;
        if (p.y + pad > maxY) maxY = p.y + pad;
      }
    }
    if (stroke.shapeKind == SnappedShapeKind.arrow && stroke.points.length >= 2) {
      for (final wing in arrowHeadSegments(
        Offset(stroke.points.first.x, stroke.points.first.y),
        Offset(stroke.points.last.x, stroke.points.last.y),
        stroke.baseWidth,
      )) {
        if (wing.b.dx - pad < minX) minX = wing.b.dx - pad;
        if (wing.b.dx + pad > maxX) maxX = wing.b.dx + pad;
        if (wing.b.dy - pad < minY) minY = wing.b.dy - pad;
        if (wing.b.dy + pad > maxY) maxY = wing.b.dy + pad;
      }
    }
  }

  if (!initialized) {
    return null;
  }

  // Ensure even perfectly flat lines produce a grabbable selection rectangle.
  if (maxX - minX < 16.0) {
    final cx = (minX + maxX) * 0.5;
    minX = cx - 8.0;
    maxX = cx + 8.0;
  }
  if (maxY - minY < 16.0) {
    final cy = (minY + maxY) * 0.5;
    minY = cy - 8.0;
    maxY = cy + 8.0;
  }

  return Rect.fromLTRB(minX, minY, maxX, maxY);
}

Offset transformOffset(
  Offset pt, {
  Offset delta = Offset.zero,
  Rect? fromBounds,
  Rect? toBounds,
}) {
  if (fromBounds != null && toBounds != null) {
    final sx = fromBounds.width.abs() > 1e-4
        ? toBounds.width / fromBounds.width
        : 1.0;
    final sy = fromBounds.height.abs() > 1e-4
        ? toBounds.height / fromBounds.height
        : 1.0;
    return Offset(
      toBounds.left + (pt.dx - fromBounds.left) * sx + delta.dx,
      toBounds.top + (pt.dy - fromBounds.top) * sy + delta.dy,
    );
  }
  return pt + delta;
}

Stroke transformStroke(
  Stroke stroke, {
  Offset delta = Offset.zero,
  Rect? fromBounds,
  Rect? toBounds,
}) {
  var widthScale = 1.0;
  if (fromBounds != null && toBounds != null) {
    final sx = fromBounds.width.abs() > 1e-4
        ? (toBounds.width / fromBounds.width).abs()
        : 1.0;
    final sy = fromBounds.height.abs() > 1e-4
        ? (toBounds.height / fromBounds.height).abs()
        : 1.0;
    widthScale = (sx + sy) * 0.5;
  }

  final transformedPoints = <StrokePoint>[
    for (final p in stroke.points)
      () {
        final mapped = transformOffset(
          Offset(p.x, p.y),
          delta: delta,
          fromBounds: fromBounds,
          toBounds: toBounds,
        );
        return p.copyWith(x: mapped.dx, y: mapped.dy);
      }(),
  ];

  return stroke.copyWith(
    points: transformedPoints,
    baseWidth: (stroke.baseWidth * widthScale).clamp(0.5, 40.0),
  );
}

Rect resizeBoundsFromHandle(
  Rect initial,
  LassoHandle handle,
  Offset currentPointer, {
  double minSize = 20.0,
}) {
  switch (handle) {
    case LassoHandle.topLeft:
      final left = math.min(currentPointer.dx, initial.right - minSize);
      final top = math.min(currentPointer.dy, initial.bottom - minSize);
      return Rect.fromLTRB(left, top, initial.right, initial.bottom);
    case LassoHandle.topRight:
      final right = math.max(currentPointer.dx, initial.left + minSize);
      final top = math.min(currentPointer.dy, initial.bottom - minSize);
      return Rect.fromLTRB(initial.left, top, right, initial.bottom);
    case LassoHandle.bottomLeft:
      final left = math.min(currentPointer.dx, initial.right - minSize);
      final bottom = math.max(currentPointer.dy, initial.top + minSize);
      return Rect.fromLTRB(left, initial.top, initial.right, bottom);
    case LassoHandle.bottomRight:
      final right = math.max(currentPointer.dx, initial.left + minSize);
      final bottom = math.max(currentPointer.dy, initial.top + minSize);
      return Rect.fromLTRB(initial.left, initial.top, right, bottom);
  }
}

Offset handlePosition(Rect bounds, LassoHandle handle) {
  switch (handle) {
    case LassoHandle.topLeft:
      return bounds.topLeft;
    case LassoHandle.topRight:
      return bounds.topRight;
    case LassoHandle.bottomLeft:
      return bounds.bottomLeft;
    case LassoHandle.bottomRight:
      return bounds.bottomRight;
  }
}
