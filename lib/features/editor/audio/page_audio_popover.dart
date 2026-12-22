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

/// Non-blocking floating recorder & mini-player bar rendered inside
/// [EditorScreen]'s canvas `Stack`.
///
/// Users can freely draw, pinch-zoom, switch tools, and scroll across pages
/// while recording or listening without any modal barrier.
class PageAudioFloatingBar extends StatefulWidget {
  const PageAudioFloatingBar({
    super.key,
    required this.editorController,
    required this.audioStorage,
    required this.pageId,
    required this.pageNumber,
    required this.autoStartRecording,
    required this.autoRecordRequestId,
    required this.onClose,
    this.alignment = Alignment.topCenter,
    this.recorderService,
    this.playerService,
  });

  final EditorController editorController;
  final AudioStorage audioStorage;
  final String pageId;
  final int pageNumber;
  final bool autoStartRecording;
  final int autoRecordRequestId;
  final VoidCallback onClose;
  final Alignment alignment;
  final AudioRecorderService? recorderService;
  final AudioPlayerService? playerService;

  @override
  State<PageAudioFloatingBar> createState() => _PageAudioFloatingBarState();
}

class _PageAudioFloatingBarState extends State<PageAudioFloatingBar>
    with SingleTickerProviderStateMixin {
  static const List<double> _rates = <double>[1.0, 1.5, 2.0];
  static const Uuid _uuid = Uuid();

  late final AudioRecorderService _recorder;
  late final AudioPlayerService _player;
  late final bool _ownsRecorder;
  late final bool _ownsPlayer;
  late final AnimationController _recDotController;

  final List<StreamSubscription<dynamic>> _subs =
      <StreamSubscription<dynamic>>[];
  final ValueNotifier<int> _recordElapsedMs = ValueNotifier<int>(0);
  final ValueNotifier<Duration> _position =
      ValueNotifier<Duration>(Duration.zero);

  Timer? _recordTimer;
  DateTime? _recordStart;
  bool _isRecording = false;
  String? _activeRecordingId;
  String? _recordingPageId;
  int? _recordingPageNumber;
  DateTime? _activeRecordingStartedAt;

  String? _selectedNoteId;
  String? _loadedNoteId;
  Duration _duration = Duration.zero;
  AudioPlaybackState _playbackState = AudioPlaybackState.stopped;
  int _rateIndex = 0;
  bool _isBusy = false;
  bool _isMinimized = false;
  String? _errorMessage;

  String get _effectivePageId =>
      _isRecording ? (_recordingPageId ?? widget.pageId) : widget.pageId;

  int get _effectivePageNumber =>
      _isRecording ? (_recordingPageNumber ?? widget.pageNumber) : widget.pageNumber;

  List<AudioNote> get _pageNotes => widget.editorController.audioNotes
      .where((AudioNote n) => n.pageId == _effectivePageId)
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
    _recDotController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 800),
    );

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

    _syncSelectedNoteForPage();

    if (widget.autoStartRecording) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_isRecording) {
          unawaited(_startRecording());
        }
      });
    }
  }

  void _syncSelectedNoteForPage() {
    final notes = _pageNotes;
    if (notes.isNotEmpty) {
      _selectedNoteId = notes.last.id;
      _duration = Duration(milliseconds: notes.last.durationMs);
    } else {
      _selectedNoteId = null;
      _duration = Duration.zero;
    }
    _loadedNoteId = null;
    _position.value = Duration.zero;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncRecordingDotAnimation();
  }

  @override
  void didUpdateWidget(covariant PageAudioFloatingBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.autoRecordRequestId != oldWidget.autoRecordRequestId &&
        widget.autoStartRecording) {
      if (_isRecording) {
        if (_isMinimized) {
          setState(() => _isMinimized = false);
        }
      } else {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_isRecording) {
            unawaited(_startRecording());
          }
        });
      }
      return;
    }

    if (!_isRecording && widget.pageId != oldWidget.pageId) {
      unawaited(_player.stop());
      setState(() {
        _isMinimized = false;
        _playbackState = AudioPlaybackState.stopped;
        _errorMessage = null;
        _syncSelectedNoteForPage();
      });
      _syncActiveAudioBadge();
    }
  }

  void _syncRecordingDotAnimation() {
    final shouldPulse = _isRecording && !MotionTokens.isDisabled(context);
    if (shouldPulse) {
      if (!_recDotController.isAnimating) {
        _recDotController.repeat(reverse: true);
      }
    } else {
      if (_recDotController.isAnimating) {
        _recDotController.stop();
      }
      _recDotController.value = 1.0;
    }
  }

  void _syncActiveAudioBadge() {
    final active =
        _isRecording || _playbackState == AudioPlaybackState.playing;
    if (active) {
      widget.editorController.setActiveAudioPageId(_effectivePageId);
    } else if (widget.editorController.activeAudioPageId != null) {
      widget.editorController.setActiveAudioPageId(null);
    }
  }

  @override
  void dispose() {
    if (widget.editorController.activeAudioPageId != null) {
      widget.editorController.setActiveAudioPageId(null);
    }
    _recordTimer?.cancel();
    _recDotController.dispose();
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
    final targetPageId = widget.pageId;
    final targetPageNumber = widget.pageNumber;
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
      _recordingPageId = targetPageId;
      _recordingPageNumber = targetPageNumber;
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
      setState(() {
        _isRecording = true;
        _playbackState = AudioPlaybackState.stopped;
      });
      _syncRecordingDotAnimation();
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
    final targetPageId = _recordingPageId ?? widget.pageId;
    final targetPageNumber = _recordingPageNumber ?? widget.pageNumber;
    final createdAt = _activeRecordingStartedAt ?? DateTime.now();
    _activeRecordingId = null;
    _recordingPageId = null;
    _recordingPageNumber = null;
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
          _syncRecordingDotAnimation();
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
        title: 'Page $targetPageNumber · Recording $count',
        createdAt: createdAt,
        durationMs: recorded.durationMs > 0 ? recorded.durationMs : elapsed,
        mimeType: recorded.mimeType,
        pageId: targetPageId,
      );
      widget.editorController.addAudioNote(note);
      if (mounted) {
        setState(() {
          _isRecording = false;
          _isMinimized = false;
          _selectedNoteId = note.id;
          _loadedNoteId = null;
          _duration = Duration(milliseconds: note.durationMs);
          _position.value = Duration.zero;
          _playbackState = AudioPlaybackState.stopped;
        });
        _syncRecordingDotAnimation();
        _syncActiveAudioBadge();
      }
    } on AudioServiceException catch (e) {
      if (mounted) {
        setState(() {
          _isRecording = false;
          _errorMessage = e.message;
        });
        _syncRecordingDotAnimation();
        _syncActiveAudioBadge();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isRecording = false;
          _errorMessage = 'Could not save recording: $e';
        });
        _syncRecordingDotAnimation();
        _syncActiveAudioBadge();
      }
    } finally {
      if (mounted) {
        setState(() => _isBusy = false);
      }
    }
  }

  Future<void> _handleClose() async {
    if (_isRecording) {
      await _stopRecording();
    } else if (_playbackState == AudioPlaybackState.playing) {
      await _player.stop();
    }
    if (mounted) {
      widget.onClose();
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
      _syncActiveAudioBadge();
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

  Widget _buildRecordingDot(AppThemeTokens tokens) {
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _recDotController,
        builder: (BuildContext context, _) {
          final alpha = MotionTokens.isDisabled(context)
              ? 1.0
              : (0.45 + 0.55 * _recDotController.value);
          return Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: tokens.destructive.withValues(alpha: alpha),
            ),
          );
        },
      ),
    );
  }

  Widget _buildMinimizedPill(BuildContext context, AppThemeTokens tokens) {
    final pageNum = _effectivePageNumber;
    final selected = _selectedNote;
    final pillContent = _isRecording
        ? ValueListenableBuilder<int>(
            valueListenable: _recordElapsedMs,
            builder: (BuildContext context, int ms, _) {
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  _buildRecordingDot(tokens),
                  const SizedBox(width: 6),
                  Text(
                    _formatDuration(ms),
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          color: tokens.primaryText,
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                ],
              );
            },
          )
        : ValueListenableBuilder<Duration>(
            valueListenable: _position,
            builder: (BuildContext context, Duration pos, _) {
              final ms = pos.inMilliseconds > 0
                  ? pos.inMilliseconds
                  : (selected?.durationMs ?? 0);
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(
                    _playbackState == AudioPlaybackState.playing
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                    size: 16,
                    color: tokens.accent,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    _formatDuration(ms),
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          color: tokens.primaryText,
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                ],
              );
            },
          );

    return Tooltip(
      message: _isRecording
          ? 'Expand Page $pageNum recording'
          : 'Expand Page $pageNum audio',
      child: Material(
        key: const ValueKey<String>('page-audio-minimized-pill'),
        color: Colors.transparent,
        child: InkWell(
          onTap: () => setState(() => _isMinimized = false),
          borderRadius: BorderRadius.circular(22),
          child: Container(
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: tokens.floatingToolbarSurface.withValues(alpha: 0.94),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(
                color: _isRecording ? tokens.destructive : tokens.accent,
                width: tokens.hairlineWidth,
              ),
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: tokens.shadowColor,
                  blurRadius: 12,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                pillContent,
                const SizedBox(width: 6),
                Icon(
                  Icons.expand_more_rounded,
                  size: 18,
                  color: tokens.secondaryText,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final notes = _pageNotes;
    final selected = _selectedNote;
    final pageNum = _effectivePageNumber;
    final rateLabel = _rates[_rateIndex] == 1.0
        ? '1x'
        : _rates[_rateIndex] == 1.5
            ? '1.5x'
            : '2x';

    final Widget barBody = _isMinimized
        ? KeyedSubtree(
            key: const ValueKey<String>('page-audio-minimized-state'),
            child: _buildMinimizedPill(context, tokens),
          )
        : Material(
            key: const ValueKey<String>('page-audio-popover'),
            color: Colors.transparent,
            child: Container(
              decoration: BoxDecoration(
                color: tokens.floatingToolbarSurface.withValues(alpha: 0.95),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: _isRecording
                      ? tokens.destructive.withValues(alpha: 0.55)
                      : tokens.hairlineDivider,
                  width: tokens.hairlineWidth,
                ),
                boxShadow: <BoxShadow>[
                  BoxShadow(
                    color: tokens.shadowColor,
                    blurRadius: 16,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              padding: const EdgeInsets.fromLTRB(12, 6, 6, 10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      if (_isRecording) ...<Widget>[
                        _buildRecordingDot(tokens),
                        const SizedBox(width: 8),
                        Expanded(
                          child: ValueListenableBuilder<int>(
                            valueListenable: _recordElapsedMs,
                            builder: (BuildContext context, int ms, _) {
                              return Text(
                                'Recording Page $pageNum · ${_formatDuration(ms)}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context)
                                    .textTheme
                                    .labelLarge
                                    ?.copyWith(
                                      color: tokens.primaryText,
                                      fontWeight: FontWeight.w700,
                                    ),
                              );
                            },
                          ),
                        ),
                      ] else ...<Widget>[
                        Icon(
                          Icons.graphic_eq_rounded,
                          size: 18,
                          color: tokens.accent,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Page $pageNum Audio',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context)
                                .textTheme
                                .labelLarge
                                ?.copyWith(
                                  color: tokens.primaryText,
                                  fontWeight: FontWeight.w700,
                                ),
                          ),
                        ),
                      ],
                      Tooltip(
                        message: 'Minimize audio bar',
                        child: IconButton(
                          key: const ValueKey<String>('page-audio-minimize'),
                          onPressed: () => setState(() => _isMinimized = true),
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 44,
                            minHeight: 44,
                          ),
                          icon: Icon(
                            Icons.expand_less_rounded,
                            size: 20,
                            color: tokens.secondaryText,
                          ),
                        ),
                      ),
                      Tooltip(
                        message: 'Close audio bar',
                        child: IconButton(
                          key: const ValueKey<String>('page-audio-close'),
                          onPressed: () => unawaited(_handleClose()),
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 44,
                            minHeight: 44,
                          ),
                          icon: Icon(
                            Icons.close_rounded,
                            size: 20,
                            color: tokens.secondaryText,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (_errorMessage != null) ...<Widget>[
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text(
                        _errorMessage!,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: tokens.destructive,
                            ),
                      ),
                    ),
                  ],
                  if (_isRecording) ...<Widget>[
                    const SizedBox(height: 4),
                    SizedBox(
                      height: 44,
                      child: FilledButton.icon(
                        key: const ValueKey<String>('page-audio-stop-record'),
                        onPressed: _stopRecording,
                        style: FilledButton.styleFrom(
                          backgroundColor: tokens.destructive,
                          foregroundColor: Colors.white,
                          minimumSize: const Size(44, 44),
                        ),
                        icon: const Icon(Icons.stop_rounded, size: 18),
                        label: ValueListenableBuilder<int>(
                          valueListenable: _recordElapsedMs,
                          builder: (BuildContext _, int ms, _) {
                            return Text('Stop & Save (${_formatDuration(ms)})');
                          },
                        ),
                      ),
                    ),
                  ] else ...<Widget>[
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
                                      _playbackState =
                                          AudioPlaybackState.stopped;
                                      _position.value = Duration.zero;
                                      _duration = Duration(
                                        milliseconds: notes[i].durationMs,
                                      );
                                    });
                                    _syncActiveAudioBadge();
                                  },
                                ),
                              ),
                              const SizedBox(width: 6),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 6),
                    ],
                    if (selected != null) ...<Widget>[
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
                            padding: EdgeInsets.zero,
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
                                final curMs = pos.inMilliseconds.clamp(0, maxMs);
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
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                      ),
                                      child: Row(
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
                                    ),
                                  ],
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 4,
                        runSpacing: 4,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: <Widget>[
                          TextButton(
                            key: const ValueKey<String>('page-audio-speed'),
                            onPressed: _cycleRate,
                            style: TextButton.styleFrom(
                              minimumSize: const Size(44, 44),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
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
                          OutlinedButton.icon(
                            key: const ValueKey<String>(
                              'page-audio-start-record',
                            ),
                            onPressed: _startRecording,
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(44, 44),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                            ),
                            icon: const Icon(Icons.mic_none_outlined, size: 17),
                            label: const Text('+ Record'),
                          ),
                          IconButton(
                            key: const ValueKey<String>('page-audio-delete'),
                            tooltip: 'Delete page recording',
                            onPressed: () => _deleteSelectedNote(selected),
                            padding: EdgeInsets.zero,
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
                    ] else ...<Widget>[
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Text(
                          'No audio attached to Page $pageNum yet.',
                          textAlign: TextAlign.center,
                          style: Theme.of(context)
                              .textTheme
                              .bodySmall
                              ?.copyWith(color: tokens.secondaryText),
                        ),
                      ),
                      SizedBox(
                        height: 44,
                        child: OutlinedButton.icon(
                          key: const ValueKey<String>(
                            'page-audio-start-record',
                          ),
                          onPressed: _startRecording,
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(44, 44),
                          ),
                          icon: const Icon(Icons.mic_none_outlined, size: 18),
                          label: Text('Record on Page $pageNum'),
                        ),
                      ),
                    ],
                  ],
                ],
              ),
            ),
          );

    final switcherDuration = MotionTokens.resolveDuration(
      context,
      MotionTokens.controls,
    );
    final switcher = AnimatedSwitcher(
      duration: switcherDuration,
      switchInCurve: MotionTokens.power3Out,
      switchOutCurve: MotionTokens.power3Out,
      child: barBody,
    );

    final sized = switcherDuration == Duration.zero
        ? switcher
        : AnimatedSize(
            duration: switcherDuration,
            curve: MotionTokens.power3Out,
            alignment: widget.alignment,
            child: switcher,
          );

    return AnchoredPopoverMotion(
      alignment: widget.alignment,
      child: KeyedSubtree(
        key: const ValueKey<String>('page-audio-floating-bar'),
        child: sized,
      ),
    );
  }
}
