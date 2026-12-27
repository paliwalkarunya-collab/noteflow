import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../../storage/pdf_storage.dart';
import 'pdf_color_filter.dart';
import 'pdf_page_backdrop.dart';

@immutable
class PdfThumbnailKey {
  const PdfThumbnailKey({
    required this.storageIdentity,
    required this.pdfDocumentId,
    required this.pdfPageNumber,
    required this.maxExtentPx,
  });

  final int storageIdentity;
  final String pdfDocumentId;
  final int pdfPageNumber;
  final int maxExtentPx;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is PdfThumbnailKey &&
        other.storageIdentity == storageIdentity &&
        other.pdfDocumentId == pdfDocumentId &&
        other.pdfPageNumber == pdfPageNumber &&
        other.maxExtentPx == maxExtentPx;
  }

  @override
  int get hashCode => Object.hash(
        storageIdentity,
        pdfDocumentId,
        pdfPageNumber,
        maxExtentPx,
      );
}

/// Ref-counted handle to a decoded PDF thumbnail [ui.Image].
///
/// Widgets hold a handle while mounted so an image evicted from the LRU cache
/// is disposed only once no live [RawImage] widget references it.
class PdfThumbnailHandle {
  PdfThumbnailHandle({
    required this.key,
    required this.image,
  });

  final PdfThumbnailKey key;
  final ui.Image image;
  int _refCount = 0;
  bool _evicted = false;
  bool _disposed = false;

  int get refCount => _refCount;
  bool get isEvicted => _evicted;
  bool get isDisposed => _disposed;

  void _retain() {
    if (!_disposed) {
      _refCount++;
    }
  }

  void release() {
    if (_refCount > 0) {
      _refCount--;
    }
    _disposeIfUnused();
  }

  void _markEvicted() {
    _evicted = true;
    _disposeIfUnused();
  }

  void _disposeIfUnused() {
    if (_evicted && _refCount <= 0 && !_disposed) {
      _disposed = true;
      image.dispose();
    }
  }
}

typedef PdfThumbnailRenderer = Future<ui.Image?> Function(
  PdfStorage pdfStorage,
  PdfThumbnailKey key,
  bool Function() isCancelled,
);

class _InFlightRender {
  final List<bool Function()> cancelCallbacks = <bool Function()>[];
  late final Future<bool> future;

  bool get isAllCancelled =>
      cancelCallbacks.every((bool Function() cb) => cb());
}

/// Bounded, ref-counted LRU cache for low-resolution PDF page thumbnails.
///
/// Reuses [SharedPdfDocumentPool] so scrolling a 50+ page Page Grid or Library
/// cover list shares one open [PdfDocument] and keeps decoded GPU textures
/// bounded by [maxEntries].
class PdfThumbnailCache {
  PdfThumbnailCache({
    int maxEntries = 28,
    int maxConcurrentRenders = 2,
    PdfThumbnailRenderer? renderer,
  })  : maxEntries = math.max(1, maxEntries),
        maxConcurrentRenders = math.max(1, maxConcurrentRenders),
        _renderer = renderer ?? _defaultRenderThumbnail;

  static final PdfThumbnailCache shared = PdfThumbnailCache();

  final int maxEntries;
  final int maxConcurrentRenders;
  final PdfThumbnailRenderer _renderer;

  final LinkedHashMap<PdfThumbnailKey, PdfThumbnailHandle> _entries =
      LinkedHashMap<PdfThumbnailKey, PdfThumbnailHandle>();
  final Map<PdfThumbnailKey, _InFlightRender> _inFlight =
      <PdfThumbnailKey, _InFlightRender>{};
  final List<Completer<void>> _renderWaiters = <Completer<void>>[];
  int _activeRenders = 0;

  @visibleForTesting
  int get cachedCount => _entries.length;

  @visibleForTesting
  List<PdfThumbnailKey> get cachedKeys =>
      List<PdfThumbnailKey>.unmodifiable(_entries.keys);

  @visibleForTesting
  int get activeInFlightCount => _inFlight.length;

  @visibleForTesting
  int get activeRenderCount => _activeRenders;

  @visibleForTesting
  int get queuedWaiterCount => _renderWaiters.length;

  PdfThumbnailHandle? acquireIfCached(PdfThumbnailKey key) {
    final existing = _entries[key];
    if (existing == null || existing.isDisposed) {
      _entries.remove(key);
      return null;
    }
    // Promote to MRU tail.
    _entries.remove(key);
    _entries[key] = existing;
    existing._retain();
    return existing;
  }

  Future<PdfThumbnailHandle?> loadAndAcquire({
    required PdfStorage pdfStorage,
    required PdfThumbnailKey key,
    required bool Function() isCancelled,
  }) async {
    final hit = acquireIfCached(key);
    if (hit != null) {
      return hit;
    }
    if (isCancelled()) {
      return null;
    }

    final existingFlight = _inFlight[key];
    if (existingFlight != null) {
      existingFlight.cancelCallbacks.add(isCancelled);
      final ready = await existingFlight.future;
      if (!ready || isCancelled()) {
        return null;
      }
      return acquireIfCached(key);
    }

    final flight = _InFlightRender()..cancelCallbacks.add(isCancelled);
    final loadFuture = _enqueueAndCache(
      pdfStorage: pdfStorage,
      key: key,
      isCancelled: () => flight.isAllCancelled,
    );
    flight.future = loadFuture;
    _inFlight[key] = flight;
    try {
      final ready = await loadFuture;
      if (!ready || isCancelled()) {
        return null;
      }
      return acquireIfCached(key);
    } finally {
      if (identical(_inFlight[key], flight)) {
        _inFlight.remove(key);
      }
    }
  }

  void _pumpNextWaiter() {
    if (_activeRenders < maxConcurrentRenders && _renderWaiters.isNotEmpty) {
      _renderWaiters.removeAt(0).complete();
    }
  }

  Future<bool> _enqueueAndCache({
    required PdfStorage pdfStorage,
    required PdfThumbnailKey key,
    required bool Function() isCancelled,
  }) async {
    while (_activeRenders >= maxConcurrentRenders) {
      if (isCancelled()) {
        return false;
      }
      final waiter = Completer<void>();
      _renderWaiters.add(waiter);
      await waiter.future;
      if (isCancelled()) {
        // Wake the next queued waiter so cancelled waiters never strand free slots.
        _pumpNextWaiter();
        return false;
      }
    }

    if (isCancelled()) {
      _pumpNextWaiter();
      return false;
    }

    _activeRenders++;
    try {
      final rendered = await _renderer(pdfStorage, key, isCancelled);
      if (rendered == null) {
        return false;
      }
      if (isCancelled()) {
        rendered.dispose();
        return false;
      }

      final previous = _entries.remove(key);
      previous?._markEvicted();
      final handle = PdfThumbnailHandle(key: key, image: rendered);
      _entries[key] = handle;
      _evictOverflow(protectKey: key);
      return true;
    } catch (_) {
      return false;
    } finally {
      _activeRenders--;
      _pumpNextWaiter();
    }
  }

  void _evictOverflow({PdfThumbnailKey? protectKey}) {
    if (_entries.length <= maxEntries) {
      return;
    }

    // Pass 1: evict LRU unreferenced entries first so live widgets keep theirs.
    final unreferencedKeys = <PdfThumbnailKey>[];
    for (final entry in _entries.entries) {
      if (entry.key == protectKey) {
        continue;
      }
      if (entry.value.refCount == 0) {
        unreferencedKeys.add(entry.key);
      }
    }
    for (final candidateKey in unreferencedKeys) {
      if (_entries.length <= maxEntries) {
        break;
      }
      final removed = _entries.remove(candidateKey);
      removed?._markEvicted();
    }

    // Pass 2: if still over limit, mark oldest remaining entries as evicted;
    // their ui.Image will be disposed as soon as the widget releases its ref.
    if (_entries.length > maxEntries) {
      final keysToEvict = <PdfThumbnailKey>[];
      for (final candidateKey in _entries.keys) {
        if (candidateKey == protectKey) {
          continue;
        }
        keysToEvict.add(candidateKey);
        if (_entries.length - keysToEvict.length <= maxEntries) {
          break;
        }
      }
      for (final candidateKey in keysToEvict) {
        final removed = _entries.remove(candidateKey);
        removed?._markEvicted();
      }
    }
  }

  void clear() {
    for (final handle in _entries.values) {
      handle._markEvicted();
    }
    _entries.clear();
  }

  static Future<ui.Image?> _defaultRenderThumbnail(
    PdfStorage pdfStorage,
    PdfThumbnailKey key,
    bool Function() isCancelled,
  ) async {
    PdfDocument? doc;
    try {
      doc = await SharedPdfDocumentPool.acquire(pdfStorage, key.pdfDocumentId);
      if (doc == null ||
          isCancelled() ||
          key.pdfPageNumber < 1 ||
          key.pdfPageNumber > doc.pages.length) {
        return null;
      }
      final page = doc.pages[key.pdfPageNumber - 1];
      final maxExtent = key.maxExtentPx.clamp(64, 320).toDouble();
      final scale = math.min(
        maxExtent / math.max(1.0, page.width),
        maxExtent / math.max(1.0, page.height),
      );
      final renderW = math.max(1.0, page.width * scale);
      final renderH = math.max(1.0, page.height * scale);
      final cancellationToken = page.createCancellationToken();
      if (isCancelled()) {
        return null;
      }
      final pdfImage = await page.render(
        fullWidth: renderW,
        fullHeight: renderH,
        backgroundColor: 0xFFFFFFFF,
        cancellationToken: cancellationToken,
      );
      if (pdfImage == null) {
        return null;
      }
      try {
        if (isCancelled()) {
          return null;
        }
        return await pdfImage.createImage();
      } finally {
        pdfImage.dispose();
      }
    } catch (_) {
      return null;
    } finally {
      if (doc != null) {
        SharedPdfDocumentPool.release(pdfStorage, key.pdfDocumentId);
      }
    }
  }
}

/// Lazily renders and displays a low-resolution PDF page thumbnail backed by
/// [PdfThumbnailCache], isolated under optional Smart PDF Dark Mode filtering.
class PdfPageThumbnail extends StatefulWidget {
  const PdfPageThumbnail({
    super.key,
    required this.pdfStorage,
    required this.pdfDocumentId,
    required this.pdfPageNumber,
    required this.width,
    required this.height,
    this.invertColors = false,
    this.fallbackColor = Colors.white,
    this.targetMaxExtentPx = 280,
    this.cache,
    this.deferLoading,
  });

  final PdfStorage pdfStorage;
  final String pdfDocumentId;
  final int pdfPageNumber;
  final double width;
  final double height;
  final bool invertColors;
  final Color fallbackColor;
  final int targetMaxExtentPx;
  final PdfThumbnailCache? cache;
  final ValueListenable<bool>? deferLoading;

  @override
  State<PdfPageThumbnail> createState() => _PdfPageThumbnailState();
}

class _PdfPageThumbnailState extends State<PdfPageThumbnail> {
  PdfThumbnailHandle? _handle;
  int _loadGeneration = 0;
  bool _hasAttemptedInitialLoad = false;
  ScrollPosition? _deferredScrollPosition;

  PdfThumbnailCache get _effectiveCache =>
      widget.cache ?? PdfThumbnailCache.shared;

  PdfThumbnailKey get _key => PdfThumbnailKey(
        storageIdentity: identityHashCode(widget.pdfStorage),
        pdfDocumentId: widget.pdfDocumentId,
        pdfPageNumber: widget.pdfPageNumber,
        maxExtentPx: widget.targetMaxExtentPx,
      );

  bool get _shouldDeferLoad {
    final explicit = widget.deferLoading;
    if (explicit != null) {
      return explicit.value;
    }
    return Scrollable.recommendDeferredLoadingForContext(context);
  }

  @override
  void initState() {
    super.initState();
    widget.deferLoading?.addListener(_onDeferralChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_hasAttemptedInitialLoad) {
      _hasAttemptedInitialLoad = true;
      _acquireOrLoad();
    }
  }

  @override
  void didUpdateWidget(covariant PdfPageThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.deferLoading, widget.deferLoading)) {
      oldWidget.deferLoading?.removeListener(_onDeferralChanged);
      widget.deferLoading?.addListener(_onDeferralChanged);
    }
    if (oldWidget.pdfDocumentId != widget.pdfDocumentId ||
        oldWidget.pdfPageNumber != widget.pdfPageNumber ||
        oldWidget.targetMaxExtentPx != widget.targetMaxExtentPx ||
        !identical(oldWidget.pdfStorage, widget.pdfStorage) ||
        !identical(oldWidget.cache, widget.cache)) {
      _detachScrollPosition();
      _releaseHandle();
      _acquireOrLoad();
    } else if (_handle == null &&
        !identical(oldWidget.deferLoading, widget.deferLoading)) {
      _acquireOrLoad();
    }
  }

  void _onDeferralChanged() {
    if (!mounted || _handle != null) {
      return;
    }
    if (!_shouldDeferLoad) {
      _detachScrollPosition();
      _acquireOrLoad(notifyOnSyncHit: true);
    }
  }

  void _attachScrollPositionForDeferral() {
    if (widget.deferLoading != null) {
      return;
    }
    final position = Scrollable.maybeOf(context)?.position;
    if (position == null || identical(_deferredScrollPosition, position)) {
      return;
    }
    _detachScrollPosition();
    _deferredScrollPosition = position;
    position.addListener(_onDeferralChanged);
  }

  void _detachScrollPosition() {
    final prev = _deferredScrollPosition;
    if (prev != null) {
      prev.removeListener(_onDeferralChanged);
      _deferredScrollPosition = null;
    }
  }

  void _releaseHandle() {
    final prev = _handle;
    _handle = null;
    prev?.release();
  }

  void _acquireOrLoad({bool notifyOnSyncHit = false}) {
    final generation = ++_loadGeneration;
    final key = _key;
    final cached = _effectiveCache.acquireIfCached(key);
    if (cached != null) {
      _detachScrollPosition();
      if (notifyOnSyncHit && mounted) {
        setState(() => _handle = cached);
      } else {
        _handle = cached;
      }
      return;
    }

    if (_shouldDeferLoad) {
      _attachScrollPositionForDeferral();
      return;
    }
    _detachScrollPosition();

    unawaited(
      _effectiveCache
          .loadAndAcquire(
        pdfStorage: widget.pdfStorage,
        key: key,
        isCancelled: () => !mounted || generation != _loadGeneration,
      )
          .then((PdfThumbnailHandle? loaded) {
        if (loaded == null) {
          return;
        }
        if (!mounted || generation != _loadGeneration) {
          loaded.release();
          return;
        }
        setState(() {
          _handle?.release();
          _handle = loaded;
        });
      }),
    );
  }

  @override
  void dispose() {
    _loadGeneration++;
    widget.deferLoading?.removeListener(_onDeferralChanged);
    _detachScrollPosition();
    _releaseHandle();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final handle = _handle;
    final filter = buildSmartPdfColorFilter(widget.invertColors);

    Widget content;
    if (handle != null && !handle.isDisposed) {
      content = ColoredBox(
        color: Colors.white,
        child: RawImage(
          image: handle.image,
          width: widget.width,
          height: widget.height,
          fit: BoxFit.fill,
          filterQuality: FilterQuality.medium,
        ),
      );
      if (filter != null) {
        content = ColorFiltered(
          colorFilter: filter,
          child: content,
        );
      }
    } else {
      content = ColoredBox(color: widget.fallbackColor);
    }

    return SizedBox(
      width: widget.width,
      height: widget.height,
      child: IgnorePointer(child: content),
    );
  }
}
