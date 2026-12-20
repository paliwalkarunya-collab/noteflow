import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import 'pdf_storage.dart';

PdfStorage createDefaultPdfStorage() => IoPdfStorage();

/// Disk-backed [PdfStorage] that stores imported PDFs under
/// `<documents>/noteflow/pdfs/<safeId>.pdf` with atomic temp-file writes.
class IoPdfStorage implements PdfStorage {
  IoPdfStorage({
    Future<Directory> Function()? directoryProvider,
  }) : _directoryProvider =
            directoryProvider ?? getApplicationDocumentsDirectory;

  final Future<Directory> Function() _directoryProvider;
  final Map<String, Future<void>> _keyQueues = <String, Future<void>>{};

  Future<File> _resolveFile(String pdfDocumentId) async {
    final baseDir = await _directoryProvider();
    final pdfsDir = Directory(
      '${baseDir.path}${Platform.pathSeparator}noteflow${Platform.pathSeparator}pdfs',
    );
    if (!await pdfsDir.exists()) {
      await pdfsDir.create(recursive: true);
    }
    final safeId = sanitizePdfDocumentId(pdfDocumentId);
    return File('${pdfsDir.path}${Platform.pathSeparator}$safeId.pdf');
  }

  Future<T> _enqueue<T>(String pdfDocumentId, Future<T> Function() action) {
    final safeId = sanitizePdfDocumentId(pdfDocumentId);
    final previous = _keyQueues[safeId] ?? Future<void>.value();
    final completer = Completer<T>();

    late final Future<void> current;
    current = previous.catchError((Object _) {}).then((_) async {
      try {
        final result = await action();
        completer.complete(result);
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      } finally {
        if (identical(_keyQueues[safeId], current)) {
          _keyQueues.remove(safeId);
        }
      }
    });

    _keyQueues[safeId] = current;
    return completer.future;
  }

  @override
  Future<void> savePdfBytes(String pdfDocumentId, Uint8List bytes) {
    return _enqueue<void>(pdfDocumentId, () async {
      final file = await _resolveFile(pdfDocumentId);
      final tempFile = File('${file.path}.tmp');
      await tempFile.writeAsBytes(bytes, flush: true);
      if (Platform.isWindows && await file.exists()) {
        await file.delete();
      }
      await tempFile.rename(file.path);
    });
  }

  @override
  Future<Uint8List?> loadPdfBytes(String pdfDocumentId) {
    return _enqueue<Uint8List?>(pdfDocumentId, () async {
      final file = await _resolveFile(pdfDocumentId);
      if (!await file.exists()) {
        return null;
      }
      return file.readAsBytes();
    });
  }

  @override
  Future<void> deletePdfBytes(String pdfDocumentId) {
    return _enqueue<void>(pdfDocumentId, () async {
      final file = await _resolveFile(pdfDocumentId);
      if (await file.exists()) {
        await file.delete();
      }
      final tempFile = File('${file.path}.tmp');
      if (await tempFile.exists()) {
        await tempFile.delete();
      }
    });
  }
}
