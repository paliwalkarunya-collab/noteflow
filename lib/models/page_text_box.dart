import 'dart:ui' show Offset, Rect;

import 'package:flutter/foundation.dart';

@immutable
class PageTextBox {
  PageTextBox({
    required this.id,
    required this.text,
    required this.x,
    required this.y,
    double width = 220.0,
    double fontSize = 16.0,
    this.colorValue = 0xFF1C1C1E,
    this.bold = false,
    this.italic = false,
  })  : width = width < minWidth ? minWidth : width,
        fontSize = fontSize.clamp(minFontSize, maxFontSize).toDouble();

  factory PageTextBox.fromJson(Map<String, dynamic> json) {
    return PageTextBox(
      id: json['id'] as String,
      text: (json['text'] as String?) ?? '',
      x: (json['x'] as num).toDouble(),
      y: (json['y'] as num).toDouble(),
      width: (json['width'] as num?)?.toDouble() ?? 220.0,
      fontSize: (json['fontSize'] as num?)?.toDouble() ?? 16.0,
      colorValue: (json['colorValue'] as num?)?.toInt() ?? 0xFF1C1C1E,
      bold: (json['bold'] as bool?) ?? false,
      italic: (json['italic'] as bool?) ?? false,
    );
  }

  static const double minWidth = 80.0;
  static const double minFontSize = 10.0;
  static const double maxFontSize = 48.0;

  final String id;
  final String text;
  final double x;
  final double y;
  final double width;
  final double fontSize;
  final int colorValue;
  final bool bold;
  final bool italic;

  double get estimatedHeight {
    final lines = text.isEmpty ? 1 : text.split('\n').length;
    final avgCharsPerLine = (width / (fontSize * 0.55)).clamp(8.0, 120.0);
    final wrappedLines = text.split('\n').fold<int>(0, (int acc, String line) {
      final count = (line.length / avgCharsPerLine).ceil();
      return acc + (count < 1 ? 1 : count);
    });
    final totalLines = wrappedLines > lines ? wrappedLines : lines;
    return (totalLines * fontSize * 1.4) + 16.0;
  }

  Rect get approximateBounds => Rect.fromLTWH(x, y, width, estimatedHeight);

  bool contains(Offset point, {double slop = 6.0}) {
    return approximateBounds.inflate(slop).contains(point);
  }

  PageTextBox copyWith({
    String? id,
    String? text,
    double? x,
    double? y,
    double? width,
    double? fontSize,
    int? colorValue,
    bool? bold,
    bool? italic,
  }) {
    return PageTextBox(
      id: id ?? this.id,
      text: text ?? this.text,
      x: x ?? this.x,
      y: y ?? this.y,
      width: width ?? this.width,
      fontSize: fontSize ?? this.fontSize,
      colorValue: colorValue ?? this.colorValue,
      bold: bold ?? this.bold,
      italic: italic ?? this.italic,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'text': text,
      'x': x,
      'y': y,
      'width': width,
      'fontSize': fontSize,
      'colorValue': colorValue,
      if (bold) 'bold': bold,
      if (italic) 'italic': italic,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is PageTextBox &&
        other.id == id &&
        other.text == text &&
        other.x == x &&
        other.y == y &&
        other.width == width &&
        other.fontSize == fontSize &&
        other.colorValue == colorValue &&
        other.bold == bold &&
        other.italic == italic;
  }

  @override
  int get hashCode => Object.hash(
        id,
        text,
        x,
        y,
        width,
        fontSize,
        colorValue,
        bold,
        italic,
      );
}
