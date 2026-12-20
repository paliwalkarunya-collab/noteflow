import 'dart:ui' show Offset, Rect;

import 'package:flutter/foundation.dart';

enum TapePattern { solid, striped, dotted }

TapePattern _parseTapePattern(String? raw) {
  if (raw == null || raw.isEmpty) {
    return TapePattern.solid;
  }
  try {
    return TapePattern.values.byName(raw);
  } on ArgumentError {
    return TapePattern.solid;
  }
}

@immutable
class StudyTape {
  const StudyTape({
    required this.id,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.colorValue,
    this.pattern = TapePattern.solid,
    this.revealed = false,
  });

  factory StudyTape.fromJson(Map<String, dynamic> json) {
    return StudyTape(
      id: json['id'] as String,
      x: (json['x'] as num).toDouble(),
      y: (json['y'] as num).toDouble(),
      width: (json['width'] as num).toDouble(),
      height: (json['height'] as num).toDouble(),
      colorValue: (json['colorValue'] as num).toInt(),
      pattern: _parseTapePattern(json['pattern'] as String?),
      revealed: (json['revealed'] as bool?) ?? false,
    );
  }

  /// Muted study-friendly tape swatches matching the minimalist palette.
  static const List<int> defaultColors = <int>[
    0xFFE8D9B5, // Warm Sand
    0xFFC7DFD3, // Soft Sage
    0xFFC9D9EA, // Slate Mist
    0xFFEAD0D0, // Muted Rose
    0xFFD9D4E7, // Pale Lavender
    0xFFCFD4DA, // Cool Stone
  ];

  final String id;
  final double x;
  final double y;
  final double width;
  final double height;
  final int colorValue;
  final TapePattern pattern;
  final bool revealed;

  Rect get rect => Rect.fromLTWH(x, y, width, height);

  bool contains(Offset point, {double slop = 0.0}) {
    return rect.inflate(slop).contains(point);
  }

  StudyTape copyWith({
    String? id,
    double? x,
    double? y,
    double? width,
    double? height,
    int? colorValue,
    TapePattern? pattern,
    bool? revealed,
  }) {
    return StudyTape(
      id: id ?? this.id,
      x: x ?? this.x,
      y: y ?? this.y,
      width: width ?? this.width,
      height: height ?? this.height,
      colorValue: colorValue ?? this.colorValue,
      pattern: pattern ?? this.pattern,
      revealed: revealed ?? this.revealed,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'x': x,
      'y': y,
      'width': width,
      'height': height,
      'colorValue': colorValue,
      'pattern': pattern.name,
      'revealed': revealed,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is StudyTape &&
        other.id == id &&
        other.x == x &&
        other.y == y &&
        other.width == width &&
        other.height == height &&
        other.colorValue == colorValue &&
        other.pattern == pattern &&
        other.revealed == revealed;
  }

  @override
  int get hashCode => Object.hash(
        id,
        x,
        y,
        width,
        height,
        colorValue,
        pattern,
        revealed,
      );
}
