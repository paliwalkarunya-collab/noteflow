import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme_tokens.dart';
import '../../../core/theme/motion_tokens.dart';
import '../../../models/models.dart';
import '../ink/lasso_engine.dart';
import '../../../storage/image_storage.dart';

class PageImagesLayer extends StatefulWidget {
  const PageImagesLayer({
    super.key,
    required this.page,
    required this.imageStorage,
    required this.selectedImageId,
    required this.interactive,
    required this.onSelectImage,
    required this.onUpdateImage,
    required this.onCopyTextFromImage,
    required this.onInsertTextFromImage,
    required this.onCropImage,
    required this.onDeleteImage,
    this.onPointerDownConsumed,
    this.onObjectDragChanged,
    this.bytesCache,
  });

  final NotePage page;
  final ImageStorage imageStorage;
  final String? selectedImageId;
  final bool interactive;
  final ValueChanged<String> onSelectImage;
  final ValueChanged<PageImage> onUpdateImage;
  final Future<void> Function(PageImage image, Uint8List? bytes)
      onCopyTextFromImage;
  final Future<void> Function(PageImage image, Uint8List? bytes)
      onInsertTextFromImage;
  final Future<void> Function(PageImage image, Uint8List? bytes) onCropImage;
  final ValueChanged<PageImage> onDeleteImage;
  final ValueChanged<int>? onPointerDownConsumed;
  final ValueChanged<bool>? onObjectDragChanged;
  final Map<String, Uint8List?>? bytesCache;

  @override
  State<PageImagesLayer> createState() => _PageImagesLayerState();
}

class _PageImagesLayerState extends State<PageImagesLayer> {
  final Map<String, Uint8List?> _localBytesCache = <String, Uint8List?>{};
  final Set<String> _loadingRefs = <String>{};

  Map<String, Uint8List?> get _bytesCache =>
      widget.bytesCache ?? _localBytesCache;

  String? _draggingId;
  Offset _moveDelta = Offset.zero;
  Rect? _resizePreviewRect;

  @override
  void initState() {
    super.initState();
    _prefetchAll();
  }

  @override
  void didUpdateWidget(covariant PageImagesLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.page.images != widget.page.images ||
        oldWidget.imageStorage != widget.imageStorage) {
      _prefetchAll();
    }
  }

  void _prefetchAll() {
    for (final img in widget.page.images) {
      final refId = img.imageRefId;
      if (_bytesCache.containsKey(refId) || _loadingRefs.contains(refId)) {
        continue;
      }
      _loadingRefs.add(refId);
      unawaited(
        widget.imageStorage.loadImageBytes(refId).then((Uint8List? bytes) {
          _loadingRefs.remove(refId);
          if (!mounted) {
            return;
          }
          setState(() => _bytesCache[refId] = bytes);
        }).catchError((Object _) {
          _loadingRefs.remove(refId);
        }),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.page.images.isEmpty) {
      return const SizedBox.shrink();
    }
    final tokens = context.tokens;
    final logicalSize = widget.page.effectiveLogicalSize;

    return Stack(
      clipBehavior: Clip.none,
      children: <Widget>[
        for (final img in widget.page.images)
          _buildImageItem(
            context,
            img: img,
            tokens: tokens,
            pageSize: logicalSize,
          ),
      ],
    );
  }

  Widget _buildImageItem(
    BuildContext context, {
    required PageImage img,
    required AppThemeTokens tokens,
    required Size pageSize,
  }) {
    final isSelected = widget.selectedImageId == img.id;
    final isDraggingThis = _draggingId == img.id;
    final dx = isDraggingThis ? _moveDelta.dx : 0.0;
    final dy = isDraggingThis ? _moveDelta.dy : 0.0;
    final activeRect = isDraggingThis && _resizePreviewRect != null
        ? _resizePreviewRect!
        : Rect.fromLTWH(
            (img.x + dx)
                .clamp(0.0, math.max(0.0, pageSize.width - img.width))
                .toDouble(),
            (img.y + dy)
                .clamp(0.0, math.max(0.0, pageSize.height - img.height))
                .toDouble(),
            img.width,
            img.height,
          );
    final left = activeRect.left;
    final top = activeRect.top;
    final w = activeRect.width;
    final h = activeRect.height;

    final bytes = _bytesCache[img.imageRefId];
    final spanX =
        (img.cropRight - img.cropLeft).clamp(PageImage.minCropSpan, 1.0);
    final spanY =
        (img.cropBottom - img.cropTop).clamp(PageImage.minCropSpan, 1.0);
    final totalW = w / spanX;
    final totalH = h / spanY;

    final imageContent = bytes == null
        ? DecoratedBox(
            decoration: BoxDecoration(
              color: tokens.cardSurface.withValues(alpha: 0.7),
              border: Border.all(color: tokens.hairlineDivider),
            ),
            child: const Center(
              child: Icon(Icons.image_outlined, size: 28),
            ),
          )
        : ClipRect(
            child: Stack(
              children: <Widget>[
                Positioned(
                  left: -img.cropLeft * totalW,
                  top: -img.cropTop * totalH,
                  width: totalW,
                  height: totalH,
                  child: Image.memory(
                    bytes,
                    fit: BoxFit.fill,
                    gaplessPlayback: true,
                  ),
                ),
              ],
            ),
          );

    if (!widget.interactive && !isSelected) {
      return Positioned(
        left: img.x,
        top: img.y,
        width: img.width,
        height: img.height,
        child: KeyedSubtree(
          key: ValueKey<String>('page-image-${img.id}'),
          child: IgnorePointer(child: imageContent),
        ),
      );
    }

    final showPillBelow = top < 54.0;

    return Stack(
      clipBehavior: Clip.none,
      children: <Widget>[
        Positioned(
          left: left,
          top: top,
          width: w,
          height: h,
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (PointerDownEvent e) =>
                widget.onPointerDownConsumed?.call(e.pointer),
            child: GestureDetector(
              key: ValueKey<String>('page-image-${img.id}'),
              behavior: HitTestBehavior.opaque,
              dragStartBehavior: DragStartBehavior.down,
              onTap: () => widget.onSelectImage(img.id),
              onPanStart: (_) {
                widget.onSelectImage(img.id);
                setState(() {
                  _draggingId = img.id;
                  _moveDelta = Offset.zero;
                  _resizePreviewRect = null;
                });
                widget.onObjectDragChanged?.call(true);
              },
              onPanUpdate: (DragUpdateDetails d) {
                setState(() => _moveDelta += d.delta);
              },
              onPanEnd: (_) {
                final nextX = (img.x + _moveDelta.dx)
                    .clamp(0.0, math.max(0.0, pageSize.width - img.width))
                    .toDouble();
                final nextY = (img.y + _moveDelta.dy)
                    .clamp(0.0, math.max(0.0, pageSize.height - img.height))
                    .toDouble();
                setState(() {
                  _draggingId = null;
                  _moveDelta = Offset.zero;
                  _resizePreviewRect = null;
                });
                widget.onObjectDragChanged?.call(false);
                if ((nextX - img.x).abs() > 0.5 ||
                    (nextY - img.y).abs() > 0.5) {
                  widget.onUpdateImage(img.copyWith(x: nextX, y: nextY));
                }
              },
              onPanCancel: () {
                setState(() {
                  _draggingId = null;
                  _moveDelta = Offset.zero;
                  _resizePreviewRect = null;
                });
                widget.onObjectDragChanged?.call(false);
              },
              child: AnimatedScale(
                scale: isDraggingThis && !MotionTokens.isDisabled(context)
                    ? 1.02
                    : 1.0,
                duration: MotionTokens.resolveDuration(
                  context,
                  MotionTokens.lift,
                ),
                curve: MotionTokens.power3Out,
                child: DecoratedBox(
                  position: DecorationPosition.foreground,
                  decoration: BoxDecoration(
                    border: isSelected
                        ? Border.all(color: tokens.accent, width: 2.0)
                        : null,
                    boxShadow: isDraggingThis
                        ? <BoxShadow>[
                            BoxShadow(
                              color: tokens.shadowColor,
                              blurRadius: 14,
                              offset: const Offset(0, 4),
                            ),
                          ]
                        : null,
                  ),
                  child: imageContent,
                ),
              ),
            ),
          ),
        ),
        if (isSelected)
          for (final corner in _ImageCorner.values)
            _buildImageCornerHandle(
              img: img,
              corner: corner,
              activeRect: activeRect,
              pageSize: pageSize,
              tokens: tokens,
            ),
        if (isSelected)
          Positioned(
            left: left
                .clamp(6.0, math.max(6.0, pageSize.width - 280.0))
                .toDouble(),
            top: showPillBelow ? top + h + 6.0 : top - 48.0,
            child: Listener(
              behavior: HitTestBehavior.translucent,
              onPointerDown: (PointerDownEvent e) =>
                  widget.onPointerDownConsumed?.call(e.pointer),
              child: Material(
              elevation: 6,
              color: const Color(0xFF1E222B),
              borderRadius: BorderRadius.circular(14),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    _MediaPillAction(
                      key: ValueKey<String>('image-ocr-copy-${img.id}'),
                      icon: Icons.document_scanner_outlined,
                      label: 'Copy Text',
                      onTap: () => widget.onCopyTextFromImage(img, bytes),
                    ),
                    _MediaPillAction(
                      key: ValueKey<String>('image-ocr-insert-${img.id}'),
                      icon: Icons.text_fields_rounded,
                      label: 'To Text Box',
                      onTap: () => widget.onInsertTextFromImage(img, bytes),
                    ),
                    _MediaPillAction(
                      key: ValueKey<String>('image-crop-${img.id}'),
                      icon: Icons.crop_rounded,
                      label: 'Crop',
                      onTap: () => widget.onCropImage(img, bytes),
                    ),
                    _MediaPillAction(
                      key: ValueKey<String>('image-delete-${img.id}'),
                      icon: Icons.delete_outline_rounded,
                      label: 'Delete',
                      iconColor: const Color(0xFFFF6B6B),
                      onTap: () => widget.onDeleteImage(img),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildImageCornerHandle({
    required PageImage img,
    required _ImageCorner corner,
    required Rect activeRect,
    required Size pageSize,
    required AppThemeTokens tokens,
  }) {
    const hitSize = 44.0;
    final pos = switch (corner) {
      _ImageCorner.topLeft => activeRect.topLeft,
      _ImageCorner.topRight => activeRect.topRight,
      _ImageCorner.bottomLeft => activeRect.bottomLeft,
      _ImageCorner.bottomRight => activeRect.bottomRight,
    };

    return Positioned(
      left: pos.dx - hitSize * 0.5,
      top: pos.dy - hitSize * 0.5,
      width: hitSize,
      height: hitSize,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (PointerDownEvent e) =>
            widget.onPointerDownConsumed?.call(e.pointer),
        child: GestureDetector(
          key: ValueKey<String>('image-handle-${img.id}-${corner.name}'),
          behavior: HitTestBehavior.opaque,
          dragStartBehavior: DragStartBehavior.down,
          onPanStart: (_) {
            setState(() {
              _draggingId = img.id;
              _moveDelta = Offset.zero;
              _resizePreviewRect = img.rect;
            });
            widget.onObjectDragChanged?.call(true);
          },
          onPanUpdate: (DragUpdateDetails d) {
            final cur = _resizePreviewRect ?? img.rect;
            final aspect = img.width / math.max(1.0, img.height);
            late final double anchorX;
            late final double anchorY;
            var nextW = cur.width;
            switch (corner) {
              case _ImageCorner.topLeft:
                anchorX = cur.right;
                anchorY = cur.bottom;
                nextW = cur.width - d.delta.dx;
              case _ImageCorner.topRight:
                anchorX = cur.left;
                anchorY = cur.bottom;
                nextW = cur.width + d.delta.dx;
              case _ImageCorner.bottomLeft:
                anchorX = cur.right;
                anchorY = cur.top;
                nextW = cur.width - d.delta.dx;
              case _ImageCorner.bottomRight:
                anchorX = cur.left;
                anchorY = cur.top;
                nextW = cur.width + d.delta.dx;
            }
            final maxW = switch (corner) {
              _ImageCorner.topLeft || _ImageCorner.bottomLeft => anchorX,
              _ImageCorner.topRight ||
              _ImageCorner.bottomRight =>
                pageSize.width - anchorX,
            };
            final maxH = switch (corner) {
              _ImageCorner.topLeft || _ImageCorner.topRight => anchorY,
              _ImageCorner.bottomLeft ||
              _ImageCorner.bottomRight =>
                pageSize.height - anchorY,
            };
            final clampedW = nextW
                .clamp(
                  PageImage.minSize,
                  math.max(PageImage.minSize, maxW),
                )
                .toDouble();
            final clampedH = (clampedW / aspect)
                .clamp(
                  PageImage.minSize,
                  math.max(PageImage.minSize, maxH),
                )
                .toDouble();
            final finalW = (clampedH * aspect)
                .clamp(
                  PageImage.minSize,
                  math.max(PageImage.minSize, maxW),
                )
                .toDouble();
            final finalRect = switch (corner) {
              _ImageCorner.topLeft => Rect.fromLTWH(
                  anchorX - finalW,
                  anchorY - clampedH,
                  finalW,
                  clampedH,
                ),
              _ImageCorner.topRight => Rect.fromLTWH(
                  anchorX,
                  anchorY - clampedH,
                  finalW,
                  clampedH,
                ),
              _ImageCorner.bottomLeft => Rect.fromLTWH(
                  anchorX - finalW,
                  anchorY,
                  finalW,
                  clampedH,
                ),
              _ImageCorner.bottomRight => Rect.fromLTWH(
                  anchorX,
                  anchorY,
                  finalW,
                  clampedH,
                ),
            };
            setState(() => _resizePreviewRect = finalRect);
          },
          onPanEnd: (_) {
            final finalRect = _resizePreviewRect;
            setState(() {
              _draggingId = null;
              _moveDelta = Offset.zero;
              _resizePreviewRect = null;
            });
            widget.onObjectDragChanged?.call(false);
            if (finalRect != null) {
              widget.onUpdateImage(
                img.copyWith(
                  x: finalRect.left,
                  y: finalRect.top,
                  width: finalRect.width,
                  height: finalRect.height,
                ),
              );
            }
          },
          onPanCancel: () {
            setState(() {
              _draggingId = null;
              _moveDelta = Offset.zero;
              _resizePreviewRect = null;
            });
            widget.onObjectDragChanged?.call(false);
          },
          child: Center(
            child: Container(
              width: 14,
              height: 14,
              decoration: BoxDecoration(
                color: tokens.accent,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 2),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum _ImageCorner { topLeft, topRight, bottomLeft, bottomRight }

class PageTextBoxesLayer extends StatefulWidget {
  const PageTextBoxesLayer({
    super.key,
    required this.page,
    required this.selectedTextBoxId,
    required this.interactive,
    required this.onSelectTextBox,
    required this.onUpdateTextBox,
    required this.onEditTextBox,
    required this.onDeleteTextBox,
    this.onPointerDownConsumed,
    this.onObjectDragChanged,
    this.lassoSelectedTextBoxIds = const <String>{},
    this.lassoPreviewDelta = Offset.zero,
    this.lassoPreviewFromBounds,
    this.lassoPreviewToBounds,
  });

  final NotePage page;
  final String? selectedTextBoxId;
  final bool interactive;
  final ValueChanged<String> onSelectTextBox;
  final ValueChanged<PageTextBox> onUpdateTextBox;
  final Future<void> Function(PageTextBox box) onEditTextBox;
  final ValueChanged<PageTextBox> onDeleteTextBox;
  final ValueChanged<int>? onPointerDownConsumed;
  final ValueChanged<bool>? onObjectDragChanged;
  final Set<String> lassoSelectedTextBoxIds;
  final Offset lassoPreviewDelta;
  final Rect? lassoPreviewFromBounds;
  final Rect? lassoPreviewToBounds;

  @override
  State<PageTextBoxesLayer> createState() => _PageTextBoxesLayerState();
}

class _PageTextBoxesLayerState extends State<PageTextBoxesLayer> {
  String? _draggingId;
  Offset _moveDelta = Offset.zero;
  double? _resizePreviewWidth;

  @override
  Widget build(BuildContext context) {
    if (widget.page.textBoxes.isEmpty) {
      return const SizedBox.shrink();
    }
    final tokens = context.tokens;
    final pageSize = widget.page.effectiveLogicalSize;

    return Stack(
      clipBehavior: Clip.none,
      children: <Widget>[
        for (final box in widget.page.textBoxes)
          _buildTextBox(
            context,
            box: box,
            tokens: tokens,
            pageSize: pageSize,
          ),
      ],
    );
  }

  Widget _buildTextBox(
    BuildContext context, {
    required PageTextBox box,
    required AppThemeTokens tokens,
    required Size pageSize,
  }) {
    final isSelected = widget.selectedTextBoxId == box.id;
    final isLassoSelected = widget.lassoSelectedTextBoxIds.contains(box.id);
    final effectiveBox = isLassoSelected &&
            (widget.lassoPreviewToBounds != null ||
                widget.lassoPreviewDelta != Offset.zero)
        ? transformTextBox(
            box,
            delta: widget.lassoPreviewToBounds == null
                ? widget.lassoPreviewDelta
                : Offset.zero,
            fromBounds: widget.lassoPreviewToBounds == null
                ? null
                : widget.lassoPreviewFromBounds,
            toBounds: widget.lassoPreviewToBounds,
          )
        : box;
    final isDraggingThis = _draggingId == effectiveBox.id;
    final dx = isDraggingThis ? _moveDelta.dx : 0.0;
    final dy = isDraggingThis ? _moveDelta.dy : 0.0;
    final width = isDraggingThis && _resizePreviewWidth != null
        ? _resizePreviewWidth!
        : effectiveBox.width;
    final left = isLassoSelected
        ? effectiveBox.x
        : (effectiveBox.x + dx)
            .clamp(0.0, math.max(0.0, pageSize.width - 40.0))
            .toDouble();
    final top = isLassoSelected
        ? effectiveBox.y
        : (effectiveBox.y + dy)
            .clamp(0.0, math.max(0.0, pageSize.height - 24.0))
            .toDouble();

    final textWidget = SizedBox(
      width: width,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Text(
          effectiveBox.text,
          style: TextStyle(
            color: Color(effectiveBox.colorValue),
            fontSize: effectiveBox.fontSize,
            fontWeight: effectiveBox.bold ? FontWeight.w700 : FontWeight.w400,
            fontStyle:
                effectiveBox.italic ? FontStyle.italic : FontStyle.normal,
            height: 1.35,
          ),
        ),
      ),
    );

    if (!widget.interactive && !isSelected) {
      return Positioned(
        left: left,
        top: top,
        child: KeyedSubtree(
          key: ValueKey<String>('page-textbox-${box.id}'),
          child: IgnorePointer(child: textWidget),
        ),
      );
    }

    final showPillBelow = top < 52.0;

    return Stack(
      clipBehavior: Clip.none,
      children: <Widget>[
        Positioned(
          left: left,
          top: top,
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (PointerDownEvent e) =>
                widget.onPointerDownConsumed?.call(e.pointer),
            child: GestureDetector(
              key: ValueKey<String>('page-textbox-${box.id}'),
            behavior: HitTestBehavior.opaque,
            dragStartBehavior: DragStartBehavior.down,
            onTap: () => widget.onSelectTextBox(box.id),
            onDoubleTap: () => widget.onEditTextBox(box),
              onPanStart: (_) {
                widget.onSelectTextBox(box.id);
                setState(() {
                  _draggingId = box.id;
                  _moveDelta = Offset.zero;
                  _resizePreviewWidth = null;
                });
                widget.onObjectDragChanged?.call(true);
              },
              onPanUpdate: (DragUpdateDetails d) {
                setState(() => _moveDelta += d.delta);
              },
              onPanEnd: (_) {
                final nextX = (box.x + _moveDelta.dx)
                    .clamp(0.0, math.max(0.0, pageSize.width - 40.0))
                    .toDouble();
                final nextY = (box.y + _moveDelta.dy)
                    .clamp(0.0, math.max(0.0, pageSize.height - 24.0))
                    .toDouble();
                setState(() {
                  _draggingId = null;
                  _moveDelta = Offset.zero;
                  _resizePreviewWidth = null;
                });
                widget.onObjectDragChanged?.call(false);
                if ((nextX - box.x).abs() > 0.5 ||
                    (nextY - box.y).abs() > 0.5) {
                  widget.onUpdateTextBox(box.copyWith(x: nextX, y: nextY));
                }
              },
              onPanCancel: () {
                setState(() {
                  _draggingId = null;
                  _moveDelta = Offset.zero;
                  _resizePreviewWidth = null;
                });
                widget.onObjectDragChanged?.call(false);
              },
              child: AnimatedScale(
                scale: isDraggingThis && !MotionTokens.isDisabled(context)
                    ? 1.02
                    : 1.0,
                duration: MotionTokens.resolveDuration(
                  context,
                  MotionTokens.lift,
                ),
                curve: MotionTokens.power3Out,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: isSelected
                        ? Border.all(color: tokens.accent, width: 1.5)
                        : null,
                    borderRadius: BorderRadius.circular(6),
                    boxShadow: isDraggingThis
                        ? <BoxShadow>[
                            BoxShadow(
                              color: tokens.shadowColor,
                              blurRadius: 12,
                              offset: const Offset(0, 4),
                            ),
                          ]
                        : null,
                  ),
                  child: textWidget,
                ),
              ),
            ),
          ),
        ),
        if (isSelected)
          Positioned(
            left: left + width - 22,
            top: top - 4,
            width: 44,
            height: 44,
            child: Listener(
              behavior: HitTestBehavior.translucent,
              onPointerDown: (PointerDownEvent e) =>
                  widget.onPointerDownConsumed?.call(e.pointer),
              child: GestureDetector(
                key: ValueKey<String>('textbox-resize-handle-${box.id}'),
                behavior: HitTestBehavior.opaque,
                dragStartBehavior: DragStartBehavior.down,
                onPanStart: (_) {
                  setState(() {
                    _draggingId = box.id;
                    _moveDelta = Offset.zero;
                    _resizePreviewWidth = box.width;
                  });
                  widget.onObjectDragChanged?.call(true);
                },
                onPanUpdate: (DragUpdateDetails d) {
                  final cur = _resizePreviewWidth ?? box.width;
                  setState(() {
                    _resizePreviewWidth = (cur + d.delta.dx).clamp(
                      PageTextBox.minWidth,
                      math.max(PageTextBox.minWidth, pageSize.width - box.x),
                    );
                  });
                },
                onPanEnd: (_) {
                  final finalWidth = _resizePreviewWidth;
                  setState(() {
                    _draggingId = null;
                    _moveDelta = Offset.zero;
                    _resizePreviewWidth = null;
                  });
                  widget.onObjectDragChanged?.call(false);
                  if (finalWidth != null) {
                    widget.onUpdateTextBox(box.copyWith(width: finalWidth));
                  }
                },
                onPanCancel: () {
                  setState(() {
                    _draggingId = null;
                    _moveDelta = Offset.zero;
                    _resizePreviewWidth = null;
                  });
                  widget.onObjectDragChanged?.call(false);
                },
                child: Center(
                  child: Container(
                    width: 14,
                    height: 14,
                    decoration: BoxDecoration(
                      color: tokens.accent,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 1.5),
                    ),
                  ),
                ),
              ),
            ),
          ),
        if (isSelected)
          Positioned(
            left: left
                .clamp(6.0, math.max(6.0, pageSize.width - 250.0))
                .toDouble(),
            top: showPillBelow ? top + box.estimatedHeight + 6.0 : top - 46.0,
            child: Listener(
              behavior: HitTestBehavior.translucent,
              onPointerDown: (PointerDownEvent e) =>
                  widget.onPointerDownConsumed?.call(e.pointer),
              child: Material(
              elevation: 6,
              color: const Color(0xFF1E222B),
              borderRadius: BorderRadius.circular(14),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    _MediaPillAction(
                      icon: Icons.edit_outlined,
                      label: 'Edit',
                      onTap: () => widget.onEditTextBox(box),
                    ),
                    _MediaPillAction(
                      icon: Icons.format_bold_rounded,
                      label: 'Bold',
                      iconColor: box.bold ? tokens.accent : Colors.white,
                      onTap: () =>
                          widget.onUpdateTextBox(box.copyWith(bold: !box.bold)),
                    ),
                    _MediaPillAction(
                      icon: Icons.format_italic_rounded,
                      label: 'Italic',
                      iconColor: box.italic ? tokens.accent : Colors.white,
                      onTap: () => widget.onUpdateTextBox(
                        box.copyWith(italic: !box.italic),
                      ),
                    ),
                    _MediaPillAction(
                      icon: Icons.remove_rounded,
                      label: 'Smaller',
                      onTap: () => widget.onUpdateTextBox(
                        box.copyWith(fontSize: box.fontSize - 2),
                      ),
                    ),
                    _MediaPillAction(
                      icon: Icons.add_rounded,
                      label: 'Larger',
                      onTap: () => widget.onUpdateTextBox(
                        box.copyWith(fontSize: box.fontSize + 2),
                      ),
                    ),
                    _MediaPillAction(
                      icon: Icons.delete_outline_rounded,
                      label: 'Delete',
                      iconColor: const Color(0xFFFF6B6B),
                      onTap: () => widget.onDeleteTextBox(box),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _MediaPillAction extends StatelessWidget {
  const _MediaPillAction({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.iconColor = Colors.white,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color iconColor;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          padding: const EdgeInsets.symmetric(horizontal: 6),
          alignment: Alignment.center,
          child: Icon(icon, size: 18, color: iconColor),
        ),
      ),
    );
  }
}

Future<String?> showTextBoxEditorDialog(
  BuildContext context, {
  String initialText = '',
  String title = 'Edit Text Box',
}) {
  return showDialog<String>(
    context: context,
    builder: (BuildContext _) {
      return _TextBoxEditorDialog(
        initialText: initialText,
        title: title,
      );
    },
  );
}

class _TextBoxEditorDialog extends StatefulWidget {
  const _TextBoxEditorDialog({
    required this.initialText,
    required this.title,
  });

  final String initialText;
  final String title;

  @override
  State<_TextBoxEditorDialog> createState() => _TextBoxEditorDialogState();
}

class _TextBoxEditorDialogState extends State<_TextBoxEditorDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialText);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        autofocus: true,
        minLines: 2,
        maxLines: 8,
        decoration: const InputDecoration(
          hintText: 'Type or paste text...',
          border: OutlineInputBorder(),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: const Text('Save'),
        ),
      ],
    );
  }
}
