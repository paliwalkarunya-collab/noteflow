import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart'
    show GestureDisposition, OneSequenceGestureRecognizer;
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme_tokens.dart';
import '../../../models/page_image.dart';

enum CropAspectPreset {
  free('Free', null),
  square('1:1', 1.0),
  ratio4x3('4:3', 4.0 / 3.0),
  ratio16x9('16:9', 16.0 / 9.0);

  const CropAspectPreset(this.label, this.aspectRatio);

  final String label;
  final double? aspectRatio;
}

enum CropDragTarget {
  none,
  move,
  topLeft,
  topRight,
  bottomLeft,
  bottomRight,
  top,
  bottom,
  left,
  right,
}

const double kCropHandleMinScreenHitSize = 44.0;
const double kCropOverlayMinScreenPadding = 24.0;
const double _kEdgeHandleMinScreenSpan = 66.0;

/// Computes a clamped normalized `[0..1]` crop rectangle preserving
/// [aspectRatio] (displayed width / height) for an image of pixel dimensions
/// [imagePixelSize]. When [aspectRatio] is null, [current] is only clamped.
Rect computeAspectLockedCropRect({
  required Rect current,
  required double? aspectRatio,
  required Size imagePixelSize,
}) {
  const minSpan = PageImage.minCropSpan;
  var left = current.left.clamp(0.0, 1.0 - minSpan).toDouble();
  var top = current.top.clamp(0.0, 1.0 - minSpan).toDouble();
  var right = current.right.clamp(left + minSpan, 1.0).toDouble();
  var bottom = current.bottom.clamp(top + minSpan, 1.0).toDouble();

  if (aspectRatio == null ||
      aspectRatio <= 0 ||
      imagePixelSize.width <= 0 ||
      imagePixelSize.height <= 0) {
    return Rect.fromLTRB(left, top, right, bottom);
  }

  final imageRatio = imagePixelSize.width / imagePixelSize.height;
  // Normalized height/width ratio = imageRatio / aspectRatio.
  final normSpanW = (right - left).clamp(minSpan, 1.0);
  var normSpanH = (normSpanW * imageRatio / aspectRatio).clamp(minSpan, 1.0);
  var adjustedW = normSpanH * aspectRatio / imageRatio;

  if (adjustedW > 1.0) {
    adjustedW = 1.0;
    normSpanH = (adjustedW * imageRatio / aspectRatio).clamp(minSpan, 1.0);
  }
  if (adjustedW < minSpan) {
    adjustedW = minSpan;
    normSpanH = (adjustedW * imageRatio / aspectRatio).clamp(minSpan, 1.0);
  }

  final cx = ((left + right) / 2).clamp(adjustedW / 2, 1.0 - adjustedW / 2);
  final cy = ((top + bottom) / 2).clamp(normSpanH / 2, 1.0 - normSpanH / 2);
  left = (cx - adjustedW / 2).clamp(0.0, 1.0 - adjustedW);
  top = (cy - normSpanH / 2).clamp(0.0, 1.0 - normSpanH);
  right = (left + adjustedW).clamp(minSpan, 1.0);
  bottom = (top + normSpanH).clamp(minSpan, 1.0);
  return Rect.fromLTRB(left, top, right, bottom);
}

Future<Size?> decodeImagePixelSize(Uint8List bytes) async {
  ui.Codec? codec;
  ui.Image? image;
  try {
    codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    image = frame.image;
    return Size(image.width.toDouble(), image.height.toDouble());
  } catch (_) {
    return null;
  } finally {
    image?.dispose();
    codec?.dispose();
  }
}

Future<Rect?> showImageCropDialog(
  BuildContext context, {
  required Uint8List imageBytes,
  Rect initialCrop = const Rect.fromLTRB(0, 0, 1, 1),
  Size? knownPixelSize,
}) async {
  final pixelSize =
      knownPixelSize ?? await decodeImagePixelSize(imageBytes) ?? const Size(4, 3);
  if (!context.mounted) {
    return null;
  }
  return showDialog<Rect>(
    context: context,
    builder: (BuildContext dialogContext) {
      return _ImageCropDialog(
        imageBytes: imageBytes,
        pixelSize: pixelSize,
        initialCrop: initialCrop,
      );
    },
  );
}

Rect _rectForNormalizedCrop(Rect crop, Size imageSize, double padX, double padY) {
  return Rect.fromLTRB(
    padX + crop.left * imageSize.width,
    padY + crop.top * imageSize.height,
    padX + crop.right * imageSize.width,
    padY + crop.bottom * imageSize.height,
  );
}

List<({CropDragTarget target, Offset pos, bool isCorner})> _activeHandlesForRect(
  Rect cropRect,
  double zoomScale,
) {
  final screenW = cropRect.width * zoomScale;
  final screenH = cropRect.height * zoomScale;
  final showHorizEdges = screenW >= _kEdgeHandleMinScreenSpan;
  final showVertEdges = screenH >= _kEdgeHandleMinScreenSpan;

  return <({CropDragTarget target, Offset pos, bool isCorner})>[
    (target: CropDragTarget.topLeft, pos: cropRect.topLeft, isCorner: true),
    (target: CropDragTarget.topRight, pos: cropRect.topRight, isCorner: true),
    (
      target: CropDragTarget.bottomLeft,
      pos: cropRect.bottomLeft,
      isCorner: true,
    ),
    (
      target: CropDragTarget.bottomRight,
      pos: cropRect.bottomRight,
      isCorner: true,
    ),
    if (showHorizEdges) ...<({CropDragTarget target, Offset pos, bool isCorner})>[
      (target: CropDragTarget.top, pos: cropRect.topCenter, isCorner: false),
      (
        target: CropDragTarget.bottom,
        pos: cropRect.bottomCenter,
        isCorner: false,
      ),
    ],
    if (showVertEdges) ...<({CropDragTarget target, Offset pos, bool isCorner})>[
      (target: CropDragTarget.left, pos: cropRect.centerLeft, isCorner: false),
      (
        target: CropDragTarget.right,
        pos: cropRect.centerRight,
        isCorner: false,
      ),
    ],
  ];
}

CropDragTarget _hitTestCropTarget({
  required Offset localInPadded,
  required Rect cropRect,
  required double zoomScale,
}) {
  final safeScale = math.max(0.25, zoomScale);
  final halfHit = (kCropHandleMinScreenHitSize * 0.5) / safeScale;

  CropDragTarget? bestTarget;
  var bestScore = double.infinity;
  for (final handle in _activeHandlesForRect(cropRect, safeScale)) {
    final dx = (localInPadded.dx - handle.pos.dx).abs();
    final dy = (localInPadded.dy - handle.pos.dy).abs();
    if (dx > halfHit || dy > halfHit) {
      continue;
    }
    final distSq = dx * dx + dy * dy;
    final score = handle.isCorner ? distSq : distSq + 1e-3;
    if (score < bestScore) {
      bestScore = score;
      bestTarget = handle.target;
    }
  }
  if (bestTarget != null) {
    return bestTarget;
  }
  if (cropRect.contains(localInPadded)) {
    return CropDragTarget.move;
  }
  return CropDragTarget.none;
}

Rect _applyCropDragFromStart({
  required CropDragTarget target,
  required Rect startCrop,
  required Offset startLocalInImage,
  required Offset currentLocalInImage,
  required Size imageSize,
  required Size imagePixelSize,
  required double? aspectRatio,
}) {
  if (target == CropDragTarget.none ||
      imageSize.width <= 0 ||
      imageSize.height <= 0) {
    return startCrop;
  }
  const minSpan = PageImage.minCropSpan;
  final dx = (currentLocalInImage.dx - startLocalInImage.dx) / imageSize.width;
  final dy = (currentLocalInImage.dy - startLocalInImage.dy) / imageSize.height;

  if (target == CropDragTarget.move) {
    final w = startCrop.width;
    final h = startCrop.height;
    final left = (startCrop.left + dx).clamp(0.0, 1.0 - w).toDouble();
    final top = (startCrop.top + dy).clamp(0.0, 1.0 - h).toDouble();
    return Rect.fromLTWH(left, top, w, h);
  }

  var left = startCrop.left;
  var top = startCrop.top;
  var right = startCrop.right;
  var bottom = startCrop.bottom;

  switch (target) {
    case CropDragTarget.none:
    case CropDragTarget.move:
      return startCrop;
    case CropDragTarget.topLeft:
      left = (left + dx).clamp(0.0, right - minSpan).toDouble();
      top = (top + dy).clamp(0.0, bottom - minSpan).toDouble();
    case CropDragTarget.topRight:
      right = (right + dx).clamp(left + minSpan, 1.0).toDouble();
      top = (top + dy).clamp(0.0, bottom - minSpan).toDouble();
    case CropDragTarget.bottomLeft:
      left = (left + dx).clamp(0.0, right - minSpan).toDouble();
      bottom = (bottom + dy).clamp(top + minSpan, 1.0).toDouble();
    case CropDragTarget.bottomRight:
      right = (right + dx).clamp(left + minSpan, 1.0).toDouble();
      bottom = (bottom + dy).clamp(top + minSpan, 1.0).toDouble();
    case CropDragTarget.top:
      top = (top + dy).clamp(0.0, bottom - minSpan).toDouble();
    case CropDragTarget.bottom:
      bottom = (bottom + dy).clamp(top + minSpan, 1.0).toDouble();
    case CropDragTarget.left:
      left = (left + dx).clamp(0.0, right - minSpan).toDouble();
    case CropDragTarget.right:
      right = (right + dx).clamp(left + minSpan, 1.0).toDouble();
  }

  if (aspectRatio == null ||
      aspectRatio <= 0 ||
      imagePixelSize.width <= 0 ||
      imagePixelSize.height <= 0) {
    return Rect.fromLTRB(left, top, right, bottom);
  }

  // Keep the opposite corner/edge anchored while preserving aspect ratio.
  final imageRatio = imagePixelSize.width / imagePixelSize.height;
  final normHPerW = imageRatio / aspectRatio;

  Rect fitCorner({required bool isLeft, required bool isTop}) {
    final anchorX = isLeft ? startCrop.right : startCrop.left;
    final anchorY = isTop ? startCrop.bottom : startCrop.top;
    final maxW = isLeft ? startCrop.right : (1.0 - startCrop.left);
    final maxH = isTop ? startCrop.bottom : (1.0 - startCrop.top);
    final safeMaxW = math.max(minSpan, maxW);
    final safeMaxH = math.max(minSpan, maxH);
    final rawW = (isLeft ? (startCrop.right - left) : (right - startCrop.left))
        .clamp(minSpan, safeMaxW)
        .toDouble();
    final rawH = (isTop ? (startCrop.bottom - top) : (bottom - startCrop.top))
        .clamp(minSpan, safeMaxH)
        .toDouble();
    // Drive size from whichever axis moved farther so vertical corner drags respond smoothly.
    final deltaW = (rawW - startCrop.width).abs();
    final deltaHInW = (rawH - startCrop.height).abs() / normHPerW;
    var w = (deltaHInW > deltaW ? (rawH / normHPerW) : rawW)
        .clamp(minSpan, safeMaxW)
        .toDouble();
    var h = (w * normHPerW).clamp(minSpan, safeMaxH).toDouble();
    w = (h / normHPerW).clamp(minSpan, safeMaxW).toDouble();
    h = (w * normHPerW).clamp(minSpan, safeMaxH).toDouble();
    return Rect.fromLTRB(
      isLeft ? anchorX - w : anchorX,
      isTop ? anchorY - h : anchorY,
      isLeft ? anchorX : anchorX + w,
      isTop ? anchorY : anchorY + h,
    );
  }

  switch (target) {
    case CropDragTarget.topLeft:
      return fitCorner(isLeft: true, isTop: true);
    case CropDragTarget.topRight:
      return fitCorner(isLeft: false, isTop: true);
    case CropDragTarget.bottomLeft:
      return fitCorner(isLeft: true, isTop: false);
    case CropDragTarget.bottomRight:
      return fitCorner(isLeft: false, isTop: false);
    case CropDragTarget.top:
    case CropDragTarget.bottom:
      final isTop = target == CropDragTarget.top;
      final maxH = isTop ? startCrop.bottom : (1.0 - startCrop.top);
      var h = (isTop ? (startCrop.bottom - top) : (bottom - startCrop.top))
          .clamp(minSpan, math.max(minSpan, maxH))
          .toDouble();
      final w = (h / normHPerW).clamp(minSpan, 1.0).toDouble();
      h = (w * normHPerW).clamp(minSpan, math.max(minSpan, maxH)).toDouble();
      final cx = (startCrop.left + startCrop.right) * 0.5;
      final nextL = (cx - w * 0.5).clamp(0.0, 1.0 - w).toDouble();
      return isTop
          ? Rect.fromLTRB(nextL, startCrop.bottom - h, nextL + w, startCrop.bottom)
          : Rect.fromLTRB(nextL, startCrop.top, nextL + w, startCrop.top + h);
    case CropDragTarget.left:
    case CropDragTarget.right:
      final isLeft = target == CropDragTarget.left;
      final maxW = isLeft ? startCrop.right : (1.0 - startCrop.left);
      var w = (isLeft ? (startCrop.right - left) : (right - startCrop.left))
          .clamp(minSpan, math.max(minSpan, maxW))
          .toDouble();
      final h = (w * normHPerW).clamp(minSpan, 1.0).toDouble();
      w = (h / normHPerW).clamp(minSpan, math.max(minSpan, maxW)).toDouble();
      final cy = (startCrop.top + startCrop.bottom) * 0.5;
      final nextT = (cy - h * 0.5).clamp(0.0, 1.0 - h).toDouble();
      return isLeft
          ? Rect.fromLTRB(startCrop.right - w, nextT, startCrop.right, nextT + h)
          : Rect.fromLTRB(startCrop.left, nextT, startCrop.left + w, nextT + h);
    case CropDragTarget.none:
    case CropDragTarget.move:
      return startCrop;
  }
}

/// Eager single-pointer gesture recognizer that claims crop handles and the crop
/// rect immediately on `PointerDown` with zero touch-slop delay across touch,
/// stylus, and mouse.
class _ImmediateCropDragRecognizer extends OneSequenceGestureRecognizer {
  _ImmediateCropDragRecognizer();

  bool Function(PointerDownEvent event)? shouldClaim;
  void Function(PointerDownEvent event)? onDown;
  void Function(PointerMoveEvent event)? onMove;
  void Function(PointerEvent event)? onFinish;

  int? _activePointer;

  @override
  bool isPointerAllowed(PointerDownEvent event) {
    if (_activePointer != null) {
      return false;
    }
    return shouldClaim?.call(event) ?? false;
  }

  @override
  void addAllowedPointer(PointerDownEvent event) {
    _activePointer = event.pointer;
    startTrackingPointer(event.pointer, event.transform);
    resolve(GestureDisposition.accepted);
    onDown?.call(event);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event.pointer != _activePointer) {
      return;
    }
    if (event is PointerMoveEvent) {
      onMove?.call(event);
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      _activePointer = null;
      stopTrackingPointer(event.pointer);
      onFinish?.call(event);
    }
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    if (_activePointer == pointer) {
      _activePointer = null;
      onFinish?.call(PointerCancelEvent(pointer: pointer));
    }
  }

  @override
  String get debugDescription => 'immediate crop drag';
}

/// Unclipped crop overlay with zoom-compensated >=44x44 screen-space touch
/// targets on all corners and edges, immediate pointer capture, and local
/// draft repaints without rebuilding the underlying image widget.
class ImageCropInteractiveOverlay extends StatefulWidget {
  const ImageCropInteractiveOverlay({
    super.key,
    required this.image,
    required this.imagePixelSize,
    required this.cropListenable,
    required this.onCropChanged,
    this.aspectRatio,
    this.zoomScale = 1.0,
    this.accentColor = const Color(0xFF2F5D8C),
    this.onDragActiveChanged,
  });

  final Widget image;
  final Size imagePixelSize;
  final ValueNotifier<Rect> cropListenable;
  final ValueChanged<Rect> onCropChanged;
  final double? aspectRatio;
  final double zoomScale;
  final Color accentColor;
  final ValueChanged<bool>? onDragActiveChanged;

  @override
  State<ImageCropInteractiveOverlay> createState() =>
      _ImageCropInteractiveOverlayState();
}

class _ImageCropInteractiveOverlayState
    extends State<ImageCropInteractiveOverlay> {
  final GlobalKey _paddedBoxKey = GlobalKey();
  final ValueNotifier<CropDragTarget> _activeTargetNotifier =
      ValueNotifier<CropDragTarget>(CropDragTarget.none);

  CropDragTarget _dragTarget = CropDragTarget.none;
  CropDragTarget _pendingClaimTarget = CropDragTarget.none;
  Rect _dragStartCrop = const Rect.fromLTRB(0, 0, 1, 1);
  Rect? _lastEmittedCrop;
  Offset _dragStartLocalInImage = Offset.zero;
  Size _layoutImageSize = Size.zero;
  double _layoutPadX = kCropOverlayMinScreenPadding;
  double _layoutPadY = kCropOverlayMinScreenPadding;

  double get _safeScale => math.max(0.25, widget.zoomScale);

  @override
  void initState() {
    super.initState();
    widget.cropListenable.addListener(_onExternalCropChanged);
  }

  @override
  void didUpdateWidget(covariant ImageCropInteractiveOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.cropListenable, widget.cropListenable)) {
      oldWidget.cropListenable.removeListener(_onExternalCropChanged);
      widget.cropListenable.addListener(_onExternalCropChanged);
    }
    if (oldWidget.aspectRatio != widget.aspectRatio) {
      _cancelActiveDrag();
    }
  }

  void _onExternalCropChanged() {
    if (_dragTarget == CropDragTarget.none) {
      return;
    }
    if (widget.cropListenable.value != _lastEmittedCrop) {
      _cancelActiveDrag();
    }
  }

  void _cancelActiveDrag() {
    if (_dragTarget == CropDragTarget.none) {
      return;
    }
    _dragTarget = CropDragTarget.none;
    _pendingClaimTarget = CropDragTarget.none;
    _lastEmittedCrop = null;
    _activeTargetNotifier.value = CropDragTarget.none;
    widget.onDragActiveChanged?.call(false);
  }

  @override
  void dispose() {
    widget.cropListenable.removeListener(_onExternalCropChanged);
    _activeTargetNotifier.dispose();
    super.dispose();
  }

  Offset? _globalToPaddedLocal(Offset globalPosition) {
    final box =
        _paddedBoxKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) {
      return null;
    }
    return box.globalToLocal(globalPosition);
  }

  bool _shouldClaimPointer(PointerDownEvent event) {
    if (_layoutImageSize.width <= 0 || _layoutImageSize.height <= 0) {
      _pendingClaimTarget = CropDragTarget.none;
      return false;
    }
    final local = _globalToPaddedLocal(event.position);
    if (local == null) {
      _pendingClaimTarget = CropDragTarget.none;
      return false;
    }
    final cropRect = _rectForNormalizedCrop(
      widget.cropListenable.value,
      _layoutImageSize,
      _layoutPadX,
      _layoutPadY,
    );
    _pendingClaimTarget = _hitTestCropTarget(
      localInPadded: local,
      cropRect: cropRect,
      zoomScale: _safeScale,
    );
    return _pendingClaimTarget != CropDragTarget.none;
  }

  void _onDragDown(PointerDownEvent event) {
    final local = _globalToPaddedLocal(event.position);
    final target = _pendingClaimTarget;
    _pendingClaimTarget = CropDragTarget.none;
    if (local == null || target == CropDragTarget.none) {
      return;
    }
    _dragTarget = target;
    _dragStartCrop = widget.cropListenable.value;
    _lastEmittedCrop = _dragStartCrop;
    _dragStartLocalInImage = local - Offset(_layoutPadX, _layoutPadY);
    _activeTargetNotifier.value = target;
    widget.onDragActiveChanged?.call(true);
  }

  void _onDragMove(PointerMoveEvent event) {
    if (_dragTarget == CropDragTarget.none) {
      return;
    }
    final local = _globalToPaddedLocal(event.position);
    if (local == null) {
      return;
    }
    final currentInImage = local - Offset(_layoutPadX, _layoutPadY);
    final next = _applyCropDragFromStart(
      target: _dragTarget,
      startCrop: _dragStartCrop,
      startLocalInImage: _dragStartLocalInImage,
      currentLocalInImage: currentInImage,
      imageSize: _layoutImageSize,
      imagePixelSize: widget.imagePixelSize,
      aspectRatio: widget.aspectRatio,
    );
    if (next != widget.cropListenable.value) {
      _lastEmittedCrop = next;
      widget.onCropChanged(next);
    }
  }

  void _onDragFinish(PointerEvent _) {
    _cancelActiveDrag();
  }

  MouseCursor _cursorForTarget(CropDragTarget target) {
    switch (target) {
      case CropDragTarget.topLeft:
      case CropDragTarget.bottomRight:
        return SystemMouseCursors.resizeUpLeftDownRight;
      case CropDragTarget.topRight:
      case CropDragTarget.bottomLeft:
        return SystemMouseCursors.resizeUpRightDownLeft;
      case CropDragTarget.top:
      case CropDragTarget.bottom:
        return SystemMouseCursors.resizeUpDown;
      case CropDragTarget.left:
      case CropDragTarget.right:
        return SystemMouseCursors.resizeLeftRight;
      case CropDragTarget.move:
        return SystemMouseCursors.move;
      case CropDragTarget.none:
        return MouseCursor.defer;
    }
  }

  @override
  Widget build(BuildContext context) {
    final safeScale = _safeScale;
    final desiredPad = kCropOverlayMinScreenPadding / safeScale;
    final hitSize = kCropHandleMinScreenHitSize / safeScale;
    final imageRatio =
        widget.imagePixelSize.width / math.max(1.0, widget.imagePixelSize.height);

    return LayoutBuilder(
      builder: (BuildContext _, BoxConstraints constraints) {
        // Keep the padded gesture box strictly within parent constraints so
        // flutter hit-testing never clips outer handle regions even in small boxes.
        final padX = constraints.maxWidth <= 24.0 + desiredPad * 2
            ? math.max(0.0, (constraints.maxWidth - 24.0) * 0.5)
            : desiredPad;
        final padY = constraints.maxHeight <= 24.0 + desiredPad * 2
            ? math.max(0.0, (constraints.maxHeight - 24.0) * 0.5)
            : desiredPad;
        final maxImageW = math.max(0.0, constraints.maxWidth - padX * 2);
        final maxImageH = math.max(0.0, constraints.maxHeight - padY * 2);
        var imageW = maxImageW;
        var imageH = imageW / imageRatio;
        if (imageH > maxImageH) {
          imageH = maxImageH;
          imageW = imageH * imageRatio;
        }
        final boxW = imageW + padX * 2;
        final boxH = imageH + padY * 2;
        _layoutImageSize = Size(imageW, imageH);
        _layoutPadX = padX;
        _layoutPadY = padY;

        return Center(
          child: SizedBox(
            key: _paddedBoxKey,
            width: boxW,
            height: boxH,
            child: RawGestureDetector(
              behavior: HitTestBehavior.opaque,
              gestures: <Type, GestureRecognizerFactory>{
                _ImmediateCropDragRecognizer: GestureRecognizerFactoryWithHandlers<
                    _ImmediateCropDragRecognizer>(
                  _ImmediateCropDragRecognizer.new,
                  (_ImmediateCropDragRecognizer instance) {
                    instance
                      ..shouldClaim = _shouldClaimPointer
                      ..onDown = _onDragDown
                      ..onMove = _onDragMove
                      ..onFinish = _onDragFinish;
                  },
                ),
              },
              child: ListenableBuilder(
                listenable: Listenable.merge(<Listenable>[
                  widget.cropListenable,
                  _activeTargetNotifier,
                ]),
                child: widget.image,
                builder: (BuildContext _, Widget? imageChild) {
                  final crop = widget.cropListenable.value;
                  final cropRect = _rectForNormalizedCrop(
                    crop,
                    _layoutImageSize,
                    padX,
                    padY,
                  );
                  final handles = _activeHandlesForRect(cropRect, safeScale);
                  final clampedHitW = math.min(hitSize, boxW);
                  final clampedHitH = math.min(hitSize, boxH);
                  return Stack(
                    clipBehavior: Clip.none,
                    children: <Widget>[
                      Positioned(
                        left: padX,
                        top: padY,
                        width: imageW,
                        height: imageH,
                        child: imageChild!,
                      ),
                      Positioned.fill(
                        child: IgnorePointer(
                          child: CustomPaint(
                            painter: _CropOverlayPainter(
                              cropRect: cropRect,
                              imageRect: Rect.fromLTWH(padX, padY, imageW, imageH),
                              handles: handles,
                              accentColor: widget.accentColor,
                              zoomScale: safeScale,
                              activeTarget: _activeTargetNotifier.value,
                            ),
                          ),
                        ),
                      ),
                      for (final handle in handles)
                        Positioned(
                          key: ValueKey<String>(
                            'crop-handle-${handle.target.name}',
                          ),
                          left: (handle.pos.dx - clampedHitW * 0.5)
                              .clamp(0.0, math.max(0.0, boxW - clampedHitW))
                              .toDouble(),
                          top: (handle.pos.dy - clampedHitH * 0.5)
                              .clamp(0.0, math.max(0.0, boxH - clampedHitH))
                              .toDouble(),
                          width: clampedHitW,
                          height: clampedHitH,
                          child: MouseRegion(
                            cursor: _cursorForTarget(handle.target),
                            child: Semantics(
                              label: 'Crop handle ${handle.target.name}',
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ImageCropDialog extends StatefulWidget {
  const _ImageCropDialog({
    required this.imageBytes,
    required this.pixelSize,
    required this.initialCrop,
  });

  final Uint8List imageBytes;
  final Size pixelSize;
  final Rect initialCrop;

  @override
  State<_ImageCropDialog> createState() => _ImageCropDialogState();
}

class _ImageCropDialogState extends State<_ImageCropDialog> {
  late final ValueNotifier<Rect> _cropNotifier;
  final ValueNotifier<bool> _isDraggingNotifier = ValueNotifier<bool>(false);
  CropAspectPreset _preset = CropAspectPreset.free;

  @override
  void initState() {
    super.initState();
    _cropNotifier = ValueNotifier<Rect>(
      computeAspectLockedCropRect(
        current: widget.initialCrop,
        aspectRatio: null,
        imagePixelSize: widget.pixelSize,
      ),
    );
  }

  @override
  void dispose() {
    _cropNotifier.dispose();
    _isDraggingNotifier.dispose();
    super.dispose();
  }

  void _selectPreset(CropAspectPreset preset) {
    setState(() {
      _preset = preset;
    });
    _cropNotifier.value = computeAspectLockedCropRect(
      current: _cropNotifier.value,
      aspectRatio: preset.aspectRatio,
      imagePixelSize: widget.pixelSize,
    );
  }

  void _resetCrop() {
    setState(() {
      _preset = CropAspectPreset.free;
    });
    _cropNotifier.value = const Rect.fromLTRB(0, 0, 1, 1);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final media = MediaQuery.sizeOf(context);
    final maxDialogW = math.min(520.0, media.width - 24.0);
    final previewH = math.min(360.0, math.max(200.0, media.height * 0.48));

    return Dialog(
      backgroundColor: tokens.modalSurface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxDialogW),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: ValueListenableBuilder<bool>(
            valueListenable: _isDraggingNotifier,
            builder: (BuildContext _, bool isDragging, Widget? child) {
              return SingleChildScrollView(
                physics: isDragging
                    ? const NeverScrollableScrollPhysics()
                    : null,
                child: child,
              );
            },
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Icon(Icons.crop_rounded, color: tokens.accent),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Crop Image',
                        style: TextStyle(
                          color: tokens.primaryText,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    SizedBox(
                      height: 44,
                      child: TextButton(
                        onPressed: _resetCrop,
                        child: const Text('Reset'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Container(
                  height: previewH,
                  decoration: BoxDecoration(
                    color: const Color(0xFF101216),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: ImageCropInteractiveOverlay(
                    image: Image.memory(
                      widget.imageBytes,
                      fit: BoxFit.fill,
                      gaplessPlayback: true,
                    ),
                    imagePixelSize: widget.pixelSize,
                    cropListenable: _cropNotifier,
                    aspectRatio: _preset.aspectRatio,
                    accentColor: tokens.accent,
                    onCropChanged: (Rect next) => _cropNotifier.value = next,
                    onDragActiveChanged: (bool active) =>
                        _isDraggingNotifier.value = active,
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: <Widget>[
                    for (final preset in CropAspectPreset.values)
                      SizedBox(
                        height: 44,
                        child: ChoiceChip(
                          label: Text(preset.label),
                          selected: _preset == preset,
                          onSelected: (_) => _selectPreset(preset),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: <Widget>[
                    SizedBox(
                      height: 44,
                      child: TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('Cancel'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      height: 44,
                      child: FilledButton.icon(
                        key: const ValueKey<String>('crop-apply-button'),
                        onPressed: () =>
                            Navigator.of(context).pop(_cropNotifier.value),
                        icon: const Icon(Icons.check_rounded, size: 18),
                        label: const Text('Apply'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CropOverlayPainter extends CustomPainter {
  const _CropOverlayPainter({
    required this.cropRect,
    required this.imageRect,
    required this.handles,
    required this.accentColor,
    required this.zoomScale,
    required this.activeTarget,
  });

  final Rect cropRect;
  final Rect imageRect;
  final List<({CropDragTarget target, Offset pos, bool isCorner})> handles;
  final Color accentColor;
  final double zoomScale;
  final CropDragTarget activeTarget;

  @override
  void paint(Canvas canvas, Size size) {
    final invScale = (1.0 / math.max(0.25, zoomScale)).clamp(0.4, 2.5);

    final maskPaint = Paint()..color = const Color(0x88000000);
    final outerPath = Path()
      ..addRect(imageRect)
      ..addRect(cropRect)
      ..fillType = PathFillType.evenOdd;
    canvas.drawPath(outerPath, maskPaint);

    // Subtle rule-of-thirds guides inside crop box.
    final guidePaint = Paint()
      ..color = const Color(0x55FFFFFF)
      ..strokeWidth = 0.75 * invScale;
    for (var i = 1; i <= 2; i++) {
      final gx = cropRect.left + cropRect.width * (i / 3.0);
      final gy = cropRect.top + cropRect.height * (i / 3.0);
      canvas.drawLine(
        Offset(gx, cropRect.top),
        Offset(gx, cropRect.bottom),
        guidePaint,
      );
      canvas.drawLine(
        Offset(cropRect.left, gy),
        Offset(cropRect.right, gy),
        guidePaint,
      );
    }

    canvas.drawRect(
      cropRect,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5 * invScale,
    );

    final fillPaint = Paint()..color = accentColor;
    final strokePaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8 * invScale;
    final haloPaint = Paint()
      ..color = accentColor.withValues(alpha: 0.28)
      ..style = PaintingStyle.fill;
    final edgeFill = Paint()..color = Colors.white;
    final edgeBorder = Paint()
      ..color = const Color(0x55000000)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.75 * invScale;

    for (final handle in handles) {
      final isActive = handle.target == activeTarget;
      if (handle.isCorner) {
        final r = 6.0 * invScale;
        if (isActive) {
          canvas.drawCircle(handle.pos, 13.0 * invScale, haloPaint);
        }
        canvas.drawCircle(handle.pos, r, fillPaint);
        canvas.drawCircle(handle.pos, r, strokePaint);
      } else {
        final isHoriz = handle.target == CropDragTarget.top ||
            handle.target == CropDragTarget.bottom;
        final barW = (isHoriz ? 22.0 : 4.5) * invScale;
        final barH = (isHoriz ? 4.5 : 22.0) * invScale;
        final rrect = RRect.fromRectAndRadius(
          Rect.fromCenter(center: handle.pos, width: barW, height: barH),
          Radius.circular(2.5 * invScale),
        );
        if (isActive) {
          canvas.drawCircle(handle.pos, 14.0 * invScale, haloPaint);
        }
        canvas.drawRRect(rrect, isActive ? fillPaint : edgeFill);
        canvas.drawRRect(rrect, edgeBorder);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _CropOverlayPainter oldDelegate) {
    return oldDelegate.cropRect != cropRect ||
        oldDelegate.imageRect != imageRect ||
        oldDelegate.accentColor != accentColor ||
        oldDelegate.zoomScale != zoomScale ||
        oldDelegate.activeTarget != activeTarget;
  }
}
