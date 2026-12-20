import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme_tokens.dart';

enum StudyTimerMode { pomodoro, stopwatch }

enum PomodoroPhase { focus, breakTime }

/// Pure timer state controller for Pomodoro (25/5) and Stopwatch modes.
///
/// Always cancels its periodic [Timer] in [dispose].
class StudyTimerController extends ChangeNotifier {
  StudyTimerController({
    this.focusDuration = const Duration(minutes: 25),
    this.breakDuration = const Duration(minutes: 5),
    this.autoSwitchPhase = true,
  });

  final Duration focusDuration;
  final Duration breakDuration;
  final bool autoSwitchPhase;

  Timer? _timer;
  StudyTimerMode _mode = StudyTimerMode.pomodoro;
  PomodoroPhase _phase = PomodoroPhase.focus;
  bool _isRunning = false;
  Duration _elapsed = Duration.zero;
  int _completedFocusSessions = 0;

  StudyTimerMode get mode => _mode;
  PomodoroPhase get phase => _phase;
  bool get isRunning => _isRunning;
  Duration get elapsed => _elapsed;
  int get completedFocusSessions => _completedFocusSessions;

  Duration get phaseDuration =>
      _phase == PomodoroPhase.focus ? focusDuration : breakDuration;

  Duration get remaining {
    if (_mode == StudyTimerMode.stopwatch) {
      return Duration.zero;
    }
    final diff = phaseDuration - _elapsed;
    return diff.isNegative ? Duration.zero : diff;
  }

  Duration get displayDuration =>
      _mode == StudyTimerMode.pomodoro ? remaining : _elapsed;

  String get displayTime => formatDuration(displayDuration);

  String get phaseLabel {
    if (_mode == StudyTimerMode.stopwatch) {
      return 'Stopwatch';
    }
    return _phase == PomodoroPhase.focus ? 'Focus' : 'Break';
  }

  static String formatDuration(Duration duration) {
    final totalSeconds = math.max(0, duration.inSeconds);
    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    final seconds = totalSeconds % 60;
    final mm = minutes.toString().padLeft(2, '0');
    final ss = seconds.toString().padLeft(2, '0');
    if (hours > 0) {
      return '${hours.toString().padLeft(2, '0')}:$mm:$ss';
    }
    return '$mm:$ss';
  }

  void start() {
    if (_isRunning) {
      return;
    }
    _isRunning = true;
    _timer?.cancel();
    _timer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => tick(const Duration(seconds: 1)),
    );
    notifyListeners();
  }

  void pause() {
    if (!_isRunning && _timer == null) {
      return;
    }
    _timer?.cancel();
    _timer = null;
    _isRunning = false;
    notifyListeners();
  }

  void toggleRunning() {
    if (_isRunning) {
      pause();
    } else {
      start();
    }
  }

  void reset() {
    _timer?.cancel();
    _timer = null;
    _isRunning = false;
    _elapsed = Duration.zero;
    notifyListeners();
  }

  void setMode(StudyTimerMode nextMode) {
    if (_mode == nextMode) {
      return;
    }
    _timer?.cancel();
    _timer = null;
    _isRunning = false;
    _mode = nextMode;
    _elapsed = Duration.zero;
    if (nextMode == StudyTimerMode.pomodoro) {
      _phase = PomodoroPhase.focus;
    }
    notifyListeners();
  }

  void toggleMode() {
    setMode(
      _mode == StudyTimerMode.pomodoro
          ? StudyTimerMode.stopwatch
          : StudyTimerMode.pomodoro,
    );
  }

  void switchPhase() {
    if (_mode != StudyTimerMode.pomodoro) {
      return;
    }
    _phase = _phase == PomodoroPhase.focus
        ? PomodoroPhase.breakTime
        : PomodoroPhase.focus;
    _elapsed = Duration.zero;
    notifyListeners();
  }

  /// Advances timer state by [delta]. Exposed for deterministic unit testing.
  void tick(Duration delta) {
    if (!_isRunning || delta <= Duration.zero) {
      return;
    }
    _elapsed += delta;
    if (_mode == StudyTimerMode.pomodoro && _elapsed >= phaseDuration) {
      if (_phase == PomodoroPhase.focus) {
        _completedFocusSessions++;
      }
      if (autoSwitchPhase) {
        final overflow = _elapsed - phaseDuration;
        _phase = _phase == PomodoroPhase.focus
            ? PomodoroPhase.breakTime
            : PomodoroPhase.focus;
        _elapsed = overflow < phaseDuration ? overflow : Duration.zero;
      } else {
        _elapsed = phaseDuration;
        _timer?.cancel();
        _timer = null;
        _isRunning = false;
      }
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _timer = null;
    _isRunning = false;
    super.dispose();
  }
}

/// Draggable minimalist floating Study Timer pill clamped inside [stageSize].
class StudyTimerPill extends StatefulWidget {
  const StudyTimerPill({
    super.key,
    required this.controller,
    required this.stageSize,
    required this.onClose,
    this.initialTop = 12.0,
  });

  final StudyTimerController controller;
  final Size stageSize;
  final VoidCallback onClose;
  final double initialTop;

  static const double edgeMargin = 10.0;
  static const double bottomClearance = 70.0;
  static const double preferredHeight = 52.0;
  static const double compactPreferredHeight = 96.0;

  @override
  State<StudyTimerPill> createState() => _StudyTimerPillState();
}

class _StudyTimerPillState extends State<StudyTimerPill> {
  final GlobalKey _pillKey = GlobalKey();
  Offset _position = const Offset(16, 16);
  bool _hasInitializedPosition = false;
  Size _measuredPillSize = const Size(292, StudyTimerPill.preferredHeight);

  double _maxAllowedWidth(Size stageSize) {
    return math.max(120.0, stageSize.width - StudyTimerPill.edgeMargin * 2);
  }

  Size _estimatePillSize(Size stageSize) {
    final maxWidth = _maxAllowedWidth(stageSize);
    final isCompact = maxWidth < 330.0;
    final estWidth = math.min(isCompact ? maxWidth : 376.0, maxWidth);
    final estHeight = isCompact
        ? StudyTimerPill.compactPreferredHeight
        : StudyTimerPill.preferredHeight;
    return Size(
      _measuredPillSize.width > 0
          ? math.min(_measuredPillSize.width, maxWidth)
          : estWidth,
      _measuredPillSize.height > 0 ? _measuredPillSize.height : estHeight,
    );
  }

  Offset _clampPosition(Offset raw, Size stageSize, Size pillSize) {
    const margin = StudyTimerPill.edgeMargin;
    final maxLeft = math.max(margin, stageSize.width - pillSize.width - margin);
    final maxTop = math.max(
      margin,
      stageSize.height - pillSize.height - StudyTimerPill.bottomClearance,
    );
    return Offset(
      raw.dx.clamp(margin, maxLeft).toDouble(),
      raw.dy.clamp(margin, maxTop).toDouble(),
    );
  }

  void _syncMeasuredSizeAndClamp() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      final box = _pillKey.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) {
        return;
      }
      final nextSize = box.size;
      final clamped = _clampPosition(_position, widget.stageSize, nextSize);
      if (nextSize != _measuredPillSize || clamped != _position) {
        setState(() {
          _measuredPillSize = nextSize;
          _position = clamped;
        });
      }
    });
  }

  @override
  void initState() {
    super.initState();
    _syncMeasuredSizeAndClamp();
  }

  @override
  void didUpdateWidget(covariant StudyTimerPill oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.stageSize != widget.stageSize) {
      final estSize = _estimatePillSize(widget.stageSize);
      _position = _clampPosition(_position, widget.stageSize, estSize);
      _syncMeasuredSizeAndClamp();
    }
  }

  void _onDragUpdate(DragUpdateDetails details) {
    final pillSize = _estimatePillSize(widget.stageSize);
    setState(() {
      _position = _clampPosition(
        _position + details.delta,
        widget.stageSize,
        pillSize,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final maxWidth = _maxAllowedWidth(widget.stageSize);
    final isCompact = maxWidth < 360.0;

    if (!_hasInitializedPosition) {
      _hasInitializedPosition = true;
      final estSize = _estimatePillSize(widget.stageSize);
      final initialX = math.max(
        StudyTimerPill.edgeMargin,
        widget.stageSize.width - estSize.width - 16.0,
      );
      _position = _clampPosition(
        Offset(initialX, widget.initialTop),
        widget.stageSize,
        estSize,
      );
    } else {
      _position = _clampPosition(
        _position,
        widget.stageSize,
        _estimatePillSize(widget.stageSize),
      );
    }

    return Positioned(
      left: _position.dx,
      top: _position.dy,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: Material(
          key: _pillKey,
          color: Colors.transparent,
          child: GestureDetector(
            onPanUpdate: _onDragUpdate,
            child: ListenableBuilder(
              listenable: widget.controller,
              builder: (BuildContext context, _) {
                final c = widget.controller;
                final isFocus = c.mode == StudyTimerMode.pomodoro &&
                    c.phase == PomodoroPhase.focus;
                final isBreak = c.mode == StudyTimerMode.pomodoro &&
                    c.phase == PomodoroPhase.breakTime;

                final phaseChip = _PhaseBadge(
                  label: c.phaseLabel,
                  isActive: c.isRunning,
                  isBreak: isBreak,
                  onTap: c.mode == StudyTimerMode.pomodoro
                      ? c.switchPhase
                      : null,
                  tooltip: c.mode == StudyTimerMode.pomodoro
                      ? (isFocus
                          ? 'Switch to Break phase'
                          : 'Switch to Focus phase')
                      : 'Stopwatch mode',
                );

                final timeText = Text(
                  c.displayTime,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    color: tokens.primaryText,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                );

                final controls = <Widget>[
                  _TimerIconButton(
                    icon: c.isRunning ? Icons.pause : Icons.play_arrow,
                    tooltip: c.isRunning ? 'Pause timer' : 'Start timer',
                    color: c.isRunning ? tokens.accent : tokens.primaryText,
                    selected: c.isRunning,
                    onPressed: c.toggleRunning,
                  ),
                  _TimerIconButton(
                    icon: Icons.refresh,
                    tooltip: 'Reset timer',
                    color: tokens.secondaryText,
                    onPressed: c.reset,
                  ),
                  _TimerIconButton(
                    icon: c.mode == StudyTimerMode.pomodoro
                        ? Icons.timer_outlined
                        : Icons.hourglass_bottom_outlined,
                    tooltip: c.mode == StudyTimerMode.pomodoro
                        ? 'Switch to Stopwatch'
                        : 'Switch to Pomodoro',
                    color: tokens.secondaryText,
                    onPressed: c.toggleMode,
                  ),
                  _TimerIconButton(
                    icon: Icons.close,
                    tooltip: 'Close Study Timer',
                    color: tokens.secondaryText,
                    onPressed: widget.onClose,
                  ),
                ];

                final content = isCompact
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              Icon(
                                Icons.drag_indicator,
                                size: 18,
                                color: tokens.mutedText,
                              ),
                              const SizedBox(width: 4),
                              Flexible(child: phaseChip),
                              const SizedBox(width: 8),
                              timeText,
                            ],
                          ),
                          const SizedBox(height: 2),
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: controls,
                            ),
                          ),
                        ],
                      )
                    : SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            const SizedBox(width: 4),
                            Icon(
                              Icons.drag_indicator,
                              size: 18,
                              color: tokens.mutedText,
                            ),
                            const SizedBox(width: 4),
                            phaseChip,
                            const SizedBox(width: 10),
                            timeText,
                            const SizedBox(width: 8),
                            ...controls,
                          ],
                        ),
                      );

                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
                  decoration: BoxDecoration(
                    color: tokens.floatingToolbarSurface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: c.isRunning ? tokens.accent : tokens.hairlineDivider,
                      width: tokens.hairlineWidth,
                    ),
                    boxShadow: <BoxShadow>[
                      BoxShadow(
                        color: tokens.shadowColor,
                        blurRadius: 12,
                        offset: const Offset(0, 3),
                      ),
                    ],
                  ),
                  child: content,
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _PhaseBadge extends StatelessWidget {
  const _PhaseBadge({
    required this.label,
    required this.isActive,
    required this.isBreak,
    required this.tooltip,
    this.onTap,
  });

  final String label;
  final bool isActive;
  final bool isBreak;
  final String tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final isDark = tokens.mode == AppThemeMode.oledDark;
    final breakColor = isDark ? const Color(0xFF5FB892) : const Color(0xFF2E7D5B);
    final bgColor = isBreak
        ? breakColor.withValues(alpha: isDark ? 0.16 : 0.12)
        : (isActive ? tokens.accentSoft : tokens.cardSurface);
    final fgColor = isBreak
        ? breakColor
        : (isActive ? tokens.accent : tokens.secondaryText);

    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
          child: Center(
            widthFactor: 1.0,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              decoration: BoxDecoration(
                color: bgColor,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: isActive ? fgColor : tokens.hairlineDivider,
                  width: tokens.hairlineWidth,
                ),
              ),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: fgColor,
                      fontWeight: FontWeight.w600,
                    ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TimerIconButton extends StatelessWidget {
  const _TimerIconButton({
    required this.icon,
    required this.tooltip,
    required this.color,
    required this.onPressed,
    this.selected = false,
  });

  final IconData icon;
  final String tooltip;
  final Color color;
  final VoidCallback onPressed;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Tooltip(
      message: tooltip,
      child: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: selected ? tokens.accentSoft : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        child: IconButton(
          onPressed: onPressed,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          icon: Icon(icon, size: 19, color: color),
        ),
      ),
    );
  }
}
