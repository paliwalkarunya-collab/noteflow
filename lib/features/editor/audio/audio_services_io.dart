import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart' as ap;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import 'audio_services.dart';

AudioRecorderService createDefaultAudioRecorderService() =>
    IoAudioRecorderService();

AudioPlayerService createDefaultAudioPlayerService() =>
    PlatformAudioPlayerService();

class IoAudioRecorderService implements AudioRecorderService {
  IoAudioRecorderService();

  final AudioRecorder _recorder = AudioRecorder();
  String? _activePath;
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
      final tempDir = await getTemporaryDirectory();
      final safeId = recordingId.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
      final path =
          '${tempDir.path}${Platform.pathSeparator}noteflow_rec_$safeId.m4a';
      _activePath = path;
      _accumulated = Duration.zero;
      _startedAt = DateTime.now();
      _isPaused = false;
      await _recorder.start(
        const RecordConfig(encoder: AudioEncoder.aacLc),
        path: path,
      );
    } on AudioServiceException {
      rethrow;
    } catch (error) {
      _activePath = null;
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
    final path = await _recorder.stop() ?? _activePath;
    _activePath = null;
    if (path == null || path.isEmpty) {
      return null;
    }
    final file = File(path);
    if (!await file.exists()) {
      return null;
    }
    try {
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) {
        return null;
      }
      return AudioRecordedData(
        bytes: Uint8List.fromList(bytes),
        mimeType: 'audio/mp4',
        durationMs: _accumulated.inMilliseconds.clamp(0, 1 << 40),
      );
    } finally {
      try {
        if (await file.exists()) {
          await file.delete();
        }
      } catch (_) {
        // Best-effort temp file cleanup.
      }
    }
  }

  @override
  Future<void> cancel() async {
    _startedAt = null;
    _accumulated = Duration.zero;
    _isPaused = false;
    final path = _activePath;
    _activePath = null;
    try {
      await _recorder.cancel();
    } catch (_) {
      // Ignore cancellation errors if recorder was not active.
    }
    if (path != null) {
      try {
        final file = File(path);
        if (await file.exists()) {
          await file.delete();
        }
      } catch (_) {
        // Best-effort temp file cleanup.
      }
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
