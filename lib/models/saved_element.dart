import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

import 'package:flutter/foundation.dart';

import 'page_text_box.dart';
import 'stroke.dart';

@immutable
class SavedElement {
  SavedElement({
    required this.id,
    required String name,
    String category = 'Custom',
    required double width,
    required double height,
    List<Stroke> strokes = const <Stroke>[],
    List<PageTextBox> textBoxes = const <PageTextBox>[],
  })  : name = name.trim().isEmpty ? 'Element' : name.trim(),
        category = category.trim().isEmpty ? 'Custom' : category.trim(),
        width = width < minDimension ? minDimension : width,
        height = height < minDimension ? minDimension : height,
        strokes = List<Stroke>.unmodifiable(strokes),
        textBoxes = List<PageTextBox>.unmodifiable(textBoxes);

  factory SavedElement.fromJson(Map<String, dynamic> json) {
    final rawStrokes = json['strokes'] as List<dynamic>? ?? const <dynamic>[];
    final rawTextBoxes =
        json['textBoxes'] as List<dynamic>? ?? const <dynamic>[];
    return SavedElement(
      id: json['id'] as String,
      name: (json['name'] as String?) ?? 'Element',
      category: (json['category'] as String?) ?? 'Custom',
      width: (json['width'] as num?)?.toDouble() ?? minDimension,
      height: (json['height'] as num?)?.toDouble() ?? minDimension,
      strokes: rawStrokes
          .map((dynamic e) => Stroke.fromJson(e as Map<String, dynamic>))
          .toList(),
      textBoxes: rawTextBoxes
          .map((dynamic e) => PageTextBox.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }

  /// Normalizes [strokes] and optional [textBoxes] so their combined bounding
  /// box sits cleanly at `(0, 0)` origin.
  factory SavedElement.fromSelection({
    required String id,
    required String name,
    String category = 'Custom',
    required List<Stroke> strokes,
    List<PageTextBox> textBoxes = const <PageTextBox>[],
  }) {
    final bounds = computeCombinedBounds(strokes, textBoxes);
    if (bounds == null) {
      return SavedElement(
        id: id,
        name: name,
        category: category,
        width: minDimension,
        height: minDimension,
        strokes: strokes,
        textBoxes: textBoxes,
      );
    }

    final dx = -bounds.left;
    final dy = -bounds.top;
    final normalizedStrokes = <Stroke>[
      for (final stroke in strokes)
        stroke.copyWith(
          clearElementGroupId: true,
          points: <StrokePoint>[
            for (final p in stroke.points) p.copyWith(x: p.x + dx, y: p.y + dy),
          ],
        ),
    ];
    final normalizedBoxes = <PageTextBox>[
      for (final box in textBoxes) box.copyWith(x: box.x + dx, y: box.y + dy),
    ];

    return SavedElement(
      id: id,
      name: name,
      category: category,
      width: math.max(minDimension, bounds.width),
      height: math.max(minDimension, bounds.height),
      strokes: normalizedStrokes,
      textBoxes: normalizedBoxes,
    );
  }

  static const double minDimension = 16.0;

  final String id;
  final String name;
  final String category;
  final double width;
  final double height;
  final List<Stroke> strokes;
  final List<PageTextBox> textBoxes;

  static Rect? computeCombinedBounds(
    Iterable<Stroke> strokes, [
    Iterable<PageTextBox> textBoxes = const <PageTextBox>[],
  ]) {
    var initialized = false;
    var minX = 0.0;
    var minY = 0.0;
    var maxX = 0.0;
    var maxY = 0.0;

    void includeRect(double left, double top, double right, double bottom) {
      if (!initialized) {
        minX = left;
        minY = top;
        maxX = right;
        maxY = bottom;
        initialized = true;
      } else {
        if (left < minX) minX = left;
        if (top < minY) minY = top;
        if (right > maxX) maxX = right;
        if (bottom > maxY) maxY = bottom;
      }
    }

    for (final stroke in strokes) {
      final pad = math.max(stroke.baseWidth * 0.5, 2.0);
      for (final p in stroke.points) {
        includeRect(p.x - pad, p.y - pad, p.x + pad, p.y + pad);
      }
      if (stroke.shapeKind == SnappedShapeKind.arrow &&
          stroke.points.length >= 2) {
        final a = Offset(stroke.points.first.x, stroke.points.first.y);
        final b = Offset(stroke.points.last.x, stroke.points.last.y);
        final dir = b - a;
        if (dir.distance > 1e-4) {
          final unit = dir / dir.distance;
          final headLen = (stroke.baseWidth * 3.5).clamp(10.0, 28.0);
          const angle = 0.45;
          final cosA = math.cos(angle);
          final sinA = math.sin(angle);
          final leftWing = Offset(
            b.dx - headLen * (unit.dx * cosA - unit.dy * sinA),
            b.dy - headLen * (unit.dx * sinA + unit.dy * cosA),
          );
          final rightWing = Offset(
            b.dx - headLen * (unit.dx * cosA + unit.dy * sinA),
            b.dy - headLen * (-unit.dx * sinA + unit.dy * cosA),
          );
          includeRect(
            leftWing.dx - pad,
            leftWing.dy - pad,
            leftWing.dx + pad,
            leftWing.dy + pad,
          );
          includeRect(
            rightWing.dx - pad,
            rightWing.dy - pad,
            rightWing.dx + pad,
            rightWing.dy + pad,
          );
        }
      }
    }

    for (final box in textBoxes) {
      final b = box.approximateBounds;
      includeRect(b.left, b.top, b.right, b.bottom);
    }

    if (!initialized) {
      return null;
    }
    if (maxX - minX < minDimension) {
      final cx = (minX + maxX) * 0.5;
      minX = cx - minDimension * 0.5;
      maxX = cx + minDimension * 0.5;
    }
    if (maxY - minY < minDimension) {
      final cy = (minY + maxY) * 0.5;
      minY = cy - minDimension * 0.5;
      maxY = cy + minDimension * 0.5;
    }
    return Rect.fromLTRB(minX, minY, maxX, maxY);
  }

  SavedElement copyWith({
    String? id,
    String? name,
    String? category,
    double? width,
    double? height,
    List<Stroke>? strokes,
    List<PageTextBox>? textBoxes,
  }) {
    return SavedElement(
      id: id ?? this.id,
      name: name ?? this.name,
      category: category ?? this.category,
      width: width ?? this.width,
      height: height ?? this.height,
      strokes: strokes ?? this.strokes,
      textBoxes: textBoxes ?? this.textBoxes,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'name': name,
      'category': category,
      'width': width,
      'height': height,
      'strokes': strokes.map((Stroke s) => s.toJson()).toList(),
      if (textBoxes.isNotEmpty)
        'textBoxes': textBoxes.map((PageTextBox b) => b.toJson()).toList(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is SavedElement &&
        other.id == id &&
        other.name == name &&
        other.category == category &&
        other.width == width &&
        other.height == height &&
        listEquals(other.strokes, strokes) &&
        listEquals(other.textBoxes, textBoxes);
  }

  @override
  int get hashCode => Object.hash(
        id,
        name,
        category,
        width,
        height,
        Object.hashAll(strokes),
        Object.hashAll(textBoxes),
      );

  static Stroke _lineStroke(
    String id,
    Offset a,
    Offset b, {
    int colorValue = 0xFF1C1C1E,
    double width = 2.4,
    SnappedShapeKind? shapeKind = SnappedShapeKind.line,
  }) {
    return Stroke(
      id: id,
      toolType: StrokeToolType.pen,
      colorValue: colorValue,
      baseWidth: width,
      brushProfile: BrushProfile.ballpoint,
      points: <StrokePoint>[
        StrokePoint(x: a.dx, y: a.dy, pressure: 0.6, timestampMs: 0),
        StrokePoint(x: b.dx, y: b.dy, pressure: 0.6, timestampMs: 10),
      ],
      shapeKind: shapeKind,
    );
  }

  static Stroke _rectStroke(
    String id,
    Rect rect, {
    int colorValue = 0xFF2F5D8C,
    double width = 2.4,
  }) {
    return Stroke(
      id: id,
      toolType: StrokeToolType.pen,
      colorValue: colorValue,
      baseWidth: width,
      brushProfile: BrushProfile.ballpoint,
      shapeKind: SnappedShapeKind.rectangle,
      points: <StrokePoint>[
        StrokePoint(x: rect.left, y: rect.top, pressure: 0.6, timestampMs: 0),
        StrokePoint(x: rect.right, y: rect.top, pressure: 0.6, timestampMs: 5),
        StrokePoint(
          x: rect.right,
          y: rect.bottom,
          pressure: 0.6,
          timestampMs: 10,
        ),
        StrokePoint(
          x: rect.left,
          y: rect.bottom,
          pressure: 0.6,
          timestampMs: 15,
        ),
        StrokePoint(x: rect.left, y: rect.top, pressure: 0.6, timestampMs: 20),
      ],
    );
  }

  static Stroke _circleStroke(
    String id,
    Offset center,
    double radius, {
    int colorValue = 0xFF2F5D8C,
    double width = 2.2,
  }) {
    const steps = 16;
    final pts = <StrokePoint>[
      for (var i = 0; i <= steps; i++)
        () {
          final theta = (i / steps) * math.pi * 2.0;
          return StrokePoint(
            x: center.dx + radius * math.cos(theta),
            y: center.dy + radius * math.sin(theta),
            pressure: 0.6,
            timestampMs: i * 4,
          );
        }(),
    ];
    return Stroke(
      id: id,
      toolType: StrokeToolType.pen,
      colorValue: colorValue,
      baseWidth: width,
      brushProfile: BrushProfile.ballpoint,
      shapeKind: SnappedShapeKind.ellipse,
      points: pts,
    );
  }

  static final List<SavedElement> starterElements = List<SavedElement>.unmodifiable(
    <SavedElement>[
      // 1. Coordinate Axes
      SavedElement.fromSelection(
        id: 'starter-coordinate-axes',
        name: 'Coordinate Axes',
        category: 'Math',
        strokes: <Stroke>[
          _lineStroke(
            'ax-y',
            const Offset(70, 134),
            const Offset(70, 12),
            shapeKind: SnappedShapeKind.arrow,
          ),
          _lineStroke(
            'ax-x',
            const Offset(10, 74),
            const Offset(134, 74),
            shapeKind: SnappedShapeKind.arrow,
          ),
          _lineStroke('ax-tx1', const Offset(40, 70), const Offset(40, 78), width: 1.8),
          _lineStroke('ax-tx2', const Offset(100, 70), const Offset(100, 78), width: 1.8),
          _lineStroke('ax-ty1', const Offset(66, 44), const Offset(74, 44), width: 1.8),
          _lineStroke('ax-ty2', const Offset(66, 104), const Offset(74, 104), width: 1.8),
        ],
      ),
      // 2. Callout Box
      SavedElement.fromSelection(
        id: 'starter-callout-box',
        name: 'Callout Box',
        category: 'Diagrams',
        strokes: <Stroke>[
          _rectStroke(
            'cb-frame',
            const Rect.fromLTWH(8, 8, 152, 84),
            colorValue: 0xFF2F5D8C,
          ),
          _lineStroke(
            'cb-header',
            const Offset(18, 32),
            const Offset(148, 32),
            colorValue: 0xFF2F5D8C,
            width: 1.8,
          ),
          _lineStroke(
            'cb-accent',
            const Offset(18, 18),
            const Offset(68, 18),
            colorValue: 0xFFD97706,
            width: 3.5,
          ),
        ],
      ),
      // 3. Flow Arrow Block
      SavedElement.fromSelection(
        id: 'starter-flow-arrow',
        name: 'Flow Arrow Block',
        category: 'Diagrams',
        strokes: <Stroke>[
          _rectStroke(
            'fa-left',
            const Rect.fromLTWH(6, 10, 56, 42),
            colorValue: 0xFF1C1C1E,
          ),
          _lineStroke(
            'fa-arrow',
            const Offset(68, 31),
            const Offset(112, 31),
            colorValue: 0xFF2F5D8C,
            width: 2.6,
            shapeKind: SnappedShapeKind.arrow,
          ),
          _rectStroke(
            'fa-right',
            const Rect.fromLTWH(118, 10, 56, 42),
            colorValue: 0xFF2E7D5B,
          ),
        ],
      ),
      // 4. Neural Node Diagram
      SavedElement.fromSelection(
        id: 'starter-neural-node',
        name: 'Neural Node Diagram',
        category: 'STEM',
        strokes: <Stroke>[
          // Edges input -> hidden
          _lineStroke('nn-e1', const Offset(30, 32), const Offset(80, 22), width: 1.5, colorValue: 0xFF636366),
          _lineStroke('nn-e2', const Offset(30, 32), const Offset(80, 60), width: 1.5, colorValue: 0xFF636366),
          _lineStroke('nn-e3', const Offset(30, 32), const Offset(80, 98), width: 1.5, colorValue: 0xFF636366),
          _lineStroke('nn-e4', const Offset(30, 88), const Offset(80, 22), width: 1.5, colorValue: 0xFF636366),
          _lineStroke('nn-e5', const Offset(30, 88), const Offset(80, 60), width: 1.5, colorValue: 0xFF636366),
          _lineStroke('nn-e6', const Offset(30, 88), const Offset(80, 98), width: 1.5, colorValue: 0xFF636366),
          // Edges hidden -> output
          _lineStroke('nn-o1', const Offset(104, 22), const Offset(136, 60), width: 1.5, colorValue: 0xFF636366),
          _lineStroke('nn-o2', const Offset(104, 60), const Offset(136, 60), width: 1.5, colorValue: 0xFF636366),
          _lineStroke('nn-o3', const Offset(104, 98), const Offset(136, 60), width: 1.5, colorValue: 0xFF636366),
          // Input nodes
          _circleStroke('nn-i1', const Offset(18, 32), 12, colorValue: 0xFF2F5D8C),
          _circleStroke('nn-i2', const Offset(18, 88), 12, colorValue: 0xFF2F5D8C),
          // Hidden nodes
          _circleStroke('nn-h1', const Offset(92, 22), 12, colorValue: 0xFF6B4C9A),
          _circleStroke('nn-h2', const Offset(92, 60), 12, colorValue: 0xFF6B4C9A),
          _circleStroke('nn-h3', const Offset(92, 98), 12, colorValue: 0xFF6B4C9A),
          // Output node
          _circleStroke('nn-out', const Offset(148, 60), 12, colorValue: 0xFF2E7D5B),
        ],
      ),
    ],
  );
}
