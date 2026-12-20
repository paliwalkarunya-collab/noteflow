import 'audio_services.dart';

AudioRecorderService createDefaultAudioRecorderService() {
  throw UnsupportedError(
    'No audio recorder backend is available on this platform.',
  );
}

AudioPlayerService createDefaultAudioPlayerService() {
  throw UnsupportedError(
    'No audio player backend is available on this platform.',
  );
}
