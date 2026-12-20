import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart' as ap;
import 'package:record/record.dart';
import 'package:web/web.dart' as web;

import 'audio_services.dart';

AudioRecorderService createDefaultAudioRecorderService() =>
    WebAudioRecorderService();

AudioPlayerService createDefaultAudioPlayerService() =>
    PlatformAudioPlayerService();

class WebAudioRecorderService implements AudioRecorderService {
  WebAudioRecorderService();

  final AudioRecorder _recorder = AudioRecorder();
  DateTime? _startedAt;
  Duration _accumulated = Duration.zero;
  bool _isPaused = false;

  @override
  bool get isSupported => true;

  @override
  Future<bool> hasPermission() async {
    try {
      return await _recorder.hasPermission();
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> start({required String recordingId}) async {
    final granted = await hasPermission();
    if (!granted) {
      throw const AudioServiceException(
        'Microphone permission is required to record audio notes.',
      );
    }
    try {
      _accumulated = Duration.zero;
      _startedAt = DateTime.now();
      _isPaused = false;
      await _recorder.start(
        const RecordConfig(encoder: AudioEncoder.opus),
        path: '',
      );
    } on AudioServiceException {
      rethrow;
    } catch (error) {
      _startedAt = null;
      throw AudioServiceException('Could not start recording: $error');
    }
  }

  @override
  Future<void> pause() async {
    if (_isPaused || _startedAt == null) {
      return;
    }
    await _recorder.pause();
    _accumulated += DateTime.now().difference(_startedAt!);
    _startedAt = null;
    _isPaused = true;
  }

  @override
  Future<void> resume() async {
    if (!_isPaused) {
      return;
    }
    await _recorder.resume();
    _startedAt = DateTime.now();
    _isPaused = false;
  }

  @override
  Future<AudioRecordedData?> stop() async {
    final startedAt = _startedAt;
    if (startedAt != null) {
      _accumulated += DateTime.now().difference(startedAt);
      _startedAt = null;
    }
    _isPaused = false;
    final blobUrl = await _recorder.stop();
    if (blobUrl == null || blobUrl.isEmpty) {
      return null;
    }
    try {
      final response = await web.window.fetch(blobUrl.toJS).toDart;
      final buffer = await response.arrayBuffer().toDart;
      final bytes = Uint8List.fromList(buffer.toDart.asUint8List());
      final contentType = response.headers.get('content-type')?.trim();
      final mimeType =
          (contentType != null && contentType.isNotEmpty)
              ? contentType
              : 'audio/webm';
      if (bytes.isEmpty) {
        return null;
      }
      return AudioRecordedData(
        bytes: bytes,
        mimeType: mimeType,
        durationMs: _accumulated.inMilliseconds.clamp(0, 1 << 40),
      );
    } catch (error) {
      throw AudioServiceException('Could not read recorded audio: $error');
    } finally {
      try {
        web.URL.revokeObjectURL(blobUrl);
      } catch (_) {
        // Best-effort blob cleanup.
      }
    }
  }

  @override
  Future<void> cancel() async {
    _startedAt = null;
    _accumulated = Duration.zero;
    _isPaused = false;
    try {
      await _recorder.cancel();
    } catch (_) {
      // Ignore cancellation errors if recorder was not active.
    }
  }

  @override
  Future<void> dispose() async {
    await cancel();
    await _recorder.dispose();
  }
}

class PlatformAudioPlayerService implements AudioPlayerService {
  PlatformAudioPlayerService();

  final ap.AudioPlayer _player = ap.AudioPlayer();

  @override
  Stream<Duration> get onPositionChanged => _player.onPositionChanged;

  @override
  Stream<Duration> get onDurationChanged => _player.onDurationChanged;

  @override
  Stream<AudioPlaybackState> get onStateChanged =>
      _player.onPlayerStateChanged.map((ap.PlayerState state) {
        switch (state) {
          case ap.PlayerState.playing:
            return AudioPlaybackState.playing;
          case ap.PlayerState.paused:
            return AudioPlaybackState.paused;
          case ap.PlayerState.completed:
            return AudioPlaybackState.completed;
          case ap.PlayerState.stopped:
          case ap.PlayerState.disposed:
            return AudioPlaybackState.stopped;
        }
      });

  @override
  Stream<void> get onComplete => _player.onPlayerComplete;

  @override
  Future<void> loadBytes(Uint8List bytes, {required String mimeType}) async {
    try {
      await _player.setSource(ap.BytesSource(bytes, mimeType: mimeType));
    } catch (error) {
      throw AudioServiceException('Could not load audio: $error');
    }
  }

  @override
  Future<void> play() async {
    try {
      await _player.resume();
    } catch (error) {
      throw AudioServiceException('Could not play audio: $error');
    }
  }

  @override
  Future<void> pause() async {
    await _player.pause();
  }

  @override
  Future<void> stop() async {
    await _player.stop();
  }

  @override
  Future<void> seek(Duration position) async {
    await _player.seek(position);
  }

  @override
  Future<void> setPlaybackRate(double rate) async {
    await _player.setPlaybackRate(rate);
  }

  @override
  Future<void> dispose() async {
    await _player.dispose();
  }
}
