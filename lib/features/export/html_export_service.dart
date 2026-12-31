import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../../core/theme/app_theme_tokens.dart';
import '../../core/theme/paper_color_resolver.dart';
import '../../models/models.dart';
import '../../storage/audio_storage.dart';
import '../../storage/image_storage.dart';
import '../../storage/pdf_storage.dart';
import '../editor/ink/brush_engine.dart';
import '../editor/pdf/pdf_page_backdrop.dart';
import 'html_export_platform.dart' as platform;

export '../editor/pdf/pdf_page_backdrop.dart' show PdfPagePngRenderer;

class CloudAudioManifestEntry {
  const CloudAudioManifestEntry({
    required this.clipId,
    required this.pageIndex,
    required this.storagePath,
    required this.mimeType,
    required this.durationMs,
    required this.title,
  });

  final String clipId;
  final int pageIndex;
  final String storagePath;
  final String mimeType;
  final int durationMs;
  final String title;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'clipId': clipId,
        'pageIndex': pageIndex,
        'storagePath': storagePath,
        'mimeType': mimeType,
        'durationMs': durationMs,
        'title': title,
      };
}

String buildCloudAudioStoragePath({
  required String userId,
  required String clipId,
  required String mimeType,
}) {
  final safeMime = _sanitizeAudioMimeType(mimeType);
  final ext = audioFileExtensionForMimeType(safeMime);
  final safeClipId = sanitizeAudioNoteId(clipId);
  return '$userId/audio/$safeClipId.$ext';
}

String sanitizeCloudAudioMimeType(String rawMime) =>
    _sanitizeAudioMimeType(rawMime);

List<CloudAudioManifestEntry> buildCloudAudioManifestEntries(
  Notebook notebook, {
  required String userId,
  List<int>? pageIndices,
}) {
  final pagesToExport = _selectPagesToExport(notebook, pageIndices);
  final audioByPageId = _mapAudioNotesToPages(
    notebook,
    pagesToExport,
    isFullExport: pageIndices == null,
  );
  final entries = <CloudAudioManifestEntry>[];
  final seenClipIds = <String>{};
  for (var i = 0; i < pagesToExport.length; i++) {
    final page = pagesToExport[i];
    final notes = audioByPageId[page.id];
    if (notes == null || notes.isEmpty) {
      continue;
    }
    for (final note in notes) {
      if (!seenClipIds.add(note.id)) {
        continue;
      }
      final safeMime = _sanitizeAudioMimeType(note.mimeType);
      final trimmedTitle = note.title.trim();
      entries.add(
        CloudAudioManifestEntry(
          clipId: note.id,
          pageIndex: i,
          storagePath: buildCloudAudioStoragePath(
            userId: userId,
            clipId: note.id,
            mimeType: safeMime,
          ),
          mimeType: safeMime,
          durationMs: math.max(0, note.durationMs),
          title: trimmedTitle.isEmpty ? 'Audio Note' : trimmedTitle,
        ),
      );
    }
  }
  return entries;
}

class HtmlExportService {
  const HtmlExportService();

  Future<String> buildHtmlString(
    Notebook notebook, {
    ImageStorage? imageStorage,
    PdfStorage? pdfStorage,
    AudioStorage? audioStorage,
    AppThemeTokens? themeTokens,
    ui.Brightness? brightness,
    List<int>? pageIndices,
    PdfPagePngRenderer? pdfPagePngRenderer,
    bool embedAudioAsPlaceholders = false,
  }) {
    return buildNotebookHtmlString(
      notebook,
      imageStorage: imageStorage,
      pdfStorage: pdfStorage,
      audioStorage: audioStorage,
      themeTokens: themeTokens,
      brightness: brightness,
      pageIndices: pageIndices,
      pdfPagePngRenderer: pdfPagePngRenderer,
      embedAudioAsPlaceholders: embedAudioAsPlaceholders,
    );
  }

  Future<Uint8List> buildHtmlBytes(
    Notebook notebook, {
    ImageStorage? imageStorage,
    PdfStorage? pdfStorage,
    AudioStorage? audioStorage,
    AppThemeTokens? themeTokens,
    ui.Brightness? brightness,
    List<int>? pageIndices,
    PdfPagePngRenderer? pdfPagePngRenderer,
    bool embedAudioAsPlaceholders = false,
  }) {
    return buildNotebookHtmlBytes(
      notebook,
      imageStorage: imageStorage,
      pdfStorage: pdfStorage,
      audioStorage: audioStorage,
      themeTokens: themeTokens,
      brightness: brightness,
      pageIndices: pageIndices,
      pdfPagePngRenderer: pdfPagePngRenderer,
      embedAudioAsPlaceholders: embedAudioAsPlaceholders,
    );
  }

  Future<HtmlExportResult> exportHtml(
    Notebook notebook, {
    ImageStorage? imageStorage,
    PdfStorage? pdfStorage,
    AudioStorage? audioStorage,
    AppThemeTokens? themeTokens,
    ui.Brightness? brightness,
    List<int>? pageIndices,
    PdfPagePngRenderer? pdfPagePngRenderer,
    HtmlSaveAndShareHandler? saveHandler,
    bool embedAudioAsPlaceholders = false,
  }) {
    return exportNotebookAsHtml(
      notebook,
      imageStorage: imageStorage,
      pdfStorage: pdfStorage,
      audioStorage: audioStorage,
      themeTokens: themeTokens,
      brightness: brightness,
      pageIndices: pageIndices,
      pdfPagePngRenderer: pdfPagePngRenderer,
      saveHandler: saveHandler,
      embedAudioAsPlaceholders: embedAudioAsPlaceholders,
    );
  }

  List<CloudAudioManifestEntry> extractCloudAudioManifest(
    Notebook notebook, {
    required String userId,
    List<int>? pageIndices,
  }) {
    return buildCloudAudioManifestEntries(
      notebook,
      userId: userId,
      pageIndices: pageIndices,
    );
  }
}

class HtmlExportResult {
  const HtmlExportResult({
    required this.fileName,
    required this.byteLength,
    this.savedPath,
    required this.exportedPageCount,
    required this.embeddedAudioCount,
    required this.missingAudioCount,
  });

  final String fileName;
  final int byteLength;
  final String? savedPath;
  final int exportedPageCount;
  final int embeddedAudioCount;
  final int missingAudioCount;
}

typedef HtmlSaveAndShareHandler = Future<String?> Function(
  Uint8List bytes,
  String fileName,
);

/// Optional test hook to intercept HTML save/share without invoking platform
/// path/share channels in widget tests. Always reset in `tearDown`.
@visibleForTesting
HtmlSaveAndShareHandler? debugHtmlSaveHandler;

String buildHtmlExportFileName(String title) {
  final sanitized = title
      .trim()
      .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]+'), '_')
      .replaceAll(RegExp(r'\s+'), ' ');
  final base = sanitized.isEmpty ? 'NoteFlow_Notebook' : sanitized;
  return base.toLowerCase().endsWith('.html') ? base : '$base.html';
}

Future<String> buildNotebookHtmlString(
  Notebook notebook, {
  ImageStorage? imageStorage,
  PdfStorage? pdfStorage,
  AudioStorage? audioStorage,
  AppThemeTokens? themeTokens,
  ui.Brightness? brightness,
  List<int>? pageIndices,
  PdfPagePngRenderer? pdfPagePngRenderer,
  bool embedAudioAsPlaceholders = false,
}) async {
  final built = await _buildPreparedHtml(
    notebook,
    imageStorage: imageStorage,
    pdfStorage: pdfStorage,
    audioStorage: audioStorage,
    themeTokens: themeTokens,
    brightness: brightness,
    pageIndices: pageIndices,
    pdfPagePngRenderer: pdfPagePngRenderer,
    embedAudioAsPlaceholders: embedAudioAsPlaceholders,
  );
  return built.html;
}

Future<Uint8List> buildNotebookHtmlBytes(
  Notebook notebook, {
  ImageStorage? imageStorage,
  PdfStorage? pdfStorage,
  AudioStorage? audioStorage,
  AppThemeTokens? themeTokens,
  ui.Brightness? brightness,
  List<int>? pageIndices,
  PdfPagePngRenderer? pdfPagePngRenderer,
  bool embedAudioAsPlaceholders = false,
}) async {
  final html = await buildNotebookHtmlString(
    notebook,
    imageStorage: imageStorage,
    pdfStorage: pdfStorage,
    audioStorage: audioStorage,
    themeTokens: themeTokens,
    brightness: brightness,
    pageIndices: pageIndices,
    pdfPagePngRenderer: pdfPagePngRenderer,
    embedAudioAsPlaceholders: embedAudioAsPlaceholders,
  );
  return Uint8List.fromList(utf8.encode(html));
}

Future<HtmlExportResult> exportNotebookAsHtml(
  Notebook notebook, {
  ImageStorage? imageStorage,
  PdfStorage? pdfStorage,
  AudioStorage? audioStorage,
  AppThemeTokens? themeTokens,
  ui.Brightness? brightness,
  List<int>? pageIndices,
  PdfPagePngRenderer? pdfPagePngRenderer,
  HtmlSaveAndShareHandler? saveHandler,
  bool embedAudioAsPlaceholders = false,
}) async {
  final built = await _buildPreparedHtml(
    notebook,
    imageStorage: imageStorage,
    pdfStorage: pdfStorage,
    audioStorage: audioStorage,
    themeTokens: themeTokens,
    brightness: brightness,
    pageIndices: pageIndices,
    pdfPagePngRenderer: pdfPagePngRenderer,
    embedAudioAsPlaceholders: embedAudioAsPlaceholders,
  );
  final bytes = Uint8List.fromList(utf8.encode(built.html));
  final fileName = buildHtmlExportFileName(notebook.title);
  final savedPath = await (saveHandler ??
      debugHtmlSaveHandler ??
      platform.saveAndShareHtmlBytes)(bytes, fileName);
  return HtmlExportResult(
    fileName: fileName,
    byteLength: bytes.length,
    savedPath: savedPath,
    exportedPageCount: built.exportedPageCount,
    embeddedAudioCount: built.embeddedAudioCount,
    missingAudioCount: built.missingAudioCount,
  );
}

class _PreparedHtmlExport {
  const _PreparedHtmlExport({
    required this.html,
    required this.exportedPageCount,
    required this.embeddedAudioCount,
    required this.missingAudioCount,
  });

  final String html;
  final int exportedPageCount;
  final int embeddedAudioCount;
  final int missingAudioCount;
}

class _EncodedAudioClip {
  const _EncodedAudioClip({
    required this.note,
    required this.mimeType,
    required this.dataUri,
    this.isPlaceholder = false,
  });

  final AudioNote note;
  final String mimeType;
  final String? dataUri;
  final bool isPlaceholder;

  bool get isAvailable => dataUri != null;
}

const HtmlEscape _htmlEscaper = HtmlEscape(
  HtmlEscapeMode(
    escapeLtGt: true,
    escapeQuot: true,
    escapeApos: true,
    escapeSlash: false,
  ),
);

String _escapeHtml(String value) => _htmlEscaper.convert(value);

String _encodeJsonForScript(Object value) {
  return jsonEncode(value)
      .replaceAll('<', r'\u003c')
      .replaceAll('>', r'\u003e')
      .replaceAll('&', r'\u0026')
      .replaceAll('\u2028', r'\u2028')
      .replaceAll('\u2029', r'\u2029');
}

String _fmt(double value) {
  if (!value.isFinite) {
    return '0';
  }
  final rounded = (value * 100.0).round() / 100.0;
  if (rounded == 0.0) {
    return '0';
  }
  if (rounded == rounded.roundToDouble()) {
    return rounded.toInt().toString();
  }
  final text = rounded.toStringAsFixed(2);
  if (text.endsWith('0')) {
    return text.substring(0, text.length - 1);
  }
  return text;
}

String _colorToHexRgb(ui.Color color) {
  final r = ((color.r * 255.0).round().clamp(0, 255))
      .toRadixString(16)
      .padLeft(2, '0');
  final g = ((color.g * 255.0).round().clamp(0, 255))
      .toRadixString(16)
      .padLeft(2, '0');
  final b = ((color.b * 255.0).round().clamp(0, 255))
      .toRadixString(16)
      .padLeft(2, '0');
  return '#$r$g$b';
}

String _argbToHexRgb(int argb) => _colorToHexRgb(ui.Color(argb));

String _argbToCssColor(int argb) {
  final a = ((argb >> 24) & 0xFF) / 255.0;
  final r = (argb >> 16) & 0xFF;
  final g = (argb >> 8) & 0xFF;
  final b = argb & 0xFF;
  if (a >= 0.999) {
    return _argbToHexRgb(argb);
  }
  return 'rgba($r,$g,$b,${_fmt(a)})';
}

String _formatDurationMs(int durationMs) {
  final safeSeconds = math.max(0, (durationMs / 1000).floor());
  final hours = safeSeconds ~/ 3600;
  final mins = (safeSeconds % 3600) ~/ 60;
  final secs = safeSeconds % 60;
  final mm = mins.toString().padLeft(2, '0');
  final ss = secs.toString().padLeft(2, '0');
  if (hours > 0) {
    return '$hours:$mm:$ss';
  }
  return '$mm:$ss';
}

String _formatIsoDate(DateTime date) {
  final local = date.toLocal();
  final y = local.year.toString().padLeft(4, '0');
  final m = local.month.toString().padLeft(2, '0');
  final d = local.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

String _detectImageMimeType(Uint8List bytes) {
  if (bytes.length >= 8 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47 &&
      bytes[4] == 0x0D &&
      bytes[5] == 0x0A &&
      bytes[6] == 0x1A &&
      bytes[7] == 0x0A) {
    return 'image/png';
  }
  if (bytes.length >= 3 &&
      bytes[0] == 0xFF &&
      bytes[1] == 0xD8 &&
      bytes[2] == 0xFF) {
    return 'image/jpeg';
  }
  if (bytes.length >= 6 &&
      bytes[0] == 0x47 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x38 &&
      (bytes[4] == 0x37 || bytes[4] == 0x39) &&
      bytes[5] == 0x61) {
    return 'image/gif';
  }
  if (bytes.length >= 12 &&
      bytes[0] == 0x52 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x46 &&
      bytes[8] == 0x57 &&
      bytes[9] == 0x45 &&
      bytes[10] == 0x42 &&
      bytes[11] == 0x50) {
    return 'image/webp';
  }
  if (bytes.length >= 2 && bytes[0] == 0x42 && bytes[1] == 0x4D) {
    return 'image/bmp';
  }
  return 'image/png';
}

String _sanitizeAudioMimeType(String rawMime) {
  final base = rawMime.split(';').first.trim().toLowerCase();
  if (base == 'audio/x-wav' || base == 'wav' || base == '.wav') {
    return 'audio/wav';
  }
  if (base == 'audio/mp3' || base == 'mp3' || base == '.mp3') {
    return 'audio/mpeg';
  }
  if (base == 'm4a' || base == '.m4a' || base == 'audio/x-m4a') {
    return 'audio/mp4';
  }
  if (base == 'webm' || base == '.webm') {
    return 'audio/webm';
  }
  if (base == 'ogg' || base == '.ogg' || base == 'opus' || base == '.opus') {
    return 'audio/ogg';
  }
  if (base == 'aac' || base == '.aac') {
    return 'audio/aac';
  }
  if (RegExp(r'^audio/[a-z0-9.+-]+$').hasMatch(base)) {
    return base;
  }
  return 'audio/mp4';
}

Map<String, List<AudioNote>> _mapAudioNotesToPages(
  Notebook notebook,
  List<NotePage> pagesToExport, {
  required bool isFullExport,
}) {
  final result = <String, List<AudioNote>>{};
  if (pagesToExport.isEmpty || notebook.audioNotes.isEmpty) {
    return result;
  }
  final exportedPageIds = <String>{for (final page in pagesToExport) page.id};
  final firstNotebookPageId =
      notebook.pages.isNotEmpty ? notebook.pages.first.id : null;

  for (final note in notebook.audioNotes) {
    String? targetPageId;
    final notePageId = note.pageId;
    if (notePageId != null && exportedPageIds.contains(notePageId)) {
      targetPageId = notePageId;
    } else {
      for (final bookmark in note.bookmarks) {
        if (exportedPageIds.contains(bookmark.pageId)) {
          targetPageId = bookmark.pageId;
          break;
        }
      }
      if (targetPageId == null && notePageId == null) {
        if (isFullExport) {
          targetPageId = pagesToExport.first.id;
        } else if (firstNotebookPageId != null &&
            exportedPageIds.contains(firstNotebookPageId)) {
          targetPageId = firstNotebookPageId;
        }
      }
    }
    if (targetPageId != null) {
      result.putIfAbsent(targetPageId, () => <AudioNote>[]).add(note);
    }
  }
  return result;
}

List<NotePage> _selectPagesToExport(
  Notebook notebook,
  List<int>? pageIndices,
) {
  final pagesToExport = <NotePage>[];
  if (pageIndices == null) {
    pagesToExport.addAll(notebook.pages);
  } else {
    final seen = <int>{};
    for (final idx in pageIndices) {
      if (idx >= 0 && idx < notebook.pages.length && seen.add(idx)) {
        pagesToExport.add(notebook.pages[idx]);
      }
    }
  }
  return pagesToExport;
}

const int kCloudReaderMaxImageBytesBeforeDownscale = 350 * 1024;
const int kCloudReaderMaxImageDimensionPx = 1280;
const double kCloudReaderPdfBackdropTargetWidth = 768.0;
const double kCloudReaderPdfBackdropMaxDimension = 1120.0;

({int width, int height}) _resolveHtmlPdfBackdropDimensions(
  ui.Size pageSize, {
  required bool embedAudioAsPlaceholders,
}) {
  if (embedAudioAsPlaceholders) {
    return computePdfBackdropRenderDimensions(
      pageSize,
      targetWidth: kCloudReaderPdfBackdropTargetWidth,
      maxDimension: kCloudReaderPdfBackdropMaxDimension,
    );
  }
  return computePdfBackdropRenderDimensions(pageSize);
}

Future<({Uint8List bytes, String mimeType})> _compactCloudImageIfOversized(
  Uint8List bytes,
  String mimeType,
) async {
  if (bytes.length <= kCloudReaderMaxImageBytesBeforeDownscale) {
    return (bytes: bytes, mimeType: mimeType);
  }
  ui.Codec? probeCodec;
  ui.Codec? resizedCodec;
  ui.Image? decodedImage;
  try {
    probeCodec = await ui.instantiateImageCodec(bytes);
    final probeFrame = await probeCodec.getNextFrame();
    decodedImage = probeFrame.image;
    final w = decodedImage.width;
    final h = decodedImage.height;
    final maxSide = math.max(w, h);
    if (maxSide <= kCloudReaderMaxImageDimensionPx) {
      return (bytes: bytes, mimeType: mimeType);
    }
    final scale = kCloudReaderMaxImageDimensionPx / maxSide;
    final targetW = math.max(1, (w * scale).round());
    final targetH = math.max(1, (h * scale).round());
    decodedImage.dispose();
    decodedImage = null;

    resizedCodec = await ui.instantiateImageCodec(
      bytes,
      targetWidth: targetW,
      targetHeight: targetH,
    );
    final resizedFrame = await resizedCodec.getNextFrame();
    decodedImage = resizedFrame.image;
    final pngData = await decodedImage.toByteData(
      format: ui.ImageByteFormat.png,
    );
    if (pngData == null) {
      return (bytes: bytes, mimeType: mimeType);
    }
    final pngBytes = pngData.buffer.asUint8List();
    if (pngBytes.isNotEmpty && pngBytes.length < bytes.length) {
      return (bytes: pngBytes, mimeType: 'image/png');
    }
  } catch (_) {
    // Keep original image bytes unchanged if codec downscaling is unsupported.
  } finally {
    decodedImage?.dispose();
    probeCodec?.dispose();
    resizedCodec?.dispose();
  }
  return (bytes: bytes, mimeType: mimeType);
}

Future<_PreparedHtmlExport> _buildPreparedHtml(
  Notebook notebook, {
  ImageStorage? imageStorage,
  PdfStorage? pdfStorage,
  AudioStorage? audioStorage,
  AppThemeTokens? themeTokens,
  ui.Brightness? brightness,
  List<int>? pageIndices,
  PdfPagePngRenderer? pdfPagePngRenderer,
  bool embedAudioAsPlaceholders = false,
}) async {
  final effectiveTokens = resolveEffectiveThemeTokens(
    themeTokens: themeTokens,
    brightness: brightness,
  );
  final effectiveBrightness =
      brightness ?? brightnessForThemeTokens(effectiveTokens);
  final pagesToExport = _selectPagesToExport(notebook, pageIndices);

  // Preload page images once per unique imageRefId.
  final imageDataUriCache = <String, String?>{};
  if (imageStorage != null) {
    final refs = <String>{
      for (final page in pagesToExport)
        for (final img in page.images) img.imageRefId,
    };
    for (final refId in refs) {
      try {
        final bytes = await imageStorage.loadImageBytes(refId);
        if (bytes != null && bytes.isNotEmpty) {
          final detectedMime = _detectImageMimeType(bytes);
          final optimized = embedAudioAsPlaceholders
              ? await _compactCloudImageIfOversized(bytes, detectedMime)
              : (bytes: bytes, mimeType: detectedMime);
          imageDataUriCache[refId] =
              'data:${optimized.mimeType};base64,${base64Encode(optimized.bytes)}';
        } else {
          imageDataUriCache[refId] = null;
        }
      } catch (_) {
        imageDataUriCache[refId] = null;
      }
    }
  }

  // Preload PDF page backdrops once per unique (doc, page, targetW, targetH).
  final pdfBackdropCache = <String, String?>{};
  final PdfPagePngRenderer? effectivePdfRenderer = pdfPagePngRenderer ??
      (pdfStorage != null
          ? (String docId, int pageNum, int targetW, int targetH) =>
              renderPdfPageBackdropPng(
                pdfStorage,
                docId,
                pageNum,
                targetW,
                targetH,
              )
          : null);

  var hasAnyPdfPage = false;
  if (effectivePdfRenderer != null) {
    for (final page in pagesToExport) {
      if (!page.isPdfPage) {
        continue;
      }
      hasAnyPdfPage = true;
      final size = page.effectiveLogicalSize;
      final renderDims = _resolveHtmlPdfBackdropDimensions(
        size,
        embedAudioAsPlaceholders: embedAudioAsPlaceholders,
      );
      final cacheKey =
          '${page.pdfDocumentId}::${page.pdfPageNumber}::${renderDims.width}x${renderDims.height}';
      if (pdfBackdropCache.containsKey(cacheKey)) {
        continue;
      }
      try {
        final pngBytes = await effectivePdfRenderer(
          page.pdfDocumentId!,
          page.pdfPageNumber!,
          renderDims.width,
          renderDims.height,
        );
        pdfBackdropCache[cacheKey] =
            (pngBytes != null && pngBytes.isNotEmpty)
                ? 'data:image/png;base64,${base64Encode(pngBytes)}'
                : null;
      } catch (_) {
        pdfBackdropCache[cacheKey] = null;
      }
    }
  } else {
    hasAnyPdfPage = pagesToExport.any((NotePage p) => p.isPdfPage);
  }

  // Associate and load audio recordings for exported pages.
  final audioByPageId = _mapAudioNotesToPages(
    notebook,
    pagesToExport,
    isFullExport: pageIndices == null,
  );
  final encodedAudioById = <String, _EncodedAudioClip>{};
  var embeddedAudioCount = 0;
  var missingAudioCount = 0;

  for (final notes in audioByPageId.values) {
    for (final note in notes) {
      if (encodedAudioById.containsKey(note.id)) {
        continue;
      }
      final safeMime = _sanitizeAudioMimeType(note.mimeType);
      String? dataUri;
      if (!embedAudioAsPlaceholders) {
        if (audioStorage != null) {
          try {
            final bytes = await audioStorage.loadAudioBytes(note.id);
            if (bytes != null && bytes.isNotEmpty) {
              dataUri = 'data:$safeMime;base64,${base64Encode(bytes)}';
            }
          } catch (_) {
            dataUri = null;
          }
        }
        if (dataUri != null) {
          embeddedAudioCount++;
        } else {
          missingAudioCount++;
        }
      }
      encodedAudioById[note.id] = _EncodedAudioClip(
        note: note,
        mimeType: safeMime,
        dataUri: dataUri,
        isPlaceholder: embedAudioAsPlaceholders,
      );
    }
  }

  final totalAudioCount = embedAudioAsPlaceholders
      ? encodedAudioById.length
      : embeddedAudioCount + missingAudioCount;
  final initialTheme =
      effectiveBrightness == ui.Brightness.dark ? 'dark' : 'light';
  final displayTitle = notebook.title.trim().isEmpty
      ? 'NoteFlow Notebook'
      : notebook.title.trim();
  final escapedTitle = _escapeHtml(displayTitle);

  final audioManifest = <String, List<Map<String, Object?>>>{};
  for (final page in pagesToExport) {
    final notes = audioByPageId[page.id];
    if (notes == null || notes.isEmpty) {
      continue;
    }
    audioManifest[page.id] = <Map<String, Object?>>[
      for (final note in notes)
        () {
          final clip = encodedAudioById[note.id]!;
          return <String, Object?>{
            'id': note.id,
            'title': note.title,
            'durationMs': note.durationMs,
            'mimeType': clip.mimeType,
            'dataUri': clip.dataUri,
            'bookmarks': <Map<String, Object?>>[
              for (final b in note.bookmarks)
                <String, Object?>{
                  'id': b.id,
                  'pageId': b.pageId,
                  'pageIndex': b.pageIndex,
                  'timestampMs': b.timestampMs,
                  'label': b.label,
                },
            ],
          };
        }(),
    ];
  }

  final buf = StringBuffer();
  buf.writeln('<!DOCTYPE html>');
  buf.writeln(
    '<html lang="en" data-theme="$initialTheme" data-smart-pdf="off">',
  );
  buf.writeln('<head>');
  buf.writeln('<meta charset="utf-8">');
  buf.writeln(
    '<meta name="viewport" content="width=device-width, initial-scale=1.0">',
  );
  buf.writeln('<title>$escapedTitle — NoteFlow</title>');
  buf.writeln('<style>');
  buf.write(_readerCss);
  buf.writeln('</style>');
  buf.writeln('</head>');
  buf.writeln('<body>');

  _writeHeader(
    buf,
    notebook: notebook,
    escapedTitle: escapedTitle,
    exportedCount: pagesToExport.length,
    totalAudioCount: totalAudioCount,
    hasAnyPdfPage: hasAnyPdfPage,
    initialTheme: initialTheme,
  );

  buf.writeln('<main class="reader-main" id="reader-main">');
  buf.writeln(
    '<div class="empty-filter-state" id="audio-filter-empty" hidden>',
  );
  buf.writeln(
    '<p>No exported pages contain voice recordings.</p>',
  );
  buf.writeln(
    '<button type="button" class="btn-secondary" id="clear-audio-filter-btn">Show all pages</button>',
  );
  buf.writeln('</div>');

  if (pagesToExport.isEmpty) {
    buf.writeln('<div class="empty-filter-state">');
    buf.writeln('<p>No pages selected for export.</p>');
    buf.writeln('</div>');
  } else {
    for (var i = 0; i < pagesToExport.length; i++) {
      final page = pagesToExport[i];
      final pageNotes = audioByPageId[page.id] ?? const <AudioNote>[];
      final pageClips = < _EncodedAudioClip >[
        for (final n in pageNotes) encodedAudioById[n.id]!,
      ];
      final size = page.effectiveLogicalSize;
      final dims = _resolveHtmlPdfBackdropDimensions(
        size,
        embedAudioAsPlaceholders: embedAudioAsPlaceholders,
      );
      final pdfCacheKey = page.isPdfPage
          ? '${page.pdfDocumentId}::${page.pdfPageNumber}::${dims.width}x${dims.height}'
          : null;
      final pdfDataUri =
          pdfCacheKey != null ? pdfBackdropCache[pdfCacheKey] : null;

      _writePageCard(
        buf,
        pageIndexInExport: i,
        totalExportedPages: pagesToExport.length,
        page: page,
        themeTokens: effectiveTokens,
        brightness: effectiveBrightness,
        pdfDataUri: pdfDataUri,
        imageDataUriCache: imageDataUriCache,
        pageClips: pageClips,
      );
    }
  }

  buf.writeln('</main>');

  buf.writeln(
    '<script type="application/json" id="noteflow-audio-manifest">${_encodeJsonForScript(audioManifest)}</script>',
  );
  buf.writeln('<script>');
  buf.write(_readerScript);
  buf.writeln('</script>');
  buf.writeln('</body>');
  buf.writeln('</html>');

  return _PreparedHtmlExport(
    html: buf.toString(),
    exportedPageCount: pagesToExport.length,
    embeddedAudioCount: embeddedAudioCount,
    missingAudioCount: missingAudioCount,
  );
}

void _writeHeader(
  StringBuffer buf, {
  required Notebook notebook,
  required String escapedTitle,
  required int exportedCount,
  required int totalAudioCount,
  required bool hasAnyPdfPage,
  required String initialTheme,
}) {
  final isDarkInitial = initialTheme == 'dark';
  final pageWord = exportedCount == 1 ? 'page' : 'pages';
  final updatedLabel = _formatIsoDate(notebook.updatedAt);

  buf.writeln('<header class="reader-header">');
  buf.writeln('<div class="header-inner">');

  // Brand + metadata cluster
  buf.writeln('<div class="header-brand">');
  buf.writeln('<div class="title-row">');
  buf.writeln('<span class="brand-mark" aria-hidden="true">$_svgNotebookIcon</span>');
  buf.writeln('<h1 class="notebook-title">$escapedTitle</h1>');
  buf.writeln('</div>');
  buf.writeln('<div class="meta-row">');
  buf.writeln('<span class="meta-item mono">$exportedCount $pageWord</span>');
  buf.writeln('<span class="meta-sep" aria-hidden="true">/</span>');
  buf.writeln('<span class="meta-item mono">Updated $updatedLabel</span>');
  for (final tag in notebook.tags) {
    buf.writeln('<span class="tag-pill">${_escapeHtml(tag)}</span>');
  }
  buf.writeln('</div>');
  buf.writeln('</div>');

  // Reader controls cluster
  buf.writeln('<div class="header-controls">');

  // Page jump + Prev/Next
  buf.writeln('<div class="control-group" role="group" aria-label="Page navigation">');
  buf.writeln(
    '<button type="button" class="icon-btn" id="prev-page-btn" aria-label="Previous page"${exportedCount <= 1 ? ' disabled' : ''}>$_svgChevronLeft</button>',
  );
  buf.writeln(
    '<select id="page-jump-select" class="page-select mono" aria-label="Jump to page"${exportedCount == 0 ? ' disabled' : ''}>',
  );
  if (exportedCount == 0) {
    buf.writeln('<option value="0">Page 0 of 0</option>');
  } else {
    for (var i = 0; i < exportedCount; i++) {
      buf.writeln('<option value="$i">Page ${i + 1}</option>');
    }
  }
  buf.writeln('</select>');
  buf.writeln(
    '<span class="page-status mono" id="page-status">${exportedCount == 0 ? 'Page 0 of 0' : 'Page 1 of $exportedCount'}</span>',
  );
  buf.writeln(
    '<button type="button" class="icon-btn" id="next-page-btn" aria-label="Next page"${exportedCount <= 1 ? ' disabled' : ''}>$_svgChevronRight</button>',
  );
  buf.writeln('</div>');

  // Zoom controls
  buf.writeln('<div class="control-group" role="group" aria-label="Zoom controls">');
  buf.writeln(
    '<button type="button" class="icon-btn" id="zoom-out-btn" aria-label="Zoom out">$_svgZoomOut</button>',
  );
  buf.writeln(
    '<button type="button" class="text-btn mono" id="zoom-reset-btn" aria-label="Reset zoom to 100%">100%</button>',
  );
  buf.writeln(
    '<button type="button" class="icon-btn" id="zoom-in-btn" aria-label="Zoom in">$_svgZoomIn</button>',
  );
  buf.writeln('</div>');

  // Audio filter toggle
  buf.writeln(
    '<button type="button" class="toggle-btn" id="audio-filter-btn" aria-pressed="false"${totalAudioCount == 0 ? ' disabled' : ''}>',
  );
  buf.writeln(_svgWaveformIcon);
  buf.writeln('<span>Pages with Audio</span>');
  buf.writeln('<span class="audio-count-badge mono">$totalAudioCount</span>');
  buf.writeln('</button>');

  if (hasAnyPdfPage) {
    buf.writeln(
      '<button type="button" class="toggle-btn" id="smart-pdf-btn" aria-pressed="false" title="Invert PDF pages in dark mode">Invert PDF</button>',
    );
  }

  // Light / Dark theme toggle
  buf.writeln(
    '<button type="button" class="toggle-btn" id="theme-toggle-btn" aria-pressed="$isDarkInitial" aria-label="Toggle light or dark theme">',
  );
  buf.writeln('<span class="theme-icon-light">$_svgSunIcon</span>');
  buf.writeln('<span class="theme-icon-dark">$_svgMoonIcon</span>');
  buf.writeln(
    '<span id="theme-toggle-label">${isDarkInitial ? 'Dark' : 'Light'}</span>',
  );
  buf.writeln('</button>');

  buf.writeln('</div>');
  buf.writeln('</div>');
  buf.writeln('</header>');
}

void _writePageCard(
  StringBuffer buf, {
  required int pageIndexInExport,
  required int totalExportedPages,
  required NotePage page,
  required AppThemeTokens? themeTokens,
  required ui.Brightness brightness,
  required String? pdfDataUri,
  required Map<String, String?> imageDataUriCache,
  required List<_EncodedAudioClip> pageClips,
}) {
  final hasAudio = pageClips.isNotEmpty;
  final baseSize = page.effectiveLogicalSize;
  final outSize = page.displayLogicalSize;
  final quarterTurns = page.rotationQuarterTurns % 4;
  final isPdfPage = page.isPdfPage;
  final paperColor = resolvePagePaperColor(
    page,
    brightness,
    themeTokens: themeTokens,
  );
  final templateLineColor = resolveTemplateLineColor(
    paperColor,
    page: page,
    themeTokens: themeTokens,
  );
  final isDarkPaper = !isPdfPage && isDarkPaperColor(paperColor);
  final surfaceBgCss =
      isPdfPage ? '' : 'background-color:${_colorToHexRgb(paperColor)};';
  final concealedTapeCount =
      page.tapes.where((StudyTape t) => !t.revealed).length;

  buf.writeln(
    '<article class="page-card" id="page-$pageIndexInExport" data-page-index="$pageIndexInExport" data-page-id="${_escapeHtml(page.id)}" data-has-audio="$hasAudio" style="--stagger-index:$pageIndexInExport;">',
  );

  // Card header
  buf.writeln('<div class="page-card-header">');
  buf.writeln('<div class="page-card-title-group">');
  buf.writeln(
    '<span class="page-badge mono">Page ${page.index + 1}</span>',
  );
  if (page.isPdfPage && page.pdfPageNumber != null) {
    buf.writeln(
      '<span class="subtle-pill mono">PDF p.${page.pdfPageNumber}</span>',
    );
  }
  if (page.bookmarked) {
    final label = page.bookmarkLabel?.trim();
    final text =
        (label != null && label.isNotEmpty) ? label : 'Bookmarked';
    buf.writeln(
      '<span class="bookmark-pill">$_svgBookmarkIcon<span>${_escapeHtml(text)}</span></span>',
    );
  }
  buf.writeln('</div>');

  buf.writeln('<div class="page-card-meta-group">');
  if (concealedTapeCount > 0) {
    buf.writeln(
      '<span class="subtle-hint">$concealedTapeCount study ${concealedTapeCount == 1 ? 'tape' : 'tapes'} — click to peek</span>',
    );
  }
  if (hasAudio) {
    buf.writeln(
      '<span class="audio-page-pill mono">${pageClips.length} ${pageClips.length == 1 ? 'recording' : 'recordings'}</span>',
    );
  }
  buf.writeln('</div>');
  buf.writeln('</div>');

  // Built-in per-page audio bar
  if (hasAudio) {
    _writePageAudioBar(
      buf,
      pageId: page.id,
      clips: pageClips,
    );
  }

  // Page canvas viewport + scaled coordinate container
  buf.writeln('<div class="page-scroll-frame">');
  buf.writeln(
    '<div class="page-stage" data-base-w="${_fmt(outSize.width)}" data-base-h="${_fmt(outSize.height)}" style="width:${_fmt(outSize.width)}px;height:${_fmt(outSize.height)}px;">',
  );
  buf.writeln(
    '<div class="page-surface" style="width:${_fmt(outSize.width)}px;height:${_fmt(outSize.height)}px;$surfaceBgCss">',
  );

  final rotationCss = switch (quarterTurns) {
    1 =>
      'transform-origin:0 0;transform:translate(${_fmt(baseSize.height)}px,0) rotate(90deg);',
    2 =>
      'transform-origin:0 0;transform:translate(${_fmt(baseSize.width)}px,${_fmt(baseSize.height)}px) rotate(180deg);',
    3 =>
      'transform-origin:0 0;transform:translate(0,${_fmt(baseSize.width)}px) rotate(270deg);',
    _ => '',
  };

  buf.writeln(
    '<div class="page-unrotated" style="width:${_fmt(baseSize.width)}px;height:${_fmt(baseSize.height)}px;$rotationCss">',
  );

  // 1. Paper background + vector template SVG (skipped for imported PDF pages)
  if (!isPdfPage) {
    _writePaperTemplateSvg(
      buf,
      pageIndexInExport: pageIndexInExport,
      page: page,
      size: baseSize,
      paperColor: paperColor,
      lineColor: templateLineColor,
    );
  }

  // 2. Imported PDF page backdrop (underneath annotations)
  if (page.isPdfPage) {
    if (pdfDataUri != null) {
      buf.writeln(
        '<img class="pdf-backdrop" src="$pdfDataUri" alt="PDF page ${page.pdfPageNumber}" style="width:${_fmt(baseSize.width)}px;height:${_fmt(baseSize.height)}px;" />',
      );
    } else {
      buf.writeln(
        '<div class="pdf-missing-banner" aria-label="PDF backdrop unavailable offline"><span>PDF page ${page.pdfPageNumber ?? ''} unavailable offline</span></div>',
      );
    }
  }

  // 3. Cropped Page Images
  if (page.images.isNotEmpty) {
    buf.writeln('<div class="page-images-layer">');
    for (final img in page.images) {
      _writePageImage(
        buf,
        image: img,
        dataUri: imageDataUriCache[img.imageRefId],
      );
    }
    buf.writeln('</div>');
  }

  // 4. Ink, Highlighters, Shapes & Stickers (SVG)
  _writeInkLayerSvg(
    buf,
    page: page,
    size: baseSize,
    isDarkPaper: isDarkPaper,
  );

  // 5. Study Tapes (interactive peel-to-peek when !revealed)
  if (concealedTapeCount > 0) {
    buf.writeln('<div class="study-tapes-layer">');
    var tapeCounter = 0;
    for (final tape in page.tapes) {
      if (tape.revealed) {
        continue;
      }
      _writeStudyTape(
        buf,
        tape: tape,
        patternId: 'tape-pat-$pageIndexInExport-${tapeCounter++}',
      );
    }
    buf.writeln('</div>');
  }

  // 6. Text Boxes (strictly HTML-escaped with pre-wrap)
  if (page.textBoxes.isNotEmpty) {
    buf.writeln('<div class="text-boxes-layer">');
    for (final box in page.textBoxes) {
      buf.writeln(
        '<div class="page-text-box" style="left:${_fmt(box.x)}px;top:${_fmt(box.y)}px;width:${_fmt(box.width)}px;font-size:${_fmt(box.fontSize)}px;color:${_argbToCssColor(box.colorValue)};font-weight:${box.bold ? '700' : '400'};font-style:${box.italic ? 'italic' : 'normal'};">${_escapeHtml(box.text)}</div>',
      );
    }
    buf.writeln('</div>');
  }

  buf.writeln('</div>'); // .page-unrotated
  buf.writeln('</div>'); // .page-surface
  buf.writeln('</div>'); // .page-stage
  buf.writeln('</div>'); // .page-scroll-frame
  buf.writeln('</article>');
}

void _writePageAudioBar(
  StringBuffer buf, {
  required String pageId,
  required List<_EncodedAudioClip> clips,
}) {
  final active = clips.first;
  final escapedPageId = _escapeHtml(pageId);
  final activeDurSec = math.max(0.0, active.note.durationMs / 1000.0);
  final formattedDur = _formatDurationMs(active.note.durationMs);
  final anyUnavailable = clips.any((_EncodedAudioClip c) => !c.isAvailable);
  final isPlaceholder = active.isPlaceholder;

  buf.writeln(
    '<section class="page-audio-bar" data-page-id="$escapedPageId" data-active-clip="0">',
  );

  // Top row: clip title, availability indicator, playback speed toggle
  buf.writeln('<div class="audio-bar-top">');
  buf.writeln('<div class="audio-title-wrap">');
  buf.writeln('<span class="audio-icon" aria-hidden="true">$_svgWaveformIcon</span>');
  buf.writeln(
    '<span class="audio-clip-title">${_escapeHtml(active.note.title)}</span>',
  );
  if (isPlaceholder) {
    buf.writeln(
      '<span class="audio-unavailable-badge">Audio recording unavailable</span>',
    );
  } else if (anyUnavailable) {
    buf.writeln(
      '<span class="audio-unavailable-badge"${active.isAvailable ? ' hidden' : ''}>Audio recording unavailable offline</span>',
    );
  }
  buf.writeln('</div>');
  buf.writeln(
    '<button type="button" class="audio-speed-btn mono" data-rate-index="0" data-rates="1x,1.25x,1.5x,2x" aria-label="Playback speed">1x</button>',
  );
  buf.writeln('</div>');

  // Clip switcher pills when multiple clips exist on the page
  if (clips.length > 1) {
    buf.writeln('<div class="audio-clip-pills" role="tablist" aria-label="Audio recordings">');
    for (var i = 0; i < clips.length; i++) {
      final clip = clips[i];
      final suffix =
          (clip.isAvailable || clip.isPlaceholder) ? '' : ' (Unavailable)';
      final unavailableClass =
          (clip.isAvailable || clip.isPlaceholder) ? '' : ' unavailable';
      buf.writeln(
        '<button type="button" role="tab" aria-selected="${i == 0}" class="audio-clip-pill${i == 0 ? ' active' : ''}$unavailableClass" data-clip-index="$i">${i + 1} · ${_escapeHtml(clip.note.title)}$suffix</button>',
      );
    }
    buf.writeln('</div>');
  }

  // Transport controls: play/pause + timeline scrubber + MM:SS / MM:SS
  buf.writeln('<div class="audio-transport">');
  buf.writeln(
    '<button type="button" class="audio-play-btn" aria-label="Play audio"${active.isAvailable ? '' : ' disabled'}>',
  );
  buf.writeln('<span class="icon-play">$_svgPlayIcon</span>');
  buf.writeln('<span class="icon-pause" hidden>$_svgPauseIcon</span>');
  buf.writeln('</button>');
  buf.writeln(
    '<input type="range" class="audio-scrubber" min="0" max="${_fmt(activeDurSec > 0 ? activeDurSec : 1.0)}" value="0" step="0.05" aria-label="Audio timeline"${active.isAvailable ? '' : ' disabled'} />',
  );
  buf.writeln(
    '<span class="audio-time mono">00:00 / $formattedDur</span>',
  );
  buf.writeln('</div>');

  // Bookmark jump chips
  buf.writeln(
    '<div class="audio-bookmarks"${active.note.bookmarks.isEmpty ? ' hidden' : ''}>',
  );
  for (final bm in active.note.bookmarks) {
    final label = (bm.label != null && bm.label!.trim().isNotEmpty)
        ? bm.label!.trim()
        : 'Page ${bm.pageIndex + 1}';
    buf.writeln(
      '<button type="button" class="audio-bookmark-chip" data-ms="${bm.timestampMs}"${active.isAvailable ? '' : ' disabled'}>',
    );
    buf.writeln(
      '<span class="bm-time mono">${_formatDurationMs(bm.timestampMs)}</span>',
    );
    buf.writeln('<span class="bm-label">${_escapeHtml(label)}</span>');
    buf.writeln('</button>');
  }
  buf.writeln('</div>');

  // Embedded Base64 <audio> element or lightweight cloud placeholder
  if (isPlaceholder) {
    buf.writeln(
      '<audio class="page-audio-el" preload="metadata" playsinline data-noteflow-audio-id="${_escapeHtml(active.note.id)}" data-mime-type="${_escapeHtml(active.mimeType)}"></audio>',
    );
  } else if (active.dataUri != null) {
    buf.writeln(
      '<audio class="page-audio-el" preload="metadata" playsinline src="${active.dataUri}"></audio>',
    );
  } else {
    buf.writeln('<audio class="page-audio-el" preload="metadata" playsinline></audio>');
  }
  buf.writeln('</section>');
}

void _writePaperTemplateSvg(
  StringBuffer buf, {
  required int pageIndexInExport,
  required NotePage page,
  required ui.Size size,
  required ui.Color paperColor,
  required ui.Color lineColor,
}) {
  final w = _fmt(size.width);
  final h = _fmt(size.height);
  final paperHex = _colorToHexRgb(paperColor);
  final lineHex = _colorToHexRgb(lineColor);
  final lineOpacity =
      (lineColor.a * page.templateLineOpacity.clamp(0.1, 1.0)).clamp(0.05, 1.0);

  buf.writeln(
    '<svg class="paper-layer" viewBox="0 0 $w $h" width="$w" height="$h" aria-hidden="true">',
  );
  buf.writeln('<rect x="0" y="0" width="$w" height="$h" fill="$paperHex"/>');

  if (page.template != PaperTemplate.blank) {
    final step = page.effectiveTemplateSpacing;
    final opStr = _fmt(lineOpacity);
    switch (page.template) {
      case PaperTemplate.blank:
        break;
      case PaperTemplate.dotted:
        final halfStep = _fmt(step * 0.5);
        final stepStr = _fmt(step);
        final coverW = _fmt(math.max(0.0, size.width - step * 0.5 - 0.5));
        final coverH = _fmt(math.max(0.0, size.height - step * 0.5 - 0.5));
        final patId = 'tpl-dot-$pageIndexInExport';
        buf.writeln(
          '<defs><pattern id="$patId" x="$halfStep" y="$halfStep" width="$stepStr" height="$stepStr" patternUnits="userSpaceOnUse">',
        );
        buf.writeln(
          '<circle cx="$halfStep" cy="$halfStep" r="1" fill="$lineHex" fill-opacity="$opStr"/>',
        );
        buf.writeln('</pattern></defs>');
        buf.writeln(
          '<rect x="$halfStep" y="$halfStep" width="$coverW" height="$coverH" fill="url(#$patId)"/>',
        );
      case PaperTemplate.grid:
        final pathBuf = StringBuffer();
        for (var x = step; x < size.width; x += step) {
          pathBuf.write('M${_fmt(x)} 0V$h');
        }
        for (var y = step; y < size.height; y += step) {
          pathBuf.write('M0 ${_fmt(y)}H$w');
        }
        if (pathBuf.isNotEmpty) {
          buf.writeln(
            '<path d="$pathBuf" stroke="$lineHex" stroke-opacity="$opStr" stroke-width="0.85" fill="none"/>',
          );
        }
      case PaperTemplate.lined:
        final pathBuf = StringBuffer();
        for (var y = step * 2.0; y < size.height; y += step) {
          pathBuf.write('M0 ${_fmt(y)}H$w');
        }
        if (pathBuf.isNotEmpty) {
          buf.writeln(
            '<path d="$pathBuf" stroke="$lineHex" stroke-opacity="$opStr" stroke-width="0.9" fill="none"/>',
          );
        }
        if (page.showMarginLine &&
            page.canvasMode != CanvasMode.infiniteCanvas &&
            size.width > 112.0) {
          final marginOp = _fmt((lineOpacity * 0.75).clamp(0.05, 1.0));
          buf.writeln(
            '<line x1="56" y1="0" x2="56" y2="$h" stroke="$lineHex" stroke-opacity="$marginOp" stroke-width="1"/>',
          );
        }
    }
  }
  buf.writeln('</svg>');
}

void _writePageImage(
  StringBuffer buf, {
  required PageImage image,
  required String? dataUri,
}) {
  final left = _fmt(image.x);
  final top = _fmt(image.y);
  final w = _fmt(image.width);
  final h = _fmt(image.height);

  if (dataUri == null) {
    buf.writeln(
      '<div class="page-image-box page-image-missing" style="left:${left}px;top:${top}px;width:${w}px;height:${h}px;">',
    );
    buf.writeln(_svgImagePlaceholderIcon);
    buf.writeln('<span>Image unavailable</span>');
    buf.writeln('</div>');
    return;
  }

  final spanX =
      (image.cropRight - image.cropLeft).clamp(PageImage.minCropSpan, 1.0);
  final spanY =
      (image.cropBottom - image.cropTop).clamp(PageImage.minCropSpan, 1.0);
  final totalW = image.width / spanX;
  final totalH = image.height / spanY;
  final offsetX = -image.cropLeft * totalW;
  final offsetY = -image.cropTop * totalH;

  buf.writeln(
    '<div class="page-image-box" style="left:${left}px;top:${top}px;width:${w}px;height:${h}px;">',
  );
  buf.writeln(
    '<img src="$dataUri" alt="Page image" style="left:${_fmt(offsetX)}px;top:${_fmt(offsetY)}px;width:${_fmt(totalW)}px;height:${_fmt(totalH)}px;" />',
  );
  buf.writeln('</div>');
}

void _writeInkLayerSvg(
  StringBuffer buf, {
  required NotePage page,
  required ui.Size size,
  required bool isDarkPaper,
}) {
  final hasVisibleInk = page.layers.any(
    (NoteLayer layer) =>
        layer.visible &&
        layer.strokes.any(
          (Stroke s) =>
              s.toolType != StrokeToolType.eraser && s.points.isNotEmpty,
        ),
  );
  if (!hasVisibleInk) {
    return;
  }

  final w = _fmt(size.width);
  final h = _fmt(size.height);
  buf.writeln(
    '<svg class="ink-layer" viewBox="0 0 $w $h" width="$w" height="$h" aria-hidden="true">',
  );

  for (final layer in page.layers) {
    if (!layer.visible || layer.strokes.isEmpty) {
      continue;
    }
    final layerOp = layer.opacity.isFinite
        ? layer.opacity.clamp(0.0, 1.0).toDouble()
        : 1.0;
    final wrapLayer = layerOp < 0.999;
    if (wrapLayer) {
      buf.writeln('<g opacity="${_fmt(layerOp)}">');
    }

    for (final stroke in layer.strokes) {
      if (stroke.toolType == StrokeToolType.eraser || stroke.points.isEmpty) {
        continue;
      }
      _writeStrokeSvg(buf, stroke, isDarkPaper: isDarkPaper);
    }

    if (wrapLayer) {
      buf.writeln('</g>');
    }
  }

  buf.writeln('</svg>');
}

void _writeStrokeSvg(
  StringBuffer buf,
  Stroke stroke, {
  required bool isDarkPaper,
}) {
  final colorHex = _argbToHexRgb(stroke.colorValue);
  final safeOpacity = stroke.opacity.isFinite
      ? stroke.opacity.clamp(0.0, 1.0).toDouble()
      : 1.0;
  final isHighlighter = stroke.toolType == StrokeToolType.highlighter ||
      stroke.brushProfile == BrushProfile.highlighter;
  final blendStyle = isHighlighter
      ? ' style="mix-blend-mode:${isDarkPaper ? 'screen' : 'multiply'}"'
      : '';
  final safeBaseWidth =
      stroke.baseWidth.isFinite ? stroke.baseWidth.clamp(0.5, 100.0) : 3.0;

  // Snapped geometric shapes
  if (stroke.shapeKind != null && stroke.points.length >= 2) {
    _writeSnappedShapeSvg(
      buf,
      stroke,
      colorHex: colorHex,
      opacity: safeOpacity,
      baseWidth: safeBaseWidth,
      isHighlighter: isHighlighter,
      blendStyle: blendStyle,
    );
    return;
  }

  // Precision-erased baked pieces render verbatim at exact stored positions & widths.
  if (stroke.hasBakedWidths && stroke.shapeKind == null) {
    if (stroke.strokePattern != StrokePattern.solid && stroke.points.length >= 2) {
      _writePatternedStrokeSvg(
        buf,
        stroke.points,
        colorHex: colorHex,
        opacity: safeOpacity,
        baseWidth: safeBaseWidth,
        brushProfile: isHighlighter ? BrushProfile.highlighter : stroke.brushProfile,
        smoothing: 0.0,
        pressureCurve: stroke.pressureCurve,
        velocityTaper: 0.0,
        tiltShading: stroke.tiltShading,
        isDotted: stroke.strokePattern == StrokePattern.dotted,
        blendStyle: blendStyle,
        smooth: false,
        useBakedWidths: true,
      );
      return;
    }
    if (stroke.points.length >= 2) {
      final runs = computeBakedWidthRuns(stroke);
      final wrapGroup =
          runs.length > 1 && (safeOpacity < 0.999 || isHighlighter);
      if (wrapGroup) {
        final opAttr =
            safeOpacity < 0.999 ? ' opacity="${_fmt(safeOpacity)}"' : '';
        buf.writeln('<g$opAttr$blendStyle>');
      }
      final opAttr = !wrapGroup && safeOpacity < 0.999
          ? ' stroke-opacity="${_fmt(safeOpacity)}"'
          : '';
      final styleAttr = wrapGroup ? '' : blendStyle;
      for (final run in runs) {
        final pathBuf = StringBuffer(
          'M${_fmt(run.points.first.x)} ${_fmt(run.points.first.y)}',
        );
        for (var i = 1; i < run.points.length; i++) {
          final pt = run.points[i];
          pathBuf.write('L${_fmt(pt.x)} ${_fmt(pt.y)}');
        }
        buf.writeln(
          '<path d="$pathBuf" fill="none" stroke="$colorHex" stroke-width="${_fmt(run.width)}" stroke-linecap="round" stroke-linejoin="round"$opAttr$styleAttr/>',
        );
      }
      if (wrapGroup) {
        buf.writeln('</g>');
      }
      return;
    }
    final p0 = stroke.points.first;
    final radius = math.max((p0.width ?? safeBaseWidth) * 0.5, 0.5);
    final opAttr =
        safeOpacity < 0.999 ? ' fill-opacity="${_fmt(safeOpacity)}"' : '';
    buf.writeln(
      '<circle cx="${_fmt(p0.x)}" cy="${_fmt(p0.y)}" r="${_fmt(radius)}" fill="$colorHex"$opAttr$blendStyle/>',
    );
    return;
  }

  // Patterned strokes (dashed / dotted)
  if (stroke.strokePattern != StrokePattern.solid && stroke.points.length >= 2) {
    _writePatternedStrokeSvg(
      buf,
      stroke.points,
      colorHex: colorHex,
      opacity: safeOpacity,
      baseWidth: safeBaseWidth,
      brushProfile: isHighlighter ? BrushProfile.highlighter : stroke.brushProfile,
      smoothing: stroke.smoothing,
      pressureCurve: stroke.pressureCurve,
      velocityTaper: stroke.velocityTaper,
      tiltShading: stroke.tiltShading,
      isDotted: stroke.strokePattern == StrokePattern.dotted,
      blendStyle: blendStyle,
      smooth: true,
    );
    return;
  }

  // Variable-width or highlighter ribbon polygon
  if (stroke.points.length >= 2) {
    final ribbon = buildRibbonPolygon(
      stroke.points,
      baseWidth: safeBaseWidth,
      brushProfile: isHighlighter ? BrushProfile.highlighter : stroke.brushProfile,
      smoothing: stroke.smoothing,
      pressureCurve: stroke.pressureCurve,
      velocityTaper: stroke.velocityTaper,
      tiltShading: stroke.tiltShading,
    );
    if (ribbon != null && ribbon.outlinePoints.length >= 3) {
      final pathBuf = StringBuffer();
      final first = ribbon.outlinePoints.first;
      pathBuf.write('M${_fmt(first.dx)} ${_fmt(first.dy)}');
      for (var i = 1; i < ribbon.outlinePoints.length; i++) {
        final pt = ribbon.outlinePoints[i];
        pathBuf.write('L${_fmt(pt.dx)} ${_fmt(pt.dy)}');
      }
      pathBuf.write('Z');
      final opAttr =
          safeOpacity < 0.999 ? ' fill-opacity="${_fmt(safeOpacity)}"' : '';
      buf.writeln(
        '<path d="$pathBuf" fill="$colorHex"$opAttr$blendStyle/>',
      );
      return;
    }
  }

  // Single-point tap or collapsed stroke -> circle dot
  final p0 = stroke.points.first;
  final radius = math.max(
    isHighlighter ? safeBaseWidth * 0.5 : safeBaseWidth * 0.45,
    0.5,
  );
  final opAttr =
      safeOpacity < 0.999 ? ' fill-opacity="${_fmt(safeOpacity)}"' : '';
  buf.writeln(
    '<circle cx="${_fmt(p0.x)}" cy="${_fmt(p0.y)}" r="${_fmt(radius)}" fill="$colorHex"$opAttr$blendStyle/>',
  );
}

void _writeSnappedShapeSvg(
  StringBuffer buf,
  Stroke stroke, {
  required String colorHex,
  required double opacity,
  required double baseWidth,
  required bool isHighlighter,
  required String blendStyle,
}) {
  final points = stroke.points;
  final shapeKind = stroke.shapeKind!;

  if (stroke.strokePattern != StrokePattern.solid) {
    final opAttr = opacity < 0.999 ? ' opacity="${_fmt(opacity)}"' : '';
    buf.writeln('<g$opAttr$blendStyle>');
    _writePatternedStrokeSvg(
      buf,
      points,
      colorHex: colorHex,
      opacity: 1.0,
      baseWidth: baseWidth,
      brushProfile:
          isHighlighter ? BrushProfile.highlighter : BrushProfile.ballpoint,
      smoothing: 0.0,
      pressureCurve: 1.0,
      velocityTaper: 0.0,
      tiltShading: 0.0,
      isDotted: stroke.strokePattern == StrokePattern.dotted,
      blendStyle: '',
      smooth: false,
    );
    if (shapeKind == SnappedShapeKind.arrow && points.length >= 2) {
      final wings = arrowHeadSegments(
        ui.Offset(points.first.x, points.first.y),
        ui.Offset(points.last.x, points.last.y),
        baseWidth,
      );
      for (final wing in wings) {
        buf.writeln(
          '<line x1="${_fmt(wing.a.dx)}" y1="${_fmt(wing.a.dy)}" x2="${_fmt(wing.b.dx)}" y2="${_fmt(wing.b.dy)}" stroke="$colorHex" stroke-width="${_fmt(baseWidth)}" stroke-linecap="round"/>',
        );
      }
    }
    buf.writeln('</g>');
    return;
  }

  final cap = isHighlighter ? 'square' : 'round';
  final join = isHighlighter ? 'miter' : 'round';
  final widthStr = _fmt(baseWidth);
  final opAttr =
      opacity < 0.999 ? ' stroke-opacity="${_fmt(opacity)}"' : '';
  final common =
      'fill="none" stroke="$colorHex" stroke-width="$widthStr" stroke-linecap="$cap" stroke-linejoin="$join"';

  switch (shapeKind) {
    case SnappedShapeKind.line:
      buf.writeln(
        '<line x1="${_fmt(points.first.x)}" y1="${_fmt(points.first.y)}" x2="${_fmt(points.last.x)}" y2="${_fmt(points.last.y)}" $common$opAttr$blendStyle/>',
      );
    case SnappedShapeKind.arrow:
      final start = ui.Offset(points.first.x, points.first.y);
      final tip = ui.Offset(points.last.x, points.last.y);
      final wings = arrowHeadSegments(start, tip, baseWidth);
      final pathBuf = StringBuffer(
        'M${_fmt(start.dx)} ${_fmt(start.dy)}L${_fmt(tip.dx)} ${_fmt(tip.dy)}',
      );
      for (final wing in wings) {
        pathBuf.write(
          'M${_fmt(wing.a.dx)} ${_fmt(wing.a.dy)}L${_fmt(wing.b.dx)} ${_fmt(wing.b.dy)}',
        );
      }
      buf.writeln('<path d="$pathBuf" $common$opAttr$blendStyle/>');
    case SnappedShapeKind.rectangle:
    case SnappedShapeKind.triangle:
      final pathBuf = StringBuffer(
        'M${_fmt(points.first.x)} ${_fmt(points.first.y)}',
      );
      for (var i = 1; i < points.length; i++) {
        pathBuf.write('L${_fmt(points[i].x)} ${_fmt(points[i].y)}');
      }
      pathBuf.write('Z');
      buf.writeln('<path d="$pathBuf" $common$opAttr$blendStyle/>');
    case SnappedShapeKind.ellipse:
      var minX = points.first.x;
      var maxX = points.first.x;
      var minY = points.first.y;
      var maxY = points.first.y;
      for (final p in points) {
        if (p.x < minX) minX = p.x;
        if (p.x > maxX) maxX = p.x;
        if (p.y < minY) minY = p.y;
        if (p.y > maxY) maxY = p.y;
      }
      final cx = (minX + maxX) * 0.5;
      final cy = (minY + maxY) * 0.5;
      final rx = math.max(0.5, (maxX - minX) * 0.5);
      final ry = math.max(0.5, (maxY - minY) * 0.5);
      buf.writeln(
        '<ellipse cx="${_fmt(cx)}" cy="${_fmt(cy)}" rx="${_fmt(rx)}" ry="${_fmt(ry)}" $common$opAttr$blendStyle/>',
      );
  }
}

void _writePatternedStrokeSvg(
  StringBuffer buf,
  List<StrokePoint> rawPoints, {
  required String colorHex,
  required double opacity,
  required double baseWidth,
  required BrushProfile brushProfile,
  required double smoothing,
  required double pressureCurve,
  required double velocityTaper,
  required double tiltShading,
  required bool isDotted,
  required String blendStyle,
  required bool smooth,
  bool useBakedWidths = false,
}) {
  final points = smooth
      ? prepareInkPoints(
          rawPoints,
          smoothing: smoothing,
          baseWidth: baseWidth,
        )
      : List<StrokePoint>.from(rawPoints);
  if (points.length < 2) {
    return;
  }

  final halfWidths = useBakedWidths
      ? <double>[
          for (final p in points) math.max((p.width ?? baseWidth) * 0.5, 0.25),
        ]
      : computeRibbonHalfWidths(
          points,
          baseWidth: baseWidth,
          brushProfile: brushProfile,
          pressureCurve: pressureCurve,
          velocityTaper: velocityTaper,
          tiltShading: tiltShading,
        );

  final opAttr = opacity < 0.999 ? ' opacity="${_fmt(opacity)}"' : '';
  buf.writeln('<g$opAttr$blendStyle>');

  if (isDotted) {
    final step = math.max(baseWidth * 2.2, 7.0);
    var accum = 0.0;
    buf.writeln(
      '<circle cx="${_fmt(points.first.x)}" cy="${_fmt(points.first.y)}" r="${_fmt(halfWidths.first)}" fill="$colorHex"/>',
    );
    for (var i = 1; i < points.length; i++) {
      final ax = points[i - 1].x;
      final ay = points[i - 1].y;
      final bx = points[i].x;
      final by = points[i].y;
      final dx = bx - ax;
      final dy = by - ay;
      final segLen = math.sqrt(dx * dx + dy * dy);
      if (segLen <= 1e-4) {
        continue;
      }
      var cursor = step - accum;
      while (cursor <= segLen) {
        final t = cursor / segLen;
        final px = ax + dx * t;
        final py = ay + dy * t;
        final r = halfWidths[i - 1] + (halfWidths[i] - halfWidths[i - 1]) * t;
        buf.writeln(
          '<circle cx="${_fmt(px)}" cy="${_fmt(py)}" r="${_fmt(r)}" fill="$colorHex"/>',
        );
        cursor += step;
      }
      accum = (accum + segLen) % step;
    }
    buf.writeln('</g>');
    return;
  }

  final dashLen = math.max(baseWidth * 3.0, 9.0);
  final gapLen = math.max(baseWidth * 2.0, 6.0);
  var remaining = dashLen;
  var drawing = true;

  for (var i = 1; i < points.length; i++) {
    final ax = points[i - 1].x;
    final ay = points[i - 1].y;
    final bx = points[i].x;
    final by = points[i].y;
    final dx = bx - ax;
    final dy = by - ay;
    final segLen = math.sqrt(dx * dx + dy * dy);
    if (segLen <= 1e-4) {
      continue;
    }
    final width = math.max(halfWidths[i - 1] + halfWidths[i], 0.5);
    var consumed = 0.0;
    while (consumed < segLen - 1e-4) {
      final take = math.min(remaining, segLen - consumed);
      final t0 = consumed / segLen;
      final t1 = (consumed + take) / segLen;
      if (drawing) {
        buf.writeln(
          '<line x1="${_fmt(ax + dx * t0)}" y1="${_fmt(ay + dy * t0)}" x2="${_fmt(ax + dx * t1)}" y2="${_fmt(ay + dy * t1)}" stroke="$colorHex" stroke-width="${_fmt(width)}" stroke-linecap="round"/>',
        );
      }
      consumed += take;
      remaining -= take;
      if (remaining <= 1e-4) {
        drawing = !drawing;
        remaining = drawing ? dashLen : gapLen;
      }
    }
  }
  buf.writeln('</g>');
}

void _writeStudyTape(
  StringBuffer buf, {
  required StudyTape tape,
  required String patternId,
}) {
  final w = math.max(1.0, tape.width);
  final h = math.max(1.0, tape.height);
  final radius = math.min(6.0, math.min(w, h) * 0.25);
  final baseHex = _argbToHexRgb(tape.colorValue);
  final detailHex = _darkenColorHex(ui.Color(tape.colorValue), 0.22);
  final wStr = _fmt(w);
  final hStr = _fmt(h);
  final rStr = _fmt(radius);
  final peelSize = math.min(12.0, math.min(w, h) * 0.45);
  final peelStr = _fmt(peelSize);

  buf.writeln(
    '<button type="button" class="study-tape" data-tape-id="${_escapeHtml(tape.id)}" aria-pressed="false" aria-label="Study tape, click to peek" style="left:${_fmt(tape.x)}px;top:${_fmt(tape.y)}px;width:${wStr}px;height:${hStr}px;border-radius:${rStr}px;">',
  );
  buf.writeln(
    '<svg class="study-tape-svg" viewBox="0 0 $wStr $hStr" width="$wStr" height="$hStr" aria-hidden="true">',
  );

  if (tape.pattern != TapePattern.solid) {
    buf.writeln('<defs>');
    if (tape.pattern == TapePattern.striped) {
      buf.writeln(
        '<pattern id="$patternId" width="10" height="10" patternUnits="userSpaceOnUse" patternTransform="rotate(45)">',
      );
      buf.writeln(
        '<line x1="0" y1="0" x2="0" y2="10" stroke="$detailHex" stroke-width="2.5" stroke-opacity="0.34"/>',
      );
      buf.writeln('</pattern>');
    } else {
      buf.writeln(
        '<pattern id="$patternId" width="9" height="9" patternUnits="userSpaceOnUse">',
      );
      buf.writeln(
        '<circle cx="4.5" cy="4.5" r="1.5" fill="$detailHex" fill-opacity="0.34"/>',
      );
      buf.writeln('</pattern>');
    }
    buf.writeln('</defs>');
  }

  buf.writeln(
    '<rect class="tape-body" x="0.5" y="0.5" width="${_fmt(math.max(0.5, w - 1.0))}" height="${_fmt(math.max(0.5, h - 1.0))}" rx="$rStr" ry="$rStr" fill="$baseHex" stroke="$detailHex" stroke-opacity="0.48" stroke-width="1"/>',
  );
  if (tape.pattern != TapePattern.solid) {
    buf.writeln(
      '<rect class="tape-pattern" x="0.5" y="0.5" width="${_fmt(math.max(0.5, w - 1.0))}" height="${_fmt(math.max(0.5, h - 1.0))}" rx="$rStr" ry="$rStr" fill="url(#$patternId)"/>',
    );
  }
  buf.writeln(
    '<polygon class="tape-peel-corner" points="${_fmt(w - peelSize)},0 $wStr,$peelStr ${_fmt(w - peelSize)},$peelStr" fill="#FFFFFF" fill-opacity="0.55"/>',
  );
  buf.writeln('</svg>');
  buf.writeln('</button>');
}

String _darkenColorHex(ui.Color base, double amount) {
  final r = ((base.r * (1.0 - amount) * 255.0).round().clamp(16, 220))
      .toRadixString(16)
      .padLeft(2, '0');
  final g = ((base.g * (1.0 - amount) * 255.0).round().clamp(16, 220))
      .toRadixString(16)
      .padLeft(2, '0');
  final b = ((base.b * (1.0 - amount) * 255.0).round().clamp(16, 220))
      .toRadixString(16)
      .padLeft(2, '0');
  return '#$r$g$b';
}

const String _svgNotebookIcon =
    '<svg viewBox="0 0 20 20" width="18" height="18" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"><rect x="4" y="2.5" width="12.5" height="15" rx="2"/><path d="M7.5 2.5v15"/><path d="M10.5 7h3.5"/><path d="M10.5 10.5h3.5"/></svg>';

const String _svgChevronLeft =
    '<svg viewBox="0 0 20 20" width="16" height="16" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M12.5 5l-5 5 5 5"/></svg>';

const String _svgChevronRight =
    '<svg viewBox="0 0 20 20" width="16" height="16" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M7.5 5l5 5-5 5"/></svg>';

const String _svgZoomOut =
    '<svg viewBox="0 0 20 20" width="16" height="16" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><path d="M5 10h10"/></svg>';

const String _svgZoomIn =
    '<svg viewBox="0 0 20 20" width="16" height="16" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><path d="M10 5v10M5 10h10"/></svg>';

const String _svgWaveformIcon =
    '<svg viewBox="0 0 20 20" width="16" height="16" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round"><path d="M3.5 8.5v3M6.75 5.5v9M10 3.5v13M13.25 6.5v7M16.5 8.5v3"/></svg>';

const String _svgPlayIcon =
    '<svg viewBox="0 0 20 20" width="16" height="16" fill="currentColor"><path d="M6.5 4.75a.75.75 0 0 1 1.14-.64l8.25 5.25a.75.75 0 0 1 0 1.28l-8.25 5.25A.75.75 0 0 1 6.5 15.25V4.75z"/></svg>';

const String _svgPauseIcon =
    '<svg viewBox="0 0 20 20" width="16" height="16" fill="currentColor"><rect x="5.5" y="4.5" width="3.2" height="11" rx="0.8"/><rect x="11.3" y="4.5" width="3.2" height="11" rx="0.8"/></svg>';

const String _svgSunIcon =
    '<svg viewBox="0 0 20 20" width="16" height="16" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"><circle cx="10" cy="10" r="3.5"/><path d="M10 2.5v1.8M10 15.7v1.8M2.5 10h1.8M15.7 10h1.8M4.7 4.7l1.3 1.3M14 14l1.3 1.3M15.3 4.7L14 6M6 14l-1.3 1.3"/></svg>';

const String _svgMoonIcon =
    '<svg viewBox="0 0 20 20" width="16" height="16" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"><path d="M15.5 11.8A6 6 0 0 1 8.2 4.5a6.2 6.2 0 1 0 7.3 7.3z"/></svg>';

const String _svgBookmarkIcon =
    '<svg viewBox="0 0 16 16" width="12" height="12" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M4 2.5h8v11l-4-2.6-4 2.6v-11z"/></svg>';

const String _svgImagePlaceholderIcon =
    '<svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"><rect x="3" y="4" width="18" height="16" rx="2"/><circle cx="8.5" cy="9.5" r="1.5"/><path d="M21 16l-5-4.5-6.5 6"/></svg>';

const String _readerCss = r'''
:root,
[data-theme="light"] {
  --bg-canvas: #F7F6F3;
  --bg-surface: #FFFFFF;
  --bg-subtle: #F2F1ED;
  --bg-hover: #ECEAE4;
  --text-primary: #111111;
  --text-secondary: #48484A;
  --text-muted: #787774;
  --border: #EAEAEA;
  --border-strong: #D6D5D0;
  --accent: #2F5D8C;
  --accent-soft: #E1F3FE;
  --accent-text: #1F6C9F;
  --warn-bg: #FBF3DB;
  --warn-text: #956400;
  --danger-bg: #FDEBEC;
  --danger-text: #9F2F2D;
  --btn-primary-bg: #111111;
  --btn-primary-fg: #FFFFFF;
}

[data-theme="dark"] {
  --bg-canvas: #111113;
  --bg-surface: #1C1C1E;
  --bg-subtle: #242427;
  --bg-hover: #2C2C30;
  --text-primary: #F2F2F7;
  --text-secondary: #AEAEB2;
  --text-muted: #8E8E93;
  --border: #2C2C2E;
  --border-strong: #3A3A3D;
  --accent: #6B9AD0;
  --accent-soft: #1E2D3D;
  --accent-text: #8CC0F5;
  --warn-bg: #332B18;
  --warn-text: #E6C46D;
  --danger-bg: #3A1D1E;
  --danger-text: #F28B88;
  --btn-primary-bg: #F2F2F7;
  --btn-primary-fg: #111113;
}

*, *::before, *::after {
  box-sizing: border-box;
}

html, body {
  margin: 0;
  padding: 0;
  background-color: var(--bg-canvas);
  color: var(--text-primary);
  font-family: 'SF Pro Display', 'Geist Sans', -apple-system, BlinkMacSystemFont, 'Helvetica Neue', sans-serif;
  line-height: 1.5;
  -webkit-font-smoothing: antialiased;
}

.mono {
  font-family: 'Geist Mono', 'SF Mono', 'JetBrains Mono', ui-monospace, monospace;
  font-variant-numeric: tabular-nums;
}

.reader-header {
  position: sticky;
  top: 0;
  z-index: 50;
  background-color: var(--bg-surface);
  border-bottom: 1px solid var(--border);
}

.header-inner {
  max-width: 1120px;
  margin: 0 auto;
  padding: 12px 20px;
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: 12px 20px;
}

.header-brand {
  min-width: 0;
  flex: 1 1 240px;
}

.title-row {
  display: flex;
  align-items: center;
  gap: 8px;
  min-width: 0;
}

.brand-mark {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  color: var(--text-muted);
  flex-shrink: 0;
}

.notebook-title {
  margin: 0;
  font-family: 'Newsreader', 'Lyon Text', Georgia, serif;
  font-size: 1.25rem;
  font-weight: 600;
  letter-spacing: -0.02em;
  line-height: 1.2;
  color: var(--text-primary);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.meta-row {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 6px;
  margin-top: 4px;
  font-size: 0.75rem;
  color: var(--text-muted);
}

.meta-sep {
  opacity: 0.5;
}

.tag-pill {
  display: inline-flex;
  align-items: center;
  padding: 1px 8px;
  border-radius: 9999px;
  background-color: var(--bg-subtle);
  border: 1px solid var(--border);
  color: var(--text-secondary);
  font-size: 0.6875rem;
  letter-spacing: 0.02em;
}

.header-controls {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 8px;
}

.control-group {
  display: inline-flex;
  align-items: center;
  border: 1px solid var(--border);
  border-radius: 6px;
  background-color: var(--bg-surface);
  overflow: hidden;
}

.icon-btn,
.text-btn,
.toggle-btn,
.btn-secondary {
  appearance: none;
  border: 1px solid transparent;
  background: transparent;
  color: var(--text-primary);
  font-family: inherit;
  font-size: 0.8125rem;
  font-weight: 500;
  cursor: pointer;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 6px;
  min-height: 36px;
  padding: 0 10px;
  transition: background-color 140ms ease, border-color 140ms ease, transform 120ms ease;
}

.control-group .icon-btn,
.control-group .text-btn {
  border-radius: 0;
  border-right: 1px solid var(--border);
}

.control-group > :last-child {
  border-right: none;
}

.icon-btn {
  min-width: 36px;
  padding: 0 8px;
}

.toggle-btn,
.btn-secondary {
  border: 1px solid var(--border);
  border-radius: 6px;
  background-color: var(--bg-surface);
}

.icon-btn:hover:not(:disabled),
.text-btn:hover:not(:disabled),
.toggle-btn:hover:not(:disabled),
.btn-secondary:hover:not(:disabled) {
  background-color: var(--bg-hover);
}

.icon-btn:active:not(:disabled),
.text-btn:active:not(:disabled),
.toggle-btn:active:not(:disabled),
.btn-secondary:active:not(:disabled) {
  transform: scale(0.98);
}

.icon-btn:disabled,
.text-btn:disabled,
.toggle-btn:disabled {
  opacity: 0.42;
  cursor: not-allowed;
}

.toggle-btn[aria-pressed="true"] {
  background-color: var(--btn-primary-bg);
  color: var(--btn-primary-fg);
  border-color: var(--btn-primary-bg);
}

.page-select {
  appearance: none;
  border: none;
  border-right: 1px solid var(--border);
  background: transparent;
  color: var(--text-primary);
  font-size: 0.78rem;
  min-height: 36px;
  padding: 0 10px;
  cursor: pointer;
}

.page-status {
  padding: 0 10px;
  font-size: 0.75rem;
  color: var(--text-muted);
  border-right: 1px solid var(--border);
  white-space: nowrap;
}

.audio-count-badge {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  min-width: 20px;
  height: 20px;
  padding: 0 6px;
  border-radius: 9999px;
  background-color: var(--accent-soft);
  color: var(--accent-text);
  font-size: 0.6875rem;
  font-weight: 600;
}

.toggle-btn[aria-pressed="true"] .audio-count-badge {
  background-color: rgba(255, 255, 255, 0.2);
  color: var(--btn-primary-fg);
}

[data-theme="light"] .theme-icon-dark { display: none; }
[data-theme="dark"] .theme-icon-light { display: none; }
[data-theme="light"] #smart-pdf-btn { display: none; }

.reader-main {
  max-width: 1024px;
  margin: 0 auto;
  padding: 28px 16px 72px;
  display: flex;
  flex-direction: column;
  gap: 28px;
}

.empty-filter-state {
  background-color: var(--bg-surface);
  border: 1px solid var(--border);
  border-radius: 10px;
  padding: 36px 24px;
  text-align: center;
  color: var(--text-secondary);
}

.empty-filter-state p {
  margin: 0 0 14px;
}

.page-card {
  background-color: var(--bg-surface);
  border: 1px solid var(--border);
  border-radius: 10px;
  overflow: hidden;
  box-shadow: 0 1px 3px rgba(0, 0, 0, 0.03);
  transition: box-shadow 200ms ease, opacity 240ms ease;
}

.page-card:hover {
  box-shadow: 0 2px 8px rgba(0, 0, 0, 0.04);
}

body.filter-audio-only .page-card[data-has-audio="false"] {
  display: none;
}

.page-card-header {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: 8px 12px;
  padding: 12px 18px;
  border-bottom: 1px solid var(--border);
  background-color: var(--bg-surface);
}

.page-card-title-group,
.page-card-meta-group {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 8px;
}

.page-badge {
  font-size: 0.8125rem;
  font-weight: 600;
  color: var(--text-primary);
}

.subtle-pill,
.audio-page-pill,
.bookmark-pill {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  padding: 2px 8px;
  border-radius: 9999px;
  font-size: 0.6875rem;
  letter-spacing: 0.02em;
}

.subtle-pill {
  background-color: var(--bg-subtle);
  color: var(--text-secondary);
  border: 1px solid var(--border);
}

.bookmark-pill {
  background-color: var(--warn-bg);
  color: var(--warn-text);
}

.audio-page-pill {
  background-color: var(--accent-soft);
  color: var(--accent-text);
}

.subtle-hint {
  font-size: 0.75rem;
  color: var(--text-muted);
}

/* Per-Page Audio Player Bar */
.page-audio-bar {
  padding: 12px 18px 14px;
  border-bottom: 1px solid var(--border);
  background-color: var(--bg-subtle);
  display: flex;
  flex-direction: column;
  gap: 10px;
}

.audio-bar-top {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
}

.audio-title-wrap {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 8px;
  min-width: 0;
}

.audio-icon {
  display: inline-flex;
  color: var(--accent);
  flex-shrink: 0;
}

.audio-clip-title {
  font-size: 0.875rem;
  font-weight: 600;
  color: var(--text-primary);
  word-break: break-word;
}

.audio-unavailable-badge {
  display: inline-flex;
  align-items: center;
  padding: 2px 8px;
  border-radius: 9999px;
  background-color: var(--danger-bg);
  color: var(--danger-text);
  font-size: 0.75rem;
  font-weight: 500;
}

.audio-speed-btn {
  appearance: none;
  border: 1px solid var(--border-strong);
  border-radius: 6px;
  background-color: var(--bg-surface);
  color: var(--text-primary);
  font-size: 0.75rem;
  font-weight: 600;
  min-width: 48px;
  min-height: 32px;
  padding: 0 8px;
  cursor: pointer;
  flex-shrink: 0;
}

.audio-speed-btn:hover {
  background-color: var(--bg-hover);
}

.audio-clip-pills {
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
}

.audio-clip-pill {
  appearance: none;
  border: 1px solid var(--border);
  border-radius: 6px;
  background-color: var(--bg-surface);
  color: var(--text-secondary);
  font-family: inherit;
  font-size: 0.75rem;
  padding: 4px 10px;
  min-height: 30px;
  cursor: pointer;
  max-width: 100%;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.audio-clip-pill.active {
  background-color: var(--btn-primary-bg);
  color: var(--btn-primary-fg);
  border-color: var(--btn-primary-bg);
}

.audio-clip-pill.unavailable {
  color: var(--danger-text);
}

.audio-transport {
  display: flex;
  align-items: center;
  gap: 10px;
}

.audio-play-btn {
  appearance: none;
  width: 36px;
  height: 36px;
  border-radius: 6px;
  border: 1px solid var(--btn-primary-bg);
  background-color: var(--btn-primary-bg);
  color: var(--btn-primary-fg);
  display: inline-flex;
  align-items: center;
  justify-content: center;
  cursor: pointer;
  flex-shrink: 0;
}

.audio-play-btn:disabled {
  opacity: 0.4;
  cursor: not-allowed;
}

.audio-scrubber {
  flex: 1 1 auto;
  min-width: 80px;
  accent-color: var(--accent);
  cursor: pointer;
  height: 4px;
}

.audio-scrubber:disabled {
  opacity: 0.4;
  cursor: not-allowed;
}

.audio-time {
  font-size: 0.75rem;
  color: var(--text-secondary);
  white-space: nowrap;
  flex-shrink: 0;
}

.audio-bookmarks {
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
}

.audio-bookmark-chip {
  appearance: none;
  display: inline-flex;
  align-items: center;
  gap: 6px;
  border: 1px solid var(--border);
  border-radius: 9999px;
  background-color: var(--bg-surface);
  color: var(--text-secondary);
  font-family: inherit;
  font-size: 0.75rem;
  padding: 3px 10px;
  min-height: 28px;
  cursor: pointer;
}

.audio-bookmark-chip:hover:not(:disabled) {
  background-color: var(--bg-hover);
  color: var(--text-primary);
}

.audio-bookmark-chip:disabled {
  opacity: 0.45;
  cursor: not-allowed;
}

.bm-time {
  color: var(--accent-text);
  font-weight: 600;
}

/* Page Canvas */
.page-scroll-frame {
  width: 100%;
  overflow-x: auto;
  padding: 20px;
  display: flex;
  background-color: var(--bg-canvas);
}

.page-stage {
  position: relative;
  flex-shrink: 0;
  margin: 0 auto;
  border: 1px solid var(--border);
  background-color: #FFFFFF;
}

.page-surface {
  position: relative;
  transform-origin: 0 0;
  overflow: hidden;
}

.page-unrotated {
  position: relative;
}

.paper-layer,
.ink-layer {
  position: absolute;
  left: 0;
  top: 0;
  display: block;
  pointer-events: none;
}

.pdf-backdrop {
  position: absolute;
  left: 0;
  top: 0;
  display: block;
  object-fit: fill;
  pointer-events: none;
  user-select: none;
  transition: filter 180ms ease;
}

[data-theme="dark"][data-smart-pdf="on"] .pdf-backdrop {
  filter: invert(1) hue-rotate(180deg);
}

.pdf-missing-banner {
  position: absolute;
  top: 12px;
  left: 12px;
  padding: 4px 10px;
  border-radius: 6px;
  border: 1px solid var(--border);
  background-color: var(--warn-bg);
  color: var(--warn-text);
  font-size: 0.75rem;
  pointer-events: none;
}

.page-images-layer,
.study-tapes-layer,
.text-boxes-layer {
  position: absolute;
  inset: 0;
  pointer-events: none;
}

.study-tapes-layer {
  pointer-events: auto;
}

.page-image-box {
  position: absolute;
  overflow: hidden;
  pointer-events: none;
}

.page-image-box img {
  position: absolute;
  max-width: none;
  max-height: none;
  display: block;
  object-fit: fill;
}

.page-image-missing {
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  gap: 4px;
  background-color: var(--bg-subtle);
  border: 1px solid var(--border-strong);
  color: var(--text-muted);
  font-size: 0.7rem;
  text-align: center;
  padding: 6px;
}

.study-tape {
  appearance: none;
  position: absolute;
  border: none;
  background: transparent;
  padding: 0;
  margin: 0;
  cursor: pointer;
  pointer-events: auto;
  overflow: hidden;
  transition: opacity 180ms ease, transform 160ms ease;
}

.study-tape-svg {
  display: block;
  width: 100%;
  height: 100%;
}

.study-tape .tape-body {
  fill-opacity: 0.96;
  transition: fill-opacity 180ms ease, stroke-dasharray 180ms ease;
}

.study-tape .tape-peel-corner {
  opacity: 0;
  transition: opacity 180ms ease;
}

.study-tape:hover .tape-peel-corner {
  opacity: 0.65;
}

.study-tape.peeled .tape-body {
  fill-opacity: 0.14;
  stroke-dasharray: 5 4;
}

.study-tape.peeled .tape-pattern {
  opacity: 0.08;
}

.study-tape.peeled .tape-peel-corner {
  opacity: 1;
}

.page-text-box {
  position: absolute;
  padding: 4px 6px;
  box-sizing: border-box;
  line-height: 1.35;
  white-space: pre-wrap;
  overflow-wrap: break-word;
  pointer-events: none;
}

@media (max-width: 640px) {
  .header-inner {
    padding: 10px 14px;
  }
  .reader-main {
    padding: 16px 10px 48px;
    gap: 18px;
  }
  .page-scroll-frame {
    padding: 10px;
  }
  .icon-btn,
  .text-btn,
  .toggle-btn {
    min-height: 40px;
  }
}

@media print {
  .reader-header,
  .page-audio-bar,
  .page-card-header {
    display: none !important;
  }
  body {
    background: #FFFFFF !important;
  }
  .reader-main {
    padding: 0;
    max-width: none;
  }
  .page-card {
    border: none;
    box-shadow: none;
    break-after: page;
  }
  .page-scroll-frame {
    padding: 0;
    overflow: visible;
    background: #FFFFFF !important;
  }
}
''';

const String _readerScript = r'''
(function () {
  var root = document.documentElement;
  var mainEl = document.getElementById('reader-main');
  var pageCards = Array.prototype.slice.call(document.querySelectorAll('.page-card'));
  var jumpSelect = document.getElementById('page-jump-select');
  var prevBtn = document.getElementById('prev-page-btn');
  var nextBtn = document.getElementById('next-page-btn');
  var pageStatus = document.getElementById('page-status');
  var zoomOutBtn = document.getElementById('zoom-out-btn');
  var zoomResetBtn = document.getElementById('zoom-reset-btn');
  var zoomInBtn = document.getElementById('zoom-in-btn');
  var themeBtn = document.getElementById('theme-toggle-btn');
  var themeLabel = document.getElementById('theme-toggle-label');
  var smartPdfBtn = document.getElementById('smart-pdf-btn');
  var audioFilterBtn = document.getElementById('audio-filter-btn');
  var clearFilterBtn = document.getElementById('clear-audio-filter-btn');
  var filterEmptyEl = document.getElementById('audio-filter-empty');

  var currentZoom = 1.0;
  var minZoom = 0.5;
  var maxZoom = 2.0;
  var zoomStep = 0.15;
  var activeVisiblePos = 0;

  function visibleCards() {
    var filterOn = document.body.classList.contains('filter-audio-only');
    return pageCards.filter(function (card) {
      return !filterOn || card.getAttribute('data-has-audio') === 'true';
    });
  }

  function updatePageNavigationUI() {
    var visible = visibleCards();
    if (visible.length === 0) {
      if (pageStatus) pageStatus.textContent = 'Page 0 of 0';
      if (prevBtn) prevBtn.disabled = true;
      if (nextBtn) nextBtn.disabled = true;
      return;
    }
    if (activeVisiblePos < 0) activeVisiblePos = 0;
    if (activeVisiblePos >= visible.length) activeVisiblePos = visible.length - 1;
    var activeCard = visible[activeVisiblePos];
    var activeIdx = activeCard.getAttribute('data-page-index');
    if (jumpSelect && activeIdx !== null) {
      jumpSelect.value = activeIdx;
    }
    if (pageStatus) {
      pageStatus.textContent = 'Page ' + (activeVisiblePos + 1) + ' of ' + visible.length;
    }
    if (prevBtn) prevBtn.disabled = activeVisiblePos <= 0;
    if (nextBtn) nextBtn.disabled = activeVisiblePos >= visible.length - 1;
  }

  function layoutPages() {
    if (!mainEl) return;
    var stages = document.querySelectorAll('.page-stage');
    var avail = Math.max(240, mainEl.clientWidth - 72);
    for (var i = 0; i < stages.length; i++) {
      var stage = stages[i];
      var baseW = parseFloat(stage.getAttribute('data-base-w') || '595');
      var baseH = parseFloat(stage.getAttribute('data-base-h') || '842');
      var maxCardW = Math.min(avail, 880);
      var fitScale = Math.min(maxCardW / baseW, 1.28);
      if (!isFinite(fitScale) || fitScale <= 0) fitScale = 1.0;
      var effectiveScale = fitScale * currentZoom;
      stage.style.width = (baseW * effectiveScale) + 'px';
      stage.style.height = (baseH * effectiveScale) + 'px';
      var surface = stage.querySelector('.page-surface');
      if (surface) {
        surface.style.transform = 'scale(' + effectiveScale + ')';
      }
    }
    if (zoomResetBtn) {
      zoomResetBtn.textContent = Math.round(currentZoom * 100) + '%';
    }
    if (zoomOutBtn) zoomOutBtn.disabled = currentZoom <= minZoom + 0.001;
    if (zoomInBtn) zoomInBtn.disabled = currentZoom >= maxZoom - 0.001;
  }

  function jumpToCard(card) {
    if (!card) return;
    card.scrollIntoView({ behavior: 'smooth', block: 'start' });
    var visible = visibleCards();
    var pos = visible.indexOf(card);
    if (pos >= 0) {
      activeVisiblePos = pos;
      updatePageNavigationUI();
    }
  }

  if (jumpSelect) {
    jumpSelect.addEventListener('change', function () {
      var target = document.getElementById('page-' + jumpSelect.value);
      if (target) {
        if (document.body.classList.contains('filter-audio-only') &&
            target.getAttribute('data-has-audio') !== 'true') {
          setAudioFilter(false);
        }
        jumpToCard(target);
      }
    });
  }

  if (prevBtn) {
    prevBtn.addEventListener('click', function () {
      var visible = visibleCards();
      if (activeVisiblePos > 0) {
        jumpToCard(visible[activeVisiblePos - 1]);
      }
    });
  }

  if (nextBtn) {
    nextBtn.addEventListener('click', function () {
      var visible = visibleCards();
      if (activeVisiblePos < visible.length - 1) {
        jumpToCard(visible[activeVisiblePos + 1]);
      }
    });
  }

  if (zoomOutBtn) {
    zoomOutBtn.addEventListener('click', function () {
      currentZoom = Math.max(minZoom, Math.round((currentZoom - zoomStep) * 100) / 100);
      layoutPages();
    });
  }

  if (zoomInBtn) {
    zoomInBtn.addEventListener('click', function () {
      currentZoom = Math.min(maxZoom, Math.round((currentZoom + zoomStep) * 100) / 100);
      layoutPages();
    });
  }

  if (zoomResetBtn) {
    zoomResetBtn.addEventListener('click', function () {
      currentZoom = 1.0;
      layoutPages();
    });
  }

  if (themeBtn) {
    themeBtn.addEventListener('click', function () {
      var next = root.getAttribute('data-theme') === 'dark' ? 'light' : 'dark';
      root.setAttribute('data-theme', next);
      themeBtn.setAttribute('aria-pressed', next === 'dark' ? 'true' : 'false');
      if (themeLabel) themeLabel.textContent = next === 'dark' ? 'Dark' : 'Light';
    });
  }

  if (smartPdfBtn) {
    smartPdfBtn.addEventListener('click', function () {
      var next = root.getAttribute('data-smart-pdf') === 'on' ? 'off' : 'on';
      root.setAttribute('data-smart-pdf', next);
      smartPdfBtn.setAttribute('aria-pressed', next === 'on' ? 'true' : 'false');
    });
  }

  function setAudioFilter(enabled) {
    if (enabled) {
      document.body.classList.add('filter-audio-only');
    } else {
      document.body.classList.remove('filter-audio-only');
    }
    if (audioFilterBtn) {
      audioFilterBtn.setAttribute('aria-pressed', enabled ? 'true' : 'false');
    }
    var visible = visibleCards();
    if (filterEmptyEl) {
      filterEmptyEl.hidden = !(enabled && visible.length === 0);
    }
    activeVisiblePos = 0;
    updatePageNavigationUI();
    layoutPages();
  }

  if (audioFilterBtn) {
    audioFilterBtn.addEventListener('click', function () {
      setAudioFilter(!document.body.classList.contains('filter-audio-only'));
    });
  }

  if (clearFilterBtn) {
    clearFilterBtn.addEventListener('click', function () {
      setAudioFilter(false);
    });
  }

  // Study Tape Peel-to-Peek
  document.addEventListener('click', function (ev) {
    var tapeBtn = ev.target && ev.target.closest ? ev.target.closest('.study-tape') : null;
    if (!tapeBtn) return;
    var peeled = tapeBtn.classList.toggle('peeled');
    tapeBtn.setAttribute('aria-pressed', peeled ? 'true' : 'false');
  });

  // Track active page on scroll using IntersectionObserver
  if ('IntersectionObserver' in window && pageCards.length > 0) {
    var observer = new IntersectionObserver(function (entries) {
      var bestEntry = null;
      for (var i = 0; i < entries.length; i++) {
        if (entries[i].isIntersecting) {
          if (!bestEntry || entries[i].intersectionRatio > bestEntry.intersectionRatio) {
            bestEntry = entries[i];
          }
        }
      }
      if (bestEntry) {
        var visible = visibleCards();
        var pos = visible.indexOf(bestEntry.target);
        if (pos >= 0 && pos !== activeVisiblePos) {
          activeVisiblePos = pos;
          updatePageNavigationUI();
        }
      }
    }, { threshold: [0.15, 0.45, 0.75] });
    for (var j = 0; j < pageCards.length; j++) {
      observer.observe(pageCards[j]);
    }
  }

  // Built-in Audio Players (single active player across whole document)
  var RATES = [1, 1.25, 1.5, 2];
  var RATE_LABELS = ['1x', '1.25x', '1.5x', '2x'];
  var manifestEl = document.getElementById('noteflow-audio-manifest');
  var audioManifest = {};
  if (manifestEl && manifestEl.textContent) {
    try {
      audioManifest = JSON.parse(manifestEl.textContent);
    } catch (_) {
      audioManifest = {};
    }
  }

  function formatSec(sec) {
    if (!isFinite(sec) || sec < 0) sec = 0;
    var total = Math.floor(sec);
    var hours = Math.floor(total / 3600);
    var mins = Math.floor((total % 3600) / 60);
    var secs = total % 60;
    var mm = mins < 10 ? '0' + mins : '' + mins;
    var ss = secs < 10 ? '0' + secs : '' + secs;
    return hours > 0 ? (hours + ':' + mm + ':' + ss) : (mm + ':' + ss);
  }

  function pauseAllOtherAudio(exceptAudio) {
    var allAudios = document.querySelectorAll('.page-audio-el');
    for (var i = 0; i < allAudios.length; i++) {
      if (allAudios[i] !== exceptAudio && !allAudios[i].paused) {
        allAudios[i].pause();
      }
    }
  }

  var audioBars = document.querySelectorAll('.page-audio-bar');
  for (var b = 0; b < audioBars.length; b++) {
    (function (bar) {
      var pageId = bar.getAttribute('data-page-id') || '';
      var clips = audioManifest[pageId] || [];
      var audioEl = bar.querySelector('.page-audio-el');
      var playBtn = bar.querySelector('.audio-play-btn');
      var iconPlay = bar.querySelector('.icon-play');
      var iconPause = bar.querySelector('.icon-pause');
      var scrubber = bar.querySelector('.audio-scrubber');
      var timeEl = bar.querySelector('.audio-time');
      var speedBtn = bar.querySelector('.audio-speed-btn');
      var titleEl = bar.querySelector('.audio-clip-title');
      var unavailableEl = bar.querySelector('.audio-unavailable-badge');
      var bookmarksWrap = bar.querySelector('.audio-bookmarks');
      var clipPills = bar.querySelectorAll('.audio-clip-pill');
      var activeIndex = 0;
      var rateIndex = 0;

      function currentClip() {
        return clips[activeIndex] || null;
      }

      function fallbackDurSec() {
        var clip = currentClip();
        var ms = clip && clip.durationMs ? clip.durationMs : 0;
        return Math.max(0, ms / 1000);
      }

      function effectiveDurationSec() {
        if (audioEl && isFinite(audioEl.duration) && audioEl.duration > 0) {
          return audioEl.duration;
        }
        return fallbackDurSec();
      }

      function syncPlayIcon(isPlaying) {
        if (iconPlay) iconPlay.hidden = isPlaying;
        if (iconPause) iconPause.hidden = !isPlaying;
        if (playBtn) {
          playBtn.setAttribute('aria-label', isPlaying ? 'Pause audio' : 'Play audio');
        }
      }

      function syncTimeDisplay() {
        var cur = audioEl ? audioEl.currentTime : 0;
        var dur = effectiveDurationSec();
        if (scrubber) {
          scrubber.max = dur > 0 ? String(dur) : '1';
          scrubber.value = String(Math.min(cur, dur > 0 ? dur : 1));
        }
        if (timeEl) {
          timeEl.textContent = formatSec(cur) + ' / ' + formatSec(dur);
        }
      }

      function renderBookmarksForClip(clip) {
        if (!bookmarksWrap) return;
        while (bookmarksWrap.firstChild) {
          bookmarksWrap.removeChild(bookmarksWrap.firstChild);
        }
        var bms = (clip && clip.bookmarks) ? clip.bookmarks : [];
        bookmarksWrap.hidden = bms.length === 0;
        var disabled = !(clip && clip.dataUri);
        for (var k = 0; k < bms.length; k++) {
          var bm = bms[k];
          var chip = document.createElement('button');
          chip.type = 'button';
          chip.className = 'audio-bookmark-chip';
          chip.setAttribute('data-ms', String(bm.timestampMs || 0));
          if (disabled) chip.disabled = true;

          var tSpan = document.createElement('span');
          tSpan.className = 'bm-time mono';
          tSpan.textContent = formatSec((bm.timestampMs || 0) / 1000);
          chip.appendChild(tSpan);

          var lSpan = document.createElement('span');
          lSpan.className = 'bm-label';
          var label = (bm.label && String(bm.label).trim().length > 0)
            ? String(bm.label).trim()
            : ('Page ' + ((bm.pageIndex || 0) + 1));
          lSpan.textContent = label;
          chip.appendChild(lSpan);

          bookmarksWrap.appendChild(chip);
        }
      }

      function selectClip(nextIdx) {
        if (nextIdx < 0 || nextIdx >= clips.length) return;
        activeIndex = nextIdx;
        bar.setAttribute('data-active-clip', String(nextIdx));
        var clip = clips[nextIdx];
        if (audioEl) {
          audioEl.pause();
          audioEl.removeAttribute('src');
          if (clip.dataUri) {
            audioEl.src = clip.dataUri;
          }
          audioEl.load();
          audioEl.playbackRate = RATES[rateIndex];
        }
        syncPlayIcon(false);
        if (titleEl) titleEl.textContent = clip.title || 'Audio Note';
        if (unavailableEl) unavailableEl.hidden = Boolean(clip.dataUri);
        var disabled = !clip.dataUri;
        if (playBtn) playBtn.disabled = disabled;
        if (scrubber) scrubber.disabled = disabled;
        for (var p = 0; p < clipPills.length; p++) {
          var isSel = p === nextIdx;
          clipPills[p].classList.toggle('active', isSel);
          clipPills[p].setAttribute('aria-selected', isSel ? 'true' : 'false');
        }
        renderBookmarksForClip(clip);
        syncTimeDisplay();
      }

      if (playBtn && audioEl) {
        playBtn.addEventListener('click', function () {
          var clip = currentClip();
          if (!clip || !clip.dataUri) return;
          if (audioEl.paused) {
            pauseAllOtherAudio(audioEl);
            audioEl.playbackRate = RATES[rateIndex];
            var playPromise = audioEl.play();
            if (playPromise && typeof playPromise.catch === 'function') {
              playPromise.catch(function () {});
            }
          } else {
            audioEl.pause();
          }
        });
      }

      if (speedBtn && audioEl) {
        speedBtn.addEventListener('click', function () {
          rateIndex = (rateIndex + 1) % RATES.length;
          audioEl.playbackRate = RATES[rateIndex];
          speedBtn.setAttribute('data-rate-index', String(rateIndex));
          speedBtn.textContent = RATE_LABELS[rateIndex];
        });
      }

      if (scrubber && audioEl) {
        scrubber.addEventListener('input', function () {
          var targetSec = parseFloat(scrubber.value || '0');
          if (isFinite(targetSec)) {
            audioEl.currentTime = targetSec;
            syncTimeDisplay();
          }
        });
      }

      for (var p = 0; p < clipPills.length; p++) {
        (function (pill, idx) {
          pill.addEventListener('click', function () {
            selectClip(idx);
          });
        })(clipPills[p], p);
      }

      if (bookmarksWrap && audioEl) {
        bookmarksWrap.addEventListener('click', function (ev) {
          var chip = ev.target && ev.target.closest ? ev.target.closest('.audio-bookmark-chip') : null;
          if (!chip || chip.disabled) return;
          var clip = currentClip();
          if (!clip || !clip.dataUri) return;
          var ms = parseFloat(chip.getAttribute('data-ms') || '0');
          if (isFinite(ms)) {
            pauseAllOtherAudio(audioEl);
            audioEl.currentTime = Math.max(0, ms / 1000);
            audioEl.playbackRate = RATES[rateIndex];
            syncTimeDisplay();
            var playPromise = audioEl.play();
            if (playPromise && typeof playPromise.catch === 'function') {
              playPromise.catch(function () {});
            }
          }
        });
      }

      if (audioEl) {
        audioEl.addEventListener('play', function () {
          pauseAllOtherAudio(audioEl);
          audioEl.playbackRate = RATES[rateIndex];
          syncPlayIcon(true);
        });
        audioEl.addEventListener('pause', function () {
          syncPlayIcon(false);
        });
        audioEl.addEventListener('ended', function () {
          syncPlayIcon(false);
        });
        audioEl.addEventListener('timeupdate', syncTimeDisplay);
        audioEl.addEventListener('loadedmetadata', syncTimeDisplay);
      }
    })(audioBars[b]);
  }

  window.addEventListener('resize', layoutPages);
  layoutPages();
  updatePageNavigationUI();
})();
''';
