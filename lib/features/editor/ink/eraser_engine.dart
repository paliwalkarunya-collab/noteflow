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

bool strokeIntersectsCircle(Stroke stroke, Offset target, double radius) {
  final pts = stroke.points;
  if (pts.isEmpty) {
    return false;
  }
  if (pts.length == 1) {
    return (target - Offset(pts.first.x, pts.first.y)).distance <= radius;
  }
  for (var i = 0; i < pts.length - 1; i++) {
    final a = Offset(pts[i].x, pts[i].y);
    final b = Offset(pts[i + 1].x, pts[i + 1].y);
    if (distanceToSegment(target, a, b) <= radius) {
      return true;
    }
  }
  if (stroke.shapeKind == SnappedShapeKind.arrow) {
    final wings = arrowHeadSegments(
      Offset(pts.first.x, pts.first.y),
      Offset(pts.last.x, pts.last.y),
      stroke.baseWidth,
    );
    for (final wing in wings) {
      if (distanceToSegment(target, wing.a, wing.b) <= radius) {
        return true;
      }
    }
  }
  return false;
}

StrokePoint _lerpPoint(StrokePoint a, StrokePoint b, double t) {
  return StrokePoint(
    x: a.x + (b.x - a.x) * t,
    y: a.y + (b.y - a.y) * t,
    pressure: a.pressure + (b.pressure - a.pressure) * t,
    tilt: a.tilt + (b.tilt - a.tilt) * t,
    timestampMs: (a.timestampMs + (b.timestampMs - a.timestampMs) * t).round(),
  );
}

List<double> _segmentCircleRoots(
  Offset a,
  Offset b,
  Offset center,
  double radius,
) {
  final d = b - a;
  final f = a - center;
  final qa = d.dx * d.dx + d.dy * d.dy;
  if (qa <= 1e-9) {
    return const <double>[];
  }
  final qb = 2.0 * (f.dx * d.dx + f.dy * d.dy);
  final qc = (f.dx * f.dx + f.dy * f.dy) - (radius * radius);
  final disc = qb * qb - 4.0 * qa * qc;
  if (disc <= 0.0) {
    return const <double>[];
  }
  final sqrtDisc = math.sqrt(disc);
  final t1 = (-qb - sqrtDisc) / (2.0 * qa);
  final t2 = (-qb + sqrtDisc) / (2.0 * qa);
  final roots = <double>[];
  if (t1 > 0.0 && t1 < 1.0) {
    roots.add(t1);
  }
  if (t2 > 0.0 && t2 < 1.0 && (roots.isEmpty || (t2 - roots.first).abs() > 1e-6)) {
    roots.add(t2);
  }
  return roots;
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

/// Geometrically trims/splits [stroke] against the circle `(center, radius)`.
///
/// Returns `null` when the stroke is completely untouched, an empty list when
/// fully erased, or one or more trimmed sub-strokes.
List<Stroke>? splitStrokeByCircle(
  Stroke stroke,
  Offset center,
  double radius,
  String Function() nextId,
) {
  final pts = stroke.points;
  if (pts.isEmpty || radius <= 0.0) {
    return null;
  }

  if (pts.length == 1) {
    final dist = (Offset(pts.first.x, pts.first.y) - center).distance;
    return dist <= radius ? const <Stroke>[] : null;
  }

  if (stroke.shapeKind == SnappedShapeKind.arrow) {
    final tipPoint = pts.last;
    final wingSegments = arrowHeadSegments(
      Offset(pts.first.x, pts.first.y),
      Offset(tipPoint.x, tipPoint.y),
      stroke.baseWidth,
    );
    final step = math.max(radius * 0.45, 4.0);
    final shaftResult = _splitPolylineByCircle(
      _subdivideForPrecision(pts, step),
      center,
      radius,
    );
    var anyModified = shaftResult != null;
    final wingResults = <List<List<StrokePoint>>?>[];
    for (final wing in wingSegments) {
      final wingPts = <StrokePoint>[
        StrokePoint(
          x: wing.a.dx,
          y: wing.a.dy,
          pressure: tipPoint.pressure,
          tilt: tipPoint.tilt,
          timestampMs: tipPoint.timestampMs,
        ),
        StrokePoint(
          x: wing.b.dx,
          y: wing.b.dy,
          pressure: tipPoint.pressure,
          tilt: tipPoint.tilt,
          timestampMs: tipPoint.timestampMs + 1,
        ),
      ];
      final wingSplit = _splitPolylineByCircle(
        _subdivideForPrecision(wingPts, step),
        center,
        radius,
      );
      if (wingSplit != null) {
        anyModified = true;
      }
      wingResults.add(wingSplit);
    }

    if (!anyModified) {
      return null;
    }

    final bakedRuns = <List<StrokePoint>>[];
    if (shaftResult != null) {
      bakedRuns.addAll(shaftResult);
    } else {
      bakedRuns.add(pts);
    }
    for (var i = 0; i < wingSegments.length; i++) {
      final wingSplit = wingResults[i];
      if (wingSplit != null) {
        bakedRuns.addAll(wingSplit);
      } else {
        final wing = wingSegments[i];
        bakedRuns.add(<StrokePoint>[
          StrokePoint(
            x: wing.a.dx,
            y: wing.a.dy,
            pressure: tipPoint.pressure,
            tilt: tipPoint.tilt,
            timestampMs: tipPoint.timestampMs,
          ),
          StrokePoint(
            x: wing.b.dx,
            y: wing.b.dy,
            pressure: tipPoint.pressure,
            tilt: tipPoint.tilt,
            timestampMs: tipPoint.timestampMs + 1,
          ),
        ]);
      }
    }

    if (bakedRuns.isEmpty) {
      return const <Stroke>[];
    }
    return <Stroke>[
      for (final run in bakedRuns)
        stroke.copyWith(
          id: nextId(),
          points: run,
          clearShapeKind: true,
        ),
    ];
  }

  // Dense sampling ensures clean trimming on snapped rectangles/triangles/ellipses/lines.
  final workingPoints = stroke.shapeKind != null
      ? _subdivideForPrecision(pts, math.max(radius * 0.45, 4.0))
      : pts;

  final runs = _splitPolylineByCircle(workingPoints, center, radius);
  if (runs == null) {
    return null;
  }
  if (runs.isEmpty) {
    return const <Stroke>[];
  }

  return <Stroke>[
    for (var i = 0; i < runs.length; i++)
      stroke.copyWith(
        id: i == 0 && runs.length == 1 ? stroke.id : nextId(),
        points: runs[i],
        clearShapeKind: true,
      ),
  ];
}

List<List<StrokePoint>>? _splitPolylineByCircle(
  List<StrokePoint> workingPoints,
  Offset center,
  double radius,
) {
  final rSq = radius * radius;
  bool isInside(StrokePoint p) {
    final dx = p.x - center.dx;
    final dy = p.y - center.dy;
    return (dx * dx + dy * dy) <= rSq;
  }

  var modified = false;
  final runs = <List<StrokePoint>>[];
  var currentRun = <StrokePoint>[];

  void flushRun() {
    if (currentRun.length >= 2 && _pointsArcLength(currentRun) >= 0.75) {
      runs.add(currentRun);
    }
    currentRun = <StrokePoint>[];
  }

  for (var i = 0; i < workingPoints.length - 1; i++) {
    final a = workingPoints[i];
    final b = workingPoints[i + 1];
    final aIn = isInside(a);
    final bIn = isInside(b);
    final aOff = Offset(a.x, a.y);
    final bOff = Offset(b.x, b.y);
    final roots = _segmentCircleRoots(aOff, bOff, center, radius);

    if (aIn && bIn) {
      modified = true;
      flushRun();
      continue;
    }

    if (!aIn && !bIn) {
      if (roots.length == 2) {
        modified = true;
        final pEnter = _lerpPoint(a, b, roots[0]);
        final pExit = _lerpPoint(a, b, roots[1]);
        if (currentRun.isEmpty) {
          currentRun.add(a);
        }
        currentRun.add(pEnter);
        flushRun();
        currentRun.add(pExit);
        currentRun.add(b);
      } else {
        if (currentRun.isEmpty) {
          currentRun.add(a);
        }
        currentRun.add(b);
      }
      continue;
    }

    if (!aIn && bIn) {
      final bDistSq = (b.x - center.dx) * (b.x - center.dx) +
          (b.y - center.dy) * (b.y - center.dy);
      if (roots.isEmpty && (bDistSq - rSq).abs() <= 1e-3) {
        // Endpoint b only grazes the circle boundary; preserve the segment.
        if (currentRun.isEmpty) {
          currentRun.add(a);
        }
        currentRun.add(b);
        continue;
      }
      modified = true;
      if (currentRun.isEmpty) {
        currentRun.add(a);
      }
      if (roots.isNotEmpty) {
        currentRun.add(_lerpPoint(a, b, roots.first));
      }
      flushRun();
      continue;
    }

    // aIn && !bIn
    final aDistSq = (a.x - center.dx) * (a.x - center.dx) +
        (a.y - center.dy) * (a.y - center.dy);
    if (roots.isEmpty && (aDistSq - rSq).abs() <= 1e-3) {
      // Endpoint a only grazes the circle boundary heading outward; preserve segment.
      if (currentRun.isEmpty) {
        currentRun.add(a);
      }
      currentRun.add(b);
      continue;
    }
    modified = true;
    if (roots.isNotEmpty) {
      currentRun.add(_lerpPoint(a, b, roots.last));
    }
    currentRun.add(b);
  }
  flushRun();

  if (!modified) {
    return null;
  }
  return runs;
}

List<StrokePoint> _subdivideForPrecision(
  List<StrokePoint> pts,
  double maxSegmentLen,
) {
  final out = <StrokePoint>[pts.first];
  for (var i = 0; i < pts.length - 1; i++) {
    final a = pts[i];
    final b = pts[i + 1];
    final dist = (Offset(b.x, b.y) - Offset(a.x, a.y)).distance;
    if (dist <= maxSegmentLen) {
      out.add(b);
      continue;
    }
    final steps = (dist / maxSegmentLen).ceil().clamp(2, 64);
    for (var s = 1; s <= steps; s++) {
      out.add(_lerpPoint(a, b, s / steps));
    }
  }
  return out;
}
