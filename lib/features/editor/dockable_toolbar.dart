import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme_tokens.dart';
import '../../models/models.dart';
import '../../state/noteflow_controller.dart';
import 'editor_controller.dart';
import 'hardware/apple_pencil_settings_dialog.dart';
import 'workspace/brush_presets_sheet.dart';

enum _ToolPopoverKind { pen, highlighter, eraser, lasso, tape }

class DockableToolbar extends StatefulWidget {
  const DockableToolbar({
    super.key,
    required this.noteflowController,
    required this.editorController,
    required this.onBack,
    required this.onResetZoom,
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

  OverlayEntry? _popoverEntry;
  _ToolPopoverKind? _openPopover;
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
    }
  }

  void _togglePopover(_ToolPopoverKind kind) {
    if (_openPopover == kind) {
      _closePopover();
      return;
    }
    _closePopover(notify: false);

    final anchorContext = _keyForPopover(kind).currentContext;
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
    _popoverEntry = OverlayEntry(
      builder: (BuildContext overlayContext) {
        return _AnchoredToolPopover(
          anchorRect: anchorRect,
          dockEdge: dockEdge,
          kind: kind,
          noteflowController: widget.noteflowController,
          editorController: widget.editorController,
          onDismiss: _closePopover,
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

  void _handleToolTap(StrokeToolType tool, _ToolPopoverKind popoverKind) {
    final editor = widget.editorController;
    final alreadyActive = !editor.isPanMode &&
        !editor.isLassoMode &&
        !editor.isTapeMode &&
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
    final alreadyActive =
        !editor.isPanMode && editor.isLassoMode && !editor.isTapeMode;
    if (alreadyActive) {
      _togglePopover(_ToolPopoverKind.lasso);
    } else {
      _closePopover(notify: false);
      editor.selectLassoTool();
    }
  }

  void _handleTapeTap() {
    final editor = widget.editorController;
    final alreadyActive = !editor.isPanMode && editor.isTapeMode;
    if (alreadyActive) {
      _togglePopover(_ToolPopoverKind.tape);
    } else {
      _closePopover(notify: false);
      editor.selectTapeTool();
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
    final page = editorController.currentPage;
    final pencilOnly = noteflowController.settings.applePencilOnly;
    final eraserTooltip = editorController.eraserMode == EraserMode.precision
        ? 'Precision Eraser'
        : 'Stroke Eraser';

    final items = <Widget>[
      _ToolbarIconButton(
        icon: Icons.arrow_back_ios_new,
        tooltip: 'Back to Library',
        onPressed: () {
          _closePopover(notify: false);
          widget.onBack();
        },
      ),
      _ToolbarDivider(isHorizontal: isHorizontal),
      _ToolbarIconButton(
        icon: Icons.pan_tool_outlined,
        tooltip: editorController.isPanMode
            ? 'Pan mode active (tap to draw)'
            : 'Pan mode',
        isSelected: editorController.isPanMode,
        onPressed: () {
          _closePopover(notify: false);
          editorController.togglePanMode();
        },
      ),
      _ToolbarIconButton(
        key: _penKey,
        icon: Icons.edit_outlined,
        tooltip: 'Pen',
        isSelected: !editorController.isPanMode &&
            !editorController.isLassoMode &&
            !editorController.isTapeMode &&
            editorController.activeTool == StrokeToolType.pen,
        showChevronDot: !editorController.isPanMode &&
            !editorController.isLassoMode &&
            !editorController.isTapeMode &&
            editorController.activeTool == StrokeToolType.pen,
        onPressed: () =>
            _handleToolTap(StrokeToolType.pen, _ToolPopoverKind.pen),
      ),
      _ToolbarIconButton(
        key: _highlighterKey,
        icon: Icons.brush_outlined,
        tooltip: 'Highlighter',
        isSelected: !editorController.isPanMode &&
            !editorController.isLassoMode &&
            !editorController.isTapeMode &&
            editorController.activeTool == StrokeToolType.highlighter,
        showChevronDot: !editorController.isPanMode &&
            !editorController.isLassoMode &&
            !editorController.isTapeMode &&
            editorController.activeTool == StrokeToolType.highlighter,
        onPressed: () => _handleToolTap(
          StrokeToolType.highlighter,
          _ToolPopoverKind.highlighter,
        ),
      ),
      _ToolbarIconButton(
        key: _eraserKey,
        icon: Icons.cleaning_services_outlined,
        tooltip: eraserTooltip,
        isSelected: !editorController.isPanMode &&
            !editorController.isLassoMode &&
            !editorController.isTapeMode &&
            editorController.activeTool == StrokeToolType.eraser,
        showChevronDot: !editorController.isPanMode &&
            !editorController.isLassoMode &&
            !editorController.isTapeMode &&
            editorController.activeTool == StrokeToolType.eraser,
        onPressed: () =>
            _handleToolTap(StrokeToolType.eraser, _ToolPopoverKind.eraser),
      ),
      _ToolbarIconButton(
        key: _lassoKey,
        icon: Icons.gesture_outlined,
        tooltip: 'Lasso',
        isSelected: !editorController.isPanMode &&
            editorController.isLassoMode &&
            !editorController.isTapeMode,
        showChevronDot: !editorController.isPanMode &&
            editorController.isLassoMode &&
            !editorController.isTapeMode,
        onPressed: _handleLassoTap,
      ),
      _ToolbarIconButton(
        key: _tapeKey,
        icon: Icons.crop_16_9_outlined,
        tooltip: editorController.isStudyMode ? 'Tape (Study Mode)' : 'Tape',
        isSelected: !editorController.isPanMode && editorController.isTapeMode,
        showChevronDot:
            !editorController.isPanMode && editorController.isTapeMode,
        onPressed: _handleTapeTap,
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
      for (final colorValue in paletteColors)
        _ColorSwatchButton(
          colorValue: colorValue,
          isSelected: editorController.activeColorValue == colorValue,
          onTap: () => editorController.setActiveColorValue(colorValue),
        ),
      _ToolbarIconButton(
        icon: Icons.add,
        tooltip: 'Custom color',
        onPressed: () {
          _closePopover(notify: false);
          _showCustomColorDialog(context);
        },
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
        icon: Icons.timer_outlined,
        tooltip: 'Study Timer',
        isSelected: editorController.isStudyTimerOpen,
        onPressed: () {
          _closePopover(notify: false);
          editorController.toggleStudyTimer();
        },
      ),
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

    final dockMenuButton = PopupMenuButton<ToolbarDockEdge>(
      tooltip: 'Dock toolbar edge',
      initialValue: dockEdge,
      onSelected: (ToolbarDockEdge edge) {
        _closePopover(notify: false);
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
        return <PopupMenuEntry<ToolbarDockEdge>>[
          for (final edge in dockedEdges)
            PopupMenuItem<ToolbarDockEdge>(
              value: edge,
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
                  Text('Dock ${_dockLabel(edge)}'),
                ],
              ),
            ),
          const PopupMenuDivider(),
          PopupMenuItem<ToolbarDockEdge>(
            value: ToolbarDockEdge.floating,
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
                const Text('Float over canvas'),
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
        Flexible(child: scrollItems),
        _ToolbarDivider(isHorizontal: isHorizontal),
        dockMenuButton,
      ],
    );

    return Container(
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

  Future<void> _showCustomColorDialog(BuildContext context) async {
    final tokens = context.tokens;
    final noteflowController = widget.noteflowController;
    final editorController = widget.editorController;
    final palette = List<int>.from(
      noteflowController.settings.customPaletteColors,
    );
    final selectedColor = Color(editorController.activeColorValue);
    var red = (selectedColor.r * 255.0).round().clamp(0, 255);
    var green = (selectedColor.g * 255.0).round().clamp(0, 255);
    var blue = (selectedColor.b * 255.0).round().clamp(0, 255);
    int? editingIndex;

    const presetColors = <int>[
      0xFF1C1C1E,
      0xFF48484A,
      0xFF2F5D8C,
      0xFF1F6C9F,
      0xFF2E7D5B,
      0xFF6B8E23,
      0xFFC93B32,
      0xFFB83B2E,
      0xFFD97706,
      0xFFEAB308,
      0xFF6B4C9A,
      0xFF8A5A36,
    ];

    await showDialog<void>(
      context: context,
      builder: (BuildContext dialogContext) {
        return StatefulBuilder(
          builder: (BuildContext context, StateSetter setDialogState) {
            final currentColor = Color.fromARGB(255, red, green, blue);
            final argb = currentColor.toARGB32();
            final hexLabel =
                '#${(argb & 0x00FFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

            void setFromColorInt(int colorInt) {
              final c = Color(colorInt);
              red = (c.r * 255.0).round().clamp(0, 255);
              green = (c.g * 255.0).round().clamp(0, 255);
              blue = (c.b * 255.0).round().clamp(0, 255);
            }

            return AlertDialog(
              title: const Text('Custom Ink Color'),
              content: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 340),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: currentColor,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: tokens.hairlineDivider),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  hexLabel,
                                  style: Theme.of(context).textTheme.titleSmall,
                                ),
                                Text(
                                  editingIndex == null
                                      ? 'New swatch or select slot below'
                                      : 'Editing palette swatch ${editingIndex! + 1}',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'Palette Slots (tap to edit)',
                        style: Theme.of(context).textTheme.labelMedium,
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: <Widget>[
                          for (var i = 0; i < palette.length; i++)
                            InkWell(
                              borderRadius: BorderRadius.circular(22),
                              onTap: () {
                                setDialogState(() {
                                  editingIndex = i;
                                  setFromColorInt(palette[i]);
                                });
                              },
                              child: Container(
                                width: 44,
                                height: 44,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: editingIndex == i
                                        ? tokens.accent
                                        : Colors.transparent,
                                    width: 2,
                                  ),
                                ),
                                child: Container(
                                  width: 28,
                                  height: 28,
                                  decoration: BoxDecoration(
                                    color: Color(palette[i]),
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: tokens.hairlineDivider,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Text(
                        'Curated Presets',
                        style: Theme.of(context).textTheme.labelMedium,
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: presetColors.map((int preset) {
                          return InkWell(
                            borderRadius: BorderRadius.circular(22),
                            onTap: () {
                              setDialogState(() {
                                setFromColorInt(preset);
                              });
                            },
                            child: SizedBox(
                              width: 44,
                              height: 44,
                              child: Center(
                                child: Container(
                                  width: 26,
                                  height: 26,
                                  decoration: BoxDecoration(
                                    color: Color(preset),
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: argb == preset
                                          ? tokens.accent
                                          : tokens.hairlineDivider,
                                      width: argb == preset ? 2 : 1,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 14),
                      _RgbSliderRow(
                        label: 'R',
                        value: red,
                        activeColor: const Color(0xFFC93B32),
                        onChanged: (int v) => setDialogState(() => red = v),
                      ),
                      _RgbSliderRow(
                        label: 'G',
                        value: green,
                        activeColor: const Color(0xFF2E7D5B),
                        onChanged: (int v) => setDialogState(() => green = v),
                      ),
                      _RgbSliderRow(
                        label: 'B',
                        value: blue,
                        activeColor: const Color(0xFF2F5D8C),
                        onChanged: (int v) => setDialogState(() => blue = v),
                      ),
                    ],
                  ),
                ),
              ),
              actions: <Widget>[
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('Cancel'),
                ),
                if (editingIndex != null)
                  OutlinedButton(
                    onPressed: () {
                      palette[editingIndex!] = argb;
                      noteflowController.setCustomPaletteColors(palette);
                      editorController.setActiveColorValue(argb);
                      Navigator.of(dialogContext).pop();
                    },
                    child: const Text('Replace Swatch'),
                  ),
                FilledButton(
                  onPressed: () {
                    if (!palette.contains(argb)) {
                      if (palette.length >= 10) {
                        palette[palette.length - 1] = argb;
                      } else {
                        palette.add(argb);
                      }
                      noteflowController.setCustomPaletteColors(palette);
                    }
                    editorController.setActiveColorValue(argb);
                    Navigator.of(dialogContext).pop();
                  },
                  child: const Text('Add & Use'),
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
  });

  final Rect anchorRect;
  final ToolbarDockEdge dockEdge;
  final _ToolPopoverKind kind;
  final NoteflowController noteflowController;
  final EditorController editorController;
  final VoidCallback onDismiss;
  final VoidCallback onOpenBrushManager;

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
          child: Material(
            color: Colors.transparent,
            child: Container(
              width: popoverWidth,
              constraints: BoxConstraints(maxHeight: maxPopoverHeight),
              decoration: BoxDecoration(
                color: tokens.modalSurface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: tokens.hairlineDivider,
                  width: tokens.hairlineWidth,
                ),
                boxShadow: <BoxShadow>[
                  BoxShadow(
                    color: tokens.shadowColor.withValues(alpha: 0.05),
                    blurRadius: 14,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: ListenableBuilder(
                listenable: editorController,
                builder: (BuildContext context, _) {
                  return SingleChildScrollView(
                    padding: const EdgeInsets.all(14),
                    child: _buildContent(context, tokens),
                  );
                },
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
        return _LassoPopoverBody(editorController: editorController);
      case _ToolPopoverKind.tape:
        return _TapePopoverBody(editorController: editorController);
    }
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
  const _LassoPopoverBody({required this.editorController});

  final EditorController editorController;

  @override
  Widget build(BuildContext context) {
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

class _RgbSliderRow extends StatelessWidget {
  const _RgbSliderRow({
    required this.label,
    required this.value,
    required this.activeColor,
    required this.onChanged,
  });

  final String label;
  final int value;
  final Color activeColor;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        SizedBox(
          width: 20,
          child: Text(label, style: Theme.of(context).textTheme.labelLarge),
        ),
        Expanded(
          child: Slider(
            value: value.toDouble(),
            min: 0,
            max: 255,
            activeColor: activeColor,
            onChanged: (double next) => onChanged(next.round()),
          ),
        ),
        SizedBox(
          width: 34,
          child: Text(
            '$value',
            textAlign: TextAlign.end,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      ],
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

class _ColorSwatchButton extends StatelessWidget {
  const _ColorSwatchButton({
    required this.colorValue,
    required this.isSelected,
    required this.onTap,
  });

  final int colorValue;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Tooltip(
      message: 'Select ink color',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(22),
        child: SizedBox(
          width: 44,
          height: 44,
          child: Center(
            child: Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Color(colorValue),
                border: Border.all(
                  color: isSelected ? tokens.accent : tokens.hairlineDivider,
                  width: isSelected ? 2.5 : 1.0,
                ),
              ),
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
