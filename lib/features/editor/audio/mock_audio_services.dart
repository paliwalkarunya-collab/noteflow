import 'dart:async';
import 'dart:typed_data';

import 'audio_services.dart';

/// Deterministic in-memory [AudioRecorderService] for unit and widget tests.
class InMemoryMockAudioRecorderService implements AudioRecorderService {
  InMemoryMockAudioRecorderService({
    this.permissionGranted = true,
    this.supported = true,
    this.recordedDurationMs = 12000,
    this.mimeType = 'audio/mp4',
    Uint8List? fakeBytes,
  }) : fakeBytes = fakeBytes ?? Uint8List.fromList(<int>[1, 2, 3, 4, 5, 6, 7, 8]);

  bool permissionGranted;
  bool supported;
  int recordedDurationMs;
  String mimeType;
  Uint8List fakeBytes;

  bool isRecording = false;
  bool isPaused = false;
  bool isDisposed = false;
  int startCount = 0;
  int pauseCount = 0;
  int resumeCount = 0;
  int stopCount = 0;
  int cancelCount = 0;

  @override
  bool get isSupported => supported;

  @override
  Future<bool> hasPermission() async => permissionGranted;

  @override
  Future<void> start({required String recordingId}) async {
    if (!supported) {
      throw const AudioServiceException(
        'Audio recording is not supported on this device.',
      );
    }
    if (!permissionGranted) {
      throw const AudioServiceException(
        'Microphone permission is required to record audio notes.',
      );
    }
    startCount++;
    isRecording = true;
    isPaused = false;
  }

  @override
  Future<void> pause() async {
    if (!isRecording || isPaused) {
      return;
    }
    pauseCount++;
    isPaused = true;
  }

  @override
  Future<void> resume() async {
    if (!isRecording || !isPaused) {
      return;
    }
    resumeCount++;
    isPaused = false;
  }

  @override
  Future<AudioRecordedData?> stop() async {
    if (!isRecording) {
      return null;
    }
    stopCount++;
    isRecording = false;
    isPaused = false;
    return AudioRecordedData(
      bytes: Uint8List.fromList(fakeBytes),
      mimeType: mimeType,
      durationMs: recordedDurationMs,
    );
  }

  @override
  Future<void> cancel() async {
    cancelCount++;
    isRecording = false;
    isPaused = false;
  }

  @override
  Future<void> dispose() async {
    isDisposed = true;
    isRecording = false;
    isPaused = false;
  }
}

/// Deterministic in-memory [AudioPlayerService] for unit and widget tests.
class InMemoryMockAudioPlayerService implements AudioPlayerService {
  InMemoryMockAudioPlayerService({
    this.defaultDuration = const Duration(seconds: 30),
  });

  final Duration defaultDuration;

  final StreamController<Duration> _positionController =
      StreamController<Duration>.broadcast();
  final StreamController<Duration> _durationController =
      StreamController<Duration>.broadcast();
  final StreamController<AudioPlaybackState> _stateController =
      StreamController<AudioPlaybackState>.broadcast();
  final StreamController<void> _completeController =
      StreamController<void>.broadcast();

  Uint8List? loadedBytes;
  String? loadedMimeType;
  AudioPlaybackState state = AudioPlaybackState.stopped;
  Duration position = Duration.zero;
  double playbackRate = 1.0;
  bool isDisposed = false;
  final List<Duration> seekHistory = <Duration>[];

  @override
  Stream<Duration> get onPositionChanged => _positionController.stream;

  @override
  Stream<Duration> get onDurationChanged => _durationController.stream;

  @override
  Stream<AudioPlaybackState> get onStateChanged => _stateController.stream;

  @override
  Stream<void> get onComplete => _completeController.stream;

  @override
  Future<void> loadBytes(Uint8List bytes, {required String mimeType}) async {
    loadedBytes = Uint8List.fromList(bytes);
    loadedMimeType = mimeType;
    position = Duration.zero;
    state = AudioPlaybackState.stopped;
    _durationController.add(defaultDuration);
    _positionController.add(position);
    _stateController.add(state);
  }

  @override
  Future<void> play() async {
    state = AudioPlaybackState.playing;
    _stateController.add(state);
  }

  @override
  Future<void> pause() async {
    state = AudioPlaybackState.paused;
    _stateController.add(state);
  }

  @override
  Future<void> stop() async {
    position = Duration.zero;
    state = AudioPlaybackState.stopped;
    _positionController.add(position);
    _stateController.add(state);
  }

  @override
  Future<void> seek(Duration nextPosition) async {
    position = nextPosition;
    seekHistory.add(nextPosition);
    _positionController.add(position);
  }

  @override
  Future<void> setPlaybackRate(double rate) async {
    playbackRate = rate;
  }

  void emitPosition(Duration nextPosition) {
    position = nextPosition;
    _positionController.add(nextPosition);
  }

  void emitComplete() {
    state = AudioPlaybackState.completed;
    _stateController.add(state);
    _completeController.add(null);
  }

  @override
  Future<void> dispose() async {
    isDisposed = true;
    await _positionController.close();
    await _durationController.close();
    await _stateController.close();
    await _completeController.close();
  }
}
