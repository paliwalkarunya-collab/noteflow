import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../models/study_tape.dart';
import '../ink_canvas_painter.dart' show drawDashedPath;

const double kStudyTapeCornerRadius = 6.0;
const double kStudyTapeMinWidth = 40.0;
const double kStudyTapeMinHeight = 24.0;

/// Computes a darkened hairline/pattern ink derived from a tape's base color.
Color _tapeDetailColor(Color base, {required double alpha}) {
  final hsl = HSLColor.fromColor(base);
  final darker = hsl
      .withLightness((hsl.lightness - 0.22).clamp(0.08, 0.72))
      .toColor();
  return darker.withValues(alpha: alpha);
}

/// Draws a single [StudyTape] strip inside [tape.rect].
///
/// [revealProgress] interpolates cleanly from `0.0` (concealed) to `1.0`
/// (revealed/peeled back).
void drawStudyTape(
  Canvas canvas,
  StudyTape tape, {
  double revealProgress = 0.0,
  bool isPreview = false,
}) {
  final rect = tape.rect;
  if (rect.width <= 0 || rect.height <= 0) {
    return;
  }

  final clampedReveal = revealProgress.clamp(0.0, 1.0);
  final baseColor = Color(tape.colorValue);
  final radius = math.min(
    kStudyTapeCornerRadius,
    math.min(rect.width, rect.height) * 0.25,
  );
  final rrect = RRect.fromRectAndRadius(rect, Radius.circular(radius));

  final fillAlpha = isPreview
      ? 0.72
      : (0.96 - (0.82 * clampedReveal)).clamp(0.10, 0.96);
  final detailAlpha = isPreview
      ? 0.28
      : (0.34 * (1.0 - clampedReveal * 0.85)).clamp(0.0, 0.34);

  // Base matte fill.
  canvas.drawRRect(
    rrect,
    Paint()
      ..color = baseColor.withValues(alpha: fillAlpha)
      ..style = PaintingStyle.fill
      ..isAntiAlias = true,
  );

  // Pattern clipped cleanly inside the tape body.
  if (detailAlpha > 0.02 && tape.pattern != TapePattern.solid) {
    canvas.save();
    canvas.clipRRect(rrect);
    final detailColor = _tapeDetailColor(baseColor, alpha: detailAlpha);
    switch (tape.pattern) {
      case TapePattern.solid:
        break;
      case TapePattern.striped:
        final stripePaint = Paint()
          ..color = detailColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5
          ..isAntiAlias = true;
        const spacing = 10.0;
        final startX = rect.left - rect.height;
        final endX = rect.right + rect.height;
        for (var x = startX; x <= endX; x += spacing) {
          canvas.drawLine(
            Offset(x, rect.bottom),
            Offset(x + rect.height, rect.top),
            stripePaint,
          );
        }
      case TapePattern.dotted:
        final dotPaint = Paint()
          ..color = detailColor
          ..style = PaintingStyle.fill
          ..isAntiAlias = true;
        const spacing = 9.0;
        const dotRadius = 1.6;
        var rowIndex = 0;
        for (var y = rect.top + 4.5; y < rect.bottom - 1.5; y += spacing) {
          final rowOffset = rowIndex.isOdd ? spacing * 0.5 : 0.0;
          for (var x = rect.left + 4.5 + rowOffset;
              x < rect.right - 1.5;
              x += spacing) {
            canvas.drawCircle(Offset(x, y), dotRadius, dotPaint);
          }
          rowIndex++;
        }
    }
    canvas.restore();
  }

  // Border styling: crisp 1px hairline when concealed, subtle dashed outline when revealed.
  final borderColor = _tapeDetailColor(
    baseColor,
    alpha: isPreview ? 0.65 : (0.48 - 0.12 * clampedReveal),
  );
  if (isPreview || clampedReveal >= 0.45) {
    drawDashedPath(
      canvas,
      <Offset>[
        rect.topLeft,
        rect.topRight,
        rect.bottomRight,
        rect.bottomLeft,
      ],
      closed: true,
      dashLength: 5.0,
      gapLength: 4.0,
      paint: Paint()
        ..color = borderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = isPreview ? 1.4 : 1.1
        ..isAntiAlias = true,
    );
  } else {
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = borderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..isAntiAlias = true,
    );
  }

  // Subtle top-right peel corner cue when concealed or mid-peel.
  if (!isPreview && clampedReveal > 0.05 && clampedReveal < 0.98) {
    final peelSize = math.min(12.0, math.min(rect.width, rect.height) * 0.45) *
        (0.5 + 0.5 * clampedReveal);
    final peelPath = Path()
      ..moveTo(rect.right - peelSize, rect.top)
      ..lineTo(rect.right, rect.top + peelSize)
      ..lineTo(rect.right - peelSize, rect.top + peelSize)
      ..close();
    canvas.drawPath(
      peelPath,
      Paint()
        ..color = const Color(0xFFFFFFFF).withValues(alpha: 0.45 * clampedReveal)
        ..style = PaintingStyle.fill,
    );
  }
}

/// Non-interactive overlay rendering persisted [StudyTape] strips over ink.
///
/// Wrapped in [IgnorePointer] so stylus/touch gestures and palm rejection route
/// uninterrupted through the canvas `Listener` and `InteractiveViewer`.
class StudyTapesOverlay extends StatelessWidget {
  const StudyTapesOverlay({
    super.key,
    required this.tapes,
    required this.canvasSize,
  });

  final List<StudyTape> tapes;
  final Size canvasSize;

  @override
  Widget build(BuildContext context) {
    if (tapes.isEmpty) {
      return const SizedBox.shrink();
    }
    return IgnorePointer(
      child: RepaintBoundary(
        child: SizedBox(
          width: canvasSize.width,
          height: canvasSize.height,
          child: Stack(
            clipBehavior: Clip.none,
            children: <Widget>[
              for (final tape in tapes)
                Positioned(
                  key: ValueKey<String>('study-tape-${tape.id}'),
                  left: tape.x,
                  top: tape.y,
                  width: math.max(1.0, tape.width),
                  height: math.max(1.0, tape.height),
                  child: _AnimatedTapeStrip(tape: tape),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AnimatedTapeStrip extends StatelessWidget {
  const _AnimatedTapeStrip({required this.tape});

  final StudyTape tape;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: tape.revealed ? 1.0 : 0.0),
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      builder: (BuildContext context, double progress, _) {
        return CustomPaint(
          painter: _SingleTapePainter(
            tape: tape,
            revealProgress: progress,
          ),
        );
      },
    );
  }
}

class _SingleTapePainter extends CustomPainter {
  const _SingleTapePainter({
    required this.tape,
    required this.revealProgress,
  });

  final StudyTape tape;
  final double revealProgress;

  @override
  void paint(Canvas canvas, Size size) {
    drawStudyTape(
      canvas,
      tape.copyWith(x: 0, y: 0, width: size.width, height: size.height),
      revealProgress: revealProgress,
    );
  }

  @override
  bool shouldRepaint(covariant _SingleTapePainter oldDelegate) {
    return oldDelegate.tape != tape ||
        oldDelegate.revealProgress != revealProgress;
  }
}
