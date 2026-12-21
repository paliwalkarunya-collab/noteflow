import 'package:material_ui/material_ui.dart';

/// Shared GPU-composited motion constants modeled after GSAP timing & curves.
///
/// Always paired with [MotionTokens.resolveDuration] / [MotionTokens.isDisabled]
/// so `MediaQuery.disableAnimationsOf(context)` is respected everywhere.
class MotionTokens {
  const MotionTokens._();

  static const Duration tapScale = Duration(milliseconds: 110);
  static const Duration lift = Duration(milliseconds: 120);
  static const Duration fast = Duration(milliseconds: 140);
  static const Duration switcher = Duration(milliseconds: 160);
  static const Duration controls = Duration(milliseconds: 180);
  static const Duration gridOverlay = Duration(milliseconds: 200);
  static const Duration medium = Duration(milliseconds: 220);
  static const Duration routeOpen = Duration(milliseconds: 240);

  static const Curve power3Out = Curves.easeOutCubic;
  static const Curve power4Out = Curves.easeOutQuart;
  static const Curve backOut = Curves.easeOutBack;

  static bool isDisabled(BuildContext context) {
    return MediaQuery.disableAnimationsOf(context);
  }

  static Duration resolveDuration(BuildContext context, Duration duration) {
    return isDisabled(context) ? Duration.zero : duration;
  }
}

/// Entrance scale-and-fade wrapper for anchored popovers and dialogs.
///
/// Uses only GPU-composited [FadeTransition] + [ScaleTransition] and honors
/// `MediaQuery.disableAnimationsOf(context)`.
class AnchoredPopoverMotion extends StatefulWidget {
  const AnchoredPopoverMotion({
    super.key,
    required this.child,
    this.alignment = Alignment.center,
    this.duration = MotionTokens.fast,
    this.curve = MotionTokens.power3Out,
    this.initialScale = 0.94,
  });

  final Widget child;
  final Alignment alignment;
  final Duration duration;
  final Curve curve;
  final double initialScale;

  @override
  State<AnchoredPopoverMotion> createState() => _AnchoredPopoverMotionState();
}

class _AnchoredPopoverMotionState extends State<AnchoredPopoverMotion>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final CurvedAnimation _curved;
  bool _hasStarted = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: widget.duration,
    );
    _curved = CurvedAnimation(
      parent: _controller,
      curve: widget.curve,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disabled = MotionTokens.isDisabled(context);
    _controller.duration = disabled ? Duration.zero : widget.duration;
    if (disabled) {
      _controller.value = 1.0;
      _hasStarted = true;
    } else if (!_hasStarted) {
      _hasStarted = true;
      _controller.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _curved.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MotionTokens.isDisabled(context)) {
      return widget.child;
    }
    return FadeTransition(
      opacity: _curved,
      child: ScaleTransition(
        alignment: widget.alignment,
        scale: Tween<double>(
          begin: widget.initialScale,
          end: 1.0,
        ).animate(_curved),
        child: widget.child,
      ),
    );
  }
}

/// Non-intrusive pointer-press squish (`pressedScale` -> `1.0`) for rail
/// buttons and swatches without interfering with inner tap recognizers.
class TactileTapScale extends StatefulWidget {
  const TactileTapScale({
    super.key,
    required this.child,
    this.enabled = true,
    this.pressedScale = 0.92,
    this.duration = MotionTokens.tapScale,
  });

  final Widget child;
  final bool enabled;
  final double pressedScale;
  final Duration duration;

  @override
  State<TactileTapScale> createState() => _TactileTapScaleState();
}

class _TactileTapScaleState extends State<TactileTapScale> {
  bool _pressed = false;

  void _setPressed(bool next) {
    if (_pressed == next || !mounted) {
      return;
    }
    setState(() => _pressed = next);
  }

  @override
  void didUpdateWidget(covariant TactileTapScale oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled && _pressed) {
      _pressed = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final disabled = MotionTokens.isDisabled(context) || !widget.enabled;
    final targetScale = (_pressed && !disabled) ? widget.pressedScale : 1.0;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: widget.enabled ? (_) => _setPressed(true) : null,
      onPointerUp: (_) => _setPressed(false),
      onPointerCancel: (_) => _setPressed(false),
      child: AnimatedScale(
        scale: targetScale,
        duration: MotionTokens.resolveDuration(context, widget.duration),
        curve: MotionTokens.power3Out,
        child: widget.child,
      ),
    );
  }
}
