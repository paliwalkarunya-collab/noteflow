import 'dart:ui' show Offset, Rect;

import 'package:flutter/foundation.dart';

@immutable
class PageImage {
  PageImage({
    required this.id,
    required this.imageRefId,
    required this.x,
    required this.y,
    required double width,
    required double height,
    double cropLeft = 0.0,
    double cropTop = 0.0,
    double cropRight = 1.0,
    double cropBottom = 1.0,
  })  : width = width < minSize ? minSize : width,
        height = height < minSize ? minSize : height,
        cropLeft = cropLeft.clamp(0.0, 0.92).toDouble(),
        cropTop = cropTop.clamp(0.0, 0.92).toDouble(),
        cropRight = cropRight
            .clamp((cropLeft.clamp(0.0, 0.92) + minCropSpan), 1.0)
            .toDouble(),
        cropBottom = cropBottom
            .clamp((cropTop.clamp(0.0, 0.92) + minCropSpan), 1.0)
            .toDouble();

  factory PageImage.fromJson(Map<String, dynamic> json) {
    return PageImage(
      id: json['id'] as String,
      imageRefId: json['imageRefId'] as String,
      x: (json['x'] as num).toDouble(),
      y: (json['y'] as num).toDouble(),
      width: (json['width'] as num).toDouble(),
      height: (json['height'] as num).toDouble(),
      cropLeft: (json['cropLeft'] as num?)?.toDouble() ?? 0.0,
      cropTop: (json['cropTop'] as num?)?.toDouble() ?? 0.0,
      cropRight: (json['cropRight'] as num?)?.toDouble() ?? 1.0,
      cropBottom: (json['cropBottom'] as num?)?.toDouble() ?? 1.0,
    );
  }

  static const double minSize = 36.0;
  static const double minCropSpan = 0.08;

  final String id;
  final String imageRefId;
  final double x;
  final double y;
  final double width;
  final double height;
  final double cropLeft;
  final double cropTop;
  final double cropRight;
  final double cropBottom;

  Rect get rect => Rect.fromLTWH(x, y, width, height);

  Rect get normalizedCropRect =>
      Rect.fromLTRB(cropLeft, cropTop, cropRight, cropBottom);

  bool contains(Offset point, {double slop = 4.0}) {
    return rect.inflate(slop).contains(point);
  }

  PageImage copyWith({
    String? id,
    String? imageRefId,
    double? x,
    double? y,
    double? width,
    double? height,
    double? cropLeft,
    double? cropTop,
    double? cropRight,
    double? cropBottom,
  }) {
    return PageImage(
      id: id ?? this.id,
      imageRefId: imageRefId ?? this.imageRefId,
      x: x ?? this.x,
      y: y ?? this.y,
      width: width ?? this.width,
      height: height ?? this.height,
      cropLeft: cropLeft ?? this.cropLeft,
      cropTop: cropTop ?? this.cropTop,
      cropRight: cropRight ?? this.cropRight,
      cropBottom: cropBottom ?? this.cropBottom,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'imageRefId': imageRefId,
      'x': x,
      'y': y,
      'width': width,
      'height': height,
      if (cropLeft != 0.0) 'cropLeft': cropLeft,
      if (cropTop != 0.0) 'cropTop': cropTop,
      if (cropRight != 1.0) 'cropRight': cropRight,
      if (cropBottom != 1.0) 'cropBottom': cropBottom,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is PageImage &&
        other.id == id &&
        other.imageRefId == imageRefId &&
        other.x == x &&
        other.y == y &&
        other.width == width &&
        other.height == height &&
        other.cropLeft == cropLeft &&
        other.cropTop == cropTop &&
        other.cropRight == cropRight &&
        other.cropBottom == cropBottom;
  }

  @override
  int get hashCode => Object.hash(
        id,
        imageRefId,
        x,
        y,
        width,
        height,
        cropLeft,
        cropTop,
        cropRight,
        cropBottom,
      );
}
