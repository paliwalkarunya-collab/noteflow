import 'audio_storage.dart';

AudioStorage createDefaultAudioStorage() {
  throw UnsupportedError(
    'No audio storage backend is available on this platform.',
  );
}
