import 'dart:async' show unawaited;
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../../core/theme/app_theme_tokens.dart';
import '../../../storage/pdf_storage.dart';
import 'pdf_color_filter.dart';

/// Renders a single PDF page to PNG bytes for export (PDF / HTML) without
/// painting an opaque background over the original PDF content.
typedef PdfPagePngRenderer = Future<Uint8List?> Function(
  String pdfDocumentId,
  int pdfPageNumber,
  int targetWidth,
  int targetHeight,
);

/// Computes crisp export raster dimensions matching the page aspect ratio.
({int width, int height}) computePdfBackdropRenderDimensions(
  Size baseSize, {
  double targetWidth = 1190.0,
  double maxDimension = 1800.0,
}) {
  final safeW = math.max(1.0, baseSize.width);
  final safeH = math.max(1.0, baseSize.height);
  var scale = targetWidth / safeW;
  if (safeH * scale > maxDimension) {
    scale = maxDimension / safeH;
  }
  return (
    width: math.max(1, (safeW * scale).round()),
    height: math.max(1, (safeH * scale).round()),
  );
}

/// Renders page [pdfPageNumber] of [pdfDocumentId] via [SharedPdfDocumentPool]
/// into PNG bytes for PDF and HTML export.
Future<Uint8List?> renderPdfPageBackdropPng(
  PdfStorage pdfStorage,
  String pdfDocumentId,
  int pdfPageNumber,
  int targetWidth,
  int targetHeight,
) async {
  PdfDocument? doc;
  try {
    doc = await SharedPdfDocumentPool.acquire(pdfStorage, pdfDocumentId);
    if (doc == null || pdfPageNumber < 1 || pdfPageNumber > doc.pages.length) {
      return null;
    }
    final page = doc.pages[pdfPageNumber - 1];
    final pdfImage = await page.render(
      fullWidth: targetWidth.toDouble(),
      fullHeight: targetHeight.toDouble(),
      backgroundColor: 0xFFFFFFFF,
    );
    if (pdfImage == null) {
      return null;
    }
    try {
      final uiImage = await pdfImage.createImage();
      try {
        final byteData = await uiImage.toByteData(
          format: ui.ImageByteFormat.png,
        );
        return byteData?.buffer.asUint8List();
      } finally {
        uiImage.dispose();
      }
    } finally {
      pdfImage.dispose();
    }
  } catch (_) {
    return null;
  } finally {
    if (doc != null) {
      SharedPdfDocumentPool.release(pdfStorage, pdfDocumentId);
    }
  }
}

/// Renders a single PDF page strictly underneath NoteFlow's ink layers.
///
/// The opened [PdfDocument] stays cached across page turns within the same
/// [pdfDocumentId] and is always disposed when switching documents or unmounting.
/// When [invertColors] is `true`, [smartPdfInvertMatrix] wraps ONLY this widget
/// so user annotations on upper layers are never altered.
class PdfPageBackdrop extends StatefulWidget {
  const PdfPageBackdrop({
    super.key,
    required this.pdfStorage,
    required this.pdfDocumentId,
    required this.pdfPageNumber,
    required this.size,
    required this.invertColors,
    required this.fallbackPaperColor,
  });

  final PdfStorage pdfStorage;
  final String pdfDocumentId;
  final int pdfPageNumber;
  final Size size;
  final bool invertColors;
  final Color fallbackPaperColor;

  @override
  State<PdfPageBackdrop> createState() => _PdfPageBackdropState();
}

class _SharedPdfEntry {
  _SharedPdfEntry({required this.document});

  final PdfDocument document;
  int refCount = 0;
}

/// Bounded ref-counted LRU pool so visible pages from the same PDF share one
/// opened [PdfDocument] instead of opening the entire PDF once per page.
class SharedPdfDocumentPool {
  static const int maxIdleDocs = 4;
  static final Map<String, _SharedPdfEntry> _entries =
      <String, _SharedPdfEntry>{};
  static final Map<String, Future<PdfDocument?>> _inFlight =
      <String, Future<PdfDocument?>>{};

  static String _cacheKey(PdfStorage storage, String pdfDocumentId) =>
      '${identityHashCode(storage)}::$pdfDocumentId';

  static Future<PdfDocument?> acquire(
    PdfStorage pdfStorage,
    String pdfDocumentId,
  ) async {
    final key = _cacheKey(pdfStorage, pdfDocumentId);
    final existing = _entries[key];
    if (existing != null) {
      existing.refCount++;
      _entries.remove(key);
      _entries[key] = existing;
      return existing.document;
    }

    final pending = _inFlight[key];
    if (pending != null) {
      final doc = await pending;
      if (doc != null) {
        final entry = _entries[key];
        if (entry != null) {
          entry.refCount++;
        }
      }
      return doc;
    }

    final loadFuture = () async {
      final bytes = await pdfStorage.loadPdfBytes(pdfDocumentId);
      if (bytes == null || bytes.isEmpty) {
        return null;
      }
      pdfrxFlutterInitialize();
      final doc = await PdfDocument.openData(
        bytes,
        sourceName: 'noteflow-pdf-$pdfDocumentId',
        useProgressiveLoading: false,
      );
      _entries[key] = _SharedPdfEntry(document: doc);
      return doc;
    }();
    _inFlight[key] = loadFuture;

    try {
      final doc = await loadFuture;
      if (doc != null) {
        final entry = _entries[key];
        if (entry != null) {
          entry.refCount++;
        }
      }
      return doc;
    } finally {
      _inFlight.remove(key);
    }
  }

  static void release(PdfStorage pdfStorage, String pdfDocumentId) {
    final key = _cacheKey(pdfStorage, pdfDocumentId);
    final entry = _entries[key];
    if (entry == null) {
      return;
    }
    if (entry.refCount > 0) {
      entry.refCount--;
    }
    // Evict oldest unused documents when idle cache exceeds limit.
    final idleKeys = <String>[
      for (final e in _entries.entries)
        if (e.value.refCount == 0) e.key,
    ];
    final excess = idleKeys.length - maxIdleDocs;
    for (var i = 0; i < excess; i++) {
      final removed = _entries.remove(idleKeys[i]);
      if (removed != null) {
        unawaited(removed.document.dispose());
      }
    }
  }
}

class _PdfPageBackdropState extends State<PdfPageBackdrop> {
  PdfDocument? _document;
  String? _acquiredDocId;
  PdfStorage? _acquiredStorage;
  bool _isLoading = true;
  String? _errorMessage;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_loadDocument());
  }

  @override
  void didUpdateWidget(covariant PdfPageBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pdfDocumentId != widget.pdfDocumentId ||
        !identical(oldWidget.pdfStorage, widget.pdfStorage)) {
      unawaited(_loadDocument());
    }
  }

  void _releaseAcquired() {
    final prevId = _acquiredDocId;
    final prevStorage = _acquiredStorage;
    _acquiredDocId = null;
    _acquiredStorage = null;
    _document = null;
    if (prevId != null && prevStorage != null) {
      SharedPdfDocumentPool.release(prevStorage, prevId);
    }
  }

  @override
  void dispose() {
    _loadGeneration++;
    _releaseAcquired();
    super.dispose();
  }

  Future<void> _loadDocument() async {
    final generation = ++_loadGeneration;
    final targetStorage = widget.pdfStorage;
    final targetId = widget.pdfDocumentId;
    _releaseAcquired();

    if (mounted) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
      });
    }

    try {
      final doc = await SharedPdfDocumentPool.acquire(
        targetStorage,
        targetId,
      );
      if (generation != _loadGeneration || !mounted) {
        if (doc != null) {
          SharedPdfDocumentPool.release(targetStorage, targetId);
        }
        return;
      }
      if (doc == null) {
        setState(() {
          _isLoading = false;
          _errorMessage = 'PDF file unavailable';
        });
        return;
      }

      setState(() {
        _document = doc;
        _acquiredDocId = targetId;
        _acquiredStorage = targetStorage;
        _isLoading = false;
        _errorMessage = null;
      });
    } catch (_) {
      if (generation != _loadGeneration || !mounted) {
        return;
      }
      setState(() {
        _isLoading = false;
        _errorMessage = 'Unable to render PDF page';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final doc = _document;
    final filter = buildSmartPdfColorFilter(widget.invertColors);

    Widget content;
    if (doc != null &&
        widget.pdfPageNumber >= 1 &&
        widget.pdfPageNumber <= doc.pages.length) {
      content = PdfPageView(
        document: doc,
        pageNumber: widget.pdfPageNumber,
        maximumDpi: 300,
        decoration: const BoxDecoration(color: Colors.white),
      );
      if (filter != null) {
        content = ColorFiltered(
          colorFilter: filter,
          child: content,
        );
      }
    } else if (_isLoading) {
      content = ColoredBox(
        color: widget.fallbackPaperColor,
        child: Center(
          child: SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: tokens.accent,
            ),
          ),
        ),
      );
    } else {
      content = ColoredBox(
        color: widget.fallbackPaperColor,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  Icons.picture_as_pdf_outlined,
                  size: 32,
                  color: tokens.mutedText,
                ),
                const SizedBox(height: 8),
                Text(
                  _errorMessage ?? 'PDF page out of range',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: tokens.secondaryText,
                      ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return SizedBox(
      width: widget.size.width,
      height: widget.size.height,
      child: IgnorePointer(child: content),
    );
  }
}
