import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart' show Clipboard;
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../core/theme/paper_color_resolver.dart';
import '../../models/models.dart';
import '../../state/noteflow_controller.dart';
import 'canvas_commands.dart';
import 'ink/brush_engine.dart';
import 'ink/eraser_engine.dart';
import 'ink/lasso_engine.dart';
import 'ink/shape_recognizer.dart';
import 'study/tape_painter.dart' show kStudyTapeMinHeight, kStudyTapeMinWidth;

enum EraserMode { stroke, precision }

enum _LassoDragKind { none, drawingLoop, movingSelection, resizingSelection }

enum _ToolSelectionSnapshot { pen, highlighter, eraser, lasso, tape, text }

class EditorController extends ChangeNotifier {
  EditorController({
    required NoteflowController noteflowController,
    required this.notebookId,
    int initialPageIndex = 0,
    Uuid? uuid,
    this.holdToShapeDelay = const Duration(milliseconds: 450),
  })  : _noteflowController = noteflowController,
        _uuid = uuid ?? const Uuid(),
        _activeColorValue = noteflowController
                .settings.customPaletteColors.isNotEmpty
            ? noteflowController.settings.customPaletteColors.first
            : AppSettings.defaultPaletteColors.first {
    final total = pages.length;
    _currentPageIndex = total == 0 ? 0 : initialPageIndex.clamp(0, total - 1);
    _normalizeActiveLayer();
  }

  static const double holdToShapeMoveRadius = 6.0;

  final NoteflowController _noteflowController;
  final String notebookId;
  final Uuid _uuid;
  final Duration holdToShapeDelay;

  final Map<String, EditorCommandHistory> _pageHistories =
      <String, EditorCommandHistory>{};
  final List<({List<NotePage> pages, int currentIndex})> _pageListUndoStack =
      <({List<NotePage> pages, int currentIndex})>[];
  final List<({List<NotePage> pages, int currentIndex})> _pageListRedoStack =
      <({List<NotePage> pages, int currentIndex})>[];
  List<NotePage> _copiedPages = const <NotePage>[];
  final Set<String> _erasedStrokeIdsInDrag = <String>{};

  final ValueNotifier<int> _activeStrokeRevision = ValueNotifier<int>(0);
  final ValueNotifier<bool> isDrawingActiveNotifier = ValueNotifier<bool>(false);
  final Map<String, ValueNotifier<int>> _pageStrokeRevisions =
      <String, ValueNotifier<int>>{};
  final Map<String, ValueNotifier<int>> _pageCommittedRevisions =
      <String, ValueNotifier<int>>{};
  String? _lastNotifiedActivePageId;
  String? _lastCommittedPageId;
  final ValueNotifier<double> zoomScaleNotifier = ValueNotifier<double>(1.0);
  final ValueNotifier<int> pageJumpRequestRevision = ValueNotifier<int>(0);
  final List<StrokePoint> _activePoints = <StrokePoint>[];
  IncrementalStrokeBuilder? _activeStrokeBuilder;
  final List<Offset> _activeLassoLoop = <Offset>[];

  int _currentPageIndex = 0;
  String? _activeLayerId;
  StrokeToolType _activeTool = StrokeToolType.pen;
  _ToolSelectionSnapshot _previousTool = _ToolSelectionSnapshot.eraser;
  bool _isLassoMode = false;
  int _activeColorValue;
  double _penWidth = 3.0;
  double _highlighterWidth = 14.0;
  double _highlighterOpacity = 0.35;
  bool _highlighterAutoStraighten = false;
  bool _holdToShapeEnabled = true;

  // Pen brush profile + custom brush parameters.
  BrushProfile _activePenProfile = BrushProfile.ballpoint;
  String? _activeBrushPresetId;
  BrushPreset? _activePresetOverride;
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
  NotePage? _eraseDragWorkingPage;
  Offset? _activeEraserCursor;
  Offset? _lastEraserPointerPosition;
  final Expando<Rect> _strokeBoundsCache = Expando<Rect>('strokePaddedBounds');

  // Lasso state & live drag preview.
  bool _lassoAllLayers = false;
  LassoSelection? _lassoSelection;
  String? _lassoSessionId;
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
  bool _isOutlineDrawerOpen = false;
  bool _isStudyTimerOpen = false;
  bool _isAudioBarOpen = false;

  // Study tape tool state & live preview (notifies activeStrokeListenable only).
  bool _isTapeMode = false;
  int _activeTapeColorValue = StudyTape.defaultColors.first;
  TapePattern _activeTapePattern = TapePattern.solid;
  bool _isStudyMode = false;
  Offset? _tapeDragStart;
  Offset? _tapeDragCurrent;
  String? _tapeDragPageId;

  // Media (images & text boxes) tool + selection state.
  bool _isTextMode = false;
  String? _selectedImageId;
  String? _selectedTextBoxId;
  String? _selectedElementGroupId;
  String? _selectedElementPageId;
  Offset _stickerPreviewDelta = Offset.zero;
  Rect? _stickerPreviewToBounds;
  int _stampPulseRevision = 0;
  String? _activeAudioPageId;
  bool _disposed = false;
  int _activeTextColorValue = 0xFF1C1C1E;
  double _activeTextFontSize = 16.0;
  bool _activeTextBold = false;
  bool _activeTextItalic = false;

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

  Listenable activeStrokeListenableForPage(String pageId) {
    return _pageStrokeRevisions.putIfAbsent(
      pageId,
      () => ValueNotifier<int>(0),
    );
  }

  Listenable committedPageListenable(String pageId) {
    return _pageCommittedRevisions.putIfAbsent(
      pageId,
      () => ValueNotifier<int>(0),
    );
  }

  String? get lastCommittedPageId => _lastCommittedPageId;

  void _bumpCommittedPage(String pageId) {
    _lastCommittedPageId = pageId;
    final notifier = _pageCommittedRevisions[pageId];
    if (notifier != null && !_disposed) {
      notifier.value++;
    }
  }

  /// Paints the live in-progress stroke directly from the O(1) incremental
  /// curve builder (or snapped shape preview when Hold-to-Shape fired).
  void paintActiveStroke(
    Canvas canvas,
    Size size, {
    required double layerOpacity,
    required bool isDarkPaper,
  }) {
    final toolType = _activeStrokeToolType;
    final colorValue = _activeStrokeColorValue;
    final baseWidth = _activeStrokeBaseWidth;
    final opacity = _activeStrokeOpacity;
    if (toolType == null ||
        colorValue == null ||
        baseWidth == null ||
        opacity == null) {
      return;
    }

    final snapped = _snappedShapeCurrent;
    if (snapped != null) {
      drawStrokePoints(
        canvas,
        snapped.points,
        toolType: toolType,
        colorValue: colorValue,
        baseWidth: baseWidth,
        opacity: opacity,
        brushProfile: _activeStrokeBrushProfile,
        smoothing: _activeStrokeSmoothing,
        pressureCurve: _activeStrokePressureCurve,
        velocityTaper: _activeStrokeVelocityTaper,
        tiltShading: _activeStrokeTiltShading,
        strokePattern: _activeStrokePattern,
        shapeKind: snapped.kind,
        layerOpacity: layerOpacity,
        bounds: Offset.zero & size,
        isDarkPaper: isDarkPaper,
      );
      return;
    }

    final builder = _activeStrokeBuilder;
    if (builder == null || builder.isEmpty) {
      return;
    }
    paintBuiltStroke(
      canvas,
      builder,
      colorValue: colorValue,
      opacity: opacity,
      layerOpacity: layerOpacity,
      bounds: Offset.zero & size,
      isDarkPaper: isDarkPaper,
    );
  }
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
  String? get activeBrushPresetId => _activeBrushPresetId;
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
  bool get hasLassoClipboard => _noteflowController.hasLassoClipboard;
  LassoClipboardData? get lassoClipboard => _noteflowController.lassoClipboard;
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

  List<NotePage> get pages {
    final base = notebook?.pages ?? const <NotePage>[];
    final working = _eraseDragWorkingPage;
    final dragId = _eraseDragPageId;
    if (!_isEraserDragging ||
        working == null ||
        dragId == null ||
        base.isEmpty) {
      return base;
    }
    final idx = base.indexWhere((NotePage p) => p.id == dragId);
    if (idx == -1) {
      return base;
    }
    final overlay = List<NotePage>.of(base, growable: false);
    overlay[idx] = working;
    return overlay;
  }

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
  bool get isOutlineDrawerOpen => _isOutlineDrawerOpen;
  bool get isStudyTimerOpen => _isStudyTimerOpen;
  bool get isAudioBarOpen => _isAudioBarOpen;
  List<AudioNote> get audioNotes => notebook?.audioNotes ?? const <AudioNote>[];

  _ToolSelectionSnapshot _currentToolSnapshot() {
    if (_isTextMode) {
      return _ToolSelectionSnapshot.text;
    }
    if (_isTapeMode) {
      return _ToolSelectionSnapshot.tape;
    }
    if (_isLassoMode) {
      return _ToolSelectionSnapshot.lasso;
    }
    switch (_activeTool) {
      case StrokeToolType.pen:
        return _ToolSelectionSnapshot.pen;
      case StrokeToolType.highlighter:
        return _ToolSelectionSnapshot.highlighter;
      case StrokeToolType.eraser:
        return _ToolSelectionSnapshot.eraser;
    }
  }

  void _recordPreviousToolIfDifferent(_ToolSelectionSnapshot next) {
    final current = _currentToolSnapshot();
    if (current != next) {
      _previousTool = current;
    }
  }

  void _applyToolSnapshot(_ToolSelectionSnapshot snapshot) {
    switch (snapshot) {
      case _ToolSelectionSnapshot.pen:
        setActiveTool(StrokeToolType.pen);
      case _ToolSelectionSnapshot.highlighter:
        setActiveTool(StrokeToolType.highlighter);
      case _ToolSelectionSnapshot.eraser:
        setActiveTool(StrokeToolType.eraser);
      case _ToolSelectionSnapshot.lasso:
        selectLassoTool();
      case _ToolSelectionSnapshot.tape:
        selectTapeTool();
      case _ToolSelectionSnapshot.text:
        selectTextTool();
    }
  }

  void toggleEraser() {
    final current = _currentToolSnapshot();
    if (current == _ToolSelectionSnapshot.eraser) {
      final fallback = _previousTool == _ToolSelectionSnapshot.eraser
          ? _ToolSelectionSnapshot.pen
          : _previousTool;
      _applyToolSnapshot(fallback);
    } else {
      setActiveTool(StrokeToolType.eraser);
    }
  }

  void switchLastTool() {
    final target = _previousTool;
    if (target == _currentToolSnapshot()) {
      setActiveTool(
        _activeTool == StrokeToolType.pen
            ? StrokeToolType.eraser
            : StrokeToolType.pen,
      );
      return;
    }
    _applyToolSnapshot(target);
  }

  void toggleAudioBar() {
    setAudioBarOpen(!_isAudioBarOpen);
  }

  void setAudioBarOpen(bool open) {
    if (_isAudioBarOpen == open) {
      return;
    }
    _isAudioBarOpen = open;
    notifyListeners();
  }

  void addAudioNote(AudioNote note) {
    final nb = notebook;
    if (nb == null) {
      return;
    }
    final nextNotes = <AudioNote>[...nb.audioNotes, note];
    _noteflowController.updateNotebook(nb.copyWith(audioNotes: nextNotes));
    notifyListeners();
  }

  void deleteAudioNote(String audioNoteId) {
    final nb = notebook;
    if (nb == null) {
      return;
    }
    final nextNotes = nb.audioNotes
        .where((AudioNote n) => n.id != audioNoteId)
        .toList();
    if (nextNotes.length == nb.audioNotes.length) {
      return;
    }
    _noteflowController.updateNotebook(nb.copyWith(audioNotes: nextNotes));
    unawaited(_noteflowController.audioStorage.deleteAudioBytes(audioNoteId));
    notifyListeners();
  }

  void jumpToAudioBookmark(AudioBookmark bookmark) {
    final pageList = pages;
    if (pageList.isEmpty) {
      return;
    }
    final byId = pageList.indexWhere((NotePage p) => p.id == bookmark.pageId);
    final targetIndex = byId >= 0
        ? byId
        : bookmark.pageIndex.clamp(0, pageList.length - 1);
    selectPage(targetIndex);
  }

  // Study tape getters.
  bool get isTapeMode => _isTapeMode;
  int get activeTapeColorValue => _activeTapeColorValue;
  TapePattern get activeTapePattern => _activeTapePattern;
  bool get isStudyMode => _isStudyMode;
  bool get isDrawingTape =>
      _tapeDragStart != null &&
      _tapeDragCurrent != null &&
      _tapeDragPageId != null;

  // Text & Image media getters.
  bool get isTextMode => _isTextMode;
  String? get selectedImageId => _selectedImageId;
  String? get selectedTextBoxId => _selectedTextBoxId;
  String? get selectedElementGroupId => _selectedElementGroupId;
  String? get selectedElementPageId => _selectedElementPageId;
  Offset get stickerPreviewDelta => _stickerPreviewDelta;
  Rect? get stickerPreviewToBounds => _stickerPreviewToBounds;
  bool get isTransformingSticker =>
      _selectedElementGroupId != null &&
      (_stickerPreviewDelta != Offset.zero || _stickerPreviewToBounds != null);
  int get stampPulseRevision => _stampPulseRevision;
  String? get activeAudioPageId => _activeAudioPageId;

  void setActiveAudioPageId(String? pageId) {
    if (_disposed || _activeAudioPageId == pageId) {
      return;
    }
    _activeAudioPageId = pageId;
    notifyListeners();
  }
  int get activeTextColorValue => _activeTextColorValue;
  double get activeTextFontSize => _activeTextFontSize;
  bool get activeTextBold => _activeTextBold;
  bool get activeTextItalic => _activeTextItalic;

  StudyTape? get activePreviewTape {
    final start = _tapeDragStart;
    final current = _tapeDragCurrent;
    if (start == null || current == null || _tapeDragPageId == null) {
      return null;
    }
    return _buildTapeFromDrag(
      id: '__preview__',
      start: start,
      end: current,
      colorValue: _activeTapeColorValue,
      pattern: _activeTapePattern,
    );
  }

  List<NotePage> get bookmarkedPages =>
      pages.where((NotePage p) => p.bookmarked).toList(growable: false);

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
    if (sel == null || sel.strokeIds.isEmpty || page == null) {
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

  List<PageTextBox> getSelectedTextBoxes() {
    final sel = _lassoSelection;
    final page = currentPage;
    if (sel == null || sel.textBoxIds.isEmpty || page == null) {
      return const <PageTextBox>[];
    }
    return <PageTextBox>[
      for (final box in page.textBoxes)
        if (sel.textBoxIds.contains(box.id)) box,
    ];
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
    _activeStrokeBuilder = null;
  }

  void _clearEraseDragState({bool rollback = false}) {
    final dragPageId = _eraseDragPageId;
    final shouldRepaintRollback = rollback && _eraseDragChanged && dragPageId != null;
    _isEraserDragging = false;
    _eraseDragChanged = false;
    _eraseDragPageId = null;
    _eraseDragInitialLayers = null;
    _eraseDragWorkingPage = null;
    _erasedStrokeIdsInDrag.clear();
    _activeEraserCursor = null;
    _lastEraserPointerPosition = null;
    if (shouldRepaintRollback) {
      _bumpCommittedPage(dragPageId);
      notifyListeners();
    }
  }

  void _clearLassoDragState() {
    _activeLassoLoop.clear();
    _lassoDragKind = _LassoDragKind.none;
    _lassoDragStart = null;
    _lassoResizeHandle = null;
    _lassoPreviewDelta = Offset.zero;
    _lassoPreviewToBounds = null;
  }

  void _clearTapeDragState() {
    _tapeDragStart = null;
    _tapeDragCurrent = null;
    _tapeDragPageId = null;
  }

  static StudyTape _buildTapeFromDrag({
    required String id,
    required Offset start,
    required Offset end,
    required int colorValue,
    required TapePattern pattern,
  }) {
    final minX = math.min(start.dx, end.dx);
    final maxX = math.max(start.dx, end.dx);
    final minY = math.min(start.dy, end.dy);
    final maxY = math.max(start.dy, end.dy);
    final rawWidth = maxX - minX;
    final rawHeight = maxY - minY;
    final width = math.max(rawWidth, kStudyTapeMinWidth);
    final height = math.max(rawHeight, kStudyTapeMinHeight);
    final x = rawWidth < kStudyTapeMinWidth
        ? (minX + maxX) * 0.5 - width * 0.5
        : minX;
    final y = rawHeight < kStudyTapeMinHeight
        ? (minY + maxY) * 0.5 - height * 0.5
        : minY;
    return StudyTape(
      id: id,
      x: x,
      y: y,
      width: width,
      height: height,
      colorValue: colorValue,
      pattern: pattern,
    );
  }

  void _syncDrawingActiveFlag() {
    if (_disposed) {
      return;
    }
    final active = hasActiveStroke || isDrawingLassoLoop || isDrawingTape;
    if (isDrawingActiveNotifier.value != active) {
      isDrawingActiveNotifier.value = active;
    }
  }

  void _bumpActiveStroke({String? pageId}) {
    if (_disposed) {
      return;
    }
    _syncDrawingActiveFlag();
    _activeStrokeRevision.value++;
    final targetPageId = pageId ??
        _activeStrokePageId ??
        _tapeDragPageId ??
        _eraseDragPageId ??
        _selectedElementPageId ??
        currentPage?.id;
    if (targetPageId != null) {
      final targetNotifier = _pageStrokeRevisions[targetPageId];
      if (targetNotifier != null) {
        targetNotifier.value++;
      }
    }
    final prevPageId = _lastNotifiedActivePageId;
    if (prevPageId != null && prevPageId != targetPageId) {
      final prevNotifier = _pageStrokeRevisions[prevPageId];
      if (prevNotifier != null) {
        prevNotifier.value++;
      }
    }
    _lastNotifiedActivePageId = targetPageId;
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
    final page = currentPage;
    if (_selectedElementGroupId != null) {
      if (page == null || page.id != _selectedElementPageId) {
        _selectedElementGroupId = null;
        _selectedElementPageId = null;
      } else {
        final hasGroupStroke = page.layers.any(
          (NoteLayer l) =>
              l.visible &&
              !l.locked &&
              l.strokes.any((Stroke s) => s.elementGroupId == _selectedElementGroupId),
        );
        if (!hasGroupStroke) {
          _selectedElementGroupId = null;
          _selectedElementPageId = null;
        }
      }
    }

    final sel = _lassoSelection;
    if (sel == null || page == null) {
      _lassoSelection = null;
      _lassoSessionId = null;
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
    final validTextBoxIds = <String>{};
    final validTextBoxes = <PageTextBox>[];
    for (final box in page.textBoxes) {
      if (sel.textBoxIds.contains(box.id)) {
        validTextBoxIds.add(box.id);
        validTextBoxes.add(box);
      }
    }
    if (validIds.isEmpty && validTextBoxIds.isEmpty) {
      _lassoSelection = null;
      _lassoSessionId = null;
      return;
    }
    final bounds = computeLassoSelectionBounds(
      strokes: validStrokes,
      textBoxes: validTextBoxes,
    );
    if (bounds == null) {
      _lassoSelection = null;
      _lassoSessionId = null;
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
      textBoxIds: validTextBoxIds,
      bounds: bounds,
      loopPoints: nextLoop,
    );
  }

  void setApplePencilOnly(bool enabled) {
    _noteflowController.setApplePencilOnly(enabled);
  }

  void setActiveTool(StrokeToolType tool) {
    if (_activeTool == tool &&
        !_isLassoMode &&
        !_isTapeMode &&
        !_isTextMode &&
        !_isPanMode &&
        _selectedImageId == null &&
        _selectedTextBoxId == null) {
      return;
    }
    final nextSnapshot = switch (tool) {
      StrokeToolType.pen => _ToolSelectionSnapshot.pen,
      StrokeToolType.highlighter => _ToolSelectionSnapshot.highlighter,
      StrokeToolType.eraser => _ToolSelectionSnapshot.eraser,
    };
    _recordPreviousToolIfDifferent(nextSnapshot);
    final hadActive = _activeStrokeId != null ||
        _activeLassoLoop.isNotEmpty ||
        _activeEraserCursor != null ||
        isDrawingTape;
    _clearActiveStrokeState();
    _clearEraseDragState(rollback: true);
    _clearLassoDragState();
    _clearTapeDragState();
    final hadSelection = _lassoSelection != null;
    _lassoSelection = null;
    _lassoSessionId = null;
    _isLassoMode = false;
    _isTapeMode = false;
    _isTextMode = false;
    _selectedImageId = null;
    _selectedTextBoxId = null;
    _selectedElementGroupId = null;
    _selectedElementPageId = null;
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
    if (_isLassoMode && !_isTapeMode && !_isTextMode && !_isPanMode) {
      return;
    }
    _recordPreviousToolIfDifferent(_ToolSelectionSnapshot.lasso);
    final hadActive = _activeStrokeId != null ||
        _activeEraserCursor != null ||
        isDrawingTape;
    _clearActiveStrokeState();
    _clearEraseDragState(rollback: true);
    _clearLassoDragState();
    _clearTapeDragState();
    _isLassoMode = true;
    _isTapeMode = false;
    _isTextMode = false;
    _selectedImageId = null;
    _selectedTextBoxId = null;
    _selectedElementGroupId = null;
    _selectedElementPageId = null;
    if (_isPanMode) {
      _isPanMode = false;
    }
    if (hadActive) {
      _bumpActiveStroke();
    }
    notifyListeners();
  }

  void selectTapeTool() {
    if (_isTapeMode && !_isLassoMode && !_isTextMode && !_isPanMode) {
      return;
    }
    _recordPreviousToolIfDifferent(_ToolSelectionSnapshot.tape);
    final hadActive = _activeStrokeId != null ||
        _activeLassoLoop.isNotEmpty ||
        _activeEraserCursor != null ||
        isDrawingTape;
    _clearActiveStrokeState();
    _clearEraseDragState(rollback: true);
    _clearLassoDragState();
    _clearTapeDragState();
    final hadSelection = _lassoSelection != null;
    _lassoSelection = null;
    _lassoSessionId = null;
    _isLassoMode = false;
    _isTapeMode = true;
    _isTextMode = false;
    _selectedImageId = null;
    _selectedTextBoxId = null;
    _selectedElementGroupId = null;
    _selectedElementPageId = null;
    if (_isPanMode) {
      _isPanMode = false;
    }
    if (hadActive || hadSelection) {
      _bumpActiveStroke();
    }
    notifyListeners();
  }

  void selectTextTool() {
    if (_isTextMode && !_isLassoMode && !_isTapeMode && !_isPanMode) {
      return;
    }
    _recordPreviousToolIfDifferent(_ToolSelectionSnapshot.text);
    final hadActive = _activeStrokeId != null ||
        _activeLassoLoop.isNotEmpty ||
        _activeEraserCursor != null ||
        isDrawingTape;
    _clearActiveStrokeState();
    _clearEraseDragState(rollback: true);
    _clearLassoDragState();
    _clearTapeDragState();
    final hadSelection = _lassoSelection != null;
    _lassoSelection = null;
    _lassoSessionId = null;
    _isLassoMode = false;
    _isTapeMode = false;
    _isTextMode = true;
    _selectedImageId = null;
    _selectedElementGroupId = null;
    _selectedElementPageId = null;
    if (_isPanMode) {
      _isPanMode = false;
    }
    if (hadActive || hadSelection) {
      _bumpActiveStroke();
    }
    notifyListeners();
  }

  void selectImage(String? imageId) {
    if (_selectedImageId == imageId &&
        _selectedTextBoxId == null &&
        _selectedElementGroupId == null) {
      return;
    }
    _selectedImageId = imageId;
    if (imageId != null) {
      _selectedTextBoxId = null;
      _selectedElementGroupId = null;
      _selectedElementPageId = null;
    }
    notifyListeners();
  }

  void selectTextBox(String? textBoxId) {
    if (_selectedTextBoxId == textBoxId &&
        _selectedImageId == null &&
        _selectedElementGroupId == null) {
      return;
    }
    _selectedTextBoxId = textBoxId;
    if (textBoxId != null) {
      _selectedImageId = null;
      _selectedElementGroupId = null;
      _selectedElementPageId = null;
    }
    notifyListeners();
  }

  void clearMediaSelections() {
    if (_selectedImageId == null &&
        _selectedTextBoxId == null &&
        _selectedElementGroupId == null) {
      return;
    }
    _selectedImageId = null;
    _selectedTextBoxId = null;
    _selectedElementGroupId = null;
    _selectedElementPageId = null;
    _stickerPreviewDelta = Offset.zero;
    _stickerPreviewToBounds = null;
    notifyListeners();
  }

  List<Stroke> getElementGroupStrokes(String groupId, {int? pageIndex}) {
    final page = _resolveTargetPage(pageIndex);
    if (page == null) {
      return const <Stroke>[];
    }
    final result = <Stroke>[];
    for (final layer in page.layers) {
      if (!layer.visible || layer.locked) {
        continue;
      }
      for (final stroke in layer.strokes) {
        if (stroke.elementGroupId == groupId) {
          result.add(stroke);
        }
      }
    }
    return result;
  }

  List<Stroke> getSelectedElementGroupStrokes() {
    final groupId = _selectedElementGroupId;
    if (groupId == null) {
      return const <Stroke>[];
    }
    final pageIdx = pages.indexWhere((NotePage p) => p.id == _selectedElementPageId);
    return getElementGroupStrokes(
      groupId,
      pageIndex: pageIdx >= 0 ? pageIdx : null,
    );
  }

  Rect? get selectedElementGroupBounds {
    final strokes = getSelectedElementGroupStrokes();
    if (strokes.isEmpty) {
      return null;
    }
    return computeStrokesBounds(strokes);
  }

  String? hitTestElementGroupAt(
    int pageIndex,
    Offset localPosition, {
    double slop = 14.0,
  }) {
    final page = _resolveTargetPage(pageIndex);
    if (page == null) {
      return null;
    }
    final groupStrokes = <String, List<Stroke>>{};
    final groupOrder = <String>[];
    for (final layer in page.layers) {
      if (!layer.visible || layer.locked) {
        continue;
      }
      for (final stroke in layer.strokes) {
        final gid = stroke.elementGroupId;
        if (gid == null || gid.isEmpty) {
          continue;
        }
        final list = groupStrokes.putIfAbsent(gid, () {
          groupOrder.add(gid);
          return <Stroke>[];
        });
        list.add(stroke);
      }
    }
    for (var i = groupOrder.length - 1; i >= 0; i--) {
      final gid = groupOrder[i];
      final strokes = groupStrokes[gid]!;
      for (final s in strokes) {
        if (strokeIntersectsCircle(s, localPosition, slop + s.baseWidth * 0.5)) {
          return gid;
        }
      }
      final bounds = computeStrokesBounds(strokes);
      if (bounds != null && bounds.inflate(slop).contains(localPosition)) {
        return gid;
      }
    }
    return null;
  }

  void selectElementGroup(String? groupId, {int? pageIndex}) {
    if (groupId == null) {
      clearElementGroupSelection();
      return;
    }
    final page = _resolveTargetPage(pageIndex);
    if (page == null) {
      return;
    }
    if (pageIndex != null && pageIndex != _currentPageIndex) {
      _currentPageIndex = pageIndex.clamp(0, math.max(0, pages.length - 1));
      _normalizeActiveLayer();
    }
    _selectedElementGroupId = groupId;
    _selectedElementPageId = page.id;
    _selectedImageId = null;
    _selectedTextBoxId = null;
    _lassoSelection = null;
    _lassoSessionId = null;
    _stickerPreviewDelta = Offset.zero;
    _stickerPreviewToBounds = null;
    _bumpActiveStroke();
    notifyListeners();
  }

  void clearElementGroupSelection() {
    if (_selectedElementGroupId == null && _selectedElementPageId == null) {
      return;
    }
    _selectedElementGroupId = null;
    _selectedElementPageId = null;
    _stickerPreviewDelta = Offset.zero;
    _stickerPreviewToBounds = null;
    _bumpActiveStroke();
    notifyListeners();
  }

  void setStickerDragPreview(Offset delta) {
    if (_selectedElementGroupId == null) {
      return;
    }
    _stickerPreviewDelta = delta;
    _stickerPreviewToBounds = null;
    _bumpActiveStroke();
  }

  void setStickerResizePreview(Rect bounds) {
    if (_selectedElementGroupId == null) {
      return;
    }
    _stickerPreviewDelta = Offset.zero;
    _stickerPreviewToBounds = bounds;
    _bumpActiveStroke();
  }

  void clearStickerDragPreview() {
    if (_stickerPreviewDelta == Offset.zero &&
        _stickerPreviewToBounds == null) {
      return;
    }
    _stickerPreviewDelta = Offset.zero;
    _stickerPreviewToBounds = null;
    _bumpActiveStroke();
  }

  void setActiveTextColorValue(int colorValue) {
    if (_activeTextColorValue == colorValue) {
      return;
    }
    _activeTextColorValue = colorValue;
    notifyListeners();
  }

  void setActiveTextFontSize(double size) {
    final clamped = size
        .clamp(PageTextBox.minFontSize, PageTextBox.maxFontSize)
        .toDouble();
    if (_activeTextFontSize == clamped) {
      return;
    }
    _activeTextFontSize = clamped;
    notifyListeners();
  }

  void setActiveTextBold(bool bold) {
    if (_activeTextBold == bold) {
      return;
    }
    _activeTextBold = bold;
    notifyListeners();
  }

  void setActiveTextItalic(bool italic) {
    if (_activeTextItalic == italic) {
      return;
    }
    _activeTextItalic = italic;
    notifyListeners();
  }

  void setActiveTapeColorValue(int colorValue) {
    if (_activeTapeColorValue == colorValue) {
      return;
    }
    _activeTapeColorValue = colorValue;
    notifyListeners();
  }

  void setActiveTapePattern(TapePattern pattern) {
    if (_activeTapePattern == pattern) {
      return;
    }
    _activeTapePattern = pattern;
    notifyListeners();
  }

  void setStudyMode(bool enabled) {
    if (_isStudyMode == enabled) {
      return;
    }
    _isStudyMode = enabled;
    if (enabled && isDrawingTape) {
      _clearTapeDragState();
      _bumpActiveStroke();
    }
    notifyListeners();
  }

  void toggleStudyMode() {
    setStudyMode(!_isStudyMode);
  }

  void applyBrushPreset(BrushPreset preset) {
    final hadActive = _activeStrokeId != null ||
        _activeLassoLoop.isNotEmpty ||
        _activeEraserCursor != null ||
        isDrawingTape;
    _clearActiveStrokeState();
    _clearEraseDragState(rollback: true);
    _clearLassoDragState();
    _clearTapeDragState();
    final hadSelection = _lassoSelection != null;
    _lassoSelection = null;
    _lassoSessionId = null;
    _isLassoMode = false;
    _isTapeMode = false;
    _isTextMode = false;
    _selectedImageId = null;
    _selectedTextBoxId = null;
    _isPanMode = false;

    final nextTool = preset.toolType == StrokeToolType.highlighter
        ? StrokeToolType.highlighter
        : StrokeToolType.pen;
    _recordPreviousToolIfDifferent(
      nextTool == StrokeToolType.highlighter
          ? _ToolSelectionSnapshot.highlighter
          : _ToolSelectionSnapshot.pen,
    );
    _activeTool = nextTool;
    _activeColorValue = preset.colorValue;
    _activeBrushPresetId = preset.id;
    _activePresetOverride = preset;

    if (nextTool == StrokeToolType.highlighter) {
      _highlighterWidth = preset.baseWidth.clamp(1.0, 40.0).toDouble();
      _highlighterOpacity = preset.opacity.clamp(0.15, 0.65).toDouble();
    } else {
      _penWidth = preset.baseWidth.clamp(1.0, 40.0).toDouble();
      _activePenProfile = preset.brushProfile == BrushProfile.highlighter
          ? BrushProfile.ballpoint
          : preset.brushProfile;
      _customSmoothing = preset.smoothing.clamp(0.0, 1.0).toDouble();
      _customPressureCurve = preset.pressureCurve.clamp(0.3, 2.5).toDouble();
      _customVelocityTaper = preset.velocityTaper.clamp(0.0, 1.0).toDouble();
      _customTiltShading = preset.tiltShading.clamp(0.0, 1.0).toDouble();
      _customStrokePattern = preset.strokePattern;
    }

    if (hadActive || hadSelection) {
      _bumpActiveStroke();
    }
    notifyListeners();
  }

  BrushPreset saveCurrentBrushAsPreset(String name) {
    final cfg = _activeBrushConfig();
    final toolType = _activeTool == StrokeToolType.highlighter
        ? StrokeToolType.highlighter
        : StrokeToolType.pen;
    final preset = _noteflowController.saveBrushPresetFromCurrent(
      name: name,
      toolType: toolType,
      brushProfile: cfg.profile,
      colorValue: _activeColorValue,
      baseWidth: toolType == StrokeToolType.highlighter
          ? _highlighterWidth
          : _penWidth,
      opacity: cfg.opacity,
      smoothing: cfg.smoothing,
      pressureCurve: cfg.pressureCurve,
      velocityTaper: cfg.velocityTaper,
      tiltShading: cfg.tiltShading,
      strokePattern: cfg.pattern,
    );
    _activeBrushPresetId = preset.id;
    _activePresetOverride = preset;
    notifyListeners();
    return preset;
  }

  void setActiveColorValue(int colorValue) {
    if (_isTextMode) {
      setActiveTextColorValue(colorValue);
      return;
    }
    if (_activeColorValue == colorValue) {
      return;
    }
    _activeColorValue = colorValue;
    _activeBrushPresetId = null;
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
    _activeBrushPresetId = null;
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
    _activeBrushPresetId = null;
    _activePresetOverride = null;
    notifyListeners();
  }

  void setCustomSmoothing(double value) {
    final clamped = value.clamp(0.0, 1.0);
    if (_customSmoothing == clamped) {
      return;
    }
    _customSmoothing = clamped;
    _activeBrushPresetId = null;
    _activePresetOverride = null;
    notifyListeners();
  }

  void setCustomPressureCurve(double value) {
    final clamped = value.clamp(0.3, 2.5);
    if (_customPressureCurve == clamped) {
      return;
    }
    _customPressureCurve = clamped;
    _activeBrushPresetId = null;
    _activePresetOverride = null;
    notifyListeners();
  }

  void setCustomVelocityTaper(double value) {
    final clamped = value.clamp(0.0, 1.0);
    if (_customVelocityTaper == clamped) {
      return;
    }
    _customVelocityTaper = clamped;
    _activeBrushPresetId = null;
    _activePresetOverride = null;
    notifyListeners();
  }

  void setCustomTiltShading(double value) {
    final clamped = value.clamp(0.0, 1.0);
    if (_customTiltShading == clamped) {
      return;
    }
    _customTiltShading = clamped;
    _activeBrushPresetId = null;
    _activePresetOverride = null;
    notifyListeners();
  }

  void setCustomStrokePattern(StrokePattern pattern) {
    if (_customStrokePattern == pattern) {
      return;
    }
    _customStrokePattern = pattern;
    _activeBrushPresetId = null;
    _activePresetOverride = null;
    notifyListeners();
  }

  void setHighlighterOpacity(double value) {
    final clamped = value.clamp(0.15, 0.65);
    if (_highlighterOpacity == clamped) {
      return;
    }
    _highlighterOpacity = clamped;
    _activeBrushPresetId = null;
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
    _lassoSessionId = null;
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
          _activeEraserCursor != null ||
          isDrawingTape;
      _clearActiveStrokeState();
      _clearEraseDragState(rollback: true);
      _clearLassoDragState();
      _clearTapeDragState();
      _selectedImageId = null;
      _selectedTextBoxId = null;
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
    if (open) {
      _isOutlineDrawerOpen = false;
    }
    notifyListeners();
  }

  void toggleLayersDrawer() {
    setLayersDrawerOpen(!_isLayersDrawerOpen);
  }

  void setOutlineDrawerOpen(bool open) {
    if (_isOutlineDrawerOpen == open) {
      return;
    }
    _isOutlineDrawerOpen = open;
    if (open) {
      _isLayersDrawerOpen = false;
    }
    notifyListeners();
  }

  void toggleOutlineDrawer() {
    setOutlineDrawerOpen(!_isOutlineDrawerOpen);
  }

  void setStudyTimerOpen(bool open) {
    if (_isStudyTimerOpen == open) {
      return;
    }
    _isStudyTimerOpen = open;
    notifyListeners();
  }

  void toggleStudyTimer() {
    setStudyTimerOpen(!_isStudyTimerOpen);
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
    final override = _activePresetOverride;
    if (_activeTool == StrokeToolType.highlighter) {
      if (override != null &&
          override.toolType == StrokeToolType.highlighter) {
        return (
          profile: BrushProfile.highlighter,
          smoothing: override.smoothing,
          pressureCurve: override.pressureCurve,
          velocityTaper: override.velocityTaper,
          tiltShading: override.tiltShading,
          pattern: override.strokePattern,
          opacity: _highlighterOpacity,
        );
      }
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

    if (override != null &&
        override.toolType == StrokeToolType.pen &&
        override.brushProfile == _activePenProfile) {
      return (
        profile: override.brushProfile,
        smoothing: override.smoothing,
        pressureCurve: override.pressureCurve,
        velocityTaper: override.velocityTaper,
        tiltShading: override.tiltShading,
        pattern: override.strokePattern,
        opacity: override.opacity,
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

    // Active recall: in Study Mode, tapping any tape strip toggles revealed.
    if (_isStudyMode) {
      final hitTape = hitTestTape(localPosition);
      if (hitTape != null) {
        toggleTapeRevealed(hitTape.id);
        return;
      }
    }

    if (_isTapeMode) {
      _tapeDragStart = localPosition;
      _tapeDragCurrent = localPosition;
      _tapeDragPageId = page.id;
      _bumpActiveStroke();
      return;
    }

    if (_isLassoMode) {
      _startLassoPointer(localPosition);
      return;
    }

    if (_activeTool == StrokeToolType.eraser) {
      final hitTape = hitTestTape(localPosition);
      if (hitTape != null) {
        deleteTape(hitTape.id);
        return;
      }
      _isEraserDragging = true;
      _eraseDragChanged = false;
      _eraseDragPageId = page.id;
      _eraseDragInitialLayers = List<NoteLayer>.from(page.layers);
      _eraseDragWorkingPage = page;
      _erasedStrokeIdsInDrag.clear();
      _activeEraserCursor = localPosition;
      _lastEraserPointerPosition = localPosition;
      eraseAt(localPosition, previousPosition: localPosition);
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
    _activeStrokeBuilder = IncrementalStrokeBuilder(
      baseWidth: strokeWidth,
      brushProfile: cfg.profile,
      isHighlighter: _activeTool == StrokeToolType.highlighter,
      smoothing: cfg.smoothing,
      pressureCurve: cfg.pressureCurve,
      velocityTaper: cfg.velocityTaper,
      tiltShading: cfg.tiltShading,
      strokePattern: cfg.pattern,
    )..addPoint(point);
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
    _bumpActiveStroke(pageId: page.id);
  }

  void updateStroke(
    Offset localPosition,
    PointerEvent event, {
    bool bypassPanMode = false,
  }) {
    if (_isPanMode && !bypassPanMode) {
      return;
    }

    if (_isTapeMode) {
      final page = currentPage;
      if (!isDrawingTape || page == null || page.id != _tapeDragPageId) {
        return;
      }
      _tapeDragCurrent = localPosition;
      _bumpActiveStroke();
      return;
    }

    if (_isLassoMode) {
      _updateLassoPointer(localPosition);
      return;
    }

    if (_activeTool == StrokeToolType.eraser) {
      if (!_isEraserDragging) {
        return;
      }
      final previous = _lastEraserPointerPosition ?? localPosition;
      _activeEraserCursor = localPosition;
      _lastEraserPointerPosition = localPosition;
      eraseAt(localPosition, previousPosition: previous);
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
      _bumpActiveStroke(pageId: targetPageId);
      return;
    }

    final accepted = _activeStrokeBuilder?.addPoint(point) ?? true;
    final anchor = _holdAnchor;
    if (_holdToShapeEnabled &&
        (anchor == null ||
            (localPosition - anchor).distance * zoomScale >
                holdToShapeMoveRadius)) {
      _scheduleHoldTimer(localPosition);
    }
    if (!accepted) {
      return;
    }
    _activePoints.add(point);
    _bumpActiveStroke(pageId: targetPageId);
  }

  void endStroke({Offset? localPosition, PointerEvent? event}) {
    if (_isTapeMode || isDrawingTape) {
      final start = _tapeDragStart;
      final end = _tapeDragCurrent;
      final targetPageId = _tapeDragPageId;
      _clearTapeDragState();
      _bumpActiveStroke();

      if (start == null || end == null || targetPageId == null) {
        return;
      }
      final page = currentPage;
      if (page == null || page.id != targetPageId) {
        return;
      }
      if ((end - start).distance < 8.0) {
        return;
      }
      final tape = _buildTapeFromDrag(
        id: _uuid.v4(),
        start: start,
        end: end,
        colorValue: _activeTapeColorValue,
        pattern: _activeTapePattern,
      );
      addTape(tape);
      return;
    }

    if (_isLassoMode) {
      _endLassoPointer();
      return;
    }

    if (_activeTool == StrokeToolType.eraser) {
      if (localPosition != null &&
          _isEraserDragging &&
          _lastEraserPointerPosition != null &&
          (localPosition - _lastEraserPointerPosition!).distance > 1e-4) {
        eraseAt(localPosition, previousPosition: _lastEraserPointerPosition);
      }
      final workingPage = _eraseDragWorkingPage;
      final initialLayers = _eraseDragInitialLayers;
      final didChange = _eraseDragChanged;
      final dragPageId = _eraseDragPageId;
      _clearEraseDragState();
      _bumpActiveStroke(pageId: dragPageId);

      if (didChange &&
          initialLayers != null &&
          workingPage != null &&
          workingPage.id == dragPageId) {
        final history = _historyForPage(workingPage);
        final baselinePage = workingPage.copyWith(layers: initialLayers);
        final cmd = LayerChangeCommand(
          previousLayers: initialLayers,
          nextLayers: workingPage.layers,
          label: 'Erase',
        );
        history.apply(baselinePage, cmd);
        _persistPageUpdate(workingPage);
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
    if (localPosition != null &&
        event != null &&
        snapped == null &&
        _activeStrokeBuilder != null &&
        _activePoints.isNotEmpty) {
      final finalPoint = StrokePoint(
        x: localPosition.dx,
        y: localPosition.dy,
        pressure: event.pressure > 0 ? event.pressure : 0.5,
        tilt: event.tilt,
        timestampMs: event.timeStamp.inMilliseconds,
      );
      if (_activeStrokeBuilder!.addPoint(finalPoint)) {
        _activePoints.add(finalPoint);
      }
    }
    final rawCopy = _activePoints.isEmpty
        ? const <StrokePoint>[]
        : List<StrokePoint>.unmodifiable(_activePoints);

    _clearActiveStrokeState();
    _bumpActiveStroke(pageId: targetPageId);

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
        isDrawingTape ||
        isTransformingSelection;
    _clearActiveStrokeState();
    _clearEraseDragState(rollback: true);
    _clearLassoDragState();
    _clearTapeDragState();
    if (hadInProgress) {
      _bumpActiveStroke();
    }
  }

  List<NoteLayer> _erasableLayers(NotePage page) {
    NoteLayer? targetActive;
    for (final layer in page.layers) {
      if (layer.id == _activeLayerId) {
        targetActive = layer;
        break;
      }
    }
    if (targetActive != null &&
        targetActive.visible &&
        !targetActive.locked) {
      return <NoteLayer>[targetActive];
    }
    // Fall back to other visible unlocked layers when the active layer is locked/hidden.
    return page.layers
        .where((NoteLayer l) => l.visible && !l.locked)
        .toList();
  }

  Rect _cachedStrokeBounds(Stroke stroke) {
    var bounds = _strokeBoundsCache[stroke];
    if (bounds == null) {
      bounds = computeStrokePaddedBounds(stroke);
      _strokeBoundsCache[stroke] = bounds;
    }
    return bounds;
  }

  bool eraseAt(Offset localPosition, {Offset? previousPosition}) {
    if (_isPanMode) {
      return false;
    }
    final batching = _isEraserDragging;
    final page = batching ? (_eraseDragWorkingPage ?? currentPage) : currentPage;
    if (page == null) {
      return false;
    }

    final candidateLayers = _erasableLayers(page);
    if (candidateLayers.isEmpty) {
      return false;
    }

    final capStart = previousPosition ?? localPosition;
    var workingPage = page;
    var erasedAny = false;
    final history = _historyForPage(page);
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
          if (!boundsTouchCapsule(
            _cachedStrokeBounds(stroke),
            capStart,
            localPosition,
            tolerance,
          )) {
            keptStrokes.add(stroke);
            continue;
          }
          if (strokeIntersectsCapsule(stroke, capStart, localPosition, tolerance)) {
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
          if (!boundsTouchCapsule(
            _cachedStrokeBounds(stroke),
            capStart,
            localPosition,
            _eraserRadius,
          )) {
            nextStrokes.add(stroke);
            continue;
          }
          final split = splitStrokeByCapsule(
            stroke,
            capStart,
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
      _eraseDragWorkingPage = workingPage.copyWith(layers: updatedLayers);
      _bumpCommittedPage(workingPage.id);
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
    _lassoSessionId = null;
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
    if (page == null || isTapOnlyLassoLoop(loop)) {
      _lassoSelection = null;
      _lassoSessionId = null;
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

    final selectedTextBoxIds = <String>{};
    final selectedTextBoxes = <PageTextBox>[];
    for (final box in page.textBoxes) {
      if (textBoxMatchesLasso(box, loop)) {
        selectedTextBoxIds.add(box.id);
        selectedTextBoxes.add(box);
      }
    }

    if (selectedIds.isEmpty && selectedTextBoxIds.isEmpty) {
      _lassoSelection = null;
      _lassoSessionId = null;
      return;
    }

    final bounds = computeLassoSelectionBounds(
      strokes: selectedStrokes,
      textBoxes: selectedTextBoxes,
    );
    if (bounds == null) {
      _lassoSelection = null;
      _lassoSessionId = null;
      return;
    }

    _lassoSessionId = _uuid.v4();
    _lassoSelection = LassoSelection(
      strokeIds: selectedIds,
      strokeLayerIds: selectedLayerMap,
      textBoxIds: selectedTextBoxIds,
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
    String? coalescePrefix,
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

    final transformedBoxes = <PageTextBox>[];
    final nextTextBoxes = page.textBoxes.map((PageTextBox box) {
      if (!sel.textBoxIds.contains(box.id)) {
        return box;
      }
      changed = true;
      final updated = transformTextBox(
        box,
        delta: delta,
        fromBounds: fromBounds,
        toBounds: toBounds,
      );
      transformedBoxes.add(updated);
      return updated;
    }).toList();

    if (!changed) {
      return false;
    }

    final coalesceKey =
        (coalescePrefix != null && _lassoSessionId != null)
            ? '$coalescePrefix:${page.id}:$_lassoSessionId'
            : null;
    final nextPage = _historyForPage(page).apply(
      page,
      LassoSelectionChangeCommand(
        previousLayers: page.layers,
        nextLayers: nextLayers,
        previousTextBoxes: page.textBoxes,
        nextTextBoxes: nextTextBoxes,
        label: label,
        coalesceKey: coalesceKey,
      ),
    );
    if (!identical(nextPage, page)) {
      _persistPageUpdate(nextPage);
    }

    final nextBounds = computeLassoSelectionBounds(
          strokes: transformedStrokes,
          textBoxes: transformedBoxes,
        ) ??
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
    return _applySelectionTransform(
      delta: delta,
      label: 'Move selection',
      coalescePrefix: 'move',
    );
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
      coalescePrefix: 'resize',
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

    final nextTextBoxes = page.textBoxes.map((PageTextBox box) {
      if (!sel.textBoxIds.contains(box.id) || box.colorValue == colorValue) {
        return box;
      }
      changed = true;
      return box.copyWith(colorValue: colorValue);
    }).toList();

    if (!changed) {
      return false;
    }

    final nextPage = _historyForPage(page).apply(
      page,
      LassoSelectionChangeCommand(
        previousLayers: page.layers,
        nextLayers: nextLayers,
        previousTextBoxes: page.textBoxes,
        nextTextBoxes: nextTextBoxes,
        label: 'Recolor selection',
      ),
    );
    if (!identical(nextPage, page)) {
      _persistPageUpdate(nextPage);
    }
    notifyListeners();
    return true;
  }

  bool copySelection() {
    final sel = _lassoSelection;
    final page = currentPage;
    if (sel == null || sel.isEmpty || page == null) {
      return false;
    }
    final strokes = getSelectedStrokes();
    final textBoxes = getSelectedTextBoxes();
    if (strokes.isEmpty && textBoxes.isEmpty) {
      return false;
    }
    final bounds = computeLassoSelectionBounds(
          strokes: strokes,
          textBoxes: textBoxes,
        ) ??
        sel.bounds;
    _noteflowController.setLassoClipboard(
      LassoClipboardData(
        strokes: strokes,
        textBoxes: textBoxes,
        bounds: bounds,
        sourcePageId: page.id,
      ),
    );
    notifyListeners();
    return true;
  }

  bool pasteLassoClipboard({
    Offset? targetCenter,
    int? pageIndex,
  }) {
    final clipboard = _noteflowController.lassoClipboard;
    final page = _resolveTargetPage(pageIndex);
    if (clipboard == null || clipboard.isEmpty || page == null) {
      return false;
    }

    NoteLayer? targetLayer;
    final active = activeLayer;
    if (active != null && active.visible && !active.locked) {
      targetLayer = active;
    } else {
      for (final candidate in page.layers) {
        if (candidate.visible && !candidate.locked) {
          targetLayer = candidate;
          break;
        }
      }
    }
    if (clipboard.strokes.isNotEmpty && targetLayer == null) {
      return false;
    }

    final logicalSize = page.effectiveLogicalSize;
    final isSamePage = clipboard.sourcePageId == page.id;
    final rawDelta = isSamePage
        ? Offset(
            20.0 * (clipboard.samePagePasteCount + 1),
            20.0 * (clipboard.samePagePasteCount + 1),
          )
        : (targetCenter ??
                Offset(logicalSize.width * 0.5, logicalSize.height * 0.5)) -
            clipboard.bounds.center;

    final minDx = 8.0 - clipboard.bounds.left;
    final maxDx = math.max(
      minDx,
      logicalSize.width - 8.0 - clipboard.bounds.right,
    );
    final minDy = 8.0 - clipboard.bounds.top;
    final maxDy = math.max(
      minDy,
      logicalSize.height - 8.0 - clipboard.bounds.bottom,
    );
    final delta = Offset(
      rawDelta.dx.clamp(minDx, maxDx).toDouble(),
      rawDelta.dy.clamp(minDy, maxDy).toDouble(),
    );

    final groupRemap = <String, String>{};
    final pastedStrokes = <Stroke>[];
    final pastedStrokeIds = <String>{};
    final pastedLayerMap = <String, String>{};
    for (final stroke in clipboard.strokes) {
      String? nextGroupId = stroke.elementGroupId;
      if (nextGroupId != null && nextGroupId.isNotEmpty) {
        nextGroupId = groupRemap.putIfAbsent(nextGroupId, _uuid.v4);
      }
      final cloned = transformStroke(stroke, delta: delta).copyWith(
        id: _uuid.v4(),
        elementGroupId: nextGroupId,
      );
      pastedStrokes.add(cloned);
      pastedStrokeIds.add(cloned.id);
      if (targetLayer != null) {
        pastedLayerMap[cloned.id] = targetLayer.id;
      }
    }

    final pastedBoxes = <PageTextBox>[];
    final pastedBoxIds = <String>{};
    for (final box in clipboard.textBoxes) {
      final cloned = transformTextBox(box, delta: delta).copyWith(
        id: _uuid.v4(),
      );
      pastedBoxes.add(cloned);
      pastedBoxIds.add(cloned.id);
    }

    if (pastedStrokes.isEmpty && pastedBoxes.isEmpty) {
      return false;
    }

    final nextLayers = (pastedStrokes.isEmpty || targetLayer == null)
        ? page.layers
        : page.layers.map((NoteLayer layer) {
            if (layer.id != targetLayer!.id) {
              return layer;
            }
            return layer.copyWith(
              strokes: <Stroke>[...layer.strokes, ...pastedStrokes],
            );
          }).toList();
    final nextTextBoxes = pastedBoxes.isEmpty
        ? page.textBoxes
        : <PageTextBox>[...page.textBoxes, ...pastedBoxes];

    final nextPage = _historyForPage(page).apply(
      page,
      LassoSelectionChangeCommand(
        previousLayers: page.layers,
        nextLayers: nextLayers,
        previousTextBoxes: page.textBoxes,
        nextTextBoxes: nextTextBoxes,
        label: 'Paste selection',
      ),
    );
    if (!identical(nextPage, page)) {
      _persistPageUpdate(nextPage);
    }

    if (isSamePage) {
      _noteflowController.incrementLassoClipboardSamePagePaste();
    }

    _clearActiveStrokeState();
    _clearEraseDragState(rollback: true);
    _clearLassoDragState();
    _clearTapeDragState();
    _isPanMode = false;
    _isTapeMode = false;
    _isTextMode = false;
    _isLassoMode = true;
    _selectedImageId = null;
    _selectedTextBoxId = null;
    _selectedElementGroupId = null;
    _selectedElementPageId = null;
    if (targetLayer != null) {
      _activeLayerId = targetLayer.id;
    }

    final pastedBounds = computeLassoSelectionBounds(
          strokes: pastedStrokes,
          textBoxes: pastedBoxes,
        ) ??
        clipboard.bounds.shift(delta);

    _lassoSessionId = _uuid.v4();
    _lassoSelection = LassoSelection(
      strokeIds: pastedStrokeIds,
      strokeLayerIds: pastedLayerMap,
      textBoxIds: pastedBoxIds,
      bounds: pastedBounds,
      loopPoints: <Offset>[
        pastedBounds.topLeft,
        pastedBounds.topRight,
        pastedBounds.bottomRight,
        pastedBounds.bottomLeft,
      ],
    );
    _bumpActiveStroke(pageId: nextPage.id);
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
    final groupRemap = <String, String>{};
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
        String? nextGroupId = stroke.elementGroupId;
        if (nextGroupId != null && nextGroupId.isNotEmpty) {
          nextGroupId = groupRemap.putIfAbsent(nextGroupId, _uuid.v4);
        }
        final cloned = transformStroke(stroke, delta: offset).copyWith(
          id: _uuid.v4(),
          elementGroupId: nextGroupId,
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

    final newBoxIds = <String>{};
    final newBoxes = <PageTextBox>[];
    for (final box in page.textBoxes) {
      if (!sel.textBoxIds.contains(box.id)) {
        continue;
      }
      final cloned = transformTextBox(box, delta: offset).copyWith(
        id: _uuid.v4(),
      );
      newBoxes.add(cloned);
      newBoxIds.add(cloned.id);
      changed = true;
    }

    if (!changed) {
      return false;
    }

    final nextTextBoxes = newBoxes.isEmpty
        ? page.textBoxes
        : <PageTextBox>[...page.textBoxes, ...newBoxes];

    final nextPage = _historyForPage(page).apply(
      page,
      LassoSelectionChangeCommand(
        previousLayers: page.layers,
        nextLayers: nextLayers,
        previousTextBoxes: page.textBoxes,
        nextTextBoxes: nextTextBoxes,
        label: 'Duplicate selection',
      ),
    );
    if (!identical(nextPage, page)) {
      _persistPageUpdate(nextPage);
    }

    final nextBounds = computeLassoSelectionBounds(
          strokes: newStrokes,
          textBoxes: newBoxes,
        ) ??
        sel.bounds.shift(offset);
    final nextLoop = <Offset>[
      for (final pt in sel.loopPoints) pt + offset,
    ];
    _lassoSessionId = _uuid.v4();
    _lassoSelection = LassoSelection(
      strokeIds: newIds,
      strokeLayerIds: newLayerMap,
      textBoxIds: newBoxIds,
      bounds: nextBounds,
      loopPoints: nextLoop,
    );
    _bumpActiveStroke();
    notifyListeners();
    return true;
  }

  /// Stamps a fresh-ID copy of [element] onto [pageIndex] (or the current page)
  /// centered around [center] (or page center), and auto-selects the stamped
  /// strokes with Lasso so the user can immediately drag or scale them.
  bool stampSavedElement(
    SavedElement element, {
    Offset? center,
    int? pageIndex,
  }) {
    final page = _resolveTargetPage(pageIndex);
    if (page == null) {
      return false;
    }
    NoteLayer? targetLayer;
    final active = activeLayer;
    if (active != null && active.visible && !active.locked) {
      targetLayer = active;
    } else {
      for (final candidate in page.layers) {
        if (candidate.visible && !candidate.locked) {
          targetLayer = candidate;
          break;
        }
      }
    }
    if (targetLayer == null) {
      return false;
    }

    final logicalSize = page.effectiveLogicalSize;
    final targetCenter = center ??
        Offset(logicalSize.width * 0.5, logicalSize.height * 0.5);
    final rawOriginX = targetCenter.dx - element.width * 0.5;
    final rawOriginY = targetCenter.dy - element.height * 0.5;
    final maxOriginX = math.max(0.0, logicalSize.width - element.width);
    final maxOriginY = math.max(0.0, logicalSize.height - element.height);
    final originX = rawOriginX.clamp(0.0, maxOriginX).toDouble();
    final originY = rawOriginY.clamp(0.0, maxOriginY).toDouble();
    final delta = Offset(originX, originY);

    final groupId = _uuid.v4();
    final stampedStrokes = <Stroke>[];
    for (final stroke in element.strokes) {
      final cloned = transformStroke(stroke, delta: delta).copyWith(
        id: _uuid.v4(),
        elementGroupId: groupId,
      );
      stampedStrokes.add(cloned);
    }

    final stampedBoxes = <PageTextBox>[
      for (final box in element.textBoxes)
        box.copyWith(
          id: _uuid.v4(),
          x: box.x + delta.dx,
          y: box.y + delta.dy,
        ),
    ];

    if (stampedStrokes.isEmpty && stampedBoxes.isEmpty) {
      return false;
    }

    final nextPage = _historyForPage(page).apply(
      page,
      StampElementCommand(
        layerId: targetLayer.id,
        addedStrokes: stampedStrokes,
        addedTextBoxes: stampedBoxes,
        label: 'Stamp ${element.name}',
      ),
    );
    if (!identical(nextPage, page)) {
      _persistPageUpdate(nextPage);
    }

    _clearActiveStrokeState();
    _clearEraseDragState(rollback: true);
    _clearLassoDragState();
    _clearTapeDragState();
    _isPanMode = false;
    _isLassoMode = false;
    _lassoSelection = null;
    _lassoSessionId = null;
    _isTapeMode = false;
    _isTextMode = false;
    _selectedImageId = null;
    _selectedTextBoxId = null;
    _activeLayerId = targetLayer.id;

    if (stampedStrokes.isNotEmpty) {
      _selectedElementGroupId = groupId;
      _selectedElementPageId = nextPage.id;
      _stampPulseRevision++;
    } else {
      _selectedElementGroupId = null;
      _selectedElementPageId = null;
    }
    _stickerPreviewDelta = Offset.zero;
    _stickerPreviewToBounds = null;

    _bumpActiveStroke();
    notifyListeners();
    return true;
  }

  bool _applyElementGroupTransform({
    required Offset delta,
    Rect? fromBounds,
    Rect? toBounds,
    required String label,
  }) {
    final groupId = _selectedElementGroupId;
    if (groupId == null) {
      return false;
    }
    final pageIdx = pages.indexWhere((NotePage p) => p.id == _selectedElementPageId);
    final page = _resolveTargetPage(pageIdx >= 0 ? pageIdx : null);
    if (page == null) {
      return false;
    }
    var changed = false;
    final nextLayers = page.layers.map((NoteLayer layer) {
      if (layer.locked || !layer.visible) {
        return layer;
      }
      var layerChanged = false;
      final nextStrokes = layer.strokes.map((Stroke stroke) {
        if (stroke.elementGroupId != groupId) {
          return stroke;
        }
        layerChanged = true;
        changed = true;
        return transformStroke(
          stroke,
          delta: delta,
          fromBounds: fromBounds,
          toBounds: toBounds,
        );
      }).toList();
      return layerChanged ? layer.copyWith(strokes: nextStrokes) : layer;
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
    _stickerPreviewDelta = Offset.zero;
    _stickerPreviewToBounds = null;
    _bumpActiveStroke();
    notifyListeners();
    return true;
  }

  bool moveSelectedElementGroupBy(Offset delta) {
    if (delta == Offset.zero) {
      return false;
    }
    return _applyElementGroupTransform(delta: delta, label: 'Move sticker');
  }

  bool scaleSelectedElementGroupToBounds(Rect targetBounds) {
    final fromBounds = selectedElementGroupBounds;
    if (fromBounds == null) {
      return false;
    }
    return _applyElementGroupTransform(
      delta: Offset.zero,
      fromBounds: fromBounds,
      toBounds: targetBounds,
      label: 'Resize sticker',
    );
  }

  bool duplicateSelectedElementGroup({Offset offset = const Offset(20, 20)}) {
    final groupId = _selectedElementGroupId;
    if (groupId == null) {
      return false;
    }
    final pageIdx = pages.indexWhere((NotePage p) => p.id == _selectedElementPageId);
    final page = _resolveTargetPage(pageIdx >= 0 ? pageIdx : null);
    if (page == null) {
      return false;
    }
    final newGroupId = _uuid.v4();
    var changed = false;
    final nextLayers = page.layers.map((NoteLayer layer) {
      if (layer.locked || !layer.visible) {
        return layer;
      }
      final clones = <Stroke>[];
      for (final stroke in layer.strokes) {
        if (stroke.elementGroupId == groupId) {
          clones.add(
            transformStroke(stroke, delta: offset).copyWith(
              id: _uuid.v4(),
              elementGroupId: newGroupId,
            ),
          );
        }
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
        label: 'Duplicate sticker',
      ),
    );
    if (!identical(nextPage, page)) {
      _persistPageUpdate(nextPage);
    }
    _selectedElementGroupId = newGroupId;
    _selectedElementPageId = nextPage.id;
    _stickerPreviewDelta = Offset.zero;
    _stickerPreviewToBounds = null;
    _bumpActiveStroke();
    notifyListeners();
    return true;
  }

  bool deleteSelectedElementGroup() {
    final groupId = _selectedElementGroupId;
    if (groupId == null) {
      return false;
    }
    final pageIdx = pages.indexWhere((NotePage p) => p.id == _selectedElementPageId);
    final page = _resolveTargetPage(pageIdx >= 0 ? pageIdx : null);
    if (page == null) {
      return false;
    }
    var changed = false;
    final nextLayers = page.layers.map((NoteLayer layer) {
      if (layer.locked || !layer.visible) {
        return layer;
      }
      final kept = layer.strokes
          .where((Stroke s) => s.elementGroupId != groupId)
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
        label: 'Delete sticker',
      ),
    );
    if (!identical(nextPage, page)) {
      _persistPageUpdate(nextPage);
    }
    _selectedElementGroupId = null;
    _selectedElementPageId = null;
    _stickerPreviewDelta = Offset.zero;
    _stickerPreviewToBounds = null;
    _bumpActiveStroke();
    notifyListeners();
    return true;
  }

  bool ungroupSelectedElementGroup() {
    final groupId = _selectedElementGroupId;
    if (groupId == null) {
      return false;
    }
    final pageIdx = pages.indexWhere((NotePage p) => p.id == _selectedElementPageId);
    final page = _resolveTargetPage(pageIdx >= 0 ? pageIdx : null);
    if (page == null) {
      return false;
    }
    var changed = false;
    final nextLayers = page.layers.map((NoteLayer layer) {
      if (layer.locked || !layer.visible) {
        return layer;
      }
      var layerChanged = false;
      final nextStrokes = layer.strokes.map((Stroke s) {
        if (s.elementGroupId != groupId) {
          return s;
        }
        layerChanged = true;
        changed = true;
        return s.copyWith(clearElementGroupId: true);
      }).toList();
      return layerChanged ? layer.copyWith(strokes: nextStrokes) : layer;
    }).toList();
    if (!changed) {
      return false;
    }
    final nextPage = _historyForPage(page).apply(
      page,
      LayerChangeCommand(
        previousLayers: page.layers,
        nextLayers: nextLayers,
        label: 'Ungroup sticker',
      ),
    );
    if (!identical(nextPage, page)) {
      _persistPageUpdate(nextPage);
    }
    _selectedElementGroupId = null;
    _selectedElementPageId = null;
    _stickerPreviewDelta = Offset.zero;
    _stickerPreviewToBounds = null;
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

    final nextTextBoxes = page.textBoxes
        .where((PageTextBox box) => !sel.textBoxIds.contains(box.id))
        .toList();
    if (nextTextBoxes.length != page.textBoxes.length) {
      changed = true;
    }

    if (!changed) {
      return false;
    }

    final nextPage = _historyForPage(page).apply(
      page,
      LassoSelectionChangeCommand(
        previousLayers: page.layers,
        nextLayers: nextLayers,
        previousTextBoxes: page.textBoxes,
        nextTextBoxes: nextTextBoxes,
        label: 'Delete selection',
      ),
    );
    if (!identical(nextPage, page)) {
      _persistPageUpdate(nextPage);
    }
    _lassoSelection = null;
    _lassoSessionId = null;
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
    _lassoSessionId = null;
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
    _lassoSessionId = null;
    _normalizeActiveLayer();
    _reconcileSelection();
    _bumpActiveStroke();
    notifyListeners();
  }

  void addLayer({String? name}) {
    if (_isEraserDragging) {
      cancelStroke();
    }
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
    if (_isEraserDragging) {
      cancelStroke();
    }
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
    if (_isEraserDragging) {
      cancelStroke();
    }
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
    _lassoSessionId = null;

    final base = nb.pages.isNotEmpty ? nb.pages.last : currentPage;
    final newPage = _newBlankPage(index: nb.pages.length, templateSource: base);

    final updatedPages = <NotePage>[...nb.pages, newPage];
    _applyPageListChange(
      updatedPages,
      nextCurrentIndex: updatedPages.length - 1,
      recordUndo: true,
    );
    pageJumpRequestRevision.value++;
  }

  NotePage _newBlankPage({required int index, NotePage? templateSource}) {
    final inheritedPaperColor = templateSource?.paperColorValue;
    final persistedPaperColor =
        (inheritedPaperColor != null &&
                inheritedPaperColor != kThemePaperColorSentinel)
            ? inheritedPaperColor
            : resolvePagePaperColor(
                NotePage(id: '', index: index),
                _noteflowController.activeBrightness,
                themeTokens: _noteflowController.activeThemeTokens,
              ).toARGB32();
    return NotePage(
      id: _uuid.v4(),
      index: index,
      canvasMode: templateSource?.canvasMode ?? CanvasMode.fixedPage,
      pageSize: templateSource?.pageSize ?? PageSize.a4,
      template: templateSource?.template ?? PaperTemplate.dotted,
      templateSpacing: templateSource?.templateSpacing,
      templateLineOpacity: templateSource?.templateLineOpacity ?? 1.0,
      templateLineColorValue: templateSource?.templateLineColorValue,
      showMarginLine: templateSource?.showMarginLine ?? true,
      paperColorValue: persistedPaperColor,
      customWidth: templateSource?.customWidth,
      customHeight: templateSource?.customHeight,
      layers: <NoteLayer>[
        NoteLayer(
          id: _uuid.v4(),
          name: 'Layer 1',
        ),
      ],
    );
  }

  NotePage _clonePageWithFreshIds(NotePage source, {required int index}) {
    final clonedLayers = <NoteLayer>[
      for (final layer in source.layers)
        layer.copyWith(
          id: _uuid.v4(),
          strokes: <Stroke>[
            for (final stroke in layer.strokes)
              stroke.copyWith(id: _uuid.v4()),
          ],
        ),
    ];
    final clonedTapes = <StudyTape>[
      for (final tape in source.tapes) tape.copyWith(id: _uuid.v4()),
    ];
    final clonedImages = <PageImage>[
      for (final image in source.images) image.copyWith(id: _uuid.v4()),
    ];
    final clonedTextBoxes = <PageTextBox>[
      for (final box in source.textBoxes) box.copyWith(id: _uuid.v4()),
    ];
    return source.copyWith(
      id: _uuid.v4(),
      index: index,
      layers: clonedLayers,
      tapes: clonedTapes,
      images: clonedImages,
      textBoxes: clonedTextBoxes,
    );
  }

  bool get canUndoPageList => _pageListUndoStack.isNotEmpty;
  bool get canRedoPageList => _pageListRedoStack.isNotEmpty;
  bool get hasCopiedPages => _copiedPages.isNotEmpty;
  int get copiedPageCount => _copiedPages.length;

  void _applyPageListChange(
    List<NotePage> nextPages, {
    required int nextCurrentIndex,
    bool recordUndo = true,
  }) {
    final nb = notebook;
    if (nb == null || nextPages.isEmpty) {
      return;
    }
    if (recordUndo) {
      _pageListUndoStack.add((
        pages: List<NotePage>.unmodifiable(nb.pages),
        currentIndex: currentPageIndex,
      ));
      _pageListRedoStack.clear();
    }
    final reindexed = <NotePage>[
      for (var i = 0; i < nextPages.length; i++) nextPages[i].copyWith(index: i),
    ];
    _noteflowController.updateNotebook(nb.copyWith(pages: reindexed));
    _currentPageIndex = nextCurrentIndex.clamp(0, reindexed.length - 1);
    _normalizeActiveLayer();
    notifyListeners();
  }

  void undoPageList() {
    final nb = notebook;
    if (nb == null || _pageListUndoStack.isEmpty) {
      return;
    }
    cancelStroke();
    _lassoSelection = null;
    _lassoSessionId = null;
    _pageListRedoStack.add((
      pages: List<NotePage>.unmodifiable(nb.pages),
      currentIndex: currentPageIndex,
    ));
    final previous = _pageListUndoStack.removeLast();
    _applyPageListChange(
      previous.pages,
      nextCurrentIndex: previous.currentIndex,
      recordUndo: false,
    );
  }

  void redoPageList() {
    final nb = notebook;
    if (nb == null || _pageListRedoStack.isEmpty) {
      return;
    }
    cancelStroke();
    _lassoSelection = null;
    _lassoSessionId = null;
    _pageListUndoStack.add((
      pages: List<NotePage>.unmodifiable(nb.pages),
      currentIndex: currentPageIndex,
    ));
    final next = _pageListRedoStack.removeLast();
    _applyPageListChange(
      next.pages,
      nextCurrentIndex: next.currentIndex,
      recordUndo: false,
    );
  }

  int insertBlankPageAfter(int afterIndex) {
    final nb = notebook;
    if (nb == null) {
      return -1;
    }
    cancelStroke();
    _lassoSelection = null;
    _lassoSessionId = null;
    final safeAfter = afterIndex.clamp(-1, nb.pages.length - 1);
    final insertAt = safeAfter + 1;
    final templateSource = safeAfter >= 0
        ? nb.pages[safeAfter]
        : (nb.pages.isNotEmpty ? nb.pages.last : null);
    final newPage = _newBlankPage(
      index: insertAt,
      templateSource: templateSource,
    );
    final merged = <NotePage>[
      ...nb.pages.sublist(0, insertAt),
      newPage,
      ...nb.pages.sublist(insertAt),
    ];
    _applyPageListChange(merged, nextCurrentIndex: insertAt);
    pageJumpRequestRevision.value++;
    return insertAt;
  }

  void copyPages(Iterable<int> indices) {
    final pageList = pages;
    final sorted = indices
        .where((int i) => i >= 0 && i < pageList.length)
        .toSet()
        .toList()
      ..sort();
    if (sorted.isEmpty) {
      return;
    }
    _copiedPages = List<NotePage>.unmodifiable(<NotePage>[
      for (final idx in sorted) pageList[idx],
    ]);
    notifyListeners();
  }

  bool cutPages(Iterable<int> indices) {
    final pageList = pages;
    final sorted = indices
        .where((int i) => i >= 0 && i < pageList.length)
        .toSet()
        .toList()
      ..sort();
    if (sorted.isEmpty || pageList.length - sorted.length < 1) {
      return false;
    }
    _copiedPages = List<NotePage>.unmodifiable(<NotePage>[
      for (final idx in sorted) pageList[idx],
    ]);
    return deletePages(sorted);
  }

  int pastePages({int? afterIndex}) {
    final nb = notebook;
    if (nb == null || _copiedPages.isEmpty) {
      return -1;
    }
    cancelStroke();
    _lassoSelection = null;
    _lassoSessionId = null;
    final insertAt = nb.pages.isEmpty
        ? 0
        : ((afterIndex ?? currentPageIndex) + 1).clamp(0, nb.pages.length);
    final clones = <NotePage>[
      for (var i = 0; i < _copiedPages.length; i++)
        _clonePageWithFreshIds(_copiedPages[i], index: insertAt + i),
    ];
    final merged = <NotePage>[
      ...nb.pages.sublist(0, insertAt),
      ...clones,
      ...nb.pages.sublist(insertAt),
    ];
    _applyPageListChange(merged, nextCurrentIndex: insertAt);
    pageJumpRequestRevision.value++;
    return insertAt;
  }

  void rotatePages(Iterable<int> indices, {int quarterTurnsDelta = 1}) {
    final nb = notebook;
    if (nb == null) {
      return;
    }
    final targetSet = indices
        .where((int i) => i >= 0 && i < nb.pages.length)
        .toSet();
    if (targetSet.isEmpty) {
      return;
    }
    final nextPages = <NotePage>[
      for (var i = 0; i < nb.pages.length; i++)
        if (targetSet.contains(i))
          nb.pages[i].copyWith(
            rotationQuarterTurns:
                (nb.pages[i].rotationQuarterTurns + quarterTurnsDelta) % 4,
          )
        else
          nb.pages[i],
    ];
    _applyPageListChange(nextPages, nextCurrentIndex: currentPageIndex);
  }

  bool deletePages(Iterable<int> indices) {
    final nb = notebook;
    if (nb == null) {
      return false;
    }
    final targetSet = indices
        .where((int i) => i >= 0 && i < nb.pages.length)
        .toSet();
    if (targetSet.isEmpty || nb.pages.length - targetSet.length < 1) {
      return false;
    }
    cancelStroke();
    _lassoSelection = null;
    _lassoSessionId = null;
    final remaining = <NotePage>[
      for (var i = 0; i < nb.pages.length; i++)
        if (!targetSet.contains(i)) nb.pages[i],
    ];
    if (remaining.isEmpty) {
      return false;
    }
    final nextIndex = currentPageIndex.clamp(0, remaining.length - 1);
    _applyPageListChange(remaining, nextCurrentIndex: nextIndex);
    return true;
  }

  bool reorderPage(int oldIndex, int newIndex) {
    final nb = notebook;
    if (nb == null ||
        oldIndex < 0 ||
        oldIndex >= nb.pages.length ||
        newIndex < 0 ||
        newIndex >= nb.pages.length ||
        oldIndex == newIndex) {
      return false;
    }
    cancelStroke();
    _lassoSelection = null;
    _lassoSessionId = null;
    final currentId = currentPage?.id;
    final nextPages = List<NotePage>.from(nb.pages);
    final moved = nextPages.removeAt(oldIndex);
    nextPages.insert(newIndex, moved);
    var nextCurrent = currentPageIndex;
    if (currentId != null) {
      final found = nextPages.indexWhere((NotePage p) => p.id == currentId);
      if (found >= 0) {
        nextCurrent = found;
      }
    }
    _applyPageListChange(nextPages, nextCurrentIndex: nextCurrent);
    return true;
  }

  void setPageTag(
    int pageIndex, {
    required bool bookmarked,
    String? label,
  }) {
    final pageList = pages;
    if (pageIndex < 0 || pageIndex >= pageList.length) {
      return;
    }
    final page = pageList[pageIndex];
    final trimmed = label?.trim();
    final normalized = (trimmed == null || trimmed.isEmpty) ? null : trimmed;
    final updated = normalized == null
        ? page.copyWith(bookmarked: bookmarked, clearBookmarkLabel: true)
        : page.copyWith(bookmarked: bookmarked, bookmarkLabel: normalized);
    if (updated == page) {
      return;
    }
    _persistPageUpdate(updated);
    notifyListeners();
  }

  Notebook? extractPagesToNotebook(Iterable<int> indices, {String? title}) {
    final nb = notebook;
    if (nb == null) {
      return null;
    }
    final sorted = indices
        .where((int i) => i >= 0 && i < nb.pages.length)
        .toSet()
        .toList()
      ..sort();
    if (sorted.isEmpty) {
      return null;
    }
    final extractedPages = <NotePage>[
      for (var i = 0; i < sorted.length; i++)
        _clonePageWithFreshIds(nb.pages[sorted[i]], index: i),
    ];
    return _noteflowController.createExtractedNotebook(
      title: title ?? '${nb.title} (Extract)',
      pages: extractedPages,
      folderId: nb.folderId,
      tags: nb.tags,
      coverColorValue: nb.coverColorValue,
      coverStyle: nb.coverStyle,
    );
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
    _lassoSessionId = null;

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
    pageJumpRequestRevision.value++;
    notifyListeners();
    return insertAt;
  }

  void setCurrentPageIndexFromScroll(int index) {
    final pageList = pages;
    if (index < 0 || index >= pageList.length || index == _currentPageIndex) {
      return;
    }
    if (!isDrawingLassoLoop && !isTransformingSelection) {
      _lassoSelection = null;
      _lassoSessionId = null;
    }
    _currentPageIndex = index;
    _normalizeActiveLayer();
    notifyListeners();
  }

  void selectPageForStroke(int index) {
    final pageList = pages;
    if (index < 0 || index >= pageList.length || index == _currentPageIndex) {
      return;
    }
    _lassoSelection = null;
    _lassoSessionId = null;
    _currentPageIndex = index;
    _normalizeActiveLayer();
    notifyListeners();
  }

  void selectPage(int index) {
    final pageList = pages;
    if (index < 0 || index >= pageList.length) {
      return;
    }
    cancelStroke();
    _lassoSelection = null;
    _lassoSessionId = null;
    _currentPageIndex = index;
    _normalizeActiveLayer();
    pageJumpRequestRevision.value++;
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

  /// Updates paper styling, canvas mode, or page size on the current page
  /// without touching strokes, layers, tapes, PDF links, or bookmarks.
  void updateCurrentPagePaper({
    PaperTemplate? template,
    double? templateSpacing,
    bool clearTemplateSpacing = false,
    double? templateLineOpacity,
    int? templateLineColorValue,
    bool clearTemplateLineColor = false,
    bool? showMarginLine,
    int? paperColorValue,
    CanvasMode? canvasMode,
    PageSize? pageSize,
    double? customWidth,
    double? customHeight,
    bool clearCustomSize = false,
  }) {
    final page = currentPage;
    if (page == null) {
      return;
    }
    final next = page.copyWith(
      template: template,
      templateSpacing: templateSpacing,
      clearTemplateSpacing: clearTemplateSpacing,
      templateLineOpacity: templateLineOpacity?.clamp(0.1, 1.0).toDouble(),
      templateLineColorValue: templateLineColorValue,
      clearTemplateLineColor: clearTemplateLineColor,
      showMarginLine: showMarginLine,
      paperColorValue: paperColorValue,
      canvasMode: canvasMode,
      pageSize: pageSize,
      customWidth: customWidth,
      customHeight: customHeight,
      clearCustomSize: clearCustomSize,
    );
    if (next == page) {
      return;
    }
    _persistPageUpdate(next);
    notifyListeners();
  }

  // --- Study Tape operations (undoable via TapeChangeCommand) ---

  StudyTape? hitTestTape(Offset localPosition, {double slop = 4.0}) {
    final page = currentPage;
    if (page == null || page.tapes.isEmpty) {
      return null;
    }
    for (var i = page.tapes.length - 1; i >= 0; i--) {
      final tape = page.tapes[i];
      if (tape.contains(localPosition, slop: slop)) {
        return tape;
      }
    }
    return null;
  }

  void addTape(StudyTape tape) {
    final page = currentPage;
    if (page == null || page.tapes.any((StudyTape t) => t.id == tape.id)) {
      return;
    }
    final nextTapes = <StudyTape>[...page.tapes, tape];
    final nextPage = _historyForPage(page).apply(
      page,
      TapeChangeCommand(
        previousTapes: page.tapes,
        nextTapes: nextTapes,
        label: 'Add tape',
      ),
    );
    if (!identical(nextPage, page)) {
      _persistPageUpdate(nextPage);
    }
    notifyListeners();
  }

  bool toggleTapeRevealed(String tapeId) {
    final page = currentPage;
    if (page == null) {
      return false;
    }
    var changed = false;
    final nextTapes = page.tapes.map((StudyTape tape) {
      if (tape.id != tapeId) {
        return tape;
      }
      changed = true;
      return tape.copyWith(revealed: !tape.revealed);
    }).toList();
    if (!changed) {
      return false;
    }
    final nextPage = _historyForPage(page).apply(
      page,
      TapeChangeCommand(
        previousTapes: page.tapes,
        nextTapes: nextTapes,
        label: 'Toggle tape',
      ),
    );
    if (!identical(nextPage, page)) {
      _persistPageUpdate(nextPage);
    }
    notifyListeners();
    return true;
  }

  bool deleteTape(String tapeId) {
    final page = currentPage;
    if (page == null) {
      return false;
    }
    final nextTapes =
        page.tapes.where((StudyTape t) => t.id != tapeId).toList();
    if (nextTapes.length == page.tapes.length) {
      return false;
    }
    final nextPage = _historyForPage(page).apply(
      page,
      TapeChangeCommand(
        previousTapes: page.tapes,
        nextTapes: nextTapes,
        label: 'Delete tape',
      ),
    );
    if (!identical(nextPage, page)) {
      _persistPageUpdate(nextPage);
    }
    notifyListeners();
    return true;
  }

  bool revealAllTapes() {
    final page = currentPage;
    if (page == null || page.tapes.isEmpty) {
      return false;
    }
    if (page.tapes.every((StudyTape t) => t.revealed)) {
      return false;
    }
    final nextTapes =
        page.tapes.map((StudyTape t) => t.copyWith(revealed: true)).toList();
    final nextPage = _historyForPage(page).apply(
      page,
      TapeChangeCommand(
        previousTapes: page.tapes,
        nextTapes: nextTapes,
        label: 'Reveal all tapes',
      ),
    );
    if (!identical(nextPage, page)) {
      _persistPageUpdate(nextPage);
    }
    notifyListeners();
    return true;
  }

  bool hideAllTapes() {
    final page = currentPage;
    if (page == null || page.tapes.isEmpty) {
      return false;
    }
    if (page.tapes.every((StudyTape t) => !t.revealed)) {
      return false;
    }
    final nextTapes =
        page.tapes.map((StudyTape t) => t.copyWith(revealed: false)).toList();
    final nextPage = _historyForPage(page).apply(
      page,
      TapeChangeCommand(
        previousTapes: page.tapes,
        nextTapes: nextTapes,
        label: 'Hide all tapes',
      ),
    );
    if (!identical(nextPage, page)) {
      _persistPageUpdate(nextPage);
    }
    notifyListeners();
    return true;
  }

  bool clearAllTapes() {
    final page = currentPage;
    if (page == null || page.tapes.isEmpty) {
      return false;
    }
    final nextPage = _historyForPage(page).apply(
      page,
      TapeChangeCommand(
        previousTapes: page.tapes,
        nextTapes: const <StudyTape>[],
        label: 'Clear tapes',
      ),
    );
    if (!identical(nextPage, page)) {
      _persistPageUpdate(nextPage);
    }
    notifyListeners();
    return true;
  }

  // --- Image & TextBox operations ---

  NotePage? _resolveTargetPage(int? pageIndex) {
    final list = pages;
    if (list.isEmpty) {
      return null;
    }
    final idx = (pageIndex ?? currentPageIndex).clamp(0, list.length - 1);
    return list[idx];
  }

  PageImage? addPageImage({
    required String imageRefId,
    required double x,
    required double y,
    required double width,
    required double height,
    double cropLeft = 0.0,
    double cropTop = 0.0,
    double cropRight = 1.0,
    double cropBottom = 1.0,
    int? pageIndex,
  }) {
    final page = _resolveTargetPage(pageIndex);
    if (page == null) {
      return null;
    }
    final created = PageImage(
      id: _uuid.v4(),
      imageRefId: imageRefId,
      x: x,
      y: y,
      width: width,
      height: height,
      cropLeft: cropLeft,
      cropTop: cropTop,
      cropRight: cropRight,
      cropBottom: cropBottom,
    );
    final nextPage = _historyForPage(page).apply(
      page,
      ImageChangeCommand(
        previousImages: page.images,
        nextImages: <PageImage>[...page.images, created],
        label: 'Add image',
      ),
    );
    if (!identical(nextPage, page)) {
      _persistPageUpdate(nextPage);
    }
    _selectedImageId = created.id;
    _selectedTextBoxId = null;
    notifyListeners();
    return created;
  }

  bool updatePageImage(
    PageImage updated, {
    int? pageIndex,
    String label = 'Update image',
  }) {
    final page = _resolveTargetPage(pageIndex);
    if (page == null) {
      return false;
    }
    var changed = false;
    final nextImages = <PageImage>[
      for (final img in page.images)
        if (img.id == updated.id)
          () {
            changed = true;
            return updated;
          }()
        else
          img,
    ];
    if (!changed) {
      return false;
    }
    final nextPage = _historyForPage(page).apply(
      page,
      ImageChangeCommand(
        previousImages: page.images,
        nextImages: nextImages,
        label: label,
      ),
    );
    if (!identical(nextPage, page)) {
      _persistPageUpdate(nextPage);
      notifyListeners();
      return true;
    }
    return false;
  }

  bool deletePageImage(String imageId, {int? pageIndex}) {
    final page = _resolveTargetPage(pageIndex);
    if (page == null) {
      return false;
    }
    final nextImages = page.images
        .where((PageImage img) => img.id != imageId)
        .toList();
    if (nextImages.length == page.images.length) {
      return false;
    }
    final nextPage = _historyForPage(page).apply(
      page,
      ImageChangeCommand(
        previousImages: page.images,
        nextImages: nextImages,
        label: 'Delete image',
      ),
    );
    if (!identical(nextPage, page)) {
      _persistPageUpdate(nextPage);
    }
    if (_selectedImageId == imageId) {
      _selectedImageId = null;
    }
    notifyListeners();
    return true;
  }

  PageTextBox? addPageTextBox({
    required String text,
    required double x,
    required double y,
    double width = 220.0,
    double? fontSize,
    int? colorValue,
    bool? bold,
    bool? italic,
    int? pageIndex,
  }) {
    final page = _resolveTargetPage(pageIndex);
    if (page == null) {
      return null;
    }
    final created = PageTextBox(
      id: _uuid.v4(),
      text: text,
      x: x,
      y: y,
      width: width,
      fontSize: fontSize ?? _activeTextFontSize,
      colorValue: colorValue ?? _activeTextColorValue,
      bold: bold ?? _activeTextBold,
      italic: italic ?? _activeTextItalic,
    );
    final nextPage = _historyForPage(page).apply(
      page,
      TextBoxChangeCommand(
        previousTextBoxes: page.textBoxes,
        nextTextBoxes: <PageTextBox>[...page.textBoxes, created],
        label: 'Add text box',
      ),
    );
    if (!identical(nextPage, page)) {
      _persistPageUpdate(nextPage);
    }
    _selectedTextBoxId = created.id;
    _selectedImageId = null;
    notifyListeners();
    return created;
  }

  bool updatePageTextBox(
    PageTextBox updated, {
    int? pageIndex,
    String label = 'Update text box',
  }) {
    final page = _resolveTargetPage(pageIndex);
    if (page == null) {
      return false;
    }
    var changed = false;
    final nextBoxes = <PageTextBox>[
      for (final box in page.textBoxes)
        if (box.id == updated.id)
          () {
            changed = true;
            return updated;
          }()
        else
          box,
    ];
    if (!changed) {
      return false;
    }
    final nextPage = _historyForPage(page).apply(
      page,
      TextBoxChangeCommand(
        previousTextBoxes: page.textBoxes,
        nextTextBoxes: nextBoxes,
        label: label,
      ),
    );
    if (!identical(nextPage, page)) {
      _persistPageUpdate(nextPage);
      notifyListeners();
      return true;
    }
    return false;
  }

  bool deletePageTextBox(String textBoxId, {int? pageIndex}) {
    final page = _resolveTargetPage(pageIndex);
    if (page == null) {
      return false;
    }
    final nextBoxes = page.textBoxes
        .where((PageTextBox b) => b.id != textBoxId)
        .toList();
    if (nextBoxes.length == page.textBoxes.length) {
      return false;
    }
    final nextPage = _historyForPage(page).apply(
      page,
      TextBoxChangeCommand(
        previousTextBoxes: page.textBoxes,
        nextTextBoxes: nextBoxes,
        label: 'Delete text box',
      ),
    );
    if (!identical(nextPage, page)) {
      _persistPageUpdate(nextPage);
    }
    if (_selectedTextBoxId == textBoxId) {
      _selectedTextBoxId = null;
    }
    notifyListeners();
    return true;
  }

  Future<PageTextBox?> pasteClipboardTextAsBox({
    Future<String?> Function()? clipboardReader,
    double? x,
    double? y,
    int? pageIndex,
  }) async {
    final page = _resolveTargetPage(pageIndex);
    if (page == null) {
      return null;
    }
    String? text;
    if (clipboardReader != null) {
      text = await clipboardReader();
    } else {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      text = data?.text;
    }
    if (text == null || text.trim().isEmpty) {
      return null;
    }
    final logical = page.effectiveLogicalSize;
    final boxWidth = math.min(280.0, logical.width * 0.6);
    final stagger = (page.textBoxes.length % 5) * 18.0;
    final defaultX = ((logical.width - boxWidth) / 2 + stagger)
        .clamp(20.0, math.max(20.0, logical.width - boxWidth - 20.0))
        .toDouble();
    final defaultY = (90.0 + stagger)
        .clamp(20.0, math.max(20.0, logical.height - 80.0))
        .toDouble();
    final resolvedPaperColor = resolvePagePaperColor(
      page,
      _noteflowController.activeBrightness,
      themeTokens: _noteflowController.activeThemeTokens,
    );
    final isDarkPaper = !page.isPdfPage && isDarkPaperColor(resolvedPaperColor);
    final resolvedColor =
        isDarkPaper && _activeTextColorValue == 0xFF1C1C1E
            ? 0xFFF5F5F7
            : _activeTextColorValue;
    return addPageTextBox(
      text: text.trimRight(),
      x: x ?? defaultX,
      y: y ?? defaultY,
      width: boxWidth,
      colorValue: resolvedColor,
      pageIndex: pageIndex,
    );
  }

  // --- Bookmark / Outline operations ---

  void toggleCurrentPageBookmark() {
    if (currentPage == null) {
      return;
    }
    togglePageBookmark(currentPageIndex);
  }

  void togglePageBookmark(int pageIndex) {
    final pageList = pages;
    if (pageIndex < 0 || pageIndex >= pageList.length) {
      return;
    }
    final page = pageList[pageIndex];
    _persistPageUpdate(page.copyWith(bookmarked: !page.bookmarked));
    notifyListeners();
  }

  void setPageBookmarked(int pageIndex, bool bookmarked) {
    final pageList = pages;
    if (pageIndex < 0 || pageIndex >= pageList.length) {
      return;
    }
    final page = pageList[pageIndex];
    if (page.bookmarked == bookmarked) {
      return;
    }
    _persistPageUpdate(page.copyWith(bookmarked: bookmarked));
    notifyListeners();
  }

  void setPageBookmarkLabel(int pageIndex, String? label) {
    final pageList = pages;
    if (pageIndex < 0 || pageIndex >= pageList.length) {
      return;
    }
    final page = pageList[pageIndex];
    final trimmed = label?.trim();
    final normalized = (trimmed == null || trimmed.isEmpty) ? null : trimmed;
    if (page.bookmarkLabel == normalized) {
      return;
    }
    _persistPageUpdate(
      normalized == null
          ? page.copyWith(clearBookmarkLabel: true)
          : page.copyWith(bookmarkLabel: normalized),
    );
    notifyListeners();
  }

  void _persistPageUpdate(NotePage updatedPage) {
    final nb = notebook;
    if (nb == null) {
      return;
    }
    final pages = nb.pages;
    final idx = pages.indexWhere((NotePage p) => p.id == updatedPage.id);
    if (idx == -1) {
      return;
    }
    // Structural sharing: copy only the shallow pointer list and replace page K.
    final updatedPages = List<NotePage>.of(pages, growable: false);
    updatedPages[idx] = updatedPage;
    _noteflowController.updateNotebook(nb.copyWith(pages: updatedPages));
    _bumpCommittedPage(updatedPage.id);
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelHoldTimer();
    _clearActiveStrokeState();
    _clearEraseDragState();
    _clearLassoDragState();
    _clearTapeDragState();
    _activeStrokeRevision.dispose();
    isDrawingActiveNotifier.dispose();
    for (final notifier in _pageStrokeRevisions.values) {
      notifier.dispose();
    }
    _pageStrokeRevisions.clear();
    for (final notifier in _pageCommittedRevisions.values) {
      notifier.dispose();
    }
    _pageCommittedRevisions.clear();
    zoomScaleNotifier.dispose();
    pageJumpRequestRevision.dispose();
    super.dispose();
  }
}
