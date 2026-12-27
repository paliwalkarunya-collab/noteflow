import 'dart:async' show Timer;
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme_tokens.dart';
import '../../core/theme/motion_tokens.dart';
import '../../models/models.dart';
import '../../state/noteflow_controller.dart';
import 'editor_controller.dart';
import 'elements/elements_tray_popover.dart';
import 'hardware/apple_pencil_settings_dialog.dart';
import 'workspace/brush_presets_sheet.dart';
import 'workspace/customize_toolbar_dialog.dart';
import 'workspace/hsv_color_picker.dart';

enum _ToolPopoverKind {
  pen,
  highlighter,
  eraser,
  lasso,
  tape,
  text,
  elements,
  color,
}

class DockableToolbar extends StatefulWidget {
  const DockableToolbar({
    super.key,
    required this.noteflowController,
    required this.editorController,
    required this.onBack,
    required this.onResetZoom,
    this.onOpenPageGrid,
    this.onInsertImage,
    this.onCameraScan,
    this.onRecordOnPage,
    this.resolveStampCenter,
    this.dismissPopoverListenable,
    this.toggleColorPaletteListenable,
    this.onFloatDragStart,
    this.onFloatDragUpdate,
    this.onFloatDragEnd,
    this.onFloatDragCancel,
  });

  final NoteflowController noteflowController;
  final EditorController editorController;
  final VoidCallback onBack;
  final VoidCallback onResetZoom;
  final VoidCallback? onOpenPageGrid;
  final VoidCallback? onInsertImage;
  final VoidCallback? onCameraScan;
  final VoidCallback? onRecordOnPage;
  final Offset? Function(NotePage page)? resolveStampCenter;
  final Listenable? dismissPopoverListenable;
  final Listenable? toggleColorPaletteListenable;
  final GestureDragStartCallback? onFloatDragStart;
  final GestureDragUpdateCallback? onFloatDragUpdate;
  final GestureDragEndCallback? onFloatDragEnd;
  final GestureDragCancelCallback? onFloatDragCancel;

  @override
  State<DockableToolbar> createState() => _DockableToolbarState();
}

class _DockableToolbarState extends State<DockableToolbar> {
  final GlobalKey _penKey = GlobalKey();
  final GlobalKey _highlighterKey = GlobalKey();
  final GlobalKey _eraserKey = GlobalKey();
  final GlobalKey _lassoKey = GlobalKey();
  final GlobalKey _tapeKey = GlobalKey();
  final GlobalKey _textKey = GlobalKey();
  final GlobalKey _elementsKey = GlobalKey();
  final GlobalKey _addColorKey = GlobalKey();
  final List<GlobalKey> _colorDotKeys = List<GlobalKey>.generate(
    5,
    (_) => GlobalKey(),
  );

  OverlayEntry? _popoverEntry;
  _ToolPopoverKind? _openPopover;
  int? _editingColorSlotIndex;
  Timer? _colorDoubleTapTimer;
  int? _lastColorDotTapIndex;
  int? _pulseSlotIndex;
  int _pulseToken = 0;
  ToolbarDockEdge? _lastDockEdge;
  Size? _lastViewportSize;

  @override
  void initState() {
    super.initState();
    widget.dismissPopoverListenable?.addListener(_onExternalDismiss);
    widget.toggleColorPaletteListenable?.addListener(_onToggleColorPalette);
  }

  @override
  void didUpdateWidget(covariant DockableToolbar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.dismissPopoverListenable != widget.dismissPopoverListenable) {
      oldWidget.dismissPopoverListenable?.removeListener(_onExternalDismiss);
      widget.dismissPopoverListenable?.addListener(_onExternalDismiss);
    }
    if (oldWidget.toggleColorPaletteListenable !=
        widget.toggleColorPaletteListenable) {
      oldWidget.toggleColorPaletteListenable
          ?.removeListener(_onToggleColorPalette);
      widget.toggleColorPaletteListenable?.addListener(_onToggleColorPalette);
    }
  }

  void _onExternalDismiss() {
    if (_popoverEntry != null) {
      _closePopover();
    }
  }

  void _onToggleColorPalette() {
    if (!mounted) {
      return;
    }
    if (_popoverEntry != null) {
      _closePopover();
      return;
    }
    final targetKind = widget.editorController.activeTool ==
            StrokeToolType.highlighter
        ? _ToolPopoverKind.highlighter
        : _ToolPopoverKind.pen;
    _togglePopover(targetKind);
  }

  @override
  void dispose() {
    _colorDoubleTapTimer?.cancel();
    _colorDoubleTapTimer = null;
    widget.dismissPopoverListenable?.removeListener(_onExternalDismiss);
    widget.toggleColorPaletteListenable?.removeListener(_onToggleColorPalette);
    _closePopover(notify: false);
    super.dispose();
  }

  void _closePopover({bool notify = true}) {
    final hadPopover = _popoverEntry != null;
    _popoverEntry?.remove();
    _popoverEntry = null;
    _openPopover = null;
    _editingColorSlotIndex = null;
    if (hadPopover && notify && mounted) {
      setState(() {});
    }
  }

  GlobalKey _keyForPopover(_ToolPopoverKind kind) {
    switch (kind) {
      case _ToolPopoverKind.pen:
        return _penKey;
      case _ToolPopoverKind.highlighter:
        return _highlighterKey;
      case _ToolPopoverKind.eraser:
        return _eraserKey;
      case _ToolPopoverKind.lasso:
        return _lassoKey;
      case _ToolPopoverKind.tape:
        return _tapeKey;
      case _ToolPopoverKind.text:
        return _textKey;
      case _ToolPopoverKind.elements:
        return _elementsKey;
      case _ToolPopoverKind.color:
        return _addColorKey;
    }
  }

  void _togglePopover(
    _ToolPopoverKind kind, {
    int? editingColorSlotIndex,
    GlobalKey? anchorKeyOverride,
  }) {
    final sameColorSlot = kind == _ToolPopoverKind.color &&
        _openPopover == _ToolPopoverKind.color &&
        _editingColorSlotIndex == editingColorSlotIndex;
    if (_openPopover == kind &&
        (kind != _ToolPopoverKind.color || sameColorSlot)) {
      _closePopover();
      return;
    }
    _closePopover(notify: false);

    final anchorContext =
        (anchorKeyOverride ?? _keyForPopover(kind)).currentContext;
    final overlay = Overlay.maybeOf(context);
    if (anchorContext == null || overlay == null) {
      return;
    }
    final renderBox = anchorContext.findRenderObject() as RenderBox?;
    if (renderBox == null || !renderBox.hasSize) {
      return;
    }

    final anchorTopLeft = renderBox.localToGlobal(Offset.zero);
    final anchorRect = anchorTopLeft & renderBox.size;
    final dockEdge = widget.noteflowController.settings.toolbarDockEdge;

    _openPopover = kind;
    _editingColorSlotIndex = editingColorSlotIndex;
    _popoverEntry = OverlayEntry(
      builder: (BuildContext overlayContext) {
        return _AnchoredToolPopover(
          anchorRect: anchorRect,
          dockEdge: dockEdge,
          kind: kind,
          noteflowController: widget.noteflowController,
          editorController: widget.editorController,
          onDismiss: _closePopover,
          initialEditingColorSlotIndex: editingColorSlotIndex,
          resolveStampCenter: widget.resolveStampCenter,
          onInsertImage: widget.onInsertImage == null
              ? null
              : () {
                  _closePopover();
                  widget.onInsertImage?.call();
                },
          onOpenBrushManager: () {
            _closePopover();
            if (!mounted) {
              return;
            }
            showBrushPresetsSheet(
              context,
              noteflowController: widget.noteflowController,
              editorController: widget.editorController,
            );
          },
        );
      },
    );
    overlay.insert(_popoverEntry!);
    if (mounted) {
      setState(() {});
    }
  }

  void _handleRailColorDotTap(int slotIndex, int colorValue) {
    widget.editorController.setActiveColorValue(colorValue);
    final isDoubleTap = _lastColorDotTapIndex == slotIndex &&
        (_colorDoubleTapTimer?.isActive ?? false);
    _colorDoubleTapTimer?.cancel();
    _colorDoubleTapTimer = null;
    if (isDoubleTap) {
      _lastColorDotTapIndex = null;
      setState(() {
        _pulseSlotIndex = slotIndex;
        _pulseToken++;
      });
      _togglePopover(
        _ToolPopoverKind.color,
        editingColorSlotIndex: slotIndex,
        anchorKeyOverride:
            slotIndex < _colorDotKeys.length ? _colorDotKeys[slotIndex] : null,
      );
    } else {
      _lastColorDotTapIndex = slotIndex;
      _colorDoubleTapTimer = Timer(const Duration(milliseconds: 350), () {
        _lastColorDotTapIndex = null;
        _colorDoubleTapTimer = null;
      });
    }
  }

  void _handleRailColorDotLongPress(int slotIndex) {
    final current = List<int>.from(
      widget.noteflowController.settings.customPaletteColors,
    );
    if (current.length <= 1 || slotIndex < 0 || slotIndex >= current.length) {
      return;
    }
    current.removeAt(slotIndex);
    widget.noteflowController.setCustomPaletteColors(current);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Removed color slot.')),
      );
    }
  }

  void _handleToolTap(StrokeToolType tool, _ToolPopoverKind popoverKind) {
    final editor = widget.editorController;
    final alreadyActive = !editor.isPanMode &&
        !editor.isLassoMode &&
        !editor.isTapeMode &&
        !editor.isTextMode &&
        editor.activeTool == tool;
    if (alreadyActive) {
      _togglePopover(popoverKind);
    } else {
      _closePopover(notify: false);
      editor.setActiveTool(tool);
    }
  }

  void _handleLassoTap() {
    final editor = widget.editorController;
    final alreadyActive = !editor.isPanMode &&
        editor.isLassoMode &&
        !editor.isTapeMode &&
        !editor.isTextMode;
    if (alreadyActive) {
      _togglePopover(_ToolPopoverKind.lasso);
    } else {
      _closePopover(notify: false);
      editor.selectLassoTool();
    }
  }

  void _handleTapeTap() {
    final editor = widget.editorController;
    final alreadyActive =
        !editor.isPanMode && editor.isTapeMode && !editor.isTextMode;
    if (alreadyActive) {
      _togglePopover(_ToolPopoverKind.tape);
    } else {
      _closePopover(notify: false);
      editor.selectTapeTool();
    }
  }

  void _handleTextTap() {
    final editor = widget.editorController;
    final alreadyActive = !editor.isPanMode && editor.isTextMode;
    if (alreadyActive) {
      _togglePopover(_ToolPopoverKind.text);
    } else {
      _closePopover(notify: false);
      editor.selectTextTool();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final noteflowController = widget.noteflowController;
    final editorController = widget.editorController;
    final dockEdge = noteflowController.settings.toolbarDockEdge;
    final viewportSize = MediaQuery.sizeOf(context);
    final layoutChanged =
        (_lastDockEdge != null && _lastDockEdge != dockEdge) ||
            (_lastViewportSize != null && _lastViewportSize != viewportSize);
    if (layoutChanged && _popoverEntry != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _closePopover();
        }
      });
    }
    _lastDockEdge = dockEdge;
    _lastViewportSize = viewportSize;

    final isFloating = dockEdge == ToolbarDockEdge.floating;
    final isHorizontal = dockEdge == ToolbarDockEdge.top ||
        dockEdge == ToolbarDockEdge.bottom ||
        isFloating;
    final paletteColors = noteflowController.settings.customPaletteColors;
    final quickCycleColors = paletteColors.take(5).toList(growable: false);
    final page = editorController.currentPage;
    final pencilOnly = noteflowController.settings.applePencilOnly;
    final eraserTooltip = editorController.eraserMode == EraserMode.precision
        ? 'Precision Eraser'
        : 'Stroke Eraser';
    final toolOrder = noteflowController.settings.toolbarToolOrder;
    final hiddenTools = noteflowController.settings.hiddenToolbarTools.toSet();

    Widget? buildConfiguredTool(String id) {
      if (hiddenTools.contains(id)) {
        return null;
      }
      switch (id) {
        case ToolbarToolIds.hand:
          return _ToolbarIconButton(
            icon: Icons.pan_tool_outlined,
            tooltip: editorController.isPanMode
                ? 'Pan mode active (tap to draw)'
                : 'Pan mode',
            isSelected: editorController.isPanMode,
            onPressed: () {
              _closePopover(notify: false);
              editorController.togglePanMode();
            },
          );
        case ToolbarToolIds.pen:
          return _ToolbarIconButton(
            key: _penKey,
            icon: Icons.edit_outlined,
            tooltip: 'Pen',
            isSelected: !editorController.isPanMode &&
                !editorController.isLassoMode &&
                !editorController.isTapeMode &&
                !editorController.isTextMode &&
                editorController.activeTool == StrokeToolType.pen,
            showChevronDot: !editorController.isPanMode &&
                !editorController.isLassoMode &&
                !editorController.isTapeMode &&
                !editorController.isTextMode &&
                editorController.activeTool == StrokeToolType.pen,
            onPressed: () =>
                _handleToolTap(StrokeToolType.pen, _ToolPopoverKind.pen),
          );
        case ToolbarToolIds.highlighter:
          return _ToolbarIconButton(
            key: _highlighterKey,
            icon: Icons.brush_outlined,
            tooltip: 'Highlighter',
            isSelected: !editorController.isPanMode &&
                !editorController.isLassoMode &&
                !editorController.isTapeMode &&
                !editorController.isTextMode &&
                editorController.activeTool == StrokeToolType.highlighter,
            showChevronDot: !editorController.isPanMode &&
                !editorController.isLassoMode &&
                !editorController.isTapeMode &&
                !editorController.isTextMode &&
                editorController.activeTool == StrokeToolType.highlighter,
            onPressed: () => _handleToolTap(
              StrokeToolType.highlighter,
              _ToolPopoverKind.highlighter,
            ),
          );
        case ToolbarToolIds.eraser:
          return _ToolbarIconButton(
            key: _eraserKey,
            icon: Icons.cleaning_services_outlined,
            tooltip: eraserTooltip,
            isSelected: !editorController.isPanMode &&
                !editorController.isLassoMode &&
                !editorController.isTapeMode &&
                !editorController.isTextMode &&
                editorController.activeTool == StrokeToolType.eraser,
            showChevronDot: !editorController.isPanMode &&
                !editorController.isLassoMode &&
                !editorController.isTapeMode &&
                !editorController.isTextMode &&
                editorController.activeTool == StrokeToolType.eraser,
            onPressed: () =>
                _handleToolTap(StrokeToolType.eraser, _ToolPopoverKind.eraser),
          );
        case ToolbarToolIds.lasso:
          return _ToolbarIconButton(
            key: _lassoKey,
            icon: Icons.gesture_outlined,
            tooltip: 'Lasso',
            isSelected: !editorController.isPanMode &&
                editorController.isLassoMode &&
                !editorController.isTapeMode &&
                !editorController.isTextMode,
            showChevronDot: !editorController.isPanMode &&
                editorController.isLassoMode &&
                !editorController.isTapeMode &&
                !editorController.isTextMode,
            onPressed: _handleLassoTap,
          );
        case ToolbarToolIds.tape:
          return _ToolbarIconButton(
            key: _tapeKey,
            icon: Icons.crop_16_9_outlined,
            tooltip:
                editorController.isStudyMode ? 'Tape (Study Mode)' : 'Tape',
            isSelected: !editorController.isPanMode &&
                editorController.isTapeMode &&
                !editorController.isTextMode,
            showChevronDot: !editorController.isPanMode &&
                editorController.isTapeMode &&
                !editorController.isTextMode,
            onPressed: _handleTapeTap,
          );
        case ToolbarToolIds.text:
          return _ToolbarIconButton(
            key: _textKey,
            icon: Icons.text_fields_rounded,
            tooltip: 'Text & Paste',
            isSelected:
                !editorController.isPanMode && editorController.isTextMode,
            showChevronDot:
                !editorController.isPanMode && editorController.isTextMode,
            onPressed: _handleTextTap,
          );
        case ToolbarToolIds.elements:
          return _ToolbarIconButton(
            key: _elementsKey,
            icon: Icons.widgets_outlined,
            tooltip: 'Elements & Stickers',
            isSelected: _openPopover == _ToolPopoverKind.elements,
            onPressed: () => _togglePopover(_ToolPopoverKind.elements),
          );
        case ToolbarToolIds.image:
          if (widget.onInsertImage == null) {
            return null;
          }
          return _ToolbarIconButton(
            key: const ValueKey<String>('toolbar-insert-image'),
            icon: Icons.add_photo_alternate_outlined,
            tooltip: 'Insert Image',
            onPressed: () {
              _closePopover(notify: false);
              widget.onInsertImage?.call();
            },
          );
        case ToolbarToolIds.scan:
          if (widget.onCameraScan == null) {
            return null;
          }
          return _ToolbarIconButton(
            key: const ValueKey<String>('toolbar-camera-scan'),
            icon: Icons.document_scanner_outlined,
            tooltip: 'Scan Document',
            onPressed: () {
              _closePopover(notify: false);
              widget.onCameraScan?.call();
            },
          );
        case ToolbarToolIds.pageAudio:
          if (widget.onRecordOnPage == null) {
            return null;
          }
          return _ToolbarIconButton(
            key: const ValueKey<String>('toolbar-record-on-page'),
            icon: Icons.mic_none_outlined,
            tooltip: 'Record on Page',
            onPressed: () {
              _closePopover(notify: false);
              widget.onRecordOnPage?.call();
            },
          );
        default:
          return null;
      }
    }

    final items = <Widget>[
      for (final id in toolOrder)
        if (buildConfiguredTool(id) case final Widget w) w,
      if (editorController.hasLassoClipboard)
        _ToolbarIconButton(
          key: const ValueKey<String>('toolbar-paste-selection'),
          icon: Icons.content_paste_rounded,
          tooltip: 'Paste selection',
          onPressed: () {
            _closePopover(notify: false);
            final cur = editorController.currentPage;
            final center = cur != null ? widget.resolveStampCenter?.call(cur) : null;
            editorController.pasteLassoClipboard(targetCenter: center);
          },
        ),
      _ToolbarDivider(isHorizontal: isHorizontal),
      _ToolbarIconButton(
        icon: Icons.style_outlined,
        tooltip: 'Brush Presets',
        onPressed: () {
          _closePopover(notify: false);
          showBrushPresetsSheet(
            context,
            noteflowController: noteflowController,
            editorController: editorController,
          );
        },
      ),
      for (var i = 0; i < quickCycleColors.length; i++)
        KeyedSubtree(
          key: i < _colorDotKeys.length ? _colorDotKeys[i] : null,
          child: _ColorSwatchButton(
            key: ValueKey<String>('rail-color-dot-$i'),
            colorValue: quickCycleColors[i],
            isSelected: editorController.activeColorValue == quickCycleColors[i],
            pulseToken: _pulseSlotIndex == i ? _pulseToken : 0,
            onTap: () => _handleRailColorDotTap(i, quickCycleColors[i]),
            onLongPress: () => _handleRailColorDotLongPress(i),
          ),
        ),
      _ToolbarIconButton(
        key: _addColorKey,
        icon: Icons.add,
        tooltip: 'Custom color',
        isSelected: _openPopover == _ToolPopoverKind.color &&
            _editingColorSlotIndex == null,
        onPressed: () => _togglePopover(_ToolPopoverKind.color),
      ),
      _StrokeWidthButton(
        widthValue: editorController.strokeWidth,
        colorValue: editorController.activeColorValue,
        onTap: () {
          _closePopover(notify: false);
          _showStrokeWidthDialog(context);
        },
      ),
      _ToolbarDivider(isHorizontal: isHorizontal),
      _ToolbarIconButton(
        icon: pencilOnly
            ? Icons.do_not_touch_outlined
            : Icons.touch_app_outlined,
        tooltip: 'Apple Pencil only',
        isSelected: pencilOnly,
        onPressed: () => noteflowController.setApplePencilOnly(!pencilOnly),
      ),
      _ToolbarIconButton(
        icon: Icons.edit_attributes_outlined,
        tooltip: 'Apple Pencil gestures',
        onPressed: () {
          _closePopover(notify: false);
          showApplePencilSettingsDialog(
            context,
            noteflowController: noteflowController,
          );
        },
      ),
      ValueListenableBuilder<double>(
        valueListenable: editorController.zoomScaleNotifier,
        builder: (BuildContext context, double zoomScale, _) {
          return _ZoomResetBadge(
            zoomScale: zoomScale,
            onTap: widget.onResetZoom,
          );
        },
      ),
      if (page != null) _ModeBadge(page: page, isHorizontal: isHorizontal),
      _ToolbarIconButton(
        icon: Icons.layers_outlined,
        tooltip: 'Layers',
        isSelected: editorController.isLayersDrawerOpen,
        onPressed: () {
          _closePopover(notify: false);
          editorController.toggleLayersDrawer();
        },
      ),
    ];

    final dockMenuButton = PopupMenuButton<String>(
      tooltip: 'Dock toolbar edge',
      onSelected: (String value) {
        _closePopover(notify: false);
        if (value == 'customize') {
          showCustomizeToolbarDialog(
            context,
            controller: noteflowController,
          );
          return;
        }
        final edge = ToolbarDockEdge.values.firstWhere(
          (ToolbarDockEdge e) => e.name == value,
          orElse: () => dockEdge,
        );
        noteflowController.setToolbarDockEdge(edge);
      },
      constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
      itemBuilder: (BuildContext context) {
        const dockedEdges = <ToolbarDockEdge>[
          ToolbarDockEdge.top,
          ToolbarDockEdge.bottom,
          ToolbarDockEdge.left,
          ToolbarDockEdge.right,
        ];
        return <PopupMenuEntry<String>>[
          for (final edge in dockedEdges)
            PopupMenuItem<String>(
              value: edge.name,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(
                    edge == dockEdge ? Icons.check : _dockIcon(edge),
                    size: 18,
                    color: edge == dockEdge
                        ? tokens.accent
                        : tokens.secondaryText,
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      'Dock ${_dockLabel(edge)}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          const PopupMenuDivider(),
          PopupMenuItem<String>(
            value: ToolbarDockEdge.floating.name,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  dockEdge == ToolbarDockEdge.floating
                      ? Icons.check
                      : _dockIcon(ToolbarDockEdge.floating),
                  size: 18,
                  color: dockEdge == ToolbarDockEdge.floating
                      ? tokens.accent
                      : tokens.secondaryText,
                ),
                const SizedBox(width: 10),
                const Flexible(
                  child: Text(
                    'Float over canvas',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
          const PopupMenuDivider(),
          PopupMenuItem<String>(
            value: 'customize',
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  Icons.tune_rounded,
                  size: 18,
                  color: tokens.secondaryText,
                ),
                const SizedBox(width: 10),
                const Flexible(
                  child: Text(
                    'Customize Toolbar',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ];
      },
      child: SizedBox(
        width: 44,
        height: 44,
        child: Icon(
          Icons.view_quilt_outlined,
          size: 20,
          color: tokens.secondaryText,
        ),
      ),
    );

    final scrollItems = SingleChildScrollView(
      scrollDirection: isHorizontal ? Axis.horizontal : Axis.vertical,
      child: Flex(
        direction: isHorizontal ? Axis.horizontal : Axis.vertical,
        mainAxisSize: MainAxisSize.min,
        children: items,
      ),
    );

    final toolbarContent = Flex(
      direction: isHorizontal ? Axis.horizontal : Axis.vertical,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (isFloating) ...<Widget>[
          Tooltip(
            message: 'Drag toolbar',
            child: MouseRegion(
              cursor: SystemMouseCursors.grab,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanStart: (DragStartDetails details) {
                  _closePopover(notify: false);
                  widget.onFloatDragStart?.call(details);
                },
                onPanUpdate: widget.onFloatDragUpdate,
                onPanEnd: widget.onFloatDragEnd,
                onPanCancel: widget.onFloatDragCancel,
                child: SizedBox(
                  width: 44,
                  height: 44,
                  child: Icon(
                    Icons.drag_indicator,
                    size: 20,
                    color: tokens.secondaryText,
                  ),
                ),
              ),
            ),
          ),
          const _ToolbarDivider(isHorizontal: true),
        ],
        if (widget.onOpenPageGrid != null) ...<Widget>[
          _ToolbarIconButton(
            icon: Icons.grid_view_rounded,
            tooltip: 'Page Grid',
            onPressed: () {
              _closePopover(notify: false);
              widget.onOpenPageGrid?.call();
            },
          ),
          _ToolbarDivider(isHorizontal: isHorizontal),
        ],
        Flexible(child: scrollItems),
        _ToolbarDivider(isHorizontal: isHorizontal),
        _ToolbarIconButton(
          icon: Icons.undo,
          tooltip: 'Undo',
          onPressed: editorController.canUndo ? editorController.undo : null,
        ),
        _ToolbarIconButton(
          icon: Icons.redo,
          tooltip: 'Redo',
          onPressed: editorController.canRedo ? editorController.redo : null,
        ),
        _ToolbarDivider(isHorizontal: isHorizontal),
        dockMenuButton,
      ],
    );

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onLongPress: () {
        _closePopover(notify: false);
        showCustomizeToolbarDialog(
          context,
          controller: noteflowController,
        );
      },
      child: Container(
        decoration: BoxDecoration(
          color: tokens.floatingToolbarSurface,
          borderRadius: BorderRadius.circular(isFloating ? 24 : 14),
          border: Border.all(
            color: tokens.hairlineDivider,
            width: tokens.hairlineWidth,
          ),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: tokens.shadowColor,
              blurRadius: isFloating ? 16 : 10,
              offset: Offset(0, isFloating ? 4 : 2),
            ),
          ],
        ),
        padding: const EdgeInsets.all(2),
        child: toolbarContent,
      ),
    );
  }

  static IconData _dockIcon(ToolbarDockEdge edge) {
    switch (edge) {
      case ToolbarDockEdge.top:
        return Icons.vertical_align_top;
      case ToolbarDockEdge.bottom:
        return Icons.vertical_align_bottom;
      case ToolbarDockEdge.left:
        return Icons.align_horizontal_left;
      case ToolbarDockEdge.right:
        return Icons.align_horizontal_right;
      case ToolbarDockEdge.floating:
        return Icons.open_with_outlined;
    }
  }

  static String _dockLabel(ToolbarDockEdge edge) {
    switch (edge) {
      case ToolbarDockEdge.top:
        return 'Top';
      case ToolbarDockEdge.bottom:
        return 'Bottom';
      case ToolbarDockEdge.left:
        return 'Left';
      case ToolbarDockEdge.right:
        return 'Right';
      case ToolbarDockEdge.floating:
        return 'Float';
    }
  }

  Future<void> _showStrokeWidthDialog(BuildContext context) async {
    final tokens = context.tokens;
    final editorController = widget.editorController;
    var tempWidth = editorController.strokeWidth;
    final toolLabel = editorController.activeTool == StrokeToolType.highlighter
        ? 'Highlighter Width'
        : 'Pen Width';

    await showDialog<void>(
      context: context,
      builder: (BuildContext dialogContext) {
        return StatefulBuilder(
          builder: (BuildContext context, StateSetter setDialogState) {
            return AlertDialog(
              title: Text(toolLabel),
              content: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 300),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Container(
                      height: 56,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: tokens.paperSurface,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: tokens.hairlineDivider),
                      ),
                      child: Container(
                        width: 180,
                        height: tempWidth.clamp(1.0, 32.0),
                        decoration: BoxDecoration(
                          color: Color(editorController.activeColorValue)
                              .withValues(
                            alpha: editorController.activeTool ==
                                    StrokeToolType.highlighter
                                ? editorController.highlighterOpacity
                                : 1.0,
                          ),
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: <Widget>[
                        Text(
                          '${tempWidth.toStringAsFixed(1)} pt',
                          style: Theme.of(context).textTheme.labelLarge,
                        ),
                        Expanded(
                          child: Slider(
                            value: tempWidth.clamp(1.0, 32.0),
                            min: 1.0,
                            max: 32.0,
                            divisions: 31,
                            activeColor: tokens.accent,
                            onChanged: (double value) {
                              setDialogState(() {
                                tempWidth = value;
                              });
                              editorController.setStrokeWidth(value);
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: <double>[1.5, 3.0, 6.0, 12.0, 18.0]
                          .map((double preset) {
                        final selected = (tempWidth - preset).abs() < 0.25;
                        return OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            backgroundColor:
                                selected ? tokens.accentSoft : null,
                            side: BorderSide(
                              color: selected
                                  ? tokens.accent
                                  : tokens.hairlineDivider,
                            ),
                          ),
                          onPressed: () {
                            setDialogState(() {
                              tempWidth = preset;
                            });
                            editorController.setStrokeWidth(preset);
                          },
                          child: Text(
                            '${preset.toStringAsFixed(preset % 1 == 0 ? 0 : 1)} pt',
                          ),
                        );
                      }).toList(),
                    ),
                  ],
                ),
              ),
              actions: <Widget>[
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('Done'),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

class _AnchoredToolPopover extends StatelessWidget {
  const _AnchoredToolPopover({
    required this.anchorRect,
    required this.dockEdge,
    required this.kind,
    required this.noteflowController,
    required this.editorController,
    required this.onDismiss,
    required this.onOpenBrushManager,
    this.initialEditingColorSlotIndex,
    this.onInsertImage,
    this.resolveStampCenter,
  });

  final Rect anchorRect;
  final ToolbarDockEdge dockEdge;
  final _ToolPopoverKind kind;
  final NoteflowController noteflowController;
  final EditorController editorController;
  final VoidCallback onDismiss;
  final VoidCallback onOpenBrushManager;
  final int? initialEditingColorSlotIndex;
  final VoidCallback? onInsertImage;
  final Offset? Function(NotePage page)? resolveStampCenter;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final media = MediaQuery.of(context);
    final screen = media.size;
    final pad = media.padding;

    const gap = 8.0;
    const edgePad = 8.0;
    final availableWidth = dockEdge == ToolbarDockEdge.left
        ? screen.width - anchorRect.right - gap - pad.right - edgePad
        : dockEdge == ToolbarDockEdge.right
            ? anchorRect.left - gap - pad.left - edgePad
            : screen.width - pad.horizontal - edgePad * 2;
    final safeMaxWidth = math.max(0.0, availableWidth);
    final popoverWidth = math.min(276.0, safeMaxWidth);

    double? left;
    double? top;
    double? right;
    double? bottom;
    double availableHeight;

    switch (dockEdge) {
      case ToolbarDockEdge.top:
        top = (anchorRect.bottom + gap).clamp(
          pad.top + edgePad,
          math.max(pad.top + edgePad, screen.height - pad.bottom - 120.0),
        );
        left = (anchorRect.center.dx - popoverWidth * 0.5).clamp(
          pad.left + edgePad,
          math.max(pad.left + edgePad, screen.width - pad.right - popoverWidth - edgePad),
        );
        availableHeight = screen.height - top - pad.bottom - edgePad;
      case ToolbarDockEdge.bottom:
        bottom = (screen.height - anchorRect.top + gap).clamp(
          pad.bottom + edgePad,
          math.max(pad.bottom + edgePad, screen.height - pad.top - 120.0),
        );
        left = (anchorRect.center.dx - popoverWidth * 0.5).clamp(
          pad.left + edgePad,
          math.max(pad.left + edgePad, screen.width - pad.right - popoverWidth - edgePad),
        );
        availableHeight = screen.height - bottom - pad.top - edgePad;
      case ToolbarDockEdge.left:
        availableHeight = screen.height - pad.vertical - edgePad * 2;
        final estHeight = math.min(440.0, math.max(0.0, availableHeight));
        left = (anchorRect.right + gap).clamp(
          pad.left + edgePad,
          math.max(pad.left + edgePad, screen.width - pad.right - popoverWidth - edgePad),
        );
        top = (anchorRect.top).clamp(
          pad.top + edgePad,
          math.max(pad.top + edgePad, screen.height - pad.bottom - estHeight - edgePad),
        );
      case ToolbarDockEdge.right:
        availableHeight = screen.height - pad.vertical - edgePad * 2;
        final estHeight = math.min(440.0, math.max(0.0, availableHeight));
        right = (screen.width - anchorRect.left + gap).clamp(
          pad.right + edgePad,
          math.max(pad.right + edgePad, screen.width - pad.left - popoverWidth - edgePad),
        );
        top = (anchorRect.top).clamp(
          pad.top + edgePad,
          math.max(pad.top + edgePad, screen.height - pad.bottom - estHeight - edgePad),
        );
      case ToolbarDockEdge.floating:
        final openAbove = anchorRect.top > screen.height * 0.55;
        left = (anchorRect.center.dx - popoverWidth * 0.5).clamp(
          pad.left + edgePad,
          math.max(pad.left + edgePad, screen.width - pad.right - popoverWidth - edgePad),
        );
        if (openAbove) {
          bottom = (screen.height - anchorRect.top + gap).clamp(
            pad.bottom + edgePad,
            math.max(pad.bottom + edgePad, screen.height - pad.top - 120.0),
          );
          availableHeight = screen.height - bottom - pad.top - edgePad;
        } else {
          top = (anchorRect.bottom + gap).clamp(
            pad.top + edgePad,
            math.max(pad.top + edgePad, screen.height - pad.bottom - 120.0),
          );
          availableHeight = screen.height - top - pad.bottom - edgePad;
        }
    }
    final maxPopoverHeight =
        math.min(440.0, math.max(0.0, availableHeight));
    final popoverAlignment = switch (dockEdge) {
      ToolbarDockEdge.left => Alignment.centerLeft,
      ToolbarDockEdge.right => Alignment.centerRight,
      ToolbarDockEdge.top => Alignment.topCenter,
      ToolbarDockEdge.bottom => Alignment.bottomCenter,
      ToolbarDockEdge.floating =>
        bottom != null ? Alignment.bottomCenter : Alignment.topCenter,
    };

    return Stack(
      children: <Widget>[
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: onDismiss,
          ),
        ),
        Positioned(
          left: left,
          top: top,
          right: right,
          bottom: bottom,
          child: AnchoredPopoverMotion(
            alignment: popoverAlignment,
            child: Material(
              color: Colors.transparent,
              child: Container(
                width: popoverWidth,
                constraints: BoxConstraints(maxHeight: maxPopoverHeight),
                decoration: BoxDecoration(
                  color: kind == _ToolPopoverKind.color
                      ? const Color(0xFF1C1C1E)
                      : tokens.modalSurface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: kind == _ToolPopoverKind.color
                        ? const Color(0xFF38383A)
                        : tokens.hairlineDivider,
                    width: tokens.hairlineWidth,
                  ),
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                      color: tokens.shadowColor,
                      blurRadius: 14,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: ListenableBuilder(
                  listenable: Listenable.merge(<Listenable>[
                    editorController,
                    noteflowController,
                  ]),
                  builder: (BuildContext context, _) {
                    return SingleChildScrollView(
                      padding: const EdgeInsets.all(12),
                      child: _buildContent(context, tokens),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildContent(BuildContext context, AppThemeTokens tokens) {
    switch (kind) {
      case _ToolPopoverKind.pen:
        return _PenPopoverBody(
          noteflowController: noteflowController,
          editorController: editorController,
          onOpenBrushManager: onOpenBrushManager,
        );
      case _ToolPopoverKind.highlighter:
        return _HighlighterPopoverBody(
          noteflowController: noteflowController,
          editorController: editorController,
          onOpenBrushManager: onOpenBrushManager,
        );
      case _ToolPopoverKind.eraser:
        return _EraserPopoverBody(editorController: editorController);
      case _ToolPopoverKind.lasso:
        return _LassoPopoverBody(
          editorController: editorController,
          onDismiss: onDismiss,
          resolveStampCenter: resolveStampCenter,
        );
      case _ToolPopoverKind.tape:
        return _TapePopoverBody(editorController: editorController);
      case _ToolPopoverKind.text:
        return _TextPopoverBody(
          editorController: editorController,
          onDismiss: onDismiss,
          onInsertImage: onInsertImage,
        );
      case _ToolPopoverKind.elements:
        return ElementsTrayBody(
          noteflowController: noteflowController,
          onStampElement: (SavedElement element) {
            onDismiss();
            final page = editorController.currentPage;
            final center =
                page != null ? resolveStampCenter?.call(page) : null;
            editorController.stampSavedElement(element, center: center);
          },
        );
      case _ToolPopoverKind.color:
        return _ColorPopoverBody(
          noteflowController: noteflowController,
          editorController: editorController,
          onDismiss: onDismiss,
          initialEditingSlotIndex: initialEditingColorSlotIndex,
        );
    }
  }
}

class _TextPopoverBody extends StatelessWidget {
  const _TextPopoverBody({
    required this.editorController,
    required this.onDismiss,
    this.onInsertImage,
  });

  final EditorController editorController;
  final VoidCallback onDismiss;
  final VoidCallback? onInsertImage;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          'Text & Media',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 44,
          child: FilledButton.icon(
            key: const ValueKey<String>('popover-paste-text-button'),
            onPressed: () async {
              final created = await editorController.pasteClipboardTextAsBox();
              onDismiss();
              if (created == null && context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Clipboard is empty (copy text first).'),
                  ),
                );
              }
            },
            icon: const Icon(Icons.content_paste_rounded, size: 18),
            label: const Text('Paste Text'),
          ),
        ),
        if (onInsertImage != null) ...<Widget>[
          const SizedBox(height: 8),
          SizedBox(
            height: 44,
            child: OutlinedButton.icon(
              onPressed: onInsertImage,
              icon: const Icon(Icons.add_photo_alternate_outlined, size: 18),
              label: const Text('Insert & Crop Image'),
            ),
          ),
        ],
        Divider(height: 18, color: tokens.hairlineDivider),
        _PopoverSliderRow(
          label: 'Size',
          valueLabel: '${editorController.activeTextFontSize.round()} pt',
          value: editorController.activeTextFontSize,
          min: PageTextBox.minFontSize,
          max: PageTextBox.maxFontSize,
          onChanged: editorController.setActiveTextFontSize,
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: <Widget>[
            _PopoverChoiceChip(
              label: 'Bold',
              selected: editorController.activeTextBold,
              onTap: () => editorController.setActiveTextBold(
                !editorController.activeTextBold,
              ),
            ),
            _PopoverChoiceChip(
              label: 'Italic',
              selected: editorController.activeTextItalic,
              onTap: () => editorController.setActiveTextItalic(
                !editorController.activeTextItalic,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          'Tap any page while [A] is active to type a text box.',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: tokens.mutedText,
              ),
        ),
      ],
    );
  }
}

class _PenPopoverBody extends StatelessWidget {
  const _PenPopoverBody({
    required this.noteflowController,
    required this.editorController,
    required this.onOpenBrushManager,
  });

  final NoteflowController noteflowController;
  final EditorController editorController;
  final VoidCallback onOpenBrushManager;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final profile = editorController.activePenProfile;
    final width = editorController.strokeWidth;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        BrushPresetStrip(
          noteflowController: noteflowController,
          editorController: editorController,
          filterTool: StrokeToolType.pen,
          onOpenManager: onOpenBrushManager,
        ),
        Divider(height: 16, color: tokens.hairlineDivider),
        Text('Pen Brush', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 10),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: <Widget>[
            _PopoverChoiceChip(
              label: 'Ballpoint',
              selected: profile == BrushProfile.ballpoint,
              onTap: () =>
                  editorController.setActivePenProfile(BrushProfile.ballpoint),
            ),
            _PopoverChoiceChip(
              label: 'Fountain',
              selected: profile == BrushProfile.fountain,
              onTap: () =>
                  editorController.setActivePenProfile(BrushProfile.fountain),
            ),
            _PopoverChoiceChip(
              label: 'Custom',
              selected: profile == BrushProfile.custom,
              onTap: () =>
                  editorController.setActivePenProfile(BrushProfile.custom),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _PopoverSliderRow(
          label: 'Width',
          valueLabel: '${width.toStringAsFixed(1)} pt',
          value: width.clamp(1.0, 32.0),
          min: 1.0,
          max: 32.0,
          onChanged: editorController.setStrokeWidth,
        ),
        if (profile == BrushProfile.custom) ...<Widget>[
          Divider(height: 20, color: tokens.hairlineDivider),
          _PopoverSliderRow(
            label: 'Smoothing',
            valueLabel: '${(editorController.customSmoothing * 100).round()}%',
            value: editorController.customSmoothing,
            min: 0.0,
            max: 1.0,
            onChanged: editorController.setCustomSmoothing,
          ),
          _PopoverSliderRow(
            label: 'Pressure Curve',
            valueLabel: editorController.customPressureCurve.toStringAsFixed(2),
            value: editorController.customPressureCurve,
            min: 0.3,
            max: 2.5,
            onChanged: editorController.setCustomPressureCurve,
          ),
          _PopoverSliderRow(
            label: 'Velocity Taper',
            valueLabel:
                '${(editorController.customVelocityTaper * 100).round()}%',
            value: editorController.customVelocityTaper,
            min: 0.0,
            max: 1.0,
            onChanged: editorController.setCustomVelocityTaper,
          ),
          _PopoverSliderRow(
            label: 'Tilt Shading',
            valueLabel:
                '${(editorController.customTiltShading * 100).round()}%',
            value: editorController.customTiltShading,
            min: 0.0,
            max: 1.0,
            onChanged: editorController.setCustomTiltShading,
          ),
          const SizedBox(height: 6),
          Text('Stroke Pattern', style: Theme.of(context).textTheme.labelMedium),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              _PopoverChoiceChip(
                label: 'Solid',
                selected:
                    editorController.customStrokePattern == StrokePattern.solid,
                onTap: () => editorController
                    .setCustomStrokePattern(StrokePattern.solid),
              ),
              _PopoverChoiceChip(
                label: 'Dashed',
                selected: editorController.customStrokePattern ==
                    StrokePattern.dashed,
                onTap: () => editorController
                    .setCustomStrokePattern(StrokePattern.dashed),
              ),
              _PopoverChoiceChip(
                label: 'Dotted',
                selected: editorController.customStrokePattern ==
                    StrokePattern.dotted,
                onTap: () => editorController
                    .setCustomStrokePattern(StrokePattern.dotted),
              ),
            ],
          ),
        ],
        Divider(height: 20, color: tokens.hairlineDivider),
        _PopoverToggleRow(
          label: 'Hold-to-Shape',
          subtitle: 'Snap held strokes to clean geometry',
          value: editorController.holdToShapeEnabled,
          onChanged: editorController.setHoldToShapeEnabled,
        ),
      ],
    );
  }
}

class _HighlighterPopoverBody extends StatelessWidget {
  const _HighlighterPopoverBody({
    required this.noteflowController,
    required this.editorController,
    required this.onOpenBrushManager,
  });

  final NoteflowController noteflowController;
  final EditorController editorController;
  final VoidCallback onOpenBrushManager;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        BrushPresetStrip(
          noteflowController: noteflowController,
          editorController: editorController,
          filterTool: StrokeToolType.highlighter,
          onOpenManager: onOpenBrushManager,
        ),
        Divider(height: 16, color: tokens.hairlineDivider),
        Text('Highlighter', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 10),
        _PopoverSliderRow(
          label: 'Chisel Width',
          valueLabel: '${editorController.strokeWidth.round()} pt',
          value: editorController.strokeWidth.clamp(1.0, 40.0),
          min: 1.0,
          max: 40.0,
          onChanged: editorController.setStrokeWidth,
        ),
        _PopoverSliderRow(
          label: 'Opacity',
          valueLabel: '${(editorController.highlighterOpacity * 100).round()}%',
          value: editorController.highlighterOpacity,
          min: 0.15,
          max: 0.65,
          onChanged: editorController.setHighlighterOpacity,
        ),
        Divider(height: 20, color: tokens.hairlineDivider),
        _PopoverToggleRow(
          label: 'Auto-Straighten',
          subtitle: 'Snap highlights into level lines',
          value: editorController.highlighterAutoStraighten,
          onChanged: editorController.setHighlighterAutoStraighten,
        ),
        _PopoverToggleRow(
          label: 'Hold-to-Shape',
          subtitle: 'Snap held highlights to shapes',
          value: editorController.holdToShapeEnabled,
          onChanged: editorController.setHoldToShapeEnabled,
        ),
      ],
    );
  }
}

class _EraserPopoverBody extends StatelessWidget {
  const _EraserPopoverBody({required this.editorController});

  final EditorController editorController;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final mode = editorController.eraserMode;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text('Eraser', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 10),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: <Widget>[
            _PopoverChoiceChip(
              label: 'Stroke',
              selected: mode == EraserMode.stroke,
              onTap: () => editorController.setEraserMode(EraserMode.stroke),
            ),
            _PopoverChoiceChip(
              label: 'Precision',
              selected: mode == EraserMode.precision,
              onTap: () => editorController.setEraserMode(EraserMode.precision),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _PopoverSliderRow(
          label: 'Size',
          valueLabel: '${editorController.eraserRadius.round()} pt',
          value: editorController.eraserRadius,
          min: 4.0,
          max: 40.0,
          onChanged: editorController.setEraserRadius,
        ),
        Divider(height: 20, color: tokens.hairlineDivider),
        _PopoverToggleRow(
          label: 'Highlighter Only',
          subtitle: 'Keep pen strokes untouched',
          value: editorController.eraserHighlighterOnly,
          onChanged: editorController.setEraserHighlighterOnly,
        ),
      ],
    );
  }
}

class _LassoPopoverBody extends StatelessWidget {
  const _LassoPopoverBody({
    required this.editorController,
    required this.onDismiss,
    this.resolveStampCenter,
  });

  final EditorController editorController;
  final VoidCallback onDismiss;
  final Offset? Function(NotePage page)? resolveStampCenter;

  @override
  Widget build(BuildContext context) {
    final hasClipboard = editorController.hasLassoClipboard;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text('Lasso Selection', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 10),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: <Widget>[
            _PopoverChoiceChip(
              label: 'Active Layer',
              selected: !editorController.lassoAllLayers,
              onTap: () => editorController.setLassoAllLayers(false),
            ),
            _PopoverChoiceChip(
              label: 'All Visible Layers',
              selected: editorController.lassoAllLayers,
              onTap: () => editorController.setLassoAllLayers(true),
            ),
          ],
        ),
        if (hasClipboard) ...<Widget>[
          const SizedBox(height: 10),
          SizedBox(
            height: 44,
            child: FilledButton.icon(
              key: const ValueKey<String>('popover-paste-selection-button'),
              onPressed: () {
                final cur = editorController.currentPage;
                final center = cur != null ? resolveStampCenter?.call(cur) : null;
                editorController.pasteLassoClipboard(targetCenter: center);
                onDismiss();
              },
              icon: const Icon(Icons.content_paste_rounded, size: 18),
              label: const Text('Paste'),
            ),
          ),
        ],
      ],
    );
  }
}

class _TapePopoverBody extends StatelessWidget {
  const _TapePopoverBody({required this.editorController});

  final EditorController editorController;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final tapes = editorController.currentPage?.tapes ?? const <StudyTape>[];
    final hasTapes = tapes.isNotEmpty;
    final allRevealed = hasTapes && tapes.every((StudyTape t) => t.revealed);
    final allHidden = hasTapes && tapes.every((StudyTape t) => !t.revealed);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text('Study Tape', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 10),
        Text('Color', style: Theme.of(context).textTheme.labelMedium),
        const SizedBox(height: 6),
        Wrap(
          spacing: 2,
          runSpacing: 2,
          children: <Widget>[
            for (final colorValue in StudyTape.defaultColors)
              _ColorSwatchButton(
                colorValue: colorValue,
                isSelected: editorController.activeTapeColorValue == colorValue,
                onTap: () =>
                    editorController.setActiveTapeColorValue(colorValue),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Text('Pattern', style: Theme.of(context).textTheme.labelMedium),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: <Widget>[
            _PopoverChoiceChip(
              label: 'Solid',
              selected: editorController.activeTapePattern == TapePattern.solid,
              onTap: () =>
                  editorController.setActiveTapePattern(TapePattern.solid),
            ),
            _PopoverChoiceChip(
              label: 'Striped',
              selected:
                  editorController.activeTapePattern == TapePattern.striped,
              onTap: () =>
                  editorController.setActiveTapePattern(TapePattern.striped),
            ),
            _PopoverChoiceChip(
              label: 'Dotted',
              selected:
                  editorController.activeTapePattern == TapePattern.dotted,
              onTap: () =>
                  editorController.setActiveTapePattern(TapePattern.dotted),
            ),
          ],
        ),
        Divider(height: 20, color: tokens.hairlineDivider),
        _PopoverToggleRow(
          label: 'Study Mode',
          subtitle: 'Tap any tape strip to reveal or hide',
          value: editorController.isStudyMode,
          onChanged: editorController.setStudyMode,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: <Widget>[
            OutlinedButton(
              onPressed:
                  hasTapes && !allRevealed ? editorController.revealAllTapes : null,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(44, 44),
                side: BorderSide(color: tokens.hairlineDivider),
              ),
              child: const Text('Reveal All'),
            ),
            OutlinedButton(
              onPressed:
                  hasTapes && !allHidden ? editorController.hideAllTapes : null,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(44, 44),
                side: BorderSide(color: tokens.hairlineDivider),
              ),
              child: const Text('Hide All'),
            ),
            if (hasTapes)
              TextButton(
                onPressed: editorController.clearAllTapes,
                style: TextButton.styleFrom(
                  minimumSize: const Size(44, 44),
                  foregroundColor: tokens.destructive,
                ),
                child: const Text('Clear Tapes'),
              ),
          ],
        ),
      ],
    );
  }
}

enum _ColorPopoverTab { grid, wheel, palettes, style }

const List<({String name, List<int> colors})> _kCuratedColorPalettes =
    <({String name, List<int> colors})>[
  (
    name: 'Dark Neon',
    colors: <int>[0xFF00F5D4, 0xFFFF2A85, 0xFF8B5CF6, 0xFFFACC15, 0xFF38BDF8],
  ),
  (
    name: 'Pastels',
    colors: <int>[0xFFF9A8D4, 0xFFA7F3D0, 0xFFBFDBFE, 0xFFFDE68A, 0xFFDDD6FE],
  ),
  (
    name: 'Classic Ink',
    colors: <int>[0xFF1C1C1E, 0xFF2F5D8C, 0xFFC93B32, 0xFF2E7D5B, 0xFFD97706],
  ),
  (
    name: 'Study Highlighters',
    colors: <int>[0xFFFDE047, 0xFF86EFAC, 0xFF93C5FD, 0xFFF9A8D4, 0xFFFDBA74],
  ),
];

List<List<int>> buildColorGridMatrix() {
  final rows = <List<int>>[];
  // Row 0: 12 grayscale steps (#FFFFFF -> #000000).
  rows.add(<int>[
    for (var col = 0; col < 12; col++)
      () {
        final v = (255 * (11 - col) / 11).round().clamp(0, 255);
        return Color.fromARGB(255, v, v, v).toARGB32();
      }(),
  ]);
  // Rows 1..9: 12 hues across columns, deep dark shades -> bright midtones -> light pastels.
  for (var r = 0; r < 9; r++) {
    final t = r / 8.0;
    final lightness = (0.18 + t * 0.70).clamp(0.15, 0.90);
    final saturation = (0.92 - (t - 0.5).abs() * 0.14).clamp(0.75, 0.96);
    rows.add(<int>[
      for (var col = 0; col < 12; col++)
        HSLColor.fromAHSL(1.0, (col * 30.0) % 360.0, saturation, lightness)
            .toColor()
            .toARGB32(),
    ]);
  }
  return rows;
}

class _ColorPopoverBody extends StatefulWidget {
  const _ColorPopoverBody({
    required this.noteflowController,
    required this.editorController,
    required this.onDismiss,
    this.initialEditingSlotIndex,
  });

  final NoteflowController noteflowController;
  final EditorController editorController;
  final VoidCallback onDismiss;
  final int? initialEditingSlotIndex;

  @override
  State<_ColorPopoverBody> createState() => _ColorPopoverBodyState();
}

class _ColorPopoverBodyState extends State<_ColorPopoverBody> {
  static final List<List<int>> _gridMatrix = buildColorGridMatrix();
  _ColorPopoverTab _activeTab = _ColorPopoverTab.grid;
  int? _editingSlotIndex;
  DateTime? _lastPaletteTapAt;
  int? _lastPaletteTapIndex;

  @override
  void initState() {
    super.initState();
    _editingSlotIndex = widget.initialEditingSlotIndex;
  }

  @override
  void didUpdateWidget(covariant _ColorPopoverBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialEditingSlotIndex != widget.initialEditingSlotIndex) {
      _editingSlotIndex = widget.initialEditingSlotIndex;
    }
  }

  void _applyColor(int colorValue) {
    widget.editorController.setActiveColorValue(colorValue);
    final slot = _editingSlotIndex;
    if (slot != null) {
      final current = List<int>.from(
        widget.noteflowController.settings.customPaletteColors,
      );
      if (slot >= 0 && slot < current.length && current[slot] != colorValue) {
        current[slot] = colorValue;
        widget.noteflowController.setCustomPaletteColors(current);
      }
    }
  }

  void _handlePaletteDotTap(int index, int colorValue) {
    widget.editorController.setActiveColorValue(colorValue);
    final now = DateTime.now();
    final isDoubleTap = _lastPaletteTapIndex == index &&
        _lastPaletteTapAt != null &&
        now.difference(_lastPaletteTapAt!) <= const Duration(milliseconds: 350);
    if (isDoubleTap) {
      _lastPaletteTapAt = null;
      _lastPaletteTapIndex = null;
      setState(() => _editingSlotIndex = index);
    } else {
      _lastPaletteTapIndex = index;
      _lastPaletteTapAt = now;
    }
  }

  void _pinActiveColor() {
    final activeColor = widget.editorController.activeColorValue;
    final current = List<int>.from(
      widget.noteflowController.settings.customPaletteColors,
    );
    final visibleSlots = current.take(5).toList();
    if (visibleSlots.contains(activeColor)) {
      return;
    }
    if (current.length < 5) {
      current.add(activeColor);
    } else {
      current.remove(activeColor);
      current.insert(0, activeColor);
      if (current.length > 10) {
        current.removeRange(10, current.length);
      }
    }
    widget.noteflowController.setCustomPaletteColors(current);
  }

  void _replaceSlot(int index) {
    final current = List<int>.from(
      widget.noteflowController.settings.customPaletteColors,
    );
    if (index < 0 || index >= current.length) {
      return;
    }
    current[index] = widget.editorController.activeColorValue;
    widget.noteflowController.setCustomPaletteColors(current);
    setState(() => _editingSlotIndex = null);
  }

  void _removeSlot(int index) {
    final current = List<int>.from(
      widget.noteflowController.settings.customPaletteColors,
    );
    if (current.length <= 1 || index < 0 || index >= current.length) {
      return;
    }
    current.removeAt(index);
    widget.noteflowController.setCustomPaletteColors(current);
    setState(() => _editingSlotIndex = null);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final palette = widget.noteflowController.settings.customPaletteColors;
    final railDots = palette.take(5).toList(growable: false);
    final activeColor = widget.editorController.activeColorValue;

    const darkFg = Color(0xFFF5F5F7);
    const darkMuted = Color(0xFFAEAEB2);
    const darkTrack = Color(0xFF2C2C2E);
    const darkPill = Color(0xFF3A3A3C);
    const darkBorder = Color(0xFF38383A);

    final darkTheme = Theme.of(context).copyWith(
      brightness: Brightness.dark,
      colorScheme: Theme.of(context).colorScheme.copyWith(
            brightness: Brightness.dark,
            surface: const Color(0xFF2C2C2E),
            onSurface: darkFg,
          ),
      inputDecorationTheme: const InputDecorationTheme(
        labelStyle: TextStyle(color: darkMuted),
        hintStyle: TextStyle(color: darkMuted),
        enabledBorder: OutlineInputBorder(
          borderSide: BorderSide(color: darkBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderSide: BorderSide(color: Color(0xFF0A84FF)),
        ),
      ),
      textTheme: Theme.of(context).textTheme.apply(
            bodyColor: darkFg,
            displayColor: darkFg,
          ),
    );

    return Theme(
      data: darkTheme,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // Persistent Palette dot row synced live with left tool rail dots.
          Row(
            children: <Widget>[
              Text(
                'Palette',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: darkMuted,
                      fontWeight: FontWeight.w600,
                    ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    for (var i = 0; i < railDots.length; i++)
                      GestureDetector(
                        onTap: () => _handlePaletteDotTap(i, railDots[i]),
                        onLongPress: () => _removeSlot(i),
                        child: Container(
                          width: 28,
                          height: 28,
                          padding: const EdgeInsets.all(2),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: _editingSlotIndex == i
                                  ? Colors.white
                                  : (activeColor == railDots[i]
                                      ? tokens.accent
                                      : Colors.transparent),
                              width: 2.0,
                            ),
                          ),
                          child: Container(
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: Color(railDots[i]),
                              border: Border.all(color: darkBorder),
                            ),
                          ),
                        ),
                      ),
                    Tooltip(
                      message: 'Pin current color',
                      child: InkWell(
                        onTap: _pinActiveColor,
                        borderRadius: BorderRadius.circular(14),
                        child: Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: darkTrack,
                            border: Border.all(color: darkBorder),
                          ),
                          child: const Icon(
                            Icons.add,
                            size: 16,
                            color: darkFg,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (_editingSlotIndex != null &&
              _editingSlotIndex! < railDots.length) ...<Widget>[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: darkTrack,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      'Editing Dot #${_editingSlotIndex! + 1}',
                      style: const TextStyle(color: darkMuted, fontSize: 11),
                    ),
                  ),
                  TextButton(
                    onPressed: () => _replaceSlot(_editingSlotIndex!),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(44, 32),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      foregroundColor: tokens.accent,
                    ),
                    child: const Text('Done', style: TextStyle(fontSize: 11)),
                  ),
                  if (palette.length > 1)
                    TextButton(
                      onPressed: () => _removeSlot(_editingSlotIndex!),
                      style: TextButton.styleFrom(
                        minimumSize: const Size(44, 32),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        foregroundColor: const Color(0xFFFF453A),
                      ),
                      child: const Text('Remove', style: TextStyle(fontSize: 11)),
                    ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 10),
          // 4-tab segmented pill: Grid | Wheel | Palettes | Style.
          Container(
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              color: darkTrack,
              borderRadius: BorderRadius.circular(9),
            ),
            child: Row(
              children: <Widget>[
                for (final entry in const <(_ColorPopoverTab, String)>[
                  (_ColorPopoverTab.grid, 'Grid'),
                  (_ColorPopoverTab.wheel, 'Wheel'),
                  (_ColorPopoverTab.palettes, 'Palettes'),
                  (_ColorPopoverTab.style, 'Style'),
                ])
                  Expanded(
                    child: GestureDetector(
                      onTap: () => setState(() => _activeTab = entry.$1),
                      child: Container(
                        height: 32,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: _activeTab == entry.$1
                              ? darkPill
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(7),
                        ),
                        child: Text(
                          entry.$2,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: _activeTab == entry.$1
                                ? FontWeight.w600
                                : FontWeight.w500,
                            color: _activeTab == entry.$1 ? darkFg : darkMuted,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Builder(
            builder: (BuildContext context) {
              final tabSwitcher = AnimatedSwitcher(
                duration: MotionTokens.resolveDuration(
                  context,
                  MotionTokens.switcher,
                ),
                switchInCurve: MotionTokens.power3Out,
                switchOutCurve: MotionTokens.power3Out,
                child: KeyedSubtree(
                  key: ValueKey<_ColorPopoverTab>(_activeTab),
                  child: _buildTabBody(
                    context,
                    tokens,
                    activeColor,
                    darkFg,
                    darkMuted,
                    darkTrack,
                    darkBorder,
                  ),
                ),
              );
              if (MotionTokens.isDisabled(context)) {
                return tabSwitcher;
              }
              return AnimatedSize(
                duration: MotionTokens.switcher,
                curve: MotionTokens.power3Out,
                alignment: Alignment.topCenter,
                child: tabSwitcher,
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildTabBody(
    BuildContext context,
    AppThemeTokens tokens,
    int activeColor,
    Color darkFg,
    Color darkMuted,
    Color darkTrack,
    Color darkBorder,
  ) {
    switch (_activeTab) {
      case _ColorPopoverTab.grid:
        return ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Column(
            key: const Key('color-grid-matrix'),
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              for (var r = 0; r < _gridMatrix.length; r++)
                Row(
                  children: <Widget>[
                    for (var c = 0; c < _gridMatrix[r].length; c++)
                      Expanded(
                        child: GestureDetector(
                          key: ValueKey<String>('color-grid-cell-$r-$c'),
                          onTap: () => _applyColor(_gridMatrix[r][c]),
                          child: AspectRatio(
                            aspectRatio: 1.08,
                            child: Container(
                              decoration: BoxDecoration(
                                color: Color(_gridMatrix[r][c]),
                                border: (_gridMatrix[r][c] & 0x00FFFFFF) ==
                                        (activeColor & 0x00FFFFFF)
                                    ? Border.all(
                                        color: Colors.white,
                                        width: 2.0,
                                      )
                                    : null,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
            ],
          ),
        );
      case _ColorPopoverTab.wheel:
        return HsvColorPickerPanel(
          initialColorValue: activeColor,
          showSwatchManager: false,
          wheelDiameter: 140.0,
          onColorChanged: _applyColor,
        );
      case _ColorPopoverTab.palettes:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            for (final preset in _kCuratedColorPalettes) ...<Widget>[
              InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () {
                  widget.noteflowController
                      .setCustomPaletteColors(preset.colors);
                  widget.editorController
                      .setActiveColorValue(preset.colors.first);
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: darkTrack,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: darkBorder),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        preset.name,
                        style: TextStyle(
                          color: darkFg,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: <Widget>[
                          for (final colorVal in preset.colors) ...<Widget>[
                            Container(
                              width: 22,
                              height: 22,
                              decoration: BoxDecoration(
                                color: Color(colorVal),
                                shape: BoxShape.circle,
                                border: Border.all(color: darkBorder),
                              ),
                            ),
                            const SizedBox(width: 6),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 6),
            ],
          ],
        );
      case _ColorPopoverTab.style:
        final editor = widget.editorController;
        final isHighlighter = editor.activeTool == StrokeToolType.highlighter;
        final maxWidth = isHighlighter ? 40.0 : 32.0;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _PopoverSliderRow(
              label: 'Stroke Width',
              valueLabel: '${editor.strokeWidth.toStringAsFixed(1)} pt',
              value: editor.strokeWidth.clamp(1.0, maxWidth),
              min: 1.0,
              max: maxWidth,
              onChanged: editor.setStrokeWidth,
            ),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <double>[1.5, 3.0, 6.0, 14.0].map((double w) {
                final selected = (editor.strokeWidth - w).abs() < 0.25;
                return OutlinedButton(
                  onPressed: () => editor.setStrokeWidth(w),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(44, 36),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    side: BorderSide(
                      color: selected ? tokens.accent : darkBorder,
                    ),
                    backgroundColor:
                        selected ? tokens.accent.withValues(alpha: 0.2) : null,
                  ),
                  child: Text(
                    '${w % 1 == 0 ? w.round() : w}pt',
                    style: TextStyle(color: darkFg, fontSize: 11),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 10),
            if (isHighlighter)
              _PopoverSliderRow(
                label: 'Highlighter Opacity',
                valueLabel: '${(editor.highlighterOpacity * 100).round()}%',
                value: editor.highlighterOpacity,
                min: 0.15,
                max: 0.65,
                onChanged: editor.setHighlighterOpacity,
              )
            else ...<Widget>[
              Text(
                'Brush Profile',
                style: TextStyle(color: darkMuted, fontSize: 12),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: <Widget>[
                  for (final entry in const <(BrushProfile, String)>[
                    (BrushProfile.ballpoint, 'Ballpoint'),
                    (BrushProfile.fountain, 'Fountain'),
                    (BrushProfile.custom, 'Custom'),
                  ])
                    ChoiceChip(
                      label: Text(entry.$2),
                      selected: editor.activePenProfile == entry.$1,
                      onSelected: (_) => editor.setActivePenProfile(entry.$1),
                    ),
                ],
              ),
            ],
          ],
        );
    }
  }
}

class _PopoverChoiceChip extends StatelessWidget {
  const _PopoverChoiceChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Material(
      color: selected ? tokens.accentSoft : tokens.cardSurface,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: selected ? tokens.accent : tokens.hairlineDivider,
                width: tokens.hairlineWidth,
              ),
            ),
            child: Center(
              widthFactor: 1.0,
              heightFactor: 1.0,
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: selected ? tokens.accent : tokens.primaryText,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PopoverSliderRow extends StatelessWidget {
  const _PopoverSliderRow({
    required this.label,
    required this.valueLabel,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  final String label;
  final String valueLabel;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                label,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: tokens.secondaryText,
                    ),
              ),
            ),
            Text(
              valueLabel,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: tokens.primaryText,
                    fontWeight: FontWeight.w600,
                  ),
            ),
          ],
        ),
        SizedBox(
          height: 44,
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            activeColor: tokens.accent,
            onChanged: onChanged,
          ),
        ),
      ],
    );
  }
}

class _PopoverToggleRow extends StatelessWidget {
  const _PopoverToggleRow({
    required this.label,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return InkWell(
      onTap: () => onChanged(!value),
      borderRadius: BorderRadius.circular(8),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      label,
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                            color: tokens.primaryText,
                          ),
                    ),
                    Text(
                      subtitle,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: tokens.mutedText,
                          ),
                    ),
                  ],
                ),
              ),
              Switch(
                value: value,
                activeThumbColor: tokens.accent,
                onChanged: onChanged,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ToolbarIconButton extends StatelessWidget {
  const _ToolbarIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.isSelected = false,
    this.showChevronDot = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool isSelected;
  final bool showChevronDot;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Tooltip(
      message: tooltip,
      child: TactileTapScale(
        enabled: onPressed != null,
        child: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: isSelected ? tokens.accentSoft : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Stack(
            alignment: Alignment.center,
            children: <Widget>[
              IconButton(
                onPressed: onPressed,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                icon: Icon(
                  icon,
                  size: 20,
                  color: onPressed == null
                      ? tokens.mutedText
                      : isSelected
                          ? tokens.accent
                          : tokens.primaryText,
                ),
              ),
              if (showChevronDot)
                Positioned(
                  bottom: 4,
                  child: Container(
                    width: 4,
                    height: 4,
                    decoration: BoxDecoration(
                      color: tokens.accent,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ToolbarDivider extends StatelessWidget {
  const _ToolbarDivider({required this.isHorizontal});

  final bool isHorizontal;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Container(
      width: isHorizontal ? tokens.hairlineWidth : 24,
      height: isHorizontal ? 24 : tokens.hairlineWidth,
      margin: isHorizontal
          ? const EdgeInsets.symmetric(horizontal: 1)
          : const EdgeInsets.symmetric(vertical: 3),
      color: tokens.hairlineDivider,
    );
  }
}

class _ColorSwatchButton extends StatefulWidget {
  const _ColorSwatchButton({
    super.key,
    required this.colorValue,
    required this.isSelected,
    required this.onTap,
    this.onLongPress,
    this.pulseToken = 0,
  });

  final int colorValue;
  final bool isSelected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final int pulseToken;

  @override
  State<_ColorSwatchButton> createState() => _ColorSwatchButtonState();
}

class _ColorSwatchButtonState extends State<_ColorSwatchButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;
  late final CurvedAnimation _pulseCurve;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: MotionTokens.medium,
    );
    _pulseCurve = CurvedAnimation(
      parent: _pulseController,
      curve: MotionTokens.power3Out,
    );
  }

  @override
  void didUpdateWidget(covariant _ColorSwatchButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.pulseToken != oldWidget.pulseToken && widget.pulseToken > 0) {
      if (MotionTokens.isDisabled(context)) {
        _pulseController.value = 0.0;
      } else {
        _pulseController.forward(from: 0.0);
      }
    }
  }

  @override
  void dispose() {
    _pulseCurve.dispose();
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Tooltip(
      message: 'Select ink color (double-tap to replace)',
      child: TactileTapScale(
        child: InkWell(
          onTap: widget.onTap,
          onLongPress: widget.onLongPress,
          borderRadius: BorderRadius.circular(22),
          child: SizedBox(
            width: 44,
            height: 44,
            child: Stack(
              alignment: Alignment.center,
              children: <Widget>[
                AnimatedBuilder(
                  animation: _pulseCurve,
                  builder: (BuildContext context, _) {
                    final t = _pulseCurve.value;
                    if (t <= 0.0 ||
                        t >= 1.0 ||
                        MotionTokens.isDisabled(context)) {
                      return const SizedBox.shrink();
                    }
                    return Transform.scale(
                      scale: 1.0 + t * 0.42,
                      child: Opacity(
                        opacity: (1.0 - t) * 0.85,
                        child: Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: tokens.accent,
                              width: 2.0,
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
                Container(
                  width: 26,
                  height: 26,
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color:
                          widget.isSelected ? tokens.accent : Colors.transparent,
                      width: 2.0,
                    ),
                  ),
                  child: Container(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Color(widget.colorValue),
                      border: Border.all(
                        color: tokens.hairlineDivider,
                        width: 1.0,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StrokeWidthButton extends StatelessWidget {
  const _StrokeWidthButton({
    required this.widthValue,
    required this.colorValue,
    required this.onTap,
  });

  final double widthValue;
  final int colorValue;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final dotSize = (widthValue * 0.8 + 4.0).clamp(5.0, 18.0);
    return Tooltip(
      message: 'Stroke width (${widthValue.toStringAsFixed(1)} pt)',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Container(
                  width: dotSize,
                  height: dotSize,
                  decoration: BoxDecoration(
                    color: Color(colorValue),
                    shape: BoxShape.circle,
                    border: Border.all(color: tokens.hairlineDivider),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${widthValue.round()}pt',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        fontSize: 10,
                        color: tokens.secondaryText,
                      ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ZoomResetBadge extends StatelessWidget {
  const _ZoomResetBadge({
    required this.zoomScale,
    required this.onTap,
  });

  final double zoomScale;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final percent = (zoomScale * 100).round();
    return Tooltip(
      message: 'Reset zoom to 100%',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          child: Container(
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Text(
              '$percent%',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    fontSize: 10,
                    color: tokens.primaryText,
                    fontWeight: FontWeight.w600,
                  ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ModeBadge extends StatelessWidget {
  const _ModeBadge({
    required this.page,
    this.isHorizontal = true,
  });

  final NotePage page;
  final bool isHorizontal;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final fullLabel = page.canvasMode == CanvasMode.infiniteCanvas
        ? 'Infinite'
        : 'Fixed · ${page.pageSize.name.toUpperCase()}';
    final displayLabel = isHorizontal
        ? fullLabel
        : (page.canvasMode == CanvasMode.infiniteCanvas
            ? '∞'
            : page.pageSize.name.toUpperCase());
    return Tooltip(
      message: fullLabel,
      child: Container(
        constraints: BoxConstraints(
          minHeight: 32,
          maxWidth: isHorizontal ? double.infinity : 44,
        ),
        alignment: isHorizontal ? null : Alignment.center,
        margin: EdgeInsets.symmetric(
          horizontal: isHorizontal ? 2 : 0,
          vertical: 6,
        ),
        padding: EdgeInsets.symmetric(
          horizontal: isHorizontal ? 5 : 4,
          vertical: 6,
        ),
        decoration: BoxDecoration(
          color: tokens.accentSoft,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: tokens.hairlineDivider,
            width: tokens.hairlineWidth,
          ),
        ),
        child: Text(
          displayLabel,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
                fontSize: 10,
                color: tokens.accent,
                fontWeight: FontWeight.w600,
              ),
        ),
      ),
    );
  }
}
