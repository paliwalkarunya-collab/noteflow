import 'dart:async' show unawaited;
import 'dart:math' as math;
import 'dart:typed_data' show Uint8List;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../core/theme/app_theme_tokens.dart';
import '../../core/theme/motion_tokens.dart';
import '../../models/models.dart';
import '../../state/noteflow_controller.dart';
import '../../storage/notebook_backup.dart';
import '../export/notebook_export_coordinator.dart';
import '../search/global_search_dialog.dart';
import '../search/page_search_indexer.dart';
import 'audio/audio_bar.dart';
import 'audio/audio_services.dart';
import 'audio/page_audio_popover.dart';
import 'dockable_toolbar.dart';
import 'editor_controller.dart';
import 'elements/direct_sticker_overlay.dart';
import 'elements/save_element_dialog.dart';
import 'hardware/apple_pencil_service.dart';
import 'hardware/apple_pencil_settings_dialog.dart';
import 'ink/lasso_engine.dart';
import 'ink/layer_picture_cache.dart';
import 'ink_canvas_painter.dart';
import 'layers_drawer.dart';
import 'media/document_scanner_service.dart';
import 'media/image_crop_dialog.dart';
import 'media/image_ocr_service.dart';
import 'media/page_media_layers.dart';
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
    required this.surfaceSize,
    required this.displaySize,
    required this.page,
  });

  final int index;
  final double top;
  final double height;
  final double stageWidth;
  final Size surfaceSize;
  final Size displaySize;
  final NotePage page;
}

class EditorScreen extends StatefulWidget {
  const EditorScreen({
    super.key,
    required this.controller,
    required this.notebookId,
    this.initialPageIndex = 0,
    this.imageOcrService,
    this.documentScannerService,
    this.searchIndexer,
    this.audioRecorderService,
    this.audioPlayerService,
  });

  final NoteflowController controller;
  final String notebookId;
  final int initialPageIndex;
  final ImageOcrService? imageOcrService;
  final DocumentScannerService? documentScannerService;
  final PageSearchIndexer? searchIndexer;
  final AudioRecorderService? audioRecorderService;
  final AudioPlayerService? audioPlayerService;

  @override
  State<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends State<EditorScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static const Size _infiniteCanvasSize = Size(4000, 4000);
  static const double _pageGap = 10.0;
  static const double _footerHeight = 52.0;

  late String _activeNotebookId;
  late EditorController _editorController;
  late final _StylusLockableTransformationController _transformationController;
  late final StudyTimerController _studyTimerController;
  late final ApplePencilService _applePencilService;
  late final ImageOcrService _ocrService;
  late final DocumentScannerService _scannerService;
  late final PageSearchIndexer _searchIndexer;
  late final bool _ownsSearchIndexer;
  late final AnimationController _pageJumpAnimController;
  Animation<Matrix4>? _pageJumpAnimation;
  final Uuid _uuid = const Uuid();
  final ValueNotifier<int> _toggleColorPaletteSignal = ValueNotifier<int>(0);
  final LayerPictureCache _pictureCache = LayerPictureCache();
  final Map<String, Uint8List?> _sharedImageBytesCache =
      <String, Uint8List?>{};
  String? _lastObservedPageId;

  final Set<int> _viewportDownPointers = <int>{};
  final Set<int> _downPointers = <int>{};
  final Set<int> _activeTouchPointers = <int>{};
  final Set<int> _blockedTouchPointers = <int>{};
  final ValueNotifier<bool> _viewportLockedNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<({int start, int end})> _visiblePageRangeNotifier =
      ValueNotifier<({int start, int end})>((start: 0, end: 1));
  final ValueNotifier<int> _structureRevision = ValueNotifier<int>(0);
  int _lastStructureSignature = 0;
  bool _stylusActive = false;
  int? _activePointerId;
  bool _activePointerIsStylus = false;

  Matrix4 _initialTransform = Matrix4.identity();
  bool _hasInitializedViewport = false;
  String? _lastViewportModeKey;
  List<_PageLayoutMetric> _pageMetrics = const <_PageLayoutMetric>[];
  Size _lastViewportSize = const Size(800, 600);
  double _lastTotalStackHeight = 0.0;
  int? _pendingPageJumpIndex;
  bool _isSyncingScrollPage = false;
  bool _isImportingPdf = false;
  bool _isScanningDocument = false;
  bool _isPageGridOpen = false;
  bool _objectDragActive = false;
  int? _lassoTransformPointerId;
  String? _floatingAudioPageId;
  int _floatingAudioPageNumber = 1;
  bool _floatingAudioAutoRecord = false;
  int _floatingAudioRecordRequestId = 0;
  final Set<int> _suppressedMediaPointers = <int>{};
  int? _pendingTapPointer;
  int? _pendingTapPageIndex;
  Offset? _pendingTapPosition;
  double _pendingTapMaxTravel = 0.0;
  bool _pendingTapIsTextCreate = false;
  bool _pendingTapStartedInk = false;
  bool _pendingTapClearLasso = false;
  Color _accentColor = const Color(0xFF2F5D8C);
  Color _neutralColor = const Color(0xFF48484A);
  Color _handleFillColor = const Color(0xFFFFFFFF);
  int _lastCloudFeedbackSeq = 0;
  bool _isLeavingEditor = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _lastCloudFeedbackSeq =
        widget.controller.cloudReaderFeedbackNotifier.value?.sequence ?? 0;
    widget.controller.cloudReaderFeedbackNotifier.addListener(
      _onCloudReaderFeedback,
    );
    _activeNotebookId = widget.notebookId;
    widget.controller.ensureOpenNotebookTab(_activeNotebookId, notify: false);
    _ocrService = widget.imageOcrService ?? const MethodChannelImageOcrService();
    _scannerService = widget.documentScannerService ??
        const MethodChannelDocumentScannerService();
    _ownsSearchIndexer = widget.searchIndexer == null;
    _searchIndexer = widget.searchIndexer ??
        PageSearchIndexer(
          noteflowController: widget.controller,
          ocrService: _ocrService,
          isWritingActive: () =>
              _editorController.isDrawingActiveNotifier.value ||
              _activePointerId != null,
        );
    _editorController = _createEditorController(
      _activeNotebookId,
      initialPageIndex: widget.initialPageIndex,
    );
    _visiblePageRangeNotifier.value = (
      start: math.max(0, widget.initialPageIndex - 1),
      end: widget.initialPageIndex + 1,
    );
    _lastStructureSignature = _computeStructureSignature();
    widget.controller.addListener(_onStructureSourceChanged);
    _syncObservedPageForSearch(scheduleIfDirty: false);
    _transformationController = _StylusLockableTransformationController()
      ..addListener(_onTransformChanged);
    _pageJumpAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    )..addListener(_onPageJumpAnimationTick);
    _studyTimerController = StudyTimerController();
    _applePencilService = ApplePencilService(
      onGesture: _handleApplePencilGesture,
    )..attach();
  }

  EditorController _createEditorController(
    String notebookId, {
    int initialPageIndex = 0,
  }) {
    final controller = EditorController(
      noteflowController: widget.controller,
      notebookId: notebookId,
      initialPageIndex: initialPageIndex,
    );
    controller.pageJumpRequestRevision.addListener(_onPageJumpRequested);
    controller.addListener(_onEditorCommittedStateChanged);
    return controller;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      widget.controller.setWritingActive(false);
      unawaited(widget.controller.flush());
    }
  }

  int _computeStructureSignature() {
    final nb = _editorController.notebook;
    if (nb == null || nb.isTrashed) {
      return Object.hash(nb?.id, nb?.isTrashed);
    }
    final settings = widget.controller.settings;
    final pages = nb.pages;
    var pageHash = pages.length;
    for (var i = 0; i < pages.length; i++) {
      final p = pages[i];
      pageHash = Object.hash(
        pageHash,
        p.id,
        p.canvasMode,
        p.pageSize,
        p.customWidth,
        p.customHeight,
        p.rotationQuarterTurns,
        p.pdfDocumentId,
        p.pdfPageNumber,
        p.template,
        p.paperColorValue,
      );
    }
    return Object.hashAll(<Object?>[
      nb.id,
      pageHash,
      nb.audioNotes.length,
      settings.toolbarDockEdge,
      settings.applePencilOnly,
      settings.smartPdfDarkMode,
      Object.hashAll(widget.controller.openNotebookIds),
      _editorController.isLayersDrawerOpen,
      _editorController.isOutlineDrawerOpen,
      _editorController.isStudyTimerOpen,
      _editorController.isAudioBarOpen,
      _editorController.isPanMode,
      _editorController.isLassoMode,
      _editorController.isTapeMode,
      _editorController.isTextMode,
      _editorController.selectedImageId,
      _editorController.selectedTextBoxId,
      _editorController.selectedElementGroupId,
      _editorController.selectedElementPageId,
      _editorController.activeLayerId,
      _editorController.activeAudioPageId,
      _editorController.lassoSelection != null,
      _editorController.hasLassoClipboard,
    ]);
  }

  void _onStructureSourceChanged() {
    if (!mounted) {
      return;
    }
    final nextSig = _computeStructureSignature();
    if (nextSig != _lastStructureSignature) {
      _lastStructureSignature = nextSig;
      _structureRevision.value++;
    }
  }

  void _onEditorCommittedStateChanged() {
    _syncObservedPageForSearch(scheduleIfDirty: true);
    _onStructureSourceChanged();
  }

  void _syncObservedPageForSearch({required bool scheduleIfDirty}) {
    final page = _editorController.currentPage;
    if (page == null) {
      return;
    }
    final prevPageId = _lastObservedPageId;
    _lastObservedPageId = page.id;
    if (!scheduleIfDirty) {
      return;
    }
    if (prevPageId != null && prevPageId != page.id) {
      _searchIndexer.scheduleIndexPage(_activeNotebookId, prevPageId);
    }
    _searchIndexer.scheduleIndexPage(_activeNotebookId, page.id);
  }

  Future<void> _switchToNotebook(
    String notebookId, {
    int initialPageIndex = 0,
  }) async {
    if (widget.controller.findNotebook(notebookId) == null) {
      return;
    }
    if (notebookId == _activeNotebookId) {
      _editorController.selectPage(initialPageIndex);
      return;
    }
    final outgoingNotebookId = _activeNotebookId;
    final outgoingPageId = _editorController.currentPage?.id;
    if (outgoingPageId != null) {
      unawaited(_searchIndexer.indexPage(outgoingNotebookId, outgoingPageId));
    }
    widget.controller.ensureOpenNotebookTab(notebookId, notify: false);
    widget.controller.publishNotebookOnCloseIfDirty(outgoingNotebookId);
    await widget.controller.flush();
    if (!mounted) {
      return;
    }
    _editorController.removeListener(_onEditorCommittedStateChanged);
    _editorController.pageJumpRequestRevision.removeListener(_onPageJumpRequested);
    _editorController.dispose();
    _pictureCache.clear();
    _sharedImageBytesCache.clear();
    _lastObservedPageId = null;
    setState(() {
      _activeNotebookId = notebookId;
      _editorController = _createEditorController(
        notebookId,
        initialPageIndex: initialPageIndex,
      );
      _lastStructureSignature = _computeStructureSignature();
      _visiblePageRangeNotifier.value = (
        start: math.max(0, initialPageIndex - 1),
        end: initialPageIndex + 1,
      );
      _syncObservedPageForSearch(scheduleIfDirty: false);
      _hasInitializedViewport = false;
      _lastViewportModeKey = null;
      _pageMetrics = const <_PageLayoutMetric>[];
      _isPageGridOpen = false;
      _floatingAudioPageId = null;
      _floatingAudioAutoRecord = false;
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

  Future<void> _handleInsertImage({Uint8List? preloadedBytes}) async {
    final page = _editorController.currentPage;
    if (page == null) {
      return;
    }
    try {
      Uint8List? bytes = preloadedBytes;
      if (bytes == null) {
        final picked = await FilePicker.pickFile(
          type: FileType.image,
        );
        if (picked == null) {
          return;
        }
        bytes = await picked.readAsBytes();
      }
      if (bytes.isEmpty || !mounted) {
        return;
      }
      final pixelSize =
          await decodeImagePixelSize(bytes) ?? const Size(400, 300);
      if (!mounted) {
        return;
      }
      final crop = await showImageCropDialog(
        context,
        imageBytes: bytes,
        knownPixelSize: pixelSize,
      );
      if (crop == null || !mounted) {
        return;
      }

      final imageRefId = _uuid.v4();
      await widget.controller.imageStorage.saveImageBytes(imageRefId, bytes);

      final croppedPixelW =
          math.max(1.0, (crop.right - crop.left) * pixelSize.width);
      final croppedPixelH =
          math.max(1.0, (crop.bottom - crop.top) * pixelSize.height);
      final aspect = croppedPixelW / croppedPixelH;

      final pageSize = page.effectiveLogicalSize;
      final placeW = math.min(280.0, pageSize.width * 0.65);
      final placeH = (placeW / aspect)
          .clamp(
            PageImage.minSize,
            math.max(PageImage.minSize, pageSize.height * 0.7),
          )
          .toDouble();
      final stagger = (page.images.length % 4) * 16.0;
      final x = ((pageSize.width - placeW) / 2 + stagger)
          .clamp(16.0, math.max(16.0, pageSize.width - placeW - 16.0))
          .toDouble();
      final y = ((pageSize.height - placeH) / 3 + stagger)
          .clamp(16.0, math.max(16.0, pageSize.height - placeH - 16.0))
          .toDouble();

      _editorController.addPageImage(
        imageRefId: imageRefId,
        x: x,
        y: y,
        width: placeW,
        height: placeH,
        cropLeft: crop.left,
        cropTop: crop.top,
        cropRight: crop.right,
        cropBottom: crop.bottom,
      );
    } catch (error) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not insert image: $error')),
      );
    }
  }

  Future<void> _handleCameraScan() async {
    if (_isScanningDocument) {
      return;
    }
    final page = _editorController.currentPage;
    if (page == null) {
      return;
    }
    setState(() => _isScanningDocument = true);
    try {
      final batch = await _scannerService.scanDocuments();
      if (batch.isEmpty || !mounted) {
        return;
      }

      PageImage? lastPlaced;
      Uint8List? lastPlacedBytes;
      var placedCount = 0;
      final targetPageIndex = _editorController.currentPageIndex;

      for (final rawBytes in batch.pages) {
        if (rawBytes.isEmpty || !mounted) {
          continue;
        }
        final pixelSize =
            await decodeImagePixelSize(rawBytes) ?? const Size(800, 600);
        if (!mounted) {
          return;
        }
        var crop = const Rect.fromLTRB(0, 0, 1, 1);
        if (batch.requiresManualCrop) {
          final editedCrop = await showImageCropDialog(
            context,
            imageBytes: rawBytes,
            knownPixelSize: pixelSize,
          );
          if (editedCrop == null || !mounted) {
            continue;
          }
          crop = editedCrop;
        }

        final imageRefId = _uuid.v4();
        await widget.controller.imageStorage.saveImageBytes(
          imageRefId,
          rawBytes,
        );
        if (!mounted) {
          return;
        }

        final croppedPixelW =
            math.max(1.0, (crop.right - crop.left) * pixelSize.width);
        final croppedPixelH =
            math.max(1.0, (crop.bottom - crop.top) * pixelSize.height);
        final aspect = croppedPixelW / croppedPixelH;

        final latestPage = _editorController.currentPage ?? page;
        final pageSize = latestPage.effectiveLogicalSize;
        final placeW = math.min(320.0, pageSize.width * 0.72);
        final placeH = (placeW / aspect)
            .clamp(
              PageImage.minSize,
              math.max(PageImage.minSize, pageSize.height * 0.78),
            )
            .toDouble();
        final stagger = (latestPage.images.length % 4) * 16.0;
        final x = ((pageSize.width - placeW) / 2 + stagger)
            .clamp(16.0, math.max(16.0, pageSize.width - placeW - 16.0))
            .toDouble();
        final y = ((pageSize.height - placeH) / 3 + stagger)
            .clamp(16.0, math.max(16.0, pageSize.height - placeH - 16.0))
            .toDouble();

        final placed = _editorController.addPageImage(
          imageRefId: imageRefId,
          x: x,
          y: y,
          width: placeW,
          height: placeH,
          cropLeft: crop.left,
          cropTop: crop.top,
          cropRight: crop.right,
          cropBottom: crop.bottom,
          pageIndex: targetPageIndex,
        );
        if (placed != null) {
          placedCount++;
          lastPlaced = placed;
          lastPlacedBytes = rawBytes;
        }
      }

      if (!mounted || placedCount == 0) {
        return;
      }

      if (!batch.requiresManualCrop && lastPlaced != null) {
        final capturedPageIdx = targetPageIndex;
        final capturedImage = lastPlaced;
        final capturedBytes = lastPlacedBytes;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              placedCount == 1
                  ? 'Scanned document added.'
                  : 'Added $placedCount scanned pages.',
            ),
            action: SnackBarAction(
              label: 'Adjust Crop',
              onPressed: () {
                if (!mounted) {
                  return;
                }
                unawaited(
                  _handleCropExistingImage(
                    capturedPageIdx,
                    capturedImage,
                    capturedBytes,
                  ),
                );
              },
            ),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Scanned document added.')),
        );
      }
    } on DocumentScannerUnsupportedException catch (error) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.message)),
      );
    } catch (error) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not scan document: $error')),
      );
    } finally {
      if (mounted) {
        setState(() => _isScanningDocument = false);
      }
    }
  }

  Future<void> _openGlobalSearch() async {
    final activePage = _editorController.currentPage;
    if (activePage != null && PageSearchIndexer.needsIndexing(activePage)) {
      unawaited(_searchIndexer.indexPage(_activeNotebookId, activePage.id));
    }
    final target = await showGlobalSearchDialog(
      context,
      controller: widget.controller,
      indexer: _searchIndexer,
    );
    if (target == null || !mounted) {
      return;
    }
    await _switchToNotebook(
      target.notebookId,
      initialPageIndex: target.pageIndex,
    );
  }

  Offset _resolveStampCenterForPage(NotePage page) {
    final logicalSize = page.effectiveLogicalSize;
    final viewportCenter = Offset(
      _lastViewportSize.width * 0.5,
      _lastViewportSize.height * 0.5,
    );
    final inverted = Matrix4.tryInvert(_transformationController.value);
    if (inverted == null) {
      return Offset(logicalSize.width * 0.5, logicalSize.height * 0.5);
    }
    final childCenter = MatrixUtils.transformPoint(inverted, viewportCenter);
    if (page.canvasMode == CanvasMode.infiniteCanvas) {
      return Offset(
        childCenter.dx.clamp(40.0, math.max(40.0, logicalSize.width - 40.0)),
        childCenter.dy.clamp(40.0, math.max(40.0, logicalSize.height - 40.0)),
      );
    }

    _PageLayoutMetric? metric;
    for (final m in _pageMetrics) {
      if (m.page.id == page.id) {
        metric = m;
        break;
      }
    }
    if (metric == null || metric.stageWidth <= 0 || metric.height <= 0) {
      return Offset(logicalSize.width * 0.5, logicalSize.height * 0.5);
    }

    final displaySize = metric.displaySize;
    final dx = (childCenter.dx * (displaySize.width / metric.stageWidth))
        .clamp(24.0, math.max(24.0, displaySize.width - 24.0))
        .toDouble();
    final dy = ((childCenter.dy - metric.top) *
            (displaySize.height / metric.height))
        .clamp(24.0, math.max(24.0, displaySize.height - 24.0))
        .toDouble();

    final base = metric.surfaceSize;
    switch (page.rotationQuarterTurns) {
      case 1:
        return Offset(dy, base.height - dx);
      case 2:
        return Offset(base.width - dx, base.height - dy);
      case 3:
        return Offset(base.width - dy, dx);
      default:
        return Offset(dx, dy);
    }
  }

  void _openPageAudioBar(
    NotePage page,
    int pageIndex, {
    bool autoStartRecording = false,
  }) {
    setState(() {
      _floatingAudioPageId = page.id;
      _floatingAudioPageNumber = pageIndex + 1;
      _floatingAudioAutoRecord = autoStartRecording;
      if (autoStartRecording) {
        _floatingAudioRecordRequestId++;
      }
    });
  }

  void _closePageAudioBar() {
    if (_floatingAudioPageId == null) {
      return;
    }
    setState(() {
      _floatingAudioPageId = null;
      _floatingAudioAutoRecord = false;
    });
  }

  Future<void> _handleCropExistingImage(
    int pageIndex,
    PageImage image,
    Uint8List? cachedBytes,
  ) async {
    final bytes = cachedBytes ??
        await widget.controller.imageStorage.loadImageBytes(image.imageRefId);
    if (bytes == null || bytes.isEmpty || !mounted) {
      return;
    }
    final pixelSize =
        await decodeImagePixelSize(bytes) ?? const Size(400, 300);
    if (!mounted) {
      return;
    }
    final crop = await showImageCropDialog(
      context,
      imageBytes: bytes,
      initialCrop: image.normalizedCropRect,
      knownPixelSize: pixelSize,
    );
    if (crop == null || !mounted) {
      return;
    }
    final croppedPixelW =
        math.max(1.0, (crop.right - crop.left) * pixelSize.width);
    final croppedPixelH =
        math.max(1.0, (crop.bottom - crop.top) * pixelSize.height);
    final aspect = croppedPixelW / croppedPixelH;
    final nextH = (image.width / aspect).clamp(PageImage.minSize, 900.0);
    _editorController.updatePageImage(
      image.copyWith(
        height: nextH,
        cropLeft: crop.left,
        cropTop: crop.top,
        cropRight: crop.right,
        cropBottom: crop.bottom,
      ),
      pageIndex: pageIndex,
      label: 'Crop image',
    );
  }

  Future<String?> _extractTextForImage(
    PageImage image,
    Uint8List? cachedBytes,
  ) async {
    final raw = cachedBytes ??
        await widget.controller.imageStorage.loadImageBytes(image.imageRefId);
    if (raw == null || raw.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Image bytes could not be loaded.')),
        );
      }
      return null;
    }
    try {
      final prepared = await prepareCroppedImageBytesForOcr(raw, image);
      final recognized = await _ocrService.recognizeText(prepared);
      if (recognized.trim().isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('No text recognized in image.')),
          );
        }
        return null;
      }
      return recognized.trim();
    } on ImageOcrUnsupportedException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message)),
        );
      }
      return null;
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Text recognition failed: $e')),
        );
      }
      return null;
    }
  }

  Future<void> _handleOcrCopyText(
    PageImage image,
    Uint8List? cachedBytes,
  ) async {
    final text = await _extractTextForImage(image, cachedBytes);
    if (text == null || !mounted) {
      return;
    }
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Copied recognized text to clipboard.')),
    );
  }

  Future<void> _handleOcrInsertTextBox(
    NotePage page,
    int pageIndex,
    PageImage image,
    Uint8List? cachedBytes,
  ) async {
    final text = await _extractTextForImage(image, cachedBytes);
    if (text == null || !mounted) {
      return;
    }
    final pageSize = page.effectiveLogicalSize;
    final x = image.x
        .clamp(16.0, math.max(16.0, pageSize.width - 180.0))
        .toDouble();
    final y = (image.y + image.height + 12.0)
        .clamp(16.0, math.max(16.0, pageSize.height - 64.0))
        .toDouble();
    _editorController.addPageTextBox(
      text: text,
      x: x,
      y: y,
      width: math.max(180.0, math.min(image.width, pageSize.width - x - 16.0)),
      pageIndex: pageIndex,
    );
  }

  Future<void> _handleEditTextBox(PageTextBox box, int pageIndex) async {
    final nextText = await showTextBoxEditorDialog(
      context,
      initialText: box.text,
    );
    if (nextText == null || !mounted) {
      return;
    }
    if (nextText.trim().isEmpty) {
      _editorController.deletePageTextBox(box.id, pageIndex: pageIndex);
    } else {
      _editorController.updatePageTextBox(
        box.copyWith(text: nextText),
        pageIndex: pageIndex,
      );
    }
  }

  Future<void> _handleCreateTextBoxAt(int pageIndex, Offset position) async {
    final pageList = _editorController.pages;
    if (pageIndex < 0 || pageIndex >= pageList.length) {
      return;
    }
    final page = pageList[pageIndex];
    final entered = await showTextBoxEditorDialog(
      context,
      title: 'New Text Box',
    );
    if (entered == null || entered.trim().isEmpty || !mounted) {
      return;
    }
    final pageSize = page.effectiveLogicalSize;
    final boxW = math.min(240.0, pageSize.width * 0.55);
    final x = position.dx
        .clamp(16.0, math.max(16.0, pageSize.width - boxW - 16.0))
        .toDouble();
    final y = position.dy
        .clamp(16.0, math.max(16.0, pageSize.height - 60.0))
        .toDouble();
    final isDarkPaper = page.paperColorValue != kThemePaperColorSentinel &&
        Color(page.paperColorValue).computeLuminance() < 0.35;
    final colorValue =
        isDarkPaper && _editorController.activeTextColorValue == 0xFF1C1C1E
            ? 0xFFF5F5F7
            : _editorController.activeTextColorValue;
    _editorController.addPageTextBox(
      text: entered.trimRight(),
      x: x,
      y: y,
      width: boxW,
      colorValue: colorValue,
      pageIndex: pageIndex,
    );
  }

  Future<void> _handleExportPdf() async {
    final nb = _editorController.notebook;
    if (nb == null) {
      return;
    }
    await exportNotebookWithFormatPicker(
      context,
      notebook: nb,
      imageStorage: widget.controller.imageStorage,
      pdfStorage: widget.controller.pdfStorage,
      audioStorage: widget.controller.audioStorage,
      themeTokens: context.tokens,
    );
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

  void _onCloudReaderFeedback() {
    final feedback = widget.controller.cloudReaderFeedbackNotifier.value;
    if (!mounted ||
        _isLeavingEditor ||
        feedback == null ||
        feedback.sequence <= _lastCloudFeedbackSeq) {
      return;
    }
    if (ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    _lastCloudFeedbackSeq = feedback.sequence;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 2),
          content: Text(feedback.message),
        ),
      );
  }

  @override
  void dispose() {
    _isLeavingEditor = true;
    widget.controller.cloudReaderFeedbackNotifier.removeListener(
      _onCloudReaderFeedback,
    );
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.setWritingActive(false);
    widget.controller.publishNotebookOnCloseIfDirty(_activeNotebookId);
    widget.controller.removeListener(_onStructureSourceChanged);
    _applePencilService.detach();
    _toggleColorPaletteSignal.dispose();
    _pageJumpAnimController.removeListener(_onPageJumpAnimationTick);
    _pageJumpAnimController.dispose();
    _transformationController.removeListener(_onTransformChanged);
    _transformationController.dispose();
    _viewportLockedNotifier.dispose();
    _visiblePageRangeNotifier.dispose();
    _structureRevision.dispose();
    _pictureCache.dispose();
    _sharedImageBytesCache.clear();
    _studyTimerController.dispose();
    _editorController.removeListener(_onEditorCommittedStateChanged);
    _editorController.pageJumpRequestRevision.removeListener(
      _onPageJumpRequested,
    );
    _editorController.dispose();
    if (_ownsSearchIndexer) {
      _searchIndexer.dispose();
    }
    unawaited(widget.controller.flush());
    super.dispose();
  }

  static bool _isStylus(PointerDeviceKind kind) {
    return kind == PointerDeviceKind.stylus ||
        kind == PointerDeviceKind.invertedStylus;
  }

  void _onPageJumpAnimationTick() {
    final anim = _pageJumpAnimation;
    if (anim == null || !mounted) {
      return;
    }
    _isSyncingScrollPage = true;
    _transformationController.value = anim.value;
    _isSyncingScrollPage = false;
  }

  Matrix4? _targetMatrixForPageIndex(int targetIndex) {
    if (_pageMetrics.isEmpty ||
        targetIndex < 0 ||
        targetIndex >= _pageMetrics.length) {
      return null;
    }
    final pages = _editorController.pages;
    if (pages.length == 1 && pages.first.canvasMode == CanvasMode.infiniteCanvas) {
      return null;
    }
    final metric = _pageMetrics[targetIndex];
    final currentMatrix = _transformationController.value;
    final scale = currentMatrix.getMaxScaleOnAxis().clamp(1.0, 4.0);
    final maxScrollY = math.max(
      0.0,
      _lastTotalStackHeight * scale - _lastViewportSize.height,
    );
    final targetY = -(metric.top * scale).clamp(0.0, maxScrollY);
    return Matrix4.copy(currentMatrix)..storage[13] = targetY;
  }

  void _onPageJumpRequested() {
    if (!mounted) {
      return;
    }
    final targetIndex = _editorController.currentPageIndex;
    if (targetIndex >= _pageMetrics.length) {
      _pendingPageJumpIndex = targetIndex;
      return;
    }
    final nextMatrix = _targetMatrixForPageIndex(targetIndex);
    if (nextMatrix == null) {
      return;
    }
    _pendingPageJumpIndex = null;
    _pageJumpAnimController.stop();
    _pageJumpAnimation = Matrix4Tween(
      begin: Matrix4.copy(_transformationController.value),
      end: nextMatrix,
    ).animate(
      CurvedAnimation(
        parent: _pageJumpAnimController,
        curve: Curves.easeOutCubic,
      ),
    );
    _pageJumpAnimController
      ..value = 0.0
      ..forward();
  }

  static ({int start, int end}) _computeVisiblePageRange(
    Matrix4 matrix,
    Size viewportSize,
    List<_PageLayoutMetric> metrics,
  ) {
    if (metrics.isEmpty) {
      return (start: 0, end: -1);
    }
    final scale = math.max(0.1, matrix.getMaxScaleOnAxis());
    final visibleTop = -matrix.storage[13] / scale;
    final visibleBottom = visibleTop + viewportSize.height / scale;
    var first = -1;
    var last = -1;
    for (var i = 0; i < metrics.length; i++) {
      final m = metrics[i];
      final bottom = m.top + m.height;
      if (bottom >= visibleTop && m.top <= visibleBottom) {
        if (first == -1) {
          first = i;
        }
        last = i;
      } else if (first != -1 && m.top > visibleBottom) {
        break;
      }
    }
    if (first == -1) {
      first = 0;
      last = 0;
    }
    return (
      start: math.max(0, first - 1),
      end: math.min(metrics.length - 1, last + 1),
    );
  }

  void _prunePictureCacheToWindow(
    List<_PageLayoutMetric> metrics,
    ({int start, int end}) range,
  ) {
    if (metrics.isEmpty || range.end < range.start) {
      _pictureCache.clear();
      return;
    }
    final lo = range.start.clamp(0, metrics.length - 1);
    final hi = range.end.clamp(0, metrics.length - 1);
    final validLayerIds = <String>{};
    for (var i = lo; i <= hi; i++) {
      for (final l in metrics[i].page.layers) {
        validLayerIds.add(l.id);
      }
    }
    _pictureCache.retainLayerIds(validLayerIds);
  }

  void _onTransformChanged() {
    final matrix = _transformationController.value;
    final scale = matrix.getMaxScaleOnAxis();
    _editorController.setZoomScale(scale);

    if (_pageMetrics.isEmpty) {
      return;
    }
    final pages = _editorController.pages;
    if (pages.length == 1 && pages.first.canvasMode == CanvasMode.infiniteCanvas) {
      return;
    }
    final nextRange = _computeVisiblePageRange(
      matrix,
      _lastViewportSize,
      _pageMetrics,
    );
    final prevRange = _visiblePageRangeNotifier.value;
    if (nextRange.start != prevRange.start || nextRange.end != prevRange.end) {
      _visiblePageRangeNotifier.value = nextRange;
      _prunePictureCacheToWindow(_pageMetrics, nextRange);
    }

    if (_isSyncingScrollPage) {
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
    _isLeavingEditor = true;
    widget.controller.publishNotebookOnCloseIfDirty(_activeNotebookId);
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
      _isSyncingScrollPage = true;
      _transformationController.value = Matrix4.copy(_initialTransform);
      final targetMatrix = _editorController.currentPageIndex > 0
          ? _targetMatrixForPageIndex(_editorController.currentPageIndex)
          : null;
      if (targetMatrix != null) {
        _transformationController.value = targetMatrix;
      }
      _isSyncingScrollPage = false;
    });
  }

  void _setObjectDragActive(bool active) {
    if (_objectDragActive == active) {
      return;
    }
    _objectDragActive = active;
    _syncViewportLock();
  }

  void _syncViewportLock() {
    final pencilOnly = widget.controller.settings.applePencilOnly;
    if (!pencilOnly) {
      _activeTouchPointers.clear();
      _blockedTouchPointers.clear();
      _stylusActive = false;
    }
    final locked = _objectDragActive ||
        _lassoTransformPointerId != null ||
        (pencilOnly && (_stylusActive || _blockedTouchPointers.isNotEmpty));
    _transformationController.isLocked = locked;
    if (_viewportLockedNotifier.value != locked) {
      _viewportLockedNotifier.value = locked;
    }
  }

  void _onViewportPointerDown(PointerDownEvent event) {
    if (_lassoTransformPointerId == event.pointer) {
      return;
    }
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
    if (_lassoTransformPointerId == event.pointer) {
      _lassoTransformPointerId = null;
      _activePointerId = null;
      _activePointerIsStylus = false;
      _setStylusViewportLocked(false);
      _editorController.endStroke(
        localPosition: event.localPosition,
        event: event,
      );
      widget.controller.setWritingActive(false);
      return;
    }
    if (_activePointerId == event.pointer) {
      _activePointerId = null;
      _activePointerIsStylus = false;
      _setStylusViewportLocked(false);
      _editorController.endStroke();
      widget.controller.setWritingActive(false);
    } else {
      _syncViewportLock();
    }
  }

  void _onViewportPointerCancel(PointerCancelEvent event) {
    _activeTouchPointers.remove(event.pointer);
    _blockedTouchPointers.remove(event.pointer);
    _viewportDownPointers.remove(event.pointer);
    if (_lassoTransformPointerId == event.pointer) {
      _lassoTransformPointerId = null;
      _activePointerId = null;
      _activePointerIsStylus = false;
      _setStylusViewportLocked(false);
      _editorController.cancelStroke();
      widget.controller.setWritingActive(false);
      return;
    }
    if (_activePointerId == event.pointer) {
      _activePointerId = null;
      _activePointerIsStylus = false;
      _setStylusViewportLocked(false);
      _editorController.cancelStroke();
      widget.controller.setWritingActive(false);
    } else {
      _syncViewportLock();
    }
  }

  void _clearPendingTap() {
    _pendingTapPointer = null;
    _pendingTapPageIndex = null;
    _pendingTapPosition = null;
    _pendingTapMaxTravel = 0.0;
    _pendingTapIsTextCreate = false;
    _pendingTapStartedInk = false;
    _pendingTapClearLasso = false;
  }

  PageImage? _hitTestImage(NotePage page, Offset pos, {double slop = 8.0}) {
    for (var i = page.images.length - 1; i >= 0; i--) {
      if (page.images[i].contains(pos, slop: slop)) {
        return page.images[i];
      }
    }
    return null;
  }

  PageTextBox? _hitTestTextBox(NotePage page, Offset pos, {double slop = 8.0}) {
    for (var i = page.textBoxes.length - 1; i >= 0; i--) {
      if (page.textBoxes[i].contains(pos, slop: slop)) {
        return page.textBoxes[i];
      }
    }
    return null;
  }

  bool _handleStationaryObjectTap(
    int pageIndex,
    Offset localPosition, {
    required bool allowStickerSelect,
  }) {
    if (_editorController.isLassoMode) {
      return false;
    }
    final pageList = _editorController.pages;
    if (pageIndex < 0 || pageIndex >= pageList.length) {
      return false;
    }
    final page = pageList[pageIndex];

    final hitImg = _hitTestImage(page, localPosition, slop: 8.0);
    if (hitImg != null) {
      _editorController.selectPage(pageIndex);
      _editorController.selectImage(hitImg.id);
      return true;
    }

    final hitBox = _hitTestTextBox(page, localPosition, slop: 8.0);
    if (hitBox != null) {
      _editorController.selectPage(pageIndex);
      _editorController.selectTextBox(hitBox.id);
      return true;
    }

    if (allowStickerSelect) {
      final hitGroupId = _editorController.hitTestElementGroupAt(
        pageIndex,
        localPosition,
      );
      if (hitGroupId != null) {
        _editorController.selectElementGroup(hitGroupId, pageIndex: pageIndex);
        return true;
      }
    }

    if (_editorController.selectedImageId != null ||
        _editorController.selectedTextBoxId != null ||
        _editorController.selectedElementGroupId != null) {
      _editorController.clearMediaSelections();
    }
    return false;
  }

  void _onPagePointerDown(int pageIndex, PointerDownEvent event) {
    final pencilOnly = widget.controller.settings.applePencilOnly;
    final stylus = _isStylus(event.kind);
    if (_suppressedMediaPointers.contains(event.pointer)) {
      return;
    }
    if (event.kind == PointerDeviceKind.mouse &&
        (event.buttons & kPrimaryMouseButton) == 0) {
      return;
    }

    final pageList = _editorController.pages;
    final targetPage = (pageIndex >= 0 && pageIndex < pageList.length)
        ? pageList[pageIndex]
        : null;
    final isCurrentLassoPage = targetPage != null &&
        _editorController.currentPage?.id == targetPage.id &&
        _editorController.isLassoMode;
    final hitsActiveLasso = _lassoTransformPointerId == null &&
        isCurrentLassoPage &&
        _editorController.lassoSelection != null &&
        (_editorController.hitTestSelectionHandle(event.localPosition) != null ||
            _editorController.hitTestSelectionBody(event.localPosition));

    if (hitsActiveLasso) {
      _clearPendingTap();
      if (_editorController.selectedImageId != null ||
          _editorController.selectedTextBoxId != null ||
          _editorController.selectedElementGroupId != null) {
        _editorController.clearMediaSelections();
      }
      _viewportDownPointers.add(event.pointer);
      _downPointers.add(event.pointer);
      _lassoTransformPointerId = event.pointer;
      _activePointerId = event.pointer;
      _activePointerIsStylus = stylus;
      _syncViewportLock();
      _editorController.startStroke(
        event.localPosition,
        event,
        bypassPanMode: true,
      );
      return;
    }

    if (targetPage != null && !isCurrentLassoPage) {
      final selImgId = _editorController.selectedImageId;
      final selBoxId = _editorController.selectedTextBoxId;
      final selGroupBounds =
          _editorController.selectedElementPageId == targetPage.id
              ? _editorController.selectedElementGroupBounds
              : null;
      final touchesSelectedObject =
          (selImgId != null &&
              targetPage.images.any(
                (PageImage img) =>
                    img.id == selImgId &&
                    img.contains(event.localPosition, slop: 24),
              )) ||
          (selBoxId != null &&
              targetPage.textBoxes.any(
                (PageTextBox box) =>
                    box.id == selBoxId &&
                    box.contains(event.localPosition, slop: 24),
              )) ||
          (selGroupBounds != null &&
              selGroupBounds.inflate(24).contains(event.localPosition));
      if (touchesSelectedObject) {
        return;
      }

      // Text mode allows BOTH hand and Pencil taps to insert/focus TextBoxes,
      // even when Apple Pencil Only palm rejection is enabled.
      if (_editorController.isTextMode && !_editorController.isPanMode) {
        final hitsMedia = _hitTestImage(targetPage, event.localPosition) != null ||
            _hitTestTextBox(targetPage, event.localPosition) != null;
        if (!hitsMedia && _viewportDownPointers.length <= 1) {
          _pendingTapPointer = event.pointer;
          _pendingTapPageIndex = pageIndex;
          _pendingTapPosition = event.localPosition;
          _pendingTapMaxTravel = 0.0;
          _pendingTapIsTextCreate = true;
          _pendingTapStartedInk = false;
        }
        return;
      }
    }

    // Palm rejection only blocks stray finger ink drawing — still allow
    // stationary finger taps to select images, text boxes, stickers, or
    // dismiss an active lasso selection.
    if (pencilOnly && !stylus) {
      _pendingTapPointer = event.pointer;
      _pendingTapPageIndex = pageIndex;
      _pendingTapPosition = event.localPosition;
      _pendingTapMaxTravel = 0.0;
      _pendingTapIsTextCreate = false;
      _pendingTapStartedInk = false;
      _pendingTapClearLasso =
          isCurrentLassoPage && _editorController.lassoSelection != null;
      return;
    }

    _viewportDownPointers.add(event.pointer);
    _downPointers.add(event.pointer);
    if (_viewportDownPointers.length > 1 || _downPointers.length > 1) {
      _activePointerId = null;
      _activePointerIsStylus = false;
      _lassoTransformPointerId = null;
      _clearPendingTap();
      _setStylusViewportLocked(false);
      _editorController.cancelStroke();
      return;
    }

    if (_editorController.selectedImageId != null ||
        _editorController.selectedTextBoxId != null ||
        _editorController.selectedElementGroupId != null) {
      _editorController.clearMediaSelections();
    }

    _pendingTapPointer = event.pointer;
    _pendingTapPageIndex = pageIndex;
    _pendingTapPosition = event.localPosition;
    _pendingTapMaxTravel = 0.0;
    _pendingTapIsTextCreate = false;
    _pendingTapStartedInk = true;
    _pendingTapClearLasso = false;

    _editorController.selectPageForStroke(pageIndex);
    _activePointerId = event.pointer;
    _activePointerIsStylus = stylus;
    _setStylusViewportLocked(pencilOnly && stylus);
    widget.controller.setWritingActive(true);
    _searchIndexer.notifyWritingActivity();
    _editorController.startStroke(
      event.localPosition,
      event,
      bypassPanMode: stylus,
    );
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (_pendingTapPointer == event.pointer && _pendingTapPosition != null) {
      final travel = (event.localPosition - _pendingTapPosition!).distance;
      if (travel > _pendingTapMaxTravel) {
        _pendingTapMaxTravel = travel;
      }
      if (_pendingTapIsTextCreate && travel > 10.0) {
        _clearPendingTap();
      }
    }
    if (_lassoTransformPointerId == event.pointer) {
      _editorController.updateStroke(
        event.localPosition,
        event,
        bypassPanMode: true,
      );
      return;
    }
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
    if (_suppressedMediaPointers.remove(event.pointer)) {
      if (_pendingTapPointer == event.pointer) {
        _clearPendingTap();
      }
      return;
    }

    if (_lassoTransformPointerId == event.pointer) {
      _lassoTransformPointerId = null;
      _activePointerId = null;
      _activePointerIsStylus = false;
      _clearPendingTap();
      _syncViewportLock();
      _editorController.endStroke(
        localPosition: event.localPosition,
        event: event,
      );
      return;
    }

    if (_pendingTapPointer == event.pointer) {
      final pageIdx = _pendingTapPageIndex;
      final tapPos = _pendingTapPosition;
      final maxTravel = _pendingTapMaxTravel;
      final isTextCreate = _pendingTapIsTextCreate;
      final startedInk = _pendingTapStartedInk;
      final clearLasso = _pendingTapClearLasso;
      _clearPendingTap();

      if (isTextCreate &&
          pageIdx != null &&
          tapPos != null &&
          (event.localPosition - tapPos).distance <= 10.0) {
        unawaited(_handleCreateTextBoxAt(pageIdx, tapPos));
        return;
      }

      if (!startedInk && pageIdx != null && tapPos != null && maxTravel < 6.0) {
        if (clearLasso) {
          _editorController.clearLassoSelection();
          return;
        }
        _handleStationaryObjectTap(
          pageIdx,
          tapPos,
          allowStickerSelect: true,
        );
        return;
      }

      if (startedInk &&
          pageIdx != null &&
          tapPos != null &&
          maxTravel < 6.0 &&
          !_editorController.isPanMode &&
          !_editorController.isLassoMode &&
          !_editorController.isTapeMode) {
        final pencilOnly = widget.controller.settings.applePencilOnly;
        final allowSticker = !pencilOnly || !_activePointerIsStylus;
        final pageList = _editorController.pages;
        final targetPage = (pageIdx >= 0 && pageIdx < pageList.length)
            ? pageList[pageIdx]
            : null;
        final hasTarget = targetPage != null &&
            (_hitTestImage(targetPage, tapPos) != null ||
                _hitTestTextBox(targetPage, tapPos) != null ||
                (allowSticker &&
                    _editorController.hitTestElementGroupAt(pageIdx, tapPos) !=
                        null));
        if (hasTarget) {
          _activePointerId = null;
          _activePointerIsStylus = false;
          _setStylusViewportLocked(false);
          _editorController.cancelStroke();
          _handleStationaryObjectTap(
            pageIdx,
            tapPos,
            allowStickerSelect: allowSticker,
          );
          return;
        }
      }
    }

    if (_activePointerId == event.pointer) {
      _activePointerId = null;
      _activePointerIsStylus = false;
      _setStylusViewportLocked(false);
      _editorController.endStroke(
        localPosition: event.localPosition,
        event: event,
      );
      widget.controller.setWritingActive(false);
    }
  }

  void _onPointerCancel(PointerCancelEvent event) {
    _downPointers.remove(event.pointer);
    _viewportDownPointers.remove(event.pointer);
    _suppressedMediaPointers.remove(event.pointer);
    if (_pendingTapPointer == event.pointer) {
      _clearPendingTap();
    }
    if (_lassoTransformPointerId == event.pointer) {
      _lassoTransformPointerId = null;
      _activePointerId = null;
      _activePointerIsStylus = false;
      _syncViewportLock();
      _editorController.cancelStroke();
      return;
    }
    if (_activePointerId == event.pointer) {
      _activePointerId = null;
      _activePointerIsStylus = false;
      _setStylusViewportLocked(false);
      _editorController.cancelStroke();
      widget.controller.setWritingActive(false);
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

    // 3b. Live direct-touch sticker transformed preview strokes during move/resize.
    if (_editorController.selectedElementPageId == page.id &&
        _editorController.isTransformingSticker) {
      final fromBounds = _editorController.selectedElementGroupBounds;
      final toBounds = _editorController.stickerPreviewToBounds;
      final previewDelta = _editorController.stickerPreviewDelta;
      if (fromBounds != null) {
        for (final stroke
            in _editorController.getSelectedElementGroupStrokes()) {
          final preview = transformStroke(
            stroke,
            delta: toBounds == null ? previewDelta : Offset.zero,
            fromBounds: toBounds == null ? null : fromBounds,
            toBounds: toBounds,
          );
          drawStroke(canvas, preview, isDarkPaper: isDarkPaper);
        }
      }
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
    _editorController.paintActiveStroke(
      canvas,
      size,
      layerOpacity: layer.opacity,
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
      animation: _structureRevision,
      builder: (BuildContext context, _) {
        final notebook = _editorController.notebook;
        final pages = _editorController.pages;
        final page = _editorController.currentPage;

        if (notebook == null || page == null || notebook.isTrashed) {
          return Scaffold(
            backgroundColor: tokens.canvasBackground,
            body: SafeArea(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      notebook != null && notebook.isTrashed
                          ? 'Notebook is in Trash'
                          : 'Notebook not found',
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

        // Keep cached baked pictures bounded to the visible ± 1 page window.
        _prunePictureCacheToWindow(_pageMetrics, _visiblePageRangeNotifier.value);

        final dockEdge = widget.controller.settings.toolbarDockEdge;
        final isVerticalRail = dockEdge == ToolbarDockEdge.left ||
            dockEdge == ToolbarDockEdge.right;
        final toolbar = Padding(
          padding: isVerticalRail
              ? const EdgeInsets.symmetric(horizontal: 4, vertical: 6)
              : const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          child: RepaintBoundary(
            child: ListenableBuilder(
              listenable: Listenable.merge(<Listenable>[
                widget.controller,
                _editorController,
              ]),
              builder: (BuildContext context, _) {
                return DockableToolbar(
                  noteflowController: widget.controller,
                  editorController: _editorController,
                  onBack: _handleBack,
                  onResetZoom: _resetZoom,
                  onOpenPageGrid: () => setState(() => _isPageGridOpen = true),
                  onInsertImage: () => unawaited(_handleInsertImage()),
                  onCameraScan: () => unawaited(_handleCameraScan()),
                  onRecordOnPage: () {
                    final cur = _editorController.currentPage;
                    if (cur != null) {
                      _openPageAudioBar(
                        cur,
                        _editorController.currentPageIndex,
                        autoStartRecording: true,
                      );
                    }
                  },
                  resolveStampCenter: _resolveStampCenterForPage,
                  toggleColorPaletteListenable: _toggleColorPaletteSignal,
                );
              },
            ),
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
                  if (_editorController.isLassoMode &&
                      _editorController.hasLassoClipboard &&
                      _editorController.lassoSelection == null)
                    Positioned(
                      left: 12,
                      right: 12,
                      bottom: math.max(
                        64.0,
                        MediaQuery.paddingOf(context).bottom + 58.0,
                      ),
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: Material(
                          color: Colors.transparent,
                          child: FilledButton.icon(
                            key: const ValueKey<String>(
                              'canvas-paste-selection-pill',
                            ),
                            onPressed: () {
                              final cur = _editorController.currentPage;
                              final center = cur != null
                                  ? _resolveStampCenterForPage(cur)
                                  : null;
                              _editorController.pasteLassoClipboard(
                                targetCenter: center,
                              );
                            },
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(116, 44),
                            ),
                            icon: const Icon(
                              Icons.content_paste_rounded,
                              size: 18,
                            ),
                            label: const Text('Paste'),
                          ),
                        ),
                      ),
                    ),
                  Positioned(
                    left: 12,
                    right: 12,
                    bottom: math.max(12.0, MediaQuery.paddingOf(context).bottom + 6.0),
                    child: Align(
                      alignment: Alignment.bottomRight,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: math.max(120.0, stageSize.width - 24.0),
                        ),
                        child: RepaintBoundary(
                          child: ListenableBuilder(
                            listenable: Listenable.merge(<Listenable>[
                              widget.controller,
                              _editorController,
                            ]),
                            builder: (BuildContext context, _) {
                              final curPage = _editorController.currentPage ?? page;
                              return PageControlsBar(
                                editorController: _editorController,
                                onInsertPdf: _handleInsertPdfPages,
                                showSmartPdfDarkToggle: curPage.isPdfPage &&
                                    tokens.mode == AppThemeMode.oledDark,
                                smartPdfDarkMode:
                                    widget.controller.settings.smartPdfDarkMode,
                                onToggleSmartPdfDarkMode: () => widget.controller
                                    .setSmartPdfDarkMode(
                                  !widget.controller.settings.smartPdfDarkMode,
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (_floatingAudioPageId != null)
                    Positioned(
                      top: dockEdge == ToolbarDockEdge.floating ? 72.0 : 10.0,
                      left: 12,
                      right: 12,
                      child: Align(
                        alignment: stageSize.width >= 600
                            ? Alignment.topRight
                            : Alignment.topCenter,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: math.min(
                              420.0,
                              math.max(0.0, stageSize.width - 24.0),
                            ),
                          ),
                          child: RepaintBoundary(
                            child: PageAudioFloatingBar(
                              editorController: _editorController,
                              audioStorage: widget.controller.audioStorage,
                              pageId: _floatingAudioPageId!,
                              pageNumber: _floatingAudioPageNumber,
                              autoStartRecording: _floatingAudioAutoRecord,
                              autoRecordRequestId: _floatingAudioRecordRequestId,
                              alignment: stageSize.width >= 600
                                  ? Alignment.topRight
                                  : Alignment.topCenter,
                              recorderService: widget.audioRecorderService,
                              playerService: widget.audioPlayerService,
                              onClose: _closePageAudioBar,
                            ),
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
                        child: RepaintBoundary(
                          child: AudioBar(
                            editorController: _editorController,
                            audioStorage: widget.controller.audioStorage,
                            recorderService: widget.audioRecorderService,
                            playerService: widget.audioPlayerService,
                            onClose: () => _editorController.setAudioBarOpen(false),
                          ),
                        ),
                      ),
                    ),
                  if (dockEdge == ToolbarDockEdge.floating)
                    ListenableBuilder(
                      listenable: Listenable.merge(<Listenable>[
                        widget.controller,
                        _editorController,
                      ]),
                      builder: (BuildContext context, _) {
                        return FloatingToolbarHost(
                          stageSize: stageSize,
                          noteflowController: widget.controller,
                          editorController: _editorController,
                          onBack: _handleBack,
                          onResetZoom: _resetZoom,
                          onOpenPageGrid: () =>
                              setState(() => _isPageGridOpen = true),
                          onInsertImage: () => unawaited(_handleInsertImage()),
                          onCameraScan: () => unawaited(_handleCameraScan()),
                          onRecordOnPage: () {
                            final cur = _editorController.currentPage;
                            if (cur != null) {
                              _openPageAudioBar(
                                cur,
                                _editorController.currentPageIndex,
                                autoStartRecording: true,
                              );
                            }
                          },
                          resolveStampCenter: _resolveStampCenterForPage,
                          toggleColorPaletteListenable: _toggleColorPaletteSignal,
                        );
                      },
                    ),
                  if (_editorController.isLayersDrawerOpen)
                    Positioned(
                      top: 0,
                      bottom: 0,
                      right: 0,
                      child: ListenableBuilder(
                        listenable: _editorController,
                        builder: (BuildContext context, _) {
                          return LayersDrawer(
                            editorController: _editorController,
                            maxWidth: maxDrawerWidth,
                          );
                        },
                      ),
                    ),
                  if (_editorController.isOutlineDrawerOpen)
                    Positioned(
                      top: 0,
                      bottom: 0,
                      right: 0,
                      child: ListenableBuilder(
                        listenable: _editorController,
                        builder: (BuildContext context, _) {
                          return OutlineDrawer(
                            editorController: _editorController,
                            maxWidth: maxDrawerWidth,
                          );
                        },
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
            bottom: false,
            child: Stack(
              children: <Widget>[
                Column(
                  children: <Widget>[
                    RepaintBoundary(
                      child: _OpenNotebookTabsStrip(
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
                        onInsertImage: () => unawaited(_handleInsertImage()),
                        onExportPdf: () => unawaited(_handleExportPdf()),
                        onOpenGlobalSearch: () => unawaited(_openGlobalSearch()),
                      ),
                    ),
                    Expanded(child: dockBody),
                  ],
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    ignoring: !_isPageGridOpen,
                    child: AnimatedSwitcher(
                      duration: MotionTokens.resolveDuration(
                        context,
                        MotionTokens.gridOverlay,
                      ),
                      switchInCurve: MotionTokens.power3Out,
                      switchOutCurve: MotionTokens.power3Out,
                      transitionBuilder: (
                        Widget child,
                        Animation<double> animation,
                      ) {
                        if (MotionTokens.isDisabled(context)) {
                          return child;
                        }
                        return FadeTransition(
                          opacity: animation,
                          child: ScaleTransition(
                            scale: Tween<double>(begin: 0.96, end: 1.0)
                                .animate(animation),
                            child: child,
                          ),
                        );
                      },
                      child: _isPageGridOpen
                          ? PageGridOverlay(
                              key: const ValueKey<String>('page-grid-open'),
                              noteflowController: widget.controller,
                              editorController: _editorController,
                              imageStorage: widget.controller.imageStorage,
                              onClose: () =>
                                  setState(() => _isPageGridOpen = false),
                              onOpenNotebook: _switchToNotebook,
                            )
                          : const SizedBox.shrink(
                              key: ValueKey<String>('page-grid-closed'),
                            ),
                    ),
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

              final hideLasso = _editorController.currentPage?.id == page.id &&
                  _editorController.isTransformingSelection &&
                  _editorController.lassoSelection != null;
              final hideSticker = _editorController.selectedElementPageId ==
                      page.id &&
                  _editorController.isTransformingSticker;
              final Set<String> hiddenIds = (hideLasso || hideSticker)
                  ? <String>{
                      if (hideLasso) ..._editorController.lassoSelection!.strokeIds,
                      if (hideSticker)
                        for (final s
                            in _editorController.getSelectedElementGroupStrokes())
                          s.id,
                    }
                  : const <String>{};
              final imagesInteractive = !_editorController.isPanMode &&
                  _editorController.isTextMode;
              final hasSelectedImageOnPage =
                  _editorController.selectedImageId != null &&
                      page.images.any(
                        (PageImage img) =>
                            img.id == _editorController.selectedImageId,
                      );
              final keepImagesInBackdrop =
                  !imagesInteractive && !hasSelectedImageOnPage;
              final pageImagesLayer = PageImagesLayer(
                page: page,
                imageStorage: widget.controller.imageStorage,
                bytesCache: _sharedImageBytesCache,
                selectedImageId: _editorController.selectedImageId,
                interactive: imagesInteractive,
                onSelectImage: (String id) {
                  _editorController.selectPage(pageIndex);
                  _editorController.selectImage(id);
                },
                onUpdateImage: (PageImage updated) =>
                    _editorController.updatePageImage(
                  updated,
                  pageIndex: pageIndex,
                ),
                onCopyTextFromImage: _handleOcrCopyText,
                onInsertTextFromImage: (PageImage img, Uint8List? bytes) =>
                    _handleOcrInsertTextBox(page, pageIndex, img, bytes),
                onCropImage: (PageImage img, Uint8List? bytes) =>
                    _handleCropExistingImage(pageIndex, img, bytes),
                onDeleteImage: (PageImage img) =>
                    _editorController.deletePageImage(
                  img.id,
                  pageIndex: pageIndex,
                ),
                onPointerDownConsumed: (int pointer) =>
                    _suppressedMediaPointers.add(pointer),
                onObjectDragChanged: _setObjectDragActive,
              );
              final pageAudioNotes = widget.controller
                      .findNotebook(_activeNotebookId)
                      ?.audioNotes
                      .where((AudioNote n) => n.pageId == page.id)
                      .toList(growable: false) ??
                  const <AudioNote>[];
              return Stack(
                children: <Widget>[
                  // Layer (a): Static paper / PDF / non-editing PageImage backdrop.
                  RepaintBoundary(
                    child: Stack(
                      children: <Widget>[
                        CustomPaint(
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
                        if (page.isPdfPage)
                          PdfPageBackdrop(
                            pdfStorage: widget.controller.pdfStorage,
                            pdfDocumentId: page.pdfDocumentId!,
                            pdfPageNumber: page.pdfPageNumber!,
                            size: logicalSize,
                            invertColors: invertPdf,
                            fallbackPaperColor: paperColor,
                          ),
                        if (keepImagesInBackdrop) pageImagesLayer,
                      ],
                    ),
                  ),
                  // Layer (b): Committed ink strokes backed by LayerPictureCache.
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
                  // Layer (c): Live active stroke layer (per-page listenable).
                  RepaintBoundary(
                    child: CustomPaint(
                      size: logicalSize,
                      painter: ActiveStrokePainter(
                        repaint: _editorController
                            .activeStrokeListenableForPage(page.id),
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
                  if (!keepImagesInBackdrop) pageImagesLayer,
                  AnimatedBuilder(
                    animation: _editorController.activeStrokeListenableForPage(
                      page.id,
                    ),
                    builder: (BuildContext context, _) {
                      final isCurrentLassoPage =
                          _editorController.currentPage?.id == page.id &&
                              _editorController.isLassoMode;
                      final sel = isCurrentLassoPage
                          ? _editorController.lassoSelection
                          : null;
                      final isTransforming = isCurrentLassoPage &&
                          _editorController.isTransformingSelection;
                      return PageTextBoxesLayer(
                        page: page,
                        selectedTextBoxId: _editorController.selectedTextBoxId,
                        interactive: !_editorController.isPanMode &&
                            _editorController.isTextMode,
                        onSelectTextBox: (String id) {
                          _editorController.selectPage(pageIndex);
                          _editorController.selectTextBox(id);
                        },
                        onUpdateTextBox: (PageTextBox updated) =>
                            _editorController.updatePageTextBox(
                          updated,
                          pageIndex: pageIndex,
                        ),
                        onEditTextBox: (PageTextBox box) =>
                            _handleEditTextBox(box, pageIndex),
                        onDeleteTextBox: (PageTextBox box) =>
                            _editorController.deletePageTextBox(
                          box.id,
                          pageIndex: pageIndex,
                        ),
                        onPointerDownConsumed: (int pointer) =>
                            _suppressedMediaPointers.add(pointer),
                        onObjectDragChanged: _setObjectDragActive,
                        lassoSelectedTextBoxIds:
                            sel?.textBoxIds ?? const <String>{},
                        lassoPreviewDelta: isTransforming
                            ? _editorController.lassoPreviewDelta
                            : Offset.zero,
                        lassoPreviewFromBounds: sel?.bounds,
                        lassoPreviewToBounds: isTransforming
                            ? _editorController.lassoPreviewToBounds
                            : null,
                      );
                    },
                  ),
                  DirectStickerOverlay(
                    page: page,
                    editorController: _editorController,
                    onPointerDownConsumed: (int pointer) =>
                        _suppressedMediaPointers.add(pointer),
                    onObjectDragChanged: _setObjectDragActive,
                  ),
                  if (pageAudioNotes.isNotEmpty)
                    Positioned(
                      top: 10,
                      right: 10,
                      child: Listener(
                        behavior: HitTestBehavior.translucent,
                        onPointerDown: (PointerDownEvent e) =>
                            _suppressedMediaPointers.add(e.pointer),
                        child: _PageAudioBadge(
                          pageId: page.id,
                          clipCount: pageAudioNotes.length,
                          isActive: _editorController.activeAudioPageId ==
                              page.id,
                          onTap: () => _openPageAudioBar(page, pageIndex),
                        ),
                      ),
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
        !_objectDragActive &&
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
              surfaceSize: _infiniteCanvasSize,
              displaySize: _infiniteCanvasSize,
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
            child: ListenableBuilder(
              key: ValueKey<String>('page-host-${currentPage.id}'),
              listenable: _editorController.committedPageListenable(
                currentPage.id,
              ),
              builder: (BuildContext context, _) {
                final latestPage =
                    _editorController.currentPage ?? currentPage;
                return _buildPageSurface(
                  context,
                  latestPage,
                  0,
                  _infiniteCanvasSize,
                  tokens,
                  true,
                );
              },
            ),
          );
        } else {
          final stageWidth = viewportSize.width;
          final stageHeight = viewportSize.height;
          final metrics = <_PageLayoutMetric>[];
          var cursorY = 0.0;
          for (var i = 0; i < pages.length; i++) {
            final p = pages[i];
            final displaySize = p.displayLogicalSize;
            final scale = stageWidth / math.max(1.0, displaySize.width);
            final effectiveDisplayHeight = p.isPdfPage
                ? displaySize.height
                : math.max(
                    displaySize.height,
                    stageHeight / math.max(0.01, scale),
                  );
            final renderedHeight = scale * effectiveDisplayHeight;
            final base = p.effectiveLogicalSize;
            final surfaceSize = p.isPdfPage
                ? base
                : (p.rotationQuarterTurns.isOdd
                    ? Size(
                        math.max(base.width, effectiveDisplayHeight),
                        base.height,
                      )
                    : Size(
                        base.width,
                        math.max(base.height, effectiveDisplayHeight),
                      ));
            final effectiveDisplaySize = Size(
              displaySize.width,
              effectiveDisplayHeight,
            );
            metrics.add(
              _PageLayoutMetric(
                index: i,
                top: cursorY,
                height: renderedHeight,
                stageWidth: stageWidth,
                surfaceSize: surfaceSize,
                displaySize: effectiveDisplaySize,
                page: p,
              ),
            );
            cursorY += renderedHeight;
            if (i < pages.length - 1) {
              cursorY += _pageGap;
            }
          }
          _pageMetrics = metrics;
          _lastTotalStackHeight = cursorY + _pageGap + _footerHeight;
          final pendingJump = _pendingPageJumpIndex;
          if (pendingJump != null && pendingJump < metrics.length) {
            _pendingPageJumpIndex = null;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted) {
                return;
              }
              _onPageJumpRequested();
            });
          } else {
            final expectedRange = _computeVisiblePageRange(
              _transformationController.value,
              viewportSize,
              metrics,
            );
            final currentRange = _visiblePageRangeNotifier.value;
            if (expectedRange.start != currentRange.start ||
                expectedRange.end != currentRange.end) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted) {
                  return;
                }
                final latestRange = _computeVisiblePageRange(
                  _transformationController.value,
                  _lastViewportSize,
                  _pageMetrics,
                );
                if (latestRange.start != _visiblePageRangeNotifier.value.start ||
                    latestRange.end != _visiblePageRangeNotifier.value.end) {
                  _visiblePageRangeNotifier.value = latestRange;
                  _prunePictureCacheToWindow(_pageMetrics, latestRange);
                }
              });
            }
          }

          canvasInteractiveChild = SizedBox(
            width: stageWidth,
            child: ValueListenableBuilder<({int start, int end})>(
              valueListenable: _visiblePageRangeNotifier,
              builder: (
                BuildContext context,
                ({int start, int end}) visibleRange,
                _,
              ) {
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    for (var i = 0; i < metrics.length; i++) ...<Widget>[
                      SizedBox(
                        width: stageWidth,
                        height: metrics[i].height,
                        child: (i >= visibleRange.start &&
                                i <= visibleRange.end)
                            ? DecoratedBox(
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
                                    quarterTurns:
                                        metrics[i].page.rotationQuarterTurns,
                                    child: ListenableBuilder(
                                      key: ValueKey<String>(
                                        'page-host-${metrics[i].page.id}',
                                      ),
                                      listenable: _editorController
                                          .committedPageListenable(
                                        metrics[i].page.id,
                                      ),
                                      builder: (BuildContext context, _) {
                                        final currentList =
                                            _editorController.pages;
                                        final latestPage = i < currentList.length
                                            ? currentList[i]
                                            : metrics[i].page;
                                        return _buildPageSurface(
                                          context,
                                          latestPage,
                                          i,
                                          metrics[i].surfaceSize,
                                          tokens,
                                          false,
                                        );
                                      },
                                    ),
                                  ),
                                ),
                              )
                            : DecoratedBox(
                                decoration: BoxDecoration(
                                  color: metrics[i].page.paperColorValue ==
                                          kThemePaperColorSentinel
                                      ? tokens.paperSurface
                                      : Color(metrics[i].page.paperColorValue),
                                  border: Border(
                                    bottom: BorderSide(
                                      color: tokens.hairlineDivider,
                                      width: tokens.hairlineWidth,
                                    ),
                                  ),
                                ),
                              ),
                      ),
                      if (i < metrics.length - 1)
                        const SizedBox(height: _pageGap),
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
                  ],
                );
              },
            ),
          );
        }

        // Always claim stylus/inverted-stylus ahead of InteractiveViewer's
        // pan/scale gesture recognizers so stroke start is instantaneous.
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

        return Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: _onViewportPointerDown,
          onPointerUp: _onViewportPointerUp,
          onPointerCancel: _onViewportPointerCancel,
          child: ValueListenableBuilder<bool>(
            valueListenable: _viewportLockedNotifier,
            child: canvasInteractiveChild,
            builder: (BuildContext context, bool viewportLocked, Widget? child) {
              final lockViewport = viewportLocked;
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
    required this.onInsertImage,
    required this.onExportPdf,
    required this.onOpenGlobalSearch,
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
  final VoidCallback onInsertImage;
  final VoidCallback onExportPdf;
  final VoidCallback onOpenGlobalSearch;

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
            message: 'Global Search',
            child: IconButton(
              key: const ValueKey<String>('editor-global-search-button'),
              onPressed: onOpenGlobalSearch,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              icon: Icon(
                Icons.manage_search_rounded,
                size: 20,
                color: tokens.secondaryText,
              ),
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
                case 'insert_image':
                  onInsertImage();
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
                value: 'insert_image',
                child: Text('Insert & Crop Image'),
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
                case 'insert_image':
                  onInsertImage();
                case 'paste_text':
                  unawaited(editorController.pasteClipboardTextAsBox());
                case 'export_pdf':
                  onExportPdf();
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
                value: 'insert_image',
                child: Text('Insert & Crop Image'),
              ),
              PopupMenuItem<String>(
                value: 'paste_text',
                child: Text('Paste Text from Clipboard'),
              ),
              PopupMenuItem<String>(
                value: 'export_pdf',
                child: Text('Export (PDF / HTML)'),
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
        final estimatedWidth = math.min(276.0, maxPillWidth);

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
          child: RepaintBoundary(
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
                        message: 'Copy selection',
                        child: IconButton(
                          key: const ValueKey<String>('lasso-copy-button'),
                          onPressed: () {
                            if (editorController.copySelection() &&
                                context.mounted) {
                              ScaffoldMessenger.of(context)
                                ..hideCurrentSnackBar()
                                ..showSnackBar(
                                  SnackBar(
                                    behavior: SnackBarBehavior.floating,
                                    width: math.min(
                                      220.0,
                                      math.max(
                                        120.0,
                                        MediaQuery.sizeOf(context).width - 32.0,
                                      ),
                                    ),
                                    content: const Text(
                                      'Copied to clipboard',
                                      textAlign: TextAlign.center,
                                    ),
                                    duration: const Duration(milliseconds: 1400),
                                  ),
                                );
                            }
                          },
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 44,
                            minHeight: 44,
                          ),
                          icon: Icon(
                            Icons.content_copy_rounded,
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
                            Icons.copy_all_outlined,
                            size: 19,
                            color: tokens.primaryText,
                          ),
                        ),
                      ),
                      Tooltip(
                        message: 'Save Element',
                        child: IconButton(
                          key: const ValueKey<String>(
                            'lasso-save-element-button',
                          ),
                          onPressed: () async {
                            final strokes =
                                editorController.getSelectedStrokes();
                            final textBoxes =
                                editorController.getSelectedTextBoxes();
                            if (strokes.isEmpty && textBoxes.isEmpty) {
                              return;
                            }
                            final result = await showSaveElementDialog(
                              context,
                              defaultName:
                                  'Element ${noteflowController.savedElements.length + 1}',
                              existingCategories:
                                  noteflowController.elementCategories,
                            );
                            if (result == null) {
                              return;
                            }
                            final saved =
                                noteflowController.saveElementFromStrokes(
                              name: result.name,
                              category: result.category,
                              strokes: strokes,
                              textBoxes: textBoxes,
                            );
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    'Saved "${saved.name}" to Elements.',
                                  ),
                                ),
                              );
                            }
                          },
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 44,
                            minHeight: 44,
                          ),
                          icon: Icon(
                            Icons.bookmark_add_outlined,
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
          ),
        );
      },
    );
  }
}

class _PageAudioBadge extends StatefulWidget {
  const _PageAudioBadge({
    required this.pageId,
    required this.clipCount,
    required this.isActive,
    required this.onTap,
  });

  final String pageId;
  final int clipCount;
  final bool isActive;
  final VoidCallback onTap;

  @override
  State<_PageAudioBadge> createState() => _PageAudioBadgeState();
}

class _PageAudioBadgeState extends State<_PageAudioBadge>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncPulse();
  }

  @override
  void didUpdateWidget(covariant _PageAudioBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isActive != widget.isActive) {
      _syncPulse();
    }
  }

  void _syncPulse() {
    final shouldPulse = widget.isActive && !MotionTokens.isDisabled(context);
    if (shouldPulse) {
      if (!_pulseController.isAnimating) {
        _pulseController.repeat(reverse: true);
      }
    } else {
      if (_pulseController.isAnimating) {
        _pulseController.stop();
      }
      _pulseController.value = 0.0;
    }
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final disabled = MotionTokens.isDisabled(context);
    final showPulse = widget.isActive && !disabled;

    return Tooltip(
      message: 'Page audio (${widget.clipCount})',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: ValueKey<String>('page-audio-badge-${widget.pageId}'),
          borderRadius: BorderRadius.circular(22),
          onTap: widget.onTap,
          child: Stack(
            alignment: Alignment.center,
            children: <Widget>[
              if (showPulse)
                Positioned.fill(
                  child: RepaintBoundary(
                    child: AnimatedBuilder(
                      animation: _pulseController,
                      builder: (BuildContext context, _) {
                        final opacity = 0.25 + (_pulseController.value * 0.65);
                        return IgnorePointer(
                          child: Container(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(22),
                              border: Border.all(
                                color: tokens.accent.withValues(alpha: opacity),
                                width: 2.5,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              Container(
                constraints: const BoxConstraints(
                  minWidth: 44,
                  minHeight: 44,
                ),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: tokens.floatingToolbarSurface.withValues(alpha: 0.92),
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(
                    color: tokens.accent.withValues(alpha: 0.6),
                    width: tokens.hairlineWidth,
                  ),
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                      color: tokens.shadowColor,
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(
                      Icons.graphic_eq_rounded,
                      size: 18,
                      color: tokens.accent,
                    ),
                    if (widget.clipCount > 1) ...<Widget>[
                      const SizedBox(width: 4),
                      Text(
                        '${widget.clipCount}',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                              color: tokens.accent,
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
