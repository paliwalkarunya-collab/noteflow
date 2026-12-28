import 'package:web/web.dart' as web;

import 'storage_backend.dart';

StorageBackend createDefaultStorageBackend() => WebStorageBackend();

bool isPersistentStorageBackend(StorageBackend backend) =>
    backend is WebStorageBackend;

class WebStorageBackend implements StorageBackend {
  WebStorageBackend();

  @override
  Future<String?> readString(String key) async {
    return web.window.localStorage.getItem(key);
  }

  @override
  Future<void> writeString(String key, String value) async {
    web.window.localStorage.setItem(key, value);
  }

  @override
  Future<void> deleteKey(String key) async {
    web.window.localStorage.removeItem(key);
  }
}
