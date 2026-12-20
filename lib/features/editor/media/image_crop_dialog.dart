import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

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

enum _CropDragTarget { none, move, topLeft, topRight, bottomLeft, bottomRight }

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
  late Rect _crop;
  CropAspectPreset _preset = CropAspectPreset.free;
  _CropDragTarget _dragTarget = _CropDragTarget.none;

  @override
  void initState() {
    super.initState();
    _crop = computeAspectLockedCropRect(
      current: widget.initialCrop,
      aspectRatio: null,
      imagePixelSize: widget.pixelSize,
    );
  }

  void _selectPreset(CropAspectPreset preset) {
    setState(() {
      _preset = preset;
      _crop = computeAspectLockedCropRect(
        current: _crop,
        aspectRatio: preset.aspectRatio,
        imagePixelSize: widget.pixelSize,
      );
    });
  }

  void _resetCrop() {
    setState(() {
      _preset = CropAspectPreset.free;
      _crop = const Rect.fromLTRB(0, 0, 1, 1);
    });
  }

  void _handleDragStart(Offset local, Size boxSize) {
    final rect = Rect.fromLTRB(
      _crop.left * boxSize.width,
      _crop.top * boxSize.height,
      _crop.right * boxSize.width,
      _crop.bottom * boxSize.height,
    );
    const hitRadius = 24.0;
    if ((local - rect.topLeft).distance <= hitRadius) {
      _dragTarget = _CropDragTarget.topLeft;
    } else if ((local - rect.topRight).distance <= hitRadius) {
      _dragTarget = _CropDragTarget.topRight;
    } else if ((local - rect.bottomLeft).distance <= hitRadius) {
      _dragTarget = _CropDragTarget.bottomLeft;
    } else if ((local - rect.bottomRight).distance <= hitRadius) {
      _dragTarget = _CropDragTarget.bottomRight;
    } else if (rect.contains(local)) {
      _dragTarget = _CropDragTarget.move;
    } else {
      _dragTarget = _CropDragTarget.none;
    }
  }

  void _handleDragUpdate(Offset delta, Size boxSize) {
    if (_dragTarget == _CropDragTarget.none ||
        boxSize.width <= 0 ||
        boxSize.height <= 0) {
      return;
    }
    final dx = delta.dx / boxSize.width;
    final dy = delta.dy / boxSize.height;
    const minSpan = PageImage.minCropSpan;

    var left = _crop.left;
    var top = _crop.top;
    var right = _crop.right;
    var bottom = _crop.bottom;

    switch (_dragTarget) {
      case _CropDragTarget.none:
        return;
      case _CropDragTarget.move:
        final w = right - left;
        final h = bottom - top;
        left = (left + dx).clamp(0.0, 1.0 - w);
        top = (top + dy).clamp(0.0, 1.0 - h);
        right = left + w;
        bottom = top + h;
      case _CropDragTarget.topLeft:
        left = (left + dx).clamp(0.0, right - minSpan);
        top = (top + dy).clamp(0.0, bottom - minSpan);
      case _CropDragTarget.topRight:
        right = (right + dx).clamp(left + minSpan, 1.0);
        top = (top + dy).clamp(0.0, bottom - minSpan);
      case _CropDragTarget.bottomLeft:
        left = (left + dx).clamp(0.0, right - minSpan);
        bottom = (bottom + dy).clamp(top + minSpan, 1.0);
      case _CropDragTarget.bottomRight:
        right = (right + dx).clamp(left + minSpan, 1.0);
        bottom = (bottom + dy).clamp(top + minSpan, 1.0);
    }

    var next = Rect.fromLTRB(left, top, right, bottom);
    if (_dragTarget != _CropDragTarget.move && _preset.aspectRatio != null) {
      next = computeAspectLockedCropRect(
        current: next,
        aspectRatio: _preset.aspectRatio,
        imagePixelSize: widget.pixelSize,
      );
    }
    setState(() => _crop = next);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final media = MediaQuery.sizeOf(context);
    final maxDialogW = math.min(480.0, media.width - 24.0);
    final previewH = math.min(320.0, math.max(180.0, media.height * 0.42));

    return Dialog(
      backgroundColor: tokens.modalSurface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxDialogW),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: SingleChildScrollView(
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
                  alignment: Alignment.center,
                  child: AspectRatio(
                    aspectRatio: widget.pixelSize.width /
                        math.max(1.0, widget.pixelSize.height),
                    child: LayoutBuilder(
                      builder: (BuildContext _, BoxConstraints constraints) {
                        final boxSize = constraints.biggest;
                        return GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onPanStart: (DragStartDetails d) =>
                              _handleDragStart(d.localPosition, boxSize),
                          onPanUpdate: (DragUpdateDetails d) =>
                              _handleDragUpdate(d.delta, boxSize),
                          onPanEnd: (_) =>
                              _dragTarget = _CropDragTarget.none,
                          child: Stack(
                            fit: StackFit.expand,
                            children: <Widget>[
                              Image.memory(
                                widget.imageBytes,
                                fit: BoxFit.fill,
                                gaplessPlayback: true,
                              ),
                              CustomPaint(
                                painter: _CropOverlayPainter(
                                  normalizedCrop: _crop,
                                  accentColor: tokens.accent,
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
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
                        onPressed: () => Navigator.of(context).pop(_crop),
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
    required this.normalizedCrop,
    required this.accentColor,
  });

  final Rect normalizedCrop;
  final Color accentColor;

  @override
  void paint(Canvas canvas, Size size) {
    final cropRect = Rect.fromLTRB(
      normalizedCrop.left * size.width,
      normalizedCrop.top * size.height,
      normalizedCrop.right * size.width,
      normalizedCrop.bottom * size.height,
    );

    final maskPaint = Paint()..color = const Color(0x88000000);
    final outerPath = Path()
      ..addRect(Offset.zero & size)
      ..addRect(cropRect)
      ..fillType = PathFillType.evenOdd;
    canvas.drawPath(outerPath, maskPaint);

    // Subtle rule-of-thirds guides inside crop box.
    final guidePaint = Paint()
      ..color = const Color(0x66FFFFFF)
      ..strokeWidth = 0.75;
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
        ..strokeWidth = 1.75,
    );

    final handlePaint = Paint()..color = accentColor;
    final handleStroke = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;
    for (final corner in <Offset>[
      cropRect.topLeft,
      cropRect.topRight,
      cropRect.bottomLeft,
      cropRect.bottomRight,
    ]) {
      canvas.drawCircle(corner, 6.5, handlePaint);
      canvas.drawCircle(corner, 6.5, handleStroke);
    }
  }

  @override
  bool shouldRepaint(covariant _CropOverlayPainter oldDelegate) {
    return oldDelegate.normalizedCrop != normalizedCrop ||
        oldDelegate.accentColor != accentColor;
  }
}
