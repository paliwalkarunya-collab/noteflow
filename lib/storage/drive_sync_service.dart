import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../core/theme/app_theme_tokens.dart';
import '../core/theme/paper_color_resolver.dart';
import '../features/editor/export/pdf_export_service.dart';
import '../models/models.dart';
import 'image_storage.dart';
import 'notebook_backup.dart';
import 'pdf_storage.dart';

const String kGoogleAppsScriptBridgeTemplate = r'''
// NoteFlow Google Drive Sync Bridge (Deploy -> Web App, Anyone can access)
var SYNC_SECRET = 'REPLACE_WITH_YOUR_SECRET';
var DEFAULT_FOLDER_ID = ''; // Optional Google Drive Folder ID

function doPost(e) {
  try {
    var payload = JSON.parse(e.postData.contents);
    if (SYNC_SECRET && payload.secret !== SYNC_SECRET) {
      return jsonOut({ ok: false, error: 'unauthorized' });
    }
    var folderId = payload.folderId || DEFAULT_FOLDER_ID;
    var folder = folderId ? DriveApp.getFolderById(folderId) : DriveApp.getRootFolder();
    if (payload.jsonContent && payload.jsonFileName) {
      upsertFile(folder, payload.jsonFileName, payload.jsonContent, 'application/json');
    }
    if (payload.pdfBase64 && payload.pdfFileName) {
      var pdfBytes = Utilities.base64Decode(payload.pdfBase64);
      var blob = Utilities.newBlob(pdfBytes, 'application/pdf', payload.pdfFileName);
      upsertBlob(folder, payload.pdfFileName, blob);
    }
    return jsonOut({ ok: true, notebookId: payload.notebookId });
  } catch (err) {
    return jsonOut({ ok: false, error: String(err) });
  }
}
function upsertFile(folder, name, text, mime) {
  var files = folder.getFilesByName(name);
  if (files.hasNext()) { files.next().setContent(text); }
  else { folder.createFile(name, text, mime); }
}
function upsertBlob(folder, name, blob) {
  var files = folder.getFilesByName(name);
  if (files.hasNext()) { files.next().setTrashed(true); }
  folder.createFile(blob);
}
function jsonOut(obj) {
  return ContentService.createTextOutput(JSON.stringify(obj))
    .setMimeType(ContentService.MimeType.JSON);
}
''';

enum DriveSyncState { idle, queued, syncing, synced, error }

@immutable
class DriveSyncStatus {
  const DriveSyncStatus({
    this.state = DriveSyncState.idle,
    this.pendingCount = 0,
    this.lastSyncedAt,
    this.lastError,
  });

  final DriveSyncState state;
  final int pendingCount;
  final DateTime? lastSyncedAt;
  final String? lastError;

  DriveSyncStatus copyWith({
    DriveSyncState? state,
    int? pendingCount,
    DateTime? lastSyncedAt,
    String? lastError,
    bool clearError = false,
  }) {
    return DriveSyncStatus(
      state: state ?? this.state,
      pendingCount: pendingCount ?? this.pendingCount,
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
      lastError: clearError ? null : (lastError ?? this.lastError),
    );
  }
}

class DriveSyncService extends ChangeNotifier {
  DriveSyncService({
    http.Client? client,
    this.imageStorage,
    this.pdfStorage,
    this.themeTokensProvider,
    bool ownsClient = false,
  })  : _client = client ?? http.Client(),
        _ownsClient = ownsClient || client == null;

  final http.Client _client;
  final bool _ownsClient;
  final ImageStorage? imageStorage;
  final PdfStorage? pdfStorage;
  final AppThemeTokens Function()? themeTokensProvider;

  final Set<String> _pendingIds = <String>{};
  final Map<String, int> _retryAttempts = <String, int>{};
  Timer? _debounceTimer;
  Timer? _retryTimer;
  Duration _lastDebounce = const Duration(seconds: 6);
  bool Function()? _lastIsBusy;
  AppSettings Function()? _lastSettingsProvider;
  Notebook? Function(String id)? _lastNotebookLookup;
  bool _isSyncing = false;
  bool _disposed = false;

  DriveSyncStatus _status = const DriveSyncStatus();
  DriveSyncStatus get status => _status;
  Set<String> get pendingNotebookIds => Set<String>.unmodifiable(_pendingIds);

  static bool isConfigured(AppSettings settings) {
    if (!settings.driveSyncEnabled) {
      return false;
    }
    switch (settings.driveSyncMode) {
      case DriveSyncMode.appsScriptBridge:
        final url = settings.driveAppsScriptUrl?.trim() ?? '';
        return url.startsWith('http://') || url.startsWith('https://');
      case DriveSyncMode.oauthBearer:
        final token = settings.driveOAuthToken?.trim() ?? '';
        return token.isNotEmpty;
    }
  }

  void _scheduleDebounce() {
    _debounceTimer?.cancel();
    _debounceTimer = Timer(_lastDebounce, () {
      if (_disposed) {
        return;
      }
      if (_lastIsBusy?.call() == true) {
        _scheduleDebounce();
        return;
      }
      final settingsProvider = _lastSettingsProvider;
      final notebookLookup = _lastNotebookLookup;
      if (settingsProvider == null || notebookLookup == null) {
        return;
      }
      unawaited(
        flushQueue(
          settings: settingsProvider(),
          notebookLookup: notebookLookup,
        ),
      );
    });
  }

  /// Pushes back any queued auto-sync while the user is actively writing.
  void deferPendingSync() {
    if (_disposed || _pendingIds.isEmpty || _debounceTimer == null) {
      return;
    }
    _scheduleDebounce();
  }

  void queueNotebookSync(
    String notebookId, {
    required AppSettings Function() settingsProvider,
    required Notebook? Function(String id) notebookLookup,
    Duration debounce = const Duration(seconds: 6),
    bool Function()? isBusy,
  }) {
    final settings = settingsProvider();
    if (!isConfigured(settings)) {
      return;
    }
    _lastDebounce = debounce;
    _lastIsBusy = isBusy;
    _lastSettingsProvider = settingsProvider;
    _lastNotebookLookup = notebookLookup;
    _pendingIds.add(notebookId);
    _status = _status.copyWith(
      state: _isSyncing ? DriveSyncState.syncing : DriveSyncState.queued,
      pendingCount: _pendingIds.length,
      clearError: true,
    );
    _safeNotify();
    _scheduleDebounce();
  }

  Future<bool> syncNow({
    required AppSettings settings,
    required List<Notebook> notebooks,
  }) async {
    for (final nb in notebooks) {
      _pendingIds.add(nb.id);
    }
    final byId = <String, Notebook>{for (final nb in notebooks) nb.id: nb};
    return flushQueue(
      settings: settings,
      notebookLookup: (String id) => byId[id],
    );
  }

  Future<bool> flushQueue({
    required AppSettings settings,
    required Notebook? Function(String id) notebookLookup,
    Duration? retryDelay = const Duration(seconds: 15),
  }) async {
    if (_disposed || _isSyncing || !isConfigured(settings)) {
      return false;
    }
    if (_pendingIds.isEmpty) {
      _status = _status.copyWith(
        state: DriveSyncState.idle,
        pendingCount: 0,
      );
      _safeNotify();
      return true;
    }

    _debounceTimer?.cancel();
    _retryTimer?.cancel();
    _isSyncing = true;
    _status = _status.copyWith(
      state: DriveSyncState.syncing,
      pendingCount: _pendingIds.length,
      clearError: true,
    );
    _safeNotify();

    var allSucceeded = true;
    String? lastErr;
    final snapshotIds = _pendingIds.toList();

    for (final notebookId in snapshotIds) {
      final notebook = notebookLookup(notebookId);
      if (notebook == null) {
        _pendingIds.remove(notebookId);
        _retryAttempts.remove(notebookId);
        continue;
      }
      try {
        await uploadNotebook(notebook, settings: settings);
        _pendingIds.remove(notebookId);
        _retryAttempts.remove(notebookId);
      } catch (e) {
        allSucceeded = false;
        lastErr = e.toString();
        _retryAttempts[notebookId] = (_retryAttempts[notebookId] ?? 0) + 1;
      }
    }

    _isSyncing = false;
    if (allSucceeded && _pendingIds.isEmpty) {
      _status = DriveSyncStatus(
        state: DriveSyncState.synced,
        pendingCount: 0,
        lastSyncedAt: DateTime.now(),
      );
    } else {
      _status = DriveSyncStatus(
        state: DriveSyncState.error,
        pendingCount: _pendingIds.length,
        lastSyncedAt: _status.lastSyncedAt,
        lastError: lastErr ?? 'Sync failed',
      );
      if (retryDelay != null && !_disposed) {
        _retryTimer = Timer(retryDelay, () {
          if (!_disposed && _pendingIds.isNotEmpty) {
            unawaited(
              flushQueue(
                settings: settings,
                notebookLookup: notebookLookup,
                retryDelay: null,
              ),
            );
          }
        });
      }
    }
    _safeNotify();
    return allSucceeded;
  }

  Future<void> uploadNotebook(
    Notebook notebook, {
    required AppSettings settings,
    AppThemeTokens? themeTokens,
    Brightness? brightness,
  }) async {
    final includeJson = settings.driveIncludeJsonBackup;
    final jsonContent = includeJson ? encodeNotebookBackup(notebook) : null;
    final jsonFileName = includeJson ? _buildJsonFileName(notebook.title) : null;
    final effectiveTokens = themeTokens ??
        themeTokensProvider?.call() ??
        AppThemeTokens.fromMode(
          settings.themeMode,
          oledTrueBlack: settings.oledTrueBlack,
        );
    final effectiveBrightness =
        brightness ?? brightnessForThemeTokens(effectiveTokens);
    final pdfBytes = await buildNotebookPdfBytes(
      notebook,
      imageStorage: imageStorage,
      pdfStorage: pdfStorage,
      brightness: effectiveBrightness,
      themeTokens: effectiveTokens,
    );
    final pdfFileName = buildPdfExportFileName(notebook.title);

    switch (settings.driveSyncMode) {
      case DriveSyncMode.appsScriptBridge:
        await _uploadViaAppsScript(
          notebook: notebook,
          settings: settings,
          jsonFileName: jsonFileName,
          jsonContent: jsonContent,
          pdfFileName: pdfFileName,
          pdfBytes: pdfBytes,
        );
      case DriveSyncMode.oauthBearer:
        await _uploadViaOAuth(
          settings: settings,
          jsonFileName: jsonFileName,
          jsonContent: jsonContent,
          pdfFileName: pdfFileName,
          pdfBytes: pdfBytes,
        );
    }
  }

  Future<void> _uploadViaAppsScript({
    required Notebook notebook,
    required AppSettings settings,
    String? jsonFileName,
    String? jsonContent,
    required String pdfFileName,
    required Uint8List pdfBytes,
  }) async {
    final rawUrl = settings.driveAppsScriptUrl?.trim() ?? '';
    final uri = Uri.parse(rawUrl);
    final body = jsonEncode(<String, dynamic>{
      'secret': settings.driveAppsScriptSecret?.trim() ?? '',
      'folderId': settings.driveFolderId?.trim() ?? '',
      'notebookId': notebook.id,
      'title': notebook.title,
      if (jsonFileName != null && jsonContent != null) ...<String, dynamic>{
        'jsonFileName': jsonFileName,
        'jsonContent': jsonContent,
      },
      'pdfFileName': pdfFileName,
      'pdfBase64': base64Encode(pdfBytes),
    });

    final response = await _client.post(
      uri,
      headers: const <String, String>{
        'Content-Type': 'application/json',
      },
      body: body,
    );
    if (response.statusCode < 200 || response.statusCode >= 400) {
      throw StateError(
        'Apps Script upload failed (HTTP ${response.statusCode})',
      );
    }
    if (response.body.trim().startsWith('{')) {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic> && decoded['ok'] == false) {
        throw StateError('Apps Script rejected sync: ${decoded['error']}');
      }
    }
  }

  Future<void> _uploadViaOAuth({
    required AppSettings settings,
    String? jsonFileName,
    String? jsonContent,
    required String pdfFileName,
    required Uint8List pdfBytes,
  }) async {
    final token = settings.driveOAuthToken?.trim() ?? '';
    if (token.isEmpty) {
      throw StateError('Google Drive OAuth token is empty.');
    }
    final folderId = settings.driveFolderId?.trim() ?? '';
    if (jsonFileName != null && jsonContent != null) {
      await _multipartDriveUpload(
        token: token,
        folderId: folderId,
        fileName: jsonFileName,
        mimeType: 'application/json',
        bytes: utf8.encode(jsonContent),
      );
    }
    await _multipartDriveUpload(
      token: token,
      folderId: folderId,
      fileName: pdfFileName,
      mimeType: 'application/pdf',
      bytes: pdfBytes,
    );
  }

  Future<void> _multipartDriveUpload({
    required String token,
    required String folderId,
    required String fileName,
    required String mimeType,
    required List<int> bytes,
  }) async {
    const boundary = 'noteflow_drive_boundary_7f92a';
    final metadata = <String, dynamic>{
      'name': fileName,
      'mimeType': mimeType,
      if (folderId.isNotEmpty) 'parents': <String>[folderId],
    };

    final buffer = <int>[
      ...utf8.encode('--$boundary\r\n'),
      ...utf8.encode('Content-Type: application/json; charset=UTF-8\r\n\r\n'),
      ...utf8.encode(jsonEncode(metadata)),
      ...utf8.encode('\r\n--$boundary\r\n'),
      ...utf8.encode('Content-Type: $mimeType\r\n\r\n'),
      ...bytes,
      ...utf8.encode('\r\n--$boundary--\r\n'),
    ];

    final uri = Uri.parse(
      'https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart',
    );
    final response = await _client.post(
      uri,
      headers: <String, String>{
        'Authorization': 'Bearer $token',
        'Content-Type': 'multipart/related; boundary=$boundary',
      },
      body: buffer,
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError(
        'Google Drive API upload failed (HTTP ${response.statusCode})',
      );
    }
  }

  String _buildJsonFileName(String title) {
    final sanitized = title
        .trim()
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]+'), '_')
        .replaceAll(RegExp(r'\s+'), ' ');
    final base = sanitized.isEmpty ? 'NoteFlow_Notebook' : sanitized;
    return '$base.noteflow.json';
  }

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _debounceTimer?.cancel();
    _retryTimer?.cancel();
    if (_ownsClient) {
      _client.close();
    }
    super.dispose();
  }
}
