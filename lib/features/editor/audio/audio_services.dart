import 'dart:typed_data';

/// User-safe exception emitted when recording or playback fails (for example,
/// denied microphone permissions or unsupported browser codec).
class AudioServiceException implements Exception {
  const AudioServiceException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Recorded audio payload returned when [AudioRecorderService.stop] finishes.
class AudioRecordedData {
  const AudioRecordedData({
    required this.bytes,
    required this.mimeType,
    required this.durationMs,
  });

  final Uint8List bytes;
  final String mimeType;
  final int durationMs;
}

enum AudioPlaybackState { stopped, playing, paused, completed }

/// Cross-platform microphone recording contract for synced audio notes.
abstract interface class AudioRecorderService {
  bool get isSupported;

  Future<bool> hasPermission();
  Future<void> start({required String recordingId});
  Future<void> pause();
  Future<void> resume();
  Future<AudioRecordedData?> stop();
  Future<void> cancel();
  Future<void> dispose();
}

/// Cross-platform audio playback contract for synced audio notes.
abstract interface class AudioPlayerService {
  Stream<Duration> get onPositionChanged;
  Stream<Duration> get onDurationChanged;
  Stream<AudioPlaybackState> get onStateChanged;
  Stream<void> get onComplete;

  Future<void> loadBytes(Uint8List bytes, {required String mimeType});
  Future<void> play();
  Future<void> pause();
  Future<void> stop();
  Future<void> seek(Duration position);
  Future<void> setPlaybackRate(double rate);
  Future<void> dispose();
}
