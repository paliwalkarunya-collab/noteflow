import 'dart:typed_data';

import 'pdf_storage.dart';

/// In-memory [PdfStorage] implementation for unit and widget tests.
class InMemoryPdfStorage implements PdfStorage {
  InMemoryPdfStorage([Map<String, Uint8List>? seed]) {
    if (seed != null) {
      for (final entry in seed.entries) {
        _store[sanitizePdfDocumentId(entry.key)] =
            Uint8List.fromList(entry.value);
      }
    }
  }

  final Map<String, Uint8List> _store = <String, Uint8List>{};

  @override
  Future<void> savePdfBytes(String pdfDocumentId, Uint8List bytes) async {
    _store[sanitizePdfDocumentId(pdfDocumentId)] = Uint8List.fromList(bytes);
  }

  @override
  Future<Uint8List?> loadPdfBytes(String pdfDocumentId) async {
    final stored = _store[sanitizePdfDocumentId(pdfDocumentId)];
    if (stored == null) {
      return null;
    }
    return Uint8List.fromList(stored);
  }

  @override
  Future<void> deletePdfBytes(String pdfDocumentId) async {
    _store.remove(sanitizePdfDocumentId(pdfDocumentId));
  }

  int get length => _store.length;
  bool contains(String pdfDocumentId) =>
      _store.containsKey(sanitizePdfDocumentId(pdfDocumentId));
}
