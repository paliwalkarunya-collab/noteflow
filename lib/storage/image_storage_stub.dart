import 'dart:typed_data';

import 'image_storage.dart';

ImageStorage createDefaultImageStorage() => _UnsupportedImageStorage();

class _UnsupportedImageStorage implements ImageStorage {
  @override
  Future<void> saveImageBytes(String imageRefId, Uint8List bytes) async {}

  @override
  Future<Uint8List?> loadImageBytes(String imageRefId) async => null;

  @override
  Future<void> deleteImageBytes(String imageRefId) async {}
}
