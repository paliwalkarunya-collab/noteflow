import 'dart:async' show unawaited;
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme_tokens.dart';
import '../../models/models.dart';
import '../../state/noteflow_controller.dart';
import '../../storage/notebook_backup.dart';
import 'audio/audio_bar.dart';
import 'dockable_toolbar.dart';
import 'editor_controller.dart';
import 'hardware/apple_pencil_service.dart';
import 'hardware/apple_pencil_settings_dialog.dart';
import 'ink/lasso_engine.dart';
import 'ink/layer_picture_cache.dart';
import 'ink_canvas_painter.dart';
import 'layers_drawer.dart';
import 'page_controls_bar.dart';
import 'page_grid_overlay.dart';
import 'paper_template_painter.dart';
import 'pdf/pdf_color_filter.dart';
import 'pdf/pdf_import_service.dart';
import 'pdf/pdf_page_backdrop.dart';
import 'study/outline_drawer.dart';
import 'study/study_timer_pill.dart';
import 'study/tape_painter.dart';
import 'workspace/floating_toolbar_host.dart';
import 'workspace/paper_customizer_dialog.dart';

class _StylusLockableTransformationController
    extends TransformationController {
  bool isLocked = false;
  bool lockHorizontalAtOneX = false;

  @override
  set value(Matrix4 newValue) {
    if (isLocked) {
      return;
    }
    var effective = newValue;
    if (lockHorizontalAtOneX) {
      final scale = newValue.getMaxScaleOnAxis();
      if (scale <= 1.001 && newValue.storage[12] != 0.0) {
        effective = Matrix4.copy(newValue)..storage[12] = 0.0;
      }
    }
    super.value = effective;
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

class _PageLayoutMetric {
  const _PageLayoutMetric({
    required this.index,
    required this.top,
    required this.height,
    required this.stageWidth,
    required this.page,
  });

  final int index;
  final double top;
  final double height;
  final double stageWidth;
  final NotePage page;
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
  static const double _pageGap = 10.0;
  static const double _footerHeight = 64.0;
  static const double _bottomControlsClearance = 76.0;

  late String _activeNotebookId;
  late EditorController _editorController;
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
  String? _lastViewportModeKey;
  List<_PageLayoutMetric> _pageMetrics = const <_PageLayoutMetric>[];
  Size _lastViewportSize = const Size(800, 600);
  double _lastTotalStackHeight = 0.0;
  bool _isSyncingScrollPage = false;
  bool _isImportingPdf = false;
  bool _isPageGridOpen = false;
  Color _accentColor = const Color(0xFF2F5D8C);
  Color _neutralColor = const Color(0xFF48484A);
  Color _handleFillColor = const Color(0xFFFFFFFF);

  @override
  void initState() {
    super.initState();
    _activeNotebookId = widget.notebookId;
    widget.controller.ensureOpenNotebookTab(_activeNotebookId, notify: false);
    _editorController = _createEditorController(_activeNotebookId);
    _transformationController = _StylusLockableTransformationController()
      ..addListener(_onTransformChanged);
    _studyTimerController = StudyTimerController();
    _applePencilService = ApplePencilService(
      onGesture: _handleApplePencilGesture,
    )..attach();
  }

  EditorController _createEditorController(String notebookId) {
    final controller = EditorController(
      noteflowController: widget.controller,
      notebookId: notebookId,
    );
    controller.pageJumpRequestRevision.addListener(_onPageJumpRequested);
    return controller;
  }

  Future<void> _switchToNotebook(String notebookId) async {
    if (notebookId == _activeNotebookId ||
        widget.controller.findNotebook(notebookId) == null) {
      return;
    }
    widget.controller.ensureOpenNotebookTab(notebookId, notify: false);
    await widget.controller.flush();
    if (!mounted) {
      return;
    }
    _editorController.pageJumpRequestRevision.removeListener(_onPageJumpRequested);
    _editorController.dispose();
    _pictureCache.clear();
    setState(() {
      _activeNotebookId = notebookId;
      _editorController = _createEditorController(notebookId);
      _hasInitializedViewport = false;
      _lastViewportModeKey = null;
      _pageMetrics = const <_PageLayoutMetric>[];
      _isPageGridOpen = false;
    });
  }

  void _closeTab(String notebookId) {
    final currentTabs = widget.controller.openNotebookIds;
    final closingIdx = currentTabs.indexOf(notebookId);
    widget.controller.closeOpenNotebookTab(notebookId);
    final remaining = widget.controller.openNotebookIds;
    if (notebookId != _activeNotebookId) {
      return;
    }
    if (remaining.isEmpty) {
      _handleBack();
      return;
    }
    final nextIdx =
        closingIdx <= 0 ? 0 : math.min(closingIdx - 1, remaining.length - 1);
    unawaited(_switchToNotebook(remaining[nextIdx]));
  }

  void _closeOtherTabs() {
    widget.controller.closeOtherOpenNotebookTabs(_activeNotebookId);
  }

  void _closeAllTabs() {
    widget.controller.closeAllOpenNotebookTabs();
    _handleBack();
  }

  Future<void> _uploadPdfAsNewTab() async {
    if (_isImportingPdf) {
      return;
    }
    setState(() => _isImportingPdf = true);
    try {
      final service = PdfImportService(pdfStorage: widget.controller.pdfStorage);
      final result = await service.pickAndImportPdf();
      if (result == null || !mounted) {
        return;
      }
      final created = widget.controller.createPdfNotebook(
        title: result.title,
        pages: result.pages,
      );
      await _switchToNotebook(created.id);
    } catch (error) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not upload PDF: $error')),
      );
    } finally {
      if (mounted) {
        setState(() => _isImportingPdf = false);
      }
    }
  }

  Future<void> _importBackupAsNewTab() async {
    try {
      final imported = await pickAndImportNotebookBackup(
        controller: widget.controller,
      );
      if (imported == null || !mounted) {
        return;
      }
      await _switchToNotebook(imported.id);
    } catch (error) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not import notebook: $error')),
      );
    }
  }

  Future<void> _showSwitchOrOpenNotebookDialog() async {
    final notebooks = widget.controller.notebooks;
    final openIds = widget.controller.openNotebookIds.toSet();
    final chosenId = await showDialog<String>(
      context: context,
      builder: (BuildContext dialogContext) {
        final tokens = dialogContext.tokens;
        return AlertDialog(
          title: const Text('Switch or Open Notebook'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360, maxHeight: 380),
            child: SizedBox(
              width: double.maxFinite,
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: notebooks.length,
                separatorBuilder: (_, _) =>
                    Divider(height: 1, color: tokens.hairlineDivider),
                itemBuilder: (BuildContext context, int index) {
                  final nb = notebooks[index];
                  final isCurrent = nb.id == _activeNotebookId;
                  final isOpen = openIds.contains(nb.id);
                  return ListTile(
                    leading: Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: Color(nb.coverColorValue),
                        shape: BoxShape.circle,
                      ),
                    ),
                    title: Text(
                      nb.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      '${nb.pages.length} ${nb.pages.length == 1 ? 'page' : 'pages'}',
                    ),
                    trailing: isCurrent
                        ? Icon(Icons.check, color: tokens.accent, size: 18)
                        : (isOpen
                            ? Text(
                                'Open',
                                style: Theme.of(context)
                                    .textTheme
                                    .labelSmall
                                    ?.copyWith(color: tokens.accent),
                              )
                            : null),
                    onTap: () => Navigator.of(dialogContext).pop(nb.id),
                  );
                },
              ),
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancel'),
            ),
          ],
        );
      },
    );
    if (chosenId != null && mounted) {
      await _switchToNotebook(chosenId);
    }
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
    _editorController.pageJumpRequestRevision.removeListener(
      _onPageJumpRequested,
    );
    _editorController.dispose();
    unawaited(widget.controller.flush());
    super.dispose();
  }

  static bool _isStylus(PointerDeviceKind kind) {
    return kind == PointerDeviceKind.stylus ||
        kind == PointerDeviceKind.invertedStylus;
  }

  void _onPageJumpRequested() {
    if (!mounted || _pageMetrics.isEmpty) {
      return;
    }
    final targetIndex = _editorController.currentPageIndex;
    if (targetIndex < 0 || targetIndex >= _pageMetrics.length) {
      return;
    }
    final pages = _editorController.pages;
    if (pages.length == 1 && pages.first.canvasMode == CanvasMode.infiniteCanvas) {
      return;
    }
    final metric = _pageMetrics[targetIndex];
    final currentMatrix = _transformationController.value;
    final scale = currentMatrix.getMaxScaleOnAxis().clamp(1.0, 4.0);
    final maxScrollY = math.max(
      0.0,
      _lastTotalStackHeight * scale - _lastViewportSize.height,
    );
    final targetY = -(metric.top * scale).clamp(0.0, maxScrollY);
    final nextMatrix = Matrix4.copy(currentMatrix)..storage[13] = targetY;
    _isSyncingScrollPage = true;
    _transformationController.value = nextMatrix;
    _isSyncingScrollPage = false;
  }

  void _onTransformChanged() {
    final matrix = _transformationController.value;
    final scale = matrix.getMaxScaleOnAxis();
    _editorController.setZoomScale(scale);

    if (_isSyncingScrollPage || _pageMetrics.isEmpty) {
      return;
    }
    final pages = _editorController.pages;
    if (pages.length == 1 && pages.first.canvasMode == CanvasMode.infiniteCanvas) {
      return;
    }
    final viewportCenterY =
        (-matrix.storage[13] + _lastViewportSize.height * 0.45) /
            math.max(0.1, scale);
    var bestIndex = _editorController.currentPageIndex;
    var bestDistance = double.infinity;
    for (final metric in _pageMetrics) {
      final bottom = metric.top + metric.height;
      if (viewportCenterY >= metric.top && viewportCenterY <= bottom) {
        bestIndex = metric.index;
        break;
      }
      final dist = viewportCenterY < metric.top
          ? metric.top - viewportCenterY
          : viewportCenterY - bottom;
      if (dist < bestDistance) {
        bestDistance = dist;
        bestIndex = metric.index;
      }
    }
    if (bestIndex != _editorController.currentPageIndex) {
      _editorController.setCurrentPageIndexFromScroll(bestIndex);
    }
  }

  void _handleBack() {
    unawaited(widget.controller.flush());
    Navigator.of(context).maybePop();
  }

  void _resetZoom() {
    final pages = _editorController.pages;
    final isSingleInfinite =
        pages.length == 1 && pages.first.canvasMode == CanvasMode.infiniteCanvas;
    if (isSingleInfinite) {
      _transformationController.value = Matrix4.copy(_initialTransform);
      _editorController.setZoomScale(1.0);
      return;
    }
    final current = _transformationController.value;
    final currentScale = math.max(1.0, current.getMaxScaleOnAxis());
    final currentContentY = -current.storage[13] / currentScale;
    final maxScrollY =
        math.max(0.0, _lastTotalStackHeight - _lastViewportSize.height);
    final nextTy = -currentContentY.clamp(0.0, maxScrollY);
    _transformationController.value = Matrix4.translationValues(0.0, nextTy, 0.0);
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

  Matrix4 _computeInitialInfiniteTransform(Size viewportSize) {
    final dx = (viewportSize.width * 0.5) - (_infiniteCanvasSize.width * 0.5);
    final dy = (viewportSize.height * 0.5) - (_infiniteCanvasSize.height * 0.5);
    return Matrix4.translationValues(dx, dy, 0.0);
  }

  void _scheduleViewportTransform({
    required Size viewportSize,
    required bool isSingleInfinite,
    required String modeKey,
  }) {
    if (_hasInitializedViewport && _lastViewportModeKey == modeKey) {
      return;
    }
    _hasInitializedViewport = true;
    _lastViewportModeKey = modeKey;
    _initialTransform = isSingleInfinite
        ? _computeInitialInfiniteTransform(viewportSize)
        : Matrix4.identity();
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

  void _onPagePointerDown(int pageIndex, PointerDownEvent event) {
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
    _editorController.selectPageForStroke(pageIndex);
    _activePointerId = event.pointer;
    _activePointerIsStylus = stylus;
    _setStylusViewportLocked(pencilOnly && stylus);
    _editorController.startStroke(
      event.localPosition,
      event,
      bypassPanMode: stylus,
    );
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (_activePointerId != event.pointer ||
        _viewportDownPointers.length != 1 ||
        _downPointers.length != 1) {
      return;
    }
    _editorController.updateStroke(
      event.localPosition,
      event,
      bypassPanMode: _activePointerIsStylus,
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

  static bool _isDarkPaperForPage(
    NotePage page,
    AppThemeTokens tokens,
    bool smartPdfDarkMode,
  ) {
    final paperColor = page.paperColorValue == kThemePaperColorSentinel
        ? tokens.paperSurface
        : Color(page.paperColorValue);
    final invertPdf = shouldApplySmartPdfDarkMode(
      smartPdfDarkMode: smartPdfDarkMode,
      themeMode: tokens.mode,
    );
    return page.isPdfPage
        ? invertPdf
        : paperColor.computeLuminance() < 0.35;
  }

  void _paintActiveStrokeForPage(
    NotePage page,
    bool isDarkPaper,
    Canvas canvas,
    Size size,
  ) {
    final isCurrentPage = _editorController.currentPage?.id == page.id;

    // 0. Live study tape drag preview.
    final previewTape = _editorController.activePreviewTape;
    if (previewTape != null && isCurrentPage) {
      drawStudyTape(canvas, previewTape, isPreview: true);
      return;
    }

    // 1. Live lasso freehand loop.
    if (_editorController.isDrawingLassoLoop && isCurrentPage) {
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
        isCurrentPage &&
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
    if (selection != null && isCurrentPage && _editorController.isLassoMode) {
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
          drawStroke(canvas, preview, isDarkPaper: isDarkPaper);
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
    if (!_editorController.hasActiveStroke ||
        _editorController.activeStrokePageId != page.id) {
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
    NoteLayer? layer;
    for (final candidate in page.layers) {
      if (candidate.id == layerId) {
        layer = candidate;
        break;
      }
    }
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
      isDarkPaper: isDarkPaper,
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
        final pages = _editorController.pages;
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

        // Keep cached baked pictures across all pages of this notebook.
        _pictureCache.retainLayerIds(<String>{
          for (final p in pages)
            for (final l in p.layers) l.id,
        });

        final dockEdge = widget.controller.settings.toolbarDockEdge;
        final isVerticalRail = dockEdge == ToolbarDockEdge.left ||
            dockEdge == ToolbarDockEdge.right;
        final toolbar = Padding(
          padding: isVerticalRail
              ? const EdgeInsets.symmetric(horizontal: 4, vertical: 6)
              : const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          child: DockableToolbar(
            noteflowController: widget.controller,
            editorController: _editorController,
            onBack: _handleBack,
            onResetZoom: _resetZoom,
            onOpenPageGrid: () => setState(() => _isPageGridOpen = true),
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
                    child: _buildCanvasViewport(
                      context,
                      pages,
                      page,
                      tokens,
                    ),
                  ),
                  if (_editorController.lassoSelection != null &&
                      _editorController.isLassoMode)
                    _LassoActionPillOverlay(
                      stageSize: stageSize,
                      transformationController: _transformationController,
                      editorController: _editorController,
                      noteflowController: widget.controller,
                      pageMetrics: _pageMetrics,
                    ),
                  // Subtle corner page counter badge (tappable to open Page Grid).
                  Positioned(
                    top: dockEdge == ToolbarDockEdge.floating ? 68.0 : 10.0,
                    right: 12,
                    child: GestureDetector(
                      onTap: () => setState(() => _isPageGridOpen = true),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: tokens.floatingToolbarSurface
                              .withValues(alpha: 0.92),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: tokens.hairlineDivider,
                            width: tokens.hairlineWidth,
                          ),
                        ),
                        child: Text(
                          '${_editorController.currentPageIndex + 1} / ${pages.length}',
                          style: Theme.of(context)
                              .textTheme
                              .labelSmall
                              ?.copyWith(
                                color: tokens.secondaryText,
                                fontWeight: FontWeight.w600,
                              ),
                        ),
                      ),
                    ),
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
                      onOpenPageGrid: () => setState(() => _isPageGridOpen = true),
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

        final Widget dockBody;
        switch (dockEdge) {
          case ToolbarDockEdge.top:
            dockBody = Column(
              children: <Widget>[
                Center(child: toolbar),
                canvasStage,
              ],
            );
          case ToolbarDockEdge.bottom:
            dockBody = Column(
              children: <Widget>[
                canvasStage,
                Center(child: toolbar),
              ],
            );
          case ToolbarDockEdge.left:
            dockBody = Row(
              children: <Widget>[
                toolbar,
                canvasStage,
              ],
            );
          case ToolbarDockEdge.right:
            dockBody = Row(
              children: <Widget>[
                canvasStage,
                toolbar,
              ],
            );
          case ToolbarDockEdge.floating:
            dockBody = Column(
              children: <Widget>[
                canvasStage,
              ],
            );
        }

        final openTabs = widget.controller.openNotebooks.isNotEmpty
            ? widget.controller.openNotebooks
            : <Notebook>[notebook];

        return Scaffold(
          backgroundColor: tokens.canvasBackground,
          body: SafeArea(
            child: Stack(
              children: <Widget>[
                Column(
                  children: <Widget>[
                    _OpenNotebookTabsStrip(
                      openNotebooks: openTabs,
                      activeNotebookId: _activeNotebookId,
                      editorController: _editorController,
                      noteflowController: widget.controller,
                      onBack: _handleBack,
                      onSelectTab: (String id) => unawaited(_switchToNotebook(id)),
                      onCloseTab: _closeTab,
                      onCloseOtherTabs: _closeOtherTabs,
                      onCloseAllTabs: _closeAllTabs,
                      onSwitchOrOpenNotebook: () =>
                          unawaited(_showSwitchOrOpenNotebookDialog()),
                      onUploadPdfAsNewTab: () => unawaited(_uploadPdfAsNewTab()),
                      onImportBackupAsNewTab: () =>
                          unawaited(_importBackupAsNewTab()),
                      onOpenPageGrid: () =>
                          setState(() => _isPageGridOpen = true),
                      onInsertPdf: _handleInsertPdfPages,
                    ),
                    Expanded(child: dockBody),
                  ],
                ),
                if (_isPageGridOpen)
                  Positioned.fill(
                    child: PageGridOverlay(
                      noteflowController: widget.controller,
                      editorController: _editorController,
                      onClose: () => setState(() => _isPageGridOpen = false),
                      onOpenNotebook: _switchToNotebook,
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildPageSurface(
    BuildContext context,
    NotePage page,
    int pageIndex,
    Size logicalSize,
    AppThemeTokens tokens,
    bool isInfinite,
  ) {
    final paperColor = page.paperColorValue == kThemePaperColorSentinel
        ? tokens.paperSurface
        : Color(page.paperColorValue);
    final templateLineColor = page.templateLineColorValue == null
        ? tokens.templateLineColor
        : Color(page.templateLineColorValue!);
    final smartDark = widget.controller.settings.smartPdfDarkMode;
    final invertPdf = shouldApplySmartPdfDarkMode(
      smartPdfDarkMode: smartDark,
      themeMode: tokens.mode,
    );
    final isDarkPaper = _isDarkPaperForPage(page, tokens, smartDark);

    return Listener(
      key: ValueKey<String>('page-surface-${page.id}'),
      behavior: HitTestBehavior.opaque,
      onPointerDown: (PointerDownEvent e) => _onPagePointerDown(pageIndex, e),
      onPointerMove: _onPointerMove,
      onPointerUp: _onPointerUp,
      onPointerCancel: _onPointerCancel,
      child: SizedBox(
        width: logicalSize.width,
        height: logicalSize.height,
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
                  _editorController.currentPage?.id == page.id &&
                          _editorController.isTransformingSelection &&
                          _editorController.lassoSelection != null
                      ? _editorController.lassoSelection!.strokeIds
                      : const <String>{};
              return Stack(
                children: <Widget>[
                  RepaintBoundary(
                    child: CustomPaint(
                      size: logicalSize,
                      painter: PaperTemplatePainter(
                        template: page.template,
                        paperColor: paperColor,
                        lineColor: templateLineColor,
                        spacing: page.templateSpacing,
                        lineOpacity: page.templateLineOpacity,
                        showMarginLine: !isInfinite && page.showMarginLine,
                      ),
                    ),
                  ),
                  if (page.isPdfPage)
                    RepaintBoundary(
                      child: PdfPageBackdrop(
                        pdfStorage: widget.controller.pdfStorage,
                        pdfDocumentId: page.pdfDocumentId!,
                        pdfPageNumber: page.pdfPageNumber!,
                        size: logicalSize,
                        invertColors: invertPdf,
                        fallbackPaperColor: paperColor,
                      ),
                    ),
                  RepaintBoundary(
                    child: CustomPaint(
                      size: logicalSize,
                      painter: InkCanvasPainter(
                        layers: belowLayers,
                        pictureCache: _pictureCache,
                        isDarkPaper: isDarkPaper,
                        hiddenStrokeIds: hiddenIds,
                      ),
                    ),
                  ),
                  RepaintBoundary(
                    child: CustomPaint(
                      size: logicalSize,
                      painter: ActiveStrokePainter(
                        repaint: _editorController.activeStrokeListenable,
                        paintActiveStroke: (Canvas canvas, Size size) =>
                            _paintActiveStrokeForPage(
                          page,
                          isDarkPaper,
                          canvas,
                          size,
                        ),
                      ),
                    ),
                  ),
                  if (aboveLayers.isNotEmpty)
                    RepaintBoundary(
                      child: CustomPaint(
                        size: logicalSize,
                        painter: InkCanvasPainter(
                          layers: aboveLayers,
                          pictureCache: _pictureCache,
                          isDarkPaper: isDarkPaper,
                          hiddenStrokeIds: hiddenIds,
                        ),
                      ),
                    ),
                  StudyTapesOverlay(
                    tapes: page.tapes,
                    canvasSize: logicalSize,
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildCanvasViewport(
    BuildContext context,
    List<NotePage> pages,
    NotePage currentPage,
    AppThemeTokens tokens,
  ) {
    final isSingleInfinite =
        pages.length == 1 && currentPage.canvasMode == CanvasMode.infiniteCanvas;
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

    _transformationController.lockHorizontalAtOneX = !isSingleInfinite;

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final viewportSize = Size(
          constraints.maxWidth.isFinite ? constraints.maxWidth : 800,
          constraints.maxHeight.isFinite ? constraints.maxHeight : 600,
        );
        _lastViewportSize = viewportSize;

        final modeKey = isSingleInfinite
            ? 'inf:${currentPage.id}'
            : 'fixed:$_activeNotebookId';
        _scheduleViewportTransform(
          viewportSize: viewportSize,
          isSingleInfinite: isSingleInfinite,
          modeKey: modeKey,
        );

        Widget canvasInteractiveChild;
        if (isSingleInfinite) {
          _pageMetrics = <_PageLayoutMetric>[
            _PageLayoutMetric(
              index: 0,
              top: 0,
              height: _infiniteCanvasSize.height,
              stageWidth: _infiniteCanvasSize.width,
              page: currentPage,
            ),
          ];
          _lastTotalStackHeight = _infiniteCanvasSize.height;
          canvasInteractiveChild = Container(
            width: _infiniteCanvasSize.width,
            height: _infiniteCanvasSize.height,
            decoration: BoxDecoration(
              border: Border.all(
                color: tokens.hairlineDivider,
                width: tokens.hairlineWidth,
              ),
            ),
            child: _buildPageSurface(
              context,
              currentPage,
              0,
              _infiniteCanvasSize,
              tokens,
              true,
            ),
          );
        } else {
          final stageWidth = viewportSize.width;
          final metrics = <_PageLayoutMetric>[];
          var cursorY = 0.0;
          for (var i = 0; i < pages.length; i++) {
            final p = pages[i];
            final displaySize = p.displayLogicalSize;
            final aspect = displaySize.height / math.max(1.0, displaySize.width);
            final renderedHeight = stageWidth * aspect;
            metrics.add(
              _PageLayoutMetric(
                index: i,
                top: cursorY,
                height: renderedHeight,
                stageWidth: stageWidth,
                page: p,
              ),
            );
            cursorY += renderedHeight;
            if (i < pages.length - 1) {
              cursorY += _pageGap;
            }
          }
          _pageMetrics = metrics;
          _lastTotalStackHeight =
              cursorY + _pageGap + _footerHeight + _bottomControlsClearance;

          canvasInteractiveChild = SizedBox(
            width: stageWidth,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                for (var i = 0; i < metrics.length; i++) ...<Widget>[
                  SizedBox(
                    width: stageWidth,
                    height: metrics[i].height,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border(
                          bottom: BorderSide(
                            color: tokens.hairlineDivider,
                            width: tokens.hairlineWidth,
                          ),
                        ),
                      ),
                      child: FittedBox(
                        fit: BoxFit.fill,
                        child: RotatedBox(
                          quarterTurns: metrics[i].page.rotationQuarterTurns,
                          child: _buildPageSurface(
                            context,
                            metrics[i].page,
                            i,
                            metrics[i].page.effectiveLogicalSize,
                            tokens,
                            false,
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (i < metrics.length - 1) const SizedBox(height: _pageGap),
                ],
                const SizedBox(height: _pageGap),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: SizedBox(
                    height: _footerHeight,
                    child: Center(
                      child: OutlinedButton.icon(
                        onPressed: _editorController.addPage,
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(180, 44),
                          side: BorderSide(
                            color: tokens.hairlineDivider,
                            width: tokens.hairlineWidth,
                          ),
                          backgroundColor: tokens.cardSurface,
                        ),
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('+ Add Next Page'),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: _bottomControlsClearance),
              ],
            ),
          );
        }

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
                minScale: isSingleInfinite ? 0.4 : 1.0,
                maxScale: 4.0,
                constrained: false,
                boundaryMargin: isSingleInfinite
                    ? const EdgeInsets.all(2000)
                    : EdgeInsets.zero,
                child: child!,
              );
            },
          ),
        );
      },
    );
  }
}

class _OpenNotebookTabsStrip extends StatelessWidget {
  const _OpenNotebookTabsStrip({
    required this.openNotebooks,
    required this.activeNotebookId,
    required this.editorController,
    required this.noteflowController,
    required this.onBack,
    required this.onSelectTab,
    required this.onCloseTab,
    required this.onCloseOtherTabs,
    required this.onCloseAllTabs,
    required this.onSwitchOrOpenNotebook,
    required this.onUploadPdfAsNewTab,
    required this.onImportBackupAsNewTab,
    required this.onOpenPageGrid,
    required this.onInsertPdf,
  });

  final List<Notebook> openNotebooks;
  final String activeNotebookId;
  final EditorController editorController;
  final NoteflowController noteflowController;
  final VoidCallback onBack;
  final ValueChanged<String> onSelectTab;
  final ValueChanged<String> onCloseTab;
  final VoidCallback onCloseOtherTabs;
  final VoidCallback onCloseAllTabs;
  final VoidCallback onSwitchOrOpenNotebook;
  final VoidCallback onUploadPdfAsNewTab;
  final VoidCallback onImportBackupAsNewTab;
  final VoidCallback onOpenPageGrid;
  final VoidCallback onInsertPdf;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return Container(
      height: 46,
      decoration: BoxDecoration(
        color: tokens.sidebarSurface,
        border: Border(
          bottom: BorderSide(
            color: tokens.hairlineDivider,
            width: tokens.hairlineWidth,
          ),
        ),
      ),
      child: Row(
        children: <Widget>[
          Tooltip(
            message: 'Back to Library',
            child: IconButton(
              onPressed: onBack,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              icon: Icon(
                Icons.arrow_back_ios_new,
                size: 18,
                color: tokens.primaryText,
              ),
            ),
          ),
          Container(
            width: tokens.hairlineWidth,
            height: 22,
            color: tokens.hairlineDivider,
          ),
          Expanded(
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 4),
              itemCount: openNotebooks.length,
              separatorBuilder: (_, _) => Center(
                child: Container(
                  width: tokens.hairlineWidth,
                  height: 20,
                  margin: const EdgeInsets.symmetric(horizontal: 4),
                  color: tokens.hairlineDivider,
                ),
              ),
              itemBuilder: (BuildContext context, int index) {
                final nb = openNotebooks[index];
                final isActive = nb.id == activeNotebookId;
                return _NotebookTabChip(
                  notebook: nb,
                  isActive: isActive,
                  hasOtherTabs: openNotebooks.length > 1,
                  onTap: () => onSelectTab(nb.id),
                  onClose: () => onCloseTab(nb.id),
                  onMenuSelected: (String action) {
                    switch (action) {
                      case 'switch_open':
                        onSwitchOrOpenNotebook();
                      case 'upload_pdf':
                        onUploadPdfAsNewTab();
                      case 'import_backup':
                        onImportBackupAsNewTab();
                      case 'close_tab':
                        onCloseTab(nb.id);
                      case 'close_others':
                        onCloseOtherTabs();
                      case 'close_all':
                        onCloseAllTabs();
                    }
                  },
                );
              },
            ),
          ),
          Tooltip(
            message: 'Study Timer',
            child: IconButton(
              onPressed: editorController.toggleStudyTimer,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              style: IconButton.styleFrom(
                backgroundColor: editorController.isStudyTimerOpen
                    ? tokens.accentSoft
                    : null,
              ),
              icon: Icon(
                Icons.timer_outlined,
                size: 19,
                color: editorController.isStudyTimerOpen
                    ? tokens.accent
                    : tokens.secondaryText,
              ),
            ),
          ),
          Tooltip(
            message: 'Page outline',
            child: IconButton(
              onPressed: editorController.toggleOutlineDrawer,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              style: IconButton.styleFrom(
                backgroundColor: editorController.isOutlineDrawerOpen
                    ? tokens.accentSoft
                    : null,
              ),
              icon: Icon(
                Icons.list_alt_outlined,
                size: 19,
                color: editorController.isOutlineDrawerOpen
                    ? tokens.accent
                    : tokens.secondaryText,
              ),
            ),
          ),
          PopupMenuButton<String>(
            tooltip: 'Quick Upload',
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            onSelected: (String value) {
              switch (value) {
                case 'upload_pdf_tab':
                  onUploadPdfAsNewTab();
                case 'insert_pdf_current':
                  onInsertPdf();
                case 'import_noteflow':
                  onImportBackupAsNewTab();
              }
            },
            itemBuilder: (BuildContext context) => const <PopupMenuEntry<String>>[
              PopupMenuItem<String>(
                value: 'upload_pdf_tab',
                child: Text('Upload PDF as New Tab'),
              ),
              PopupMenuItem<String>(
                value: 'insert_pdf_current',
                child: Text('Insert PDF into Current Notebook'),
              ),
              PopupMenuItem<String>(
                value: 'import_noteflow',
                child: Text('Import Notebook (.noteflow.json)'),
              ),
            ],
            child: SizedBox(
              width: 44,
              height: 44,
              child: Icon(
                Icons.upload_file_outlined,
                size: 19,
                color: tokens.secondaryText,
              ),
            ),
          ),
          PopupMenuButton<String>(
            tooltip: 'More options',
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            onSelected: (String value) {
              switch (value) {
                case 'audio':
                  editorController.toggleAudioBar();
                case 'grid':
                  onOpenPageGrid();
                case 'add_page':
                  editorController.addPage();
                case 'insert_pdf':
                  onInsertPdf();
                case 'customize_paper':
                  unawaited(
                    showPaperCustomizerDialog(
                      context,
                      editorController: editorController,
                    ),
                  );
                case 'pencil':
                  unawaited(
                    showApplePencilSettingsDialog(
                      context,
                      noteflowController: noteflowController,
                    ),
                  );
              }
            },
            itemBuilder: (BuildContext context) => const <PopupMenuEntry<String>>[
              PopupMenuItem<String>(
                value: 'audio',
                child: Text('Audio Notes'),
              ),
              PopupMenuItem<String>(
                value: 'grid',
                child: Text('All Pages Grid'),
              ),
              PopupMenuItem<String>(
                value: 'add_page',
                child: Text('Add Next Page'),
              ),
              PopupMenuItem<String>(
                value: 'insert_pdf',
                child: Text('Insert PDF Pages'),
              ),
              PopupMenuItem<String>(
                value: 'customize_paper',
                child: Text('Paper & Template'),
              ),
              PopupMenuItem<String>(
                value: 'pencil',
                child: Text('Apple Pencil Settings'),
              ),
            ],
            child: SizedBox(
              width: 44,
              height: 44,
              child: Icon(
                Icons.more_horiz,
                size: 20,
                color: tokens.secondaryText,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _NotebookTabChip extends StatelessWidget {
  const _NotebookTabChip({
    required this.notebook,
    required this.isActive,
    required this.hasOtherTabs,
    required this.onTap,
    required this.onClose,
    required this.onMenuSelected,
  });

  final Notebook notebook;
  final bool isActive;
  final bool hasOtherTabs;
  final VoidCallback onTap;
  final VoidCallback onClose;
  final ValueChanged<String> onMenuSelected;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    if (isActive) {
      return Material(
        color: tokens.cardSurface,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 210, minHeight: 34),
          padding: const EdgeInsets.symmetric(horizontal: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: tokens.accent,
              width: 1.5,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Tooltip(
                message: 'Close tab',
                child: InkWell(
                  onTap: onClose,
                  borderRadius: BorderRadius.circular(12),
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(
                      Icons.close,
                      size: 14,
                      color: tokens.secondaryText,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 2),
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: Color(notebook.coverColorValue),
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  notebook.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: tokens.primaryText,
                        fontWeight: FontWeight.w600,
                      ),
                ),
              ),
              PopupMenuButton<String>(
                tooltip: 'Tab options',
                padding: EdgeInsets.zero,
                onSelected: onMenuSelected,
                itemBuilder: (BuildContext context) => <PopupMenuEntry<String>>[
                  const PopupMenuItem<String>(
                    value: 'switch_open',
                    child: Text('Switch / Open Notebook...'),
                  ),
                  const PopupMenuItem<String>(
                    value: 'upload_pdf',
                    child: Text('Upload PDF as New Tab'),
                  ),
                  const PopupMenuItem<String>(
                    value: 'import_backup',
                    child: Text('Import Notebook (.noteflow.json)'),
                  ),
                  const PopupMenuDivider(),
                  const PopupMenuItem<String>(
                    value: 'close_tab',
                    child: Text('Close Tab'),
                  ),
                  PopupMenuItem<String>(
                    value: 'close_others',
                    enabled: hasOtherTabs,
                    child: const Text('Close Other Tabs'),
                  ),
                  const PopupMenuItem<String>(
                    value: 'close_all',
                    child: Text('Close All Tabs'),
                  ),
                ],
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Icon(
                    Icons.keyboard_arrow_down,
                    size: 16,
                    color: tokens.secondaryText,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 160, minHeight: 34),
          padding: const EdgeInsets.only(left: 10, right: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: Color(notebook.coverColorValue),
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  notebook.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: tokens.secondaryText,
                        fontWeight: FontWeight.w500,
                      ),
                ),
              ),
              const SizedBox(width: 2),
              Tooltip(
                message: 'Close tab',
                child: InkWell(
                  onTap: onClose,
                  borderRadius: BorderRadius.circular(12),
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(
                      Icons.close,
                      size: 14,
                      color: tokens.mutedText,
                    ),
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

class _LassoActionPillOverlay extends StatelessWidget {
  const _LassoActionPillOverlay({
    required this.stageSize,
    required this.transformationController,
    required this.editorController,
    required this.noteflowController,
    required this.pageMetrics,
  });

  final Size stageSize;
  final TransformationController transformationController;
  final EditorController editorController;
  final NoteflowController noteflowController;
  final List<_PageLayoutMetric> pageMetrics;

  static Rect _mapLogicalRectToStack(
    Rect logicalRect,
    _PageLayoutMetric metric,
  ) {
    final page = metric.page;
    final logicalSize = page.effectiveLogicalSize;
    final displaySize = page.displayLogicalSize;
    final scaleX = metric.stageWidth / math.max(1.0, displaySize.width);
    final scaleY = metric.height / math.max(1.0, displaySize.height);

    Offset rotatePoint(Offset p) {
      switch (page.rotationQuarterTurns) {
        case 1:
          return Offset(logicalSize.height - p.dy, p.dx);
        case 2:
          return Offset(logicalSize.width - p.dx, logicalSize.height - p.dy);
        case 3:
          return Offset(p.dy, logicalSize.width - p.dx);
        default:
          return p;
      }
    }

    final corners = <Offset>[
      rotatePoint(logicalRect.topLeft),
      rotatePoint(logicalRect.topRight),
      rotatePoint(logicalRect.bottomRight),
      rotatePoint(logicalRect.bottomLeft),
    ];
    var minX = double.infinity;
    var minY = double.infinity;
    var maxX = -double.infinity;
    var maxY = -double.infinity;
    for (final c in corners) {
      final sx = c.dx * scaleX;
      final sy = metric.top + c.dy * scaleY;
      if (sx < minX) minX = sx;
      if (sy < minY) minY = sy;
      if (sx > maxX) maxX = sx;
      if (sy > maxY) maxY = sy;
    }
    return Rect.fromLTRB(minX, minY, maxX, maxY);
  }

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
        final rawBounds = editorController.lassoPreviewToBounds ??
            sel.bounds.shift(editorController.lassoPreviewDelta);
        _PageLayoutMetric? metric;
        for (final m in pageMetrics) {
          if (m.page.id == page.id) {
            metric = m;
            break;
          }
        }
        final activeBounds = (metric != null &&
                page.canvasMode != CanvasMode.infiniteCanvas)
            ? _mapLogicalRectToStack(rawBounds, metric)
            : rawBounds;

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
