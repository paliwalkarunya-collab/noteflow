import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart' show immutable;

import '../../../models/stroke.dart';

@immutable
class SnappedShapeResult {
  const SnappedShapeResult({
    required this.kind,
    required this.points,
    required this.anchorStart,
    this.holdPointer,
    this.initialBounds,
    this.initialVertices,
  });

  final SnappedShapeKind kind;
  final List<StrokePoint> points;
  final Offset anchorStart;
  final Offset? holdPointer;
  final Rect? initialBounds;
  final List<Offset>? initialVertices;
}

SnappedShapeResult? classifyAndSnapShape(
  List<StrokePoint> rawPoints, {
  bool forceLine = false,
}) {
  if (rawPoints.length < 2) {
    return null;
  }

  final avgPressure = _averagePressure(rawPoints);
  final startTs = rawPoints.first.timestampMs;
  final endTs = rawPoints.last.timestampMs;
  final first = Offset(rawPoints.first.x, rawPoints.first.y);
  final last = Offset(rawPoints.last.x, rawPoints.last.y);

  if (forceLine) {
    final snappedEnd = _snapAxisIfClose(first, last);
    if ((snappedEnd - first).distance < 6.0) {
      return null;
    }
    return SnappedShapeResult(
      kind: SnappedShapeKind.line,
      points: _buildLinePoints(first, snappedEnd, avgPressure, startTs, endTs),
      anchorStart: first,
      holdPointer: last,
    );
  }

  final pathLen = _polylineLength(rawPoints);
  if (pathLen < 18.0) {
    return null;
  }

  final bbox = _boundingBox(rawPoints);
  final diag = math.sqrt(bbox.width * bbox.width + bbox.height * bbox.height);
  if (diag < 14.0) {
    return null;
  }

  // 1. Check arrow before plain line/closed loop so sharp return hooks classify cleanly.
  final arrow = _tryClassifyArrow(rawPoints, avgPressure, startTs, endTs);
  if (arrow != null) {
    return arrow;
  }

  final endDist = (last - first).distance;
  final isClosed = endDist <= math.max(28.0, math.min(pathLen * 0.24, diag * 0.42));

  if (!isClosed) {
    final straightness = endDist / pathLen;
    final maxDev = _maxPerpendicularDeviation(rawPoints, first, last);
    if (straightness >= 0.85 || maxDev <= math.max(12.0, endDist * 0.12)) {
      final snappedEnd = _snapAxisIfClose(first, last);
      return SnappedShapeResult(
        kind: SnappedShapeKind.line,
        points: _buildLinePoints(first, snappedEnd, avgPressure, startTs, endTs),
        anchorStart: first,
        holdPointer: last,
      );
    }
    return null;
  }

  // 2. Closed loop: simplify with Ramer-Douglas-Peucker to distinguish Triangle / Rectangle / Ellipse.
  final offsets = <Offset>[
    for (final p in rawPoints) Offset(p.x, p.y),
  ];
  final closedOffsets = <Offset>[...offsets, first];
  final epsilon = (math.max(bbox.width, bbox.height) * 0.08).clamp(8.0, 26.0);
  var simplified = _rdpSimplify(closedOffsets, epsilon);
  if (simplified.length > 1 && (simplified.first - simplified.last).distance < epsilon * 0.9) {
    simplified.removeLast();
  }
  simplified = _mergeShortEdges(simplified, math.max(bbox.width, bbox.height) * 0.15);

  final polyArea = _polygonArea(offsets);
  final bboxArea = math.max(bbox.width * bbox.height, 1.0);
  final areaRatio = polyArea / bboxArea;
  final ellipseError = _ellipseRadialError(offsets, bbox);
  final maxEllipseError = _maxEllipseRadialError(offsets, bbox);

  if (simplified.length == 3 && areaRatio < 0.72) {
    final tri = _buildTrianglePoints(
      simplified,
      avgPressure,
      startTs,
      endTs,
    );
    return SnappedShapeResult(
      kind: SnappedShapeKind.triangle,
      points: tri,
      anchorStart: Offset(bbox.left, bbox.top),
      holdPointer: last,
      initialBounds: bbox,
      initialVertices: List<Offset>.unmodifiable(simplified),
    );
  }

  if (simplified.length == 4 && _looksLikeRectangle(simplified, areaRatio, ellipseError)) {
    final rectPts = _buildRectanglePoints(bbox, avgPressure, startTs, endTs);
    return SnappedShapeResult(
      kind: SnappedShapeKind.rectangle,
      points: rectPts,
      anchorStart: Offset(bbox.left, bbox.top),
      holdPointer: last,
      initialBounds: bbox,
    );
  }

  // Catch slightly rounded or 5-vertex hand-drawn rectangles before ellipse fallback.
  if (areaRatio >= 0.85 && maxEllipseError > 0.24) {
    return SnappedShapeResult(
      kind: SnappedShapeKind.rectangle,
      points: _buildRectanglePoints(bbox, avgPressure, startTs, endTs),
      anchorStart: bbox.topLeft,
      holdPointer: last,
      initialBounds: bbox,
    );
  }

  if ((ellipseError <= 0.14 && maxEllipseError <= 0.30) ||
      (simplified.length >= 5 && areaRatio >= 0.55 && areaRatio < 0.85)) {
    final ellipseRect = _normalizeCircleIfClose(bbox);
    final ellipsePts =
        _buildEllipsePoints(ellipseRect, avgPressure, startTs, endTs);
    return SnappedShapeResult(
      kind: SnappedShapeKind.ellipse,
      points: ellipsePts,
      anchorStart: ellipseRect.topLeft,
      holdPointer: last,
      initialBounds: ellipseRect,
    );
  }

  if (areaRatio >= 0.74) {
    return SnappedShapeResult(
      kind: SnappedShapeKind.rectangle,
      points: _buildRectanglePoints(bbox, avgPressure, startTs, endTs),
      anchorStart: bbox.topLeft,
      holdPointer: last,
      initialBounds: bbox,
    );
  }

  if (simplified.length == 3 || (areaRatio >= 0.35 && areaRatio <= 0.62 && simplified.length <= 4)) {
    final triVerts = simplified.length >= 3
        ? simplified.take(3).toList()
        : <Offset>[
            Offset(bbox.center.dx, bbox.top),
            Offset(bbox.right, bbox.bottom),
            Offset(bbox.left, bbox.bottom),
          ];
    return SnappedShapeResult(
      kind: SnappedShapeKind.triangle,
      points: _buildTrianglePoints(triVerts, avgPressure, startTs, endTs),
      anchorStart: bbox.topLeft,
      holdPointer: last,
      initialBounds: bbox,
      initialVertices: List<Offset>.unmodifiable(triVerts),
    );
  }

  final ellipseRect = _normalizeCircleIfClose(bbox);
  return SnappedShapeResult(
    kind: SnappedShapeKind.ellipse,
    points: _buildEllipsePoints(ellipseRect, avgPressure, startTs, endTs),
    anchorStart: ellipseRect.topLeft,
    holdPointer: last,
    initialBounds: ellipseRect,
  );
}

Rect _scaleRectFromCenter(Rect initial, Offset holdPointer, Offset currentPointer) {
  final center = initial.center;
  final initialDist = (holdPointer - center).distance;
  if (initialDist < 4.0) {
    final delta = currentPointer - holdPointer;
    final halfW = math.max(8.0, initial.width * 0.5 + delta.dx);
    final halfH = math.max(8.0, initial.height * 0.5 + delta.dy);
    return Rect.fromCenter(center: center, width: halfW * 2.0, height: halfH * 2.0);
  }
  final scale = ((currentPointer - center).distance / initialDist).clamp(0.15, 8.0);
  return Rect.fromCenter(
    center: center,
    width: math.max(8.0, initial.width * scale),
    height: math.max(8.0, initial.height * scale),
  );
}

SnappedShapeResult updateSnappedShapeForDrag(
  SnappedShapeResult initial,
  Offset currentPointer,
) {
  final pressure =
      initial.points.isNotEmpty ? initial.points.first.pressure : 0.5;
  final startTs =
      initial.points.isNotEmpty ? initial.points.first.timestampMs : 0;
  final endTs =
      initial.points.isNotEmpty ? initial.points.last.timestampMs : startTs;
  final holdPtr = initial.holdPointer;
  final delta = holdPtr != null ? currentPointer - holdPtr : Offset.zero;

  switch (initial.kind) {
    case SnappedShapeKind.line:
      final end = _snapAxisIfClose(initial.anchorStart, currentPointer);
      return SnappedShapeResult(
        kind: SnappedShapeKind.line,
        points: _buildLinePoints(initial.anchorStart, end, pressure, startTs, endTs),
        anchorStart: initial.anchorStart,
        holdPointer: holdPtr,
      );
    case SnappedShapeKind.arrow:
      final tip = (holdPtr != null && initial.points.length >= 2)
          ? Offset(initial.points.last.x, initial.points.last.y) + delta
          : currentPointer;
      return SnappedShapeResult(
        kind: SnappedShapeKind.arrow,
        points: _buildLinePoints(
          initial.anchorStart,
          tip,
          pressure,
          startTs,
          endTs,
        ),
        anchorStart: initial.anchorStart,
        holdPointer: holdPtr,
      );
    case SnappedShapeKind.rectangle:
      final baseRect = initial.initialBounds;
      final rect = (baseRect != null && holdPtr != null)
          ? _scaleRectFromCenter(baseRect, holdPtr, currentPointer)
          : Rect.fromPoints(initial.anchorStart, currentPointer);
      return SnappedShapeResult(
        kind: SnappedShapeKind.rectangle,
        points: _buildRectanglePoints(rect, pressure, startTs, endTs),
        anchorStart: initial.anchorStart,
        holdPointer: holdPtr,
        initialBounds: baseRect,
      );
    case SnappedShapeKind.ellipse:
      final baseRect = initial.initialBounds;
      final rect = (baseRect != null && holdPtr != null)
          ? _scaleRectFromCenter(baseRect, holdPtr, currentPointer)
          : _normalizeCircleIfClose(
              Rect.fromPoints(initial.anchorStart, currentPointer),
            );
      return SnappedShapeResult(
        kind: SnappedShapeKind.ellipse,
        points: _buildEllipsePoints(rect, pressure, startTs, endTs),
        anchorStart: initial.anchorStart,
        holdPointer: holdPtr,
        initialBounds: baseRect,
      );
    case SnappedShapeKind.triangle:
      final baseVerts = initial.initialVertices;
      if (baseVerts != null && baseVerts.length == 3 && holdPtr != null) {
        final centroid = Offset(
          (baseVerts[0].dx + baseVerts[1].dx + baseVerts[2].dx) / 3.0,
          (baseVerts[0].dy + baseVerts[1].dy + baseVerts[2].dy) / 3.0,
        );
        final initialDist = (holdPtr - centroid).distance;
        final scale = initialDist >= 4.0
            ? ((currentPointer - centroid).distance / initialDist).clamp(0.15, 8.0)
            : 1.0;
        final scaled = <Offset>[
          for (final v in baseVerts) centroid + (v - centroid) * scale,
        ];
        return SnappedShapeResult(
          kind: SnappedShapeKind.triangle,
          points: _buildTrianglePoints(scaled, pressure, startTs, endTs),
          anchorStart: initial.anchorStart,
          holdPointer: holdPtr,
          initialBounds: initial.initialBounds,
          initialVertices: baseVerts,
        );
      }
      final rect = Rect.fromPoints(initial.anchorStart, currentPointer);
      final verts = <Offset>[
        Offset(rect.center.dx, rect.top),
        Offset(rect.right, rect.bottom),
        Offset(rect.left, rect.bottom),
      ];
      return SnappedShapeResult(
        kind: SnappedShapeKind.triangle,
        points: _buildTrianglePoints(verts, pressure, startTs, endTs),
        anchorStart: initial.anchorStart,
      );
  }
}

SnappedShapeResult? _tryClassifyArrow(
  List<StrokePoint> rawPoints,
  double avgPressure,
  int startTs,
  int endTs,
) {
  if (rawPoints.length < 4) {
    return null;
  }
  final start = Offset(rawPoints.first.x, rawPoints.first.y);
  var tipIdx = 0;
  var maxDist = 0.0;
  for (var i = 1; i < rawPoints.length; i++) {
    final d = (Offset(rawPoints[i].x, rawPoints[i].y) - start).distance;
    if (d > maxDist) {
      maxDist = d;
      tipIdx = i;
    }
  }
  if (maxDist < 28.0 || tipIdx < 1 || tipIdx >= rawPoints.length - 1) {
    return null;
  }

  final tip = Offset(rawPoints[tipIdx].x, rawPoints[tipIdx].y);
  final shaftPoints = rawPoints.sublist(0, tipIdx + 1);
  final tailPoints = rawPoints.sublist(tipIdx);
  final shaftLen = _polylineLength(shaftPoints);
  final tailLen = _polylineLength(tailPoints);
  final last = Offset(rawPoints.last.x, rawPoints.last.y);
  final endDist = (last - start).distance;
  if (shaftLen < 24.0 ||
      tailLen < 8.0 ||
      tailLen > shaftLen * 0.95 ||
      endDist < maxDist * 0.45) {
    return null;
  }

  final shaftStraightness = maxDist / shaftLen;
  final shaftDev = _maxPerpendicularDeviation(shaftPoints, start, tip);
  if (shaftStraightness < 0.86 || shaftDev > math.max(10.0, maxDist * 0.1)) {
    return null;
  }

  final shaftDir = (tip - start) / maxDist;
  var maxHookBack = 0.0;
  var hasHook = false;
  for (var i = 1; i < tailPoints.length; i++) {
    final v = Offset(tailPoints[i].x, tailPoints[i].y) - tip;
    final distFromTip = v.distance;
    if (distFromTip < 6.0 || distFromTip > maxDist * 0.45) {
      continue;
    }
    final dot = (v.dx / distFromTip) * shaftDir.dx +
        (v.dy / distFromTip) * shaftDir.dy;
    if (dot < -0.15 && distFromTip > maxHookBack) {
      maxHookBack = distFromTip;
      hasHook = true;
    }
  }
  if (!hasHook) {
    return null;
  }

  return SnappedShapeResult(
    kind: SnappedShapeKind.arrow,
    points: _buildLinePoints(start, tip, avgPressure, startTs, endTs),
    anchorStart: start,
    holdPointer: Offset(rawPoints.last.x, rawPoints.last.y),
  );
}

bool _looksLikeRectangle(
  List<Offset> corners,
  double areaRatio,
  double ellipseError,
) {
  if (corners.length != 4) {
    return false;
  }
  var rightAngleMatches = 0;
  for (var i = 0; i < 4; i++) {
    final prev = corners[(i + 3) % 4];
    final curr = corners[i];
    final next = corners[(i + 1) % 4];
    final v1 = prev - curr;
    final v2 = next - curr;
    final l1 = v1.distance;
    final l2 = v2.distance;
    if (l1 < 4.0 || l2 < 4.0) {
      return false;
    }
    final dot = ((v1.dx * v2.dx) + (v1.dy * v2.dy)) / (l1 * l2);
    if (dot.abs() <= 0.45) {
      rightAngleMatches++;
    }
  }
  return rightAngleMatches >= 3 && (areaRatio >= 0.65 || ellipseError > 0.11);
}

Rect _normalizeCircleIfClose(Rect rect) {
  final w = rect.width.abs();
  final h = rect.height.abs();
  final maxDim = math.max(w, h);
  if (maxDim < 1.0) {
    return rect;
  }
  if ((w - h).abs() / maxDim < 0.16) {
    final side = (w + h) * 0.5;
    final c = rect.center;
    return Rect.fromCenter(center: c, width: side, height: side);
  }
  return rect;
}

Offset _snapAxisIfClose(Offset start, Offset end) {
  final d = end - start;
  final dist = d.distance;
  if (dist < 1.0) {
    return end;
  }
  final angle = math.atan2(d.dy, d.dx);
  const threshold = 0.10; // ~5.7 degrees
  if (angle.abs() < threshold || (math.pi - angle.abs()) < threshold) {
    return Offset(end.dx, start.dy);
  }
  if ((angle.abs() - math.pi * 0.5).abs() < threshold) {
    return Offset(start.dx, end.dy);
  }
  return end;
}

List<StrokePoint> _buildLinePoints(
  Offset start,
  Offset end,
  double pressure,
  int startTs,
  int endTs,
) {
  return <StrokePoint>[
    StrokePoint(
      x: start.dx,
      y: start.dy,
      pressure: pressure,
      timestampMs: startTs,
    ),
    StrokePoint(
      x: end.dx,
      y: end.dy,
      pressure: pressure,
      timestampMs: endTs >= startTs ? endTs : startTs + 16,
    ),
  ];
}

List<StrokePoint> _buildRectanglePoints(
  Rect rect,
  double pressure,
  int startTs,
  int endTs,
) {
  final corners = <Offset>[
    rect.topLeft,
    rect.topRight,
    rect.bottomRight,
    rect.bottomLeft,
    rect.topLeft,
  ];
  return _pointsFromOffsets(corners, pressure, startTs, endTs);
}

List<StrokePoint> _buildTrianglePoints(
  List<Offset> vertices,
  double pressure,
  int startTs,
  int endTs,
) {
  final closed = <Offset>[...vertices, vertices.first];
  return _pointsFromOffsets(closed, pressure, startTs, endTs);
}

List<StrokePoint> _buildEllipsePoints(
  Rect rect,
  double pressure,
  int startTs,
  int endTs,
) {
  const segments = 48;
  final cx = rect.center.dx;
  final cy = rect.center.dy;
  final rx = rect.width.abs() * 0.5;
  final ry = rect.height.abs() * 0.5;
  final offsets = <Offset>[];
  for (var i = 0; i <= segments; i++) {
    final angle = (2.0 * math.pi * i) / segments;
    offsets.add(Offset(cx + math.cos(angle) * rx, cy + math.sin(angle) * ry));
  }
  return _pointsFromOffsets(offsets, pressure, startTs, endTs);
}

List<StrokePoint> _pointsFromOffsets(
  List<Offset> offsets,
  double pressure,
  int startTs,
  int endTs,
) {
  final span = math.max(endTs - startTs, offsets.length);
  return <StrokePoint>[
    for (var i = 0; i < offsets.length; i++)
      StrokePoint(
        x: offsets[i].dx,
        y: offsets[i].dy,
        pressure: pressure,
        timestampMs: startTs +
            ((offsets.length <= 1 ? 0 : (span * i) ~/ (offsets.length - 1))),
      ),
  ];
}

double _averagePressure(List<StrokePoint> points) {
  var sum = 0.0;
  for (final p in points) {
    sum += p.pressure;
  }
  return (sum / points.length).clamp(0.1, 1.0);
}

double _polylineLength(List<StrokePoint> points) {
  var sum = 0.0;
  for (var i = 1; i < points.length; i++) {
    final dx = points[i].x - points[i - 1].x;
    final dy = points[i].y - points[i - 1].y;
    sum += math.sqrt(dx * dx + dy * dy);
  }
  return sum;
}

Rect _boundingBox(List<StrokePoint> points) {
  var minX = points.first.x;
  var maxX = points.first.x;
  var minY = points.first.y;
  var maxY = points.first.y;
  for (final p in points) {
    if (p.x < minX) minX = p.x;
    if (p.x > maxX) maxX = p.x;
    if (p.y < minY) minY = p.y;
    if (p.y > maxY) maxY = p.y;
  }
  return Rect.fromLTRB(minX, minY, maxX, maxY);
}

double _maxPerpendicularDeviation(
  List<StrokePoint> points,
  Offset a,
  Offset b,
) {
  final ab = b - a;
  final len = ab.distance;
  if (len <= 1e-4) {
    return 0.0;
  }
  var maxDev = 0.0;
  for (final p in points) {
    final dev = ((ab.dy * (p.x - a.dx)) - (ab.dx * (p.y - a.dy))).abs() / len;
    if (dev > maxDev) {
      maxDev = dev;
    }
  }
  return maxDev;
}

List<Offset> _rdpSimplify(List<Offset> points, double epsilon) {
  if (points.length <= 2) {
    return List<Offset>.from(points);
  }
  final first = points.first;
  final last = points.last;
  var maxDist = -1.0;
  var splitIdx = 0;

  final ab = last - first;
  final len = ab.distance;
  for (var i = 1; i < points.length - 1; i++) {
    final p = points[i];
    final d = len <= 1e-4
        ? (p - first).distance
        : ((ab.dy * (p.dx - first.dx)) - (ab.dx * (p.dy - first.dy))).abs() / len;
    if (d > maxDist) {
      maxDist = d;
      splitIdx = i;
    }
  }

  if (maxDist > epsilon) {
    final left = _rdpSimplify(points.sublist(0, splitIdx + 1), epsilon);
    final right = _rdpSimplify(points.sublist(splitIdx), epsilon);
    return <Offset>[...left.sublist(0, left.length - 1), ...right];
  }
  return <Offset>[first, last];
}

List<Offset> _mergeShortEdges(List<Offset> vertices, double minEdgeLen) {
  if (vertices.length <= 3) {
    return vertices;
  }
  final out = List<Offset>.from(vertices);
  var changed = true;
  while (changed && out.length > 3) {
    changed = false;
    for (var i = 0; i < out.length; i++) {
      final nextIdx = (i + 1) % out.length;
      if ((out[nextIdx] - out[i]).distance < minEdgeLen) {
        out.removeAt(nextIdx);
        changed = true;
        break;
      }
    }
  }
  return out;
}

double _polygonArea(List<Offset> points) {
  if (points.length < 3) {
    return 0.0;
  }
  var sum = 0.0;
  for (var i = 0; i < points.length; i++) {
    final a = points[i];
    final b = points[(i + 1) % points.length];
    sum += a.dx * b.dy - b.dx * a.dy;
  }
  return sum.abs() * 0.5;
}

double _ellipseRadialError(List<Offset> points, Rect bbox) {
  final rx = bbox.width * 0.5;
  final ry = bbox.height * 0.5;
  if (rx < 2.0 || ry < 2.0) {
    return 1.0;
  }
  final cx = bbox.center.dx;
  final cy = bbox.center.dy;
  var totalErr = 0.0;
  for (final p in points) {
    final nx = (p.dx - cx) / rx;
    final ny = (p.dy - cy) / ry;
    totalErr += (math.sqrt(nx * nx + ny * ny) - 1.0).abs();
  }
  return totalErr / points.length;
}

double _maxEllipseRadialError(List<Offset> points, Rect bbox) {
  final rx = bbox.width * 0.5;
  final ry = bbox.height * 0.5;
  if (rx < 2.0 || ry < 2.0) {
    return 1.0;
  }
  final cx = bbox.center.dx;
  final cy = bbox.center.dy;
  var maxErr = 0.0;
  for (final p in points) {
    final nx = (p.dx - cx) / rx;
    final ny = (p.dy - cy) / ry;
    final err = (math.sqrt(nx * nx + ny * ny) - 1.0).abs();
    if (err > maxErr) {
      maxErr = err;
    }
  }
  return maxErr;
}
