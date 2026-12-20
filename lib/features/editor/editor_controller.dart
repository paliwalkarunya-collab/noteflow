import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../models/models.dart';
import '../../state/noteflow_controller.dart';
import 'canvas_commands.dart';
import 'ink/brush_engine.dart';
import 'ink/eraser_engine.dart';
import 'ink/lasso_engine.dart';
import 'ink/shape_recognizer.dart';

enum EraserMode { stroke, precision }

enum _LassoDragKind { none, drawingLoop, movingSelection, resizingSelection }

class EditorController extends ChangeNotifier {
  EditorController({
    required NoteflowController noteflowController,
    required this.notebookId,
    Uuid? uuid,
    this.holdToShapeDelay = const Duration(milliseconds: 450),
  })  : _noteflowController = noteflowController,
        _uuid = uuid ?? const Uuid(),
        _activeColorValue = noteflowController
                .settings.customPaletteColors.isNotEmpty
            ? noteflowController.settings.customPaletteColors.first
            : AppSettings.defaultPaletteColors.first {
    _normalizeActiveLayer();
  }

  static const double holdToShapeMoveRadius = 6.0;

  final NoteflowController _noteflowController;
  final String notebookId;
  final Uuid _uuid;
  final Duration holdToShapeDelay;

  final Map<String, EditorCommandHistory> _pageHistories =
      <String, EditorCommandHistory>{};
  final Set<String> _erasedStrokeIdsInDrag = <String>{};

  final ValueNotifier<int> _activeStrokeRevision = ValueNotifier<int>(0);
  final ValueNotifier<double> zoomScaleNotifier = ValueNotifier<double>(1.0);
  final List<StrokePoint> _activePoints = <StrokePoint>[];
  final List<Offset> _activeLassoLoop = <Offset>[];

  int _currentPageIndex = 0;
  String? _activeLayerId;
  StrokeToolType _activeTool = StrokeToolType.pen;
  bool _isLassoMode = false;
  int _activeColorValue;
  double _penWidth = 3.0;
  double _highlighterWidth = 14.0;
  double _highlighterOpacity = 0.35;
  bool _highlighterAutoStraighten = false;
  bool _holdToShapeEnabled = true;

  // Pen brush profile + custom brush parameters.
  BrushProfile _activePenProfile = BrushProfile.ballpoint;
  double _customSmoothing = BrushPresetDefaults.custom.smoothing;
  double _customPressureCurve = BrushPresetDefaults.custom.pressureCurve;
  double _customVelocityTaper = BrushPresetDefaults.custom.velocityTaper;
  double _customTiltShading = BrushPresetDefaults.custom.tiltShading;
  StrokePattern _customStrokePattern = BrushPresetDefaults.custom.strokePattern;

  // Eraser settings & drag batch state.
  EraserMode _eraserMode = EraserMode.stroke;
  double _eraserRadius = 8.0;
  bool _eraserHighlighterOnly = false;
  bool _isEraserDragging = false;
  bool _eraseDragChanged = false;
  String? _eraseDragPageId;
  List<NoteLayer>? _eraseDragInitialLayers;
  Offset? _activeEraserCursor;

  // Lasso state & live drag preview.
  bool _lassoAllLayers = false;
  LassoSelection? _lassoSelection;
  _LassoDragKind _lassoDragKind = _LassoDragKind.none;
  Offset? _lassoDragStart;
  LassoHandle? _lassoResizeHandle;
  Offset _lassoPreviewDelta = Offset.zero;
  Rect? _lassoPreviewToBounds;

  // Hold-to-shape state.
  Timer? _holdTimer;
  Offset? _holdAnchor;
  SnappedShapeResult? _snappedShapeInitial;
  SnappedShapeResult? _snappedShapeCurrent;

  bool _isPanMode = false;
  bool _isLayersDrawerOpen = false;
  String? _activeStrokeId;
  StrokeToolType? _activeStrokeToolType;
  BrushProfile? _activeStrokeBrushProfile;
  int? _activeStrokeColorValue;
  double? _activeStrokeBaseWidth;
  double? _activeStrokeOpacity;
  double _activeStrokeSmoothing = 0.0;
  double _activeStrokePressureCurve = 1.0;
  double _activeStrokeVelocityTaper = 0.0;
  double _activeStrokeTiltShading = 0.0;
  StrokePattern _activeStrokePattern = StrokePattern.solid;
  String? _activeStrokePageId;
  String? _activeStrokeLayerId;

  Listenable get activeStrokeListenable => _activeStrokeRevision;
  List<StrokePoint> get activeStrokePoints =>
      _snappedShapeCurrent?.points ?? _activePoints;
  StrokeToolType? get activeStrokeToolType => _activeStrokeToolType;
  BrushProfile? get activeStrokeBrushProfile => _activeStrokeBrushProfile;
  int? get activeStrokeColorValue => _activeStrokeColorValue;
  double? get activeStrokeBaseWidth => _activeStrokeBaseWidth;
  double? get activeStrokeOpacity => _activeStrokeOpacity;
  double get activeStrokeSmoothing => _activeStrokeSmoothing;
  double get activeStrokePressureCurve => _activeStrokePressureCurve;
  double get activeStrokeVelocityTaper => _activeStrokeVelocityTaper;
  double get activeStrokeTiltShading => _activeStrokeTiltShading;
  StrokePattern get activeStrokePattern => _activeStrokePattern;
  SnappedShapeKind? get activeStrokeShapeKind => _snappedShapeCurrent?.kind;
  String? get activeStrokePageId => _activeStrokePageId;
  String? get activeStrokeLayerId => _activeStrokeLayerId;
  bool get hasActiveStroke =>
      _activeStrokeId != null && activeStrokePoints.isNotEmpty;

  // Eraser live getters.
  EraserMode get eraserMode => _eraserMode;
  double get eraserRadius => _eraserRadius;
  bool get eraserHighlighterOnly => _eraserHighlighterOnly;
  Offset? get activeEraserCursor => _activeEraserCursor;

  // Brush getters.
  BrushProfile get activePenProfile => _activePenProfile;
  double get customSmoothing => _customSmoothing;
  double get customPressureCurve => _customPressureCurve;
  double get customVelocityTaper => _customVelocityTaper;
  double get customTiltShading => _customTiltShading;
  StrokePattern get customStrokePattern => _customStrokePattern;
  double get highlighterOpacity => _highlighterOpacity;
  bool get highlighterAutoStraighten => _highlighterAutoStraighten;
  bool get holdToShapeEnabled => _holdToShapeEnabled;

  // Lasso getters.
  bool get isLassoMode => _isLassoMode;
  bool get lassoAllLayers => _lassoAllLayers;
  LassoSelection? get lassoSelection => _lassoSelection;
  List<Offset> get activeLassoLoop => _activeLassoLoop;
  bool get isDrawingLassoLoop => _lassoDragKind == _LassoDragKind.drawingLoop;
  bool get isTransformingSelection =>
      _lassoDragKind == _LassoDragKind.movingSelection ||
      _lassoDragKind == _LassoDragKind.resizingSelection;
  Offset get lassoPreviewDelta => _lassoPreviewDelta;
  Rect? get lassoPreviewToBounds => _lassoPreviewToBounds;

  // Palm rejection setting forwarded to persisted AppSettings.
  bool get applePencilOnly => _noteflowController.settings.applePencilOnly;

  Notebook? get notebook => _noteflowController.findNotebook(notebookId);

  List<NotePage> get pages => notebook?.pages ?? const <NotePage>[];

  int get currentPageIndex {
    final total = pages.length;
    if (total == 0) {
      return 0;
    }
    return _currentPageIndex.clamp(0, total - 1);
  }

  NotePage? get currentPage {
    final pageList = pages;
    if (pageList.isEmpty) {
      return null;
    }
    return pageList[currentPageIndex];
  }

  String? get activeLayerId => _activeLayerId;

  NoteLayer? get activeLayer {
    final page = currentPage;
    if (page == null || page.layers.isEmpty) {
      return null;
    }
    for (final layer in page.layers) {
      if (layer.id == _activeLayerId) {
        return layer;
      }
    }
    return null;
  }

  StrokeToolType get activeTool => _activeTool;
  int get activeColorValue => _activeColorValue;
  double get strokeWidth => _activeTool == StrokeToolType.highlighter
      ? _highlighterWidth
      : _penWidth;
  bool get isPanMode => _isPanMode;
  double get zoomScale => zoomScaleNotifier.value;
  bool get isLayersDrawerOpen => _isLayersDrawerOpen;

  Stroke? get activeInProgressStroke {
    final id = _activeStrokeId;
    final toolType = _activeStrokeToolType;
    final colorValue = _activeStrokeColorValue;
    final baseWidth = _activeStrokeBaseWidth;
    final opacity = _activeStrokeOpacity;
    if (id == null ||
        toolType == null ||
        colorValue == null ||
        baseWidth == null ||
        opacity == null) {
      return null;
    }
    return Stroke(
      id: id,
      toolType: toolType,
      colorValue: colorValue,
      baseWidth: baseWidth,
      opacity: opacity,
      points: activeStrokePoints,
      brushProfile: _activeStrokeBrushProfile,
      smoothing: _activeStrokeSmoothing,
      pressureCurve: _activeStrokePressureCurve,
      velocityTaper: _activeStrokeVelocityTaper,
      tiltShading: _activeStrokeTiltShading,
      strokePattern: _activeStrokePattern,
      shapeKind: _snappedShapeCurrent?.kind,
    );
  }

  NoteLayer? findLayerOnCurrentPage(String layerId) {
    final page = currentPage;
    if (page == null) {
      return null;
    }
    for (final layer in page.layers) {
      if (layer.id == layerId) {
        return layer;
      }
    }
    return null;
  }

  List<Stroke> getSelectedStrokes() {
    final sel = _lassoSelection;
    final page = currentPage;
    if (sel == null || sel.isEmpty || page == null) {
      return const <Stroke>[];
    }
    final result = <Stroke>[];
    for (final layer in page.layers) {
      if (!layer.visible || layer.locked) {
        continue;
      }
      for (final stroke in layer.strokes) {
        if (sel.strokeIds.contains(stroke.id)) {
          result.add(stroke);
        }
      }
    }
    return result;
  }

  void _cancelHoldTimer() {
    _holdTimer?.cancel();
    _holdTimer = null;
    _holdAnchor = null;
  }

  void _clearActiveStrokeState() {
    _cancelHoldTimer();
    _snappedShapeInitial = null;
    _snappedShapeCurrent = null;
    _activeStrokeId = null;
    _activeStrokeToolType = null;
    _activeStrokeBrushProfile = null;
    _activeStrokeColorValue = null;
    _activeStrokeBaseWidth = null;
    _activeStrokeOpacity = null;
    _activeStrokeSmoothing = 0.0;
    _activeStrokePressureCurve = 1.0;
    _activeStrokeVelocityTaper = 0.0;
    _activeStrokeTiltShading = 0.0;
    _activeStrokePattern = StrokePattern.solid;
    _activeStrokePageId = null;
    _activeStrokeLayerId = null;
    _activePoints.clear();
  }

  void _clearEraseDragState({bool rollback = false}) {
    if (rollback && _eraseDragChanged && _eraseDragInitialLayers != null) {
      final page = currentPage;
      if (page != null && page.id == _eraseDragPageId) {
        _persistPageUpdate(page.copyWith(layers: _eraseDragInitialLayers));
        notifyListeners();
      }
    }
    _isEraserDragging = false;
    _eraseDragChanged = false;
    _eraseDragPageId = null;
    _eraseDragInitialLayers = null;
    _erasedStrokeIdsInDrag.clear();
    _activeEraserCursor = null;
  }

  void _clearLassoDragState() {
    _activeLassoLoop.clear();
    _lassoDragKind = _LassoDragKind.none;
    _lassoDragStart = null;
    _lassoResizeHandle = null;
    _lassoPreviewDelta = Offset.zero;
    _lassoPreviewToBounds = null;
  }

  void _bumpActiveStroke() {
    _activeStrokeRevision.value++;
  }

  bool get canDrawOnActiveLayer {
    final layer = activeLayer;
    if (layer == null) {
      return false;
    }
    return !layer.locked && layer.visible;
  }

  bool get canUndo {
    final page = currentPage;
    if (page == null) {
      return false;
    }
    return _historyForPage(page).canUndo;
  }

  bool get canRedo {
    final page = currentPage;
    if (page == null) {
      return false;
    }
    return _historyForPage(page).canRedo;
  }

  EditorCommandHistory _historyForPage(NotePage page) {
    return _pageHistories.putIfAbsent(page.id, EditorCommandHistory.new);
  }

  void _normalizeActiveLayer() {
    final page = currentPage;
    if (page == null || page.layers.isEmpty) {
      _activeLayerId = null;
      return;
    }
    final existing = page.layers.any((NoteLayer l) => l.id == _activeLayerId);
    if (existing) {
      return;
    }
    for (final layer in page.layers) {
      if (!layer.locked && layer.visible) {
        _activeLayerId = layer.id;
        return;
      }
    }
    _activeLayerId = page.layers.first.id;
  }

  void _reconcileSelection() {
    final sel = _lassoSelection;
    final page = currentPage;
    if (sel == null || page == null) {
      _lassoSelection = null;
      return;
    }
    final validIds = <String>{};
    final validMap = <String, String>{};
    final validStrokes = <Stroke>[];
    for (final layer in page.layers) {
      if (!layer.visible || layer.locked) {
        continue;
      }
      for (final stroke in layer.strokes) {
        if (sel.strokeIds.contains(stroke.id)) {
          validIds.add(stroke.id);
          validMap[stroke.id] = layer.id;
          validStrokes.add(stroke);
        }
      }
    }
    if (validIds.isEmpty) {
      _lassoSelection = null;
      return;
    }
    final bounds = computeStrokesBounds(validStrokes);
    if (bounds == null) {
      _lassoSelection = null;
      return;
    }
    final nextLoop = bounds == sel.bounds
        ? sel.loopPoints
        : <Offset>[
            for (final pt in sel.loopPoints)
              transformOffset(
                pt,
                fromBounds: sel.bounds,
                toBounds: bounds,
              ),
          ];
    _lassoSelection = sel.copyWith(
      strokeIds: validIds,
      strokeLayerIds: validMap,
      bounds: bounds,
      loopPoints: nextLoop,
    );
  }

  void setApplePencilOnly(bool enabled) {
    _noteflowController.setApplePencilOnly(enabled);
  }

  void setActiveTool(StrokeToolType tool) {
    if (_activeTool == tool && !_isLassoMode && !_isPanMode) {
      return;
    }
    final hadActive =
        _activeStrokeId != null || _activeLassoLoop.isNotEmpty || _activeEraserCursor != null;
    _clearActiveStrokeState();
    _clearEraseDragState(rollback: true);
    _clearLassoDragState();
    final hadSelection = _lassoSelection != null;
    _lassoSelection = null;
    _isLassoMode = false;
    _activeTool = tool;
    if (_isPanMode) {
      _isPanMode = false;
    }
    if (hadActive || hadSelection) {
      _bumpActiveStroke();
    }
    notifyListeners();
  }

  void selectLassoTool() {
    if (_isLassoMode && !_isPanMode) {
      return;
    }
    final hadActive = _activeStrokeId != null || _activeEraserCursor != null;
    _clearActiveStrokeState();
    _clearEraseDragState(rollback: true);
    _clearLassoDragState();
    _isLassoMode = true;
    if (_isPanMode) {
      _isPanMode = false;
    }
    if (hadActive) {
      _bumpActiveStroke();
    }
    notifyListeners();
  }

  void setActiveColorValue(int colorValue) {
    if (_activeColorValue == colorValue) {
      return;
    }
    _activeColorValue = colorValue;
    notifyListeners();
  }

  void setStrokeWidth(double width) {
    final clamped = width.clamp(1.0, 40.0);
    if (_activeTool == StrokeToolType.highlighter) {
      if (_highlighterWidth == clamped) {
        return;
      }
      _highlighterWidth = clamped;
    } else {
      if (_penWidth == clamped) {
        return;
      }
      _penWidth = clamped;
    }
    notifyListeners();
  }

  void setActivePenProfile(BrushProfile profile) {
    final normalized = profile == BrushProfile.highlighter
        ? BrushProfile.ballpoint
        : profile;
    if (_activePenProfile == normalized) {
      return;
    }
    _activePenProfile = normalized;
    notifyListeners();
  }

  void setCustomSmoothing(double value) {
    final clamped = value.clamp(0.0, 1.0);
    if (_customSmoothing == clamped) {
      return;
    }
    _customSmoothing = clamped;
    notifyListeners();
  }

  void setCustomPressureCurve(double value) {
    final clamped = value.clamp(0.3, 2.5);
    if (_customPressureCurve == clamped) {
      return;
    }
    _customPressureCurve = clamped;
    notifyListeners();
  }

  void setCustomVelocityTaper(double value) {
    final clamped = value.clamp(0.0, 1.0);
    if (_customVelocityTaper == clamped) {
      return;
    }
    _customVelocityTaper = clamped;
    notifyListeners();
  }

  void setCustomTiltShading(double value) {
    final clamped = value.clamp(0.0, 1.0);
    if (_customTiltShading == clamped) {
      return;
    }
    _customTiltShading = clamped;
    notifyListeners();
  }

  void setCustomStrokePattern(StrokePattern pattern) {
    if (_customStrokePattern == pattern) {
      return;
    }
    _customStrokePattern = pattern;
    notifyListeners();
  }

  void setHighlighterOpacity(double value) {
    final clamped = value.clamp(0.15, 0.65);
    if (_highlighterOpacity == clamped) {
      return;
    }
    _highlighterOpacity = clamped;
    notifyListeners();
  }

  void setHighlighterAutoStraighten(bool enabled) {
    if (_highlighterAutoStraighten == enabled) {
      return;
    }
    _highlighterAutoStraighten = enabled;
    notifyListeners();
  }

  void setHoldToShapeEnabled(bool enabled) {
    if (_holdToShapeEnabled == enabled) {
      return;
    }
    _holdToShapeEnabled = enabled;
    if (!enabled) {
      _cancelHoldTimer();
    }
    notifyListeners();
  }

  void setEraserMode(EraserMode mode) {
    if (_eraserMode == mode) {
      return;
    }
    _eraserMode = mode;
    notifyListeners();
  }

  void setEraserRadius(double radius) {
    final clamped = radius.clamp(4.0, 40.0);
    if (_eraserRadius == clamped) {
      return;
    }
    _eraserRadius = clamped;
    notifyListeners();
  }

  void setEraserHighlighterOnly(bool enabled) {
    if (_eraserHighlighterOnly == enabled) {
      return;
    }
    _eraserHighlighterOnly = enabled;
    notifyListeners();
  }

  void setLassoAllLayers(bool enabled) {
    if (_lassoAllLayers == enabled) {
      return;
    }
    _lassoAllLayers = enabled;
    notifyListeners();
  }

  void clearLassoSelection() {
    if (_lassoSelection == null && _activeLassoLoop.isEmpty) {
      return;
    }
    _clearLassoDragState();
    _lassoSelection = null;
    _bumpActiveStroke();
    notifyListeners();
  }

  void setPanMode(bool enabled) {
    if (_isPanMode == enabled) {
      return;
    }
    var hadActive = false;
    if (enabled) {
      hadActive = _activeStrokeId != null ||
          _activeLassoLoop.isNotEmpty ||
          _activeEraserCursor != null;
      _clearActiveStrokeState();
      _clearEraseDragState(rollback: true);
      _clearLassoDragState();
    }
    _isPanMode = enabled;
    if (hadActive) {
      _bumpActiveStroke();
    }
    notifyListeners();
  }

  void togglePanMode() {
    setPanMode(!_isPanMode);
  }

  void setZoomScale(double scale) {
    final clamped = scale.clamp(0.4, 4.0);
    if ((clamped - zoomScaleNotifier.value).abs() <= 0.005) {
      return;
    }
    zoomScaleNotifier.value = clamped;
  }

  void setLayersDrawerOpen(bool open) {
    if (_isLayersDrawerOpen == open) {
      return;
    }
    _isLayersDrawerOpen = open;
    notifyListeners();
  }

  void toggleLayersDrawer() {
    setLayersDrawerOpen(!_isLayersDrawerOpen);
  }

  ({
    BrushProfile profile,
    double smoothing,
    double pressureCurve,
    double velocityTaper,
    double tiltShading,
    StrokePattern pattern,
    double opacity,
  }) _activeBrushConfig() {
    if (_activeTool == StrokeToolType.highlighter) {
      const defaults = BrushPresetDefaults.highlighter;
      return (
        profile: BrushProfile.highlighter,
        smoothing: defaults.smoothing,
        pressureCurve: defaults.pressureCurve,
        velocityTaper: defaults.velocityTaper,
        tiltShading: defaults.tiltShading,
        pattern: defaults.strokePattern,
        opacity: _highlighterOpacity,
      );
    }

    switch (_activePenProfile) {
      case BrushProfile.ballpoint:
        const defaults = BrushPresetDefaults.ballpoint;
        return (
          profile: BrushProfile.ballpoint,
          smoothing: defaults.smoothing,
          pressureCurve: defaults.pressureCurve,
          velocityTaper: defaults.velocityTaper,
          tiltShading: defaults.tiltShading,
          pattern: defaults.strokePattern,
          opacity: defaults.opacity,
        );
      case BrushProfile.fountain:
        const defaults = BrushPresetDefaults.fountain;
        return (
          profile: BrushProfile.fountain,
          smoothing: defaults.smoothing,
          pressureCurve: defaults.pressureCurve,
          velocityTaper: defaults.velocityTaper,
          tiltShading: defaults.tiltShading,
          pattern: defaults.strokePattern,
          opacity: defaults.opacity,
        );
      case BrushProfile.custom:
        return (
          profile: BrushProfile.custom,
          smoothing: _customSmoothing,
          pressureCurve: _customPressureCurve,
          velocityTaper: _customVelocityTaper,
          tiltShading: _customTiltShading,
          pattern: _customStrokePattern,
          opacity: 1.0,
        );
      case BrushProfile.highlighter:
        const defaults = BrushPresetDefaults.ballpoint;
        return (
          profile: BrushProfile.ballpoint,
          smoothing: defaults.smoothing,
          pressureCurve: defaults.pressureCurve,
          velocityTaper: defaults.velocityTaper,
          tiltShading: defaults.tiltShading,
          pattern: defaults.strokePattern,
          opacity: defaults.opacity,
        );
    }
  }

  LassoHandle? hitTestSelectionHandle(Offset localPosition) {
    final sel = _lassoSelection;
    if (sel == null) {
      return null;
    }
    final hitRadius = math.max(18.0 / zoomScale, 12.0);
    for (final handle in LassoHandle.values) {
      final pos = handlePosition(sel.bounds, handle);
      if ((localPosition - pos).distance <= hitRadius) {
        return handle;
      }
    }
    return null;
  }

  bool hitTestSelectionBody(Offset localPosition) {
    final sel = _lassoSelection;
    if (sel == null) {
      return false;
    }
    return sel.bounds.inflate(8.0 / zoomScale).contains(localPosition);
  }

  void _scheduleHoldTimer(Offset anchor) {
    _cancelHoldTimer();
    if (!_holdToShapeEnabled) {
      return;
    }
    _holdAnchor = anchor;
    _holdTimer = Timer(holdToShapeDelay, _onHoldTimerFired);
  }

  void _onHoldTimerFired() {
    _holdTimer = null;
    if (_activeStrokeId == null ||
        _snappedShapeCurrent != null ||
        _activePoints.length < 2) {
      return;
    }
    final forceLine = _activeStrokeToolType == StrokeToolType.highlighter &&
        _highlighterAutoStraighten;
    final snapped = classifyAndSnapShape(_activePoints, forceLine: forceLine);
    if (snapped == null) {
      return;
    }
    _snappedShapeInitial = snapped;
    _snappedShapeCurrent = snapped;
    _bumpActiveStroke();
  }

  void startStroke(
    Offset localPosition,
    PointerEvent event, {
    bool bypassPanMode = false,
  }) {
    final page = currentPage;
    if (page == null || (_isPanMode && !bypassPanMode)) {
      return;
    }

    if (_isLassoMode) {
      _startLassoPointer(localPosition);
      return;
    }

    if (_activeTool == StrokeToolType.eraser) {
      _isEraserDragging = true;
      _eraseDragChanged = false;
      _eraseDragPageId = page.id;
      _eraseDragInitialLayers = List<NoteLayer>.from(page.layers);
      _erasedStrokeIdsInDrag.clear();
      _activeEraserCursor = localPosition;
      eraseAt(localPosition);
      _bumpActiveStroke();
      return;
    }

    final layer = activeLayer;
    if (layer == null || layer.locked || !layer.visible) {
      return;
    }

    final cfg = _activeBrushConfig();
    final point = StrokePoint(
      x: localPosition.dx,
      y: localPosition.dy,
      pressure: event.pressure > 0 ? event.pressure : 0.5,
      tilt: event.tilt,
      timestampMs: event.timeStamp.inMilliseconds,
    );

    _snappedShapeInitial = null;
    _snappedShapeCurrent = null;
    _activePoints
      ..clear()
      ..add(point);
    _activeStrokeId = _uuid.v4();
    _activeStrokeToolType = _activeTool;
    _activeStrokeBrushProfile = cfg.profile;
    _activeStrokeColorValue = _activeColorValue;
    _activeStrokeBaseWidth = strokeWidth;
    _activeStrokeOpacity = cfg.opacity;
    _activeStrokeSmoothing = cfg.smoothing;
    _activeStrokePressureCurve = cfg.pressureCurve;
    _activeStrokeVelocityTaper = cfg.velocityTaper;
    _activeStrokeTiltShading = cfg.tiltShading;
    _activeStrokePattern = cfg.pattern;
    _activeStrokePageId = page.id;
    _activeStrokeLayerId = layer.id;
    _scheduleHoldTimer(localPosition);
    _bumpActiveStroke();
  }

  void updateStroke(
    Offset localPosition,
    PointerEvent event, {
    bool bypassPanMode = false,
  }) {
    if (_isPanMode && !bypassPanMode) {
      return;
    }

    if (_isLassoMode) {
      _updateLassoPointer(localPosition);
      return;
    }

    if (_activeTool == StrokeToolType.eraser) {
      _activeEraserCursor = localPosition;
      eraseAt(localPosition);
      _bumpActiveStroke();
      return;
    }

    final targetPageId = _activeStrokePageId;
    final targetLayerId = _activeStrokeLayerId;
    final page = currentPage;
    if (_activeStrokeId == null ||
        targetPageId == null ||
        targetLayerId == null ||
        page == null ||
        page.id != targetPageId) {
      return;
    }

    final targetLayer = findLayerOnCurrentPage(targetLayerId);
    if (targetLayer == null || targetLayer.locked || !targetLayer.visible) {
      cancelStroke();
      return;
    }

    final point = StrokePoint(
      x: localPosition.dx,
      y: localPosition.dy,
      pressure: event.pressure > 0 ? event.pressure : 0.5,
      tilt: event.tilt,
      timestampMs: event.timeStamp.inMilliseconds,
    );

    if (_snappedShapeInitial != null) {
      _snappedShapeCurrent = updateSnappedShapeForDrag(
        _snappedShapeInitial!,
        localPosition,
      );
      _bumpActiveStroke();
      return;
    }

    _activePoints.add(point);
    final anchor = _holdAnchor;
    if (_holdToShapeEnabled &&
        (anchor == null ||
            (localPosition - anchor).distance * zoomScale >
                holdToShapeMoveRadius)) {
      _scheduleHoldTimer(localPosition);
    }
    _bumpActiveStroke();
  }

  void endStroke() {
    if (_isLassoMode) {
      _endLassoPointer();
      return;
    }

    if (_activeTool == StrokeToolType.eraser) {
      final page = currentPage;
      final initialLayers = _eraseDragInitialLayers;
      final didChange = _eraseDragChanged;
      final dragPageId = _eraseDragPageId;
      _clearEraseDragState();
      _bumpActiveStroke();

      if (didChange &&
          initialLayers != null &&
          page != null &&
          page.id == dragPageId) {
        final history = _historyForPage(page);
        final baselinePage = page.copyWith(layers: initialLayers);
        final cmd = LayerChangeCommand(
          previousLayers: initialLayers,
          nextLayers: page.layers,
          label: 'Erase',
        );
        history.apply(baselinePage, cmd);
        notifyListeners();
      }
      return;
    }

    final id = _activeStrokeId;
    final toolType = _activeStrokeToolType;
    final brushProfile = _activeStrokeBrushProfile;
    final colorValue = _activeStrokeColorValue;
    final baseWidth = _activeStrokeBaseWidth;
    final opacity = _activeStrokeOpacity;
    final smoothing = _activeStrokeSmoothing;
    final pressureCurve = _activeStrokePressureCurve;
    final velocityTaper = _activeStrokeVelocityTaper;
    final tiltShading = _activeStrokeTiltShading;
    final strokePattern = _activeStrokePattern;
    final targetPageId = _activeStrokePageId;
    final targetLayerId = _activeStrokeLayerId;
    final snapped = _snappedShapeCurrent;
    final rawCopy = _activePoints.isEmpty
        ? const <StrokePoint>[]
        : List<StrokePoint>.unmodifiable(_activePoints);

    _clearActiveStrokeState();
    _bumpActiveStroke();

    if (id == null ||
        toolType == null ||
        colorValue == null ||
        baseWidth == null ||
        opacity == null ||
        targetPageId == null ||
        targetLayerId == null ||
        rawCopy.isEmpty) {
      return;
    }

    final page = currentPage;
    if (page == null || page.id != targetPageId) {
      return;
    }
    final layer = findLayerOnCurrentPage(targetLayerId);
    if (layer == null || layer.locked || !layer.visible) {
      return;
    }

    List<StrokePoint> finalPoints = rawCopy;
    SnappedShapeKind? finalShapeKind;
    if (snapped != null) {
      finalPoints = List<StrokePoint>.unmodifiable(snapped.points);
      finalShapeKind = snapped.kind;
    } else if (toolType == StrokeToolType.highlighter &&
        _highlighterAutoStraighten &&
        rawCopy.length >= 2) {
      final straightened = classifyAndSnapShape(rawCopy, forceLine: true);
      if (straightened != null) {
        finalPoints = List<StrokePoint>.unmodifiable(straightened.points);
        finalShapeKind = straightened.kind;
      }
    }

    final stroke = Stroke(
      id: id,
      toolType: toolType,
      colorValue: colorValue,
      baseWidth: baseWidth,
      opacity: opacity,
      points: finalPoints,
      brushProfile: brushProfile,
      smoothing: smoothing,
      pressureCurve: pressureCurve,
      velocityTaper: velocityTaper,
      tiltShading: tiltShading,
      strokePattern: strokePattern,
      shapeKind: finalShapeKind,
    );

    final command = AddStrokeCommand(layerId: layer.id, stroke: stroke);
    final nextPage = _historyForPage(page).apply(page, command);
    if (!identical(nextPage, page)) {
      _persistPageUpdate(nextPage);
    }
    notifyListeners();
  }

  void cancelStroke() {
    final hadInProgress = _activeStrokeId != null ||
        _isEraserDragging ||
        _activeLassoLoop.isNotEmpty ||
        _activeEraserCursor != null ||
        isTransformingSelection;
    _clearActiveStrokeState();
    _clearEraseDragState(rollback: true);
    _clearLassoDragState();
    if (hadInProgress) {
      _bumpActiveStroke();
    }
  }

  List<NoteLayer> _erasableLayers(NotePage page) {
    final currentActive = activeLayer;
    if (currentActive != null &&
        currentActive.visible &&
        !currentActive.locked) {
      return <NoteLayer>[currentActive];
    }
    // Fall back to other visible unlocked layers when the active layer is locked/hidden.
    return page.layers
        .where((NoteLayer l) => l.visible && !l.locked)
        .toList();
  }

  bool eraseAt(Offset localPosition) {
    if (_isPanMode) {
      return false;
    }
    final page = currentPage;
    if (page == null) {
      return false;
    }

    final candidateLayers = _erasableLayers(page);
    if (candidateLayers.isEmpty) {
      return false;
    }

    var workingPage = page;
    var erasedAny = false;
    final history = _historyForPage(page);
    final batching = _isEraserDragging;
    final candidateIds = candidateLayers.map((NoteLayer l) => l.id).toSet();

    final updatedLayers = <NoteLayer>[];
    for (final layer in workingPage.layers) {
      if (!candidateIds.contains(layer.id) || layer.locked || !layer.visible) {
        updatedLayers.add(layer);
        continue;
      }

      if (_eraserMode == EraserMode.stroke) {
        var layerChanged = false;
        final keptStrokes = <Stroke>[];
        for (var i = 0; i < layer.strokes.length; i++) {
          final stroke = layer.strokes[i];
          if (_eraserHighlighterOnly &&
              stroke.toolType != StrokeToolType.highlighter) {
            keptStrokes.add(stroke);
            continue;
          }
          if (batching && _erasedStrokeIdsInDrag.contains(stroke.id)) {
            keptStrokes.add(stroke);
            continue;
          }
          final tolerance = math.max(
            stroke.baseWidth * 0.5 + _eraserRadius,
            12.0,
          );
          if (strokeIntersectsCircle(stroke, localPosition, tolerance)) {
            if (batching) {
              _erasedStrokeIdsInDrag.add(stroke.id);
            }
            layerChanged = true;
            erasedAny = true;
            continue;
          }
          keptStrokes.add(stroke);
        }
        updatedLayers.add(
          layerChanged ? layer.copyWith(strokes: keptStrokes) : layer,
        );
      } else {
        var layerChanged = false;
        final nextStrokes = <Stroke>[];
        for (final stroke in layer.strokes) {
          if (_eraserHighlighterOnly &&
              stroke.toolType != StrokeToolType.highlighter) {
            nextStrokes.add(stroke);
            continue;
          }
          final split = splitStrokeByCircle(
            stroke,
            localPosition,
            _eraserRadius,
            _uuid.v4,
          );
          if (split == null) {
            nextStrokes.add(stroke);
          } else {
            layerChanged = true;
            erasedAny = true;
            nextStrokes.addAll(split);
          }
        }
        updatedLayers.add(
          layerChanged ? layer.copyWith(strokes: nextStrokes) : layer,
        );
      }
    }

    if (!erasedAny) {
      return false;
    }

    if (batching) {
      _eraseDragChanged = true;
      workingPage = workingPage.copyWith(layers: updatedLayers);
      _persistPageUpdate(workingPage);
      notifyListeners();
      return true;
    }

    workingPage = history.apply(
      page,
      LayerChangeCommand(
        previousLayers: page.layers,
        nextLayers: updatedLayers,
        label: 'Erase',
      ),
    );
    _persistPageUpdate(workingPage);
    notifyListeners();
    return true;
  }

  // --- Lasso pointer & transform operations ---

  void _startLassoPointer(Offset localPosition) {
    final handle = hitTestSelectionHandle(localPosition);
    if (handle != null && _lassoSelection != null) {
      _lassoDragKind = _LassoDragKind.resizingSelection;
      _lassoResizeHandle = handle;
      _lassoDragStart = localPosition;
      _lassoPreviewToBounds = _lassoSelection!.bounds;
      _lassoPreviewDelta = Offset.zero;
      _bumpActiveStroke();
      notifyListeners();
      return;
    }

    if (hitTestSelectionBody(localPosition) && _lassoSelection != null) {
      _lassoDragKind = _LassoDragKind.movingSelection;
      _lassoDragStart = localPosition;
      _lassoPreviewDelta = Offset.zero;
      _lassoPreviewToBounds = null;
      _bumpActiveStroke();
      notifyListeners();
      return;
    }

    final hadSelection = _lassoSelection != null;
    _lassoSelection = null;
    _lassoDragKind = _LassoDragKind.drawingLoop;
    _activeLassoLoop
      ..clear()
      ..add(localPosition);
    _lassoPreviewDelta = Offset.zero;
    _lassoPreviewToBounds = null;
    _bumpActiveStroke();
    if (hadSelection) {
      notifyListeners();
    }
  }

  void _updateLassoPointer(Offset localPosition) {
    final sel = _lassoSelection;
    switch (_lassoDragKind) {
      case _LassoDragKind.drawingLoop:
        _activeLassoLoop.add(localPosition);
        _bumpActiveStroke();
      case _LassoDragKind.movingSelection:
        if (sel != null && _lassoDragStart != null) {
          _lassoPreviewDelta = localPosition - _lassoDragStart!;
          _bumpActiveStroke();
        }
      case _LassoDragKind.resizingSelection:
        if (sel != null && _lassoResizeHandle != null) {
          _lassoPreviewToBounds = resizeBoundsFromHandle(
            sel.bounds,
            _lassoResizeHandle!,
            localPosition,
          );
          _bumpActiveStroke();
        }
      case _LassoDragKind.none:
        return;
    }
  }

  void _endLassoPointer() {
    switch (_lassoDragKind) {
      case _LassoDragKind.drawingLoop:
        final loop = List<Offset>.from(_activeLassoLoop);
        _clearLassoDragState();
        _finalizeLassoSelection(loop);
        _bumpActiveStroke();
        notifyListeners();
      case _LassoDragKind.movingSelection:
        final delta = _lassoPreviewDelta;
        _clearLassoDragState();
        if (delta.distance > 0.5 && moveSelectionBy(delta)) {
          return;
        }
        _bumpActiveStroke();
        notifyListeners();
      case _LassoDragKind.resizingSelection:
        final toBounds = _lassoPreviewToBounds;
        final sel = _lassoSelection;
        _clearLassoDragState();
        if (sel != null &&
            toBounds != null &&
            toBounds != sel.bounds &&
            scaleSelectionToBounds(toBounds)) {
          return;
        }
        _bumpActiveStroke();
        notifyListeners();
      case _LassoDragKind.none:
        return;
    }
  }

  void _finalizeLassoSelection(List<Offset> loop) {
    final page = currentPage;
    if (page == null || loop.length < 3) {
      _lassoSelection = null;
      return;
    }

    final targetLayers = _lassoAllLayers
        ? page.layers
            .where((NoteLayer l) => l.visible && !l.locked)
            .toList()
        : () {
            final active = activeLayer;
            if (active == null || active.locked || !active.visible) {
              return const <NoteLayer>[];
            }
            return <NoteLayer>[active];
          }();

    final selectedIds = <String>{};
    final selectedLayerMap = <String, String>{};
    final selectedStrokes = <Stroke>[];

    for (final layer in targetLayers) {
      for (final stroke in layer.strokes) {
        if (strokeMatchesLasso(stroke, loop)) {
          selectedIds.add(stroke.id);
          selectedLayerMap[stroke.id] = layer.id;
          selectedStrokes.add(stroke);
        }
      }
    }

    if (selectedIds.isEmpty) {
      _lassoSelection = null;
      return;
    }

    final bounds = computeStrokesBounds(selectedStrokes);
    if (bounds == null) {
      _lassoSelection = null;
      return;
    }

    _lassoSelection = LassoSelection(
      strokeIds: selectedIds,
      strokeLayerIds: selectedLayerMap,
      bounds: bounds,
      loopPoints: loop,
    );
  }

  void selectByLassoPolygon(List<Offset> loop) {
    _finalizeLassoSelection(loop);
    _bumpActiveStroke();
    notifyListeners();
  }

  bool _applySelectionTransform({
    required Offset delta,
    Rect? fromBounds,
    Rect? toBounds,
    required String label,
  }) {
    final sel = _lassoSelection;
    final page = currentPage;
    if (sel == null || sel.isEmpty || page == null) {
      return false;
    }

    var changed = false;
    final transformedStrokes = <Stroke>[];
    final nextLayers = page.layers.map((NoteLayer layer) {
      if (layer.locked || !layer.visible) {
        return layer;
      }
      var layerChanged = false;
      final strokes = layer.strokes.map((Stroke stroke) {
        if (!sel.strokeIds.contains(stroke.id)) {
          return stroke;
        }
        layerChanged = true;
        changed = true;
        final updated = transformStroke(
          stroke,
          delta: delta,
          fromBounds: fromBounds,
          toBounds: toBounds,
        );
        transformedStrokes.add(updated);
        return updated;
      }).toList();
      return layerChanged ? layer.copyWith(strokes: strokes) : layer;
    }).toList();

    if (!changed) {
      return false;
    }

    final nextPage = _historyForPage(page).apply(
      page,
      LayerChangeCommand(
        previousLayers: page.layers,
        nextLayers: nextLayers,
        label: label,
      ),
    );
    if (!identical(nextPage, page)) {
      _persistPageUpdate(nextPage);
    }

    final nextBounds = computeStrokesBounds(transformedStrokes) ??
        (toBounds ?? sel.bounds.shift(delta));
    final nextLoop = <Offset>[
      for (final pt in sel.loopPoints)
        transformOffset(
          pt,
          delta: toBounds == null ? delta : Offset.zero,
          fromBounds: fromBounds,
          toBounds: toBounds,
        ),
    ];
    _lassoSelection = sel.copyWith(bounds: nextBounds, loopPoints: nextLoop);
    _bumpActiveStroke();
    notifyListeners();
    return true;
  }

  bool moveSelectionBy(Offset delta) {
    if (delta == Offset.zero) {
      return false;
    }
    return _applySelectionTransform(delta: delta, label: 'Move selection');
  }

  bool scaleSelectionToBounds(Rect targetBounds) {
    final sel = _lassoSelection;
    if (sel == null || sel.isEmpty) {
      return false;
    }
    return _applySelectionTransform(
      delta: Offset.zero,
      fromBounds: sel.bounds,
      toBounds: targetBounds,
      label: 'Resize selection',
    );
  }

  bool recolorSelection(int colorValue) {
    final sel = _lassoSelection;
    final page = currentPage;
    if (sel == null || sel.isEmpty || page == null) {
      return false;
    }

    var changed = false;
    final nextLayers = page.layers.map((NoteLayer layer) {
      if (layer.locked || !layer.visible) {
        return layer;
      }
      var layerChanged = false;
      final strokes = layer.strokes.map((Stroke stroke) {
        if (!sel.strokeIds.contains(stroke.id) ||
            stroke.colorValue == colorValue) {
          return stroke;
        }
        layerChanged = true;
        changed = true;
        return stroke.copyWith(colorValue: colorValue);
      }).toList();
      return layerChanged ? layer.copyWith(strokes: strokes) : layer;
    }).toList();

    if (!changed) {
      return false;
    }

    final nextPage = _historyForPage(page).apply(
      page,
      LayerChangeCommand(
        previousLayers: page.layers,
        nextLayers: nextLayers,
        label: 'Recolor selection',
      ),
    );
    if (!identical(nextPage, page)) {
      _persistPageUpdate(nextPage);
    }
    notifyListeners();
    return true;
  }

  bool duplicateSelection({Offset offset = const Offset(18, 18)}) {
    final sel = _lassoSelection;
    final page = currentPage;
    if (sel == null || sel.isEmpty || page == null) {
      return false;
    }

    final newIds = <String>{};
    final newLayerMap = <String, String>{};
    final newStrokes = <Stroke>[];
    var changed = false;

    final nextLayers = page.layers.map((NoteLayer layer) {
      if (layer.locked || !layer.visible) {
        return layer;
      }
      final clones = <Stroke>[];
      for (final stroke in layer.strokes) {
        if (!sel.strokeIds.contains(stroke.id)) {
          continue;
        }
        final cloned = transformStroke(stroke, delta: offset).copyWith(
          id: _uuid.v4(),
        );
        clones.add(cloned);
        newIds.add(cloned.id);
        newLayerMap[cloned.id] = layer.id;
        newStrokes.add(cloned);
      }
      if (clones.isEmpty) {
        return layer;
      }
      changed = true;
      return layer.copyWith(strokes: <Stroke>[...layer.strokes, ...clones]);
    }).toList();

    if (!changed) {
      return false;
    }

    final nextPage = _historyForPage(page).apply(
      page,
      LayerChangeCommand(
        previousLayers: page.layers,
        nextLayers: nextLayers,
        label: 'Duplicate selection',
      ),
    );
    if (!identical(nextPage, page)) {
      _persistPageUpdate(nextPage);
    }

    final nextBounds =
        computeStrokesBounds(newStrokes) ?? sel.bounds.shift(offset);
    final nextLoop = <Offset>[
      for (final pt in sel.loopPoints) pt + offset,
    ];
    _lassoSelection = LassoSelection(
      strokeIds: newIds,
      strokeLayerIds: newLayerMap,
      bounds: nextBounds,
      loopPoints: nextLoop,
    );
    _bumpActiveStroke();
    notifyListeners();
    return true;
  }

  bool moveSelectionToLayer(String targetLayerId) {
    final sel = _lassoSelection;
    final page = currentPage;
    if (sel == null || sel.isEmpty || page == null) {
      return false;
    }
    NoteLayer? targetLayer;
    for (final layer in page.layers) {
      if (layer.id == targetLayerId) {
        targetLayer = layer;
        break;
      }
    }
    if (targetLayer == null || targetLayer.locked || !targetLayer.visible) {
      return false;
    }

    final movedStrokes = <Stroke>[];
    final nextLayerMap = <String, String>{};
    final strippedLayers = page.layers.map((NoteLayer layer) {
      if (layer.id == targetLayerId || layer.locked || !layer.visible) {
        return layer;
      }
      final kept = <Stroke>[];
      var removedAny = false;
      for (final stroke in layer.strokes) {
        if (sel.strokeIds.contains(stroke.id)) {
          movedStrokes.add(stroke);
          nextLayerMap[stroke.id] = targetLayerId;
          removedAny = true;
        } else {
          kept.add(stroke);
        }
      }
      return removedAny ? layer.copyWith(strokes: kept) : layer;
    }).toList();

    if (movedStrokes.isEmpty) {
      return false;
    }

    final finalLayers = strippedLayers.map((NoteLayer layer) {
      if (layer.id != targetLayerId) {
        return layer;
      }
      return layer.copyWith(
        strokes: <Stroke>[...layer.strokes, ...movedStrokes],
      );
    }).toList();

    for (final id in sel.strokeIds) {
      nextLayerMap.putIfAbsent(id, () => targetLayerId);
    }

    final nextPage = _historyForPage(page).apply(
      page,
      LayerChangeCommand(
        previousLayers: page.layers,
        nextLayers: finalLayers,
        label: 'Move selection to layer',
      ),
    );
    if (!identical(nextPage, page)) {
      _persistPageUpdate(nextPage);
    }
    _lassoSelection = sel.copyWith(strokeLayerIds: nextLayerMap);
    _bumpActiveStroke();
    notifyListeners();
    return true;
  }

  bool deleteSelection() {
    final sel = _lassoSelection;
    final page = currentPage;
    if (sel == null || sel.isEmpty || page == null) {
      return false;
    }

    var changed = false;
    final nextLayers = page.layers.map((NoteLayer layer) {
      if (layer.locked || !layer.visible) {
        return layer;
      }
      final kept = layer.strokes
          .where((Stroke s) => !sel.strokeIds.contains(s.id))
          .toList();
      if (kept.length == layer.strokes.length) {
        return layer;
      }
      changed = true;
      return layer.copyWith(strokes: kept);
    }).toList();

    if (!changed) {
      return false;
    }

    final nextPage = _historyForPage(page).apply(
      page,
      LayerChangeCommand(
        previousLayers: page.layers,
        nextLayers: nextLayers,
        label: 'Delete selection',
      ),
    );
    if (!identical(nextPage, page)) {
      _persistPageUpdate(nextPage);
    }
    _lassoSelection = null;
    _clearLassoDragState();
    _bumpActiveStroke();
    notifyListeners();
    return true;
  }

  void undo() {
    final page = currentPage;
    if (page == null) {
      return;
    }
    cancelStroke();

    final history = _historyForPage(page);
    if (!history.canUndo) {
      notifyListeners();
      return;
    }

    final previousPage = history.undo(page);
    if (!identical(previousPage, page)) {
      _persistPageUpdate(previousPage);
    }
    _normalizeActiveLayer();
    _reconcileSelection();
    _bumpActiveStroke();
    notifyListeners();
  }

  void redo() {
    final page = currentPage;
    if (page == null) {
      return;
    }
    cancelStroke();

    final history = _historyForPage(page);
    if (!history.canRedo) {
      notifyListeners();
      return;
    }

    final redonePage = history.redo(page);
    if (!identical(redonePage, page)) {
      _persistPageUpdate(redonePage);
    }
    _normalizeActiveLayer();
    _reconcileSelection();
    _bumpActiveStroke();
    notifyListeners();
  }

  void addLayer({String? name}) {
    final page = currentPage;
    if (page == null) {
      return;
    }
    final trimmed = name?.trim() ?? '';
    final layerName =
        trimmed.isEmpty ? 'Layer ${page.layers.length + 1}' : trimmed;
    final newLayer = NoteLayer(
      id: _uuid.v4(),
      name: layerName,
    );
    final nextLayers = <NoteLayer>[...page.layers, newLayer];
    final nextPage = _historyForPage(page).apply(
      page,
      LayerChangeCommand(
        previousLayers: page.layers,
        nextLayers: nextLayers,
        label: 'Add layer',
      ),
    );
    _activeLayerId = newLayer.id;
    _persistPageUpdate(nextPage);
    notifyListeners();
  }

  void renameLayer(String layerId, String newName) {
    final trimmed = newName.trim();
    if (trimmed.isEmpty) {
      return;
    }
    final page = currentPage;
    if (page == null) {
      return;
    }
    var changed = false;
    final nextLayers = page.layers.map((NoteLayer layer) {
      if (layer.id != layerId || layer.name == trimmed) {
        return layer;
      }
      changed = true;
      return layer.copyWith(name: trimmed);
    }).toList();

    if (!changed) {
      return;
    }
    final nextPage = _historyForPage(page).apply(
      page,
      LayerChangeCommand(
        previousLayers: page.layers,
        nextLayers: nextLayers,
        label: 'Rename layer',
      ),
    );
    _persistPageUpdate(nextPage);
    notifyListeners();
  }

  void toggleLayerVisibility(String layerId) {
    if (_activeStrokeLayerId == layerId || _isEraserDragging) {
      cancelStroke();
    }
    final page = currentPage;
    if (page == null) {
      return;
    }
    var changed = false;
    final nextLayers = page.layers.map((NoteLayer layer) {
      if (layer.id != layerId) {
        return layer;
      }
      changed = true;
      return layer.copyWith(visible: !layer.visible);
    }).toList();

    if (!changed) {
      return;
    }
    final nextPage = _historyForPage(page).apply(
      page,
      LayerChangeCommand(
        previousLayers: page.layers,
        nextLayers: nextLayers,
        label: 'Toggle layer visibility',
      ),
    );
    if (!identical(nextPage, page)) {
      _persistPageUpdate(nextPage);
    }
    _reconcileSelection();
    notifyListeners();
  }

  void toggleLayerLock(String layerId) {
    if (_activeStrokeLayerId == layerId || _isEraserDragging) {
      cancelStroke();
    }
    final page = currentPage;
    if (page == null) {
      return;
    }
    var changed = false;
    final nextLayers = page.layers.map((NoteLayer layer) {
      if (layer.id != layerId) {
        return layer;
      }
      changed = true;
      return layer.copyWith(locked: !layer.locked);
    }).toList();

    if (!changed) {
      return;
    }
    final nextPage = _historyForPage(page).apply(
      page,
      LayerChangeCommand(
        previousLayers: page.layers,
        nextLayers: nextLayers,
        label: 'Toggle layer lock',
      ),
    );
    if (!identical(nextPage, page)) {
      _persistPageUpdate(nextPage);
    }
    _reconcileSelection();
    notifyListeners();
  }

  bool deleteLayer(String layerId) {
    final initialPage = currentPage;
    if (initialPage == null || initialPage.layers.length <= 1) {
      return false;
    }
    if (!initialPage.layers.any((NoteLayer layer) => layer.id == layerId)) {
      return false;
    }
    if (_activeStrokeLayerId == layerId || _isEraserDragging) {
      cancelStroke();
    }
    final page = currentPage;
    if (page == null || page.layers.length <= 1) {
      return false;
    }
    final nextLayers =
        page.layers.where((NoteLayer layer) => layer.id != layerId).toList();
    if (nextLayers.length == page.layers.length || nextLayers.isEmpty) {
      return false;
    }

    final nextPage = _historyForPage(page).apply(
      page,
      LayerChangeCommand(
        previousLayers: page.layers,
        nextLayers: nextLayers,
        label: 'Delete layer',
      ),
    );
    if (!identical(nextPage, page)) {
      _persistPageUpdate(nextPage);
    }
    _normalizeActiveLayer();
    _reconcileSelection();
    notifyListeners();
    return true;
  }

  void reorderLayer(int oldIndex, int newIndex) {
    final page = currentPage;
    if (page == null || oldIndex < 0 || oldIndex >= page.layers.length) {
      return;
    }
    var targetIndex = oldIndex < newIndex ? newIndex - 1 : newIndex;
    targetIndex = targetIndex.clamp(0, page.layers.length - 1);
    if (targetIndex == oldIndex) {
      return;
    }
    final nextLayers = List<NoteLayer>.from(page.layers);
    final moved = nextLayers.removeAt(oldIndex);
    nextLayers.insert(targetIndex, moved);

    final nextPage = _historyForPage(page).apply(
      page,
      LayerChangeCommand(
        previousLayers: page.layers,
        nextLayers: nextLayers,
        label: 'Reorder layers',
      ),
    );
    _persistPageUpdate(nextPage);
    notifyListeners();
  }

  void selectActiveLayer(String layerId) {
    final page = currentPage;
    if (page == null) {
      return;
    }
    if (!page.layers.any((NoteLayer l) => l.id == layerId)) {
      return;
    }
    if (_activeLayerId == layerId) {
      return;
    }
    cancelStroke();
    _activeLayerId = layerId;
    notifyListeners();
  }

  void addPage() {
    final nb = notebook;
    if (nb == null) {
      return;
    }
    cancelStroke();
    _lassoSelection = null;

    final base = currentPage;
    final newPage = NotePage(
      id: _uuid.v4(),
      index: nb.pages.length,
      canvasMode: base?.canvasMode ?? CanvasMode.fixedPage,
      pageSize: base?.pageSize ?? PageSize.a4,
      template: base?.template ?? PaperTemplate.dotted,
      paperColorValue: base?.paperColorValue ?? kThemePaperColorSentinel,
      layers: <NoteLayer>[
        NoteLayer(
          id: _uuid.v4(),
          name: 'Layer 1',
        ),
      ],
    );

    final updatedPages = <NotePage>[...nb.pages, newPage];
    _noteflowController.updateNotebook(nb.copyWith(pages: updatedPages));
    _currentPageIndex = updatedPages.length - 1;
    _normalizeActiveLayer();
    notifyListeners();
  }

  /// Inserts imported PDF pages right after [afterIndex] (defaults to the
  /// current page), re-indexes pages cleanly, and navigates to the first
  /// inserted page. Returns the index of the first inserted page, or `-1` if
  /// nothing was inserted.
  int insertPdfPages(List<NotePage> pdfPages, {int? afterIndex}) {
    final nb = notebook;
    if (nb == null || pdfPages.isEmpty) {
      return -1;
    }
    cancelStroke();
    _lassoSelection = null;

    final insertAt = nb.pages.isEmpty
        ? 0
        : ((afterIndex ?? currentPageIndex) + 1).clamp(0, nb.pages.length);
    final merged = <NotePage>[
      ...nb.pages.sublist(0, insertAt),
      ...pdfPages,
      ...nb.pages.sublist(insertAt),
    ];
    final reindexed = <NotePage>[
      for (var i = 0; i < merged.length; i++) merged[i].copyWith(index: i),
    ];
    _noteflowController.updateNotebook(nb.copyWith(pages: reindexed));
    _currentPageIndex = insertAt;
    _normalizeActiveLayer();
    notifyListeners();
    return insertAt;
  }

  void selectPage(int index) {
    final pageList = pages;
    if (index < 0 || index >= pageList.length) {
      return;
    }
    cancelStroke();
    _lassoSelection = null;
    _currentPageIndex = index;
    _normalizeActiveLayer();
    notifyListeners();
  }

  void setCurrentPageTemplate(PaperTemplate template) {
    final page = currentPage;
    if (page == null || page.template == template) {
      return;
    }
    _persistPageUpdate(page.copyWith(template: template));
    notifyListeners();
  }

  void _persistPageUpdate(NotePage updatedPage) {
    final nb = notebook;
    if (nb == null) {
      return;
    }
    final updatedPages = nb.pages
        .map((NotePage p) => p.id == updatedPage.id ? updatedPage : p)
        .toList();
    _noteflowController.updateNotebook(nb.copyWith(pages: updatedPages));
  }

  @override
  void dispose() {
    _cancelHoldTimer();
    _clearActiveStrokeState();
    _clearEraseDragState();
    _clearLassoDragState();
    _activeStrokeRevision.dispose();
    zoomScaleNotifier.dispose();
    super.dispose();
  }
}
