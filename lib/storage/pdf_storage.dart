import 'dart:typed_data';

/// Sanitizes a PDF document identifier so it is safe to use as a file or
/// object-store key across iOS, macOS, Windows, and Web.
String sanitizePdfDocumentId(String pdfDocumentId) {
  final sanitized = pdfDocumentId.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
  return sanitized.isEmpty ? 'default' : sanitized;
}

/// Cross-platform persistence contract for raw imported PDF bytes keyed by
/// [pdfDocumentId].
abstract interface class PdfStorage {
  Future<void> savePdfBytes(String pdfDocumentId, Uint8List bytes);
  Future<Uint8List?> loadPdfBytes(String pdfDocumentId);
  Future<void> deletePdfBytes(String pdfDocumentId);
}
