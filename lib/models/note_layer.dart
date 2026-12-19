import 'package:flutter/foundation.dart';

import 'stroke.dart';

@immutable
class NoteLayer {
  NoteLayer({
    required this.id,
    required this.name,
    this.visible = true,
    this.locked = false,
    this.opacity = 1.0,
    List<Stroke> strokes = const <Stroke>[],
  }) : strokes = List<Stroke>.unmodifiable(strokes);

  factory NoteLayer.fromJson(Map<String, dynamic> json) {
    final rawStrokes = json['strokes'] as List<dynamic>? ?? const <dynamic>[];
    return NoteLayer(
      id: json['id'] as String,
      name: json['name'] as String,
      visible: json['visible'] as bool? ?? true,
      locked: json['locked'] as bool? ?? false,
      opacity: (json['opacity'] as num?)?.toDouble() ?? 1.0,
      strokes: rawStrokes
          .map((dynamic e) => Stroke.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }

  final String id;
  final String name;
  final bool visible;
  final bool locked;
  final double opacity;
  final List<Stroke> strokes;

  NoteLayer copyWith({
    String? id,
    String? name,
    bool? visible,
    bool? locked,
    double? opacity,
    List<Stroke>? strokes,
  }) {
    return NoteLayer(
      id: id ?? this.id,
      name: name ?? this.name,
      visible: visible ?? this.visible,
      locked: locked ?? this.locked,
      opacity: opacity ?? this.opacity,
      strokes: strokes ?? this.strokes,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'name': name,
      'visible': visible,
      'locked': locked,
      'opacity': opacity,
      'strokes': strokes.map((Stroke s) => s.toJson()).toList(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is NoteLayer &&
        other.id == id &&
        other.name == name &&
        other.visible == visible &&
        other.locked == locked &&
        other.opacity == opacity &&
        listEquals(other.strokes, strokes);
  }

  @override
  int get hashCode => Object.hash(
        id,
        name,
        visible,
        locked,
        opacity,
        Object.hashAll(strokes),
      );
}
