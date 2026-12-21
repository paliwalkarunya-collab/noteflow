import 'dart:math' as math;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme_tokens.dart';
import '../../../core/theme/motion_tokens.dart';
import '../../../models/models.dart';
import '../editor_controller.dart';
import '../ink/lasso_engine.dart';

class DirectStickerOverlay extends StatefulWidget {
  const DirectStickerOverlay({
    super.key,
    required this.page,
    required this.editorController,
    required this.onPointerDownConsumed,
    required this.onObjectDragChanged,
  });

  final NotePage page;
  final EditorController editorController;
  final ValueChanged<int> onPointerDownConsumed;
  final ValueChanged<bool> onObjectDragChanged;

  @override
  State<DirectStickerOverlay> createState() => _DirectStickerOverlayState();
}

class _DirectStickerOverlayState extends State<DirectStickerOverlay>
    with SingleTickerProviderStateMixin {
  Rect? _dragStartBounds;
  Offset _moveDelta = Offset.zero;
  Rect? _resizePreviewBounds;
  LassoHandle? _activeHandle;

  late final AnimationController _stampController;
  late final CurvedAnimation _stampCurve;
  int _lastStampRevision = 0;

  bool get _isActivelyDragging => _dragStartBounds != null;

  @override
  void initState() {
    super.initState();
    _stampController = AnimationController(
      vsync: this,
      duration: MotionTokens.controls,
      value: 1.0,
    );
    _stampCurve = CurvedAnimation(
      parent: _stampController,
      curve: MotionTokens.backOut,
    );
    _lastStampRevision = widget.editorController.stampPulseRevision;
    widget.editorController.addListener(_onEditorChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MotionTokens.isDisabled(context)) {
      _stampController.duration = Duration.zero;
      _stampController.value = 1.0;
    } else {
      _stampController.duration = MotionTokens.controls;
    }
  }

  @override
  void didUpdateWidget(covariant DirectStickerOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.editorController != widget.editorController) {
      oldWidget.editorController.removeListener(_onEditorChanged);
      _lastStampRevision = widget.editorController.stampPulseRevision;
      widget.editorController.addListener(_onEditorChanged);
    }
  }

  void _onEditorChanged() {
    if (!mounted) {
      return;
    }
    final nextRev = widget.editorController.stampPulseRevision;
    if (nextRev != _lastStampRevision) {
      _lastStampRevision = nextRev;
      if (widget.editorController.selectedElementPageId == widget.page.id &&
          !MotionTokens.isDisabled(context)) {
        _stampController.forward(from: 0.0);
      }
    }
  }

  void _endDrag({bool commitMove = false, bool commitResize = false}) {
    final delta = _moveDelta;
    final toBounds = _resizePreviewBounds;
    final startBounds = _dragStartBounds;
    _dragStartBounds = null;
    _moveDelta = Offset.zero;
    _resizePreviewBounds = null;
    _activeHandle = null;
    widget.onObjectDragChanged(false);

    if (commitMove && delta.distance > 0.5) {
      widget.editorController.moveSelectedElementGroupBy(delta);
    } else if (commitResize &&
        toBounds != null &&
        startBounds != null &&
        toBounds != startBounds) {
      widget.editorController.scaleSelectedElementGroupToBounds(toBounds);
    } else {
      widget.editorController.clearStickerDragPreview();
    }
  }

  @override
  void dispose() {
    widget.editorController.removeListener(_onEditorChanged);
    _stampCurve.dispose();
    _stampController.dispose();
    if (_dragStartBounds != null) {
      widget.onObjectDragChanged(false);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final editor = widget.editorController;
    if (editor.selectedElementGroupId == null ||
        editor.selectedElementPageId != widget.page.id) {
      return const SizedBox.shrink();
    }
    final baseBounds = editor.selectedElementGroupBounds;
    if (baseBounds == null) {
      return const SizedBox.shrink();
    }

    final tokens = context.tokens;
    final pageSize = widget.page.effectiveLogicalSize;
    final activeBounds = _resizePreviewBounds ??
        baseBounds.shift(_moveDelta);
    const handleHitSize = 44.0;
    const pillHeight = 46.0;
    final showPillBelow = activeBounds.top < pillHeight + 14.0;

    return Stack(
      clipBehavior: Clip.none,
      children: <Widget>[
        // Move body inside the sticker selection frame.
        Positioned(
          left: activeBounds.left,
          top: activeBounds.top,
          width: math.max(24.0, activeBounds.width),
          height: math.max(24.0, activeBounds.height),
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (PointerDownEvent e) =>
                widget.onPointerDownConsumed(e.pointer),
            child: GestureDetector(
              key: ValueKey<String>(
                'sticker-move-frame-${editor.selectedElementGroupId}',
              ),
              behavior: HitTestBehavior.opaque,
              dragStartBehavior: DragStartBehavior.down,
              onPanStart: (_) {
                setState(() {
                  _dragStartBounds = baseBounds;
                  _moveDelta = Offset.zero;
                  _resizePreviewBounds = null;
                  _activeHandle = null;
                });
                widget.onObjectDragChanged(true);
              },
              onPanUpdate: (DragUpdateDetails d) {
                setState(() => _moveDelta += d.delta);
                editor.setStickerDragPreview(_moveDelta);
              },
              onPanEnd: (_) => _endDrag(commitMove: true),
              onPanCancel: () => _endDrag(),
              child: ScaleTransition(
                scale: Tween<double>(begin: 1.08, end: 1.0).animate(_stampCurve),
                child: AnimatedScale(
                  scale: _isActivelyDragging && !MotionTokens.isDisabled(context)
                      ? 1.02
                      : 1.0,
                  duration: MotionTokens.resolveDuration(
                    context,
                    MotionTokens.lift,
                  ),
                  curve: MotionTokens.power3Out,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: tokens.accent.withValues(alpha: 0.05),
                      border: Border.all(
                        color: tokens.accent,
                        width: 1.75,
                      ),
                      borderRadius: BorderRadius.circular(4),
                      boxShadow: _isActivelyDragging
                          ? <BoxShadow>[
                              BoxShadow(
                                color: tokens.shadowColor,
                                blurRadius: 12,
                                offset: const Offset(0, 4),
                              ),
                            ]
                          : null,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        // 4 large >= 44x44px corner resize handles.
        for (final handle in LassoHandle.values)
          _buildCornerHandle(
            handle: handle,
            bounds: activeBounds,
            baseBounds: baseBounds,
            handleHitSize: handleHitSize,
            tokens: tokens,
          ),
        // Floating pill: Duplicate, Delete, Ungroup.
        Positioned(
          left: activeBounds.left
              .clamp(6.0, math.max(6.0, pageSize.width - 210.0))
              .toDouble(),
          top: showPillBelow
              ? activeBounds.bottom + 10.0
              : activeBounds.top - pillHeight - 10.0,
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (PointerDownEvent e) =>
                widget.onPointerDownConsumed(e.pointer),
            child: Material(
              elevation: 6,
              color: const Color(0xFF1E222B),
              borderRadius: BorderRadius.circular(14),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    _StickerPillAction(
                      key: const ValueKey<String>('sticker-duplicate-button'),
                      icon: Icons.copy_outlined,
                      label: 'Duplicate',
                      onTap: editor.duplicateSelectedElementGroup,
                    ),
                    _StickerPillAction(
                      key: const ValueKey<String>('sticker-ungroup-button'),
                      icon: Icons.link_off_rounded,
                      label: 'Ungroup',
                      onTap: editor.ungroupSelectedElementGroup,
                    ),
                    _StickerPillAction(
                      key: const ValueKey<String>('sticker-delete-button'),
                      icon: Icons.delete_outline_rounded,
                      label: 'Delete',
                      iconColor: const Color(0xFFFF6B6B),
                      onTap: editor.deleteSelectedElementGroup,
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

  Widget _buildCornerHandle({
    required LassoHandle handle,
    required Rect bounds,
    required Rect baseBounds,
    required double handleHitSize,
    required AppThemeTokens tokens,
  }) {
    final pos = handlePosition(bounds, handle);
    return Positioned(
      left: pos.dx - handleHitSize * 0.5,
      top: pos.dy - handleHitSize * 0.5,
      width: handleHitSize,
      height: handleHitSize,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (PointerDownEvent e) =>
            widget.onPointerDownConsumed(e.pointer),
        child: GestureDetector(
          key: ValueKey<String>('sticker-handle-${handle.name}'),
          behavior: HitTestBehavior.opaque,
          dragStartBehavior: DragStartBehavior.down,
          onPanStart: (_) {
            setState(() {
              _dragStartBounds = baseBounds;
              _resizePreviewBounds = baseBounds;
              _moveDelta = Offset.zero;
              _activeHandle = handle;
            });
            widget.onObjectDragChanged(true);
          },
          onPanUpdate: (DragUpdateDetails d) {
            final cur = _resizePreviewBounds ?? baseBounds;
            final currentHandle = _activeHandle ?? handle;
            final currentCorner = handlePosition(cur, currentHandle) + d.delta;
            final next = resizeBoundsFromHandle(
              cur,
              currentHandle,
              currentCorner,
              minSize: 24.0,
            );
            setState(() => _resizePreviewBounds = next);
            widget.editorController.setStickerResizePreview(next);
          },
          onPanEnd: (_) => _endDrag(commitResize: true),
          onPanCancel: () => _endDrag(),
          child: Center(
            child: Container(
              width: 14,
              height: 14,
              decoration: BoxDecoration(
                color: tokens.accent,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 2.0),
                boxShadow: <BoxShadow>[
                  BoxShadow(
                    color: tokens.shadowColor,
                    blurRadius: 4,
                    offset: const Offset(0, 1),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StickerPillAction extends StatelessWidget {
  const _StickerPillAction({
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
