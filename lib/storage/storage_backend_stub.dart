import 'storage_backend.dart';

StorageBackend createDefaultStorageBackend() {
  throw UnsupportedError(
    'No storage backend is available on this platform.',
  );
}

bool isPersistentStorageBackend(StorageBackend backend) => false;
