import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Size;

import 'package:file_picker/file_picker.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:uuid/uuid.dart';

import '../../../models/models.dart';
import '../../../storage/pdf_storage.dart';

class PdfImportException implements Exception {
  const PdfImportException(this.message);

  final String message;

  @override
  String toString() => 'PdfImportException: $message';
}

class PickedPdfFile {
  const PickedPdfFile({
    required this.name,
    required this.bytes,
  });

  final String name;
  final Uint8List bytes;
}

class PdfImportResult {
  const PdfImportResult({
    required this.pdfDocumentId,
    required this.title,
    required this.pages,
  });

  final String pdfDocumentId;
  final String title;
  final List<NotePage> pages;
}

typedef PdfFilePickerCallback = Future<PickedPdfFile?> Function();
typedef PdfPageSizesReader = Future<List<Size>> Function(
  Uint8List bytes,
  String sourceName,
);

/// Derives a clean notebook title from a picked PDF filename.
String derivePdfNotebookTitle(String fileName) {
  final trimmed = fileName.trim();
  if (trimmed.isEmpty) {
    return 'Imported PDF';
  }
  final lower = trimmed.toLowerCase();
  final stripped = lower.endsWith('.pdf')
      ? trimmed.substring(0, trimmed.length - 4).trim()
      : trimmed;
  return stripped.isEmpty ? 'Imported PDF' : stripped;
}

/// Normalizes a PDF page size in 72 DPI points to a safe logical canvas size
/// while preserving the original aspect ratio.
Size normalizePdfPageSize(Size rawSize) {
  final fallback = PageSize.a4.logicalSize;
  if (!rawSize.width.isFinite ||
      !rawSize.height.isFinite ||
      rawSize.width <= 0 ||
      rawSize.height <= 0) {
    return fallback;
  }
  var width = rawSize.width;
  var height = rawSize.height;
  final maxEdge = math.max(width, height);
  if (maxEdge > 1600.0) {
    final scale = 1600.0 / maxEdge;
    width *= scale;
    height *= scale;
  } else if (maxEdge < 240.0) {
    final scale = 595.0 / maxEdge;
    width *= scale;
    height *= scale;
  }
  return Size(width, height);
}

class PdfImportService {
  PdfImportService({
    required this.pdfStorage,
    Uuid? uuid,
    PdfFilePickerCallback? filePicker,
    PdfPageSizesReader? pageSizesReader,
  })  : _uuid = uuid ?? const Uuid(),
        _filePicker = filePicker ?? _defaultPickPdf,
        _pageSizesReader = pageSizesReader ?? _defaultReadPageSizes;

  final PdfStorage pdfStorage;
  final Uuid _uuid;
  final PdfFilePickerCallback _filePicker;
  final PdfPageSizesReader _pageSizesReader;

  static Future<PickedPdfFile?> _defaultPickPdf() async {
    final picked = await FilePicker.pickFile(
      dialogTitle: 'Import PDF',
      type: FileType.custom,
      allowedExtensions: const <String>['pdf'],
    );
    if (picked == null) {
      return null;
    }
    final bytes = await picked.readAsBytes();
    return PickedPdfFile(name: picked.name, bytes: bytes);
  }

  static Future<List<Size>> _defaultReadPageSizes(
    Uint8List bytes,
    String sourceName,
  ) async {
    pdfrxFlutterInitialize();
    final document = await PdfDocument.openData(
      bytes,
      sourceName: sourceName,
      useProgressiveLoading: false,
    );
    try {
      return document.pages
          .map((PdfPage page) => Size(page.width, page.height))
          .toList();
    } finally {
      await document.dispose();
    }
  }

  /// Opens the platform file picker, persists the PDF bytes in [pdfStorage],
  /// and returns ready-to-insert [NotePage] entries (one per PDF page).
  /// Returns `null` if the user cancels the picker.
  Future<PdfImportResult?> pickAndImportPdf({int startIndex = 0}) async {
    final picked = await _filePicker();
    if (picked == null) {
      return null;
    }
    return importPdfBytes(
      name: picked.name,
      bytes: picked.bytes,
      startIndex: startIndex,
    );
  }

  /// Imports raw PDF bytes into [pdfStorage] and builds one [NotePage] per PDF
  /// page with custom dimensions matching the PDF page aspect ratio.
  Future<PdfImportResult> importPdfBytes({
    required String name,
    required Uint8List bytes,
    int startIndex = 0,
  }) async {
    if (bytes.isEmpty) {
      throw const PdfImportException('The selected PDF file is empty.');
    }
    final pdfDocumentId = _uuid.v4();
    final pageSizes = await _pageSizesReader(
      bytes,
      'noteflow-import-$pdfDocumentId',
    );
    if (pageSizes.isEmpty) {
      throw const PdfImportException('The selected PDF has no readable pages.');
    }

    await pdfStorage.savePdfBytes(pdfDocumentId, bytes);

    final pages = <NotePage>[
      for (var i = 0; i < pageSizes.length; i++)
        _buildNotePageForPdf(
          pdfDocumentId: pdfDocumentId,
          pdfPageNumber: i + 1,
          pageIndex: startIndex + i,
          rawSize: pageSizes[i],
        ),
    ];

    return PdfImportResult(
      pdfDocumentId: pdfDocumentId,
      title: derivePdfNotebookTitle(name),
      pages: pages,
    );
  }

  NotePage _buildNotePageForPdf({
    required String pdfDocumentId,
    required int pdfPageNumber,
    required int pageIndex,
    required Size rawSize,
  }) {
    final normalized = normalizePdfPageSize(rawSize);
    return NotePage(
      id: _uuid.v4(),
      index: pageIndex,
      canvasMode: CanvasMode.fixedPage,
      pageSize: PageSize.custom,
      customWidth: normalized.width,
      customHeight: normalized.height,
      template: PaperTemplate.blank,
      pdfDocumentId: pdfDocumentId,
      pdfPageNumber: pdfPageNumber,
      layers: <NoteLayer>[
        NoteLayer(
          id: _uuid.v4(),
          name: 'Layer 1',
        ),
      ],
    );
  }
}
