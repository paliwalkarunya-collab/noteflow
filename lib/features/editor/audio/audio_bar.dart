import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../core/theme/app_theme_tokens.dart';
import '../../../models/models.dart';
import '../../../storage/audio_storage.dart';
import '../editor_controller.dart';
import 'audio_services.dart';
import 'audio_services_factory.dart';

enum _RecordingPhase { idle, recording, paused }

/// Collapsible, minimalist Audio Bar for recording and playing back page-synced
/// audio notes. Keeps >= 44x44px hit targets and zero overflow at `320x800`.
class AudioBar extends StatefulWidget {
  const AudioBar({
    super.key,
    required this.editorController,
    required this.audioStorage,
    required this.onClose,
    this.recorderService,
    this.playerService,
  });

  final EditorController editorController;
  final AudioStorage audioStorage;
  final VoidCallback onClose;
  final AudioRecorderService? recorderService;
  final AudioPlayerService? playerService;

  @override
  State<AudioBar> createState() => _AudioBarState();
}

class _AudioBarState extends State<AudioBar> {
  static const List<double> _playbackRates = <double>[1.0, 1.5, 2.0];
  static const Uuid _uuid = Uuid();

  late final AudioRecorderService _recorder;
  late final AudioPlayerService _player;
  late final bool _ownsRecorder;
  late final bool _ownsPlayer;

  final List<StreamSubscription<dynamic>> _playerSubscriptions =
      <StreamSubscription<dynamic>>[];
  final ValueNotifier<int> _recordElapsedMs = ValueNotifier<int>(0);
  final ValueNotifier<Duration> _playbackPosition =
      ValueNotifier<Duration>(Duration.zero);

  Timer? _recordTimer;
  DateTime? _recordSegmentStart;
  int _accumulatedRecordMs = 0;
  _RecordingPhase _recordingPhase = _RecordingPhase.idle;
  String? _activeRecordingId;
  String? _activeRecordingPageId;
  DateTime? _activeRecordingStartedAt;
  final List<AudioBookmark> _activeBookmarks = <AudioBookmark>[];
  String? _lastObservedPageId;

  String? _selectedNoteId;
  String? _loadedNoteId;
  Duration _playbackDuration = Duration.zero;
  AudioPlaybackState _playbackState = AudioPlaybackState.stopped;
  int _rateIndex = 0;
  bool _isBusy = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _ownsRecorder = widget.recorderService == null;
    _ownsPlayer = widget.playerService == null;
    _recorder = widget.recorderService ?? createDefaultAudioRecorderService();
    _player = widget.playerService ?? createDefaultAudioPlayerService();

    _playerSubscriptions.addAll(<StreamSubscription<dynamic>>[
      _player.onPositionChanged.listen((Duration pos) {
        if (mounted) {
          _playbackPosition.value = pos;
        }
      }),
      _player.onDurationChanged.listen((Duration dur) {
        if (mounted && dur > Duration.zero && dur != _playbackDuration) {
          setState(() => _playbackDuration = dur);
        }
      }),
      _player.onStateChanged.listen((AudioPlaybackState next) {
        if (mounted && next != _playbackState) {
          setState(() => _playbackState = next);
        }
      }),
      _player.onComplete.listen((_) {
        if (mounted) {
          _playbackPosition.value = _playbackDuration;
          setState(() => _playbackState = AudioPlaybackState.completed);
        }
      }),
    ]);

    _lastObservedPageId = widget.editorController.currentPage?.id;
    widget.editorController.addListener(_onEditorChanged);

    final notes = widget.editorController.audioNotes;
    if (notes.isNotEmpty) {
      _selectedNoteId = notes.last.id;
      _playbackDuration = Duration(milliseconds: notes.last.durationMs);
    }
  }

  @override
  void didUpdateWidget(covariant AudioBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.editorController != widget.editorController) {
      oldWidget.editorController.removeListener(_onEditorChanged);
      widget.editorController.addListener(_onEditorChanged);
      _lastObservedPageId = widget.editorController.currentPage?.id;
    }
  }

  @override
  void dispose() {
    widget.editorController.removeListener(_onEditorChanged);
    _stopRecordTimer();
    for (final sub in _playerSubscriptions) {
      unawaited(sub.cancel());
    }
    _playerSubscriptions.clear();
    _recordElapsedMs.dispose();
    _playbackPosition.dispose();
    if (_ownsRecorder) {
      unawaited(_recorder.dispose());
    }
    if (_ownsPlayer) {
      unawaited(_player.dispose());
    }
    super.dispose();
  }

  void _onEditorChanged() {
    final currentPage = widget.editorController.currentPage;
    final pageId = currentPage?.id;
    if (_recordingPhase == _RecordingPhase.recording &&
        pageId != null &&
        pageId != _lastObservedPageId) {
      _dropBookmarkForCurrentPage();
    }
    _lastObservedPageId = pageId;

    final notes = widget.editorController.audioNotes;
    if (_selectedNoteId != null &&
        !notes.any((AudioNote n) => n.id == _selectedNoteId)) {
      if (mounted) {
        setState(() {
          _selectedNoteId = notes.isEmpty ? null : notes.last.id;
          _loadedNoteId = null;
          _playbackDuration = notes.isEmpty
              ? Duration.zero
              : Duration(milliseconds: notes.last.durationMs);
          _playbackState = AudioPlaybackState.stopped;
          _playbackPosition.value = Duration.zero;
        });
      }
      unawaited(_player.stop());
    } else if (_selectedNoteId == null && notes.isNotEmpty && mounted) {
      setState(() {
        _selectedNoteId = notes.last.id;
        _playbackDuration = Duration(milliseconds: notes.last.durationMs);
      });
    }
  }

  void _startRecordTimer() {
    _stopRecordTimer();
    _recordSegmentStart = DateTime.now();
    _recordTimer = Timer.periodic(const Duration(milliseconds: 200), (_) {
      final segmentStart = _recordSegmentStart;
      if (segmentStart == null) {
        return;
      }
      _recordElapsedMs.value =
          _accumulatedRecordMs + DateTime.now().difference(segmentStart).inMilliseconds;
    });
  }

  void _stopRecordTimer() {
    _recordTimer?.cancel();
    _recordTimer = null;
  }

  int _currentRecordTimestampMs() {
    final segmentStart = _recordSegmentStart;
    if (_recordingPhase == _RecordingPhase.recording && segmentStart != null) {
      return _accumulatedRecordMs +
          DateTime.now().difference(segmentStart).inMilliseconds;
    }
    return _accumulatedRecordMs;
  }

  void _dropBookmarkForCurrentPage({String? label}) {
    final page = widget.editorController.currentPage;
    if (page == null) {
      return;
    }
    final pageIndex = widget.editorController.currentPageIndex;
    final timestampMs = _currentRecordTimestampMs();
    final bookmark = AudioBookmark(
      id: _uuid.v4(),
      pageId: page.id,
      pageIndex: pageIndex,
      timestampMs: timestampMs,
      label: label ?? 'Page ${pageIndex + 1}',
    );
    _activeBookmarks.add(bookmark);
    if (mounted) {
      setState(() {});
    }
  }

  AudioNote? get _selectedNote {
    final id = _selectedNoteId;
    if (id == null) {
      return null;
    }
    for (final note in widget.editorController.audioNotes) {
      if (note.id == id) {
        return note;
      }
    }
    return null;
  }

  Future<void> _startRecording() async {
    if (_isBusy || _recordingPhase != _RecordingPhase.idle) {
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
      _activeRecordingPageId = widget.editorController.currentPage?.id;
      _activeRecordingStartedAt = DateTime.now();
      _accumulatedRecordMs = 0;
      _recordElapsedMs.value = 0;
      _activeBookmarks.clear();
      _recordingPhase = _RecordingPhase.recording;
      _playbackState = AudioPlaybackState.stopped;
      _playbackPosition.value = Duration.zero;
      _lastObservedPageId = widget.editorController.currentPage?.id;
      _startRecordTimer();
      _dropBookmarkForCurrentPage();
      setState(() {});
    } on AudioServiceException catch (error) {
      if (mounted) {
        setState(() => _errorMessage = error.message);
      }
    } catch (error) {
      if (mounted) {
        setState(() => _errorMessage = 'Could not start recording: $error');
      }
    } finally {
      if (mounted) {
        setState(() => _isBusy = false);
      }
    }
  }

  Future<void> _pauseOrResumeRecording() async {
    if (_isBusy || _recordingPhase == _RecordingPhase.idle) {
      return;
    }
    setState(() {
      _isBusy = true;
      _errorMessage = null;
    });
    try {
      if (_recordingPhase == _RecordingPhase.recording) {
        await _recorder.pause();
        if (_recordSegmentStart != null) {
          _accumulatedRecordMs +=
              DateTime.now().difference(_recordSegmentStart!).inMilliseconds;
          _recordSegmentStart = null;
        }
        _stopRecordTimer();
        _recordElapsedMs.value = _accumulatedRecordMs;
        if (mounted) {
          setState(() => _recordingPhase = _RecordingPhase.paused);
        }
      } else {
        await _recorder.resume();
        _startRecordTimer();
        if (mounted) {
          setState(() => _recordingPhase = _RecordingPhase.recording);
        }
      }
    } catch (error) {
      if (mounted) {
        setState(() => _errorMessage = 'Recording error: $error');
      }
    } finally {
      if (mounted) {
        setState(() => _isBusy = false);
      }
    }
  }

  Future<void> _stopAndSaveRecording() async {
    if (_isBusy || _recordingPhase == _RecordingPhase.idle) {
      return;
    }
    setState(() {
      _isBusy = true;
      _errorMessage = null;
    });
    final elapsedFallback = _currentRecordTimestampMs();
    _stopRecordTimer();
    _recordSegmentStart = null;
    final recordingId = _activeRecordingId ?? _uuid.v4();
    final recordingPageId =
        _activeRecordingPageId ?? widget.editorController.currentPage?.id;
    final createdAt = _activeRecordingStartedAt ?? DateTime.now();
    final bookmarks = List<AudioBookmark>.from(_activeBookmarks);
    _activeRecordingId = null;
    _activeRecordingPageId = null;
    _activeRecordingStartedAt = null;
    _activeBookmarks.clear();
    _recordingPhase = _RecordingPhase.idle;
    _accumulatedRecordMs = 0;
    _recordElapsedMs.value = 0;

    try {
      final recorded = await _recorder.stop();
      if (recorded == null || recorded.bytes.isEmpty) {
        if (mounted) {
          setState(() => _errorMessage = 'No audio was captured.');
        }
        return;
      }
      await widget.audioStorage.saveAudioBytes(
        recordingId,
        recorded.bytes,
        mimeType: recorded.mimeType,
      );
      final noteNumber = widget.editorController.audioNotes.length + 1;
      final durationMs =
          recorded.durationMs > 0 ? recorded.durationMs : elapsedFallback;
      final note = AudioNote(
        id: recordingId,
        title: 'Recording $noteNumber',
        createdAt: createdAt,
        durationMs: durationMs,
        bookmarks: bookmarks,
        mimeType: recorded.mimeType,
        pageId: recordingPageId,
      );
      widget.editorController.addAudioNote(note);
      if (mounted) {
        setState(() {
          _selectedNoteId = note.id;
          _loadedNoteId = null;
          _playbackDuration = Duration(milliseconds: note.durationMs);
          _playbackPosition.value = Duration.zero;
          _playbackState = AudioPlaybackState.stopped;
        });
      }
    } on AudioServiceException catch (error) {
      if (mounted) {
        setState(() => _errorMessage = error.message);
      }
    } catch (error) {
      if (mounted) {
        setState(() => _errorMessage = 'Could not save recording: $error');
      }
    } finally {
      if (mounted) {
        setState(() => _isBusy = false);
      }
    }
  }

  Future<bool> _ensureNoteLoaded(AudioNote note) async {
    if (_loadedNoteId == note.id) {
      return true;
    }
    final bytes = await widget.audioStorage.loadAudioBytes(note.id);
    if (bytes == null || bytes.isEmpty) {
      if (mounted) {
        setState(() => _errorMessage = 'Audio file could not be loaded.');
      }
      return false;
    }
    await _player.loadBytes(bytes, mimeType: note.mimeType);
    await _player.setPlaybackRate(_playbackRates[_rateIndex]);
    _loadedNoteId = note.id;
    if (mounted) {
      setState(() {
        if (note.durationMs > 0 && _playbackDuration == Duration.zero) {
          _playbackDuration = Duration(milliseconds: note.durationMs);
        }
      });
    }
    return true;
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
        final loaded = await _ensureNoteLoaded(note);
        if (!loaded) {
          return;
        }
        if (_playbackState == AudioPlaybackState.completed) {
          await _player.seek(Duration.zero);
        }
        await _player.play();
      }
    } on AudioServiceException catch (error) {
      if (mounted) {
        setState(() => _errorMessage = error.message);
      }
    } catch (error) {
      if (mounted) {
        setState(() => _errorMessage = 'Playback error: $error');
      }
    } finally {
      if (mounted) {
        setState(() => _isBusy = false);
      }
    }
  }

  Future<void> _seekTo(Duration position) async {
    final note = _selectedNote;
    if (note == null) {
      return;
    }
    final clampedMs = _playbackDuration.inMilliseconds > 0
        ? position.inMilliseconds.clamp(0, _playbackDuration.inMilliseconds)
        : position.inMilliseconds.clamp(0, 1 << 40);
    final target = Duration(milliseconds: clampedMs);
    _playbackPosition.value = target;
    try {
      final loaded = await _ensureNoteLoaded(note);
      if (loaded) {
        await _player.seek(target);
      }
    } catch (error) {
      if (mounted) {
        setState(() => _errorMessage = 'Could not seek audio: $error');
      }
    }
  }

  Future<void> _cyclePlaybackRate() async {
    final nextIndex = (_rateIndex + 1) % _playbackRates.length;
    setState(() => _rateIndex = nextIndex);
    try {
      await _player.setPlaybackRate(_playbackRates[nextIndex]);
    } catch (_) {
      // Rate applies on next load if player is idle.
    }
  }

  Future<void> _selectNote(AudioNote note) async {
    if (_selectedNoteId == note.id) {
      return;
    }
    await _player.stop();
    if (!mounted) {
      return;
    }
    setState(() {
      _selectedNoteId = note.id;
      _loadedNoteId = null;
      _playbackDuration = Duration(milliseconds: note.durationMs);
      _playbackPosition.value = Duration.zero;
      _playbackState = AudioPlaybackState.stopped;
      _errorMessage = null;
    });
  }

  Future<void> _confirmDeleteSelectedNote() async {
    final note = _selectedNote;
    if (note == null) {
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          title: const Text('Delete Audio Note'),
          content: Text('Delete "${note.title}" and its synced bookmarks?'),
          actions: <Widget>[
            TextButton(
              style: TextButton.styleFrom(minimumSize: const Size(64, 44)),
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: const Size(64, 44),
                backgroundColor: context.tokens.destructive,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) {
      return;
    }
    await _player.stop();
    _loadedNoteId = null;
    widget.editorController.deleteAudioNote(note.id);
  }

  Future<void> _handleBookmarkTap(AudioBookmark bookmark) async {
    widget.editorController.jumpToAudioBookmark(bookmark);
    await _seekTo(Duration(milliseconds: bookmark.timestampMs));
  }

  static String formatDurationMs(int ms) {
    final totalSeconds = (ms / 1000).floor().clamp(0, 1 << 30);
    final minutes = totalSeconds ~/ 60;
    final seconds = totalSeconds % 60;
    final mm = minutes.toString().padLeft(2, '0');
    final ss = seconds.toString().padLeft(2, '0');
    return '$mm:$ss';
  }

  static String _formatRate(double rate) {
    return rate == rate.roundToDouble() ? '${rate.toInt()}x' : '${rate}x';
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final notes = widget.editorController.audioNotes;
    final selectedNote = _selectedNote;
    final isRecordingOrPaused = _recordingPhase != _RecordingPhase.idle;
    final activeBookmarks =
        isRecordingOrPaused ? _activeBookmarks : (selectedNote?.bookmarks ?? const <AudioBookmark>[]);

    return Material(
      color: Colors.transparent,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680),
        child: Container(
          decoration: BoxDecoration(
            color: tokens.floatingToolbarSurface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: tokens.hairlineDivider,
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
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (isRecordingOrPaused)
                _buildRecordingRow(context, tokens)
              else
                _buildPlaybackRow(context, tokens, notes, selectedNote),
              if (_errorMessage != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 2, 4, 2),
                  child: Row(
                    children: <Widget>[
                      Icon(
                        Icons.error_outline,
                        size: 16,
                        color: tokens.destructive,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          _errorMessage!,
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                color: tokens.destructive,
                              ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Dismiss error',
                        onPressed: () => setState(() => _errorMessage = null),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 44,
                          minHeight: 44,
                        ),
                        icon: const Icon(Icons.close, size: 16),
                      ),
                    ],
                  ),
                ),
              if (activeBookmarks.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        for (final bookmark in activeBookmarks)
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ActionChip(
                              materialTapTargetSize:
                                  MaterialTapTargetSize.padded,
                              visualDensity: VisualDensity.standard,
                              avatar: Icon(
                                Icons.bookmark_outline,
                                size: 14,
                                color: tokens.accent,
                              ),
                              label: Text(
                                '${bookmark.label ?? 'Page ${bookmark.pageIndex + 1}'} · ${formatDurationMs(bookmark.timestampMs)}',
                                style: Theme.of(context).textTheme.labelSmall,
                              ),
                              backgroundColor: tokens.canvasBackground,
                              side: BorderSide(
                                color: tokens.hairlineDivider,
                                width: tokens.hairlineWidth,
                              ),
                              onPressed: isRecordingOrPaused
                                  ? () => widget.editorController
                                      .jumpToAudioBookmark(bookmark)
                                  : () => unawaited(_handleBookmarkTap(bookmark)),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildRecordingRow(BuildContext context, AppThemeTokens tokens) {
    final isPaused = _recordingPhase == _RecordingPhase.paused;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(
            Icons.fiber_manual_record,
            size: 14,
            color: isPaused ? tokens.mutedText : tokens.destructive,
          ),
          const SizedBox(width: 6),
          ValueListenableBuilder<int>(
            valueListenable: _recordElapsedMs,
            builder: (BuildContext context, int ms, _) {
              return Text(
                formatDurationMs(ms),
                style: Theme.of(context).textTheme.labelLarge,
              );
            },
          ),
          const SizedBox(width: 6),
          Tooltip(
            message: isPaused ? 'Resume recording' : 'Pause recording',
            child: IconButton(
              onPressed: _isBusy ? null : _pauseOrResumeRecording,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              icon: Icon(isPaused ? Icons.mic : Icons.pause, size: 20),
            ),
          ),
          Tooltip(
            message: 'Add page bookmark',
            child: IconButton(
              onPressed: _isBusy ? null : _dropBookmarkForCurrentPage,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              icon: Icon(
                Icons.bookmark_add_outlined,
                size: 20,
                color: tokens.accent,
              ),
            ),
          ),
          Tooltip(
            message: 'Stop and save recording',
            child: IconButton(
              onPressed: _isBusy ? null : _stopAndSaveRecording,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              icon: Icon(
                Icons.stop_circle_outlined,
                size: 22,
                color: tokens.destructive,
              ),
            ),
          ),
          Tooltip(
            message: 'Close audio bar',
            child: IconButton(
              onPressed: widget.onClose,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              icon: const Icon(Icons.close, size: 18),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPlaybackRow(
    BuildContext context,
    AppThemeTokens tokens,
    List<AudioNote> notes,
    AudioNote? selectedNote,
  ) {
    final isPlaying = _playbackState == AudioPlaybackState.playing;
    final totalMs = _playbackDuration.inMilliseconds > 0
        ? _playbackDuration.inMilliseconds
        : (selectedNote?.durationMs ?? 0);

    final recordButton = Tooltip(
      message: 'Record audio note',
      child: IconButton(
        onPressed: _isBusy ? null : _startRecording,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
        icon: Icon(
          Icons.mic_none_outlined,
          size: 20,
          color: tokens.destructive,
        ),
      ),
    );

    final closeButton = Tooltip(
      message: 'Close audio bar',
      child: IconButton(
        onPressed: widget.onClose,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
        icon: const Icon(Icons.close, size: 18),
      ),
    );

    if (selectedNote == null) {
      return Row(
        children: <Widget>[
          recordButton,
          Expanded(
            child: Text(
              'No audio notes yet',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: tokens.secondaryText,
                  ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          closeButton,
        ],
      );
    }

    final playButton = Tooltip(
      message: isPlaying ? 'Pause audio' : 'Play audio',
      child: IconButton(
        onPressed: _isBusy ? null : _togglePlayPause,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
        icon: Icon(
          isPlaying ? Icons.pause_circle_outline : Icons.play_arrow,
          size: 22,
          color: tokens.accent,
        ),
      ),
    );

    final rateButton = TextButton(
      onPressed: _cyclePlaybackRate,
      style: TextButton.styleFrom(
        minimumSize: const Size(44, 44),
        padding: const EdgeInsets.symmetric(horizontal: 6),
      ),
      child: Text(_formatRate(_playbackRates[_rateIndex])),
    );

    final noteSelector = notes.length > 1
        ? PopupMenuButton<String>(
            tooltip: 'Select recording',
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            onSelected: (String id) {
              for (final note in notes) {
                if (note.id == id) {
                  unawaited(_selectNote(note));
                  break;
                }
              }
            },
            itemBuilder: (BuildContext context) {
              return <PopupMenuEntry<String>>[
                for (final note in notes)
                  PopupMenuItem<String>(
                    value: note.id,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(
                          note.id == selectedNote.id
                              ? Icons.check
                              : Icons.graphic_eq,
                          size: 16,
                          color: note.id == selectedNote.id
                              ? tokens.accent
                              : tokens.secondaryText,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '${note.title} (${formatDurationMs(note.durationMs)})',
                        ),
                      ],
                    ),
                  ),
              ];
            },
            child: SizedBox(
              width: 44,
              height: 44,
              child: Icon(
                Icons.queue_music_outlined,
                size: 19,
                color: tokens.secondaryText,
              ),
            ),
          )
        : null;

    final deleteButton = Tooltip(
      message: 'Delete recording',
      child: IconButton(
        onPressed: _isBusy ? null : _confirmDeleteSelectedNote,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
        icon: Icon(
          Icons.delete_outline,
          size: 19,
          color: tokens.secondaryText,
        ),
      ),
    );

    final scrubber = ValueListenableBuilder<Duration>(
      valueListenable: _playbackPosition,
      builder: (BuildContext context, Duration pos, _) {
        final maxVal = totalMs > 0 ? totalMs.toDouble() : 1.0;
        final currentVal = pos.inMilliseconds
            .clamp(0, maxVal.round())
            .toDouble();
        return Row(
          children: <Widget>[
            Expanded(
              child: Slider(
                value: currentVal,
                min: 0.0,
                max: maxVal,
                activeColor: tokens.accent,
                onChanged: totalMs > 0
                    ? (double v) {
                        _playbackPosition.value =
                            Duration(milliseconds: v.round());
                      }
                    : null,
                onChangeEnd: totalMs > 0
                    ? (double v) {
                        unawaited(_seekTo(Duration(milliseconds: v.round())));
                      }
                    : null,
              ),
            ),
            Text(
              '${formatDurationMs(pos.inMilliseconds)}/${formatDurationMs(totalMs)}',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: tokens.secondaryText,
                  ),
            ),
          ],
        );
      },
    );

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        if (constraints.maxWidth < 440) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    recordButton,
                    playButton,
                    rateButton,
                    ?noteSelector,
                    deleteButton,
                    closeButton,
                  ],
                ),
              ),
              scrubber,
            ],
          );
        }
        return Row(
          children: <Widget>[
            recordButton,
            playButton,
            Expanded(child: scrubber),
            rateButton,
            ?noteSelector,
            deleteButton,
            closeButton,
          ],
        );
      },
    );
  }
}
