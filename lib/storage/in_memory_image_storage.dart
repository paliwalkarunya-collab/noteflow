import 'dart:typed_data';

import 'image_storage.dart';

class InMemoryImageStorage implements ImageStorage {
  final Map<String, Uint8List> _store = <String, Uint8List>{};

  bool contains(String imageRefId) =>
      _store.containsKey(sanitizeImageRefId(imageRefId));

  @override
  Future<void> saveImageBytes(String imageRefId, Uint8List bytes) async {
    _store[sanitizeImageRefId(imageRefId)] = Uint8List.fromList(bytes);
  }

  @override
  Future<Uint8List?> loadImageBytes(String imageRefId) async {
    final bytes = _store[sanitizeImageRefId(imageRefId)];
    return bytes == null ? null : Uint8List.fromList(bytes);
  }

  @override
  Future<void> deleteImageBytes(String imageRefId) async {
    _store.remove(sanitizeImageRefId(imageRefId));
  }
}
