import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MissingPluginException;
import 'package:http/http.dart' as http;

import '../core/theme/app_theme_tokens.dart';
import '../core/theme/paper_color_resolver.dart';
import '../features/export/html_export_service.dart';
import '../models/models.dart';
import 'audio_storage.dart';
import 'audio_storage_factory.dart';
import 'cloud_reader_platform.dart' as platform;
import 'image_storage.dart';
import 'pdf_storage.dart';
import 'storage_backend.dart';
import 'storage_backend_factory.dart';

const String kDefaultSupabaseUrl = 'https://ijzklsflxcwjvwjbpvcn.supabase.co';
const String kDefaultSupabaseAnonKey =
    'sb_publishable_kXa9Gfoewc7GkVhAj-sobg_E_SKyIDQ';
const String kDefaultReaderUrl = 'https://noteflow-reader.pages.dev';
const String kCloudNotebooksTable = 'noteflow_cloud_notebooks';
const String kCloudReaderBucket = 'noteflow-reader';
const int kCloudStandardUploadMaxBytes = 5 * 1024 * 1024;
const int kCloudTusChunkSizeBytes = 6 * 1024 * 1024;
const int kCloudStandardFallbackMaxBytes = 25 * 1024 * 1024;
const int kCloudSupabaseFreeMaxObjectBytes = 50 * 1024 * 1024;
const List<Duration> kDefaultCloudRetryBackoffs = <Duration>[
  Duration(seconds: 1),
  Duration(seconds: 2),
  Duration(seconds: 4),
];
const Duration kDefaultCloudRequestTimeout = Duration(seconds: 45);
const Duration kDefaultCloudUploadTimeout = Duration(seconds: 90);

typedef AudioBytesReader = Future<Uint8List?> Function(AudioNote clip);
typedef LocalFileBytesReader = Future<Uint8List?> Function(String path);

enum CloudSyncState { idle, queued, syncing, synced, error }

enum CloudPendingOpType { publish, trash, delete }

@immutable
class CloudSyncStatus {
  const CloudSyncStatus({
    this.state = CloudSyncState.idle,
    this.pendingCount = 0,
    this.lastSyncedAt,
    this.lastError,
  });

  final CloudSyncState state;
  final int pendingCount;
  final DateTime? lastSyncedAt;
  final String? lastError;

  CloudSyncStatus copyWith({
    CloudSyncState? state,
    int? pendingCount,
    DateTime? lastSyncedAt,
    String? lastError,
    bool clearError = false,
  }) {
    return CloudSyncStatus(
      state: state ?? this.state,
      pendingCount: pendingCount ?? this.pendingCount,
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
      lastError: clearError ? null : (lastError ?? this.lastError),
    );
  }
}

@immutable
class CloudPendingOperation {
  CloudPendingOperation({
    required this.type,
    required this.notebookId,
    this.folderName,
    this.isTrashed,
    List<String> clipStoragePaths = const <String>[],
    Map<String, dynamic>? notebookJson,
    DateTime? enqueuedAt,
  })  : clipStoragePaths = List<String>.unmodifiable(clipStoragePaths),
        notebookJson = notebookJson == null
            ? null
            : Map<String, dynamic>.unmodifiable(notebookJson),
        enqueuedAt = (enqueuedAt ?? DateTime.now()).toUtc();

  factory CloudPendingOperation.fromJson(Map<String, dynamic> json) {
    final rawType = (json['type'] as String?) ?? 'publish';
    final opType = CloudPendingOpType.values.firstWhere(
      (CloudPendingOpType t) => t.name == rawType,
      orElse: () => CloudPendingOpType.publish,
    );
    final rawPaths = json['clipStoragePaths'] as List<dynamic>? ?? const [];
    final rawNb = json['notebookJson'];
    final rawEnqueued = json['enqueuedAt'] as String?;
    return CloudPendingOperation(
      type: opType,
      notebookId: (json['notebookId'] as String?) ?? '',
      folderName: json['folderName'] as String?,
      isTrashed: json['isTrashed'] as bool?,
      clipStoragePaths: rawPaths.whereType<String>().toList(),
      notebookJson: rawNb is Map<String, dynamic> ? rawNb : null,
      enqueuedAt:
          rawEnqueued == null ? DateTime.now().toUtc() : DateTime.tryParse(rawEnqueued),
    );
  }

  final CloudPendingOpType type;
  final String notebookId;
  final String? folderName;
  final bool? isTrashed;
  final List<String> clipStoragePaths;
  final Map<String, dynamic>? notebookJson;
  final DateTime enqueuedAt;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'type': type.name,
        'notebookId': notebookId,
        if (folderName != null) 'folderName': folderName,
        if (isTrashed != null) 'isTrashed': isTrashed,
        if (clipStoragePaths.isNotEmpty) 'clipStoragePaths': clipStoragePaths,
        if (notebookJson != null) 'notebookJson': notebookJson,
        'enqueuedAt': enqueuedAt.toUtc().toIso8601String(),
      };
}

class _TrackedClipRecord {
  const _TrackedClipRecord({
    required this.clipId,
    required this.storagePath,
  });

  factory _TrackedClipRecord.fromJson(Map<String, dynamic> json) {
    return _TrackedClipRecord(
      clipId: (json['clipId'] as String?) ?? '',
      storagePath: (json['storagePath'] as String?) ?? '',
    );
  }

  final String clipId;
  final String storagePath;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'clipId': clipId,
        'storagePath': storagePath,
      };
}

/// Validates that a Supabase client key is a publishable/anon key and never a
/// secret (`sb_secret_*` or `service_role` JWT).
void validateSupabasePublishableKey(String key) {
  final trimmed = key.trim();
  if (trimmed.isEmpty) {
    throw ArgumentError('Supabase publishable key cannot be empty.');
  }
  if (trimmed.startsWith('sb_secret_')) {
    throw ArgumentError('Secret keys must never be used on the client.');
  }
  final parts = trimmed.split('.');
  if (parts.length == 3) {
    try {
      final normalized = base64Url.normalize(parts[1]);
      final payload = jsonDecode(utf8.decode(base64Url.decode(normalized)));
      if (payload is Map<String, dynamic> && payload['role'] == 'service_role') {
        throw ArgumentError('Service role keys must never be used on the client.');
      }
    } on FormatException {
      // Non-JWT or malformed segment: leave as opaque key if not sb_secret_.
    }
  }
}

int _mul32(int a, int b) {
  final aLo = a & 0xFFFF;
  final aHi = (a >>> 16) & 0xFFFF;
  final bLo = b & 0xFFFF;
  final bHi = (b >>> 16) & 0xFFFF;
  final low = aLo * bLo;
  final mid = ((aHi * bLo) + (aLo * bHi)) & 0xFFFF;
  return (low + (mid << 16)) & 0xFFFFFFFF;
}

int _mixLane32(int state, int salt) {
  var x = (state ^ salt) & 0xFFFFFFFF;
  x ^= x >>> 16;
  x = _mul32(x, 0x85EBCA6B);
  x ^= x >>> 13;
  x = _mul32(x, 0xC2B2AE35);
  x ^= x >>> 16;
  return x & 0xFFFFFFFF;
}

/// Deterministic 128-bit pure-Dart digest across arbitrary UTF-8 bytes using
/// 32-bit safe arithmetic (identical on Dart VM and Web, zero lookup tables).
String computeDigest128Hex(List<int> input) {
  var h0 = 0x811C9DC5;
  var h1 = 0x9E3779B9;
  var h2 = 0x243F6A88;
  var h3 = 0xB7E15162;

  for (var i = 0; i < input.length; i++) {
    final byte = input[i] & 0xFF;
    h0 = _mul32((h0 ^ byte) & 0xFFFFFFFF, 0x01000193);
    h1 = _mul32((h1 ^ ((byte + (i & 0xFF)) & 0xFF)) & 0xFFFFFFFF, 0x01000193);
    h2 = _mul32((h2 ^ (byte ^ 0xA5)) & 0xFFFFFFFF, 0x01000193);
    h3 = _mul32((h3 ^ ((byte + (i >>> 8)) & 0xFF)) & 0xFFFFFFFF, 0x01000193);
  }

  final len = input.length & 0xFFFFFFFF;
  h0 = _mixLane32(h0, len ^ h1);
  h1 = _mixLane32(h1, len ^ h2);
  h2 = _mixLane32(h2, len ^ h3);
  h3 = _mixLane32(h3, len ^ h0);

  return '${h0.toRadixString(16).padLeft(8, '0')}'
      '${h1.toRadixString(16).padLeft(8, '0')}'
      '${h2.toRadixString(16).padLeft(8, '0')}'
      '${h3.toRadixString(16).padLeft(8, '0')}';
}

/// Computes a deterministic pure-Dart 128-bit digest across notebook title,
/// folder, pages, PDF refs, strokes, images, text boxes, tapes, and audio
/// clips/metadata/bookmarks.
String computeNotebookContentHash(
  Notebook notebook, {
  String? folderName,
}) {
  final normalizedFolder = folderName?.trim();
  final payload = <String, dynamic>{
    'id': notebook.id,
    'title': notebook.title,
    'folderId': notebook.folderId,
    'folderName': (normalizedFolder == null || normalizedFolder.isEmpty)
        ? null
        : normalizedFolder,
    'tags': notebook.tags,
    'pages': <Map<String, dynamic>>[
      for (final page in notebook.pages)
        <String, dynamic>{
          'id': page.id,
          'index': page.index,
          'canvasMode': page.canvasMode.name,
          'pageSize': page.pageSize.name,
          'template': page.template.name,
          'templateSpacing': page.templateSpacing,
          'templateLineOpacity': page.templateLineOpacity,
          'templateLineColorValue': page.templateLineColorValue,
          'showMarginLine': page.showMarginLine,
          'paperColorValue': page.paperColorValue,
          'pdfDocumentId': page.pdfDocumentId,
          'pdfPageNumber': page.pdfPageNumber,
          'customWidth': page.customWidth,
          'customHeight': page.customHeight,
          'rotationQuarterTurns': page.rotationQuarterTurns,
          'bookmarked': page.bookmarked,
          'bookmarkLabel': page.bookmarkLabel,
          'layers': <Map<String, dynamic>>[
            for (final layer in page.layers)
              <String, dynamic>{
                'id': layer.id,
                'name': layer.name,
                'visible': layer.visible,
                'locked': layer.locked,
                'opacity': layer.opacity,
                'strokes': <Map<String, dynamic>>[
                  for (final stroke in layer.strokes) stroke.toJson(),
                ],
              },
          ],
          'tapes': <Map<String, dynamic>>[
            for (final tape in page.tapes) tape.toJson(),
          ],
          'images': <Map<String, dynamic>>[
            for (final image in page.images) image.toJson(),
          ],
          'textBoxes': <Map<String, dynamic>>[
            for (final box in page.textBoxes) box.toJson(),
          ],
        },
    ],
    'audioNotes': <Map<String, dynamic>>[
      for (final note in notebook.audioNotes)
        <String, dynamic>{
          'id': note.id,
          'title': note.title,
          'createdAt': note.createdAt.toUtc().toIso8601String(),
          'durationMs': note.durationMs,
          'mimeType': sanitizeCloudAudioMimeType(note.mimeType),
          'pageId': note.pageId,
          'bookmarks': <Map<String, dynamic>>[
            for (final bm in note.bookmarks) bm.toJson(),
          ],
        },
    ],
  };
  return computeDigest128Hex(utf8.encode(jsonEncode(payload)));
}

class _HttpApiException implements Exception {
  _HttpApiException(this.statusCode, this.message, {this.stage});

  final int statusCode;
  final String message;
  final String? stage;

  @override
  String toString() => message;
}

class CloudReaderSyncService extends ChangeNotifier {
  CloudReaderSyncService({
    http.Client? client,
    bool ownsClient = false,
    this.clientFactory,
    Future<void> Function(Duration delay)? retryDelay,
    List<Duration> retryBackoffs = kDefaultCloudRetryBackoffs,
    this.requestTimeout = kDefaultCloudRequestTimeout,
    this.uploadTimeout = kDefaultCloudUploadTimeout,
    StorageBackend? stateBackend,
    this._stateStorageKey = 'noteflow_cloud_reader_sync_v1',
    AudioStorage? audioStorage,
    this.imageStorage,
    this.pdfStorage,
    this.pdfPagePngRenderer,
    this.themeTokens,
    this.themeTokensProvider,
    this._audioBytesReader,
    LocalFileBytesReader? fileBytesReader,
    this._folderNameResolver,
    this._notebookLookup,
    DateTime Function()? clock,
    String supabaseUrl = kDefaultSupabaseUrl,
    String supabaseAnonKey = kDefaultSupabaseAnonKey,
    String readerUrl = kDefaultReaderUrl,
    this._autoPublishOnClose = true,
  })  : _client = client ?? http.Client(),
        _ownsClient = ownsClient || client == null,
        _retryDelay = retryDelay ?? Future<void>.delayed,
        _retryBackoffs = List<Duration>.unmodifiable(retryBackoffs),
        _stateBackend = stateBackend ?? _tryCreateDefaultStorageBackend(),
        _audioStorage = audioStorage ?? _tryCreateDefaultAudioStorage(),
        _fileBytesReader = fileBytesReader ?? platform.readLocalFileBytes,
        _clock = clock ?? DateTime.now,
        _supabaseUrl = _normalizeBaseUrl(supabaseUrl),
        _supabaseAnonKey = supabaseAnonKey.trim(),
        _readerUrl = _normalizeBaseUrl(readerUrl) {
    validateSupabasePublishableKey(_supabaseAnonKey);
  }

  static StorageBackend? _tryCreateDefaultStorageBackend() {
    try {
      return createDefaultStorageBackend();
    } on UnsupportedError {
      return null;
    }
  }

  static AudioStorage? _tryCreateDefaultAudioStorage() {
    try {
      return createDefaultAudioStorage();
    } on UnsupportedError {
      return null;
    }
  }

  static String _normalizeBaseUrl(String raw) {
    return raw.trim().replaceAll(RegExp(r'/+$'), '');
  }

  final http.Client _client;
  final bool _ownsClient;
  final http.Client Function()? clientFactory;
  final Future<void> Function(Duration delay) _retryDelay;
  final List<Duration> _retryBackoffs;
  final Duration requestTimeout;
  final Duration uploadTimeout;
  final StorageBackend? _stateBackend;
  final String _stateStorageKey;
  final AudioStorage? _audioStorage;
  final ImageStorage? imageStorage;
  final PdfStorage? pdfStorage;
  final PdfPagePngRenderer? pdfPagePngRenderer;
  final AppThemeTokens? themeTokens;
  final AppThemeTokens Function()? themeTokensProvider;
  final AudioBytesReader? _audioBytesReader;

  AppThemeTokens? get _activeThemeTokens =>
      themeTokensProvider?.call() ?? themeTokens;
  final LocalFileBytesReader _fileBytesReader;
  final String? Function(String? folderId)? _folderNameResolver;
  final Notebook? Function(String id)? _notebookLookup;
  final DateTime Function() _clock;

  String _supabaseUrl;
  String _supabaseAnonKey;
  String _readerUrl;
  bool _autoPublishOnClose;

  String? _accessToken;
  String? _refreshToken;
  DateTime? _tokenExpiresAt;
  String? _userEmail;
  String? _userId;

  final Map<String, String> _lastPublishedHashes = <String, String>{};
  final Map<String, String> _publishedHtmlPaths = <String, String>{};
  final Set<String> _uploadedClipIds = <String>{};
  final Map<String, List<_TrackedClipRecord>> _publishedClipsByNotebook =
      <String, List<_TrackedClipRecord>>{};
  final List<CloudPendingOperation> _pendingQueue = <CloudPendingOperation>[];

  DateTime? _lastSyncedAt;
  CloudSyncStatus _status = const CloudSyncStatus();
  bool _initialized = false;
  Future<void>? _initFuture;
  Future<bool>? _inFlightRefresh;
  Future<void> _mutationQueue = Future<void>.value();
  Future<void> _persistQueue = Future<void>.value();
  bool _isSyncing = false;
  bool _disposed = false;

  String get supabaseUrl => _supabaseUrl;
  String get supabaseAnonKey => _supabaseAnonKey;
  String get readerUrl => _readerUrl;
  bool get autoPublishOnClose => _autoPublishOnClose;

  bool get isAuthenticated =>
      _accessToken != null &&
      _accessToken!.isNotEmpty &&
      _userId != null &&
      _userId!.isNotEmpty;
  bool get isSignedIn => isAuthenticated;
  bool get hasRefreshToken =>
      _refreshToken != null && _refreshToken!.isNotEmpty;
  String? get userId => _userId;
  String? get userEmail => _userEmail;
  DateTime? get tokenExpiresAt => _tokenExpiresAt;

  Map<String, String> get lastPublishedHashes =>
      Map<String, String>.unmodifiable(_lastPublishedHashes);
  Map<String, String> get publishedHtmlPaths =>
      Map<String, String>.unmodifiable(_publishedHtmlPaths);
  Set<String> get uploadedClipIds =>
      Set<String>.unmodifiable(_uploadedClipIds);
  List<CloudPendingOperation> get pendingQueue =>
      List<CloudPendingOperation>.unmodifiable(_pendingQueue);
  DateTime? get lastSyncedAt => _lastSyncedAt;
  CloudSyncStatus get status => _status;
  String? get lastError => _status.lastError;
  bool get isInitialized => _initialized;
  bool get isSyncing => _isSyncing;

  Future<void> initialize() {
    if (_initialized) {
      return Future<void>.value();
    }
    return _initFuture ??= _loadStateInternal();
  }

  Future<void> _ensureInitialized() async {
    if (!_initialized) {
      await initialize();
    }
  }

  Future<void> _loadStateInternal() async {
    try {
      final backend = _stateBackend;
      if (backend == null) {
        return;
      }
      final raw = await backend.readString(_stateStorageKey);
      if (raw == null || raw.trim().isEmpty) {
        return;
      }
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        return;
      }

      final url = decoded['supabaseUrl'] as String?;
      if (url != null && url.trim().isNotEmpty) {
        _supabaseUrl = _normalizeBaseUrl(url);
      }
      final key = decoded['supabaseAnonKey'] as String?;
      if (key != null && key.trim().isNotEmpty) {
        try {
          validateSupabasePublishableKey(key);
          _supabaseAnonKey = key.trim();
        } on ArgumentError {
          // Ignore invalid/secret persisted key; keep default publishable key.
        }
      }
      final rUrl = decoded['readerUrl'] as String?;
      if (rUrl != null && rUrl.trim().isNotEmpty) {
        _readerUrl = _normalizeBaseUrl(rUrl);
      }
      if (decoded['autoPublishOnClose'] is bool) {
        _autoPublishOnClose = decoded['autoPublishOnClose'] as bool;
      }

      final rawAccess = decoded['accessToken'] as String?;
      final rawRefresh = decoded['refreshToken'] as String?;
      final rawEmail = decoded['userEmail'] as String?;
      final rawUserId = decoded['userId'] as String?;
      final rawExpiry = decoded['expiresAt'] ?? decoded['tokenExpiresAt'];

      if (rawAccess != null &&
          rawAccess.isNotEmpty &&
          !rawAccess.startsWith('sb_publishable_') &&
          !rawAccess.startsWith('sb_secret_')) {
        _accessToken = rawAccess;
        _refreshToken = rawRefresh;
        _userEmail = rawEmail;
        _userId = (rawUserId != null && rawUserId.isNotEmpty)
            ? rawUserId
            : _extractUserIdFromJwt(rawAccess);
        _tokenExpiresAt = _parsePersistedExpiry(rawExpiry);
      }

      final rawHashes = decoded['lastPublishedHashes'];
      if (rawHashes is Map) {
        _lastPublishedHashes.clear();
        for (final entry in rawHashes.entries) {
          if (entry.key is String && entry.value is String) {
            _lastPublishedHashes[entry.key as String] = entry.value as String;
          }
        }
      }

      final rawHtmlPaths = decoded['publishedHtmlPaths'];
      if (rawHtmlPaths is Map) {
        _publishedHtmlPaths.clear();
        for (final entry in rawHtmlPaths.entries) {
          if (entry.key is String && entry.value is String) {
            _publishedHtmlPaths[entry.key as String] = entry.value as String;
          }
        }
      }

      final rawClips = decoded['uploadedClipIds'];
      if (rawClips is List) {
        _uploadedClipIds
          ..clear()
          ..addAll(rawClips.whereType<String>());
      }

      final rawNbClips = decoded['publishedClipsByNotebook'];
      if (rawNbClips is Map) {
        _publishedClipsByNotebook.clear();
        for (final entry in rawNbClips.entries) {
          if (entry.key is String && entry.value is List) {
            final parsed = <_TrackedClipRecord>[];
            for (final item in entry.value as List<dynamic>) {
              if (item is Map) {
                parsed.add(
                  _TrackedClipRecord.fromJson(
                    Map<String, dynamic>.from(item),
                  ),
                );
              }
            }
            _publishedClipsByNotebook[entry.key as String] = parsed;
          }
        }
      }

      final rawLastSync = decoded['lastSyncedAt'] as String?;
      _lastSyncedAt =
          rawLastSync == null ? null : DateTime.tryParse(rawLastSync)?.toUtc();

      final rawQueue = decoded['pendingQueue'];
      if (rawQueue is List) {
        _pendingQueue.clear();
        for (final item in rawQueue) {
          if (item is Map) {
            try {
              final op = CloudPendingOperation.fromJson(
                Map<String, dynamic>.from(item),
              );
              if (op.notebookId.isNotEmpty) {
                _pendingQueue.add(op);
              }
            } on TypeError {
              // Skip malformed queue entry without dropping restored session.
            } on FormatException {
              // Skip malformed queue entry without dropping restored session.
            }
          }
        }
      }

      _status = CloudSyncStatus(
        state: _pendingQueue.isEmpty
            ? CloudSyncState.idle
            : CloudSyncState.queued,
        pendingCount: _pendingQueue.length,
        lastSyncedAt: _lastSyncedAt,
      );
    } on FormatException {
      // Ignore corrupt persisted state cleanly.
    } on TypeError {
      // Ignore schema mismatch in persisted state cleanly.
    } on FlutterError {
      // Ignore when Flutter ServicesBinding isn't initialized in pure-Dart tests.
    } on AssertionError {
      // Ignore binding assertion errors in pure-Dart unit tests.
    } on MissingPluginException {
      // Ignore when path_provider plugin isn't mounted in unit tests.
    } on UnsupportedError {
      // Ignore unsupported storage backends cleanly.
    } finally {
      _initialized = true;
      _safeNotify();
    }
  }

  static DateTime? _parsePersistedExpiry(Object? rawExpiry) {
    if (rawExpiry is String) {
      return DateTime.tryParse(rawExpiry)?.toUtc();
    }
    if (rawExpiry is num) {
      final ms = rawExpiry > 1000000000000
          ? rawExpiry.toInt()
          : rawExpiry.toInt() * 1000;
      return DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
    }
    return null;
  }

  Future<void> _persistState() {
    final backend = _stateBackend;
    if (backend == null) {
      return Future<void>.value();
    }
    final expiryIso = _tokenExpiresAt?.toUtc().toIso8601String();
    final payload = <String, dynamic>{
      'supabaseUrl': _supabaseUrl,
      'supabaseAnonKey': _supabaseAnonKey,
      'readerUrl': _readerUrl,
      'autoPublishOnClose': _autoPublishOnClose,
      if (_accessToken != null) 'accessToken': _accessToken,
      if (_refreshToken != null) 'refreshToken': _refreshToken,
      'expiresAt': ?expiryIso,
      'tokenExpiresAt': ?expiryIso,
      if (_userEmail != null) 'userEmail': _userEmail,
      if (_userId != null) 'userId': _userId,
      'lastPublishedHashes': _lastPublishedHashes,
      'publishedHtmlPaths': _publishedHtmlPaths,
      'uploadedClipIds': _uploadedClipIds.toList(),
      'publishedClipsByNotebook': <String, dynamic>{
        for (final entry in _publishedClipsByNotebook.entries)
          entry.key: entry.value.map((e) => e.toJson()).toList(),
      },
      if (_lastSyncedAt != null)
        'lastSyncedAt': _lastSyncedAt!.toUtc().toIso8601String(),
      'pendingQueue': _pendingQueue.map((op) => op.toJson()).toList(),
    };
    final encoded = jsonEncode(payload);
    final writeFuture =
        _persistQueue.catchError((Object _) {}).then((_) async {
      try {
        await backend.writeString(_stateStorageKey, encoded);
      } on FlutterError {
        // Safe fallback when ServicesBinding isn't initialized in pure-Dart tests.
      } on AssertionError {
        // Safe fallback on binding assertions in pure-Dart tests.
      } on MissingPluginException {
        // Safe fallback in unit tests without path_provider.
      } on UnsupportedError {
        // Safe fallback when backend is unavailable.
      }
    });
    _persistQueue = writeFuture;
    return writeFuture;
  }

  Future<void> configure({
    String? supabaseUrl,
    String? supabaseAnonKey,
    String? readerUrl,
    bool? autoPublishOnClose,
  }) async {
    await _ensureInitialized();
    if (supabaseAnonKey != null) {
      validateSupabasePublishableKey(supabaseAnonKey);
      _supabaseAnonKey = supabaseAnonKey.trim();
    }
    if (supabaseUrl != null && supabaseUrl.trim().isNotEmpty) {
      _supabaseUrl = _normalizeBaseUrl(supabaseUrl);
    }
    if (readerUrl != null && readerUrl.trim().isNotEmpty) {
      _readerUrl = _normalizeBaseUrl(readerUrl);
    }
    if (autoPublishOnClose != null) {
      _autoPublishOnClose = autoPublishOnClose;
    }
    await _persistState();
    _safeNotify();
  }

  Future<void> setAutoPublishOnClose(bool enabled) {
    return configure(autoPublishOnClose: enabled);
  }

  Future<T> _enqueueSerialized<T>(Future<T> Function() action) {
    final previous = _mutationQueue;
    final completer = Completer<T>();

    late final Future<void> current;
    current = previous.catchError((Object _) {}).then((_) async {
      try {
        final result = await action();
        completer.complete(result);
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });

    _mutationQueue = current;
    return completer.future;
  }

  Future<bool> signIn(String email, String password) async {
    await _ensureInitialized();
    final trimmedEmail = email.trim();
    if (trimmedEmail.isEmpty || password.isEmpty) {
      _status = _status.copyWith(
        state: CloudSyncState.error,
        lastError: 'Email and password are required.',
      );
      _safeNotify();
      return false;
    }

    try {
      final uri = Uri.parse('$_supabaseUrl/auth/v1/token?grant_type=password');
      final response = await _runHttpWithRetries(
        (http.Client client, Map<String, String> retryHeaders) => client.post(
          uri,
          headers: <String, String>{
            ...retryHeaders,
            'apikey': _supabaseAnonKey,
            'Content-Type': 'application/json',
          },
          body: jsonEncode(<String, dynamic>{
            'email': trimmedEmail,
            'password': password,
          }),
        ),
      );

      final decoded = _tryDecodeJsonMap(response.body);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        _status = _status.copyWith(
          state: CloudSyncState.error,
          lastError: _extractApiErrorMessage(
            decoded,
            response.statusCode,
            response.reasonPhrase,
            rawBody: response.body,
          ),
        );
        _safeNotify();
        return false;
      }

      if (!_applyAuthPayload(decoded, fallbackEmail: trimmedEmail)) {
        _status = _status.copyWith(
          state: CloudSyncState.error,
          lastError: 'Authentication response missing valid session token.',
        );
        _safeNotify();
        return false;
      }

      _status = _status.copyWith(
        state: _pendingQueue.isEmpty ? CloudSyncState.idle : CloudSyncState.queued,
        pendingCount: _pendingQueue.length,
        clearError: true,
      );
      await _persistState();
      _safeNotify();
      return true;
    } catch (error) {
      _status = _status.copyWith(
        state: CloudSyncState.error,
        lastError: _redactSensitiveText(error.toString()),
      );
      _safeNotify();
      return false;
    }
  }

  Future<bool> refreshSession() async {
    await _ensureInitialized();
    return _refreshSessionInternal();
  }

  Future<bool> _refreshSessionInternal() {
    if (_inFlightRefresh != null) {
      return _inFlightRefresh!;
    }
    final completer = Completer<bool>();
    _inFlightRefresh = completer.future;

    () async {
      try {
        final refreshTok = _refreshToken;
        if (refreshTok == null || refreshTok.isEmpty) {
          _clearSessionFields();
          _status = _status.copyWith(
            state: CloudSyncState.error,
            lastError: 'Session expired. Please sign in again.',
          );
          await _persistState();
          _safeNotify();
          completer.complete(false);
          return;
        }

        final uri =
            Uri.parse('$_supabaseUrl/auth/v1/token?grant_type=refresh_token');
        final response = await _runHttpWithRetries(
          (http.Client client, Map<String, String> retryHeaders) => client.post(
            uri,
            headers: <String, String>{
              ...retryHeaders,
              'apikey': _supabaseAnonKey,
              'Content-Type': 'application/json',
            },
            body: jsonEncode(<String, dynamic>{'refresh_token': refreshTok}),
          ),
        );

        final decoded = _tryDecodeJsonMap(response.body);
        if (response.statusCode < 200 || response.statusCode >= 300) {
          if (response.statusCode == 400 || response.statusCode == 401) {
            _clearSessionFields();
          }
          _status = _status.copyWith(
            state: CloudSyncState.error,
            lastError: _extractApiErrorMessage(
              decoded,
              response.statusCode,
              response.reasonPhrase,
              rawBody: response.body,
            ),
          );
          await _persistState();
          _safeNotify();
          completer.complete(false);
          return;
        }

        if (!_applyAuthPayload(
          decoded,
          fallbackEmail: _userEmail,
          fallbackRefreshToken: refreshTok,
        )) {
          _status = _status.copyWith(
            state: CloudSyncState.error,
            lastError: 'Token refresh response missing valid access token.',
          );
          await _persistState();
          _safeNotify();
          completer.complete(false);
          return;
        }

        _status = _status.copyWith(
          state: _isSyncing
              ? CloudSyncState.syncing
              : (_pendingQueue.isEmpty
                  ? CloudSyncState.idle
                  : CloudSyncState.queued),
          pendingCount: _pendingQueue.length,
          clearError: true,
        );
        await _persistState();
        _safeNotify();
        completer.complete(true);
      } catch (error) {
        _status = _status.copyWith(
          state: CloudSyncState.error,
          lastError: _redactSensitiveText(error.toString()),
        );
        _safeNotify();
        completer.complete(false);
      } finally {
        _inFlightRefresh = null;
      }
    }();

    return completer.future;
  }

  Future<void> signOut({bool clearSyncCache = false}) async {
    await _ensureInitialized();
    final previousToken = _accessToken;
    _clearSessionFields();
    if (clearSyncCache) {
      _clearSyncCaches();
    }
    _status = CloudSyncStatus(
      state: _pendingQueue.isEmpty ? CloudSyncState.idle : CloudSyncState.queued,
      pendingCount: _pendingQueue.length,
    );
    await _persistState();
    _safeNotify();

    if (previousToken != null &&
        previousToken.isNotEmpty &&
        !previousToken.startsWith('sb_publishable_') &&
        !previousToken.startsWith('sb_secret_')) {
      try {
        await _client.post(
          Uri.parse('$_supabaseUrl/auth/v1/logout'),
          headers: <String, String>{
            'apikey': _supabaseAnonKey,
            'Authorization': 'Bearer $previousToken',
          },
        ).timeout(requestTimeout);
      } catch (_) {
        // Ignore network failure during logout after clearing local session.
      }
    }
  }

  bool _applyAuthPayload(
    Map<String, dynamic>? body, {
    String? fallbackEmail,
    String? fallbackRefreshToken,
  }) {
    if (body == null) {
      return false;
    }
    final nextAccess = body['access_token'] as String?;
    if (nextAccess == null ||
        nextAccess.isEmpty ||
        nextAccess.startsWith('sb_publishable_') ||
        nextAccess.startsWith('sb_secret_') ||
        nextAccess == _supabaseAnonKey) {
      return false;
    }

    final userObj = body['user'];
    String? resolvedUserId;
    String? resolvedEmail = fallbackEmail;
    if (userObj is Map<String, dynamic>) {
      final uid = userObj['id'] as String?;
      if (uid != null && uid.isNotEmpty) {
        resolvedUserId = uid;
      }
      final uEmail = userObj['email'] as String?;
      if (uEmail != null && uEmail.isNotEmpty) {
        resolvedEmail = uEmail;
      }
    }
    resolvedUserId ??= _extractUserIdFromJwt(nextAccess) ?? _userId;
    if (resolvedUserId == null || resolvedUserId.isEmpty) {
      return false;
    }

    // Never share cached clip/hash state across two different user accounts.
    if (_userId != null && _userId != resolvedUserId) {
      _clearSyncCaches();
    }

    final now = _clock().toUtc();
    final expiresInSec = (body['expires_in'] as num?)?.toInt() ?? 3600;
    final expiresAtEpoch = (body['expires_at'] as num?)?.toInt();
    final computedExpiry = expiresAtEpoch != null
        ? DateTime.fromMillisecondsSinceEpoch(
            expiresAtEpoch * 1000,
            isUtc: true,
          )
        : now.add(Duration(seconds: expiresInSec));

    final nextRefresh = body['refresh_token'] as String?;
    _accessToken = nextAccess;
    _refreshToken = (nextRefresh != null && nextRefresh.isNotEmpty)
        ? nextRefresh
        : fallbackRefreshToken;
    _tokenExpiresAt = computedExpiry;
    _userId = resolvedUserId;
    _userEmail = resolvedEmail;
    return true;
  }

  void _clearSessionFields() {
    _accessToken = null;
    _refreshToken = null;
    _tokenExpiresAt = null;
    _userEmail = null;
    _userId = null;
  }

  void _clearSyncCaches() {
    _lastPublishedHashes.clear();
    _publishedHtmlPaths.clear();
    _uploadedClipIds.clear();
    _publishedClipsByNotebook.clear();
    _pendingQueue.clear();
    _lastSyncedAt = null;
  }

  static String? _extractUserIdFromJwt(String token) {
    final parts = token.split('.');
    if (parts.length != 3) {
      return null;
    }
    try {
      final decoded = utf8.decode(base64Url.decode(base64Url.normalize(parts[1])));
      final map = jsonDecode(decoded);
      if (map is Map<String, dynamic>) {
        final sub = map['sub'] as String?;
        if (sub != null && sub.isNotEmpty) {
          return sub;
        }
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  Map<String, String> _buildAuthHeaders(
    String accessToken, {
    Map<String, String> extra = const <String, String>{},
  }) {
    if (accessToken.isEmpty ||
        accessToken.startsWith('sb_publishable_') ||
        accessToken.startsWith('sb_secret_') ||
        accessToken == _supabaseAnonKey) {
      throw StateError('Refusing to send non-user key as Bearer token.');
    }
    return <String, String>{
      ...extra,
      'apikey': _supabaseAnonKey,
      'Authorization': 'Bearer $accessToken',
    };
  }

  Future<String?> _ensureValidAccessToken() async {
    final token = _accessToken;
    if (token == null || token.isEmpty || _userId == null || _userId!.isEmpty) {
      return null;
    }
    final expiry = _tokenExpiresAt;
    final now = _clock().toUtc();
    if (expiry != null &&
        expiry.difference(now) <= const Duration(seconds: 60) &&
        hasRefreshToken) {
      final refreshed = await _refreshSessionInternal();
      if (!refreshed) {
        return null;
      }
    }
    return _accessToken;
  }

  bool get _shouldCreateFreshClientOnRetry =>
      clientFactory != null || _ownsClient;

  http.Client _createRetryHttpClient() => (clientFactory ?? http.Client.new)();

  static bool _isTransientStatusCode(int statusCode) =>
      statusCode >= 500 && statusCode < 600;

  static bool _isTransientNetworkError(Object error) {
    if (error is http.ClientException || error is TimeoutException) {
      return true;
    }
    final msg = error.toString().toLowerCase();
    return msg.contains('socketexception') ||
        msg.contains('connection reset') ||
        msg.contains('errno = 54') ||
        msg.contains('broken pipe') ||
        msg.contains('connection closed') ||
        msg.contains('connection aborted') ||
        msg.contains('network is unreachable') ||
        msg.contains('failed host lookup') ||
        msg.contains('timed out') ||
        msg.contains('handshakeexception') ||
        msg.contains('httpexception');
  }

  Future<http.Response> _runHttpWithRetries(
    Future<http.Response> Function(
      http.Client client,
      Map<String, String> retryHeaders,
    ) attemptCall, {
    Duration? timeout,
    bool allowRetry = true,
    bool forceFreshConnection = false,
  }) async {
    final effectiveTimeout = timeout ?? requestTimeout;
    final maxRetries = allowRetry ? _retryBackoffs.length : 0;

    for (var attempt = 0; attempt <= maxRetries; attempt++) {
      if (attempt > 0) {
        await _retryDelay(_retryBackoffs[attempt - 1]);
      }

      final useFreshClient =
          (attempt > 0 || forceFreshConnection) && _shouldCreateFreshClientOnRetry;
      final activeClient = useFreshClient ? _createRetryHttpClient() : _client;
      final retryHeaders = (attempt > 0 || forceFreshConnection)
          ? const <String, String>{'Connection': 'close'}
          : const <String, String>{};

      try {
        final response = await attemptCall(activeClient, retryHeaders)
            .timeout(effectiveTimeout);
        if (_isTransientStatusCode(response.statusCode) &&
            attempt < maxRetries) {
          continue;
        }
        return response;
      } catch (error) {
        if (_isTransientNetworkError(error) && attempt < maxRetries) {
          continue;
        }
        rethrow;
      } finally {
        if (useFreshClient) {
          activeClient.close();
        }
      }
    }
    throw StateError('Unreachable retry loop termination.');
  }

  Future<http.Response> _sendAuthorized(
    Future<http.Response> Function(
      String token,
      http.Client client,
      Map<String, String> retryHeaders,
    ) send, {
    Duration? timeout,
    bool allowRetry = true,
    bool forceFreshConnection = false,
  }) async {
    return _runHttpWithRetries(
      (http.Client activeClient, Map<String, String> retryHeaders) async {
        if (!isAuthenticated) {
          throw _HttpApiException(401, 'Not signed in to Cloud Reader.');
        }
        final token = await _ensureValidAccessToken();
        if (token == null) {
          throw _HttpApiException(
            isAuthenticated ? 0 : 401,
            isAuthenticated
                ? (_status.lastError ??
                    'Unable to refresh Web Reader session while offline.')
                : (_status.lastError ??
                    'Session expired. Please sign in again.'),
          );
        }
        var response = await send(token, activeClient, retryHeaders);
        if (response.statusCode == 401 && hasRefreshToken) {
          final refreshed = await _refreshSessionInternal();
          final nextToken = _accessToken;
          if (refreshed && nextToken != null && nextToken.isNotEmpty) {
            response = await send(nextToken, activeClient, retryHeaders);
          }
        }
        return response;
      },
      timeout: timeout,
      allowRetry: allowRetry,
      forceFreshConnection: forceFreshConnection,
    );
  }

  String computeHashForNotebook(
    Notebook notebook, {
    String? folderName,
  }) {
    final baseHash = computeNotebookContentHash(
      notebook,
      folderName: _resolveFolderName(notebook, explicitFolderName: folderName),
    );
    final activeTokens = _activeThemeTokens;
    final hasLegacyThemePage = notebook.pages.any(
      (NotePage page) =>
          !page.isPdfPage && page.paperColorValue == kThemePaperColorSentinel,
    );
    if (activeTokens == null || !hasLegacyThemePage) {
      return baseHash;
    }
    return computeDigest128Hex(
      utf8.encode(
        '$baseHash:${activeTokens.mode.name}:${activeTokens.oledTrueBlack}',
      ),
    );
  }

  String? _resolveFolderName(
    Notebook notebook, {
    String? explicitFolderName,
    String? Function(String? folderId)? overrideResolver,
  }) {
    final raw = explicitFolderName ??
        overrideResolver?.call(notebook.folderId) ??
        _folderNameResolver?.call(notebook.folderId);
    final trimmed = raw?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      return null;
    }
    return trimmed;
  }

  Future<bool> publishNotebook(
    Notebook notebook, {
    String? folderName,
    bool force = false,
  }) {
    return _enqueueSerialized<bool>(() async {
      await _ensureInitialized();
      if (_disposed) {
        return false;
      }
      final resolvedFolder = _resolveFolderName(
        notebook,
        explicitFolderName: folderName,
      );
      final hash = computeHashForNotebook(
        notebook,
        folderName: resolvedFolder,
      );
      if (!force &&
          isAuthenticated &&
          _lastPublishedHashes[notebook.id] == hash) {
        _removePendingOps(
          notebook.id,
          types: const <CloudPendingOpType>{CloudPendingOpType.publish},
        );
        return true;
      }

      final op = CloudPendingOperation(
        type: CloudPendingOpType.publish,
        notebookId: notebook.id,
        folderName: resolvedFolder,
        notebookJson: notebook.toJson(),
        enqueuedAt: _clock().toUtc(),
      );

      if (!isAuthenticated) {
        _enqueueOp(op);
        _status = _status.copyWith(
          state: CloudSyncState.error,
          pendingCount: _pendingQueue.length,
          lastError: 'Sign in required to publish notebook.',
        );
        await _persistState();
        _safeNotify();
        return false;
      }

      _isSyncing = true;
      _status = _status.copyWith(
        state: CloudSyncState.syncing,
        pendingCount: _pendingQueue.length,
        clearError: true,
      );
      _safeNotify();

      try {
        await _executePublish(
          notebook,
          folderName: resolvedFolder,
          contentHash: hash,
          force: force,
        );
        _removePendingOps(
          notebook.id,
          types: const <CloudPendingOpType>{CloudPendingOpType.publish},
        );
        _lastSyncedAt = _clock().toUtc();
        _status = CloudSyncStatus(
          state: _pendingQueue.isEmpty
              ? CloudSyncState.synced
              : CloudSyncState.queued,
          pendingCount: _pendingQueue.length,
          lastSyncedAt: _lastSyncedAt,
        );
        await _persistState();
        _safeNotify();
        return true;
      } catch (error) {
        _enqueueOp(op);
        _status = _status.copyWith(
          state: CloudSyncState.error,
          pendingCount: _pendingQueue.length,
          lastError: _redactSensitiveText(error.toString()),
        );
        await _persistState();
        _safeNotify();
        return false;
      } finally {
        _isSyncing = false;
      }
    });
  }

  Future<bool> publishAll(
    Iterable<Notebook> notebooks, {
    String? Function(String? folderId)? folderNameLookup,
    bool includeTrashed = false,
    bool force = false,
  }) {
    final targetList = notebooks.toList(growable: false);
    return _enqueueSerialized<bool>(() async {
      await _ensureInitialized();
      if (_disposed) {
        return false;
      }

      if (!isAuthenticated) {
        for (final nb in targetList) {
          if (!includeTrashed && nb.isTrashed) {
            continue;
          }
          final folder = _resolveFolderName(
            nb,
            overrideResolver: folderNameLookup,
          );
          _enqueueOp(
            CloudPendingOperation(
              type: CloudPendingOpType.publish,
              notebookId: nb.id,
              folderName: folder,
              notebookJson: nb.toJson(),
              enqueuedAt: _clock().toUtc(),
            ),
          );
        }
        _status = _status.copyWith(
          state: CloudSyncState.error,
          pendingCount: _pendingQueue.length,
          lastError: 'Sign in required to publish notebooks.',
        );
        await _persistState();
        _safeNotify();
        return false;
      }

      var allSucceeded = true;
      String? lastErr;
      var anyPublished = false;

      for (final nb in targetList) {
        if (!includeTrashed && nb.isTrashed) {
          continue;
        }
        final folder = _resolveFolderName(
          nb,
          overrideResolver: folderNameLookup,
        );
        final hash = computeHashForNotebook(nb, folderName: folder);
        if (!force && _lastPublishedHashes[nb.id] == hash) {
          _removePendingOps(
            nb.id,
            types: const <CloudPendingOpType>{CloudPendingOpType.publish},
          );
          continue;
        }

        if (!_isSyncing) {
          _isSyncing = true;
          _status = _status.copyWith(
            state: CloudSyncState.syncing,
            pendingCount: _pendingQueue.length,
            clearError: true,
          );
          _safeNotify();
        }

        try {
          await _executePublish(
            nb,
            folderName: folder,
            contentHash: hash,
            force: force,
          );
          _removePendingOps(
            nb.id,
            types: const <CloudPendingOpType>{CloudPendingOpType.publish},
          );
          anyPublished = true;
        } catch (error) {
          allSucceeded = false;
          lastErr = _redactSensitiveText(error.toString());
          _enqueueOp(
            CloudPendingOperation(
              type: CloudPendingOpType.publish,
              notebookId: nb.id,
              folderName: folder,
              notebookJson: nb.toJson(),
              enqueuedAt: _clock().toUtc(),
            ),
          );
        }
      }

      _isSyncing = false;
      if (anyPublished) {
        _lastSyncedAt = _clock().toUtc();
      }
      if (allSucceeded) {
        _status = CloudSyncStatus(
          state: _pendingQueue.isEmpty
              ? CloudSyncState.synced
              : CloudSyncState.queued,
          pendingCount: _pendingQueue.length,
          lastSyncedAt: _lastSyncedAt,
        );
      } else {
        _status = CloudSyncStatus(
          state: CloudSyncState.error,
          pendingCount: _pendingQueue.length,
          lastSyncedAt: _lastSyncedAt,
          lastError: lastErr ?? 'Publish failed.',
        );
      }
      await _persistState();
      _safeNotify();
      return allSucceeded;
    });
  }

  Future<bool> syncTrashState(String notebookId, bool isTrashed) {
    return _enqueueSerialized<bool>(() async {
      await _ensureInitialized();
      if (_disposed) {
        return false;
      }
      final op = CloudPendingOperation(
        type: CloudPendingOpType.trash,
        notebookId: notebookId,
        isTrashed: isTrashed,
        enqueuedAt: _clock().toUtc(),
      );

      if (!isAuthenticated) {
        _enqueueOp(op);
        _status = _status.copyWith(
          state: CloudSyncState.error,
          pendingCount: _pendingQueue.length,
          lastError: 'Sign in required to sync trash state.',
        );
        await _persistState();
        _safeNotify();
        return false;
      }

      _isSyncing = true;
      _status = _status.copyWith(
        state: CloudSyncState.syncing,
        pendingCount: _pendingQueue.length,
        clearError: true,
      );
      _safeNotify();

      try {
        await _executeTrashSync(notebookId, isTrashed);
        _removePendingOps(
          notebookId,
          types: const <CloudPendingOpType>{CloudPendingOpType.trash},
        );
        _lastSyncedAt = _clock().toUtc();
        _status = CloudSyncStatus(
          state: _pendingQueue.isEmpty
              ? CloudSyncState.synced
              : CloudSyncState.queued,
          pendingCount: _pendingQueue.length,
          lastSyncedAt: _lastSyncedAt,
        );
        await _persistState();
        _safeNotify();
        return true;
      } catch (error) {
        _enqueueOp(op);
        _status = _status.copyWith(
          state: CloudSyncState.error,
          pendingCount: _pendingQueue.length,
          lastError: _redactSensitiveText(error.toString()),
        );
        await _persistState();
        _safeNotify();
        return false;
      } finally {
        _isSyncing = false;
      }
    });
  }

  Future<bool> deleteCloudNotebook(
    String notebookId, {
    Iterable<String> clipStoragePaths = const <String>[],
  }) {
    final normalizedPaths = clipStoragePaths
        .map(_normalizeStoragePath)
        .where((String p) => p.isNotEmpty)
        .toSet()
        .toList(growable: false);

    return _enqueueSerialized<bool>(() async {
      await _ensureInitialized();
      if (_disposed) {
        return false;
      }

      // A permanent delete supersedes pending publish/trash ops for this ID.
      _removePendingOps(notebookId);
      final op = CloudPendingOperation(
        type: CloudPendingOpType.delete,
        notebookId: notebookId,
        clipStoragePaths: normalizedPaths,
        enqueuedAt: _clock().toUtc(),
      );

      if (!isAuthenticated) {
        _enqueueOp(op);
        _status = _status.copyWith(
          state: CloudSyncState.error,
          pendingCount: _pendingQueue.length,
          lastError: 'Sign in required to delete cloud notebook.',
        );
        await _persistState();
        _safeNotify();
        return false;
      }

      _isSyncing = true;
      _status = _status.copyWith(
        state: CloudSyncState.syncing,
        pendingCount: _pendingQueue.length,
        clearError: true,
      );
      _safeNotify();

      try {
        await _executeDelete(notebookId, clipStoragePaths: normalizedPaths);
        _removePendingOps(notebookId);
        _lastSyncedAt = _clock().toUtc();
        _status = CloudSyncStatus(
          state: _pendingQueue.isEmpty
              ? CloudSyncState.synced
              : CloudSyncState.queued,
          pendingCount: _pendingQueue.length,
          lastSyncedAt: _lastSyncedAt,
        );
        await _persistState();
        _safeNotify();
        return true;
      } catch (error) {
        _enqueueOp(op);
        _status = _status.copyWith(
          state: CloudSyncState.error,
          pendingCount: _pendingQueue.length,
          lastError: _redactSensitiveText(error.toString()),
        );
        await _persistState();
        _safeNotify();
        return false;
      } finally {
        _isSyncing = false;
      }
    });
  }

  Future<bool> flushPendingQueue({
    Notebook? Function(String id)? notebookLookup,
    String? Function(String? folderId)? folderNameLookup,
  }) {
    return _enqueueSerialized<bool>(() async {
      await _ensureInitialized();
      if (_disposed) {
        return false;
      }
      if (_pendingQueue.isEmpty) {
        _status = _status.copyWith(
          state: CloudSyncState.idle,
          pendingCount: 0,
        );
        _safeNotify();
        return true;
      }
      if (!isAuthenticated) {
        _status = _status.copyWith(
          state: CloudSyncState.error,
          pendingCount: _pendingQueue.length,
          lastError: 'Sign in required to flush pending cloud sync.',
        );
        _safeNotify();
        return false;
      }

      _isSyncing = true;
      _status = _status.copyWith(
        state: CloudSyncState.syncing,
        pendingCount: _pendingQueue.length,
        clearError: true,
      );
      _safeNotify();

      final snapshot = List<CloudPendingOperation>.from(_pendingQueue);
      final remaining = <CloudPendingOperation>[];
      final failedNotebookIds = <String>{};
      String? lastErr;
      var anyCompleted = false;

      for (final op in snapshot) {
        if (failedNotebookIds.contains(op.notebookId)) {
          remaining.add(op);
          continue;
        }
        try {
          switch (op.type) {
            case CloudPendingOpType.publish:
              final lookedUp =
                  notebookLookup?.call(op.notebookId) ??
                  _notebookLookup?.call(op.notebookId);
              final nb = lookedUp ??
                  (op.notebookJson != null
                      ? Notebook.fromJson(op.notebookJson!)
                      : null);
              if (nb != null) {
                final resolvedFolder = _resolveFolderName(
                  nb,
                  explicitFolderName: op.folderName,
                  overrideResolver: folderNameLookup,
                );
                final hash = computeHashForNotebook(
                  nb,
                  folderName: resolvedFolder,
                );
                if (_lastPublishedHashes[nb.id] != hash) {
                  await _executePublish(
                    nb,
                    folderName: resolvedFolder,
                    contentHash: hash,
                  );
                }
              }
            case CloudPendingOpType.trash:
              await _executeTrashSync(op.notebookId, op.isTrashed ?? true);
            case CloudPendingOpType.delete:
              await _executeDelete(
                op.notebookId,
                clipStoragePaths: op.clipStoragePaths,
              );
          }
          anyCompleted = true;
        } catch (error) {
          failedNotebookIds.add(op.notebookId);
          remaining.add(op);
          lastErr = _redactSensitiveText(error.toString());
        }
      }

      _pendingQueue
        ..clear()
        ..addAll(remaining);
      _isSyncing = false;

      if (anyCompleted) {
        _lastSyncedAt = _clock().toUtc();
      }
      final allSucceeded = _pendingQueue.isEmpty;
      _status = CloudSyncStatus(
        state: allSucceeded ? CloudSyncState.synced : CloudSyncState.error,
        pendingCount: _pendingQueue.length,
        lastSyncedAt: _lastSyncedAt,
        lastError: allSucceeded ? null : (lastErr ?? 'Sync failed.'),
      );
      await _persistState();
      _safeNotify();
      return allSucceeded;
    });
  }

  Future<void> _executePublish(
    Notebook notebook, {
    required String? folderName,
    required String contentHash,
    bool force = false,
  }) async {
    final currentUserId = _userId;
    if (currentUserId == null || currentUserId.isEmpty) {
      throw _HttpApiException(401, 'Not signed in.');
    }

    final manifestEntries = buildCloudAudioManifestEntries(
      notebook,
      userId: currentUserId,
    );
    final noteById = <String, AudioNote>{
      for (final note in notebook.audioNotes) note.id: note,
    };

    // 1. Upload ONLY newly recorded audio clips not yet recorded in uploadedClipIds.
    for (final entry in manifestEntries) {
      if (!force && _uploadedClipIds.contains(entry.clipId)) {
        continue;
      }
      final note = noteById[entry.clipId];
      if (note == null) {
        continue;
      }
      final audioBytes = await _loadAudioClipBytes(note);
      if (audioBytes == null || audioBytes.isEmpty) {
        continue;
      }

      await _uploadStorageObject(
        bytes: audioBytes,
        storagePath: entry.storagePath,
        contentType: entry.mimeType,
        operation: 'audio clip upload',
        treatDuplicateConflictAsUploaded: true,
      );
      _uploadedClipIds.add(entry.clipId);
      await _persistState();
    }

    // 2. Generate placeholder HTML (NO embedded Base64 audio) and upload UTF-8 bytes
    //    to a content-versioned path so edits never hit TUS overwrite locks or CDN cache.
    final activeTokens = _activeThemeTokens;
    final html = await buildNotebookHtmlString(
      notebook,
      imageStorage: imageStorage,
      pdfStorage: pdfStorage,
      themeTokens: activeTokens,
      brightness:
          activeTokens != null ? brightnessForThemeTokens(activeTokens) : null,
      pdfPagePngRenderer: pdfPagePngRenderer,
      embedAudioAsPlaceholders: true,
    );
    final shortHash = contentHash.substring(0, math.min(12, contentHash.length));
    final primaryHtmlPath =
        '$currentUserId/notebooks/${notebook.id}/index-$shortHash.html';
    final htmlBytes = Uint8List.fromList(utf8.encode(html));
    var htmlPath = primaryHtmlPath;
    try {
      await _uploadStorageObject(
        bytes: htmlBytes,
        storagePath: htmlPath,
        contentType: 'text/html; charset=utf-8',
        operation: 'notebook HTML upload',
      );
    } on _HttpApiException catch (error) {
      if (error.statusCode != 409) {
        rethrow;
      }
      htmlPath =
          '$currentUserId/notebooks/${notebook.id}/index-$shortHash-${_clock().toUtc().millisecondsSinceEpoch}.html';
      await _uploadStorageObject(
        bytes: htmlBytes,
        storagePath: htmlPath,
        contentType: 'text/html; charset=utf-8',
        operation: 'notebook HTML upload',
      );
    }

    // 3. Upsert metadata row in public.noteflow_cloud_notebooks.
    final trimmedTitle = notebook.title.trim();
    final upsertUri = Uri.parse(
      '$_supabaseUrl/rest/v1/$kCloudNotebooksTable?on_conflict=user_id,notebook_id',
    );
    final rowPayload = <String, dynamic>{
      'user_id': currentUserId,
      'notebook_id': notebook.id,
      'title': trimmedTitle.isEmpty ? 'Untitled Notebook' : trimmedTitle,
      'folder_name': folderName,
      'page_count': notebook.pages.length,
      'audio_count': manifestEntries.length,
      'content_hash': contentHash,
      'html_path': htmlPath,
      'audio_manifest':
          manifestEntries.map((CloudAudioManifestEntry e) => e.toJson()).toList(),
      'is_trashed': notebook.isTrashed,
      'updated_at': notebook.updatedAt.toUtc().toIso8601String(),
    };
    final encodedRow = jsonEncode(rowPayload);
    var upsertResponse = await _sendAuthorized(
      (String token, http.Client client, Map<String, String> retryHeaders) =>
          client.post(
        upsertUri,
        headers: _buildAuthHeaders(
          token,
          extra: <String, String>{
            ...retryHeaders,
            'Content-Type': 'application/json',
            'Prefer': 'resolution=merge-duplicates,return=representation',
          },
        ),
        body: encodedRow,
      ),
    );
    if (upsertResponse.statusCode == 409) {
      final patchUri = Uri.parse(
        '$_supabaseUrl/rest/v1/$kCloudNotebooksTable'
        '?user_id=eq.${Uri.encodeQueryComponent(currentUserId)}'
        '&notebook_id=eq.${Uri.encodeQueryComponent(notebook.id)}',
      );
      upsertResponse = await _sendAuthorized(
        (String token, http.Client client, Map<String, String> retryHeaders) =>
            client.patch(
          patchUri,
          headers: _buildAuthHeaders(
            token,
            extra: <String, String>{
              ...retryHeaders,
              'Content-Type': 'application/json',
              'Prefer': 'return=representation',
            },
          ),
          body: encodedRow,
        ),
      );
    }
    _ensureSuccessStatus(upsertResponse, 'metadata upsert');

    final hadPreviousHash = _lastPublishedHashes.containsKey(notebook.id);
    final previousHtmlPath = _publishedHtmlPaths[notebook.id];
    _lastPublishedHashes[notebook.id] = contentHash;
    _publishedHtmlPaths[notebook.id] = htmlPath;
    _publishedClipsByNotebook[notebook.id] = <_TrackedClipRecord>[
      for (final e in manifestEntries)
        _TrackedClipRecord(clipId: e.clipId, storagePath: e.storagePath),
    ];

    // Best-effort cleanup of previous HTML object only AFTER metadata points to htmlPath.
    final legacyHtmlPath = '$currentUserId/notebooks/${notebook.id}/index.html';
    final oldHtmlPath =
        previousHtmlPath ?? (hadPreviousHash ? legacyHtmlPath : null);
    if (oldHtmlPath != null &&
        oldHtmlPath.isNotEmpty &&
        oldHtmlPath != htmlPath) {
      await _deleteStorageObjectBestEffort(oldHtmlPath);
    }
  }

  Future<void> _executeTrashSync(String notebookId, bool isTrashed) async {
    final currentUserId = _userId;
    if (currentUserId == null || currentUserId.isEmpty) {
      throw _HttpApiException(401, 'Not signed in.');
    }
    final patchUri = Uri.parse(
      '$_supabaseUrl/rest/v1/$kCloudNotebooksTable'
      '?user_id=eq.${Uri.encodeQueryComponent(currentUserId)}'
      '&notebook_id=eq.${Uri.encodeQueryComponent(notebookId)}',
    );
    final response = await _sendAuthorized(
      (String token, http.Client client, Map<String, String> retryHeaders) =>
          client.patch(
        patchUri,
        headers: _buildAuthHeaders(
          token,
          extra: <String, String>{
            ...retryHeaders,
            'Content-Type': 'application/json',
            'Prefer': 'return=minimal',
          },
        ),
        body: jsonEncode(<String, dynamic>{
          'is_trashed': isTrashed,
          'updated_at': _clock().toUtc().toIso8601String(),
        }),
      ),
    );
    _ensureSuccessStatus(response, 'trash state update');
  }

  Future<void> _executeDelete(
    String notebookId, {
    required List<String> clipStoragePaths,
  }) async {
    final currentUserId = _userId;
    if (currentUserId == null || currentUserId.isEmpty) {
      throw _HttpApiException(401, 'Not signed in.');
    }

    final trackedRecords =
        _publishedClipsByNotebook[notebookId] ?? const <_TrackedClipRecord>[];
    final trackedHtmlPath = _publishedHtmlPaths[notebookId];
    final pathsToDelete = <String>{
      if (trackedHtmlPath != null && trackedHtmlPath.isNotEmpty)
        _normalizeStoragePath(trackedHtmlPath)
      else
        '$currentUserId/notebooks/$notebookId/index.html',
      if (clipStoragePaths.isNotEmpty)
        ...clipStoragePaths
      else
        for (final r in trackedRecords) _normalizeStoragePath(r.storagePath),
    };

    // Do not delete audio objects still referenced by another published notebook.
    final otherNotebookPaths = <String>{
      for (final entry in _publishedClipsByNotebook.entries)
        if (entry.key != notebookId)
          for (final rec in entry.value) _normalizeStoragePath(rec.storagePath),
    };

    for (final path in pathsToDelete) {
      if (path.isEmpty || otherNotebookPaths.contains(path)) {
        continue;
      }
      final delObjUri = _storageObjectUri(path);
      final res = await _sendAuthorized(
        (String token, http.Client client, Map<String, String> retryHeaders) =>
            client.delete(
          delObjUri,
          headers: _buildAuthHeaders(token, extra: retryHeaders),
        ),
      );
      if (res.statusCode != 404) {
        _ensureSuccessStatus(res, 'storage object delete');
      }
    }

    final delRowUri = Uri.parse(
      '$_supabaseUrl/rest/v1/$kCloudNotebooksTable'
      '?user_id=eq.${Uri.encodeQueryComponent(currentUserId)}'
      '&notebook_id=eq.${Uri.encodeQueryComponent(notebookId)}',
    );
    final rowRes = await _sendAuthorized(
      (String token, http.Client client, Map<String, String> retryHeaders) =>
          client.delete(
        delRowUri,
        headers: _buildAuthHeaders(
          token,
          extra: <String, String>{
            ...retryHeaders,
            'Prefer': 'return=minimal',
          },
        ),
      ),
    );
    if (rowRes.statusCode != 404) {
      _ensureSuccessStatus(rowRes, 'cloud metadata delete');
    }

    _lastPublishedHashes.remove(notebookId);
    _publishedHtmlPaths.remove(notebookId);
    final clipIdsToClean = <String>{
      for (final rec in trackedRecords) rec.clipId,
      for (final p in clipStoragePaths)
        if (_extractClipIdFromStoragePath(p) case final String id) id,
    };
    _publishedClipsByNotebook.remove(notebookId);

    final stillReferencedClipIds = <String>{
      for (final recs in _publishedClipsByNotebook.values)
        for (final r in recs) r.clipId,
    };
    for (final clipId in clipIdsToClean) {
      if (!stillReferencedClipIds.contains(clipId)) {
        _uploadedClipIds.remove(clipId);
      }
    }
  }

  Future<Uint8List?> _loadAudioClipBytes(AudioNote note) async {
    final customReader = _audioBytesReader;
    if (customReader != null) {
      try {
        final bytes = await customReader(note);
        if (bytes != null && bytes.isNotEmpty) {
          return bytes;
        }
      } catch (_) {
        // Fall through to storage lookup.
      }
    }
    final storage = _audioStorage;
    if (storage != null) {
      try {
        final bytes = await storage.loadAudioBytes(note.id);
        if (bytes != null && bytes.isNotEmpty) {
          return bytes;
        }
      } on MissingPluginException {
        // Ignore unmounted path_provider in unit tests.
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  Future<Uint8List?> readLocalClipFile(String path) => _fileBytesReader(path);

  Future<void> _uploadStorageObject({
    required Uint8List bytes,
    required String storagePath,
    required String contentType,
    required String operation,
    bool treatDuplicateConflictAsUploaded = false,
  }) async {
    final sizeLabel = _formatBytesInMb(bytes.length);
    if (bytes.length > kCloudSupabaseFreeMaxObjectBytes) {
      throw _HttpApiException(
        413,
        '$operation ($sizeLabel) exceeds Supabase Free tier\'s 50 MB per-object limit. '
        'Reduce PDF pages/images or split the notebook before publishing.',
      );
    }

    try {
      if (bytes.length > kCloudStandardUploadMaxBytes) {
        try {
          await _uploadViaTus(
            bytes: bytes,
            storagePath: storagePath,
            contentType: contentType,
            operation: operation,
          );
        } on _HttpApiException catch (tusError) {
          if (tusError.statusCode == 409 &&
              bytes.length <= kCloudStandardFallbackMaxBytes) {
            await _uploadViaStandardEndpoint(
              bytes: bytes,
              storagePath: storagePath,
              contentType: contentType,
              treatDuplicateConflictAsUploaded:
                  treatDuplicateConflictAsUploaded,
              preferPut: true,
              forceFreshConnection: true,
            );
          } else {
            rethrow;
          }
        }
      } else {
        await _uploadViaStandardEndpoint(
          bytes: bytes,
          storagePath: storagePath,
          contentType: contentType,
          treatDuplicateConflictAsUploaded: treatDuplicateConflictAsUploaded,
        );
      }
    } on _HttpApiException catch (error) {
      if (error.message.contains(sizeLabel)) {
        rethrow;
      }
      final limitHint = error.statusCode == 413 &&
              !error.message.toLowerCase().contains('50 mb')
          ? " — exceeds Supabase Free tier's 50 MB per-object limit."
          : '';
      final stageTag = error.stage != null ? ' [${error.stage}]' : '';
      throw _HttpApiException(
        error.statusCode,
        _redactSensitiveText(
          '$operation ($sizeLabel)$stageTag failed: ${error.message}$limitHint',
        ),
        stage: error.stage,
      );
    } catch (error) {
      final fallbackStage = bytes.length > kCloudStandardUploadMaxBytes
          ? 'TUS upload'
          : 'storage upload';
      throw _HttpApiException(
        0,
        _redactSensitiveText(
          '$operation ($sizeLabel) [$fallbackStage] failed: $error',
        ),
        stage: fallbackStage,
      );
    }
  }

  static bool _isDuplicateStorageConflict(http.Response response) {
    final body = response.body.trim().toLowerCase();
    if (body.isEmpty) {
      return true;
    }
    return body.contains('duplicate') ||
        body.contains('keyalreadyexists') ||
        body.contains('already exists');
  }

  Future<void> _uploadViaStandardEndpoint({
    required Uint8List bytes,
    required String storagePath,
    required String contentType,
    bool treatDuplicateConflictAsUploaded = false,
    bool preferPut = false,
    bool forceFreshConnection = false,
  }) async {
    final uploadUri = _storageObjectUri(storagePath);
    Future<http.Response> sendUpload({required bool usePut}) {
      return _sendAuthorized(
        (String token, http.Client client, Map<String, String> retryHeaders) {
          final headers = _buildAuthHeaders(
            token,
            extra: <String, String>{
              ...retryHeaders,
              'Content-Type': contentType,
              'x-upsert': 'true',
            },
          );
          return usePut
              ? client.put(uploadUri, headers: headers, body: bytes)
              : client.post(uploadUri, headers: headers, body: bytes);
        },
        timeout: uploadTimeout,
        forceFreshConnection: forceFreshConnection,
      );
    }

    var usePut = preferPut;
    var response = await sendUpload(usePut: usePut);
    if (usePut && (response.statusCode == 404 || response.statusCode == 405)) {
      usePut = false;
      response = await sendUpload(usePut: false);
    }
    if (response.statusCode == 409) {
      if (treatDuplicateConflictAsUploaded &&
          _isDuplicateStorageConflict(response)) {
        return;
      }
      await _deleteStorageObjectBestEffort(storagePath);
      response = await sendUpload(usePut: usePut);
      if (response.statusCode == 409 &&
          treatDuplicateConflictAsUploaded &&
          _isDuplicateStorageConflict(response)) {
        return;
      }
    }
    _ensureSuccessApiStatus(response, stage: 'storage upload');
  }

  Future<void> _uploadViaTus({
    required Uint8List bytes,
    required String storagePath,
    required String contentType,
    required String operation,
  }) async {
    final normalizedPath = _normalizeStoragePath(storagePath);
    final createUri = _tusResumableBaseUri();
    final metadataHeader = _encodeTusMetadata(<String, String>{
      'bucketName': kCloudReaderBucket,
      'objectName': normalizedPath,
      'contentType': contentType,
      'cacheControl': '3600',
    });

    var activeStage = 'TUS init';
    try {
      for (var recreateAttempt = 0; recreateAttempt < 2; recreateAttempt++) {
        activeStage = 'TUS init';
        final createResponse = await _sendAuthorized(
          (String token, http.Client client, Map<String, String> retryHeaders) =>
              client.post(
            createUri,
            headers: _buildAuthHeaders(
              token,
              extra: <String, String>{
                ...retryHeaders,
                'Tus-Resumable': '1.0.0',
                'x-upsert': 'true',
                'Upload-Length': '${bytes.length}',
                'Upload-Metadata': metadataHeader,
              },
            ),
          ),
          timeout: uploadTimeout,
        );

        if (createResponse.statusCode == 409 && recreateAttempt == 0) {
          final staleLocation = createResponse.headers['location']?.trim();
          if (staleLocation != null && staleLocation.isNotEmpty) {
            final staleUri = _tryResolveTusUploadUri(createUri, staleLocation);
            if (staleUri != null) {
              await _terminateTusUploadBestEffort(staleUri);
            }
          }
          await _deleteStorageObjectBestEffort(normalizedPath);
          continue;
        }

        _ensureSuccessApiStatus(createResponse, stage: 'TUS init');

        final rawLocation = createResponse.headers['location']?.trim();
        if (rawLocation == null || rawLocation.isEmpty) {
          throw _HttpApiException(
            createResponse.statusCode,
            'TUS upload session did not return a Location header.',
            stage: 'TUS init',
          );
        }
        final chunkUri = _resolveTusUploadUri(createUri, rawLocation);

        var offset = 0;
        var conflictResyncCount = 0;
        var shouldRecreate = false;
        while (offset < bytes.length) {
          activeStage = 'TUS patch';
          final end = math.min(offset + kCloudTusChunkSizeBytes, bytes.length);
          final chunkView = Uint8List.sublistView(bytes, offset, end);
          final currentOffset = offset;

          final patchResponse = await _sendAuthorized(
            (String token, http.Client client, Map<String, String> retryHeaders) =>
                client.patch(
              chunkUri,
              headers: _buildAuthHeaders(
                token,
                extra: <String, String>{
                  ...retryHeaders,
                  'Tus-Resumable': '1.0.0',
                  'Content-Type': 'application/offset+octet-stream',
                  'Upload-Offset': '$currentOffset',
                },
              ),
              body: chunkView,
            ),
            timeout: uploadTimeout,
          );

          if (patchResponse.statusCode == 409) {
            if (conflictResyncCount < 2) {
              conflictResyncCount++;
              final serverOffset = await _probeTusServerOffset(chunkUri);
              if (serverOffset != null &&
                  serverOffset >= 0 &&
                  serverOffset <= bytes.length &&
                  serverOffset != offset) {
                offset = serverOffset;
                continue;
              }
            }
            if (recreateAttempt == 0) {
              await _terminateTusUploadBestEffort(chunkUri);
              await _deleteStorageObjectBestEffort(normalizedPath);
              shouldRecreate = true;
              break;
            }
          }

          _ensureSuccessApiStatus(patchResponse, stage: 'TUS patch');

          final returnedOffsetRaw =
              patchResponse.headers['upload-offset']?.trim();
          final returnedOffset =
              returnedOffsetRaw != null ? int.tryParse(returnedOffsetRaw) : null;
          if (returnedOffset != null &&
              returnedOffset > offset &&
              returnedOffset <= bytes.length) {
            offset = returnedOffset;
          } else {
            offset = end;
          }
          conflictResyncCount = 0;
        }

        if (!shouldRecreate) {
          return;
        }
      }
    } on _HttpApiException {
      rethrow;
    } catch (error) {
      throw _HttpApiException(0, error.toString(), stage: activeStage);
    }
  }

  Future<void> _deleteStorageObjectBestEffort(String storagePath) async {
    try {
      final delObjUri = _storageObjectUri(storagePath);
      await _sendAuthorized(
        (String token, http.Client client, Map<String, String> retryHeaders) =>
            client.delete(
          delObjUri,
          headers: _buildAuthHeaders(token, extra: retryHeaders),
        ),
        allowRetry: false,
      );
    } catch (_) {
      // Strictly best-effort: never abort upload/publish on cleanup errors.
    }
  }

  Future<void> _terminateTusUploadBestEffort(Uri uploadUri) async {
    try {
      await _sendAuthorized(
        (String token, http.Client client, Map<String, String> retryHeaders) =>
            client.delete(
          uploadUri,
          headers: _buildAuthHeaders(
            token,
            extra: <String, String>{
              ...retryHeaders,
              'Tus-Resumable': '1.0.0',
            },
          ),
        ),
        allowRetry: false,
      );
    } catch (_) {
      // Strictly best-effort: ignore 400/404/405/409/410/412 or network errors.
    }
  }

  Uri? _tryResolveTusUploadUri(Uri createUri, String locationHeader) {
    try {
      return _resolveTusUploadUri(createUri, locationHeader);
    } on _HttpApiException {
      return null;
    }
  }

  Future<int?> _probeTusServerOffset(Uri uploadUri) async {
    final headResponse = await _sendAuthorized(
      (String token, http.Client client, Map<String, String> retryHeaders) =>
          client.head(
        uploadUri,
        headers: _buildAuthHeaders(
          token,
          extra: <String, String>{
            ...retryHeaders,
            'Tus-Resumable': '1.0.0',
          },
        ),
      ),
      timeout: uploadTimeout,
    );
    if (headResponse.statusCode < 200 || headResponse.statusCode >= 300) {
      return null;
    }
    final raw = headResponse.headers['upload-offset']?.trim();
    return raw == null ? null : int.tryParse(raw);
  }

  static String _formatBytesInMb(int byteLength) {
    final mb = byteLength / (1024 * 1024);
    return mb >= 1.0
        ? '${mb.toStringAsFixed(1)} MB'
        : '${mb.toStringAsFixed(2)} MB';
  }

  static String _encodeTusMetadata(Map<String, String> values) {
    return values.entries
        .map(
          (MapEntry<String, String> entry) =>
              '${entry.key} ${base64Encode(utf8.encode(entry.value))}',
        )
        .join(',');
  }

  Uri _tusResumableBaseUri() {
    final base = Uri.parse(_supabaseUrl);
    final hostLower = base.host.toLowerCase();
    final directMatch =
        RegExp(r'^([a-z0-9-]+)\.supabase\.co$').firstMatch(hostLower);
    final targetHost = directMatch != null
        ? '${directMatch.group(1)}.storage.supabase.co'
        : base.host;
    final cleanBasePath = base.path.replaceAll(RegExp(r'/+$'), '');
    return base.replace(
      host: targetHost,
      path: '$cleanBasePath/storage/v1/upload/resumable',
      query: null,
      fragment: null,
    );
  }

  Uri _resolveTusUploadUri(Uri createUri, String locationHeader) {
    final resolved = locationHeader.contains('://') ||
            locationHeader.startsWith('/')
        ? createUri.resolve(locationHeader)
        : Uri.parse('${createUri.toString().replaceAll(RegExp(r'/+$'), '')}/$locationHeader');
    final allowedHosts = <String>{
      createUri.host.toLowerCase(),
      Uri.parse(_supabaseUrl).host.toLowerCase(),
    };
    if (!allowedHosts.contains(resolved.host.toLowerCase()) ||
        resolved.scheme.toLowerCase() != createUri.scheme.toLowerCase()) {
      throw _HttpApiException(
        0,
        'Rejected untrusted TUS Location host: ${resolved.host}',
        stage: 'TUS init',
      );
    }
    return resolved;
  }

  void _ensureSuccessApiStatus(http.Response response, {String? stage}) {
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return;
    }
    final decoded = _tryDecodeJsonMap(response.body);
    throw _HttpApiException(
      response.statusCode,
      _extractApiErrorMessage(
        decoded,
        response.statusCode,
        response.reasonPhrase,
        rawBody: response.body,
      ),
      stage: stage,
    );
  }

  Uri _storageObjectUri(String objectPath) {
    final normalized = _normalizeStoragePath(objectPath);
    final encodedSegments =
        normalized.split('/').map(Uri.encodeComponent).join('/');
    return Uri.parse(
      '$_supabaseUrl/storage/v1/object/$kCloudReaderBucket/$encodedSegments',
    );
  }

  static String _normalizeStoragePath(String rawPath) {
    var cleaned = rawPath.trim().replaceFirst(RegExp(r'^/+'), '');
    if (cleaned.startsWith('$kCloudReaderBucket/')) {
      cleaned = cleaned.substring('$kCloudReaderBucket/'.length);
    }
    return cleaned;
  }

  static String? _extractClipIdFromStoragePath(String rawPath) {
    final normalized = _normalizeStoragePath(rawPath);
    if (normalized.isEmpty) {
      return null;
    }
    final fileName = normalized.split('/').last;
    if (fileName.isEmpty) {
      return null;
    }
    final dotIdx = fileName.lastIndexOf('.');
    return dotIdx > 0 ? fileName.substring(0, dotIdx) : fileName;
  }

  void _enqueueOp(CloudPendingOperation op) {
    _pendingQueue.removeWhere(
      (CloudPendingOperation existing) =>
          existing.notebookId == op.notebookId && existing.type == op.type,
    );
    _pendingQueue.add(op);
  }

  void _removePendingOps(
    String notebookId, {
    Set<CloudPendingOpType>? types,
  }) {
    _pendingQueue.removeWhere(
      (CloudPendingOperation op) =>
          op.notebookId == notebookId &&
          (types == null || types.contains(op.type)),
    );
  }

  void _ensureSuccessStatus(http.Response response, String operation) {
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return;
    }
    final decoded = _tryDecodeJsonMap(response.body);
    throw _HttpApiException(
      response.statusCode,
      '$operation failed: ${_extractApiErrorMessage(decoded, response.statusCode, response.reasonPhrase, rawBody: response.body)}',
    );
  }

  Map<String, dynamic>? _tryDecodeJsonMap(String body) {
    final trimmed = body.trim();
    if (!trimmed.startsWith('{')) {
      return null;
    }
    try {
      final decoded = jsonDecode(trimmed);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  String _extractApiErrorMessage(
    Map<String, dynamic>? payload,
    int statusCode,
    String? reasonPhrase, {
    String? rawBody,
  }) {
    final dynamic rawError = payload?['error'];
    final parts = <String>[];
    void addPart(Object? value) {
      if (value == null) {
        return;
      }
      final trimmed = value.toString().trim();
      if (trimmed.isNotEmpty && !parts.contains(trimmed)) {
        parts.add(trimmed);
      }
    }

    addPart(payload?['msg']);
    addPart(payload?['message']);
    addPart(payload?['error_description']);
    if (rawError is String) {
      addPart(rawError);
    } else if (rawError is Map<String, dynamic>) {
      addPart(rawError['message']);
    }
    addPart(payload?['code']);
    addPart(payload?['statusCode']);

    var snippet = parts.isNotEmpty
        ? parts.join(' - ')
        : (rawBody ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
    snippet = _redactSensitiveText(snippet);
    if (snippet.length > 200) {
      snippet = '${snippet.substring(0, 197)}...';
    }

    final statusLabel = (reasonPhrase != null && reasonPhrase.isNotEmpty)
        ? 'HTTP $statusCode ($reasonPhrase)'
        : 'HTTP $statusCode';
    if (snippet.isEmpty || snippet == statusLabel) {
      return statusLabel;
    }
    return '$statusLabel: $snippet';
  }

  String _redactSensitiveText(String input) {
    var safe = input;
    safe = safe.replaceAll(
      RegExp(r'Bearer\s+[A-Za-z0-9._-]+', caseSensitive: false),
      'Bearer [REDACTED]',
    );
    safe = safe.replaceAll(
      RegExp(r'eyJ[A-Za-z0-9_-]+\.eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+'),
      '[REDACTED_JWT]',
    );
    safe = safe.replaceAll(
      RegExp(r'sb_secret_[A-Za-z0-9_-]+'),
      '[REDACTED_SECRET]',
    );
    safe = safe.replaceAll(
      RegExp(
        r'"(access_token|refresh_token|password)"\s*:\s*"[^"]*"',
        caseSensitive: false,
      ),
      '"\$1":"[REDACTED]"',
    );
    if (_accessToken != null && _accessToken!.isNotEmpty) {
      safe = safe.replaceAll(_accessToken!, '[REDACTED]');
    }
    if (_refreshToken != null && _refreshToken!.isNotEmpty) {
      safe = safe.replaceAll(_refreshToken!, '[REDACTED]');
    }
    return safe;
  }

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    if (_ownsClient) {
      _client.close();
    }
    super.dispose();
  }
}
