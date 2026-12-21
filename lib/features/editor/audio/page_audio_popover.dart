import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../core/theme/app_theme_tokens.dart';
import '../../../core/theme/motion_tokens.dart';
import '../../../models/models.dart';
import '../../../storage/audio_storage.dart';
import '../editor_controller.dart';
import 'audio_services.dart';
import 'audio_services_factory.dart';

Future<void> showPageAudioPopover(
  BuildContext context, {
  required EditorController editorController,
  required AudioStorage audioStorage,
  required String pageId,
  required int pageNumber,
  AudioRecorderService? recorderService,
  AudioPlayerService? playerService,
}) {
  return showDialog<void>(
    context: context,
    builder: (BuildContext dialogContext) {
      return _PageAudioDialog(
        editorController: editorController,
        audioStorage: audioStorage,
        pageId: pageId,
        pageNumber: pageNumber,
        recorderService: recorderService,
        playerService: playerService,
      );
    },
  );
}

class _PageAudioDialog extends StatefulWidget {
  const _PageAudioDialog({
    required this.editorController,
    required this.audioStorage,
    required this.pageId,
    required this.pageNumber,
    this.recorderService,
    this.playerService,
  });

  final EditorController editorController;
  final AudioStorage audioStorage;
  final String pageId;
  final int pageNumber;
  final AudioRecorderService? recorderService;
  final AudioPlayerService? playerService;

  @override
  State<_PageAudioDialog> createState() => _PageAudioDialogState();
}

class _PageAudioDialogState extends State<_PageAudioDialog> {
  static const List<double> _rates = <double>[1.0, 1.5, 2.0];
  static const Uuid _uuid = Uuid();

  late final AudioRecorderService _recorder;
  late final AudioPlayerService _player;
  late final bool _ownsRecorder;
  late final bool _ownsPlayer;

  final List<StreamSubscription<dynamic>> _subs =
      <StreamSubscription<dynamic>>[];
  final ValueNotifier<int> _recordElapsedMs = ValueNotifier<int>(0);
  final ValueNotifier<Duration> _position =
      ValueNotifier<Duration>(Duration.zero);

  Timer? _recordTimer;
  DateTime? _recordStart;
  bool _isRecording = false;
  String? _activeRecordingId;
  DateTime? _activeRecordingStartedAt;

  String? _selectedNoteId;
  String? _loadedNoteId;
  Duration _duration = Duration.zero;
  AudioPlaybackState _playbackState = AudioPlaybackState.stopped;
  int _rateIndex = 0;
  bool _isBusy = false;
  String? _errorMessage;

  List<AudioNote> get _pageNotes => widget.editorController.audioNotes
      .where((AudioNote n) => n.pageId == widget.pageId)
      .toList(growable: false);

  AudioNote? get _selectedNote {
    final notes = _pageNotes;
    if (notes.isEmpty) {
      return null;
    }
    for (final n in notes) {
      if (n.id == _selectedNoteId) {
        return n;
      }
    }
    return notes.last;
  }

  @override
  void initState() {
    super.initState();
    _ownsRecorder = widget.recorderService == null;
    _ownsPlayer = widget.playerService == null;
    _recorder = widget.recorderService ?? createDefaultAudioRecorderService();
    _player = widget.playerService ?? createDefaultAudioPlayerService();

    _subs.addAll(<StreamSubscription<dynamic>>[
      _player.onPositionChanged.listen((Duration pos) {
        if (mounted) {
          _position.value = pos;
        }
      }),
      _player.onDurationChanged.listen((Duration dur) {
        if (mounted && dur > Duration.zero) {
          setState(() => _duration = dur);
        }
      }),
      _player.onStateChanged.listen((AudioPlaybackState next) {
        if (mounted) {
          setState(() => _playbackState = next);
          _syncActiveAudioBadge();
        }
      }),
      _player.onComplete.listen((_) {
        if (mounted) {
          _position.value = _duration;
          setState(() => _playbackState = AudioPlaybackState.completed);
          _syncActiveAudioBadge();
        }
      }),
    ]);

    final notes = _pageNotes;
    if (notes.isNotEmpty) {
      _selectedNoteId = notes.last.id;
      _duration = Duration(milliseconds: notes.last.durationMs);
    }
  }

  void _syncActiveAudioBadge() {
    final active =
        _isRecording || _playbackState == AudioPlaybackState.playing;
    if (active) {
      widget.editorController.setActiveAudioPageId(widget.pageId);
    } else if (widget.editorController.activeAudioPageId == widget.pageId) {
      widget.editorController.setActiveAudioPageId(null);
    }
  }

  @override
  void dispose() {
    if (widget.editorController.activeAudioPageId == widget.pageId) {
      widget.editorController.setActiveAudioPageId(null);
    }
    _recordTimer?.cancel();
    for (final sub in _subs) {
      unawaited(sub.cancel());
    }
    _recordElapsedMs.dispose();
    _position.dispose();
    if (_ownsRecorder) {
      unawaited(_recorder.dispose());
    }
    if (_ownsPlayer) {
      unawaited(_player.dispose());
    }
    super.dispose();
  }

  Future<void> _startRecording() async {
    if (_isBusy || _isRecording) {
      return;
    }
    setState(() {
      _isBusy = true;
      _errorMessage = null;
    });
    try {
      await _player.stop();
      final recordingId = _uuid.v4();
      await _recorder.start(recordingId: recordingId);
      if (!mounted) {
        unawaited(_recorder.cancel());
        return;
      }
      _activeRecordingId = recordingId;
      _activeRecordingStartedAt = DateTime.now();
      _recordStart = DateTime.now();
      _recordElapsedMs.value = 0;
      _recordTimer?.cancel();
      _recordTimer = Timer.periodic(const Duration(milliseconds: 200), (_) {
        final start = _recordStart;
        if (start != null && mounted) {
          _recordElapsedMs.value =
              DateTime.now().difference(start).inMilliseconds;
        }
      });
      setState(() => _isRecording = true);
      _syncActiveAudioBadge();
    } on AudioServiceException catch (e) {
      if (mounted) {
        setState(() => _errorMessage = e.message);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _errorMessage = 'Could not start recording: $e');
      }
    } finally {
      if (mounted) {
        setState(() => _isBusy = false);
      }
    }
  }

  Future<void> _stopRecording() async {
    if (_isBusy || !_isRecording) {
      return;
    }
    setState(() {
      _isBusy = true;
      _errorMessage = null;
    });
    _recordTimer?.cancel();
    _recordTimer = null;
    final elapsed = _recordElapsedMs.value;
    final recordingId = _activeRecordingId ?? _uuid.v4();
    final createdAt = _activeRecordingStartedAt ?? DateTime.now();
    _activeRecordingId = null;
    _activeRecordingStartedAt = null;
    _recordStart = null;
    _recordElapsedMs.value = 0;

    try {
      final recorded = await _recorder.stop();
      if (recorded == null || recorded.bytes.isEmpty) {
        if (mounted) {
          setState(() {
            _isRecording = false;
            _errorMessage = 'No audio was captured.';
          });
          _syncActiveAudioBadge();
        }
        return;
      }
      await widget.audioStorage.saveAudioBytes(
        recordingId,
        recorded.bytes,
        mimeType: recorded.mimeType,
      );
      final count = widget.editorController.audioNotes.length + 1;
      final note = AudioNote(
        id: recordingId,
        title: 'Page ${widget.pageNumber} · Recording $count',
        createdAt: createdAt,
        durationMs: recorded.durationMs > 0 ? recorded.durationMs : elapsed,
        mimeType: recorded.mimeType,
        pageId: widget.pageId,
      );
      widget.editorController.addAudioNote(note);
      if (mounted) {
        setState(() {
          _isRecording = false;
          _selectedNoteId = note.id;
          _loadedNoteId = null;
          _duration = Duration(milliseconds: note.durationMs);
          _position.value = Duration.zero;
          _playbackState = AudioPlaybackState.stopped;
        });
        _syncActiveAudioBadge();
      }
    } on AudioServiceException catch (e) {
      if (mounted) {
        setState(() {
          _isRecording = false;
          _errorMessage = e.message;
        });
        _syncActiveAudioBadge();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isRecording = false;
          _errorMessage = 'Could not save recording: $e';
        });
        _syncActiveAudioBadge();
      }
    } finally {
      if (mounted) {
        setState(() => _isBusy = false);
      }
    }
  }

  Future<void> _togglePlayPause() async {
    final note = _selectedNote;
    if (note == null || _isBusy) {
      return;
    }
    setState(() {
      _isBusy = true;
      _errorMessage = null;
    });
    try {
      if (_playbackState == AudioPlaybackState.playing) {
        await _player.pause();
      } else {
        if (_loadedNoteId != note.id) {
          final bytes = await widget.audioStorage.loadAudioBytes(note.id);
          if (bytes == null || bytes.isEmpty) {
            if (mounted) {
              setState(() => _errorMessage = 'Audio file unavailable.');
            }
            return;
          }
          await _player.loadBytes(bytes, mimeType: note.mimeType);
          await _player.setPlaybackRate(_rates[_rateIndex]);
          _loadedNoteId = note.id;
        }
        if (_playbackState == AudioPlaybackState.completed) {
          await _player.seek(Duration.zero);
        }
        await _player.play();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _errorMessage = 'Playback error: $e');
      }
    } finally {
      if (mounted) {
        setState(() => _isBusy = false);
      }
    }
  }

  Future<void> _cycleRate() async {
    _rateIndex = (_rateIndex + 1) % _rates.length;
    setState(() {});
    await _player.setPlaybackRate(_rates[_rateIndex]);
  }

  Future<void> _deleteSelectedNote(AudioNote note) async {
    if (_loadedNoteId == note.id) {
      await _player.stop();
      _loadedNoteId = null;
      _playbackState = AudioPlaybackState.stopped;
      _position.value = Duration.zero;
    }
    widget.editorController.deleteAudioNote(note.id);
    if (mounted) {
      final remaining = _pageNotes;
      setState(() {
        _selectedNoteId = remaining.isEmpty ? null : remaining.last.id;
        _duration = remaining.isEmpty
            ? Duration.zero
            : Duration(milliseconds: remaining.last.durationMs);
      });
    }
  }

  static String _formatDuration(int ms) {
    final totalSeconds = (ms / 1000).floor().clamp(0, 359999);
    final m = (totalSeconds ~/ 60).toString().padLeft(2, '0');
    final s = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final media = MediaQuery.sizeOf(context);
    final maxWidth = math.max(0.0, math.min(380.0, media.width - 24.0));
    final notes = _pageNotes;
    final selected = _selectedNote;
    final rateLabel = _rates[_rateIndex] == 1.0
        ? '1x'
        : _rates[_rateIndex] == 1.5
            ? '1.5x'
            : '2x';

    return AnchoredPopoverMotion(
      alignment: Alignment.center,
      child: Dialog(
        key: const ValueKey<String>('page-audio-popover'),
      backgroundColor: tokens.modalSurface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Icon(Icons.graphic_eq_rounded, color: tokens.accent),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Page ${widget.pageNumber} Audio',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                              color: tokens.primaryText,
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close audio popover',
                      onPressed: () => Navigator.of(context).pop(),
                      constraints: const BoxConstraints(
                        minWidth: 44,
                        minHeight: 44,
                      ),
                      icon: Icon(Icons.close, color: tokens.secondaryText),
                    ),
                  ],
                ),
                if (_errorMessage != null) ...<Widget>[
                  const SizedBox(height: 6),
                  Text(
                    _errorMessage!,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: tokens.destructive,
                        ),
                  ),
                ],
                const SizedBox(height: 10),
                if (notes.length > 1) ...<Widget>[
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: <Widget>[
                        for (var i = 0; i < notes.length; i++) ...<Widget>[
                          SizedBox(
                            height: 44,
                            child: ChoiceChip(
                              label: Text('Clip ${i + 1}'),
                              selected: selected?.id == notes[i].id,
                              onSelected: (_) async {
                                if (selected?.id == notes[i].id) {
                                  return;
                                }
                                await _player.stop();
                                setState(() {
                                  _selectedNoteId = notes[i].id;
                                  _loadedNoteId = null;
                                  _playbackState = AudioPlaybackState.stopped;
                                  _position.value = Duration.zero;
                                  _duration = Duration(
                                    milliseconds: notes[i].durationMs,
                                  );
                                });
                              },
                            ),
                          ),
                          const SizedBox(width: 6),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                if (selected != null) ...<Widget>[
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: tokens.cardSurface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: tokens.hairlineDivider,
                        width: tokens.hairlineWidth,
                      ),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            IconButton(
                              key: const ValueKey<String>(
                                'page-audio-play-pause',
                              ),
                              tooltip:
                                  _playbackState == AudioPlaybackState.playing
                                      ? 'Pause audio'
                                      : 'Play audio',
                              onPressed: _togglePlayPause,
                              constraints: const BoxConstraints(
                                minWidth: 44,
                                minHeight: 44,
                              ),
                              icon: Icon(
                                _playbackState == AudioPlaybackState.playing
                                    ? Icons.pause_circle_filled_rounded
                                    : Icons.play_circle_filled_rounded,
                                size: 30,
                                color: tokens.accent,
                              ),
                            ),
                            Expanded(
                              child: ValueListenableBuilder<Duration>(
                                valueListenable: _position,
                                builder: (BuildContext _, Duration pos, _) {
                                  final maxMs = math.max(
                                    1,
                                    _duration.inMilliseconds > 0
                                        ? _duration.inMilliseconds
                                        : selected.durationMs,
                                  );
                                  final curMs =
                                      pos.inMilliseconds.clamp(0, maxMs);
                                  return Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: <Widget>[
                                      Slider(
                                        value: curMs.toDouble(),
                                        min: 0,
                                        max: maxMs.toDouble(),
                                        activeColor: tokens.accent,
                                        onChanged: (double v) async {
                                          final target = Duration(
                                            milliseconds: v.round(),
                                          );
                                          _position.value = target;
                                          await _player.seek(target);
                                        },
                                      ),
                                      Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceBetween,
                                        children: <Widget>[
                                          Text(
                                            _formatDuration(curMs),
                                            style: Theme.of(context)
                                                .textTheme
                                                .labelSmall
                                                ?.copyWith(
                                                  color: tokens.secondaryText,
                                                ),
                                          ),
                                          Text(
                                            _formatDuration(maxMs),
                                            style: Theme.of(context)
                                                .textTheme
                                                .labelSmall
                                                ?.copyWith(
                                                  color: tokens.mutedText,
                                                ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  );
                                },
                              ),
                            ),
                            TextButton(
                              key: const ValueKey<String>('page-audio-speed'),
                              onPressed: _cycleRate,
                              style: TextButton.styleFrom(
                                minimumSize: const Size(44, 44),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                ),
                              ),
                              child: Text(
                                rateLabel,
                                style: Theme.of(context)
                                    .textTheme
                                    .labelMedium
                                    ?.copyWith(
                                      color: tokens.accent,
                                      fontWeight: FontWeight.w700,
                                    ),
                              ),
                            ),
                            IconButton(
                              key: const ValueKey<String>('page-audio-delete'),
                              tooltip: 'Delete page recording',
                              onPressed: () => _deleteSelectedNote(selected),
                              constraints: const BoxConstraints(
                                minWidth: 44,
                                minHeight: 44,
                              ),
                              icon: Icon(
                                Icons.delete_outline,
                                size: 20,
                                color: tokens.destructive,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                ] else if (!_isRecording)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      'No audio attached to Page ${widget.pageNumber} yet.',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: tokens.secondaryText,
                          ),
                    ),
                  ),
                SizedBox(
                  height: 44,
                  child: _isRecording
                      ? FilledButton.icon(
                          key: const ValueKey<String>('page-audio-stop-record'),
                          onPressed: _stopRecording,
                          style: FilledButton.styleFrom(
                            backgroundColor: tokens.destructive,
                            minimumSize: const Size(44, 44),
                          ),
                          icon: const Icon(Icons.stop_rounded, size: 18),
                          label: ValueListenableBuilder<int>(
                            valueListenable: _recordElapsedMs,
                            builder: (BuildContext _, int ms, _) {
                              return Text('Stop & Save (${_formatDuration(ms)})');
                            },
                          ),
                        )
                      : OutlinedButton.icon(
                          key: const ValueKey<String>(
                            'page-audio-start-record',
                          ),
                          onPressed: _startRecording,
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(44, 44),
                          ),
                          icon: const Icon(Icons.mic_none_outlined, size: 18),
                          label: Text(
                            selected == null
                                ? 'Record on Page ${widget.pageNumber}'
                                : 'Add Another Recording',
                          ),
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
    );
  }
}
