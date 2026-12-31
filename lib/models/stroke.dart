import 'package:flutter/foundation.dart';

enum StrokeToolType { pen, highlighter, eraser }

enum BrushProfile { ballpoint, fountain, highlighter, custom }

enum StrokePattern { solid, dashed, dotted }

enum SnappedShapeKind { line, arrow, rectangle, ellipse, triangle }

StrokeToolType _parseStrokeToolType(String? raw) {
  if (raw == null || raw.isEmpty) {
    return StrokeToolType.pen;
  }
  try {
    return StrokeToolType.values.byName(raw);
  } on ArgumentError {
    return StrokeToolType.pen;
  }
}

BrushProfile _parseBrushProfile(String? raw, StrokeToolType toolType) {
  final fallback = toolType == StrokeToolType.highlighter
      ? BrushProfile.highlighter
      : BrushProfile.ballpoint;
  if (raw == null || raw.isEmpty) {
    return fallback;
  }
  try {
    return BrushProfile.values.byName(raw);
  } on ArgumentError {
    return fallback;
  }
}

StrokePattern _parseStrokePattern(String? raw) {
  if (raw == null || raw.isEmpty) {
    return StrokePattern.solid;
  }
  try {
    return StrokePattern.values.byName(raw);
  } on ArgumentError {
    return StrokePattern.solid;
  }
}

SnappedShapeKind? _parseSnappedShapeKind(String? raw) {
  if (raw == null || raw.isEmpty) {
    return null;
  }
  try {
    return SnappedShapeKind.values.byName(raw);
  } on ArgumentError {
    return null;
  }
}

BrushProfile _defaultProfileForTool(StrokeToolType toolType) {
  return toolType == StrokeToolType.highlighter
      ? BrushProfile.highlighter
      : BrushProfile.ballpoint;
}

@immutable
class StrokePoint {
  const StrokePoint({
    required this.x,
    required this.y,
    this.pressure = 0.5,
    this.tilt = 0.0,
    required this.timestampMs,
    this.width,
  });

  factory StrokePoint.fromJson(Map<String, dynamic> json) {
    return StrokePoint(
      x: (json['x'] as num).toDouble(),
      y: (json['y'] as num).toDouble(),
      pressure: (json['pressure'] as num?)?.toDouble() ?? 0.5,
      tilt: (json['tilt'] as num?)?.toDouble() ?? 0.0,
      timestampMs: (json['timestampMs'] as num).toInt(),
      width: (json['width'] as num?)?.toDouble(),
    );
  }

  final double x;
  final double y;
  final double pressure;
  final double tilt;
  final int timestampMs;
  /// Exact drawn stroke width for the outgoing segment on precision-erased
  /// baked pieces. `null` on raw strokes for backward-compatible JSON.
  final double? width;

  StrokePoint copyWith({
    double? x,
    double? y,
    double? pressure,
    double? tilt,
    int? timestampMs,
    double? width,
    bool clearWidth = false,
  }) {
    return StrokePoint(
      x: x ?? this.x,
      y: y ?? this.y,
      pressure: pressure ?? this.pressure,
      tilt: tilt ?? this.tilt,
      timestampMs: timestampMs ?? this.timestampMs,
      width: clearWidth ? null : (width ?? this.width),
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'x': x,
      'y': y,
      'pressure': pressure,
      'tilt': tilt,
      'timestampMs': timestampMs,
      if (width != null) 'width': width,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is StrokePoint &&
        other.x == x &&
        other.y == y &&
        other.pressure == pressure &&
        other.tilt == tilt &&
        other.timestampMs == timestampMs &&
        other.width == width;
  }

  @override
  int get hashCode => Object.hash(x, y, pressure, tilt, timestampMs, width);
}

@immutable
class Stroke {
  Stroke({
    required this.id,
    required this.toolType,
    required this.colorValue,
    required this.baseWidth,
    this.opacity = 1.0,
    List<StrokePoint> points = const <StrokePoint>[],
    BrushProfile? brushProfile,
    this.smoothing = 0.0,
    this.pressureCurve = 1.0,
    this.velocityTaper = 0.0,
    this.tiltShading = 0.0,
    this.strokePattern = StrokePattern.solid,
    this.shapeKind,
    this.elementGroupId,
  })  : brushProfile = brushProfile ?? _defaultProfileForTool(toolType),
        points = List<StrokePoint>.unmodifiable(points),
        hasBakedWidths = points.isNotEmpty &&
            points.every(
              (StrokePoint p) =>
                  p.width != null && p.width!.isFinite && p.width! > 0,
            );

  factory Stroke.fromJson(Map<String, dynamic> json) {
    final toolType = _parseStrokeToolType(json['toolType'] as String?);
    final rawPoints = json['points'] as List<dynamic>? ?? const <dynamic>[];
    final rawGroupId = (json['elementGroupId'] as String?)?.trim();
    return Stroke(
      id: json['id'] as String,
      toolType: toolType,
      colorValue: (json['colorValue'] as num).toInt(),
      baseWidth: (json['baseWidth'] as num).toDouble(),
      opacity: (json['opacity'] as num?)?.toDouble() ?? 1.0,
      points: rawPoints
          .map((dynamic e) => StrokePoint.fromJson(e as Map<String, dynamic>))
          .toList(),
      brushProfile:
          _parseBrushProfile(json['brushProfile'] as String?, toolType),
      smoothing: (json['smoothing'] as num?)?.toDouble() ?? 0.0,
      pressureCurve: (json['pressureCurve'] as num?)?.toDouble() ?? 1.0,
      velocityTaper: (json['velocityTaper'] as num?)?.toDouble() ?? 0.0,
      tiltShading: (json['tiltShading'] as num?)?.toDouble() ?? 0.0,
      strokePattern: _parseStrokePattern(json['strokePattern'] as String?),
      shapeKind: _parseSnappedShapeKind(json['shapeKind'] as String?),
      elementGroupId:
          (rawGroupId == null || rawGroupId.isEmpty) ? null : rawGroupId,
    );
  }

  final String id;
  final StrokeToolType toolType;
  final int colorValue;
  final double baseWidth;
  final double opacity;
  final List<StrokePoint> points;
  final BrushProfile brushProfile;
  final double smoothing;
  final double pressureCurve;
  final double velocityTaper;
  final double tiltShading;
  final StrokePattern strokePattern;
  final SnappedShapeKind? shapeKind;
  final String? elementGroupId;
  /// True when every point carries an explicit baked outgoing segment width
  /// (produced by precision erasing so pieces are never re-smoothed or re-tapered).
  final bool hasBakedWidths;

  Stroke copyWith({
    String? id,
    StrokeToolType? toolType,
    int? colorValue,
    double? baseWidth,
    double? opacity,
    List<StrokePoint>? points,
    BrushProfile? brushProfile,
    double? smoothing,
    double? pressureCurve,
    double? velocityTaper,
    double? tiltShading,
    StrokePattern? strokePattern,
    SnappedShapeKind? shapeKind,
    bool clearShapeKind = false,
    String? elementGroupId,
    bool clearElementGroupId = false,
  }) {
    return Stroke(
      id: id ?? this.id,
      toolType: toolType ?? this.toolType,
      colorValue: colorValue ?? this.colorValue,
      baseWidth: baseWidth ?? this.baseWidth,
      opacity: opacity ?? this.opacity,
      points: points ?? this.points,
      brushProfile: brushProfile ?? this.brushProfile,
      smoothing: smoothing ?? this.smoothing,
      pressureCurve: pressureCurve ?? this.pressureCurve,
      velocityTaper: velocityTaper ?? this.velocityTaper,
      tiltShading: tiltShading ?? this.tiltShading,
      strokePattern: strokePattern ?? this.strokePattern,
      shapeKind: clearShapeKind ? null : (shapeKind ?? this.shapeKind),
      elementGroupId: clearElementGroupId
          ? null
          : (elementGroupId ?? this.elementGroupId),
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'toolType': toolType.name,
      'colorValue': colorValue,
      'baseWidth': baseWidth,
      'opacity': opacity,
      'points': points.map((StrokePoint p) => p.toJson()).toList(),
      'brushProfile': brushProfile.name,
      'smoothing': smoothing,
      'pressureCurve': pressureCurve,
      'velocityTaper': velocityTaper,
      'tiltShading': tiltShading,
      'strokePattern': strokePattern.name,
      if (shapeKind != null) 'shapeKind': shapeKind!.name,
      if (elementGroupId != null && elementGroupId!.isNotEmpty)
        'elementGroupId': elementGroupId,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is Stroke &&
        other.id == id &&
        other.toolType == toolType &&
        other.colorValue == colorValue &&
        other.baseWidth == baseWidth &&
        other.opacity == opacity &&
        other.brushProfile == brushProfile &&
        other.smoothing == smoothing &&
        other.pressureCurve == pressureCurve &&
        other.velocityTaper == velocityTaper &&
        other.tiltShading == tiltShading &&
        other.strokePattern == strokePattern &&
        other.shapeKind == shapeKind &&
        other.elementGroupId == elementGroupId &&
        listEquals(other.points, points);
  }

  @override
  int get hashCode => Object.hash(
        id,
        toolType,
        colorValue,
        baseWidth,
        opacity,
        brushProfile,
        smoothing,
        pressureCurve,
        velocityTaper,
        tiltShading,
        strokePattern,
        shapeKind,
        elementGroupId,
        Object.hashAll(points),
      );
}
