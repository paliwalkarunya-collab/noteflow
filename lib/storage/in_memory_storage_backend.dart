import 'storage_backend.dart';

class InMemoryStorageBackend implements StorageBackend {
  InMemoryStorageBackend([Map<String, String>? initialData])
      : _store = Map<String, String>.from(initialData ?? const <String, String>{});

  final Map<String, String> _store;

  Map<String, String> get snapshot => Map<String, String>.unmodifiable(_store);

  @override
  Future<String?> readString(String key) async {
    return _store[key];
  }

  @override
  Future<void> writeString(String key, String value) async {
    _store[key] = value;
  }

  @override
  Future<void> deleteKey(String key) async {
    _store.remove(key);
  }
}
