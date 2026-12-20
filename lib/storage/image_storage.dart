import 'dart:typed_data';

String sanitizeImageRefId(String imageRefId) {
  final sanitized = imageRefId.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
  return sanitized.isEmpty ? 'default' : sanitized;
}

abstract interface class ImageStorage {
  Future<void> saveImageBytes(String imageRefId, Uint8List bytes);
  Future<Uint8List?> loadImageBytes(String imageRefId);
  Future<void> deleteImageBytes(String imageRefId);
}
