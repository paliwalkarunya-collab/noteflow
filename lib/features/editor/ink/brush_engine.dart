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

@immutable
class StrokeWidthRun {
  const StrokeWidthRun({
    required this.width,
    required this.path,
  });

  final double width;
  final Path path;
}

@immutable
class StrokeSegment {
  const StrokeSegment({
    required this.a,
    required this.b,
    required this.width,
  });

  final StrokePoint a;
  final StrokePoint b;
  final double width;
}

@immutable
class BakedWidthRun {
  const BakedWidthRun({
    required this.width,
    required this.points,
  });

  final double width;
  final List<StrokePoint> points;
}

/// Incremental O(1) handwriting curve & width builder shared identically by
/// live active-stroke rendering and committed stroke baking.
///
/// Pipeline per accepted sample:
/// 1. Finite validation + instant first-point capture.
/// 2. Sub-pixel jitter filter (< 0.4 logical px).
/// 3. Clamped timestamp delta (`dt` in [2, 64] ms; 8.33 ms on `dt == 0`).
/// 4. Adaptive One-Euro velocity-aware stabilization (steadier slow, glued fast).
/// 5. Low-pass filtered pressure/tilt/width with clamped step transitions.
/// 6. Incremental midpoint `quadraticBezierTo` path appended to width-batched runs.
class IncrementalStrokeBuilder {
  IncrementalStrokeBuilder({
    required double baseWidth,
    required this.brushProfile,
    required bool isHighlighter,
    double smoothing = 0.0,
    double pressureCurve = 1.0,
    double velocityTaper = 0.0,
    double tiltShading = 0.0,
    this.strokePattern = StrokePattern.solid,
    this.recordGeometry = false,
  })  : baseWidth = baseWidth.isFinite ? baseWidth.clamp(0.5, 100.0) : 3.0,
        isHighlighter = isHighlighter || brushProfile == BrushProfile.highlighter,
        smoothing = smoothing.isFinite ? smoothing.clamp(0.0, 1.0) : 0.0,
        pressureCurve =
            pressureCurve.isFinite ? pressureCurve.clamp(0.25, 3.0) : 1.0,
        velocityTaper =
            velocityTaper.isFinite ? velocityTaper.clamp(0.0, 1.0) : 0.0,
        tiltShading = tiltShading.isFinite ? tiltShading.clamp(0.0, 1.0) : 0.0;

  factory IncrementalStrokeBuilder.fromPoints(
    List<StrokePoint> points, {
    required double baseWidth,
    required BrushProfile brushProfile,
    required bool isHighlighter,
    double smoothing = 0.0,
    double pressureCurve = 1.0,
    double velocityTaper = 0.0,
    double tiltShading = 0.0,
    StrokePattern strokePattern = StrokePattern.solid,
    bool recordGeometry = false,
  }) {
    final builder = IncrementalStrokeBuilder(
      baseWidth: baseWidth,
      brushProfile: brushProfile,
      isHighlighter: isHighlighter,
      smoothing: smoothing,
      pressureCurve: pressureCurve,
      velocityTaper: velocityTaper,
      tiltShading: tiltShading,
      strokePattern: strokePattern,
      recordGeometry: recordGeometry,
    );
    for (var i = 0; i < points.length; i++) {
      builder.addPoint(points[i]);
    }
    return builder;
  }

  static const double minJitterDistance = 0.4;
  static const double _minJitterDistSq = minJitterDistance * minJitterDistance;
  static const double minDtMs = 2.0;
  static const double maxDtMs = 64.0;
  static const double defaultFrameDtMs = 8.333;
  static const double widthMergeTolerance = 0.15;
  static const double _nibAngle = math.pi / 4.0;

  final double baseWidth;
  final BrushProfile brushProfile;
  final bool isHighlighter;
  final double smoothing;
  final double pressureCurve;
  final double velocityTaper;
  final double tiltShading;
  final StrokePattern strokePattern;
  final bool recordGeometry;

  final List<StrokeWidthRun> _runs = <StrokeWidthRun>[];
  final List<StrokeSegment> _recordedSegments = <StrokeSegment>[];
  StrokePoint? _lastRecordedMidPoint;
  StrokePoint? _lastRecordedFilteredPoint;
  double _currentRunWidth = 1.0;
  List<StrokePoint>? _patternedPoints;

  int _pointCount = 0;
  double _lastRawX = 0.0;
  double _lastRawY = 0.0;
  int _lastRawTs = 0;

  double _filteredX = 0.0;
  double _filteredY = 0.0;
  double _filteredPressure = 0.5;
  double _filteredTilt = 0.0;
  double _filteredSpeed = 0.0;
  double _filteredWidth = 1.0;
  double _arcLength = 0.0;

  Offset _lastSmoothed = Offset.zero;
  Offset _lastMid = Offset.zero;
  bool _hasMidSegment = false;

  double _minX = double.infinity;
  double _minY = double.infinity;
  double _maxX = -double.infinity;
  double _maxY = -double.infinity;

  int get pointCount => _pointCount;
  bool get isEmpty => _pointCount == 0;
  bool get isUniformWidth => isHighlighter;
  Offset get lastPoint => _lastSmoothed;
  Offset get lastMid => _lastMid;
  bool get hasMidSegment => _hasMidSegment;
  double get currentWidth => _filteredWidth;
  List<StrokeWidthRun> get runs => _runs;
  List<StrokePoint> get patternedPoints =>
      _patternedPoints ?? const <StrokePoint>[];

  Rect get bounds {
    if (_pointCount == 0 || !_minX.isFinite || !_minY.isFinite) {
      return Rect.zero;
    }
    return Rect.fromLTRB(_minX, _minY, _maxX, _maxY);
  }

  static double _sanitizeDtMs(int prevTs, int currTs) {
    final rawDt = (currTs - prevTs).abs().toDouble();
    if (!rawDt.isFinite || rawDt <= 0.0) {
      return defaultFrameDtMs;
    }
    return rawDt.clamp(minDtMs, maxDtMs).toDouble();
  }

  static double _oneEuroAlpha(double dtSec, double cutoffHz) {
    final safeCutoff = math.max(cutoffHz, 0.5);
    final tau = 1.0 / (2.0 * math.pi * safeCutoff);
    final alpha = 1.0 / (1.0 + tau / math.max(dtSec, 0.001));
    return alpha.isFinite ? alpha.clamp(0.15, 1.0).toDouble() : 1.0;
  }

  void _expandBounds(double x, double y) {
    if (x < _minX) _minX = x;
    if (x > _maxX) _maxX = x;
    if (y < _minY) _minY = y;
    if (y > _maxY) _maxY = y;
  }

  double _computeTargetWidth({
    required double pressure,
    required double tilt,
    required double speedPxPerMs,
    required double tangentAngle,
    required double arcLength,
    required bool isFirstPoint,
  }) {
    if (isHighlighter) {
      return baseWidth;
    }
    final safeP = pressure.isFinite ? pressure.clamp(0.05, 1.0) : 0.5;
    final curvedP = math.pow(safeP, pressureCurve).toDouble();
    final speedNorm = (speedPxPerMs / 1.8).clamp(0.0, 1.0);
    final tiltNorm = (tilt.abs() / (math.pi * 0.5)).clamp(0.0, 1.0);
    final nibAlignment = math.sin(tangentAngle - _nibAngle).abs();

    double widthScale;
    switch (brushProfile) {
      case BrushProfile.ballpoint:
        final pressureScale = 0.84 + 0.34 * curvedP;
        final speedScale = 1.0 - velocityTaper * 0.18 * speedNorm;
        final entryDist = math.min(8.0, baseWidth * 2.5);
        final entryT = isFirstPoint
            ? 0.0
            : (entryDist > 0.5 ? (arcLength / entryDist).clamp(0.0, 1.0) : 1.0);
        final smoothEntry = entryT * entryT * (3.0 - 2.0 * entryT);
        final taperScale = 0.86 + 0.14 * smoothEntry;
        widthScale = pressureScale * speedScale * taperScale;
      case BrushProfile.fountain:
        final pressureScale = 0.38 + 1.30 * curvedP;
        final speedScale = math.max(0.42, 1.0 - velocityTaper * 0.52 * speedNorm);
        final tiltScale = 1.0 + tiltShading * tiltNorm * (0.22 + 0.58 * nibAlignment);
        final entryDist = math.min(12.0, math.max(baseWidth * 3.0, 8.0));
        final entryT = isFirstPoint
            ? 0.0
            : (arcLength / entryDist).clamp(0.0, 1.0);
        final smoothEntry = entryT * entryT * (3.0 - 2.0 * entryT);
        final taperScale = 0.48 + 0.52 * smoothEntry;
        widthScale = pressureScale * speedScale * tiltScale * taperScale;
      case BrushProfile.custom:
        final pressureScale = 0.40 + 1.22 * curvedP;
        final speedScale = math.max(0.40, 1.0 - velocityTaper * 0.50 * speedNorm);
        final tiltScale = 1.0 + tiltShading * tiltNorm * (0.20 + 0.55 * nibAlignment);
        final entryDist = math.min(12.0, math.max(baseWidth * 3.0, 8.0));
        final entryT = isFirstPoint
            ? 0.0
            : (arcLength / entryDist).clamp(0.0, 1.0);
        final smoothEntry = entryT * entryT * (3.0 - 2.0 * entryT);
        final taperScale = (1.0 - 0.50 * velocityTaper) +
            0.50 * velocityTaper * smoothEntry;
        widthScale = pressureScale * speedScale * tiltScale * taperScale;
      case BrushProfile.highlighter:
        widthScale = 1.0;
    }

    final maxWidth = math.max(baseWidth * 2.4, 2.0);
    final raw = baseWidth * widthScale;
    if (!raw.isFinite) {
      return baseWidth;
    }
    return raw.clamp(0.5, maxWidth).toDouble();
  }

  /// Appends a single raw point in O(1). Returns `true` if accepted into the
  /// curve, or `false` if invalid or filtered as sub-pixel jitter.
  bool addPoint(StrokePoint rawPoint, {bool forceAccept = false}) {
    if (!rawPoint.x.isFinite || !rawPoint.y.isFinite) {
      return false;
    }
    final pressure = rawPoint.pressure.isFinite
        ? rawPoint.pressure.clamp(0.05, 1.0).toDouble()
        : 0.5;
    final tilt = rawPoint.tilt.isFinite
        ? rawPoint.tilt.clamp(-math.pi * 0.5, math.pi * 0.5).toDouble()
        : 0.0;
    final ts = rawPoint.timestampMs;

    if (_pointCount == 0) {
      _lastRawX = rawPoint.x;
      _lastRawY = rawPoint.y;
      _lastRawTs = ts;
      _filteredX = rawPoint.x;
      _filteredY = rawPoint.y;
      _filteredPressure = pressure;
      _filteredTilt = tilt;
      _filteredSpeed = 0.0;
      _arcLength = 0.0;
      _filteredWidth = _computeTargetWidth(
        pressure: pressure,
        tilt: tilt,
        speedPxPerMs: 0.0,
        tangentAngle: 0.0,
        arcLength: 0.0,
        isFirstPoint: true,
      );
      _lastSmoothed = Offset(rawPoint.x, rawPoint.y);
      _lastMid = _lastSmoothed;
      _hasMidSegment = false;
      _pointCount = 1;
      _expandBounds(rawPoint.x, rawPoint.y);
      if (recordGeometry) {
        final firstRecorded = StrokePoint(
          x: rawPoint.x,
          y: rawPoint.y,
          pressure: pressure,
          tilt: tilt,
          timestampMs: ts,
        );
        _lastRecordedFilteredPoint = firstRecorded;
        _lastRecordedMidPoint = firstRecorded;
        _currentRunWidth = math.max(_filteredWidth, 0.5);
      }
      if (strokePattern != StrokePattern.solid) {
        _patternedPoints = <StrokePoint>[
          StrokePoint(
            x: rawPoint.x,
            y: rawPoint.y,
            pressure: pressure,
            tilt: tilt,
            timestampMs: ts,
          ),
        ];
      }
      return true;
    }

    final rawDx = rawPoint.x - _lastRawX;
    final rawDy = rawPoint.y - _lastRawY;
    final rawDistSq = rawDx * rawDx + rawDy * rawDy;
    if (!rawDistSq.isFinite || rawDistSq <= 0.0) {
      return false;
    }
    if (!forceAccept && rawDistSq < _minJitterDistSq) {
      return false;
    }

    final dtMs = _sanitizeDtMs(_lastRawTs, ts);
    final dtSec = dtMs * 0.001;
    final rawDist = math.sqrt(rawDistSq);
    final instSpeed = (rawDist / dtMs).clamp(0.0, 8.0).toDouble();
    _filteredSpeed = _filteredSpeed + (instSpeed - _filteredSpeed) * 0.35;

    _lastRawX = rawPoint.x;
    _lastRawY = rawPoint.y;
    _lastRawTs = ts;

    double fx;
    double fy;
    if (smoothing <= 0.001) {
      fx = rawPoint.x;
      fy = rawPoint.y;
    } else {
      // Adaptive One-Euro cutoff: steady at slow speeds, tight at fast speeds.
      final minCutoff = 18.0 - 13.5 * smoothing;
      final beta = 0.02 + 0.06 * (1.0 - smoothing * 0.5);
      final speedPxPerSec = _filteredSpeed * 1000.0;
      final cutoff = minCutoff + beta * speedPxPerSec;
      final posAlpha = _oneEuroAlpha(dtSec, cutoff);
      fx = _filteredX + (rawPoint.x - _filteredX) * posAlpha;
      fy = _filteredY + (rawPoint.y - _filteredY) * posAlpha;
      if (!fx.isFinite || !fy.isFinite) {
        fx = rawPoint.x;
        fy = rawPoint.y;
      }
    }
    _filteredX = fx;
    _filteredY = fy;

    final fdx = fx - _lastSmoothed.dx;
    final fdy = fy - _lastSmoothed.dy;
    final fDistSq = fdx * fdx + fdy * fdy;
    if (!fDistSq.isFinite || fDistSq < 0.0025) {
      return false;
    }

    final fDist = math.sqrt(fDistSq);
    _arcLength += fDist;
    final tangentAngle = math.atan2(fdy, fdx);

    final attrAlpha = _oneEuroAlpha(dtSec, 22.0).clamp(0.25, 0.72).toDouble();
    _filteredPressure =
        (_filteredPressure + (pressure - _filteredPressure) * attrAlpha)
            .clamp(0.05, 1.0)
            .toDouble();
    _filteredTilt = _filteredTilt + (tilt - _filteredTilt) * attrAlpha;

    double nextWidth;
    if (isHighlighter) {
      nextWidth = baseWidth;
    } else {
      final targetWidth = _computeTargetWidth(
        pressure: _filteredPressure,
        tilt: _filteredTilt,
        speedPxPerMs: _filteredSpeed,
        tangentAngle: tangentAngle,
        arcLength: _arcLength,
        isFirstPoint: false,
      );
      final widthAlpha = _oneEuroAlpha(dtSec, 28.0).clamp(0.25, 0.68).toDouble();
      final blended = _filteredWidth + (targetWidth - _filteredWidth) * widthAlpha;
      final maxStep = math.max(0.6, baseWidth * 0.22);
      final maxWidth = math.max(baseWidth * 2.4, 2.0);
      nextWidth = blended
          .clamp(_filteredWidth - maxStep, _filteredWidth + maxStep)
          .clamp(0.5, maxWidth)
          .toDouble();
      if (!nextWidth.isFinite) {
        nextWidth = _filteredWidth;
      }
    }

    final segWidth = (_filteredWidth + nextWidth) * 0.5;
    final curr = Offset(fx, fy);
    final mid = Offset(
      (_lastSmoothed.dx + curr.dx) * 0.5,
      (_lastSmoothed.dy + curr.dy) * 0.5,
    );

    if (!_hasMidSegment) {
      // First segment: crisp entry line from start point to first midpoint.
      final path = Path()
        ..moveTo(_lastSmoothed.dx, _lastSmoothed.dy)
        ..lineTo(mid.dx, mid.dy);
      _runs.add(StrokeWidthRun(width: segWidth, path: path));
      if (recordGeometry) {
        final prevPt = _lastRecordedFilteredPoint!;
        final drawnWidth = math.max(segWidth, 0.5);
        final midPt = StrokePoint(
          x: mid.dx,
          y: mid.dy,
          pressure: (prevPt.pressure + _filteredPressure) * 0.5,
          tilt: (prevPt.tilt + _filteredTilt) * 0.5,
          timestampMs: ((prevPt.timestampMs + ts) * 0.5).round(),
        );
        _recordedSegments.add(
          StrokeSegment(a: prevPt, b: midPt, width: drawnWidth),
        );
        _currentRunWidth = drawnWidth;
        _lastRecordedMidPoint = midPt;
        _lastRecordedFilteredPoint = StrokePoint(
          x: fx,
          y: fy,
          pressure: _filteredPressure,
          tilt: _filteredTilt,
          timestampMs: ts,
        );
      }
      _hasMidSegment = true;
    } else if (_runs.isNotEmpty &&
        (isUniformWidth || (segWidth - _runs.last.width).abs() <= widthMergeTolerance)) {
      _runs.last.path.quadraticBezierTo(
        _lastSmoothed.dx,
        _lastSmoothed.dy,
        mid.dx,
        mid.dy,
      );
      if (recordGeometry) {
        final midPt = StrokePoint(
          x: mid.dx,
          y: mid.dy,
          pressure: (_lastRecordedFilteredPoint!.pressure + _filteredPressure) * 0.5,
          tilt: (_lastRecordedFilteredPoint!.tilt + _filteredTilt) * 0.5,
          timestampMs: ((_lastRecordedFilteredPoint!.timestampMs + ts) * 0.5).round(),
        );
        _appendQuadraticSegments(
          _lastRecordedMidPoint!,
          _lastRecordedFilteredPoint!,
          midPt,
          _currentRunWidth,
        );
        _lastRecordedMidPoint = midPt;
        _lastRecordedFilteredPoint = StrokePoint(
          x: fx,
          y: fy,
          pressure: _filteredPressure,
          tilt: _filteredTilt,
          timestampMs: ts,
        );
      }
    } else {
      final path = Path()
        ..moveTo(_lastMid.dx, _lastMid.dy)
        ..quadraticBezierTo(
          _lastSmoothed.dx,
          _lastSmoothed.dy,
          mid.dx,
          mid.dy,
        );
      _runs.add(StrokeWidthRun(width: segWidth, path: path));
      if (recordGeometry) {
        final drawnWidth = math.max(segWidth, 0.5);
        _currentRunWidth = drawnWidth;
        final midPt = StrokePoint(
          x: mid.dx,
          y: mid.dy,
          pressure: (_lastRecordedFilteredPoint!.pressure + _filteredPressure) * 0.5,
          tilt: (_lastRecordedFilteredPoint!.tilt + _filteredTilt) * 0.5,
          timestampMs: ((_lastRecordedFilteredPoint!.timestampMs + ts) * 0.5).round(),
        );
        _appendQuadraticSegments(
          _lastRecordedMidPoint!,
          _lastRecordedFilteredPoint!,
          midPt,
          drawnWidth,
        );
        _lastRecordedMidPoint = midPt;
        _lastRecordedFilteredPoint = StrokePoint(
          x: fx,
          y: fy,
          pressure: _filteredPressure,
          tilt: _filteredTilt,
          timestampMs: ts,
        );
      }
    }

    _lastSmoothed = curr;
    _lastMid = mid;
    _filteredWidth = nextWidth;
    _pointCount++;
    _expandBounds(fx, fy);

    if (_patternedPoints != null) {
      _patternedPoints!.add(
        StrokePoint(
          x: fx,
          y: fy,
          pressure: _filteredPressure,
          tilt: _filteredTilt,
          timestampMs: ts,
        ),
      );
    }
    return true;
  }

  void _appendQuadraticSegments(
    StrokePoint p0,
    StrokePoint p1,
    StrokePoint p2,
    double width,
  ) {
    final l01 = math.sqrt(
      (p1.x - p0.x) * (p1.x - p0.x) + (p1.y - p0.y) * (p1.y - p0.y),
    );
    final l12 = math.sqrt(
      (p2.x - p1.x) * (p2.x - p1.x) + (p2.y - p1.y) * (p2.y - p1.y),
    );
    final chordMidX = (p0.x + p2.x) * 0.5;
    final chordMidY = (p0.y + p2.y) * 0.5;
    final flatness = math.sqrt(
      (p1.x - chordMidX) * (p1.x - chordMidX) +
          (p1.y - chordMidY) * (p1.y - chordMidY),
    );
    final steps = flatness < 0.05 && (l01 + l12) <= 2.5
        ? 1
        : math
            .max(((l01 + l12) / 4.0).ceil(), math.sqrt(flatness / 0.1).ceil())
            .clamp(2, 32);

    var prev = p0;
    for (var s = 1; s <= steps; s++) {
      final t = s / steps;
      final u = 1.0 - t;
      final next = s == steps
          ? p2
          : StrokePoint(
              x: u * u * p0.x + 2.0 * u * t * p1.x + t * t * p2.x,
              y: u * u * p0.y + 2.0 * u * t * p1.y + t * t * p2.y,
              pressure: u * u * p0.pressure +
                  2.0 * u * t * p1.pressure +
                  t * t * p2.pressure,
              tilt: u * u * p0.tilt + 2.0 * u * t * p1.tilt + t * t * p2.tilt,
              timestampMs: (u * u * p0.timestampMs +
                      2.0 * u * t * p1.timestampMs +
                      t * t * p2.timestampMs)
                  .round(),
            );
      _recordedSegments.add(StrokeSegment(a: prev, b: next, width: width));
      prev = next;
    }
  }

  /// Returns the flattened line segments matching [paintBuiltStroke] (including
  /// the trailing midpoint-to-endpoint line). Requires `recordGeometry: true`.
  List<StrokeSegment> buildGeometrySegments() {
    assert(recordGeometry, 'Construct with recordGeometry: true to extract segments.');
    if (_pointCount < 2 || !_hasMidSegment) {
      return const <StrokeSegment>[];
    }
    final result = List<StrokeSegment>.from(_recordedSegments);
    final tailDx = _lastSmoothed.dx - _lastMid.dx;
    final tailDy = _lastSmoothed.dy - _lastMid.dy;
    if (tailDx * tailDx + tailDy * tailDy > 1e-4 &&
        _lastRecordedMidPoint != null &&
        _lastRecordedFilteredPoint != null) {
      result.add(
        StrokeSegment(
          a: _lastRecordedMidPoint!,
          b: _lastRecordedFilteredPoint!,
          width: math.max(_filteredWidth, 0.5),
        ),
      );
    }
    return result;
  }
}

/// Groups consecutive segments of a precision-baked [Stroke] that share the
/// same outgoing width (within 0.01 px) so renderers and exporters stay fast
/// and identical without re-smoothing or re-tapering.
List<BakedWidthRun> computeBakedWidthRuns(Stroke stroke) {
  final pts = stroke.points;
  if (pts.length < 2) {
    return const <BakedWidthRun>[];
  }
  final fallback =
      stroke.baseWidth.isFinite ? stroke.baseWidth.clamp(0.5, 100.0) : 3.0;
  final runs = <BakedWidthRun>[];
  var runWidth = (pts[0].width ?? fallback).clamp(0.5, 100.0).toDouble();
  var runPoints = <StrokePoint>[pts[0], pts[1]];

  for (var i = 1; i < pts.length - 1; i++) {
    final segWidth = (pts[i].width ?? fallback).clamp(0.5, 100.0).toDouble();
    if ((segWidth - runWidth).abs() <= 0.01) {
      runPoints.add(pts[i + 1]);
    } else {
      runs.add(BakedWidthRun(width: runWidth, points: runPoints));
      runWidth = segWidth;
      runPoints = <StrokePoint>[pts[i], pts[i + 1]];
    }
  }
  runs.add(BakedWidthRun(width: runWidth, points: runPoints));
  return runs;
}

/// Returns the rendered dot radius for a single-point (or collapsed) stroke,
/// matching [paintBuiltStroke] and [paintBakedStroke].
double computeStrokeDotRadius(Stroke stroke) {
  final safeBaseWidth =
      stroke.baseWidth.isFinite ? stroke.baseWidth.clamp(0.5, 100.0) : 3.0;
  final isHighlighter = stroke.toolType == StrokeToolType.highlighter ||
      stroke.brushProfile == BrushProfile.highlighter;
  if (stroke.hasBakedWidths) {
    return math.max((stroke.points.first.width ?? safeBaseWidth) * 0.5, 0.5);
  }
  if (stroke.points.isEmpty) {
    return math.max(safeBaseWidth * 0.5, 0.5);
  }
  final builder = IncrementalStrokeBuilder.fromPoints(
    stroke.points,
    baseWidth: safeBaseWidth,
    brushProfile: isHighlighter ? BrushProfile.highlighter : stroke.brushProfile,
    isHighlighter: isHighlighter,
    smoothing: stroke.smoothing,
    pressureCurve: stroke.pressureCurve,
    velocityTaper: stroke.velocityTaper,
    tiltShading: stroke.tiltShading,
    strokePattern: stroke.strokePattern,
  );
  return math.max(
    builder.isHighlighter
        ? builder.baseWidth * 0.5
        : math.max(builder.currentWidth * 0.5, builder.baseWidth * 0.35),
    0.5,
  );
}

/// Flattens [stroke] into the exact line segments and drawn widths produced by
/// the renderer (`IncrementalStrokeBuilder`, baked widths, or snapped shape).
List<StrokeSegment> extractStrokeSegments(
  Stroke stroke, {
  IncrementalStrokeBuilder? builder,
}) {
  final pts = stroke.points;
  if (pts.isEmpty) {
    return const <StrokeSegment>[];
  }
  final safeBaseWidth =
      stroke.baseWidth.isFinite ? stroke.baseWidth.clamp(0.5, 100.0) : 3.0;
  final isHighlighter = stroke.toolType == StrokeToolType.highlighter ||
      stroke.brushProfile == BrushProfile.highlighter;

  if (stroke.shapeKind != null && pts.length >= 2) {
    switch (stroke.shapeKind!) {
      case SnappedShapeKind.line:
        return <StrokeSegment>[
          StrokeSegment(a: pts.first, b: pts.last, width: safeBaseWidth),
        ];
      case SnappedShapeKind.arrow:
        final tipPoint = pts.last;
        final wings = arrowHeadSegments(
          Offset(pts.first.x, pts.first.y),
          Offset(tipPoint.x, tipPoint.y),
          safeBaseWidth,
        );
        return <StrokeSegment>[
          StrokeSegment(a: pts.first, b: tipPoint, width: safeBaseWidth),
          for (final wing in wings)
            StrokeSegment(
              a: StrokePoint(
                x: wing.a.dx,
                y: wing.a.dy,
                pressure: tipPoint.pressure,
                tilt: tipPoint.tilt,
                timestampMs: tipPoint.timestampMs,
              ),
              b: StrokePoint(
                x: wing.b.dx,
                y: wing.b.dy,
                pressure: tipPoint.pressure,
                tilt: tipPoint.tilt,
                timestampMs: tipPoint.timestampMs + 1,
              ),
              width: safeBaseWidth,
            ),
        ];
      case SnappedShapeKind.rectangle:
      case SnappedShapeKind.triangle:
        return <StrokeSegment>[
          for (var i = 0; i < pts.length; i++)
            StrokeSegment(
              a: pts[i],
              b: pts[(i + 1) % pts.length],
              width: safeBaseWidth,
            ),
        ];
      case SnappedShapeKind.ellipse:
        var minX = pts.first.x;
        var maxX = pts.first.x;
        var minY = pts.first.y;
        var maxY = pts.first.y;
        for (final p in pts) {
          if (p.x < minX) minX = p.x;
          if (p.x > maxX) maxX = p.x;
          if (p.y < minY) minY = p.y;
          if (p.y > maxY) maxY = p.y;
        }
        final cx = (minX + maxX) * 0.5;
        final cy = (minY + maxY) * 0.5;
        final rx = (maxX - minX) * 0.5;
        final ry = (maxY - minY) * 0.5;
        const segments = 72;
        final basePt = pts.first;
        StrokePoint ellipsePt(int idx) {
          final angle = (2.0 * math.pi * idx) / segments;
          return StrokePoint(
            x: cx + math.cos(angle) * rx,
            y: cy + math.sin(angle) * ry,
            pressure: basePt.pressure,
            tilt: basePt.tilt,
            timestampMs: basePt.timestampMs + idx,
          );
        }
        final ring = <StrokePoint>[for (var i = 0; i < segments; i++) ellipsePt(i)];
        return <StrokeSegment>[
          for (var i = 0; i < segments; i++)
            StrokeSegment(
              a: ring[i],
              b: ring[(i + 1) % segments],
              width: safeBaseWidth,
            ),
        ];
    }
  }

  if (stroke.hasBakedWidths) {
    if (pts.length < 2) {
      return const <StrokeSegment>[];
    }
    return <StrokeSegment>[
      for (var i = 0; i < pts.length - 1; i++)
        StrokeSegment(
          a: pts[i],
          b: pts[i + 1],
          width: (pts[i].width ?? safeBaseWidth).clamp(0.5, 100.0).toDouble(),
        ),
    ];
  }

  if (stroke.strokePattern != StrokePattern.solid) {
    final effectiveBuilder = builder ??
        IncrementalStrokeBuilder.fromPoints(
          pts,
          baseWidth: safeBaseWidth,
          brushProfile:
              isHighlighter ? BrushProfile.highlighter : stroke.brushProfile,
          isHighlighter: isHighlighter,
          smoothing: stroke.smoothing,
          pressureCurve: stroke.pressureCurve,
          velocityTaper: stroke.velocityTaper,
          tiltShading: stroke.tiltShading,
          strokePattern: stroke.strokePattern,
        );
    final patterned = effectiveBuilder.patternedPoints;
    if (patterned.length < 2) {
      return const <StrokeSegment>[];
    }
    final halfWidths = computeRibbonHalfWidths(
      patterned,
      baseWidth: safeBaseWidth,
      brushProfile:
          isHighlighter ? BrushProfile.highlighter : stroke.brushProfile,
      pressureCurve: stroke.pressureCurve,
      velocityTaper: stroke.velocityTaper,
      tiltShading: stroke.tiltShading,
    );
    return <StrokeSegment>[
      for (var i = 0; i < patterned.length - 1; i++)
        StrokeSegment(
          a: patterned[i],
          b: patterned[i + 1],
          width: math.max(halfWidths[i] + halfWidths[i + 1], 0.5),
        ),
    ];
  }

  final effectiveBuilder = (builder != null && builder.recordGeometry)
      ? builder
      : IncrementalStrokeBuilder.fromPoints(
          pts,
          baseWidth: safeBaseWidth,
          brushProfile:
              isHighlighter ? BrushProfile.highlighter : stroke.brushProfile,
          isHighlighter: isHighlighter,
          smoothing: stroke.smoothing,
          pressureCurve: stroke.pressureCurve,
          velocityTaper: stroke.velocityTaper,
          tiltShading: stroke.tiltShading,
          strokePattern: stroke.strokePattern,
          recordGeometry: true,
        );
  return effectiveBuilder.buildGeometrySegments();
}

/// Renders a precision-baked [Stroke] verbatim at its stored point positions
/// and outgoing segment widths with zero re-smoothing and zero new taper.
void paintBakedStroke(
  Canvas canvas,
  Stroke stroke, {
  double layerOpacity = 1.0,
  Rect? bounds,
  bool isDarkPaper = false,
}) {
  final pts = stroke.points;
  if (pts.isEmpty) {
    return;
  }

  final safeOpacity =
      stroke.opacity.isFinite ? stroke.opacity.clamp(0.0, 1.0).toDouble() : 1.0;
  final safeLayerOpacity =
      layerOpacity.isFinite ? layerOpacity.clamp(0.0, 1.0).toDouble() : 1.0;
  final safeBaseWidth =
      stroke.baseWidth.isFinite ? stroke.baseWidth.clamp(0.5, 100.0) : 3.0;
  final isHighlighter = stroke.toolType == StrokeToolType.highlighter ||
      stroke.brushProfile == BrushProfile.highlighter;
  final blendMode = isHighlighter
      ? (isDarkPaper ? BlendMode.screen : BlendMode.multiply)
      : BlendMode.srcOver;

  final needsLayerAlpha = safeLayerOpacity < 0.999 && bounds != null;
  if (needsLayerAlpha) {
    canvas.saveLayer(
      bounds,
      Paint()..color = const Color(0xFFFFFFFF).withValues(alpha: safeLayerOpacity),
    );
  }

  if (stroke.strokePattern != StrokePattern.solid && pts.length >= 2) {
    _drawPatternedPolyline(
      canvas,
      pts,
      color: Color(stroke.colorValue).withValues(alpha: safeOpacity),
      baseWidth: safeBaseWidth,
      brushProfile:
          isHighlighter ? BrushProfile.highlighter : stroke.brushProfile,
      smoothing: 0.0,
      pressureCurve: stroke.pressureCurve,
      velocityTaper: 0.0,
      tiltShading: stroke.tiltShading,
      blendMode: blendMode,
      isDotted: stroke.strokePattern == StrokePattern.dotted,
      smooth: false,
      useBakedWidths: true,
    );
    if (needsLayerAlpha) {
      canvas.restore();
    }
    return;
  }

  if (pts.length == 1) {
    final radius = math.max((pts.first.width ?? safeBaseWidth) * 0.5, 0.5);
    canvas.drawCircle(
      Offset(pts.first.x, pts.first.y),
      radius,
      Paint()
        ..color = Color(stroke.colorValue).withValues(alpha: safeOpacity)
        ..style = PaintingStyle.fill
        ..blendMode = blendMode
        ..isAntiAlias = true,
    );
    if (needsLayerAlpha) {
      canvas.restore();
    }
    return;
  }

  final runs = computeBakedWidthRuns(stroke);
  var minX = pts.first.x;
  var maxX = pts.first.x;
  var minY = pts.first.y;
  var maxY = pts.first.y;
  for (final p in pts) {
    if (p.x < minX) minX = p.x;
    if (p.x > maxX) maxX = p.x;
    if (p.y < minY) minY = p.y;
    if (p.y > maxY) maxY = p.y;
  }
  var maxWidth = safeBaseWidth;
  for (final run in runs) {
    if (run.width > maxWidth) maxWidth = run.width;
  }

  final isTranslucent = safeOpacity < 0.999;
  final usesStrokeSaveLayer = isTranslucent ||
      (isHighlighter && blendMode != BlendMode.srcOver);
  if (usesStrokeSaveLayer) {
    final pad = math.max(maxWidth * 1.5, 4.0);
    canvas.saveLayer(
      Rect.fromLTRB(minX, minY, maxX, maxY).inflate(pad),
      Paint()
        ..color = const Color(0xFFFFFFFF).withValues(alpha: safeOpacity)
        ..blendMode = blendMode,
    );
  }

  final strokePaint = Paint()
    ..color = usesStrokeSaveLayer
        ? Color(stroke.colorValue).withValues(alpha: 1.0)
        : Color(stroke.colorValue).withValues(alpha: safeOpacity)
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..blendMode = usesStrokeSaveLayer ? BlendMode.srcOver : blendMode
    ..isAntiAlias = true;

  for (final run in runs) {
    final path = Path()
      ..moveTo(run.points.first.x, run.points.first.y);
    for (var i = 1; i < run.points.length; i++) {
      path.lineTo(run.points[i].x, run.points[i].y);
    }
    strokePaint.strokeWidth = math.max(run.width, 0.5);
    canvas.drawPath(path, strokePaint);
  }

  if (usesStrokeSaveLayer) {
    canvas.restore();
  }
  if (needsLayerAlpha) {
    canvas.restore();
  }
}

/// Renders an [IncrementalStrokeBuilder] with identical geometry during live
/// writing and after committing to [LayerPictureCache].
void paintBuiltStroke(
  Canvas canvas,
  IncrementalStrokeBuilder builder, {
  required int colorValue,
  required double opacity,
  double layerOpacity = 1.0,
  Rect? bounds,
  bool isDarkPaper = false,
}) {
  if (builder.isEmpty) {
    return;
  }

  final safeOpacity = opacity.isFinite ? opacity.clamp(0.0, 1.0).toDouble() : 1.0;
  final safeLayerOpacity =
      layerOpacity.isFinite ? layerOpacity.clamp(0.0, 1.0).toDouble() : 1.0;
  final blendMode = builder.isHighlighter
      ? (isDarkPaper ? BlendMode.screen : BlendMode.multiply)
      : BlendMode.srcOver;

  final needsLayerAlpha = safeLayerOpacity < 0.999 && bounds != null;
  if (needsLayerAlpha) {
    canvas.saveLayer(
      bounds,
      Paint()..color = const Color(0xFFFFFFFF).withValues(alpha: safeLayerOpacity),
    );
  }

  if (builder.strokePattern != StrokePattern.solid && builder.pointCount >= 2) {
    _drawPatternedPolyline(
      canvas,
      builder.patternedPoints,
      color: Color(colorValue).withValues(alpha: safeOpacity),
      baseWidth: builder.baseWidth,
      brushProfile: builder.brushProfile,
      smoothing: 0.0,
      pressureCurve: builder.pressureCurve,
      velocityTaper: builder.velocityTaper,
      tiltShading: builder.tiltShading,
      blendMode: blendMode,
      isDotted: builder.strokePattern == StrokePattern.dotted,
      smooth: false,
    );
    if (needsLayerAlpha) {
      canvas.restore();
    }
    return;
  }

  // Single tap / tiny dot: render cleanly without dropping or collapsing.
  if (builder.pointCount == 1 || !builder.hasMidSegment) {
    final radius = math.max(
      builder.isHighlighter
          ? builder.baseWidth * 0.5
          : math.max(builder.currentWidth * 0.5, builder.baseWidth * 0.35),
      0.5,
    );
    canvas.drawCircle(
      builder.lastPoint,
      radius,
      Paint()
        ..color = Color(colorValue).withValues(alpha: safeOpacity)
        ..style = PaintingStyle.fill
        ..blendMode = blendMode
        ..isAntiAlias = true,
    );
    if (needsLayerAlpha) {
      canvas.restore();
    }
    return;
  }

  // Wrap translucent strokes (e.g. highlighter) in a tight bounds saveLayer so
  // round caps at run/tail boundaries never double-blend opacity.
  final isTranslucent = safeOpacity < 0.999;
  final usesStrokeSaveLayer = isTranslucent ||
      (builder.isHighlighter && blendMode != BlendMode.srcOver);
  if (usesStrokeSaveLayer) {
    final pad = math.max(builder.baseWidth * 1.5, 4.0);
    final tightBounds = builder.bounds.inflate(pad);
    canvas.saveLayer(
      tightBounds,
      Paint()
        ..color = const Color(0xFFFFFFFF).withValues(alpha: safeOpacity)
        ..blendMode = blendMode,
    );
  }

  final strokePaint = Paint()
    ..color = usesStrokeSaveLayer
        ? Color(colorValue).withValues(alpha: 1.0)
        : Color(colorValue).withValues(alpha: safeOpacity)
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..blendMode = usesStrokeSaveLayer ? BlendMode.srcOver : blendMode
    ..isAntiAlias = true;

  for (var i = 0; i < builder.runs.length; i++) {
    final run = builder.runs[i];
    strokePaint.strokeWidth = math.max(run.width, 0.5);
    canvas.drawPath(run.path, strokePaint);
  }

  final tailDx = builder.lastPoint.dx - builder.lastMid.dx;
  final tailDy = builder.lastPoint.dy - builder.lastMid.dy;
  if (tailDx * tailDx + tailDy * tailDy > 1e-4) {
    strokePaint.strokeWidth = math.max(builder.currentWidth, 0.5);
    canvas.drawLine(builder.lastMid, builder.lastPoint, strokePaint);
  }

  if (usesStrokeSaveLayer) {
    canvas.restore();
  }
  if (needsLayerAlpha) {
    canvas.restore();
  }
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
  final safeBaseWidth = baseWidth.isFinite ? math.max(baseWidth, 0.5) : 3.0;
  final halfBase = math.max(safeBaseWidth * 0.5, 0.25);
  if (brushProfile == BrushProfile.highlighter) {
    return List<double>.filled(n, halfBase);
  }

  final arcLengths = List<double>.filled(n, 0.0);
  final rawSpeeds = List<double>.filled(n, 0.0);
  for (var i = 1; i < n; i++) {
    final dx = points[i].x - points[i - 1].x;
    final dy = points[i].y - points[i - 1].y;
    final distSq = dx * dx + dy * dy;
    final dist = distSq.isFinite && distSq > 0.0 ? math.sqrt(distSq) : 0.0;
    arcLengths[i] = arcLengths[i - 1] + dist;
    final rawDt = (points[i].timestampMs - points[i - 1].timestampMs).abs();
    final dtMs = rawDt == 0
        ? 8.333
        : rawDt.toDouble().clamp(2.0, 64.0).toDouble();
    final speed = dist / dtMs;
    rawSpeeds[i] = speed.isFinite ? speed.clamp(0.0, 8.0).toDouble() : 0.0;
  }
  final totalLength = arcLengths.last;
  if (n >= 2) {
    rawSpeeds[0] = rawSpeeds[1];
  }

  final safeCurve =
      pressureCurve.isFinite ? pressureCurve.clamp(0.25, 3.0) : 1.0;
  final safeVelocity =
      velocityTaper.isFinite ? velocityTaper.clamp(0.0, 1.0) : 0.0;
  final safeTilt = tiltShading.isFinite ? tiltShading.clamp(0.0, 1.0) : 0.0;
  final taperDist =
      math.min(totalLength * 0.22, math.max(safeBaseWidth * 4.5, 16.0));
  const nibAngle = math.pi / 4.0;

  final halfWidths = List<double>.filled(n, halfBase);
  for (var i = 0; i < n; i++) {
    final p = points[i];
    final pressure = p.pressure.isFinite ? p.pressure.clamp(0.05, 1.0) : 0.5;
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
    final safeTiltVal = p.tilt.isFinite ? p.tilt : 0.0;
    final tiltNorm = (safeTiltVal.abs() / (math.pi * 0.5)).clamp(0.0, 1.0);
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
        .clamp(0.25, math.max(safeBaseWidth * 1.35, 1.0))
        .toDouble();
    final safeHw = hw.isFinite ? hw : halfBase;
    if (i == 0) {
      halfWidths[i] = safeHw;
    } else {
      // Gentle low-pass filter prevents abrupt pinch/blob width jumps while preserving taper swells.
      final filtered = halfWidths[i - 1] + (safeHw - halfWidths[i - 1]) * 0.85;
      halfWidths[i] = filtered.isFinite ? filtered : safeHw;
    }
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

/// Builds a reusable [IncrementalStrokeBuilder] for freehand unbaked strokes,
/// or returns `null` when the stroke should bypass builder caching (empty,
/// snapped shape, or precision-baked widths).
IncrementalStrokeBuilder? buildStrokeBuilderForCaching(Stroke stroke) {
  if (stroke.points.isEmpty ||
      stroke.shapeKind != null ||
      stroke.hasBakedWidths) {
    return null;
  }
  final isHighlighter = stroke.toolType == StrokeToolType.highlighter ||
      stroke.brushProfile == BrushProfile.highlighter;
  return IncrementalStrokeBuilder.fromPoints(
    stroke.points,
    baseWidth: stroke.baseWidth,
    brushProfile:
        isHighlighter ? BrushProfile.highlighter : stroke.brushProfile,
    isHighlighter: isHighlighter,
    smoothing: stroke.smoothing,
    pressureCurve: stroke.pressureCurve,
    velocityTaper: stroke.velocityTaper,
    tiltShading: stroke.tiltShading,
    strokePattern: stroke.strokePattern,
  );
}

void drawStroke(
  Canvas canvas,
  Stroke stroke, {
  double layerOpacity = 1.0,
  Rect? bounds,
  bool isDarkPaper = false,
}) {
  if (stroke.hasBakedWidths && stroke.shapeKind == null) {
    paintBakedStroke(
      canvas,
      stroke,
      layerOpacity: layerOpacity,
      bounds: bounds,
      isDarkPaper: isDarkPaper,
    );
    return;
  }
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

  final isHighlighter = toolType == StrokeToolType.highlighter ||
      effectiveProfile == BrushProfile.highlighter;
  final blendMode = isHighlighter
      ? (isDarkPaper ? BlendMode.screen : BlendMode.multiply)
      : BlendMode.srcOver;
  final color = Color(colorValue).withValues(alpha: opacity);

  if (shapeKind != null && points.length >= 2) {
    final needsSaveLayer = layerOpacity < 1.0 && bounds != null;
    if (needsSaveLayer) {
      canvas.saveLayer(
        bounds,
        Paint()..color = const Color(0xFFFFFFFF).withValues(alpha: layerOpacity),
      );
    }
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
    if (needsSaveLayer) {
      canvas.restore();
    }
    return;
  }

  final builder = IncrementalStrokeBuilder.fromPoints(
    points,
    baseWidth: baseWidth,
    brushProfile: effectiveProfile,
    isHighlighter: isHighlighter,
    smoothing: smoothing,
    pressureCurve: pressureCurve,
    velocityTaper: velocityTaper,
    tiltShading: tiltShading,
    strokePattern: strokePattern,
  );
  paintBuiltStroke(
    canvas,
    builder,
    colorValue: colorValue,
    opacity: opacity,
    layerOpacity: layerOpacity,
    bounds: bounds,
    isDarkPaper: isDarkPaper,
  );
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
  bool useBakedWidths = false,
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
  final halfWidths = useBakedWidths
      ? <double>[
          for (final p in points) math.max((p.width ?? baseWidth) * 0.5, 0.25),
        ]
      : computeRibbonHalfWidths(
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
