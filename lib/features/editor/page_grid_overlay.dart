import 'dart:async' show Timer, unawaited;
import 'dart:collection' show LinkedHashMap;
import 'dart:math' as math;

import 'package:flutter/foundation.dart'
    show ChangeNotifier, ValueListenable, listEquals;
import 'package:flutter/scheduler.dart' show SchedulerBinding;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme_tokens.dart';
import '../../core/theme/motion_tokens.dart';
import '../../core/theme/paper_color_resolver.dart';
import '../../models/models.dart';
import '../../state/noteflow_controller.dart';
import '../../storage/image_storage.dart';
import '../../storage/notebook_backup.dart';
import '../../storage/pdf_storage.dart';
import '../export/notebook_export_coordinator.dart';
import 'editor_controller.dart';
import 'ink/layer_picture_cache.dart';
import 'ink_canvas_painter.dart';
import 'paper_template_painter.dart';
import 'pdf/pdf_color_filter.dart';
import 'pdf/pdf_thumbnail_cache.dart';
import 'study/tape_painter.dart';

class PageGridOverlay extends StatefulWidget {
  const PageGridOverlay({
    super.key,
    required this.noteflowController,
    required this.editorController,
    required this.onClose,
    this.onOpenNotebook,
    this.imageStorage,
    this.pdfStorage,
    this.pdfThumbnailCache,
    this.inkPictureCache,
  });

  final NoteflowController noteflowController;
  final EditorController editorController;
  final VoidCallback onClose;
  final ValueChanged<String>? onOpenNotebook;
  final ImageStorage? imageStorage;
  final PdfStorage? pdfStorage;
  final PdfThumbnailCache? pdfThumbnailCache;
  final LayerPictureCache? inkPictureCache;

  @override
  State<PageGridOverlay> createState() => _PageGridOverlayState();
}

class _SelectionNotifier extends ValueNotifier<bool> {
  _SelectionNotifier(super.value);

  bool get isObserved => hasListeners;
}

class _ImageRefNotifier extends ChangeNotifier {
  bool get isObserved => hasListeners;

  void notifyUpdated() => notifyListeners();
}

class _BoundedPageImageCache {
  _BoundedPageImageCache({this.maxEntries = 32});

  final int maxEntries;
  final LinkedHashMap<String, Uint8List?> _entries =
      LinkedHashMap<String, Uint8List?>();
  final Set<String> _inFlight = <String>{};
  final Map<String, _ImageRefNotifier> _notifiers =
      <String, _ImageRefNotifier>{};
  bool _disposed = false;

  int get entryCount => _entries.length;

  ChangeNotifier listenableFor(String refId) {
    return _notifiers.putIfAbsent(refId, _ImageRefNotifier.new);
  }

  bool containsKey(String refId) => _entries.containsKey(refId);

  Uint8List? getIfCached(String refId) {
    if (!_entries.containsKey(refId)) {
      return null;
    }
    final value = _entries.remove(refId);
    _entries[refId] = value;
    return value;
  }

  Future<void> ensureLoaded(
    String refId, {
    required ImageStorage storage,
  }) async {
    if (_disposed || _entries.containsKey(refId) || _inFlight.contains(refId)) {
      return;
    }
    _inFlight.add(refId);
    try {
      final bytes = await storage.loadImageBytes(refId);
      if (_disposed) {
        return;
      }
      _put(refId, (bytes != null && bytes.isNotEmpty) ? bytes : null);
    } catch (_) {
      if (_disposed) {
        return;
      }
      _put(refId, null);
    } finally {
      _inFlight.remove(refId);
      if (!_disposed) {
        _notifiers[refId]?.notifyUpdated();
      }
    }
  }

  void _put(String refId, Uint8List? bytes) {
    _bytesPut(refId, bytes);
    while (_entries.length > maxEntries) {
      final oldestKey = _entries.keys.first;
      _entries.remove(oldestKey);
      final notifier = _notifiers[oldestKey];
      if (notifier != null && !notifier.isObserved) {
        _notifiers.remove(oldestKey)?.dispose();
      }
    }
  }

  void _bytesPut(String refId, Uint8List? bytes) {
    _entries.remove(refId);
    _entries[refId] = bytes;
  }

  void clear() {
    _entries.clear();
    _inFlight.clear();
  }

  void dispose() {
    _disposed = true;
    clear();
    for (final notifier in _notifiers.values) {
      notifier.dispose();
    }
    _notifiers.clear();
  }
}

class _PageGridOverlayState extends State<PageGridOverlay> {
  static const double _gridCacheExtentPx = 400.0;
  static const double _scrollVelocityDeferThreshold = 700.0;
  static const double _scrollVelocityResumeThreshold = 500.0;
  static const double _scrollDeltaDeferThreshold = 28.0;

  final ScrollController _scrollController = ScrollController();
  final ValueNotifier<bool> _deferHeavyLoadsNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<bool> _isSelectingNotifier = ValueNotifier<bool>(false);
  final Set<String> _selectedPageIds = <String>{};
  final ValueNotifier<int> _selectedCountNotifier = ValueNotifier<int>(0);
  final Map<String, _SelectionNotifier> _pageSelectionNotifiers =
      <String, _SelectionNotifier>{};
  final ValueNotifier<int> _currentPageIndexNotifier = ValueNotifier<int>(0);
  final ValueNotifier<int> _chromeRevisionNotifier = ValueNotifier<int>(0);
  final ValueNotifier<int> _gridDataRevisionNotifier = ValueNotifier<int>(0);
  final _BoundedPageImageCache _imageCache =
      _BoundedPageImageCache(maxEntries: 32);

  LayerPictureCache? _ownedInkPictureCache;
  Timer? _scrollSettleTimer;
  Duration? _lastScrollFrameTimestamp;
  String? _lastNotebookId;
  List<NotePage> _lastGridPages = const <NotePage>[];
  bool _lastSmartPdfDarkMode = false;

  ImageStorage get _effectiveImageStorage =>
      widget.imageStorage ?? widget.noteflowController.imageStorage;

  PdfStorage get _effectivePdfStorage =>
      widget.pdfStorage ?? widget.noteflowController.pdfStorage;

  LayerPictureCache get _effectiveInkPictureCache =>
      widget.inkPictureCache ??
      (_ownedInkPictureCache ??= LayerPictureCache(maxEntries: 28));

  @override
  void initState() {
    super.initState();
    _syncFromControllers(initial: true);
    widget.editorController.addListener(_onControllersChanged);
    widget.noteflowController.addListener(_onControllersChanged);
  }

  @override
  void didUpdateWidget(covariant PageGridOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.editorController, widget.editorController)) {
      oldWidget.editorController.removeListener(_onControllersChanged);
      widget.editorController.addListener(_onControllersChanged);
    }
    if (!identical(oldWidget.noteflowController, widget.noteflowController)) {
      oldWidget.noteflowController.removeListener(_onControllersChanged);
      widget.noteflowController.addListener(_onControllersChanged);
    }
    if (oldWidget.imageStorage != widget.imageStorage ||
        oldWidget.noteflowController != widget.noteflowController) {
      _imageCache.clear();
    }
    if (oldWidget.editorController.notebookId !=
        widget.editorController.notebookId) {
      _ownedInkPictureCache?.clear();
    }
    _syncFromControllers();
  }

  @override
  void dispose() {
    _scrollSettleTimer?.cancel();
    _scrollSettleTimer = null;
    widget.editorController.removeListener(_onControllersChanged);
    widget.noteflowController.removeListener(_onControllersChanged);
    _scrollController.dispose();
    _deferHeavyLoadsNotifier.dispose();
    _isSelectingNotifier.dispose();
    _selectedCountNotifier.dispose();
    _currentPageIndexNotifier.dispose();
    _chromeRevisionNotifier.dispose();
    _gridDataRevisionNotifier.dispose();
    for (final notifier in _pageSelectionNotifiers.values) {
      notifier.dispose();
    }
    _pageSelectionNotifiers.clear();
    _imageCache.dispose();
    _ownedInkPictureCache?.dispose();
    super.dispose();
  }

  void _onControllersChanged() {
    if (!mounted) {
      return;
    }
    _syncFromControllers();
  }

  void _syncFromControllers({bool initial = false}) {
    final editor = widget.editorController;
    final notebook = editor.notebook;
    final pages = editor.pages;
    final smartDark = widget.noteflowController.settings.smartPdfDarkMode;

    // Prune stale selected IDs after deletions/undo without rebuilding grid tiles.
    final validIds = pages.map((NotePage p) => p.id).toSet();
    var selectionChanged = false;
    _selectedPageIds.removeWhere((String id) {
      final remove = !validIds.contains(id);
      if (remove) {
        selectionChanged = true;
        _pageSelectionNotifiers[id]?.value = false;
      }
      return remove;
    });
    if (selectionChanged) {
      _selectedCountNotifier.value = _selectedPageIds.length;
    }

    final staleSelectionKeys = <String>[
      for (final entry in _pageSelectionNotifiers.entries)
        if (!validIds.contains(entry.key) && !entry.value.isObserved) entry.key,
    ];
    for (final id in staleSelectionKeys) {
      _pageSelectionNotifiers.remove(id)?.dispose();
    }
    _ownedInkPictureCache?.retainScopeIds(validIds);
    widget.inkPictureCache?.retainScopeIds(validIds);

    final nextPageIndex = editor.currentPageIndex;
    if (_currentPageIndexNotifier.value != nextPageIndex) {
      _currentPageIndexNotifier.value = nextPageIndex;
    }

    final isEmptyNow = notebook == null || pages.isEmpty;
    final wasEmpty = _lastNotebookId == null || _lastGridPages.isEmpty;
    final pagesChanged = !identical(pages, _lastGridPages) &&
        !listEquals(pages, _lastGridPages);
    final gridChanged = initial ||
        isEmptyNow != wasEmpty ||
        notebook?.id != _lastNotebookId ||
        smartDark != _lastSmartPdfDarkMode ||
        pagesChanged;

    if (gridChanged) {
      _lastNotebookId = notebook?.id;
      _lastGridPages = pages;
      _lastSmartPdfDarkMode = smartDark;
      if (!initial) {
        _gridDataRevisionNotifier.value++;
      }
    }

    if (!initial) {
      _chromeRevisionNotifier.value++;
    }
  }

  _SelectionNotifier _selectionNotifierForPage(String pageId) {
    return _pageSelectionNotifiers.putIfAbsent(
      pageId,
      () => _SelectionNotifier(_selectedPageIds.contains(pageId)),
    );
  }

  void _clearSelectedPages() {
    if (_selectedPageIds.isEmpty) {
      return;
    }
    for (final id in _selectedPageIds) {
      _pageSelectionNotifiers[id]?.value = false;
    }
    _selectedPageIds.clear();
    _selectedCountNotifier.value = 0;
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    if (notification is ScrollUpdateNotification) {
      final recommended = notification.context != null &&
          Scrollable.recommendDeferredLoadingForContext(notification.context!);
      final delta = (notification.scrollDelta ?? 0.0).abs();
      final now = notification.dragDetails?.sourceTimeStamp ??
          SchedulerBinding.instance.currentSystemFrameTimeStamp;
      final prev = _lastScrollFrameTimestamp;
      var speedPxPerSec = 0.0;
      var hasDt = false;
      if (prev != null && now > prev) {
        final dtSec = (now - prev).inMicroseconds / 1000000.0;
        if (dtSec > 0) {
          speedPxPerSec = delta / dtSec;
          hasDt = true;
        }
      }
      _lastScrollFrameTimestamp = now;

      final isFast = recommended ||
          speedPxPerSec > _scrollVelocityDeferThreshold ||
          delta > _scrollDeltaDeferThreshold;
      if (isFast) {
        if (!_deferHeavyLoadsNotifier.value) {
          _deferHeavyLoadsNotifier.value = true;
        }
        _scrollSettleTimer?.cancel();
        _scrollSettleTimer = Timer(
          const Duration(milliseconds: 90),
          _clearScrollDeferral,
        );
      } else if (!recommended &&
          hasDt &&
          speedPxPerSec <= _scrollVelocityResumeThreshold &&
          _deferHeavyLoadsNotifier.value) {
        _clearScrollDeferral();
      }
    } else if (notification is ScrollEndNotification) {
      _lastScrollFrameTimestamp = null;
      _clearScrollDeferral();
    }
    return false;
  }

  void _clearScrollDeferral() {
    _scrollSettleTimer?.cancel();
    _scrollSettleTimer = null;
    if (mounted && _deferHeavyLoadsNotifier.value) {
      _deferHeavyLoadsNotifier.value = false;
    }
  }

  List<int> _targetIndices(List<NotePage> pages) {
    if (_isSelectingNotifier.value) {
      return <int>[
        for (var i = 0; i < pages.length; i++)
          if (_selectedPageIds.contains(pages[i].id)) i,
      ];
    }
    if (pages.isEmpty) {
      return const <int>[];
    }
    return <int>[widget.editorController.currentPageIndex];
  }

  void _toggleSelectMode() {
    final next = !_isSelectingNotifier.value;
    _isSelectingNotifier.value = next;
    if (!next) {
      _clearSelectedPages();
    }
  }

  void _togglePageSelected(NotePage page) {
    final notifier = _selectionNotifierForPage(page.id);
    if (_selectedPageIds.add(page.id)) {
      notifier.value = true;
    } else {
      _selectedPageIds.remove(page.id);
      notifier.value = false;
    }
    _selectedCountNotifier.value = _selectedPageIds.length;
  }

  void _showStatusSnackBar(String message, {SnackBarAction? action}) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          action: action,
        ),
      );
  }

  Future<void> _handleTagAction(List<NotePage> pages, List<int> targets) async {
    if (targets.isEmpty) {
      return;
    }
    final firstIndex = targets.first;
    final page = pages[firstIndex];
    final result = await showDialog<({bool bookmarked, String? label})>(
      context: context,
      builder: (BuildContext dialogContext) {
        return _PageTagDialog(
          pageNumber: firstIndex + 1,
          initialBookmarked: page.bookmarked,
          initialLabel: page.bookmarkLabel ?? '',
        );
      },
    );
    if (result == null || !mounted) {
      return;
    }
    for (final idx in targets) {
      widget.editorController.setPageTag(
        idx,
        bookmarked: result.bookmarked,
        label: result.label,
      );
    }
  }

  void _handleExtract(List<int> targets) {
    final created = widget.editorController.extractPagesToNotebook(targets);
    if (created == null) {
      return;
    }
    _clearSelectedPages();
    _isSelectingNotifier.value = false;
    final count = created.pages.length;
    _showStatusSnackBar(
      'Extracted $count ${count == 1 ? 'page' : 'pages'} to "${created.title}"',
      action: widget.onOpenNotebook == null
          ? null
          : SnackBarAction(
              label: 'Open',
              onPressed: () {
                widget.onClose();
                widget.onOpenNotebook!(created.id);
              },
            ),
    );
  }

  Future<void> _handleShare(Notebook notebook, List<int> targets) async {
    final effectiveTargets = targets.isEmpty
        ? List<int>.generate(notebook.pages.length, (int i) => i)
        : targets;
    if (effectiveTargets.isEmpty) {
      return;
    }
    final isFullNotebook = effectiveTargets.length == notebook.pages.length;
    final titleOverride = isFullNotebook
        ? notebook.title
        : '${notebook.title} (${effectiveTargets.length}p)';

    await exportNotebookWithFormatPicker(
      context,
      notebook: notebook,
      imageStorage: _effectiveImageStorage,
      pdfStorage: _effectivePdfStorage,
      audioStorage: widget.noteflowController.audioStorage,
      themeTokens: context.tokens,
      pageIndices: isFullNotebook ? null : effectiveTargets,
      titleOverride: titleOverride,
      onError: (Object _, StackTrace _) async {
        final pagesToShare = <NotePage>[
          for (var i = 0; i < effectiveTargets.length; i++)
            notebook.pages[effectiveTargets[i]].copyWith(index: i),
        ];
        final transient = notebook.copyWith(
          title: titleOverride,
          pages: pagesToShare,
        );
        final jsonStr = encodeNotebookBackup(transient);
        await Clipboard.setData(ClipboardData(text: jsonStr));
        if (!mounted) {
          return;
        }
        _showStatusSnackBar(
          'Copied ${pagesToShare.length} ${pagesToShare.length == 1 ? 'page' : 'pages'} backup JSON to clipboard',
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final editor = widget.editorController;

    return AnimatedBuilder(
      animation: _gridDataRevisionNotifier,
      builder: (BuildContext context, _) {
        final notebook = editor.notebook;
        final pages = editor.pages;
        if (notebook == null || pages.isEmpty) {
          return const SizedBox.shrink();
        }
        final smartDark = widget.noteflowController.settings.smartPdfDarkMode;

        return Material(
          color: tokens.canvasBackground,
          child: Column(
            children: <Widget>[
              // Header + Action Ribbon listen only to chrome/selection state so
              // selecting tiles or jumping currentPageIndex never rebuilds GridView.
              AnimatedBuilder(
                animation: Listenable.merge(<Listenable>[
                  _chromeRevisionNotifier,
                  _isSelectingNotifier,
                  _selectedCountNotifier,
                ]),
                builder: (BuildContext context, _) {
                  final liveNotebook = editor.notebook ?? notebook;
                  final livePages = editor.pages;
                  final isSelecting = _isSelectingNotifier.value;
                  final selectedCount = _selectedCountNotifier.value;
                  final targets = _targetIndices(livePages);
                  final hasTarget = targets.isNotEmpty;
                  final canRemoveTargets =
                      hasTarget && (livePages.length - targets.length) >= 1;
                  final afterInsertIndex = targets.isNotEmpty
                      ? targets.last
                      : editor.currentPageIndex;

                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      // Header bar: Close (X), Undo, Redo, centered Title, Select toggle.
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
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
                              message: 'Close Page Grid',
                              child: IconButton(
                                onPressed: widget.onClose,
                                constraints: const BoxConstraints(
                                  minWidth: 44,
                                  minHeight: 44,
                                ),
                                icon: const Icon(Icons.close, size: 22),
                              ),
                            ),
                            Tooltip(
                              message: 'Undo page action',
                              child: IconButton(
                                onPressed: editor.canUndoPageList
                                    ? editor.undoPageList
                                    : null,
                                constraints: const BoxConstraints(
                                  minWidth: 44,
                                  minHeight: 44,
                                ),
                                icon: const Icon(Icons.undo, size: 20),
                              ),
                            ),
                            Tooltip(
                              message: 'Redo page action',
                              child: IconButton(
                                onPressed: editor.canRedoPageList
                                    ? editor.redoPageList
                                    : null,
                                constraints: const BoxConstraints(
                                  minWidth: 44,
                                  minHeight: 44,
                                ),
                                icon: const Icon(Icons.redo, size: 20),
                              ),
                            ),
                            Expanded(
                              child: Center(
                                child: Text(
                                  isSelecting && selectedCount > 0
                                      ? '$selectedCount Selected'
                                      : liveNotebook.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style:
                                      Theme.of(context).textTheme.titleMedium,
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: _toggleSelectMode,
                              style: TextButton.styleFrom(
                                minimumSize: const Size(56, 44),
                                backgroundColor:
                                    isSelecting ? tokens.accentSoft : null,
                                foregroundColor: isSelecting
                                    ? tokens.accent
                                    : tokens.primaryText,
                              ),
                              child: Text(isSelecting ? 'Done' : 'Select'),
                            ),
                          ],
                        ),
                      ),

                      // Action ribbon: + Insert, Cut, Copy, Paste, Rotate, # Tag, Delete, Extract, Share.
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: tokens.cardSurface,
                          border: Border(
                            bottom: BorderSide(
                              color: tokens.hairlineDivider,
                              width: tokens.hairlineWidth,
                            ),
                          ),
                        ),
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              _RibbonActionButton(
                                icon: Icons.add_box_outlined,
                                label: '+ Insert',
                                onPressed: () {
                                  editor.insertBlankPageAfter(afterInsertIndex);
                                },
                              ),
                              _RibbonActionButton(
                                icon: Icons.content_cut,
                                label: 'Cut',
                                onPressed: canRemoveTargets
                                    ? () {
                                        editor.cutPages(targets);
                                        _clearSelectedPages();
                                      }
                                    : null,
                              ),
                              _RibbonActionButton(
                                icon: Icons.content_copy,
                                label: 'Copy',
                                onPressed: hasTarget
                                    ? () {
                                        editor.copyPages(targets);
                                        _showStatusSnackBar(
                                          'Copied ${targets.length} ${targets.length == 1 ? 'page' : 'pages'}',
                                        );
                                      }
                                    : null,
                              ),
                              _RibbonActionButton(
                                icon: Icons.content_paste,
                                label: 'Paste',
                                onPressed: editor.hasCopiedPages
                                    ? () {
                                        editor.pastePages(
                                          afterIndex: afterInsertIndex,
                                        );
                                      }
                                    : null,
                              ),
                              _RibbonActionButton(
                                icon: Icons.rotate_right,
                                label: 'Rotate',
                                onPressed: hasTarget
                                    ? () => editor.rotatePages(targets)
                                    : null,
                              ),
                              _RibbonActionButton(
                                icon: Icons.tag,
                                label: '# Tag',
                                onPressed: hasTarget
                                    ? () => unawaited(
                                          _handleTagAction(livePages, targets),
                                        )
                                    : null,
                              ),
                              _RibbonActionButton(
                                icon: Icons.delete_outline,
                                label: 'Delete',
                                destructive: true,
                                onPressed: canRemoveTargets
                                    ? () {
                                        editor.deletePages(targets);
                                        _clearSelectedPages();
                                      }
                                    : null,
                              ),
                              _RibbonActionButton(
                                icon: Icons.drive_file_move_outlined,
                                label: 'Extract',
                                onPressed: hasTarget
                                    ? () => _handleExtract(targets)
                                    : null,
                              ),
                              _RibbonActionButton(
                                icon: Icons.ios_share,
                                label: 'Share',
                                onPressed: () => unawaited(
                                  _handleShare(liveNotebook, targets),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),

              // Responsive page thumbnail grid with strict lazy building & per-tile isolation.
              Expanded(
                child: LayoutBuilder(
                  builder: (BuildContext context, BoxConstraints constraints) {
                    final width = constraints.maxWidth;
                    final crossAxisCount = width < 520
                        ? 2
                        : (width < 760 ? 3 : 4);
                    final imageStorage = _effectiveImageStorage;
                    final pdfStorage = _effectivePdfStorage;
                    final inkCache = _effectiveInkPictureCache;
                    return NotificationListener<ScrollNotification>(
                      onNotification: _handleScrollNotification,
                      child: GridView.builder(
                        controller: _scrollController,
                        addAutomaticKeepAlives: false,
                        addRepaintBoundaries: false,
                        scrollCacheExtent: const ScrollCacheExtent.pixels(
                          _gridCacheExtentPx,
                        ),
                        padding: const EdgeInsets.all(14),
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: crossAxisCount,
                          crossAxisSpacing: 14,
                          mainAxisSpacing: 16,
                          childAspectRatio: 0.72,
                        ),
                        itemCount: pages.length,
                        itemBuilder: (BuildContext context, int index) {
                          final page = pages[index];
                          return RepaintBoundary(
                            key: ValueKey<String>('grid-tile-repaint-${page.id}'),
                            child: _GridThumbnailEntrance(
                              key: ValueKey<String>('grid-page-${page.id}'),
                              index: index,
                              child: _DraggablePageGridCard(
                                index: index,
                                page: page,
                                imageStorage: imageStorage,
                                imageCache: _imageCache,
                                pdfStorage: pdfStorage,
                                pdfThumbnailCache: widget.pdfThumbnailCache,
                                inkPictureCache: inkCache.scoped(page.id),
                                deferHeavyLoads: _deferHeavyLoadsNotifier,
                                currentPageIndexListenable:
                                    _currentPageIndexNotifier,
                                isSelectingListenable: _isSelectingNotifier,
                                isSelectedListenable:
                                    _selectionNotifierForPage(page.id),
                                tokens: tokens,
                                smartPdfDarkMode: smartDark,
                                onTap: () {
                                  if (_isSelectingNotifier.value) {
                                    _togglePageSelected(page);
                                  } else {
                                    editor.selectPage(index);
                                    widget.onClose();
                                  }
                                },
                                onAcceptReorder: (int oldIndex) {
                                  editor.reorderPage(oldIndex, index);
                                },
                              ),
                            ),
                          );
                        },
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _RibbonActionButton extends StatelessWidget {
  const _RibbonActionButton({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.destructive = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final enabled = onPressed != null;
    final color = !enabled
        ? tokens.mutedText
        : (destructive ? tokens.destructive : tokens.primaryText);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(10),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 52, minHeight: 44),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Icon(icon, size: 18, color: color),
                const SizedBox(height: 2),
                Text(
                  label,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: color,
                        fontWeight: FontWeight.w500,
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

class _GridThumbnailEntrance extends StatefulWidget {
  const _GridThumbnailEntrance({
    super.key,
    required this.index,
    required this.child,
  });

  final int index;
  final Widget child;

  @override
  State<_GridThumbnailEntrance> createState() => _GridThumbnailEntranceState();
}

class _GridThumbnailEntranceState extends State<_GridThumbnailEntrance>
    with SingleTickerProviderStateMixin {
  static const int _maxStaggeredItems = 12;
  late final AnimationController _controller;
  late final Animation<double> _curved;
  bool _hasStarted = false;

  @override
  void initState() {
    super.initState();
    final staggerIndex = math.min(widget.index, _maxStaggeredItems - 1);
    final delayMs = widget.index < _maxStaggeredItems ? staggerIndex * 18 : 0;
    const baseMs = 190;
    final totalMs = math.max(baseMs, baseMs + delayMs);
    final beginFraction = totalMs == 0 ? 0.0 : delayMs / totalMs;
    _controller = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: totalMs),
    );
    _curved = CurvedAnimation(
      parent: _controller,
      curve: Interval(
        beginFraction.clamp(0.0, 0.85),
        1.0,
        curve: MotionTokens.power3Out,
      ),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final skip =
        MotionTokens.isDisabled(context) || widget.index >= _maxStaggeredItems;
    if (skip) {
      _controller.duration = Duration.zero;
      _controller.value = 1.0;
      _hasStarted = true;
    } else if (!_hasStarted) {
      _hasStarted = true;
      _controller.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    if (_curved case final CurvedAnimation c) {
      c.dispose();
    }
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MotionTokens.isDisabled(context) ||
        widget.index >= _maxStaggeredItems) {
      return widget.child;
    }
    return FadeTransition(
      opacity: _curved,
      child: ScaleTransition(
        scale: Tween<double>(begin: 0.95, end: 1.0).animate(_curved),
        child: widget.child,
      ),
    );
  }
}

class _DraggablePageGridCard extends StatefulWidget {
  const _DraggablePageGridCard({
    required this.index,
    required this.page,
    required this.imageStorage,
    required this.imageCache,
    required this.pdfStorage,
    this.pdfThumbnailCache,
    required this.inkPictureCache,
    required this.deferHeavyLoads,
    required this.currentPageIndexListenable,
    required this.isSelectingListenable,
    required this.isSelectedListenable,
    required this.tokens,
    required this.smartPdfDarkMode,
    required this.onTap,
    required this.onAcceptReorder,
  });

  final int index;
  final NotePage page;
  final ImageStorage imageStorage;
  final _BoundedPageImageCache imageCache;
  final PdfStorage pdfStorage;
  final PdfThumbnailCache? pdfThumbnailCache;
  final LayerPictureCache inkPictureCache;
  final ValueListenable<bool> deferHeavyLoads;
  final ValueListenable<int> currentPageIndexListenable;
  final ValueListenable<bool> isSelectingListenable;
  final ValueListenable<bool> isSelectedListenable;
  final AppThemeTokens tokens;
  final bool smartPdfDarkMode;
  final VoidCallback onTap;
  final ValueChanged<int> onAcceptReorder;

  @override
  State<_DraggablePageGridCard> createState() => _DraggablePageGridCardState();
}

class _DraggablePageGridCardState extends State<_DraggablePageGridCard> {
  bool _isDragTargetHover = false;

  @override
  Widget build(BuildContext context) {
    final page = widget.page;
    final tokens = widget.tokens;
    final card = _buildCard(context, page, tokens);

    return DragTarget<int>(
      onWillAcceptWithDetails: (DragTargetDetails<int> details) {
        final accept = details.data != widget.index;
        if (accept && !_isDragTargetHover) {
          setState(() => _isDragTargetHover = true);
        }
        return accept;
      },
      onLeave: (_) {
        if (_isDragTargetHover) {
          setState(() => _isDragTargetHover = false);
        }
      },
      onAcceptWithDetails: (DragTargetDetails<int> details) {
        setState(() => _isDragTargetHover = false);
        widget.onAcceptReorder(details.data);
      },
      builder: (BuildContext context, List<int?> candidateData, _) {
        return LongPressDraggable<int>(
          data: widget.index,
          feedback: SizedBox(
            width: 140,
            height: 190,
            child: Opacity(
              opacity: 0.85,
              child: Material(
                color: Colors.transparent,
                child: card,
              ),
            ),
          ),
          childWhenDragging: Opacity(opacity: 0.35, child: card),
          child: card,
        );
      },
    );
  }

  Widget _buildCard(
    BuildContext context,
    NotePage page,
    AppThemeTokens tokens,
  ) {
    final paperColor = resolvePagePaperColor(
      page,
      brightnessForThemeTokens(tokens),
      themeTokens: tokens,
    );
    final lineColor = resolveTemplateLineColor(
      paperColor,
      page: page,
      themeTokens: tokens,
    );
    final invertPdf = shouldApplySmartPdfDarkMode(
      smartPdfDarkMode: widget.smartPdfDarkMode,
      themeMode: tokens.mode,
    );
    final isDarkPaper = isDarkPaperInkContext(
      page,
      resolvedPaperColor: paperColor,
      themeTokens: tokens,
      smartPdfDarkMode: widget.smartPdfDarkMode,
    );
    final logicalSize = page.effectiveLogicalSize;

    final previewClip = ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          Container(
            color: tokens.canvasBackground,
            padding: const EdgeInsets.all(6),
            child: FittedBox(
              fit: BoxFit.contain,
              child: RotatedBox(
                quarterTurns: page.rotationQuarterTurns,
                child: SizedBox(
                  width: logicalSize.width,
                  height: logicalSize.height,
                  child: Stack(
                    children: <Widget>[
                      CustomPaint(
                        size: logicalSize,
                        painter: PaperTemplatePainter(
                          template: page.template,
                          paperColor: paperColor,
                          lineColor: lineColor,
                          spacing: page.templateSpacing,
                          lineOpacity: page.templateLineOpacity,
                          showMarginLine:
                              page.canvasMode != CanvasMode.infiniteCanvas &&
                                  page.showMarginLine,
                        ),
                      ),
                      if (page.isPdfPage)
                        PdfPageThumbnail(
                          key: ValueKey<String>(
                            'grid-page-pdf-${page.id}-${page.pdfDocumentId}-${page.pdfPageNumber}',
                          ),
                          pdfStorage: widget.pdfStorage,
                          pdfDocumentId: page.pdfDocumentId!,
                          pdfPageNumber: page.pdfPageNumber!,
                          width: logicalSize.width,
                          height: logicalSize.height,
                          invertColors: invertPdf,
                          fallbackColor: invertPdf
                              ? const Color(0xFF1A1B1E)
                              : Colors.white,
                          cache: widget.pdfThumbnailCache,
                          deferLoading: widget.deferHeavyLoads,
                        ),
                      for (final img in page.images)
                        _buildThumbnailPageImage(
                          img: img,
                          pageId: page.id,
                          tokens: tokens,
                        ),
                      CustomPaint(
                        size: logicalSize,
                        painter: InkCanvasPainter(
                          layers: page.layers,
                          pictureCache: widget.inkPictureCache,
                          isDarkPaper: isDarkPaper,
                        ),
                      ),
                      StudyTapesOverlay(
                        tapes: page.tapes,
                        canvasSize: logicalSize,
                      ),
                      for (final box in page.textBoxes)
                        Positioned(
                          left: box.x,
                          top: box.y,
                          child: KeyedSubtree(
                            key: ValueKey<String>(
                              'grid-page-textbox-${page.id}-${box.id}',
                            ),
                            child: SizedBox(
                              width: box.width,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 4,
                                ),
                                child: Text(
                                  box.text,
                                  style: TextStyle(
                                    color: Color(box.colorValue),
                                    fontSize: box.fontSize,
                                    fontWeight: box.bold
                                        ? FontWeight.w700
                                        : FontWeight.w400,
                                    fontStyle: box.italic
                                        ? FontStyle.italic
                                        : FontStyle.normal,
                                    height: 1.35,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (page.isPdfPage)
            Positioned(
              left: 6,
              bottom: 6,
              child: IgnorePointer(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color:
                        tokens.floatingToolbarSurface.withValues(alpha: 0.84),
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(
                      color: tokens.hairlineDivider.withValues(alpha: 0.7),
                    ),
                  ),
                  child: Text(
                    'PDF ${page.pdfPageNumber}',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          fontSize: 9,
                          color: tokens.secondaryText,
                        ),
                  ),
                ),
              ),
            ),
          if (page.bookmarked)
            Positioned(
              left: 6,
              top: 6,
              child: Icon(
                Icons.bookmark,
                size: 16,
                color: tokens.accent,
              ),
            ),
          Positioned(
            right: 6,
            top: 6,
            child: ValueListenableBuilder<bool>(
              valueListenable: widget.isSelectingListenable,
              builder: (BuildContext context, bool isSelecting, _) {
                if (!isSelecting) {
                  return const SizedBox.shrink();
                }
                return ValueListenableBuilder<bool>(
                  valueListenable: widget.isSelectedListenable,
                  builder: (BuildContext context, bool isSelected, _) {
                    return Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: isSelected
                            ? tokens.accent
                            : tokens.floatingToolbarSurface,
                        border: Border.all(
                          color: isSelected
                              ? tokens.accent
                              : tokens.hairlineDivider,
                          width: 1.5,
                        ),
                      ),
                      child: isSelected
                          ? const Icon(
                              Icons.check,
                              size: 14,
                              color: Colors.white,
                            )
                          : null,
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );

    return GestureDetector(
      onTap: widget.onTap,
      child: Column(
        children: <Widget>[
          Expanded(
            child: AnimatedBuilder(
              animation: Listenable.merge(<Listenable>[
                widget.isSelectingListenable,
                widget.isSelectedListenable,
                widget.currentPageIndexListenable,
              ]),
              child: previewClip,
              builder: (BuildContext context, Widget? child) {
                final isSelecting = widget.isSelectingListenable.value;
                final isSelected = widget.isSelectedListenable.value;
                final isActive =
                    widget.index == widget.currentPageIndexListenable.value;
                final highlightBorder = _isDragTargetHover ||
                    (isSelecting ? isSelected : isActive);
                return Container(
                  decoration: BoxDecoration(
                    color: tokens.cardSurface,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: highlightBorder
                          ? tokens.accent
                          : tokens.hairlineDivider,
                      width: highlightBorder ? 2.5 : tokens.hairlineWidth,
                    ),
                    boxShadow: <BoxShadow>[
                      BoxShadow(
                        color: tokens.shadowColor,
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: child,
                );
              },
            ),
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              ValueListenableBuilder<int>(
                valueListenable: widget.currentPageIndexListenable,
                builder: (BuildContext context, int activeIndex, _) {
                  final isActive = widget.index == activeIndex;
                  return Text(
                    '${widget.index + 1}',
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          color: isActive ? tokens.accent : tokens.primaryText,
                          fontWeight:
                              isActive ? FontWeight.w700 : FontWeight.w500,
                        ),
                  );
                },
              ),
              if (page.bookmarkLabel != null &&
                  page.bookmarkLabel!.isNotEmpty) ...<Widget>[
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    page.bookmarkLabel!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: tokens.accent,
                        ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildThumbnailPageImage({
    required PageImage img,
    required String pageId,
    required AppThemeTokens tokens,
  }) {
    return Positioned(
      left: img.x,
      top: img.y,
      width: img.width,
      height: img.height,
      child: KeyedSubtree(
        key: ValueKey<String>('grid-page-image-$pageId-${img.id}'),
        child: _LazyThumbnailPageImage(
          img: img,
          imageStorage: widget.imageStorage,
          imageCache: widget.imageCache,
          deferHeavyLoads: widget.deferHeavyLoads,
          tokens: tokens,
        ),
      ),
    );
  }
}

class _LazyThumbnailPageImage extends StatefulWidget {
  const _LazyThumbnailPageImage({
    required this.img,
    required this.imageStorage,
    required this.imageCache,
    required this.deferHeavyLoads,
    required this.tokens,
  });

  final PageImage img;
  final ImageStorage imageStorage;
  final _BoundedPageImageCache imageCache;
  final ValueListenable<bool> deferHeavyLoads;
  final AppThemeTokens tokens;

  @override
  State<_LazyThumbnailPageImage> createState() =>
      _LazyThumbnailPageImageState();
}

class _LazyThumbnailPageImageState extends State<_LazyThumbnailPageImage> {
  ChangeNotifier? _refNotifier;
  Uint8List? _bytes;
  bool _hasResolved = false;

  @override
  void initState() {
    super.initState();
    _attachAndResolve();
  }

  @override
  void didUpdateWidget(covariant _LazyThumbnailPageImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.img.imageRefId != widget.img.imageRefId ||
        !identical(oldWidget.imageStorage, widget.imageStorage) ||
        !identical(oldWidget.imageCache, widget.imageCache) ||
        !identical(oldWidget.deferHeavyLoads, widget.deferHeavyLoads)) {
      _detachListeners(oldWidget);
      _bytes = null;
      _hasResolved = false;
      _attachAndResolve();
    }
  }

  void _attachAndResolve() {
    widget.deferHeavyLoads.addListener(_onDeferralChanged);
    final refId = widget.img.imageRefId;
    final notifier = widget.imageCache.listenableFor(refId);
    _refNotifier = notifier;
    notifier.addListener(_onImageCacheUpdated);
    _resolveFromCacheOrLoad();
  }

  void _detachListeners(_LazyThumbnailPageImage owner) {
    owner.deferHeavyLoads.removeListener(_onDeferralChanged);
    _refNotifier?.removeListener(_onImageCacheUpdated);
    _refNotifier = null;
  }

  void _onDeferralChanged() {
    if (!mounted || _hasResolved) {
      return;
    }
    if (!widget.deferHeavyLoads.value) {
      _resolveFromCacheOrLoad(notifyOnSyncHit: true);
    }
  }

  void _onImageCacheUpdated() {
    if (!mounted) {
      return;
    }
    final refId = widget.img.imageRefId;
    if (widget.imageCache.containsKey(refId)) {
      setState(() {
        _bytes = widget.imageCache.getIfCached(refId);
        _hasResolved = true;
      });
    }
  }

  void _resolveFromCacheOrLoad({bool notifyOnSyncHit = false}) {
    final refId = widget.img.imageRefId;
    if (widget.imageCache.containsKey(refId)) {
      final cached = widget.imageCache.getIfCached(refId);
      if (notifyOnSyncHit && mounted) {
        setState(() {
          _bytes = cached;
          _hasResolved = true;
        });
      } else {
        _bytes = cached;
        _hasResolved = true;
      }
      return;
    }
    if (widget.deferHeavyLoads.value) {
      return;
    }
    unawaited(
      widget.imageCache.ensureLoaded(
        refId,
        storage: widget.imageStorage,
      ),
    );
  }

  @override
  void dispose() {
    _detachListeners(widget);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final img = widget.img;
    final tokens = widget.tokens;
    final bytes = _bytes;
    final spanX =
        (img.cropRight - img.cropLeft).clamp(PageImage.minCropSpan, 1.0);
    final spanY =
        (img.cropBottom - img.cropTop).clamp(PageImage.minCropSpan, 1.0);
    final totalW = img.width / spanX;
    final totalH = img.height / spanY;

    final placeholder = DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.cardSurface.withValues(alpha: 0.7),
        border: Border.all(
          color: tokens.hairlineDivider,
          width: tokens.hairlineWidth,
        ),
      ),
      child: Center(
        child: Icon(
          Icons.image_outlined,
          size: math.min(24.0, math.min(img.width, img.height) * 0.35),
          color: tokens.mutedText,
        ),
      ),
    );

    if (bytes == null || bytes.isEmpty) {
      return placeholder;
    }

    return ClipRect(
      child: Stack(
        children: <Widget>[
          Positioned(
            left: -img.cropLeft * totalW,
            top: -img.cropTop * totalH,
            width: totalW,
            height: totalH,
            child: Image.memory(
              bytes,
              fit: BoxFit.fill,
              cacheWidth: 360,
              gaplessPlayback: true,
              errorBuilder: (
                BuildContext context,
                Object error,
                StackTrace? stackTrace,
              ) =>
                  placeholder,
            ),
          ),
        ],
      ),
    );
  }
}

class _PageTagDialog extends StatefulWidget {
  const _PageTagDialog({
    required this.pageNumber,
    required this.initialBookmarked,
    required this.initialLabel,
  });

  final int pageNumber;
  final bool initialBookmarked;
  final String initialLabel;

  @override
  State<_PageTagDialog> createState() => _PageTagDialogState();
}

class _PageTagDialogState extends State<_PageTagDialog> {
  late bool _bookmarked;
  late TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _bookmarked = widget.initialBookmarked;
    _controller = TextEditingController(text: widget.initialLabel);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Tag Page ${widget.pageNumber}'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Bookmark page'),
            value: _bookmarked,
            onChanged: (bool value) => setState(() => _bookmarked = value),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _controller,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'Page tag / label',
              hintText: '#important or Lecture 2',
            ),
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            final text = _controller.text.trim();
            Navigator.of(context).pop((
              bookmarked: _bookmarked || text.isNotEmpty,
              label: text.isEmpty ? null : text,
            ));
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}
