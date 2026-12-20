import 'package:flutter/foundation.dart';

import 'stroke.dart';

StrokeToolType _parsePresetToolType(String? raw) {
  if (raw == 'highlighter') {
    return StrokeToolType.highlighter;
  }
  return StrokeToolType.pen;
}

BrushProfile _parsePresetBrushProfile(String? raw, StrokeToolType toolType) {
  final fallback = toolType == StrokeToolType.highlighter
      ? BrushProfile.highlighter
      : BrushProfile.ballpoint;
  if (raw == null || raw.isEmpty) {
    return fallback;
  }
  try {
    final parsed = BrushProfile.values.byName(raw);
    if (toolType == StrokeToolType.highlighter) {
      return BrushProfile.highlighter;
    }
    return parsed == BrushProfile.highlighter ? BrushProfile.ballpoint : parsed;
  } on ArgumentError {
    return fallback;
  }
}

StrokePattern _parsePresetStrokePattern(String? raw) {
  if (raw == null || raw.isEmpty) {
    return StrokePattern.solid;
  }
  try {
    return StrokePattern.values.byName(raw);
  } on ArgumentError {
    return StrokePattern.solid;
  }
}

@immutable
class BrushPreset {
  const BrushPreset({
    required this.id,
    required this.name,
    required this.toolType,
    required this.brushProfile,
    required this.colorValue,
    required this.baseWidth,
    this.opacity = 1.0,
    this.smoothing = 0.25,
    this.pressureCurve = 1.0,
    this.velocityTaper = 0.0,
    this.tiltShading = 0.0,
    this.strokePattern = StrokePattern.solid,
  });

  factory BrushPreset.fromJson(Map<String, dynamic> json) {
    final toolType = _parsePresetToolType(json['toolType'] as String?);
    final rawName = (json['name'] as String?)?.trim() ?? '';
    return BrushPreset(
      id: json['id'] as String,
      name: rawName.isEmpty ? 'Brush Preset' : rawName,
      toolType: toolType,
      brushProfile:
          _parsePresetBrushProfile(json['brushProfile'] as String?, toolType),
      colorValue: (json['colorValue'] as num?)?.toInt() ?? 0xFF1C1C1E,
      baseWidth: ((json['baseWidth'] as num?)?.toDouble() ??
              (toolType == StrokeToolType.highlighter ? 14.0 : 3.0))
          .clamp(1.0, 40.0)
          .toDouble(),
      opacity: ((json['opacity'] as num?)?.toDouble() ??
              (toolType == StrokeToolType.highlighter ? 0.35 : 1.0))
          .clamp(0.15, 1.0)
          .toDouble(),
      smoothing: ((json['smoothing'] as num?)?.toDouble() ?? 0.25)
          .clamp(0.0, 1.0)
          .toDouble(),
      pressureCurve: ((json['pressureCurve'] as num?)?.toDouble() ?? 1.0)
          .clamp(0.3, 2.5)
          .toDouble(),
      velocityTaper: ((json['velocityTaper'] as num?)?.toDouble() ?? 0.0)
          .clamp(0.0, 1.0)
          .toDouble(),
      tiltShading: ((json['tiltShading'] as num?)?.toDouble() ?? 0.0)
          .clamp(0.0, 1.0)
          .toDouble(),
      strokePattern: _parsePresetStrokePattern(json['strokePattern'] as String?),
    );
  }

  static const List<BrushPreset> defaultPresets = <BrushPreset>[
    BrushPreset(
      id: 'preset-fine-ballpoint',
      name: 'Fine Ballpoint',
      toolType: StrokeToolType.pen,
      brushProfile: BrushProfile.ballpoint,
      colorValue: 0xFF1C1C1E,
      baseWidth: 2.0,
      opacity: 1.0,
      smoothing: 0.25,
      pressureCurve: 1.4,
      velocityTaper: 0.08,
      tiltShading: 0.0,
      strokePattern: StrokePattern.solid,
    ),
    BrushPreset(
      id: 'preset-calligraphy-fountain',
      name: 'Calligraphy Fountain',
      toolType: StrokeToolType.pen,
      brushProfile: BrushProfile.fountain,
      colorValue: 0xFF2F5D8C,
      baseWidth: 4.5,
      opacity: 1.0,
      smoothing: 0.45,
      pressureCurve: 0.85,
      velocityTaper: 0.65,
      tiltShading: 0.55,
      strokePattern: StrokePattern.solid,
    ),
    BrushPreset(
      id: 'preset-soft-yellow-highlighter',
      name: 'Soft Yellow Highlighter',
      toolType: StrokeToolType.highlighter,
      brushProfile: BrushProfile.highlighter,
      colorValue: 0xFFEAB308,
      baseWidth: 16.0,
      opacity: 0.35,
      smoothing: 0.55,
      pressureCurve: 1.0,
      velocityTaper: 0.0,
      tiltShading: 0.0,
      strokePattern: StrokePattern.solid,
    ),
    BrushPreset(
      id: 'preset-accent-red',
      name: 'Accent Red',
      toolType: StrokeToolType.pen,
      brushProfile: BrushProfile.ballpoint,
      colorValue: 0xFFC93B32,
      baseWidth: 3.0,
      opacity: 1.0,
      smoothing: 0.30,
      pressureCurve: 1.2,
      velocityTaper: 0.15,
      tiltShading: 0.0,
      strokePattern: StrokePattern.solid,
    ),
  ];

  final String id;
  final String name;
  final StrokeToolType toolType;
  final BrushProfile brushProfile;
  final int colorValue;
  final double baseWidth;
  final double opacity;
  final double smoothing;
  final double pressureCurve;
  final double velocityTaper;
  final double tiltShading;
  final StrokePattern strokePattern;

  BrushPreset copyWith({
    String? id,
    String? name,
    StrokeToolType? toolType,
    BrushProfile? brushProfile,
    int? colorValue,
    double? baseWidth,
    double? opacity,
    double? smoothing,
    double? pressureCurve,
    double? velocityTaper,
    double? tiltShading,
    StrokePattern? strokePattern,
  }) {
    final nextTool = toolType ?? this.toolType;
    final safeTool = nextTool == StrokeToolType.highlighter
        ? StrokeToolType.highlighter
        : StrokeToolType.pen;
    final rawProfile = brushProfile ?? this.brushProfile;
    final safeProfile = safeTool == StrokeToolType.highlighter
        ? BrushProfile.highlighter
        : (rawProfile == BrushProfile.highlighter
            ? BrushProfile.ballpoint
            : rawProfile);
    return BrushPreset(
      id: id ?? this.id,
      name: name ?? this.name,
      toolType: safeTool,
      brushProfile: safeProfile,
      colorValue: colorValue ?? this.colorValue,
      baseWidth: (baseWidth ?? this.baseWidth).clamp(1.0, 40.0).toDouble(),
      opacity: (opacity ?? this.opacity).clamp(0.15, 1.0).toDouble(),
      smoothing: (smoothing ?? this.smoothing).clamp(0.0, 1.0).toDouble(),
      pressureCurve:
          (pressureCurve ?? this.pressureCurve).clamp(0.3, 2.5).toDouble(),
      velocityTaper:
          (velocityTaper ?? this.velocityTaper).clamp(0.0, 1.0).toDouble(),
      tiltShading: (tiltShading ?? this.tiltShading).clamp(0.0, 1.0).toDouble(),
      strokePattern: strokePattern ?? this.strokePattern,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'name': name,
      'toolType': toolType.name,
      'brushProfile': brushProfile.name,
      'colorValue': colorValue,
      'baseWidth': baseWidth,
      'opacity': opacity,
      'smoothing': smoothing,
      'pressureCurve': pressureCurve,
      'velocityTaper': velocityTaper,
      'tiltShading': tiltShading,
      'strokePattern': strokePattern.name,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is BrushPreset &&
        other.id == id &&
        other.name == name &&
        other.toolType == toolType &&
        other.brushProfile == brushProfile &&
        other.colorValue == colorValue &&
        other.baseWidth == baseWidth &&
        other.opacity == opacity &&
        other.smoothing == smoothing &&
        other.pressureCurve == pressureCurve &&
        other.velocityTaper == velocityTaper &&
        other.tiltShading == tiltShading &&
        other.strokePattern == strokePattern;
  }

  @override
  int get hashCode => Object.hash(
        id,
        name,
        toolType,
        brushProfile,
        colorValue,
        baseWidth,
        opacity,
        smoothing,
        pressureCurve,
        velocityTaper,
        tiltShading,
        strokePattern,
      );
}
