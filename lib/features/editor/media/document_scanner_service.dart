import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, immutable, kIsWeb;
import 'package:flutter/services.dart';

class DocumentScannerUnsupportedException implements Exception {
  const DocumentScannerUnsupportedException(this.message);

  final String message;

  @override
  String toString() => message;
}

@immutable
class DocumentScanBatch {
  const DocumentScanBatch({
    required this.pages,
    this.requiresManualCrop = false,
  });

  static const DocumentScanBatch empty = DocumentScanBatch(
    pages: <Uint8List>[],
  );

  final List<Uint8List> pages;
  final bool requiresManualCrop;

  bool get isEmpty => pages.isEmpty;
}

typedef FallbackScanImagePicker = Future<Uint8List?> Function();

abstract interface class DocumentScannerService {
  Future<DocumentScanBatch> scanDocuments();
}

class MethodChannelDocumentScannerService implements DocumentScannerService {
  const MethodChannelDocumentScannerService({
    this.channel = defaultChannel,
    this.fallbackImagePicker,
  });

  static const MethodChannel defaultChannel = MethodChannel(
    'com.noteflow/document_scanner',
  );

  final MethodChannel channel;
  final FallbackScanImagePicker? fallbackImagePicker;

  static Future<Uint8List?> _defaultPickImageFallback() async {
    final picked = await FilePicker.pickFile(
      dialogTitle: 'Select Whiteboard or Document Photo',
      type: FileType.image,
    );
    if (picked == null) {
      return null;
    }
    return picked.readAsBytes();
  }

  Future<DocumentScanBatch> _runFallbackPicker() async {
    final picker = fallbackImagePicker ?? _defaultPickImageFallback;
    final bytes = await picker();
    if (bytes == null || bytes.isEmpty) {
      return DocumentScanBatch.empty;
    }
    return DocumentScanBatch(
      pages: <Uint8List>[bytes],
      requiresManualCrop: true,
    );
  }

  @override
  Future<DocumentScanBatch> scanDocuments() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) {
      return _runFallbackPicker();
    }

    try {
      final rawPages = await channel.invokeMethod<List<dynamic>>('scanDocument');
      if (rawPages == null || rawPages.isEmpty) {
        return DocumentScanBatch.empty;
      }
      final pages = <Uint8List>[];
      for (final item in rawPages) {
        if (item is Uint8List && item.isNotEmpty) {
          pages.add(item);
        } else if (item is List<int> && item.isNotEmpty) {
          pages.add(Uint8List.fromList(item));
        }
      }
      if (pages.isEmpty) {
        return DocumentScanBatch.empty;
      }
      return DocumentScanBatch(
        pages: List<Uint8List>.unmodifiable(pages),
        requiresManualCrop: false,
      );
    } on MissingPluginException {
      return _runFallbackPicker();
    } on PlatformException catch (e) {
      if (e.code == 'SCANNER_UNAVAILABLE' || e.code == 'UNSUPPORTED_IOS') {
        return _runFallbackPicker();
      }
      throw DocumentScannerUnsupportedException(
        e.message ?? 'Document scanner failed to capture page.',
      );
    }
  }
}

class MockDocumentScannerService implements DocumentScannerService {
  MockDocumentScannerService({
    this.pages = const <Uint8List>[],
    this.requiresManualCrop = false,
    this.error,
  });

  final List<Uint8List> pages;
  final bool requiresManualCrop;
  final Object? error;
  int scanCount = 0;

  @override
  Future<DocumentScanBatch> scanDocuments() async {
    scanCount++;
    if (error != null) {
      throw error!;
    }
    if (pages.isEmpty) {
      return DocumentScanBatch.empty;
    }
    return DocumentScanBatch(
      pages: List<Uint8List>.unmodifiable(pages),
      requiresManualCrop: requiresManualCrop,
    );
  }
}
