import 'dart:math' as math;
import 'dart:ui';

import '../../../models/stroke.dart';
import 'brush_engine.dart';

double distanceToSegment(Offset p, Offset a, Offset b) {
  final ab = b - a;
  final lengthSquared = ab.dx * ab.dx + ab.dy * ab.dy;
  if (lengthSquared == 0.0) {
    return (p - a).distance;
  }
  final ap = p - a;
  final t = ((ap.dx * ab.dx + ap.dy * ab.dy) / lengthSquared).clamp(0.0, 1.0);
  final projection = Offset(a.dx + ab.dx * t, a.dy + ab.dy * t);
  return (p - projection).distance;
}

double _cross(Offset a, Offset b) => a.dx * b.dy - a.dy * b.dx;

bool _segmentsCross(Offset a, Offset b, Offset c, Offset d) {
  final ab = b - a;
  final cd = d - c;
  final denom = _cross(ab, cd);
  if (denom.abs() <= 1e-12) {
    return false;
  }
  final ac = c - a;
  final t = _cross(ac, cd) / denom;
  final u = _cross(ac, ab) / denom;
  return t >= 0.0 && t <= 1.0 && u >= 0.0 && u <= 1.0;
}

double segmentToSegmentDistance(Offset a, Offset b, Offset c, Offset d) {
  if (_segmentsCross(a, b, c, d)) {
    return 0.0;
  }
  final d1 = distanceToSegment(a, c, d);
  final d2 = distanceToSegment(b, c, d);
  final d3 = distanceToSegment(c, a, b);
  final d4 = distanceToSegment(d, a, b);
  return math.min(math.min(d1, d2), math.min(d3, d4));
}

({double start, double end})? _segmentDiskInterval(
  Offset a,
  Offset b,
  Offset center,
  double radius,
) {
  final rSq = radius * radius;
  final d = b - a;
  final f = a - center;
  final qa = d.dx * d.dx + d.dy * d.dy;
  if (qa <= 1e-12) {
    return (f.dx * f.dx + f.dy * f.dy) <= rSq ? (start: 0.0, end: 1.0) : null;
  }
  final qb = 2.0 * (f.dx * d.dx + f.dy * d.dy);
  final qc = (f.dx * f.dx + f.dy * f.dy) - rSq;
  final disc = qb * qb - 4.0 * qa * qc;
  if (disc < 0.0) {
    return null;
  }
  final sqrtDisc = math.sqrt(disc);
  final t1 = ((-qb - sqrtDisc) / (2.0 * qa)).clamp(0.0, 1.0);
  final t2 = ((-qb + sqrtDisc) / (2.0 * qa)).clamp(0.0, 1.0);
  if (t2 < t1) {
    return null;
  }
  return (start: t1, end: t2);
}

({double start, double end})? _clipLinearInterval(
  double c0,
  double c1,
  double lo,
  double hi,
  double tMin,
  double tMax,
) {
  if (c1.abs() <= 1e-12) {
    return (c0 < lo || c0 > hi) ? null : (start: tMin, end: tMax);
  }
  final r1 = (lo - c0) / c1;
  final r2 = (hi - c0) / c1;
  final a = math.min(r1, r2);
  final b = math.max(r1, r2);
  final nextMin = math.max(tMin, a);
  final nextMax = math.min(tMax, b);
  return nextMax < nextMin ? null : (start: nextMin, end: nextMax);
}

/// Exact interval `[start, end] ⊆ [0, 1]` where `a + t*(b - a)` lies inside
/// the closed capsule around `[capStart, capEnd]` with radius [radius].
/// Returns `null` when disjoint or touching only at a single tangent point.
({double start, double end})? segmentCapsuleIntersection(
  Offset a,
  Offset b,
  Offset capStart,
  Offset capEnd,
  double radius,
) {
  if (radius <= 0.0) {
    return null;
  }
  final d0 = _segmentDiskInterval(a, b, capStart, radius);
  final capVec = capEnd - capStart;
  final capLen = capVec.distance;
  if (capLen <= 1e-9) {
    if (d0 == null || (d0.end - d0.start) <= 1e-7) {
      return null;
    }
    return d0;
  }

  final d1 = _segmentDiskInterval(a, b, capEnd, radius);
  final ux = capVec.dx / capLen;
  final uy = capVec.dy / capLen;
  final nx = -uy;
  final ny = ux;
  final relA = a - capStart;
  final ab = b - a;

  var rectInterval = _clipLinearInterval(
    relA.dx * ux + relA.dy * uy,
    ab.dx * ux + ab.dy * uy,
    0.0,
    capLen,
    0.0,
    1.0,
  );
  if (rectInterval != null) {
    rectInterval = _clipLinearInterval(
      relA.dx * nx + relA.dy * ny,
      ab.dx * nx + ab.dy * ny,
      -radius,
      radius,
      rectInterval.start,
      rectInterval.end,
    );
  }

  // Because a capsule is convex and its disks overlap the stadium rectangle,
  // the union of any non-empty sub-intervals is always one contiguous span.
  double? minStart;
  double? maxEnd;
  for (final iv in <({double start, double end})?>[d0, d1, rectInterval]) {
    if (iv == null) {
      continue;
    }
    minStart = minStart == null ? iv.start : math.min(minStart, iv.start);
    maxEnd = maxEnd == null ? iv.end : math.max(maxEnd, iv.end);
  }
  if (minStart == null || maxEnd == null || (maxEnd - minStart) <= 1e-7) {
    return null;
  }
  return (start: minStart, end: maxEnd);
}

bool strokeIntersectsCapsule(
  Stroke stroke,
  Offset capStart,
  Offset capEnd,
  double radius, {
  bool includeStrokeWidth = false,
  List<StrokeSegment>? segments,
}) {
  final pts = stroke.points;
  if (pts.isEmpty || radius < 0.0) {
    return false;
  }
  if (pts.length == 1) {
    final extra = includeStrokeWidth ? computeStrokeDotRadius(stroke) : 0.0;
    return distanceToSegment(
          Offset(pts.first.x, pts.first.y),
          capStart,
          capEnd,
        ) <=
        radius + extra;
  }

  if (!includeStrokeWidth && stroke.shapeKind == null && !stroke.hasBakedWidths && segments == null) {
    for (var i = 0; i < pts.length - 1; i++) {
      final a = Offset(pts[i].x, pts[i].y);
      final b = Offset(pts[i + 1].x, pts[i + 1].y);
      if (segmentToSegmentDistance(a, b, capStart, capEnd) <= radius) {
        return true;
      }
    }
    return false;
  }

  final segs = segments ?? extractStrokeSegments(stroke);
  for (final seg in segs) {
    final extra = includeStrokeWidth ? seg.width * 0.5 : 0.0;
    if (segmentToSegmentDistance(
          Offset(seg.a.x, seg.a.y),
          Offset(seg.b.x, seg.b.y),
          capStart,
          capEnd,
        ) <=
        radius + extra) {
      return true;
    }
  }
  return false;
}

bool strokeIntersectsCircle(Stroke stroke, Offset target, double radius) {
  return strokeIntersectsCapsule(stroke, target, target, radius);
}

/// Returns a conservative axis-aligned bounding box guaranteed to contain all
/// rendered ink geometry of [stroke] (including max pressure/tilt width,
/// highlighter width, baked widths, and arrow wings).
Rect computeStrokePaddedBounds(Stroke stroke) {
  final pts = stroke.points;
  if (pts.isEmpty) {
    return Rect.zero;
  }
  var minX = pts.first.x;
  var maxX = pts.first.x;
  var minY = pts.first.y;
  var maxY = pts.first.y;
  var maxWidth = 0.0;
  final hasBaked = stroke.hasBakedWidths;
  for (var i = 0; i < pts.length; i++) {
    final p = pts[i];
    if (p.x < minX) minX = p.x;
    if (p.x > maxX) maxX = p.x;
    if (p.y < minY) minY = p.y;
    if (p.y > maxY) maxY = p.y;
    if (hasBaked && p.width != null && p.width! > maxWidth) {
      maxWidth = p.width!;
    }
  }

  final safeBaseWidth =
      stroke.baseWidth.isFinite ? stroke.baseWidth.clamp(0.5, 100.0) : 3.0;
  if (stroke.shapeKind == SnappedShapeKind.arrow && pts.length >= 2) {
    for (final wing in arrowHeadSegments(
      Offset(pts.first.x, pts.first.y),
      Offset(pts.last.x, pts.last.y),
      safeBaseWidth,
    )) {
      if (wing.b.dx < minX) minX = wing.b.dx;
      if (wing.b.dx > maxX) maxX = wing.b.dx;
      if (wing.b.dy < minY) minY = wing.b.dy;
      if (wing.b.dy > maxY) maxY = wing.b.dy;
    }
  }

  final isHighlighter = stroke.toolType == StrokeToolType.highlighter ||
      stroke.brushProfile == BrushProfile.highlighter;
  final double halfPad;
  if (hasBaked) {
    halfPad = math.max(maxWidth, 0.5) * 0.5;
  } else if (stroke.shapeKind != null || isHighlighter) {
    halfPad = safeBaseWidth * 0.5;
  } else if (stroke.strokePattern != StrokePattern.solid) {
    // Matches computeRibbonHalfWidths's hard max half-width clamp (baseWidth * 1.35).
    halfPad = math.max(safeBaseWidth * 1.35, 1.0);
  } else {
    // Matches IncrementalStrokeBuilder's hard maxWidth clamp (baseWidth * 2.4).
    halfPad = math.max(safeBaseWidth * 2.4, 2.0) * 0.5;
  }
  final effectivePad = pts.length == 1 ? math.max(halfPad, 0.5) : halfPad;
  return Rect.fromLTRB(
    minX - effectivePad,
    minY - effectivePad,
    maxX + effectivePad,
    maxY + effectivePad,
  );
}

/// Inclusive AABB overlap test between [paddedBounds] and the swept capsule
/// bounding box around `[capStart, capEnd]` expanded by [radius].
bool boundsTouchCapsule(
  Rect paddedBounds,
  Offset capStart,
  Offset capEnd,
  double radius,
) {
  if (paddedBounds.isEmpty && paddedBounds == Rect.zero) {
    return false;
  }
  final left = math.min(capStart.dx, capEnd.dx) - radius;
  final top = math.min(capStart.dy, capEnd.dy) - radius;
  final right = math.max(capStart.dx, capEnd.dx) + radius;
  final bottom = math.max(capStart.dy, capEnd.dy) + radius;
  return paddedBounds.left <= right &&
      paddedBounds.right >= left &&
      paddedBounds.top <= bottom &&
      paddedBounds.bottom >= top;
}

StrokePoint _lerpPoint(StrokePoint a, StrokePoint b, double t, {double? width}) {
  return StrokePoint(
    x: a.x + (b.x - a.x) * t,
    y: a.y + (b.y - a.y) * t,
    pressure: a.pressure + (b.pressure - a.pressure) * t,
    tilt: a.tilt + (b.tilt - a.tilt) * t,
    timestampMs: (a.timestampMs + (b.timestampMs - a.timestampMs) * t).round(),
    width: width ?? a.width,
  );
}

double _pointsArcLength(List<StrokePoint> pts) {
  var total = 0.0;
  for (var i = 1; i < pts.length; i++) {
    final dx = pts[i].x - pts[i - 1].x;
    final dy = pts[i].y - pts[i - 1].y;
    total += math.sqrt(dx * dx + dy * dy);
  }
  return total;
}

void _appendRunSegment(
  List<StrokePoint> run,
  StrokePoint a,
  StrokePoint b,
  double width,
) {
  if (run.isEmpty) {
    run
      ..add(a.copyWith(width: width))
      ..add(b.copyWith(width: width));
    return;
  }
  run[run.length - 1] = run.last.copyWith(width: width);
  run.add(b.copyWith(width: width));
}

bool _pointsClose(StrokePoint a, StrokePoint b, {double tol = 1e-3}) {
  final dx = a.x - b.x;
  final dy = a.y - b.y;
  return dx * dx + dy * dy <= tol * tol;
}

/// Geometrically trims/splits [stroke] against the swept capsule from
/// [capStart] to [capEnd] with radius [radius], using the effective cut
/// distance `radius + (drawnStrokeWidth / 2)` against the actual
/// filtered/smoothed geometry from [IncrementalStrokeBuilder].
///
/// Returns `null` when the stroke is untouched, an empty list when fully
/// erased, or one or more precision-baked sub-strokes that preserve exact
/// positions and widths with no re-smoothing or new taper.
List<Stroke>? splitStrokeByCapsule(
  Stroke stroke,
  Offset capStart,
  Offset capEnd,
  double radius,
  String Function() nextId, {
  List<StrokeSegment>? segments,
}) {
  final pts = stroke.points;
  if (pts.isEmpty || radius <= 0.0) {
    return null;
  }

  if (pts.length == 1) {
    final dotRadius = computeStrokeDotRadius(stroke);
    final dist = distanceToSegment(
      Offset(pts.first.x, pts.first.y),
      capStart,
      capEnd,
    );
    return dist <= radius + dotRadius ? const <Stroke>[] : null;
  }

  final segs = segments ?? extractStrokeSegments(stroke);
  if (segs.isEmpty) {
    final dotRadius = computeStrokeDotRadius(stroke);
    final dist = distanceToSegment(
      Offset(pts.first.x, pts.first.y),
      capStart,
      capEnd,
    );
    return dist <= radius + dotRadius ? const <Stroke>[] : null;
  }

  final isClosed = stroke.shapeKind == SnappedShapeKind.rectangle ||
      stroke.shapeKind == SnappedShapeKind.triangle ||
      stroke.shapeKind == SnappedShapeKind.ellipse;
  final isArrow = stroke.shapeKind == SnappedShapeKind.arrow;

  var modified = false;
  final rawRuns = <List<StrokePoint>>[];
  var currentRun = <StrokePoint>[];

  void flushCurrent() {
    if (currentRun.isNotEmpty) {
      rawRuns.add(currentRun);
      currentRun = <StrokePoint>[];
    }
  }

  for (var i = 0; i < segs.length; i++) {
    final seg = segs[i];
    final segWidth = math.max(seg.width, 0.5);
    final effectiveRadius = radius + segWidth * 0.5;
    final aOff = Offset(seg.a.x, seg.a.y);
    final bOff = Offset(seg.b.x, seg.b.y);
    final cut = segmentCapsuleIntersection(
      aOff,
      bOff,
      capStart,
      capEnd,
      effectiveRadius,
    );

    // Keep arrow shaft and wing pieces separate so acute wing joins stay crisp.
    final canContinue = !isArrow &&
        currentRun.isNotEmpty &&
        _pointsClose(currentRun.last, seg.a);
    if (!canContinue) {
      flushCurrent();
    }

    if (cut == null) {
      _appendRunSegment(currentRun, seg.a, seg.b, segWidth);
      continue;
    }

    // Check degenerate single-point segment inside capsule.
    if ((bOff - aOff).distance <= 1e-7) {
      modified = true;
      flushCurrent();
      continue;
    }

    modified = true;
    const edgeEps = 1e-6;
    if (cut.start <= edgeEps && cut.end >= 1.0 - edgeEps) {
      flushCurrent();
      continue;
    }

    if (cut.start > edgeEps) {
      final pEnter = _lerpPoint(seg.a, seg.b, cut.start, width: segWidth);
      _appendRunSegment(currentRun, seg.a, pEnter, segWidth);
      flushCurrent();
    } else {
      flushCurrent();
    }

    if (cut.end < 1.0 - edgeEps) {
      final pExit = _lerpPoint(seg.a, seg.b, cut.end, width: segWidth);
      _appendRunSegment(currentRun, pExit, seg.b, segWidth);
    }
  }
  flushCurrent();

  if (!modified) {
    return null;
  }

  if (isClosed &&
      rawRuns.length >= 2 &&
      _pointsClose(rawRuns.last.last, rawRuns.first.first)) {
    final merged = <StrokePoint>[
      ...rawRuns.last.sublist(0, rawRuns.last.length - 1),
      ...rawRuns.first,
    ];
    rawRuns[0] = merged;
    rawRuns.removeLast();
  }

  final keptRuns = <List<StrokePoint>>[
    for (final run in rawRuns)
      if (run.length >= 2 && _pointsArcLength(run) >= 0.75) run,
  ];
  if (keptRuns.isEmpty) {
    return const <Stroke>[];
  }

  return <Stroke>[
    for (var i = 0; i < keptRuns.length; i++)
      stroke.copyWith(
        id: i == 0 && keptRuns.length == 1 ? stroke.id : nextId(),
        points: keptRuns[i],
        smoothing: 0.0,
        velocityTaper: 0.0,
        clearShapeKind: true,
      ),
  ];
}

/// Geometrically trims/splits [stroke] against the circle `(center, radius)`.
///
/// Returns `null` when the stroke is completely untouched, an empty list when
/// fully erased, or one or more precision-baked sub-strokes.
List<Stroke>? splitStrokeByCircle(
  Stroke stroke,
  Offset center,
  double radius,
  String Function() nextId,
) {
  return splitStrokeByCapsule(stroke, center, center, radius, nextId);
}
