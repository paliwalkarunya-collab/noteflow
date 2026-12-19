import 'package:flutter/foundation.dart';

@immutable
class NoteFolder {
  const NoteFolder({
    required this.id,
    required this.name,
    this.parentId,
    this.colorValue = 0xFF2F5D8C,
    this.iconName = 'folder',
  });

  factory NoteFolder.fromJson(Map<String, dynamic> json) {
    return NoteFolder(
      id: json['id'] as String,
      name: json['name'] as String,
      parentId: json['parentId'] as String?,
      colorValue: (json['colorValue'] as num?)?.toInt() ?? 0xFF2F5D8C,
      iconName: json['iconName'] as String? ?? 'folder',
    );
  }

  final String id;
  final String name;
  final String? parentId;
  final int colorValue;
  final String iconName;

  NoteFolder copyWith({
    String? id,
    String? name,
    String? parentId,
    bool clearParentId = false,
    int? colorValue,
    String? iconName,
  }) {
    return NoteFolder(
      id: id ?? this.id,
      name: name ?? this.name,
      parentId: clearParentId ? null : (parentId ?? this.parentId),
      colorValue: colorValue ?? this.colorValue,
      iconName: iconName ?? this.iconName,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'name': name,
      'parentId': parentId,
      'colorValue': colorValue,
      'iconName': iconName,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is NoteFolder &&
        other.id == id &&
        other.name == name &&
        other.parentId == parentId &&
        other.colorValue == colorValue &&
        other.iconName == iconName;
  }

  @override
  int get hashCode => Object.hash(id, name, parentId, colorValue, iconName);
}
