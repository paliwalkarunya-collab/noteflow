import 'dart:async' show unawaited;
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme_tokens.dart';
import '../../models/models.dart';
import '../../state/noteflow_controller.dart';
import 'audio/audio_bar.dart';
import 'dockable_toolbar.dart';
import 'editor_controller.dart';
import 'hardware/apple_pencil_service.dart';
import 'ink/lasso_engine.dart';
import 'ink/layer_picture_cache.dart';
import 'ink_canvas_painter.dart';
import 'layers_drawer.dart';
import 'page_controls_bar.dart';
import 'paper_template_painter.dart';
import 'pdf/pdf_color_filter.dart';
import 'pdf/pdf_import_service.dart';
import 'pdf/pdf_page_backdrop.dart';
import 'study/outline_drawer.dart';
import 'study/study_timer_pill.dart';
import 'study/tape_painter.dart';
import 'workspace/floating_toolbar_host.dart';

class _StylusLockableTransformationController
    extends TransformationController {
  bool isLocked = false;

  @override
  set value(Matrix4 newValue) {
    if (isLocked) {
      return;
    }
    super.value = newValue;
  }
}

/// Claims stylus/inverted-stylus pointers immediately so InteractiveViewer only
/// pans/zooms on finger touch when Apple Pencil Only mode is active.
class _StylusCaptureRecognizer extends OneSequenceGestureRecognizer {
  _StylusCaptureRecognizer()
      : super(
          supportedDevices: const <PointerDeviceKind>{
            PointerDeviceKind.stylus,
            PointerDeviceKind.invertedStylus,
          },
        );

  @override
  String get debugDescription => 'stylus_capture';

  @override
  void addAllowedPointer(PointerDownEvent event) {
    startTrackingPointer(event.pointer, event.transform);
    resolve(GestureDisposition.accepted);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerUpEvent || event is PointerCancelEvent) {
      stopTrackingPointer(event.pointer);
    }
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}
}

class EditorScreen extends StatefulWidget {
  const EditorScreen({
    super.key,
    required this.controller,
    required this.notebookId,
  });

  final NoteflowController controller;
  final String notebookId;

  @override
  State<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends State<EditorScreen> {
  static const Size _infiniteCanvasSize = Size(4000, 4000);

  late final EditorController _editorController;
  late final _StylusLockableTransformationController _transformationController;
  late final StudyTimerController _studyTimerController;
  late final ApplePencilService _applePencilService;
  final ValueNotifier<int> _toggleColorPaletteSignal = ValueNotifier<int>(0);
  final LayerPictureCache _pictureCache = LayerPictureCache();

  final Set<int> _viewportDownPointers = <int>{};
  final Set<int> _downPointers = <int>{};
  final Set<int> _activeTouchPointers = <int>{};
  final Set<int> _blockedTouchPointers = <int>{};
  final ValueNotifier<bool> _viewportLockedNotifier = ValueNotifier<bool>(false);
  bool _stylusActive = false;
  int? _activePointerId;
  bool _activePointerIsStylus = false;

  Matrix4 _initialTransform = Matrix4.identity();
  bool _hasInitializedViewport = false;
  String? _lastPageLayoutKey;
  bool _isImportingPdf = false;
  bool _isDarkPaper = false;
  Color _accentColor = const Color(0xFF2F5D8C);
  Color _neutralColor = const Color(0xFF48484A);
  Color _handleFillColor = const Color(0xFFFFFFFF);

  @override
  void initState() {
    super.initState();
    _editorController = EditorController(
      noteflowController: widget.controller,
      notebookId: widget.notebookId,
    );
    _transformationController = _StylusLockableTransformationController()
      ..addListener(_onTransformChanged);
    _studyTimerController = StudyTimerController();
    _applePencilService = ApplePencilService(
      onGesture: _handleApplePencilGesture,
    )..attach();
  }

  void _handleApplePencilGesture(ApplePencilGesture gesture) {
    if (!mounted) {
      return;
    }
    final settings = widget.controller.settings;
    final action = gesture == ApplePencilGesture.doubleTap
        ? settings.pencilDoubleTapAction
        : settings.pencilSqueezeAction;
    dispatchApplePencilAction(
      action,
      editorController: _editorController,
      onToggleColorPalette: () {
        _toggleColorPaletteSignal.value++;
      },
    );
  }

  @override
  void dispose() {
    _applePencilService.detach();
    _toggleColorPaletteSignal.dispose();
    _transformationController.removeListener(_onTransformChanged);
    _transformationController.dispose();
    _viewportLockedNotifier.dispose();
    _pictureCache.dispose();
    _studyTimerController.dispose();
    _editorController.dispose();
    unawaited(widget.controller.flush());
    super.dispose();
  }

  static bool _isStylus(PointerDeviceKind kind) {
    return kind == PointerDeviceKind.stylus ||
        kind == PointerDeviceKind.invertedStylus;
  }

  void _onTransformChanged() {
    final scale = _transformationController.value.getMaxScaleOnAxis();
    _editorController.setZoomScale(scale);
  }

  void _handleBack() {
    unawaited(widget.controller.flush());
    Navigator.of(context).maybePop();
  }

  void _resetZoom() {
    _transformationController.value = Matrix4.copy(_initialTransform);
    _editorController.setZoomScale(1.0);
  }

  Future<void> _handleInsertPdfPages() async {
    if (_isImportingPdf) {
      return;
    }
    setState(() => _isImportingPdf = true);
    try {
      final service = PdfImportService(pdfStorage: widget.controller.pdfStorage);
      final result = await service.pickAndImportPdf(
        startIndex: _editorController.currentPageIndex + 1,
      );
      if (result == null || !mounted) {
        return;
      }
      final insertedIndex = _editorController.insertPdfPages(result.pages);
      if (insertedIndex >= 0 && mounted) {
        final count = result.pages.length;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              count == 1
                  ? 'Inserted 1 PDF page'
                  : 'Inserted $count PDF pages',
            ),
          ),
        );
      }
    } catch (error) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not insert PDF: $error'),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isImportingPdf = false);
      }
    }
  }

  Matrix4 _computeInitialTransform(Size viewportSize, NotePage page) {
    final canvasSize = page.canvasMode == CanvasMode.infiniteCanvas
        ? _infiniteCanvasSize
        : page.effectiveLogicalSize;
    if (page.canvasMode == CanvasMode.infiniteCanvas) {
      final dx = (viewportSize.width * 0.5) - (canvasSize.width * 0.5);
      final dy = (viewportSize.height * 0.5) - (canvasSize.height * 0.5);
      return Matrix4.translationValues(dx, dy, 0.0);
    }

    final dx = viewportSize.width > canvasSize.width
        ? (viewportSize.width - canvasSize.width) * 0.5
        : 24.0;
    final dy = viewportSize.height > canvasSize.height
        ? math.max(24.0, (viewportSize.height - canvasSize.height) * 0.35)
        : 24.0;
    return Matrix4.translationValues(dx, dy, 0.0);
  }

  void _scheduleViewportTransform(Size viewportSize, NotePage page) {
    final size = page.effectiveLogicalSize;
    final layoutKey =
        '${page.id}:${page.canvasMode.name}:${page.pageSize.name}:${size.width}x${size.height}';
    if (_hasInitializedViewport && _lastPageLayoutKey == layoutKey) {
      return;
    }
    _hasInitializedViewport = true;
    _lastPageLayoutKey = layoutKey;
    _initialTransform = _computeInitialTransform(viewportSize, page);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      _transformationController.value = Matrix4.copy(_initialTransform);
    });
  }

  void _syncViewportLock() {
    final pencilOnly = widget.controller.settings.applePencilOnly;
    if (!pencilOnly) {
      _activeTouchPointers.clear();
      _blockedTouchPointers.clear();
      _stylusActive = false;
      _transformationController.isLocked = false;
      if (_viewportLockedNotifier.value) {
        _viewportLockedNotifier.value = false;
      }
      return;
    }
    final locked = _stylusActive || _blockedTouchPointers.isNotEmpty;
    _transformationController.isLocked = locked;
    if (_viewportLockedNotifier.value != locked) {
      _viewportLockedNotifier.value = locked;
    }
  }

  void _onViewportPointerDown(PointerDownEvent event) {
    final pencilOnly = widget.controller.settings.applePencilOnly;
    if (pencilOnly && !_isStylus(event.kind)) {
      _activeTouchPointers.add(event.pointer);
      if (_stylusActive) {
        _blockedTouchPointers.add(event.pointer);
      }
      _syncViewportLock();
      // Palm/finger touch routes to InteractiveViewer without cancelling stylus ink.
      return;
    }
    _viewportDownPointers.add(event.pointer);
    if (_viewportDownPointers.length > 1) {
      _activePointerId = null;
      _activePointerIsStylus = false;
      _setStylusViewportLocked(false);
      _editorController.cancelStroke();
    }
  }

  void _setStylusViewportLocked(bool locked) {
    final pencilOnly = widget.controller.settings.applePencilOnly;
    if (locked && pencilOnly && _activeTouchPointers.isNotEmpty) {
      _blockedTouchPointers.addAll(_activeTouchPointers);
    }
    _stylusActive = locked;
    _syncViewportLock();
  }

  void _onViewportPointerUp(PointerUpEvent event) {
    _activeTouchPointers.remove(event.pointer);
    _blockedTouchPointers.remove(event.pointer);
    _viewportDownPointers.remove(event.pointer);
    if (_activePointerId == event.pointer) {
      _activePointerId = null;
      _activePointerIsStylus = false;
      _setStylusViewportLocked(false);
      _editorController.endStroke();
    } else {
      _syncViewportLock();
    }
  }

  void _onViewportPointerCancel(PointerCancelEvent event) {
    _activeTouchPointers.remove(event.pointer);
    _blockedTouchPointers.remove(event.pointer);
    _viewportDownPointers.remove(event.pointer);
    if (_activePointerId == event.pointer) {
      _activePointerId = null;
      _activePointerIsStylus = false;
      _setStylusViewportLocked(false);
      _editorController.cancelStroke();
    } else {
      _syncViewportLock();
    }
  }

  void _onPointerDown(PointerDownEvent event) {
    final pencilOnly = widget.controller.settings.applePencilOnly;
    final stylus = _isStylus(event.kind);
    if (pencilOnly && !stylus) {
      return;
    }

    _viewportDownPointers.add(event.pointer);
    _downPointers.add(event.pointer);
    if (_viewportDownPointers.length > 1 || _downPointers.length > 1) {
      _activePointerId = null;
      _activePointerIsStylus = false;
      _setStylusViewportLocked(false);
      _editorController.cancelStroke();
      return;
    }
    if (event.kind == PointerDeviceKind.mouse &&
        (event.buttons & kPrimaryMouseButton) == 0) {
      return;
    }
    _activePointerId = event.pointer;
    _activePointerIsStylus = stylus;
    _setStylusViewportLocked(pencilOnly && stylus);
    _editorController.startStroke(
      event.localPosition,
      event,
      bypassPanMode: pencilOnly && stylus,
    );
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (_activePointerId != event.pointer ||
        _viewportDownPointers.length != 1 ||
        _downPointers.length != 1) {
      return;
    }
    final pencilOnly = widget.controller.settings.applePencilOnly;
    _editorController.updateStroke(
      event.localPosition,
      event,
      bypassPanMode: pencilOnly && _activePointerIsStylus,
    );
  }

  void _onPointerUp(PointerUpEvent event) {
    _downPointers.remove(event.pointer);
    _viewportDownPointers.remove(event.pointer);
    if (_activePointerId == event.pointer) {
      _activePointerId = null;
      _activePointerIsStylus = false;
      _setStylusViewportLocked(false);
      _editorController.endStroke();
    }
  }

  void _onPointerCancel(PointerCancelEvent event) {
    _downPointers.remove(event.pointer);
    _viewportDownPointers.remove(event.pointer);
    if (_activePointerId == event.pointer) {
      _activePointerId = null;
      _activePointerIsStylus = false;
      _setStylusViewportLocked(false);
      _editorController.cancelStroke();
    }
  }

  void _paintActiveStroke(Canvas canvas, Size size) {
    // 0. Live study tape drag preview.
    final previewTape = _editorController.activePreviewTape;
    if (previewTape != null) {
      drawStudyTape(canvas, previewTape, isPreview: true);
      return;
    }

    // 1. Live lasso freehand loop.
    if (_editorController.isDrawingLassoLoop) {
      final loop = _editorController.activeLassoLoop;
      if (loop.length >= 2) {
        final invScale = (1.0 / _editorController.zoomScale).clamp(0.25, 2.5);
        drawDashedPath(
          canvas,
          loop,
          closed: false,
          dashLength: 6.0 * invScale,
          gapLength: 4.0 * invScale,
          paint: Paint()
            ..color = _accentColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5 * invScale
            ..strokeCap = StrokeCap.round
            ..isAntiAlias = true,
        );
      }
      return;
    }

    // 2. Live eraser ring cursor.
    final eraserPos = _editorController.activeEraserCursor;
    if (eraserPos != null &&
        _editorController.activeTool == StrokeToolType.eraser &&
        !_editorController.isLassoMode) {
      drawEraserCursor(
        canvas,
        position: eraserPos,
        radius: _editorController.eraserRadius,
        isPrecision: _editorController.eraserMode == EraserMode.precision,
        highlighterOnly: _editorController.eraserHighlighterOnly,
        accentColor: _accentColor,
        neutralColor: _neutralColor,
      );
      return;
    }

    // 3. Live lasso selection marquee + transformed preview strokes during move/resize.
    final selection = _editorController.lassoSelection;
    if (selection != null && _editorController.isLassoMode) {
      final previewToBounds = _editorController.lassoPreviewToBounds;
      final previewDelta = _editorController.lassoPreviewDelta;
      if (_editorController.isTransformingSelection) {
        for (final stroke in _editorController.getSelectedStrokes()) {
          final preview = transformStroke(
            stroke,
            delta: previewToBounds == null ? previewDelta : Offset.zero,
            fromBounds: previewToBounds == null ? null : selection.bounds,
            toBounds: previewToBounds,
          );
          drawStroke(canvas, preview, isDarkPaper: _isDarkPaper);
        }
      }
      drawLassoSelectionOverlay(
        canvas,
        selection: selection,
        accentColor: _accentColor,
        handleFillColor: _handleFillColor,
        zoomScale: _editorController.zoomScale,
        previewDelta: previewDelta,
        previewFromBounds: previewToBounds == null ? null : selection.bounds,
        previewToBounds: previewToBounds,
      );
    }

    // 4. Live active pen/highlighter/snapped shape stroke.
    if (!_editorController.hasActiveStroke) {
      return;
    }
    final layerId = _editorController.activeStrokeLayerId;
    final toolType = _editorController.activeStrokeToolType;
    final colorValue = _editorController.activeStrokeColorValue;
    final baseWidth = _editorController.activeStrokeBaseWidth;
    final opacity = _editorController.activeStrokeOpacity;
    if (layerId == null ||
        toolType == null ||
        colorValue == null ||
        baseWidth == null ||
        opacity == null) {
      return;
    }
    final layer = _editorController.findLayerOnCurrentPage(layerId);
    if (layer == null || layer.locked || !layer.visible) {
      return;
    }
    drawStrokePoints(
      canvas,
      _editorController.activeStrokePoints,
      toolType: toolType,
      colorValue: colorValue,
      baseWidth: baseWidth,
      opacity: opacity,
      brushProfile: _editorController.activeStrokeBrushProfile,
      smoothing: _editorController.activeStrokeSmoothing,
      pressureCurve: _editorController.activeStrokePressureCurve,
      velocityTaper: _editorController.activeStrokeVelocityTaper,
      tiltShading: _editorController.activeStrokeTiltShading,
      strokePattern: _editorController.activeStrokePattern,
      shapeKind: _editorController.activeStrokeShapeKind,
      layerOpacity: layer.opacity,
      bounds: Offset.zero & size,
      isDarkPaper: _isDarkPaper,
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    _accentColor = tokens.accent;
    _neutralColor = tokens.secondaryText;
    _handleFillColor = tokens.modalSurface;

    return AnimatedBuilder(
      animation: Listenable.merge(<Listenable>[
        widget.controller,
        _editorController,
      ]),
      builder: (BuildContext context, _) {
        final notebook = _editorController.notebook;
        final page = _editorController.currentPage;

        if (notebook == null || page == null) {
          return Scaffold(
            backgroundColor: tokens.canvasBackground,
            body: SafeArea(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      'Notebook not found',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: _handleBack,
                      child: const Text('Back to Library'),
                    ),
                  ],
                ),
              ),
            ),
          );
        }

        _pictureCache.retainLayerIds(
          page.layers.map((NoteLayer l) => l.id).toSet(),
        );

        final dockEdge = widget.controller.settings.toolbarDockEdge;
        final toolbar = Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          child: DockableToolbar(
            noteflowController: widget.controller,
            editorController: _editorController,
            onBack: _handleBack,
            onResetZoom: _resetZoom,
            toggleColorPaletteListenable: _toggleColorPaletteSignal,
          ),
        );

        final canvasStage = Expanded(
          child: LayoutBuilder(
            builder: (BuildContext context, BoxConstraints stageConstraints) {
              final stageSize = Size(
                stageConstraints.maxWidth.isFinite
                    ? stageConstraints.maxWidth
                    : 800,
                stageConstraints.maxHeight.isFinite
                    ? stageConstraints.maxHeight
                    : 600,
              );
              final maxDrawerWidth = stageConstraints.maxWidth.isFinite
                  ? stageConstraints.maxWidth
                  : LayersDrawer.drawerWidth;
              return Stack(
                children: <Widget>[
                  Positioned.fill(
                    child: _buildCanvasViewport(context, page, tokens),
                  ),
                  if (_editorController.lassoSelection != null &&
                      _editorController.isLassoMode)
                    _LassoActionPillOverlay(
                      stageSize: stageSize,
                      transformationController: _transformationController,
                      editorController: _editorController,
                      noteflowController: widget.controller,
                    ),
                  Positioned(
                    left: 16,
                    right: 16,
                    bottom: 12,
                    child: Center(
                      child: PageControlsBar(
                        editorController: _editorController,
                        onInsertPdf: _handleInsertPdfPages,
                        showSmartPdfDarkToggle: page.isPdfPage &&
                            tokens.mode == AppThemeMode.oledDark,
                        smartPdfDarkMode:
                            widget.controller.settings.smartPdfDarkMode,
                        onToggleSmartPdfDarkMode: () => widget.controller
                            .setSmartPdfDarkMode(
                          !widget.controller.settings.smartPdfDarkMode,
                        ),
                      ),
                    ),
                  ),
                  if (_editorController.isAudioBarOpen)
                    Positioned(
                      top: dockEdge == ToolbarDockEdge.floating ? 72.0 : 10.0,
                      left: 12,
                      right: 12,
                      child: Center(
                        child: AudioBar(
                          editorController: _editorController,
                          audioStorage: widget.controller.audioStorage,
                          onClose: () => _editorController.setAudioBarOpen(false),
                        ),
                      ),
                    ),
                  if (dockEdge == ToolbarDockEdge.floating)
                    FloatingToolbarHost(
                      stageSize: stageSize,
                      noteflowController: widget.controller,
                      editorController: _editorController,
                      onBack: _handleBack,
                      onResetZoom: _resetZoom,
                      toggleColorPaletteListenable: _toggleColorPaletteSignal,
                    ),
                  if (_editorController.isLayersDrawerOpen)
                    Positioned(
                      top: 0,
                      bottom: 0,
                      right: 0,
                      child: LayersDrawer(
                        editorController: _editorController,
                        maxWidth: maxDrawerWidth,
                      ),
                    ),
                  if (_editorController.isOutlineDrawerOpen)
                    Positioned(
                      top: 0,
                      bottom: 0,
                      right: 0,
                      child: OutlineDrawer(
                        editorController: _editorController,
                        maxWidth: maxDrawerWidth,
                      ),
                    ),
                  if (_editorController.isStudyTimerOpen)
                    StudyTimerPill(
                      controller: _studyTimerController,
                      stageSize: stageSize,
                      initialTop:
                          dockEdge == ToolbarDockEdge.floating ? 72.0 : 12.0,
                      onClose: () => _editorController.setStudyTimerOpen(false),
                    ),
                ],
              );
            },
          ),
        );

        final Widget layoutBody;
        switch (dockEdge) {
          case ToolbarDockEdge.top:
            layoutBody = Column(
              children: <Widget>[
                Center(child: toolbar),
                canvasStage,
              ],
            );
          case ToolbarDockEdge.bottom:
            layoutBody = Column(
              children: <Widget>[
                canvasStage,
                Center(child: toolbar),
              ],
            );
          case ToolbarDockEdge.left:
            layoutBody = Row(
              children: <Widget>[
                Center(child: toolbar),
                canvasStage,
              ],
            );
          case ToolbarDockEdge.right:
            layoutBody = Row(
              children: <Widget>[
                canvasStage,
                Center(child: toolbar),
              ],
            );
          case ToolbarDockEdge.floating:
            layoutBody = Column(
              children: <Widget>[
                canvasStage,
              ],
            );
        }

        return Scaffold(
          backgroundColor: tokens.canvasBackground,
          body: SafeArea(
            child: layoutBody,
          ),
        );
      },
    );
  }

  Widget _buildCanvasViewport(
    BuildContext context,
    NotePage page,
    AppThemeTokens tokens,
  ) {
    final isInfinite = page.canvasMode == CanvasMode.infiniteCanvas;
    final canvasSize =
        isInfinite ? _infiniteCanvasSize : page.effectiveLogicalSize;
    final paperColor = page.paperColorValue == kThemePaperColorSentinel
        ? tokens.paperSurface
        : Color(page.paperColorValue);
    final templateLineColor = page.templateLineColorValue == null
        ? tokens.templateLineColor
        : Color(page.templateLineColorValue!);
    final invertPdf = shouldApplySmartPdfDarkMode(
      smartPdfDarkMode: widget.controller.settings.smartPdfDarkMode,
      themeMode: tokens.mode,
    );
    _isDarkPaper = page.isPdfPage
        ? invertPdf
        : paperColor.computeLuminance() < 0.35;
    final pencilOnly = widget.controller.settings.applePencilOnly;
    if (!pencilOnly &&
        (_transformationController.isLocked ||
            _stylusActive ||
            _activeTouchPointers.isNotEmpty ||
            _blockedTouchPointers.isNotEmpty)) {
      _activeTouchPointers.clear();
      _blockedTouchPointers.clear();
      _stylusActive = false;
      _transformationController.isLocked = false;
      if (_viewportLockedNotifier.value) {
        _viewportLockedNotifier.value = false;
      }
    }

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final viewportSize = Size(
          constraints.maxWidth.isFinite ? constraints.maxWidth : 800,
          constraints.maxHeight.isFinite ? constraints.maxHeight : 600,
        );
        _scheduleViewportTransform(viewportSize, page);

        Widget canvasInteractiveChild = Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: _onPointerDown,
          onPointerMove: _onPointerMove,
          onPointerUp: _onPointerUp,
          onPointerCancel: _onPointerCancel,
          child: Container(
            width: canvasSize.width,
            height: canvasSize.height,
            decoration: BoxDecoration(
              boxShadow: isInfinite
                  ? null
                  : <BoxShadow>[
                      BoxShadow(
                        color: tokens.shadowColor,
                        blurRadius: 18,
                        offset: const Offset(0, 4),
                      ),
                    ],
              border: Border.all(
                color: tokens.hairlineDivider,
                width: tokens.hairlineWidth,
              ),
            ),
            child: RepaintBoundary(
              child: Builder(
                builder: (BuildContext context) {
                  final activeLayerIndex = page.layers.indexWhere(
                    (NoteLayer l) => l.id == _editorController.activeLayerId,
                  );
                  final hasAboveVisibleLayers = activeLayerIndex >= 0 &&
                      activeLayerIndex < page.layers.length - 1 &&
                      page.layers
                          .sublist(activeLayerIndex + 1)
                          .any((NoteLayer l) => l.visible);
                  final belowLayers = hasAboveVisibleLayers
                      ? page.layers.sublist(0, activeLayerIndex + 1)
                      : page.layers;
                  final aboveLayers = hasAboveVisibleLayers
                      ? page.layers.sublist(activeLayerIndex + 1)
                      : const <NoteLayer>[];

                      final hiddenIds =
                          _editorController.isTransformingSelection &&
                                  _editorController.lassoSelection != null
                              ? _editorController.lassoSelection!.strokeIds
                              : const <String>{};
                      return Stack(
                        children: <Widget>[
                          RepaintBoundary(
                            child: CustomPaint(
                              size: canvasSize,
                              painter: PaperTemplatePainter(
                                template: page.template,
                                paperColor: paperColor,
                                lineColor: templateLineColor,
                                spacing: page.templateSpacing,
                                lineOpacity: page.templateLineOpacity,
                                showMarginLine:
                                    !isInfinite && page.showMarginLine,
                              ),
                            ),
                          ),
                          if (page.isPdfPage)
                            RepaintBoundary(
                              child: PdfPageBackdrop(
                                pdfStorage: widget.controller.pdfStorage,
                                pdfDocumentId: page.pdfDocumentId!,
                                pdfPageNumber: page.pdfPageNumber!,
                                size: canvasSize,
                                invertColors: invertPdf,
                                fallbackPaperColor: paperColor,
                              ),
                            ),
                          RepaintBoundary(
                            child: CustomPaint(
                              size: canvasSize,
                              painter: InkCanvasPainter(
                                layers: belowLayers,
                                pictureCache: _pictureCache,
                                isDarkPaper: _isDarkPaper,
                                hiddenStrokeIds: hiddenIds,
                              ),
                            ),
                          ),
                          RepaintBoundary(
                            child: CustomPaint(
                              size: canvasSize,
                              painter: ActiveStrokePainter(
                                repaint: _editorController.activeStrokeListenable,
                                paintActiveStroke: _paintActiveStroke,
                              ),
                            ),
                          ),
                          if (aboveLayers.isNotEmpty)
                            RepaintBoundary(
                              child: CustomPaint(
                                size: canvasSize,
                                painter: InkCanvasPainter(
                                  layers: aboveLayers,
                                  pictureCache: _pictureCache,
                                  isDarkPaper: _isDarkPaper,
                                  hiddenStrokeIds: hiddenIds,
                                ),
                              ),
                            ),
                          StudyTapesOverlay(
                            tapes: page.tapes,
                            canvasSize: canvasSize,
                          ),
                        ],
                      );
                },
              ),
            ),
          ),
        );

        if (pencilOnly) {
          canvasInteractiveChild = RawGestureDetector(
            gestures: <Type, GestureRecognizerFactory>{
              _StylusCaptureRecognizer:
                  GestureRecognizerFactoryWithHandlers<_StylusCaptureRecognizer>(
                _StylusCaptureRecognizer.new,
                (_StylusCaptureRecognizer _) {},
              ),
            },
            behavior: HitTestBehavior.translucent,
            child: canvasInteractiveChild,
          );
        }

        return Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: _onViewportPointerDown,
          onPointerUp: _onViewportPointerUp,
          onPointerCancel: _onViewportPointerCancel,
          child: ValueListenableBuilder<bool>(
            valueListenable: _viewportLockedNotifier,
            child: canvasInteractiveChild,
            builder: (BuildContext context, bool viewportLocked, Widget? child) {
              final lockViewport = pencilOnly && viewportLocked;
              return InteractiveViewer(
                transformationController: _transformationController,
                panEnabled:
                    !lockViewport && (_editorController.isPanMode || pencilOnly),
                scaleEnabled: !lockViewport,
                minScale: 0.4,
                maxScale: 4.0,
                constrained: false,
                boundaryMargin: isInfinite
                    ? const EdgeInsets.all(2000)
                    : EdgeInsets.symmetric(
                        horizontal: math.max(240.0, viewportSize.width * 0.6),
                        vertical: math.max(240.0, viewportSize.height * 0.6),
                      ),
                child: child!,
              );
            },
          ),
        );
      },
    );
  }
}

class _LassoActionPillOverlay extends StatelessWidget {
  const _LassoActionPillOverlay({
    required this.stageSize,
    required this.transformationController,
    required this.editorController,
    required this.noteflowController,
  });

  final Size stageSize;
  final TransformationController transformationController;
  final EditorController editorController;
  final NoteflowController noteflowController;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final page = editorController.currentPage;
    if (page == null) {
      return const SizedBox.shrink();
    }

    return AnimatedBuilder(
      animation: Listenable.merge(<Listenable>[
        transformationController,
        editorController.activeStrokeListenable,
      ]),
      builder: (BuildContext context, _) {
        final sel = editorController.lassoSelection;
        if (sel == null || sel.isEmpty) {
          return const SizedBox.shrink();
        }
        final activeBounds = editorController.lassoPreviewToBounds ??
            sel.bounds.shift(editorController.lassoPreviewDelta);
        final matrix = transformationController.value;
        final topLeft = MatrixUtils.transformPoint(matrix, activeBounds.topLeft);
        final bottomRight =
            MatrixUtils.transformPoint(matrix, activeBounds.bottomRight);
        final viewportRect = Rect.fromPoints(topLeft, bottomRight);

        const pillHeight = 52.0;
        const margin = 10.0;
        final maxPillWidth = math.max(120.0, stageSize.width - 16.0);
        final estimatedWidth = math.min(230.0, maxPillWidth);

        final rawLeft = viewportRect.center.dx - (estimatedWidth * 0.5);
        final left = rawLeft
            .clamp(8.0, math.max(8.0, stageSize.width - estimatedWidth - 8.0))
            .toDouble();
        var top = viewportRect.top - pillHeight - margin;
        if (top < 8.0) {
          top = viewportRect.bottom + margin;
        }
        top = top
            .clamp(8.0, math.max(8.0, stageSize.height - pillHeight - 72.0))
            .toDouble();

        final targetLayers = page.layers
            .where((NoteLayer l) => l.visible && !l.locked)
            .toList();
        final palette = noteflowController.settings.customPaletteColors;

        return Positioned(
          left: left,
          top: top,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxPillWidth),
            child: Material(
              color: Colors.transparent,
              child: Container(
                height: pillHeight,
                padding: const EdgeInsets.symmetric(horizontal: 4),
                decoration: BoxDecoration(
                  color: tokens.floatingToolbarSurface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: tokens.hairlineDivider,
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
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      PopupMenuButton<int>(
                        tooltip: 'Recolor selection',
                        onSelected: editorController.recolorSelection,
                        constraints: const BoxConstraints(
                          minWidth: 44,
                          minHeight: 44,
                        ),
                        itemBuilder: (BuildContext context) {
                          return <PopupMenuEntry<int>>[
                            for (final colorValue in palette)
                              PopupMenuItem<int>(
                                value: colorValue,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    Container(
                                      width: 20,
                                      height: 20,
                                      decoration: BoxDecoration(
                                        color: Color(colorValue),
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: tokens.hairlineDivider,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Text(
                                      '#${(colorValue & 0x00FFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}',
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
                            Icons.palette_outlined,
                            size: 19,
                            color: tokens.primaryText,
                          ),
                        ),
                      ),
                      Tooltip(
                        message: 'Duplicate selection',
                        child: IconButton(
                          onPressed: editorController.duplicateSelection,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 44,
                            minHeight: 44,
                          ),
                          icon: Icon(
                            Icons.copy_outlined,
                            size: 19,
                            color: tokens.primaryText,
                          ),
                        ),
                      ),
                      PopupMenuButton<String>(
                        tooltip: 'Move selection to layer',
                        enabled: targetLayers.length > 1,
                        onSelected: editorController.moveSelectionToLayer,
                        constraints: const BoxConstraints(
                          minWidth: 44,
                          minHeight: 44,
                        ),
                        itemBuilder: (BuildContext context) {
                          return <PopupMenuEntry<String>>[
                            for (final layer in targetLayers)
                              PopupMenuItem<String>(
                                value: layer.id,
                                child: Text(
                                  layer.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ];
                        },
                        child: SizedBox(
                          width: 44,
                          height: 44,
                          child: Icon(
                            Icons.drive_file_move_outlined,
                            size: 19,
                            color: targetLayers.length > 1
                                ? tokens.primaryText
                                : tokens.mutedText,
                          ),
                        ),
                      ),
                      Tooltip(
                        message: 'Delete selection',
                        child: IconButton(
                          onPressed: editorController.deleteSelection,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 44,
                            minHeight: 44,
                          ),
                          icon: Icon(
                            Icons.delete_outline,
                            size: 19,
                            color: tokens.destructive,
                          ),
                        ),
                      ),
                      Tooltip(
                        message: 'Clear selection',
                        child: IconButton(
                          onPressed: editorController.clearLassoSelection,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 44,
                            minHeight: 44,
                          ),
                          icon: Icon(
                            Icons.close,
                            size: 18,
                            color: tokens.secondaryText,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
