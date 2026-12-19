import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart' show immutable;

import '../../../models/stroke.dart';

@immutable
class BrushPresetDefaults {
  const BrushPresetDefaults({
    required this.profile,
    required this.baseWidth,
    required this.opacity,
    required this.smoothing,
    required this.pressureCurve,
    required this.velocityTaper,
    required this.tiltShading,
    required this.strokePattern,
  });

  final BrushProfile profile;
  final double baseWidth;
  final double opacity;
  final double smoothing;
  final double pressureCurve;
  final double velocityTaper;
  final double tiltShading;
  final StrokePattern strokePattern;

  static const BrushPresetDefaults ballpoint = BrushPresetDefaults(
    profile: BrushProfile.ballpoint,
    baseWidth: 3.0,
    opacity: 1.0,
    smoothing: 0.25,
    pressureCurve: 1.4,
    velocityTaper: 0.08,
    tiltShading: 0.0,
    strokePattern: StrokePattern.solid,
  );

  static const BrushPresetDefaults fountain = BrushPresetDefaults(
    profile: BrushProfile.fountain,
    baseWidth: 4.5,
    opacity: 1.0,
    smoothing: 0.45,
    pressureCurve: 0.85,
    velocityTaper: 0.65,
    tiltShading: 0.55,
    strokePattern: StrokePattern.solid,
  );

  static const BrushPresetDefaults highlighter = BrushPresetDefaults(
    profile: BrushProfile.highlighter,
    baseWidth: 14.0,
    opacity: 0.35,
    smoothing: 0.55,
    pressureCurve: 1.0,
    velocityTaper: 0.0,
    tiltShading: 0.0,
    strokePattern: StrokePattern.solid,
  );

  static const BrushPresetDefaults custom = BrushPresetDefaults(
    profile: BrushProfile.custom,
    baseWidth: 4.0,
    opacity: 1.0,
    smoothing: 0.35,
    pressureCurve: 1.0,
    velocityTaper: 0.35,
    tiltShading: 0.25,
    strokePattern: StrokePattern.solid,
  );

  static BrushPresetDefaults forProfile(BrushProfile profile) {
    switch (profile) {
      case BrushProfile.ballpoint:
        return ballpoint;
      case BrushProfile.fountain:
        return fountain;
      case BrushProfile.highlighter:
        return highlighter;
      case BrushProfile.custom:
        return custom;
    }
  }
}

@immutable
class RibbonPolygon {
  const RibbonPolygon({
    required this.leftSide,
    required this.rightSide,
    required this.outlinePoints,
    required this.halfWidths,
  });

  final List<Offset> leftSide;
  final List<Offset> rightSide;
  final List<Offset> outlinePoints;
  final List<double> halfWidths;
}

Path buildSmoothStrokePath(List<StrokePoint> points) {
  final path = Path();
  if (points.isEmpty) {
    return path;
  }
  if (points.length == 1) {
    final p0 = points.first;
    path.addOval(
      Rect.fromCircle(center: Offset(p0.x, p0.y), radius: 0.5),
    );
    return path;
  }
  if (points.length == 2) {
    path.moveTo(points[0].x, points[0].y);
    path.lineTo(points[1].x, points[1].y);
    return path;
  }

  path.moveTo(points[0].x, points[0].y);
  for (var i = 1; i < points.length - 1; i++) {
    final current = points[i];
    final next = points[i + 1];
    final midX = (current.x + next.x) / 2.0;
    final midY = (current.y + next.y) / 2.0;
    path.quadraticBezierTo(current.x, current.y, midX, midY);
  }
  final last = points.last;
  path.lineTo(last.x, last.y);
  return path;
}

List<StrokePoint> smoothStrokePoints(
  List<StrokePoint> rawPoints, {
  double smoothing = 0.0,
}) {
  if (rawPoints.length <= 2) {
    return List<StrokePoint>.from(rawPoints);
  }

  // Deduplicate near-identical samples while anchoring start and end points.
  final deduped = <StrokePoint>[rawPoints.first];
  for (var i = 1; i < rawPoints.length - 1; i++) {
    final prev = deduped.last;
    final curr = rawPoints[i];
    final dx = curr.x - prev.x;
    final dy = curr.y - prev.y;
    if (dx * dx + dy * dy >= 0.0625) {
      deduped.add(curr);
    }
  }
  deduped.add(rawPoints.last);

  final clampedSmoothing = smoothing.clamp(0.0, 1.0);
  if (clampedSmoothing <= 0.001 || deduped.length <= 2) {
    return deduped;
  }

  final alpha = 1.0 - (clampedSmoothing * 0.82);
  final forwardX = List<double>.filled(deduped.length, 0.0);
  final forwardY = List<double>.filled(deduped.length, 0.0);
  final forwardP = List<double>.filled(deduped.length, 0.0);
  final forwardT = List<double>.filled(deduped.length, 0.0);

  final attrAlpha = math.max(alpha, 0.35);
  forwardX[0] = deduped.first.x;
  forwardY[0] = deduped.first.y;
  forwardP[0] = deduped.first.pressure;
  forwardT[0] = deduped.first.tilt;
  for (var i = 1; i < deduped.length; i++) {
    final p = deduped[i];
    forwardX[i] = forwardX[i - 1] + (p.x - forwardX[i - 1]) * alpha;
    forwardY[i] = forwardY[i - 1] + (p.y - forwardY[i - 1]) * alpha;
    forwardP[i] = forwardP[i - 1] + (p.pressure - forwardP[i - 1]) * attrAlpha;
    forwardT[i] = forwardT[i - 1] + (p.tilt - forwardT[i - 1]) * attrAlpha;
  }

  final backwardX = List<double>.filled(deduped.length, 0.0);
  final backwardY = List<double>.filled(deduped.length, 0.0);
  final backwardP = List<double>.filled(deduped.length, 0.0);
  final backwardT = List<double>.filled(deduped.length, 0.0);
  final lastIdx = deduped.length - 1;
  backwardX[lastIdx] = deduped.last.x;
  backwardY[lastIdx] = deduped.last.y;
  backwardP[lastIdx] = deduped.last.pressure;
  backwardT[lastIdx] = deduped.last.tilt;
  for (var i = lastIdx - 1; i >= 0; i--) {
    final p = deduped[i];
    backwardX[i] = backwardX[i + 1] + (p.x - backwardX[i + 1]) * alpha;
    backwardY[i] = backwardY[i + 1] + (p.y - backwardY[i + 1]) * alpha;
    backwardP[i] = backwardP[i + 1] + (p.pressure - backwardP[i + 1]) * attrAlpha;
    backwardT[i] = backwardT[i + 1] + (p.tilt - backwardT[i + 1]) * attrAlpha;
  }

  // Zero-phase average eliminates causal lag and end-point snap hooks.
  final stabilized = <StrokePoint>[deduped.first];
  for (var i = 1; i < lastIdx; i++) {
    final p = deduped[i];
    stabilized.add(
      StrokePoint(
        x: (forwardX[i] + backwardX[i]) * 0.5,
        y: (forwardY[i] + backwardY[i]) * 0.5,
        pressure: ((forwardP[i] + backwardP[i]) * 0.5).clamp(0.05, 1.0),
        tilt: (forwardT[i] + backwardT[i]) * 0.5,
        timestampMs: p.timestampMs,
      ),
    );
  }
  stabilized.add(deduped.last);
  return stabilized;
}

double _centripetalKnotStep(StrokePoint a, StrokePoint b) {
  final dx = b.x - a.x;
  final dy = b.y - a.y;
  final distSq = dx * dx + dy * dy;
  // sqrt(sqrt(distSq)) == dist^0.5 (centripetal alpha = 0.5).
  return math.pow(math.max(distSq, 1e-6), 0.25).toDouble();
}

Offset _lerpOffsetWeighted(
  Offset a,
  Offset b,
  double ta,
  double tb,
  double t,
) {
  final denom = tb - ta;
  if (denom.abs() <= 1e-6) {
    return a;
  }
  final w0 = (tb - t) / denom;
  final w1 = (t - ta) / denom;
  return Offset(a.dx * w0 + b.dx * w1, a.dy * w0 + b.dy * w1);
}

List<StrokePoint> resampleCatmullRom(
  List<StrokePoint> points, {
  double targetSpacing = 4.0,
  int maxSamplesPerSegment = 16,
}) {
  if (points.length <= 2) {
    return List<StrokePoint>.from(points);
  }

  final spacing = math.max(targetSpacing, 1.5);
  final result = <StrokePoint>[points.first];

  for (var i = 0; i < points.length - 1; i++) {
    final p0 = i == 0 ? points[0] : points[i - 1];
    final p1 = points[i];
    final p2 = points[i + 1];
    final p3 = i + 2 < points.length ? points[i + 2] : points[points.length - 1];

    final segLen = math.sqrt(
      (p2.x - p1.x) * (p2.x - p1.x) + (p2.y - p1.y) * (p2.y - p1.y),
    );
    if (segLen < 0.001) {
      continue;
    }

    final steps = (segLen / spacing).ceil().clamp(1, maxSamplesPerSegment);
    final o0 = Offset(p0.x, p0.y);
    final o1 = Offset(p1.x, p1.y);
    final o2 = Offset(p2.x, p2.y);
    final o3 = Offset(p3.x, p3.y);

    // Centripetal Catmull-Rom prevents loops/overshoots on uneven spacing.
    final t0 = 0.0;
    final t1 = t0 + _centripetalKnotStep(p0, p1);
    final t2 = t1 + _centripetalKnotStep(p1, p2);
    final t3 = t2 + _centripetalKnotStep(p2, p3);

    for (var s = 1; s <= steps; s++) {
      final frac = s / steps;
      if (s == steps) {
        result.add(p2);
        continue;
      }

      final t = t1 + (t2 - t1) * frac;
      final a1 = _lerpOffsetWeighted(o0, o1, t0, t1, t);
      final a2 = _lerpOffsetWeighted(o1, o2, t1, t2, t);
      final a3 = _lerpOffsetWeighted(o2, o3, t2, t3, t);
      final b1 = _lerpOffsetWeighted(a1, a2, t0, t2, t);
      final b2 = _lerpOffsetWeighted(a2, a3, t1, t3, t);
      final c = _lerpOffsetWeighted(b1, b2, t1, t2, t);

      final pressure = (p1.pressure + (p2.pressure - p1.pressure) * frac)
          .clamp(0.05, 1.0);
      final tilt = p1.tilt + (p2.tilt - p1.tilt) * frac;
      final timestampMs =
          (p1.timestampMs + (p2.timestampMs - p1.timestampMs) * frac).round();

      result.add(
        StrokePoint(
          x: c.dx.isFinite ? c.dx : p2.x,
          y: c.dy.isFinite ? c.dy : p2.y,
          pressure: pressure.isFinite ? pressure : p2.pressure,
          tilt: tilt.isFinite ? tilt : p2.tilt,
          timestampMs: timestampMs,
        ),
      );
    }
  }
  return result;
}

List<StrokePoint> prepareInkPoints(
  List<StrokePoint> rawPoints, {
  required double smoothing,
  required double baseWidth,
}) {
  if (rawPoints.length <= 2) {
    return List<StrokePoint>.from(rawPoints);
  }
  final smoothed = smoothStrokePoints(rawPoints, smoothing: smoothing);
  final spacing = math.max(2.5, math.min(6.0, baseWidth * 0.75 + 2.0));
  return resampleCatmullRom(smoothed, targetSpacing: spacing);
}

List<double> computeRibbonHalfWidths(
  List<StrokePoint> points, {
  required double baseWidth,
  required BrushProfile brushProfile,
  required double pressureCurve,
  required double velocityTaper,
  required double tiltShading,
}) {
  final n = points.length;
  if (n == 0) {
    return const <double>[];
  }
  final halfBase = math.max(baseWidth * 0.5, 0.25);
  if (brushProfile == BrushProfile.highlighter) {
    return List<double>.filled(n, halfBase);
  }

  final arcLengths = List<double>.filled(n, 0.0);
  final rawSpeeds = List<double>.filled(n, 0.0);
  for (var i = 1; i < n; i++) {
    final dx = points[i].x - points[i - 1].x;
    final dy = points[i].y - points[i - 1].y;
    final dist = math.sqrt(dx * dx + dy * dy);
    arcLengths[i] = arcLengths[i - 1] + dist;
    final rawDt = (points[i].timestampMs - points[i - 1].timestampMs).abs();
    rawSpeeds[i] = rawDt == 0 ? (i > 1 ? rawSpeeds[i - 1] : dist / 8.0) : dist / rawDt;
  }
  final totalLength = arcLengths.last;
  if (n >= 2) {
    rawSpeeds[0] = rawSpeeds[1];
  }

  final safeCurve = pressureCurve.clamp(0.25, 3.0);
  final safeVelocity = velocityTaper.clamp(0.0, 1.0);
  final safeTilt = tiltShading.clamp(0.0, 1.0);
  final taperDist = math.min(totalLength * 0.22, math.max(baseWidth * 4.5, 16.0));
  const nibAngle = math.pi / 4.0;

  final halfWidths = List<double>.filled(n, halfBase);
  for (var i = 0; i < n; i++) {
    final p = points[i];
    final pressure = p.pressure.clamp(0.05, 1.0);
    final curvedPressure = math.pow(pressure, safeCurve).toDouble();

    // 3-point moving average velocity suppresses jittery timestamps.
    final s0 = rawSpeeds[i == 0 ? 0 : i - 1];
    final s1 = rawSpeeds[i];
    final s2 = rawSpeeds[i == n - 1 ? n - 1 : i + 1];
    final avgSpeed = (s0 + s1 + s2) / 3.0;
    final speedNorm = (avgSpeed / 1.8).clamp(0.0, 1.0);

    // Direction for calligraphy tilt projection.
    final prev = points[i == 0 ? 0 : i - 1];
    final next = points[i == n - 1 ? n - 1 : i + 1];
    final tangentAngle = math.atan2(next.y - prev.y, next.x - prev.x);
    final tiltNorm = (p.tilt.abs() / (math.pi * 0.5)).clamp(0.0, 1.0);
    final nibAlignment = math.sin((tangentAngle - nibAngle)).abs();

    double widthScale;
    switch (brushProfile) {
      case BrushProfile.ballpoint:
        final pressureScale = 0.82 + 0.36 * curvedPressure;
        final speedScale = 1.0 - safeVelocity * 0.2 * speedNorm;
        widthScale = pressureScale * speedScale;
      case BrushProfile.fountain:
        final pressureScale = 0.32 + 1.42 * curvedPressure;
        final speedScale = math.max(0.38, 1.0 - safeVelocity * 0.58 * speedNorm);
        final tiltScale = 1.0 + safeTilt * tiltNorm * (0.25 + 0.65 * nibAlignment);
        var taperScale = 1.0;
        if (taperDist > 1.0 && totalLength > 2.0) {
          final fromStart = arcLengths[i] / taperDist;
          final fromEnd = (totalLength - arcLengths[i]) / taperDist;
          final edgeT = math.min(fromStart, fromEnd).clamp(0.0, 1.0);
          // Smoothstep taper gives crisp fountain start/end tips without vanishing.
          final smoothT = edgeT * edgeT * (3.0 - 2.0 * edgeT);
          taperScale = 0.24 + 0.76 * smoothT;
        }
        widthScale = pressureScale * speedScale * tiltScale * taperScale;
      case BrushProfile.custom:
        final pressureScale = 0.35 + 1.3 * curvedPressure;
        final speedScale = math.max(0.35, 1.0 - safeVelocity * 0.55 * speedNorm);
        final tiltScale = 1.0 + safeTilt * tiltNorm * (0.2 + 0.6 * nibAlignment);
        var taperScale = 1.0;
        if (safeVelocity > 0.01 && taperDist > 1.0 && totalLength > 2.0) {
          final fromStart = arcLengths[i] / taperDist;
          final fromEnd = (totalLength - arcLengths[i]) / taperDist;
          final edgeT = math.min(fromStart, fromEnd).clamp(0.0, 1.0);
          final smoothT = edgeT * edgeT * (3.0 - 2.0 * edgeT);
          taperScale = (1.0 - 0.72 * safeVelocity) + 0.72 * safeVelocity * smoothT;
        }
        widthScale = pressureScale * speedScale * tiltScale * taperScale;
      case BrushProfile.highlighter:
        widthScale = 1.0;
    }

    final hw = (halfBase * widthScale)
        .clamp(0.25, math.max(baseWidth * 1.35, 1.0))
        .toDouble();
    halfWidths[i] = hw.isFinite ? hw : halfBase;
  }

  return halfWidths;
}

Offset _normalize(Offset v) {
  final len = v.distance;
  if (len <= 1e-6) {
    return Offset.zero;
  }
  return Offset(v.dx / len, v.dy / len);
}

Offset _perpLeft(Offset unitDir) => Offset(-unitDir.dy, unitDir.dx);

void _appendArcPoints(
  List<Offset> target,
  Offset center,
  double radius,
  double startAngle,
  double sweepAngle,
  int segments,
) {
  for (var i = 1; i < segments; i++) {
    final angle = startAngle + sweepAngle * (i / segments);
    target.add(
      Offset(
        center.dx + math.cos(angle) * radius,
        center.dy + math.sin(angle) * radius,
      ),
    );
  }
}

RibbonPolygon? buildRibbonPolygon(
  List<StrokePoint> rawPoints, {
  required double baseWidth,
  required BrushProfile brushProfile,
  double smoothing = 0.0,
  double pressureCurve = 1.0,
  double velocityTaper = 0.0,
  double tiltShading = 0.0,
}) {
  if (rawPoints.length < 2) {
    return null;
  }

  final points = prepareInkPoints(
    rawPoints,
    smoothing: smoothing,
    baseWidth: baseWidth,
  );
  // Drop consecutive identical points so segment normals stay well-defined.
  final clean = <StrokePoint>[points.first];
  for (var i = 1; i < points.length; i++) {
    final prev = clean.last;
    final curr = points[i];
    final dx = curr.x - prev.x;
    final dy = curr.y - prev.y;
    if (dx * dx + dy * dy > 1e-4) {
      clean.add(curr);
    }
  }
  if (clean.length < 2) {
    return null;
  }

  final halfWidths = computeRibbonHalfWidths(
    clean,
    baseWidth: baseWidth,
    brushProfile: brushProfile,
    pressureCurve: pressureCurve,
    velocityTaper: velocityTaper,
    tiltShading: tiltShading,
  );

  final n = clean.length;
  final segDirs = List<Offset>.filled(n - 1, Offset.zero);
  for (var i = 0; i < n - 1; i++) {
    segDirs[i] = _normalize(
      Offset(clean[i + 1].x - clean[i].x, clean[i + 1].y - clean[i].y),
    );
  }

  final leftSide = <Offset>[];
  final rightSide = <Offset>[];
  const miterLimit = 1.75;

  for (var i = 0; i < n; i++) {
    final center = Offset(clean[i].x, clean[i].y);
    final hw = halfWidths[i];

    final Offset nPrev;
    final Offset nNext;
    final Offset dPrev;
    final Offset dNext;
    if (i == 0) {
      dPrev = segDirs.first;
      dNext = segDirs.first;
      nPrev = _perpLeft(dPrev);
      nNext = nPrev;
    } else if (i == n - 1) {
      dPrev = segDirs.last;
      dNext = segDirs.last;
      nPrev = _perpLeft(dPrev);
      nNext = nPrev;
    } else {
      dPrev = segDirs[i - 1];
      dNext = segDirs[i];
      nPrev = _perpLeft(dPrev);
      nNext = _perpLeft(dNext);
    }

    final dotDirs = dPrev.dx * dNext.dx + dPrev.dy * dNext.dy;
    final cross = dPrev.dx * dNext.dy - dPrev.dy * dNext.dx;

    if (i == 0 || i == n - 1 || dotDirs > 0.995) {
      leftSide.add(center + nNext * hw);
      rightSide.add(center - nNext * hw);
      continue;
    }

    final avg = nPrev + nNext;
    final avgLen = avg.distance;
    if (dotDirs < -0.5 || avgLen < 1e-4) {
      // Hairpin turn: emit round bevel on outer side and anchor inner side to center to prevent kinks.
      final a1 = math.atan2(nPrev.dy, nPrev.dx);
      final a2 = math.atan2(nNext.dy, nNext.dx);
      if (cross >= 0) {
        // Right/CW turn in screen coords: right side is outer, left side is inner.
        leftSide.add(center);
        final startA = a1 + math.pi;
        final endA = a2 + math.pi;
        var sweep = endA - startA;
        while (sweep > math.pi) {
          sweep -= 2 * math.pi;
        }
        while (sweep < -math.pi) {
          sweep += 2 * math.pi;
        }
        // At exact 180-degree reversals ensure sweep wraps forward past +dPrev.
        if ((dotDirs + 1.0).abs() < 1e-3 && sweep < 0) {
          sweep += 2 * math.pi;
        }
        rightSide.add(center - nPrev * hw);
        _appendArcPoints(rightSide, center, hw, startA, sweep, 4);
        rightSide.add(center - nNext * hw);
      } else {
        // Left/CCW turn in screen coords: left side is outer, right side is inner.
        rightSide.add(center);
        var sweep = a2 - a1;
        while (sweep > math.pi) {
          sweep -= 2 * math.pi;
        }
        while (sweep < -math.pi) {
          sweep += 2 * math.pi;
        }
        if ((dotDirs + 1.0).abs() < 1e-3 && sweep > 0) {
          sweep -= 2 * math.pi;
        }
        leftSide.add(center + nPrev * hw);
        _appendArcPoints(leftSide, center, hw, a1, sweep, 4);
        leftSide.add(center + nNext * hw);
      }
      continue;
    }

    final miterUnit = Offset(avg.dx / avgLen, avg.dy / avgLen);
    final denom = miterUnit.dx * nNext.dx + miterUnit.dy * nNext.dy;
    final miterScale = denom > 0.2 ? (1.0 / denom) : miterLimit;

    if (miterScale <= miterLimit) {
      var leftPt = center + miterUnit * (hw * miterScale);
      var rightPt = center - miterUnit * (hw * miterScale);
      // Only clamp the inner side on fold-back so outer curves stay smooth and un-pinched.
      if (cross > 0 && leftSide.isNotEmpty) {
        final prevL = leftSide.last;
        final projL =
            (leftPt.dx - prevL.dx) * dPrev.dx + (leftPt.dy - prevL.dy) * dPrev.dy;
        if (projL < 0) {
          leftPt = prevL;
        }
      } else if (cross < 0 && rightSide.isNotEmpty) {
        final prevR = rightSide.last;
        final projR =
            (rightPt.dx - prevR.dx) * dPrev.dx + (rightPt.dy - prevR.dy) * dPrev.dy;
        if (projR < 0) {
          rightPt = prevR;
        }
      }
      leftSide.add(leftPt);
      rightSide.add(rightPt);
    } else {
      // Miter exceeded limit: bevel/round outer corner cleanly.
      if (cross >= 0) {
        leftSide.add(center + nNext * hw * 0.35);
        final a1 = math.atan2(-nPrev.dy, -nPrev.dx);
        final a2 = math.atan2(-nNext.dy, -nNext.dx);
        var sweep = a2 - a1;
        while (sweep > math.pi) {
          sweep -= 2 * math.pi;
        }
        while (sweep < -math.pi) {
          sweep += 2 * math.pi;
        }
        rightSide.add(center - nPrev * hw);
        _appendArcPoints(rightSide, center, hw, a1, sweep, 3);
        rightSide.add(center - nNext * hw);
      } else {
        rightSide.add(center - nNext * hw * 0.35);
        final a1 = math.atan2(nPrev.dy, nPrev.dx);
        final a2 = math.atan2(nNext.dy, nNext.dx);
        var sweep = a2 - a1;
        while (sweep > math.pi) {
          sweep -= 2 * math.pi;
        }
        while (sweep < -math.pi) {
          sweep += 2 * math.pi;
        }
        leftSide.add(center + nPrev * hw);
        _appendArcPoints(leftSide, center, hw, a1, sweep, 3);
        leftSide.add(center + nNext * hw);
      }
    }
  }

  final startCenter = Offset(clean.first.x, clean.first.y);
  final startNormal = _perpLeft(segDirs.first);
  final startHw = halfWidths.first;
  final endCenter = Offset(clean.last.x, clean.last.y);
  final endNormal = _perpLeft(segDirs.last);
  final endHw = halfWidths.last;

  final outline = <Offset>[];
  if (brushProfile == BrushProfile.highlighter) {
    // Crisp flat chisel caps replacing both unshifted end corners cleanly.
    final startChisel = segDirs.first * (startHw * 0.35);
    final endChisel = segDirs.last * (endHw * 0.35);
    final trimmedLeft = List<Offset>.from(leftSide)
      ..[0] = startCenter + startNormal * startHw + startChisel
      ..[leftSide.length - 1] = endCenter + endNormal * endHw + endChisel;
    final trimmedRight = List<Offset>.from(rightSide)
      ..[0] = startCenter - startNormal * startHw - startChisel
      ..[rightSide.length - 1] = endCenter - endNormal * endHw - endChisel;
    outline.addAll(trimmedLeft);
    for (var i = trimmedRight.length - 1; i >= 0; i--) {
      outline.add(trimmedRight[i]);
    }
  } else {
    outline.addAll(leftSide);
    final endStartAngle = math.atan2(endNormal.dy, endNormal.dx);
    final capSegments = brushProfile == BrushProfile.fountain ? 4 : 6;
    _appendArcPoints(outline, endCenter, endHw, endStartAngle, -math.pi, capSegments);

    for (var i = rightSide.length - 1; i >= 0; i--) {
      outline.add(rightSide[i]);
    }

    final startAngle = math.atan2(-startNormal.dy, -startNormal.dx);
    _appendArcPoints(outline, startCenter, startHw, startAngle, -math.pi, capSegments);
  }

  return RibbonPolygon(
    leftSide: leftSide,
    rightSide: rightSide,
    outlinePoints: outline,
    halfWidths: halfWidths,
  );
}

Path buildRibbonPath(RibbonPolygon ribbon) {
  final path = Path();
  if (ribbon.outlinePoints.isEmpty) {
    return path;
  }
  path.moveTo(ribbon.outlinePoints.first.dx, ribbon.outlinePoints.first.dy);
  for (var i = 1; i < ribbon.outlinePoints.length; i++) {
    path.lineTo(ribbon.outlinePoints[i].dx, ribbon.outlinePoints[i].dy);
  }
  path.close();
  return path;
}

List<({Offset a, Offset b})> arrowHeadSegments(
  Offset start,
  Offset tip,
  double baseWidth,
) {
  final dir = _normalize(tip - start);
  if (dir == Offset.zero) {
    return const <({Offset a, Offset b})>[];
  }
  final headLength = math.max(baseWidth * 3.8, 14.0);
  final perp = _perpLeft(dir);
  final wingBase = tip - dir * headLength;
  final wingSpread = headLength * 0.48;
  return <({Offset a, Offset b})>[
    (a: tip, b: wingBase + perp * wingSpread),
    (a: tip, b: wingBase - perp * wingSpread),
  ];
}

void drawStroke(
  Canvas canvas,
  Stroke stroke, {
  double layerOpacity = 1.0,
  Rect? bounds,
  bool isDarkPaper = false,
}) {
  drawStrokePoints(
    canvas,
    stroke.points,
    toolType: stroke.toolType,
    colorValue: stroke.colorValue,
    baseWidth: stroke.baseWidth,
    opacity: stroke.opacity,
    brushProfile: stroke.brushProfile,
    smoothing: stroke.smoothing,
    pressureCurve: stroke.pressureCurve,
    velocityTaper: stroke.velocityTaper,
    tiltShading: stroke.tiltShading,
    strokePattern: stroke.strokePattern,
    shapeKind: stroke.shapeKind,
    layerOpacity: layerOpacity,
    bounds: bounds,
    isDarkPaper: isDarkPaper,
  );
}

void drawStrokePoints(
  Canvas canvas,
  List<StrokePoint> points, {
  required StrokeToolType toolType,
  required int colorValue,
  required double baseWidth,
  required double opacity,
  BrushProfile? brushProfile,
  double smoothing = 0.0,
  double pressureCurve = 1.0,
  double velocityTaper = 0.0,
  double tiltShading = 0.0,
  StrokePattern strokePattern = StrokePattern.solid,
  SnappedShapeKind? shapeKind,
  double layerOpacity = 1.0,
  Rect? bounds,
  bool isDarkPaper = false,
}) {
  if (points.isEmpty) {
    return;
  }

  final effectiveProfile = brushProfile ??
      (toolType == StrokeToolType.highlighter
          ? BrushProfile.highlighter
          : BrushProfile.ballpoint);

  final needsSaveLayer = layerOpacity < 1.0 && bounds != null;
  if (needsSaveLayer) {
    canvas.saveLayer(
      bounds,
      Paint()..color = const Color(0xFFFFFFFF).withValues(alpha: layerOpacity),
    );
  }

  final isHighlighter = toolType == StrokeToolType.highlighter ||
      effectiveProfile == BrushProfile.highlighter;
  final blendMode = isHighlighter
      ? (isDarkPaper ? BlendMode.screen : BlendMode.multiply)
      : BlendMode.srcOver;
  final color = Color(colorValue).withValues(alpha: opacity);

  if (shapeKind != null && points.length >= 2) {
    _drawSnappedShape(
      canvas,
      points,
      shapeKind: shapeKind,
      color: color,
      baseWidth: baseWidth,
      isHighlighter: isHighlighter,
      strokePattern: strokePattern,
      blendMode: blendMode,
    );
  } else if (points.length == 1) {
    final p0 = points.first;
    final dotPaint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..blendMode = blendMode
      ..isAntiAlias = true;
    canvas.drawCircle(Offset(p0.x, p0.y), baseWidth * 0.5, dotPaint);
  } else if (strokePattern == StrokePattern.dashed) {
    _drawPatternedPolyline(
      canvas,
      points,
      color: color,
      baseWidth: baseWidth,
      brushProfile: effectiveProfile,
      smoothing: smoothing,
      pressureCurve: pressureCurve,
      velocityTaper: velocityTaper,
      tiltShading: tiltShading,
      blendMode: blendMode,
      isDotted: false,
    );
  } else if (strokePattern == StrokePattern.dotted) {
    _drawPatternedPolyline(
      canvas,
      points,
      color: color,
      baseWidth: baseWidth,
      brushProfile: effectiveProfile,
      smoothing: smoothing,
      pressureCurve: pressureCurve,
      velocityTaper: velocityTaper,
      tiltShading: tiltShading,
      blendMode: blendMode,
      isDotted: true,
    );
  } else {
    final ribbon = buildRibbonPolygon(
      points,
      baseWidth: baseWidth,
      brushProfile: effectiveProfile,
      smoothing: smoothing,
      pressureCurve: pressureCurve,
      velocityTaper: velocityTaper,
      tiltShading: tiltShading,
    );
    if (ribbon != null) {
      final path = buildRibbonPath(ribbon);
      final fillPaint = Paint()
        ..color = color
        ..style = PaintingStyle.fill
        ..blendMode = blendMode
        ..isAntiAlias = true;
      canvas.drawPath(path, fillPaint);
    } else {
      final p0 = points.first;
      final dotPaint = Paint()
        ..color = color
        ..style = PaintingStyle.fill
        ..blendMode = blendMode
        ..isAntiAlias = true;
      canvas.drawCircle(Offset(p0.x, p0.y), baseWidth * 0.5, dotPaint);
    }
  }

  if (needsSaveLayer) {
    canvas.restore();
  }
}

void _drawPatternedPolyline(
  Canvas canvas,
  List<StrokePoint> rawPoints, {
  required Color color,
  required double baseWidth,
  required BrushProfile brushProfile,
  required double smoothing,
  required double pressureCurve,
  required double velocityTaper,
  required double tiltShading,
  required BlendMode blendMode,
  required bool isDotted,
  bool smooth = true,
}) {
  final points = smooth
      ? prepareInkPoints(
          rawPoints,
          smoothing: smoothing,
          baseWidth: baseWidth,
        )
      : List<StrokePoint>.from(rawPoints);
  if (points.length < 2) {
    return;
  }
  final halfWidths = computeRibbonHalfWidths(
    points,
    baseWidth: baseWidth,
    brushProfile: brushProfile,
    pressureCurve: pressureCurve,
    velocityTaper: velocityTaper,
    tiltShading: tiltShading,
  );

  final paint = Paint()
    ..color = color
    ..style = isDotted ? PaintingStyle.fill : PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..blendMode = blendMode
    ..isAntiAlias = true;

  if (isDotted) {
    final step = math.max(baseWidth * 2.2, 7.0);
    var accum = 0.0;
    canvas.drawCircle(Offset(points.first.x, points.first.y), halfWidths.first, paint);
    for (var i = 1; i < points.length; i++) {
      final a = Offset(points[i - 1].x, points[i - 1].y);
      final b = Offset(points[i].x, points[i].y);
      final segLen = (b - a).distance;
      if (segLen <= 1e-4) {
        continue;
      }
      var cursor = step - accum;
      while (cursor <= segLen) {
        final t = cursor / segLen;
        final pos = Offset.lerp(a, b, t)!;
        final r = halfWidths[i - 1] + (halfWidths[i] - halfWidths[i - 1]) * t;
        canvas.drawCircle(pos, r, paint);
        cursor += step;
      }
      accum = (accum + segLen) % step;
    }
    return;
  }

  final dashLen = math.max(baseWidth * 3.0, 9.0);
  final gapLen = math.max(baseWidth * 2.0, 6.0);
  var remaining = dashLen;
  var drawing = true;

  for (var i = 1; i < points.length; i++) {
    final a = Offset(points[i - 1].x, points[i - 1].y);
    final b = Offset(points[i].x, points[i].y);
    final segLen = (b - a).distance;
    if (segLen <= 1e-4) {
      continue;
    }
    final width = halfWidths[i - 1] + halfWidths[i];
    var consumed = 0.0;
    while (consumed < segLen - 1e-4) {
      final take = math.min(remaining, segLen - consumed);
      final t0 = consumed / segLen;
      final t1 = (consumed + take) / segLen;
      if (drawing) {
        paint.strokeWidth = math.max(width, 0.5);
        canvas.drawLine(
          Offset.lerp(a, b, t0)!,
          Offset.lerp(a, b, t1)!,
          paint,
        );
      }
      consumed += take;
      remaining -= take;
      if (remaining <= 1e-4) {
        drawing = !drawing;
        remaining = drawing ? dashLen : gapLen;
      }
    }
  }
}

void _drawSnappedShape(
  Canvas canvas,
  List<StrokePoint> points, {
  required SnappedShapeKind shapeKind,
  required Color color,
  required double baseWidth,
  required bool isHighlighter,
  required StrokePattern strokePattern,
  required BlendMode blendMode,
}) {
  if (strokePattern != StrokePattern.solid) {
    _drawPatternedPolyline(
      canvas,
      points,
      color: color,
      baseWidth: baseWidth,
      brushProfile:
          isHighlighter ? BrushProfile.highlighter : BrushProfile.ballpoint,
      smoothing: 0.0,
      pressureCurve: 1.0,
      velocityTaper: 0.0,
      tiltShading: 0.0,
      blendMode: blendMode,
      isDotted: strokePattern == StrokePattern.dotted,
      smooth: false,
    );
    if (shapeKind == SnappedShapeKind.arrow && points.length >= 2) {
      final headPaint = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = baseWidth
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..blendMode = blendMode
        ..isAntiAlias = true;
      for (final wing in arrowHeadSegments(
        Offset(points.first.x, points.first.y),
        Offset(points.last.x, points.last.y),
        baseWidth,
      )) {
        canvas.drawLine(wing.a, wing.b, headPaint);
      }
    }
    return;
  }

  final paint = Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = baseWidth
    ..strokeCap = isHighlighter ? StrokeCap.square : StrokeCap.round
    ..strokeJoin = isHighlighter ? StrokeJoin.miter : StrokeJoin.round
    ..blendMode = blendMode
    ..isAntiAlias = true;

  switch (shapeKind) {
    case SnappedShapeKind.line:
      canvas.drawLine(
        Offset(points.first.x, points.first.y),
        Offset(points.last.x, points.last.y),
        paint,
      );
    case SnappedShapeKind.arrow:
      final start = Offset(points.first.x, points.first.y);
      final tip = Offset(points.last.x, points.last.y);
      canvas.drawLine(start, tip, paint);
      for (final wing in arrowHeadSegments(start, tip, baseWidth)) {
        canvas.drawLine(wing.a, wing.b, paint);
      }
    case SnappedShapeKind.rectangle:
    case SnappedShapeKind.triangle:
      final path = Path()..moveTo(points.first.x, points.first.y);
      for (var i = 1; i < points.length; i++) {
        path.lineTo(points[i].x, points[i].y);
      }
      path.close();
      canvas.drawPath(path, paint);
    case SnappedShapeKind.ellipse:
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
      canvas.drawOval(Rect.fromLTRB(minX, minY, maxX, maxY), paint);
  }
}
