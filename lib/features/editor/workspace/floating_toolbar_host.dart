import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../models/models.dart';
import '../../../state/noteflow_controller.dart';
import '../dockable_toolbar.dart';
import '../editor_controller.dart';

/// Minimum margin in logical pixels kept between a floating toolbar and stage edges.
const double kFloatingToolbarEdgeMargin = 8.0;

/// Clamps a floating toolbar top-left [raw] offset strictly inside [stageSize]
/// with at least [margin] pixels clearance on every edge.
Offset clampFloatingToolbarOffset({
  required Offset raw,
  required Size stageSize,
  required Size toolbarSize,
  double margin = kFloatingToolbarEdgeMargin,
}) {
  final safeMargin = math.max(0.0, margin);
  final maxLeft = math.max(safeMargin, stageSize.width - toolbarSize.width - safeMargin);
  final maxTop = math.max(safeMargin, stageSize.height - toolbarSize.height - safeMargin);
  final dx = raw.dx.isFinite ? raw.dx : safeMargin;
  final dy = raw.dy.isFinite ? raw.dy : safeMargin;
  return Offset(
    dx.clamp(safeMargin, maxLeft).toDouble(),
    dy.clamp(safeMargin, maxTop).toDouble(),
  );
}

/// Computes the default centered-top starting offset for a floating toolbar.
Offset defaultFloatingToolbarOffset({
  required Size stageSize,
  required Size toolbarSize,
  double margin = kFloatingToolbarEdgeMargin,
}) {
  final rawX = (stageSize.width - toolbarSize.width) * 0.5;
  return clampFloatingToolbarOffset(
    raw: Offset(rawX, math.max(margin, 12.0)),
    stageSize: stageSize,
    toolbarSize: toolbarSize,
    margin: margin,
  );
}

/// Positions and drags [DockableToolbar] freely over the canvas stage while
/// keeping it strictly clamped inside [stageSize] and persisting final offsets.
class FloatingToolbarHost extends StatefulWidget {
  const FloatingToolbarHost({
    super.key,
    required this.stageSize,
    required this.noteflowController,
    required this.editorController,
    required this.onBack,
    required this.onResetZoom,
    this.onOpenPageGrid,
    this.onInsertImage,
    this.onCameraScan,
    this.onRecordOnPage,
    this.resolveStampCenter,
    this.toggleColorPaletteListenable,
  });

  final Size stageSize;
  final NoteflowController noteflowController;
  final EditorController editorController;
  final VoidCallback onBack;
  final VoidCallback onResetZoom;
  final VoidCallback? onOpenPageGrid;
  final VoidCallback? onInsertImage;
  final VoidCallback? onCameraScan;
  final VoidCallback? onRecordOnPage;
  final Offset? Function(NotePage page)? resolveStampCenter;
  final Listenable? toggleColorPaletteListenable;

  @override
  State<FloatingToolbarHost> createState() => _FloatingToolbarHostState();
}

class _FloatingToolbarHostState extends State<FloatingToolbarHost> {
  final GlobalKey _toolbarKey = GlobalKey();
  final ValueNotifier<int> _dismissPopoverSignal = ValueNotifier<int>(0);

  Offset? _localOffset;
  bool _isDragging = false;
  Size _measuredSize = const Size(300, 54);
  double? _lastPersistedX;
  double? _lastPersistedY;

  @override
  void dispose() {
    _dismissPopoverSignal.dispose();
    super.dispose();
  }

  double _maxToolbarWidth(Size stageSize) {
    return math.max(
      120.0,
      stageSize.width - kFloatingToolbarEdgeMargin * 2,
    );
  }

  Size _effectiveToolbarSize(Size stageSize) {
    final maxWidth = _maxToolbarWidth(stageSize);
    final width = _measuredSize.width > 0
        ? math.min(_measuredSize.width, maxWidth)
        : maxWidth;
    final height = _measuredSize.height > 0 ? _measuredSize.height : 54.0;
    return Size(width, height);
  }

  Offset _resolvedOffset(Size stageSize) {
    final settings = widget.noteflowController.settings;
    final toolbarSize = _effectiveToolbarSize(stageSize);
    final raw = _localOffset ??
        ((settings.floatingToolbarX != null &&
                settings.floatingToolbarY != null)
            ? Offset(settings.floatingToolbarX!, settings.floatingToolbarY!)
            : defaultFloatingToolbarOffset(
                stageSize: stageSize,
                toolbarSize: toolbarSize,
              ));
    return clampFloatingToolbarOffset(
      raw: raw,
      stageSize: stageSize,
      toolbarSize: toolbarSize,
    );
  }

  void _dismissPopovers() {
    _dismissPopoverSignal.value++;
  }

  void _scheduleMeasureAndClamp() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      final box = _toolbarKey.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) {
        return;
      }
      final nextSize = box.size;
      final sizeChanged = (nextSize.width - _measuredSize.width).abs() > 0.5 ||
          (nextSize.height - _measuredSize.height).abs() > 0.5;
      final baseOffset = _localOffset ?? _resolvedOffset(widget.stageSize);
      final clamped = clampFloatingToolbarOffset(
        raw: baseOffset,
        stageSize: widget.stageSize,
        toolbarSize: nextSize,
      );
      if (sizeChanged || (_localOffset != null && clamped != _localOffset)) {
        setState(() {
          _measuredSize = nextSize;
          if (_localOffset != null) {
            _localOffset = clamped;
          }
        });
      }
    });
  }

  @override
  void initState() {
    super.initState();
    _lastPersistedX = widget.noteflowController.settings.floatingToolbarX;
    _lastPersistedY = widget.noteflowController.settings.floatingToolbarY;
    _scheduleMeasureAndClamp();
  }

  @override
  void didUpdateWidget(covariant FloatingToolbarHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    final settings = widget.noteflowController.settings;
    if (!_isDragging &&
        (settings.floatingToolbarX != _lastPersistedX ||
            settings.floatingToolbarY != _lastPersistedY)) {
      _lastPersistedX = settings.floatingToolbarX;
      _lastPersistedY = settings.floatingToolbarY;
      _localOffset = null;
    }
    if (oldWidget.stageSize != widget.stageSize) {
      _dismissPopovers();
      if (_localOffset != null) {
        _localOffset = clampFloatingToolbarOffset(
          raw: _localOffset!,
          stageSize: widget.stageSize,
          toolbarSize: _effectiveToolbarSize(widget.stageSize),
        );
      }
      _scheduleMeasureAndClamp();
    }
  }

  void _handleDragStart(DragStartDetails details) {
    _dismissPopovers();
    setState(() {
      _isDragging = true;
      _localOffset = _resolvedOffset(widget.stageSize);
    });
  }

  void _handleDragUpdate(DragUpdateDetails details) {
    final base = _localOffset ?? _resolvedOffset(widget.stageSize);
    final clamped = clampFloatingToolbarOffset(
      raw: base + details.delta,
      stageSize: widget.stageSize,
      toolbarSize: _effectiveToolbarSize(widget.stageSize),
    );
    setState(() {
      _localOffset = clamped;
    });
  }

  void _handleDragEnd() {
    final finalOffset = _resolvedOffset(widget.stageSize);
    _lastPersistedX = finalOffset.dx;
    _lastPersistedY = finalOffset.dy;
    setState(() {
      _isDragging = false;
      _localOffset = finalOffset;
    });
    widget.noteflowController.setFloatingToolbarPosition(
      finalOffset.dx,
      finalOffset.dy,
    );
  }

  @override
  Widget build(BuildContext context) {
    final offset = _resolvedOffset(widget.stageSize);
    final maxWidth = _maxToolbarWidth(widget.stageSize);

    return Positioned(
      left: offset.dx,
      top: offset.dy,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: KeyedSubtree(
          key: _toolbarKey,
          child: RepaintBoundary(
            child: DockableToolbar(
              noteflowController: widget.noteflowController,
              editorController: widget.editorController,
              onBack: widget.onBack,
              onResetZoom: widget.onResetZoom,
              onOpenPageGrid: widget.onOpenPageGrid,
              onInsertImage: widget.onInsertImage,
              onCameraScan: widget.onCameraScan,
              onRecordOnPage: widget.onRecordOnPage,
              resolveStampCenter: widget.resolveStampCenter,
              dismissPopoverListenable: _dismissPopoverSignal,
              toggleColorPaletteListenable: widget.toggleColorPaletteListenable,
              onFloatDragStart: _handleDragStart,
              onFloatDragUpdate: _handleDragUpdate,
              onFloatDragEnd: (_) => _handleDragEnd(),
              onFloatDragCancel: _handleDragEnd,
            ),
          ),
        ),
      ),
    );
  }
}
