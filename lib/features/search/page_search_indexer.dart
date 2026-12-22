import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter/painting.dart' show Color;
import 'package:pdfrx/pdfrx.dart';

import '../../models/models.dart';
import '../../state/noteflow_controller.dart';
import '../../storage/pdf_storage.dart';
import '../editor/ink/brush_engine.dart';
import '../editor/ink/lasso_engine.dart';
import '../editor/media/image_ocr_service.dart';

typedef PdfPageTextExtractor = Future<String> Function(
  String pdfDocumentId,
  int pdfPageNumber,
);

typedef PageStrokePngRenderer = Future<Uint8List> Function(NotePage page);

bool pageHasIndexableInkOrPdf(NotePage page) {
  if (page.isPdfPage) {
    return true;
  }
  return page.layers.any(
    (NoteLayer layer) => layer.visible && layer.strokes.isNotEmpty,
  );
}

/// Computes a deterministic 64-bit (split 2x32-bit for JS/VM parity) signature
/// of a page's PDF reference and visible strokes so unchanged pages are skipped.
String computePageSearchSignature(NotePage page) {
  var h1 = 0x811c9dc5;
  var h2 = 0x9e3779b9;

  void mixInt(int v) {
    h1 = ((h1 ^ (v & 0xffffffff)) * 0x01000193) & 0xffffffff;
    h2 = ((h2 ^ ((v * 31) & 0xffffffff)) * 0x85ebca6b) & 0xffffffff;
  }

  void mixString(String s) {
    for (var i = 0; i < s.length; i++) {
      mixInt(s.codeUnitAt(i));
    }
    mixInt(0xff);
  }

  if (page.pdfDocumentId != null) {
    mixString(page.pdfDocumentId!);
    mixInt(page.pdfPageNumber ?? 0);
  } else {
    mixInt(0);
  }

  for (final layer in page.layers) {
    if (!layer.visible || layer.strokes.isEmpty) {
      continue;
    }
    mixString(layer.id);
    mixInt(layer.strokes.length);
    for (final stroke in layer.strokes) {
      mixString(stroke.id);
      mixInt(stroke.toolType.index);
      mixInt(stroke.shapeKind?.index ?? -1);
      mixInt(stroke.points.length);
      if (stroke.points.isNotEmpty) {
        final first = stroke.points.first;
        final mid = stroke.points[stroke.points.length ~/ 2];
        final last = stroke.points.last;
        mixInt((first.x * 10).round());
        mixInt((first.y * 10).round());
        mixInt((mid.x * 10).round());
        mixInt((mid.y * 10).round());
        mixInt((last.x * 10).round());
        mixInt((last.y * 10).round());
      }
    }
  }

  return '${h1.toRadixString(16).padLeft(8, '0')}'
      '${h2.toRadixString(16).padLeft(8, '0')}';
}

/// Renders all visible strokes on [page] onto a clean high-contrast light
/// backdrop offscreen and returns PNG bytes suitable for Vision OCR.
Future<Uint8List> renderPageStrokesToPngBytes(NotePage page) async {
  final visibleStrokes = <Stroke>[
    for (final layer in page.layers)
      if (layer.visible) ...layer.strokes,
  ];
  if (visibleStrokes.isEmpty) {
    return Uint8List(0);
  }

  final rawBounds = computeStrokesBounds(visibleStrokes) ??
      (ui.Offset.zero & page.effectiveLogicalSize);
  const margin = 24.0;
  final contentBounds = rawBounds.inflate(margin);
  final maxEdge = math.max(contentBounds.width, contentBounds.height);
  final scale = (1200.0 / math.max(1.0, maxEdge)).clamp(1.0, 2.5);
  final imgW = (contentBounds.width * scale).ceil().clamp(64, 1400);
  final imgH = (contentBounds.height * scale).ceil().clamp(64, 1400);

  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(
    recorder,
    ui.Rect.fromLTWH(0, 0, imgW.toDouble(), imgH.toDouble()),
  );
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, imgW.toDouble(), imgH.toDouble()),
    ui.Paint()..color = const Color(0xFFFFFFFF),
  );
  canvas.scale(scale, scale);
  canvas.translate(-contentBounds.left, -contentBounds.top);

  for (final stroke in visibleStrokes) {
    // Remap light ink (e.g. white ink on OLED black paper) to dark ink on the
    // high-contrast white OCR canvas so Vision OCR reads it reliably.
    final strokeColor = Color(stroke.colorValue);
    final effectiveStroke = strokeColor.computeLuminance() > 0.78
        ? stroke.copyWith(colorValue: 0xFF1C1C1E)
        : stroke;
    drawStroke(canvas, effectiveStroke, isDarkPaper: false);
  }

  final picture = recorder.endRecording();
  ui.Image? image;
  try {
    image = await picture.toImage(imgW, imgH);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    return byteData?.buffer.asUint8List() ?? Uint8List(0);
  } finally {
    image?.dispose();
    picture.dispose();
  }
}

class PageSearchIndexer {
  PageSearchIndexer({
    required this.noteflowController,
    ImageOcrService? ocrService,
    this.pdfTextExtractor,
    PageStrokePngRenderer? strokeRenderer,
    this.debounceDuration = const Duration(milliseconds: 5000),
    this.isWritingActive,
  })  : _ocrService = ocrService ?? const MethodChannelImageOcrService(),
        _strokeRenderer = strokeRenderer ?? renderPageStrokesToPngBytes;

  final NoteflowController noteflowController;
  final ImageOcrService _ocrService;
  final PdfPageTextExtractor? pdfTextExtractor;
  final PageStrokePngRenderer _strokeRenderer;
  final Duration debounceDuration;
  final bool Function()? isWritingActive;

  final ValueNotifier<bool> isIndexing = ValueNotifier<bool>(false);
  final Map<String, Timer> _pendingTimers = <String, Timer>{};
  final Map<String, ({String notebookId, String pageId})> _pendingTargets =
      <String, ({String notebookId, String pageId})>{};
  final Set<String> _inFlightPageKeys = <String>{};
  bool _disposed = false;

  static String _pageKey(String notebookId, String pageId) =>
      '$notebookId::$pageId';

  static bool needsIndexing(NotePage page) {
    if (!pageHasIndexableInkOrPdf(page)) {
      return (page.indexedOcrText != null && page.indexedOcrText!.isNotEmpty) ||
          (page.indexedOcrSignature != null &&
              page.indexedOcrSignature!.isNotEmpty);
    }
    return page.indexedOcrSignature != computePageSearchSignature(page);
  }

  NotePage? _findPage(String notebookId, String pageId) {
    final nb = noteflowController.findNotebook(notebookId);
    if (nb == null) {
      return null;
    }
    for (final page in nb.pages) {
      if (page.id == pageId) {
        return page;
      }
    }
    return null;
  }

  void _startTimerForKey(String key, String notebookId, String pageId) {
    _pendingTargets[key] = (notebookId: notebookId, pageId: pageId);
    _pendingTimers[key]?.cancel();
    _pendingTimers[key] = Timer(debounceDuration, () {
      _pendingTimers.remove(key);
      if (_disposed || noteflowController.isDisposed) {
        _pendingTargets.remove(key);
        return;
      }
      if (isWritingActive?.call() == true ||
          noteflowController.isWritingActive) {
        _startTimerForKey(key, notebookId, pageId);
        return;
      }
      _pendingTargets.remove(key);
      unawaited(indexPage(notebookId, pageId));
    });
  }

  /// Pushes back any pending idle OCR indexing timers while the user writes.
  void notifyWritingActivity() {
    if (_disposed || _pendingTargets.isEmpty) {
      return;
    }
    final targets = _pendingTargets.entries.toList(growable: false);
    for (final entry in targets) {
      _startTimerForKey(entry.key, entry.value.notebookId, entry.value.pageId);
    }
  }

  void scheduleIndexPage(String notebookId, String pageId) {
    if (_disposed || noteflowController.isDisposed) {
      return;
    }
    // Defer signature hashing and OCR work until after the writing idle pause.
    final key = _pageKey(notebookId, pageId);
    _startTimerForKey(key, notebookId, pageId);
  }

  void cancelPendingForPage(String notebookId, String pageId) {
    final key = _pageKey(notebookId, pageId);
    _pendingTimers.remove(key)?.cancel();
    _pendingTargets.remove(key);
  }

  Future<bool> indexPage(String notebookId, String pageId) async {
    return _indexPageInternal(notebookId, pageId);
  }

  Future<bool> _indexPageInternal(
    String notebookId,
    String pageId, {
    Map<String, PdfDocument?>? pdfDocCache,
  }) async {
    if (_disposed || noteflowController.isDisposed) {
      return false;
    }
    final key = _pageKey(notebookId, pageId);
    _pendingTimers.remove(key)?.cancel();

    final page = _findPage(notebookId, pageId);
    if (page == null || !needsIndexing(page)) {
      return false;
    }
    if (_inFlightPageKeys.contains(key)) {
      return false;
    }

    _inFlightPageKeys.add(key);
    try {
      if (!pageHasIndexableInkOrPdf(page)) {
        return noteflowController.updatePageSearchIndex(
          notebookId: notebookId,
          pageId: pageId,
          indexedOcrText: null,
          indexedOcrSignature: null,
        );
      }

      final startSig = computePageSearchSignature(page);
      final parts = <String>[];

      // 1. Extract embedded PDF text (if PDF page).
      var pdfSucceeded = !page.isPdfPage;
      if (page.isPdfPage) {
        final pdfText = await _extractPdfPageText(
          page.pdfDocumentId!,
          page.pdfPageNumber!,
          pdfDocCache: pdfDocCache,
        );
        pdfSucceeded = true;
        if (pdfText.isNotEmpty) {
          parts.add(pdfText);
        }
      }

      // 2. Render handwriting strokes offscreen & run Vision OCR.
      final hasVisibleStrokes = page.layers.any(
        (NoteLayer layer) => layer.visible && layer.strokes.isNotEmpty,
      );
      var strokeOcrCompleted = !hasVisibleStrokes;
      if (hasVisibleStrokes) {
        try {
          final pngBytes = await _strokeRenderer(page);
          if (pngBytes.isNotEmpty) {
            final recognized = (await _ocrService.recognizeText(pngBytes)).trim();
            if (recognized.isNotEmpty) {
              parts.add(recognized);
            }
          }
          strokeOcrCompleted = true;
        } on ImageOcrUnsupportedException {
          // On platforms without Vision OCR (e.g. Web/Desktop), keep any PDF
          // text but don't mark stroke signature complete unless no strokes.
          strokeOcrCompleted = false;
        } catch (_) {
          strokeOcrCompleted = false;
        }
      }

      if (_disposed || noteflowController.isDisposed) {
        return false;
      }

      // Re-verify page wasn't edited while OCR / PDF extraction ran.
      final latestPage = _findPage(notebookId, pageId);
      if (latestPage == null || computePageSearchSignature(latestPage) != startSig) {
        return false;
      }

      final combinedText = parts.join('\n').trim();
      final canStampSignature =
          pdfSucceeded && (strokeOcrCompleted || !hasVisibleStrokes);

      if (!canStampSignature && combinedText.isEmpty) {
        return false;
      }

      return noteflowController.updatePageSearchIndex(
        notebookId: notebookId,
        pageId: pageId,
        indexedOcrText: combinedText.isEmpty ? null : combinedText,
        indexedOcrSignature: canStampSignature ? startSig : null,
      );
    } finally {
      _inFlightPageKeys.remove(key);
    }
  }

  Future<int> indexNotebook(String notebookId) async {
    if (_disposed || noteflowController.isDisposed) {
      return 0;
    }
    final nb = noteflowController.findNotebook(notebookId);
    if (nb == null) {
      return 0;
    }
    final pdfDocCache = <String, PdfDocument?>{};
    isIndexing.value = true;
    var updatedCount = 0;
    try {
      final pageIds = nb.pages.map((NotePage p) => p.id).toList();
      for (final pageId in pageIds) {
        if (_disposed || noteflowController.isDisposed) {
          break;
        }
        final updated = await _indexPageInternal(
          notebookId,
          pageId,
          pdfDocCache: pdfDocCache,
        );
        if (updated) {
          updatedCount++;
        }
        await Future<void>.delayed(Duration.zero);
      }
      return updatedCount;
    } finally {
      await _disposePdfCache(pdfDocCache);
      if (!_disposed) {
        isIndexing.value = false;
      }
    }
  }

  Future<int> indexAllNotebooks() async {
    if (_disposed || noteflowController.isDisposed) {
      return 0;
    }
    final pdfDocCache = <String, PdfDocument?>{};
    isIndexing.value = true;
    var updatedCount = 0;
    try {
      final snapshots = <({String nbId, List<String> pageIds})>[
        for (final nb in noteflowController.activeNotebooks)
          (
            nbId: nb.id,
            pageIds: nb.pages.map((NotePage p) => p.id).toList(),
          ),
      ];
      for (final entry in snapshots) {
        for (final pageId in entry.pageIds) {
          if (_disposed || noteflowController.isDisposed) {
            break;
          }
          final updated = await _indexPageInternal(
            entry.nbId,
            pageId,
            pdfDocCache: pdfDocCache,
          );
          if (updated) {
            updatedCount++;
          }
          await Future<void>.delayed(Duration.zero);
        }
      }
      return updatedCount;
    } finally {
      await _disposePdfCache(pdfDocCache);
      if (!_disposed) {
        isIndexing.value = false;
      }
    }
  }

  Future<String> _extractPdfPageText(
    String pdfDocumentId,
    int pdfPageNumber, {
    Map<String, PdfDocument?>? pdfDocCache,
  }) async {
    final extractor = pdfTextExtractor;
    if (extractor != null) {
      try {
        return (await extractor(pdfDocumentId, pdfPageNumber)).trim();
      } catch (_) {
        return '';
      }
    }
    return extractPdfPageTextWithStorage(
      noteflowController.pdfStorage,
      pdfDocumentId,
      pdfPageNumber,
      pdfDocCache: pdfDocCache,
    );
  }

  static Future<String> extractPdfPageTextWithStorage(
    PdfStorage pdfStorage,
    String pdfDocumentId,
    int pdfPageNumber, {
    Map<String, PdfDocument?>? pdfDocCache,
  }) async {
    PdfDocument? localDoc;
    try {
      PdfDocument? doc;
      if (pdfDocCache != null && pdfDocCache.containsKey(pdfDocumentId)) {
        doc = pdfDocCache[pdfDocumentId];
      } else {
        final bytes = await pdfStorage.loadPdfBytes(pdfDocumentId);
        if (bytes == null || bytes.isEmpty) {
          pdfDocCache?[pdfDocumentId] = null;
          return '';
        }
        pdfrxFlutterInitialize();
        doc = await PdfDocument.openData(
          bytes,
          sourceName: 'noteflow-search-$pdfDocumentId',
          useProgressiveLoading: false,
        );
        if (pdfDocCache != null) {
          pdfDocCache[pdfDocumentId] = doc;
        } else {
          localDoc = doc;
        }
      }

      if (doc == null ||
          pdfPageNumber < 1 ||
          pdfPageNumber > doc.pages.length) {
        return '';
      }
      final rawText = await doc.pages[pdfPageNumber - 1].loadText();
      return (rawText?.fullText ?? '').trim();
    } catch (_) {
      return '';
    } finally {
      if (localDoc != null) {
        try {
          await localDoc.dispose();
        } catch (_) {}
      }
    }
  }

  static Future<void> _disposePdfCache(Map<String, PdfDocument?> cache) async {
    for (final doc in cache.values) {
      if (doc != null) {
        try {
          await doc.dispose();
        } catch (_) {}
      }
    }
    cache.clear();
  }

  void dispose() {
    _disposed = true;
    for (final timer in _pendingTimers.values) {
      timer.cancel();
    }
    _pendingTimers.clear();
    _pendingTargets.clear();
    isIndexing.dispose();
  }
}
