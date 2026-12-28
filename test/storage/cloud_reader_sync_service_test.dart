import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:noteflow/models/models.dart';
import 'package:noteflow/storage/cloud_reader_sync_service.dart';
import 'package:noteflow/storage/in_memory_audio_storage.dart';
import 'package:noteflow/storage/in_memory_storage_backend.dart';
import 'package:noteflow/storage/storage_backend_io.dart';

class _RecordedCall {
  _RecordedCall({
    required this.method,
    required this.url,
    required this.headers,
    required this.bodyBytes,
  });

  final String method;
  final Uri url;
  final Map<String, String> headers;
  final Uint8List bodyBytes;

  String get bodyText => utf8.decode(bodyBytes, allowMalformed: true);
}

Notebook _buildNotebook({
  String id = 'nb-1',
  String title = 'Organic Chemistry',
  String? folderId = 'folder-1',
  List<AudioNote>? audioNotes,
  List<Stroke>? strokes,
}) {
  return Notebook(
    id: id,
    title: title,
    folderId: folderId,
    coverColorValue: 0xFF2F5D8C,
    createdAt: DateTime.utc(2026, 5, 1),
    updatedAt: DateTime.utc(2026, 5, 2, 12, 30),
    pages: <NotePage>[
      NotePage(
        id: 'p1',
        index: 0,
        pdfDocumentId: 'pdf-org-1',
        pdfPageNumber: 1,
        layers: <NoteLayer>[
          NoteLayer(
            id: 'l1',
            name: 'Ink',
            strokes: strokes ??
                <Stroke>[
                  Stroke(
                    id: 's1',
                    toolType: StrokeToolType.pen,
                    colorValue: 0xFF1C1C1E,
                    baseWidth: 3.0,
                    points: const <StrokePoint>[
                      StrokePoint(x: 10, y: 10, timestampMs: 0),
                      StrokePoint(x: 60, y: 40, timestampMs: 10),
                    ],
                  ),
                ],
          ),
        ],
        textBoxes: <PageTextBox>[
          PageTextBox(id: 'tb1', text: 'Benzene ring', x: 20, y: 80),
        ],
      ),
    ],
    audioNotes: audioNotes ??
        <AudioNote>[
          AudioNote(
            id: 'clip-1',
            title: 'Lecture Part 1',
            createdAt: DateTime.utc(2026, 5, 2, 10),
            durationMs: 12000,
            mimeType: 'audio/mp4',
            pageId: 'p1',
            bookmarks: const <AudioBookmark>[
              AudioBookmark(
                id: 'bm-1',
                pageId: 'p1',
                pageIndex: 0,
                timestampMs: 3000,
                label: 'Resonance',
              ),
            ],
          ),
        ],
  );
}

void main() {
  test('key validation rejects sb_secret_ and service_role JWTs', () {
    expect(
      () => validateSupabasePublishableKey('sb_secret_not_allowed'),
      throwsArgumentError,
    );
    final hdr = base64Url.encode(utf8.encode('{"alg":"HS256"}'));
    final pay = base64Url.encode(utf8.encode('{"role":"service_role"}'));
    expect(
      () => validateSupabasePublishableKey('$hdr.$pay.sig'),
      throwsArgumentError,
    );
    expect(
      () => validateSupabasePublishableKey(kDefaultSupabaseAnonKey),
      returnsNormally,
    );
  });

  test('auth flow, strict Bearer header safety, proactive refresh, and 401 retry',
      () async {
    var now = DateTime.utc(2026, 5, 2, 12, 0);
    final calls = <_RecordedCall>[];
    var refreshCount = 0;
    var failNextUploadWith401 = false;

    final mockClient = MockClient((http.Request req) async {
      calls.add(
        _RecordedCall(
          method: req.method,
          url: req.url,
          headers: Map<String, String>.from(req.headers),
          bodyBytes: Uint8List.fromList(req.bodyBytes),
        ),
      );

      // Assert sb_publishable_ is NEVER placed in Authorization header.
      final authHeader = req.headers['Authorization'] ?? '';
      expect(authHeader.contains('sb_publishable_'), isFalse);
      expect(authHeader.contains('sb_secret_'), isFalse);
      expect(req.headers['apikey'], kDefaultSupabaseAnonKey);

      if (req.url.path.endsWith('/auth/v1/token') &&
          req.url.queryParameters['grant_type'] == 'password') {
        return http.Response(
          jsonEncode(<String, dynamic>{
            'access_token': 'user-jwt-1',
            'refresh_token': 'refresh-tok-1',
            'expires_in': 3600,
            'user': <String, dynamic>{
              'id': 'user-123',
              'email': 'student@example.com',
            },
          }),
          200,
        );
      }
      if (req.url.path.endsWith('/auth/v1/token') &&
          req.url.queryParameters['grant_type'] == 'refresh_token') {
        refreshCount++;
        return http.Response(
          jsonEncode(<String, dynamic>{
            'access_token': 'user-jwt-${refreshCount + 1}',
            'refresh_token': 'refresh-tok-${refreshCount + 1}',
            'expires_in': 3600,
            'user': <String, dynamic>{
              'id': 'user-123',
              'email': 'student@example.com',
            },
          }),
          200,
        );
      }
      if (req.url.path.endsWith('/auth/v1/logout')) {
        return http.Response('', 204);
      }
      if (failNextUploadWith401) {
        failNextUploadWith401 = false;
        return http.Response('{"message":"JWT expired"}', 401);
      }
      return http.Response('', 200);
    });

    final stateBackend = InMemoryStorageBackend();
    final audioStorage = InMemoryAudioStorage();
    await audioStorage.saveAudioBytes(
      'clip-1',
      Uint8List.fromList(<int>[1, 2, 3, 4]),
    );

    final service = CloudReaderSyncService(
      client: mockClient,
      stateBackend: stateBackend,
      audioStorage: audioStorage,
      clock: () => now,
      folderNameResolver: (String? id) => id == 'folder-1' ? 'Chemistry' : null,
    );
    addTearDown(service.dispose);
    await service.initialize();

    expect(service.autoPublishOnClose, isTrue);
    expect(await service.signIn(' student@example.com ', 'super-secret-pw'), isTrue);
    expect(service.isAuthenticated, isTrue);
    expect(service.userId, 'user-123');
    expect(service.userEmail, 'student@example.com');

    // Verify signIn request sent apikey without Authorization: Bearer sb_publishable_.
    expect(calls.single.headers.containsKey('Authorization'), isFalse);

    // Advance clock within 60s of expiry -> proactive refresh triggers before upload.
    now = now.add(const Duration(minutes: 59, seconds: 15));
    final nb = _buildNotebook();
    expect(await service.publishNotebook(nb), isTrue);
    expect(refreshCount, 1);

    // Verify uploaded requests used user-jwt-2 and NOT user-jwt-1.
    final storageCalls = calls
        .where((c) => c.url.path.contains('/storage/v1/'))
        .toList();
    expect(storageCalls, hasLength(2));
    expect(
      storageCalls.every((c) => c.headers['Authorization'] == 'Bearer user-jwt-2'),
      isTrue,
    );

    // Simulate unexpected 401 on trash sync -> refreshes once to user-jwt-3 and succeeds.
    failNextUploadWith401 = true;
    expect(await service.syncTrashState(nb.id, true), isTrue);
    expect(refreshCount, 2);
    expect(calls.last.headers['Authorization'], 'Bearer user-jwt-3');

    // Persisted state never exposes password; error redaction hides JWTs.
    final savedJson = stateBackend.snapshot.values.single;
    expect(savedJson.contains('super-secret-pw'), isFalse);

    await service.signOut();
    expect(service.isAuthenticated, isFalse);
  });

  test('incremental publish skips unchanged hash (0 network calls) and uploads only new audio clips',
      () async {
    final calls = <_RecordedCall>[];
    final mockClient = MockClient((http.Request req) async {
      calls.add(
        _RecordedCall(
          method: req.method,
          url: req.url,
          headers: Map<String, String>.from(req.headers),
          bodyBytes: Uint8List.fromList(req.bodyBytes),
        ),
      );
      if (req.url.path.endsWith('/auth/v1/token')) {
        return http.Response(
          jsonEncode(<String, dynamic>{
            'access_token': 'user-jwt-a',
            'refresh_token': 'refresh-a',
            'expires_in': 3600,
            'user': <String, dynamic>{
              'id': 'u-abc',
              'email': 'a@example.com',
            },
          }),
          200,
        );
      }
      return http.Response('', 200);
    });

    final audioStorage = InMemoryAudioStorage();
    await audioStorage.saveAudioBytes(
      'clip-1',
      Uint8List.fromList(<int>[10, 20, 30]),
      mimeType: 'audio/mp4',
    );
    await audioStorage.saveAudioBytes(
      'clip-2',
      Uint8List.fromList(<int>[40, 50, 60]),
      mimeType: 'audio/wav',
    );

    final service = CloudReaderSyncService(
      client: mockClient,
      stateBackend: InMemoryStorageBackend(),
      audioStorage: audioStorage,
      folderNameResolver: (String? id) => id == 'folder-1' ? 'Chem' : null,
    );
    addTearDown(service.dispose);
    await service.signIn('a@example.com', 'pw');
    calls.clear();

    final nb1 = _buildNotebook();
    expect(await service.publishNotebook(nb1), isTrue);

    // Expect: 1 audio upload (clip-1), 1 versioned HTML upload, 1 REST upsert.
    expect(calls, hasLength(3));
    expect(
      calls[0].url.toString(),
      '$kDefaultSupabaseUrl/storage/v1/object/noteflow-reader/u-abc/audio/clip-1.m4a',
    );
    expect(calls[0].headers['x-upsert'], 'true');
    final expectedNb1Hash = service.computeHashForNotebook(nb1).substring(0, 12);
    final expectedHtmlPath = 'u-abc/notebooks/nb-1/index-$expectedNb1Hash.html';
    expect(
      calls[1].url.toString(),
      '$kDefaultSupabaseUrl/storage/v1/object/noteflow-reader/$expectedHtmlPath',
    );
    expect(calls[1].headers['Content-Type'], 'text/html; charset=utf-8');
    expect(calls[1].headers['x-upsert'], 'true');
    expect(calls[1].bodyText, isNot(contains('data:audio/')));
    expect(calls[1].bodyText, contains('data-noteflow-audio-id="clip-1"'));

    expect(
      calls[2].url.toString(),
      '$kDefaultSupabaseUrl/rest/v1/noteflow_cloud_notebooks?on_conflict=user_id,notebook_id',
    );
    expect(
      calls[2].headers['Prefer'],
      'resolution=merge-duplicates,return=representation',
    );
    final row = jsonDecode(calls[2].bodyText) as Map<String, dynamic>;
    expect(row['user_id'], 'u-abc');
    expect(row['notebook_id'], 'nb-1');
    expect(row['folder_name'], 'Chem');
    expect(row['page_count'], 1);
    expect(row['audio_count'], 1);
    expect(row['html_path'], expectedHtmlPath);
    expect(row['is_trashed'], isFalse);
    expect((row['audio_manifest'] as List<dynamic>).single, <String, dynamic>{
      'clipId': 'clip-1',
      'pageIndex': 0,
      'storagePath': 'u-abc/audio/clip-1.m4a',
      'mimeType': 'audio/mp4',
      'durationMs': 12000,
      'title': 'Lecture Part 1',
    });

    // Re-publishing unchanged notebook triggers 0 network calls!
    calls.clear();
    expect(await service.publishNotebook(nb1), isTrue);
    expect(calls, isEmpty);

    // Adding a second audio clip + stroke updates hash and uploads ONLY clip-2 + new versioned HTML,
    // then best-effort deletes the previous HTML path.
    final nb2 = nb1.copyWith(
      audioNotes: <AudioNote>[
        ...nb1.audioNotes,
        AudioNote(
          id: 'clip-2',
          title: 'Recap Clip',
          createdAt: DateTime.utc(2026, 5, 2, 11),
          durationMs: 8000,
          mimeType: 'audio/wav',
          pageId: 'p1',
        ),
      ],
    );
    expect(await service.publishNotebook(nb2), isTrue);
    expect(calls, hasLength(4)); // clip-2 + new html + upsert + best-effort delete old html
    expect(
      calls[0].url.path,
      '/storage/v1/object/noteflow-reader/u-abc/audio/clip-2.wav',
    );
    expect(
      calls[3].method,
      'DELETE',
    );
    expect(
      calls[3].url.path,
      '/storage/v1/object/noteflow-reader/$expectedHtmlPath',
    );
  });

  test('offline queue persists failed publish/trash/delete and flushes FIFO on reconnect',
      () async {
    var offline = true;
    final calls = <_RecordedCall>[];

    final mockClient = MockClient((http.Request req) async {
      calls.add(
        _RecordedCall(
          method: req.method,
          url: req.url,
          headers: Map<String, String>.from(req.headers),
          bodyBytes: Uint8List.fromList(req.bodyBytes),
        ),
      );
      if (req.url.path.endsWith('/auth/v1/token')) {
        return http.Response(
          jsonEncode(<String, dynamic>{
            'access_token': 'user-jwt-q',
            'refresh_token': 'refresh-q',
            'expires_in': 3600,
            'user': <String, dynamic>{'id': 'u-q', 'email': 'q@example.com'},
          }),
          200,
        );
      }
      if (offline) {
        throw const SocketException('Network unreachable');
      }
      return http.Response('', 200);
    });

    final sharedBackend = InMemoryStorageBackend();
    final audioStorage = InMemoryAudioStorage();
    await audioStorage.saveAudioBytes(
      'clip-1',
      Uint8List.fromList(<int>[7, 8, 9]),
    );

    final service1 = CloudReaderSyncService(
      client: mockClient,
      stateBackend: sharedBackend,
      audioStorage: audioStorage,
    );
    addTearDown(service1.dispose);
    await service1.signIn('q@example.com', 'pw');

    final nb = _buildNotebook();
    expect(await service1.publishNotebook(nb), isFalse);
    expect(service1.status.state, CloudSyncState.error);
    expect(service1.pendingQueue, hasLength(1));
    expect(service1.uploadedClipIds, isEmpty);

    // Simulate app restart with a fresh service instance sharing stateBackend.
    offline = false;
    calls.clear();
    final service2 = CloudReaderSyncService(
      client: mockClient,
      stateBackend: sharedBackend,
      audioStorage: audioStorage,
    );
    addTearDown(service2.dispose);
    await service2.initialize();
    expect(service2.pendingQueue, hasLength(1));

    expect(await service2.flushPendingQueue(), isTrue);
    expect(service2.pendingQueue, isEmpty);
    expect(service2.status.state, CloudSyncState.synced);
    expect(service2.uploadedClipIds, contains('clip-1'));
    expect(service2.lastPublishedHashes[nb.id], isNotNull);

    // Trash & restore sync.
    calls.clear();
    expect(await service2.syncTrashState(nb.id, true), isTrue);
    expect(calls.single.method, 'PATCH');
    expect(
      calls.single.url.toString(),
      contains('user_id=eq.u-q&notebook_id=eq.nb-1'),
    );
    expect(jsonDecode(calls.single.bodyText)['is_trashed'], isTrue);

    calls.clear();
    expect(await service2.syncTrashState(nb.id, false), isTrue);
    expect(jsonDecode(calls.single.bodyText)['is_trashed'], isFalse);

    // Permanent delete removes HTML, audio clip, and DB row + cleans local state.
    calls.clear();
    expect(
      await service2.deleteCloudNotebook(
        nb.id,
        clipStoragePaths: const <String>['u-q/audio/clip-1.m4a'],
      ),
      isTrue,
    );
    expect(calls.where((c) => c.method == 'DELETE'), hasLength(3));
    expect(service2.lastPublishedHashes.containsKey(nb.id), isFalse);
    expect(service2.uploadedClipIds.contains('clip-1'), isFalse);
  });

  test('conditional *_io.dart file byte reader works on real local files without dart:io in service',
      () async {
    final tempDir = await Directory.systemTemp.createTemp('noteflow_sync_io_');
    addTearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });
    final clipFile = File('${tempDir.path}${Platform.pathSeparator}test.m4a');
    await clipFile.writeAsBytes(<int>[1, 3, 5, 7]);

    final service = CloudReaderSyncService(
      client: MockClient((_) async => http.Response('', 200)),
      stateBackend: InMemoryStorageBackend(),
    );
    addTearDown(service.dispose);

    final loaded = await service.readLocalClipFile(clipFile.path);
    expect(loaded, Uint8List.fromList(<int>[1, 3, 5, 7]));
    expect(await service.readLocalClipFile('${tempDir.path}/missing.m4a'), isNull);
  });

  test('content hash reacts to title, folder, PDF, ink, images, text, tapes, and audio edits',
      () {
    final base = _buildNotebook();
    final hBase = computeNotebookContentHash(base, folderName: 'Chem');
    expect(
      computeNotebookContentHash(base, folderName: 'Chem'),
      hBase,
    );
    expect(
      computeNotebookContentHash(base, folderName: 'Organic Chem'),
      isNot(hBase),
    );
    expect(
      computeNotebookContentHash(base.copyWith(title: 'Renamed'), folderName: 'Chem'),
      isNot(hBase),
    );
    expect(
      computeNotebookContentHash(
        base.copyWith(
          pages: <NotePage>[
            base.pages.single.copyWith(pdfPageNumber: 2),
          ],
        ),
        folderName: 'Chem',
      ),
      isNot(hBase),
    );
    expect(
      computeNotebookContentHash(
        base.copyWith(
          pages: <NotePage>[
            base.pages.single.copyWith(
              tapes: const <StudyTape>[
                StudyTape(
                  id: 't1',
                  x: 1,
                  y: 2,
                  width: 40,
                  height: 20,
                  colorValue: 0xFFE8D9B5,
                ),
              ],
            ),
          ],
        ),
        folderName: 'Chem',
      ),
      isNot(hBase),
    );
    expect(
      computeNotebookContentHash(
        base.copyWith(
          pages: <NotePage>[
            base.pages.single.copyWith(
              images: <PageImage>[
                PageImage(
                  id: 'im1',
                  imageRefId: 'ref-1',
                  x: 5,
                  y: 6,
                  width: 60,
                  height: 60,
                ),
              ],
            ),
          ],
        ),
        folderName: 'Chem',
      ),
      isNot(hBase),
    );
    expect(
      computeNotebookContentHash(
        base.copyWith(
          pages: <NotePage>[
            base.pages.single.copyWith(
              textBoxes: <PageTextBox>[
                PageTextBox(id: 'tb1', text: 'Altered text', x: 20, y: 80),
              ],
            ),
          ],
        ),
        folderName: 'Chem',
      ),
      isNot(hBase),
    );
    expect(
      computeNotebookContentHash(
        base.copyWith(
          audioNotes: <AudioNote>[
            base.audioNotes.single.copyWith(
              bookmarks: const <AudioBookmark>[
                AudioBookmark(
                  id: 'bm-1',
                  pageId: 'p1',
                  pageIndex: 0,
                  timestampMs: 9000,
                  label: 'Moved',
                ),
              ],
            ),
          ],
        ),
        folderName: 'Chem',
      ),
      isNot(hBase),
    );
  });

  test('publishAll skips trashed notebooks, redacts errors, and isolates user caches on account switch',
      () async {
    var currentUser = 'user-1';
    var failNextRequest = false;
    final uploadedPaths = <String>[];

    final mockClient = MockClient((http.Request req) async {
      if (req.url.path.endsWith('/auth/v1/token')) {
        return http.Response(
          jsonEncode(<String, dynamic>{
            'access_token': 'eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIkdXNlciJ9.sig-$currentUser',
            'refresh_token': 'ref-$currentUser',
            'expires_in': 3600,
            'user': <String, dynamic>{
              'id': currentUser,
              'email': '$currentUser@example.com',
            },
          }),
          200,
        );
      }
      if (failNextRequest) {
        return http.Response(
          jsonEncode(<String, dynamic>{
            'message':
                'Token failed: Bearer secret-tok-xyz and eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJ1MSJ9.abc123',
          }),
          500,
        );
      }
      if (req.url.path.contains('/storage/v1/object/')) {
        uploadedPaths.add(req.url.path);
      }
      return http.Response('', 200);
    });

    final audioStorage = InMemoryAudioStorage();
    await audioStorage.saveAudioBytes(
      'clip-1',
      Uint8List.fromList(<int>[1, 2, 3]),
    );

    final service = CloudReaderSyncService(
      client: mockClient,
      stateBackend: InMemoryStorageBackend(),
      audioStorage: audioStorage,
      retryBackoffs: const <Duration>[
        Duration.zero,
        Duration.zero,
        Duration.zero,
      ],
    );
    addTearDown(service.dispose);

    await service.signIn('user-1@example.com', 'pw-1');
    final activeNb = _buildNotebook(id: 'nb-active');
    final trashedNb = _buildNotebook(id: 'nb-trashed').copyWith(
      deletedAt: DateTime.utc(2026, 5, 2),
    );

    expect(await service.publishAll(<Notebook>[activeNb, trashedNb]), isTrue);
    expect(service.lastPublishedHashes.containsKey('nb-active'), isTrue);
    expect(service.lastPublishedHashes.containsKey('nb-trashed'), isFalse);
    expect(service.uploadedClipIds, contains('clip-1'));

    // Server error containing sensitive token strings is redacted in lastError.
    failNextRequest = true;
    expect(
      await service.publishNotebook(activeNb.copyWith(title: 'Modified')),
      isFalse,
    );
    failNextRequest = false;
    expect(service.lastError, isNotNull);
    expect(service.lastError, isNot(contains('secret-tok-xyz')));
    expect(service.lastError, isNot(contains('abc123')));
    expect(service.lastError, contains('[REDACTED]'));
    expect(service.lastError, contains('MB'));

    // Switching to user-2 clears user-1 uploadedClipIds and hashes so clip-1 uploads to user-2.
    currentUser = 'user-2';
    uploadedPaths.clear();
    await service.signIn('user-2@example.com', 'pw-2');
    expect(service.lastPublishedHashes, isEmpty);
    expect(service.uploadedClipIds, isEmpty);
    expect(await service.publishNotebook(activeNb), isTrue);
    expect(
      uploadedPaths,
      contains('/storage/v1/object/noteflow-reader/user-2/audio/clip-1.m4a'),
    );
  });

  test(
      'standard upload retries transient SocketException (errno = 54) and 5xx with fresh clients, Connection: close, and backoff schedule',
      () async {
    final recordedDelays = <Duration>[];
    final attempts = <({
      int clientId,
      String method,
      String path,
      String? connectionHeader,
    })>[];
    var createdClients = 0;
    var closedClients = 0;
    var uploadAttempt = 0;

    http.Client buildClient(int id) {
      late final http.Client inner;
      inner = MockClient((http.Request req) async {
        if (req.url.path.endsWith('/auth/v1/token')) {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'access_token': 'user-jwt-retry',
              'refresh_token': 'refresh-retry',
              'expires_in': 3600,
              'user': <String, dynamic>{
                'id': 'u-retry',
                'email': 'retry@example.com',
              },
            }),
            200,
          );
        }
        attempts.add((
          clientId: id,
          method: req.method,
          path: req.url.path,
          connectionHeader: req.headers['Connection'],
        ));
        if (req.url.path.contains('/storage/v1/object/') &&
            req.url.path.contains('/notebooks/') &&
            req.url.path.endsWith('.html')) {
          uploadAttempt++;
          if (uploadAttempt == 1) {
            throw http.ClientException(
              'SocketException: Connection reset by peer (OS Error: Connection reset by peer, errno = 54)',
              req.url,
            );
          }
          if (uploadAttempt == 2) {
            throw const SocketException(
              'Connection reset by peer',
              osError: OSError('Connection reset by peer', 54),
            );
          }
          if (uploadAttempt == 3) {
            return http.Response('Upstream 502 Bad Gateway', 502);
          }
          return http.Response('', 200);
        }
        return http.Response('', 200);
      });
      return _TrackingClientWrapper(
        inner,
        onClose: () => closedClients++,
      );
    }

    final service = CloudReaderSyncService(
      client: buildClient(0),
      clientFactory: () {
        createdClients++;
        return buildClient(createdClients);
      },
      retryDelay: (Duration delay) async {
        recordedDelays.add(delay);
      },
      stateBackend: InMemoryStorageBackend(),
    );
    addTearDown(service.dispose);

    await service.signIn('retry@example.com', 'pw');
    final nb = _buildNotebook(audioNotes: const <AudioNote>[]);
    expect(await service.publishNotebook(nb), isTrue);

    // 1 initial attempt (client 0) + 3 retries (fresh clients 1, 2, 3) with 1s, 2s, 4s backoff.
    expect(uploadAttempt, 4);
    expect(createdClients, 3);
    expect(closedClients, 3);
    expect(
      recordedDelays,
      const <Duration>[
        Duration(seconds: 1),
        Duration(seconds: 2),
        Duration(seconds: 4),
      ],
    );

    final htmlAttempts = attempts
        .where((a) => a.path.contains('/notebooks/') && a.path.endsWith('.html'))
        .toList();
    expect(htmlAttempts, hasLength(4));
    expect(htmlAttempts[0].clientId, 0);
    expect(htmlAttempts[0].connectionHeader, isNull);
    expect(htmlAttempts[1].clientId, 1);
    expect(htmlAttempts[1].connectionHeader, 'close');
    expect(htmlAttempts[2].clientId, 2);
    expect(htmlAttempts[2].connectionHeader, 'close');
    expect(htmlAttempts[3].clientId, 3);
    expect(htmlAttempts[3].connectionHeader, 'close');
  });

  test(
      'payloads > 5 MB use direct storage host TUS POST + chunked PATCH (6 MB chunks), retry dropped chunk, and reconstruct exact bytes',
      () async {
    final recordedCalls = <_RecordedCall>[];
    final patchedChunks = <int, Uint8List>{};
    var chunk2DroppedOnce = false;
    final delays = <Duration>[];

    final mockClient = MockClient((http.Request req) async {
      recordedCalls.add(
        _RecordedCall(
          method: req.method,
          url: req.url,
          headers: Map<String, String>.from(req.headers),
          bodyBytes: Uint8List.fromList(req.bodyBytes),
        ),
      );
      if (req.url.path.endsWith('/auth/v1/token')) {
        return http.Response(
          jsonEncode(<String, dynamic>{
            'access_token': 'user-jwt-tus',
            'refresh_token': 'refresh-tus',
            'expires_in': 3600,
            'user': <String, dynamic>{
              'id': 'u-tus',
              'email': 'tus@example.com',
            },
          }),
          200,
        );
      }
      if (req.method == 'POST' &&
          req.url.path == '/storage/v1/upload/resumable') {
        return http.Response(
          '',
          201,
          headers: <String, String>{
            'location':
                'https://myprojref.storage.supabase.co/storage/v1/upload/resumable/upload-sess-99',
          },
        );
      }
      if (req.method == 'PATCH' &&
          req.url.path == '/storage/v1/upload/resumable/upload-sess-99') {
        final offset = int.parse(req.headers['Upload-Offset']!);
        if (offset == kCloudTusChunkSizeBytes && !chunk2DroppedOnce) {
          chunk2DroppedOnce = true;
          throw const SocketException(
            'Connection reset by peer',
            osError: OSError('Connection reset by peer', 54),
          );
        }
        patchedChunks[offset] = Uint8List.fromList(req.bodyBytes);
        return http.Response(
          '',
          204,
          headers: <String, String>{
            'upload-offset': '${offset + req.bodyBytes.length}',
          },
        );
      }
      return http.Response('', 200);
    });

    // > 6 MB (6 MB + 512 KB) audio clip -> triggers TUS multi-chunk flow.
    final largeAudio = Uint8List(kCloudTusChunkSizeBytes + 512 * 1024);
    for (var i = 0; i < largeAudio.length; i++) {
      largeAudio[i] = i % 251;
    }

    final audioStorage = InMemoryAudioStorage();
    await audioStorage.saveAudioBytes(
      'clip-large',
      largeAudio,
      mimeType: 'audio/mp4',
    );

    final service = CloudReaderSyncService(
      client: mockClient,
      supabaseUrl: 'https://myprojref.supabase.co',
      stateBackend: InMemoryStorageBackend(),
      audioStorage: audioStorage,
      retryDelay: (Duration d) async => delays.add(d),
    );
    addTearDown(service.dispose);

    await service.signIn('tus@example.com', 'pw');
    final nb = _buildNotebook(
      audioNotes: <AudioNote>[
        AudioNote(
          id: 'clip-large',
          title: 'Long Lecture',
          createdAt: DateTime.utc(2026, 6, 1),
          durationMs: 600000,
          mimeType: 'audio/mp4',
          pageId: 'p1',
        ),
      ],
    );

    expect(await service.publishNotebook(nb), isTrue);

    // Confirm >5 MB audio used TUS endpoint on direct storage host and NOT standard /object/ endpoint.
    expect(
      recordedCalls.any(
        (c) => c.url.path.contains('/storage/v1/object/noteflow-reader/u-tus/audio/'),
      ),
      isFalse,
    );

    final tusInit = recordedCalls.singleWhere(
      (c) =>
          c.method == 'POST' &&
          c.url.toString() ==
              'https://myprojref.storage.supabase.co/storage/v1/upload/resumable',
    );
    expect(tusInit.headers['Tus-Resumable'], '1.0.0');
    expect(tusInit.headers['x-upsert'], 'true');
    expect(tusInit.headers['Upload-Length'], '${largeAudio.length}');
    expect(tusInit.headers['Authorization'], 'Bearer user-jwt-tus');

    // Decode Upload-Metadata base64 pairs.
    final decodedMeta = <String, String>{};
    for (final pair in tusInit.headers['Upload-Metadata']!.split(',')) {
      final parts = pair.trim().split(' ');
      expect(parts, hasLength(2));
      decodedMeta[parts[0]] = utf8.decode(base64Decode(parts[1]));
    }
    expect(decodedMeta, <String, String>{
      'bucketName': kCloudReaderBucket,
      'objectName': 'u-tus/audio/clip-large.m4a',
      'contentType': 'audio/mp4',
      'cacheControl': '3600',
    });

    // Chunk 1 sent once, Chunk 2 dropped once with errno=54 then retried cleanly.
    final patches = recordedCalls.where((c) => c.method == 'PATCH').toList();
    expect(patches, hasLength(3));
    expect(patches[0].headers['Upload-Offset'], '0');
    expect(
      patches[0].headers['Content-Type'],
      'application/offset+octet-stream',
    );
    expect(patches[0].headers['Tus-Resumable'], '1.0.0');
    expect(patches[1].headers['Upload-Offset'], '$kCloudTusChunkSizeBytes');
    expect(patches[2].headers['Upload-Offset'], '$kCloudTusChunkSizeBytes');
    expect(patches[2].headers['Connection'], 'close');
    expect(delays, const <Duration>[Duration(seconds: 1)]);

    // Reconstructed bytes match input identically.
    final reassembled = BytesBuilder()
      ..add(patchedChunks[0]!)
      ..add(patchedChunks[kCloudTusChunkSizeBytes]!);
    expect(reassembled.toBytes(), equals(largeAudio));

    // Also verify large HTML (>5 MB) routes through TUS on custom fallback host cleanly.
    recordedCalls.clear();
    final customHostService = CloudReaderSyncService(
      client: MockClient((http.Request req) async {
        recordedCalls.add(
          _RecordedCall(
            method: req.method,
            url: req.url,
            headers: Map<String, String>.from(req.headers),
            bodyBytes: Uint8List.fromList(req.bodyBytes),
          ),
        );
        if (req.url.path.endsWith('/auth/v1/token')) {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'access_token': 'jwt-custom',
              'refresh_token': 'ref-custom',
              'expires_in': 3600,
              'user': <String, dynamic>{'id': 'u-custom', 'email': 'c@x.com'},
            }),
            200,
          );
        }
        if (req.method == 'POST' &&
            req.url.path == '/storage/v1/upload/resumable') {
          return http.Response(
            '',
            201,
            headers: const <String, String>{
              'location': '/storage/v1/upload/resumable/custom-id',
            },
          );
        }
        return http.Response('', 204);
      }),
      supabaseUrl: 'http://localhost:54321',
      stateBackend: InMemoryStorageBackend(),
      retryDelay: (_) async {},
    );
    addTearDown(customHostService.dispose);
    await customHostService.signIn('c@x.com', 'pw');

    final hugeText = 'X' * (kCloudStandardUploadMaxBytes + 128 * 1024);
    final bigHtmlNb = _buildNotebook(audioNotes: const <AudioNote>[]).copyWith(
      pages: <NotePage>[
        NotePage(
          id: 'p-big',
          index: 0,
          textBoxes: <PageTextBox>[
            PageTextBox(id: 'tb-huge', text: hugeText, x: 10, y: 10),
          ],
        ),
      ],
    );
    expect(await customHostService.publishNotebook(bigHtmlNb), isTrue);
    expect(
      recordedCalls.any(
        (c) =>
            c.method == 'POST' &&
            c.url.toString() == 'http://localhost:54321/storage/v1/upload/resumable',
      ),
      isTrue,
    );
    expect(
      recordedCalls.any(
        (c) =>
            c.method == 'PATCH' &&
            c.url.toString() ==
                'http://localhost:54321/storage/v1/upload/resumable/custom-id',
      ),
      isTrue,
    );
  });

  test('reports payload size in MB and clearly flags files exceeding Supabase 50 MB Free tier limit',
      () async {
    var uploadCalls = 0;
    final audioStorage = InMemoryAudioStorage();
    final overLimitAudio = Uint8List(kCloudSupabaseFreeMaxObjectBytes + 256 * 1024);
    await audioStorage.saveAudioBytes(
      'clip-50mb',
      overLimitAudio,
      mimeType: 'audio/mp4',
    );

    final mockClient = MockClient((http.Request req) async {
      if (req.url.path.endsWith('/auth/v1/token')) {
        return http.Response(
          jsonEncode(<String, dynamic>{
            'access_token': 'jwt-limit',
            'refresh_token': 'ref-limit',
            'expires_in': 3600,
            'user': <String, dynamic>{'id': 'u-limit', 'email': 'l@x.com'},
          }),
          200,
        );
      }
      uploadCalls++;
      throw const SocketException(
        'Connection reset by peer',
        osError: OSError('Connection reset by peer', 54),
      );
    });

    final service = CloudReaderSyncService(
      client: mockClient,
      stateBackend: InMemoryStorageBackend(),
      audioStorage: audioStorage,
      retryDelay: (_) async {},
    );
    addTearDown(service.dispose);
    await service.signIn('l@x.com', 'pw');

    // Case 1: > 50 MB object fails upfront with MB size & 50 MB Free tier limit notice.
    final overLimitNb = _buildNotebook(
      id: 'nb-over-50',
      audioNotes: <AudioNote>[
        AudioNote(
          id: 'clip-50mb',
          title: 'Too Long Audio',
          createdAt: DateTime.utc(2026, 6, 1),
          durationMs: 1800000,
          mimeType: 'audio/mp4',
          pageId: 'p1',
        ),
      ],
    );
    expect(await service.publishNotebook(overLimitNb), isFalse);
    expect(uploadCalls, 0);
    expect(service.lastError, contains('50.3 MB'));
    expect(service.lastError, contains('50 MB'));
    expect(service.lastError, contains('Free tier'));

    // Case 2: Standard upload failure reports payload size in MB alongside error.
    final smallNb = _buildNotebook(id: 'nb-small', audioNotes: const <AudioNote>[]);
    expect(await service.publishNotebook(smallNb), isFalse);
    expect(uploadCalls, 4);
    expect(service.lastError, contains('MB)'));
    expect(service.lastError, contains('[storage upload]'));
    expect(service.lastError, contains('Connection reset by peer'));
  });

  test(
      'true cold restart on IoStorageBackend restores session/hashes and preserves session on offline/5xx refresh failures',
      () async {
    final tempDir = await Directory.systemTemp.createTemp('noteflow_cold_sync_');
    addTearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    var now = DateTime.utc(2026, 6, 1, 10, 0);
    String refreshMode = 'ok';
    final seenAuthHeaders = <String>[];

    http.Client buildClient() => MockClient((http.Request req) async {
          final auth = req.headers['Authorization'];
          if (auth != null) {
            seenAuthHeaders.add(auth);
          }
          if (req.url.path.endsWith('/auth/v1/token') &&
              req.url.queryParameters['grant_type'] == 'password') {
            return http.Response(
              jsonEncode(<String, dynamic>{
                'access_token': 'cold-jwt-1',
                'refresh_token': 'cold-refresh-1',
                'expires_in': 3600,
                'user': <String, dynamic>{
                  'id': 'u-cold',
                  'email': 'cold@example.com',
                },
              }),
              200,
            );
          }
          if (req.url.path.endsWith('/auth/v1/token') &&
              req.url.queryParameters['grant_type'] == 'refresh_token') {
            switch (refreshMode) {
              case 'socket':
                throw const SocketException('Offline during cold start');
              case 'timeout':
                throw TimeoutException('Refresh timed out');
              case '503':
                return http.Response('Service Unavailable', 503);
              case '400':
                return http.Response(
                  jsonEncode(<String, dynamic>{
                    'error': 'invalid_grant',
                    'error_description': 'Invalid Refresh Token: Revoked',
                  }),
                  400,
                );
              default:
                return http.Response(
                  jsonEncode(<String, dynamic>{
                    'access_token': 'cold-jwt-2',
                    'refresh_token': 'cold-refresh-2',
                    'expires_in': 3600,
                    'user': <String, dynamic>{
                      'id': 'u-cold',
                      'email': 'cold@example.com',
                    },
                  }),
                  200,
                );
            }
          }
          if (req.url.path.endsWith('/auth/v1/logout')) {
            return http.Response('', 204);
          }
          return http.Response('', 200);
        });

    final audio1 = InMemoryAudioStorage();
    await audio1.saveAudioBytes('clip-1', Uint8List.fromList(<int>[1, 2, 3]));
    final service1 = CloudReaderSyncService(
      client: buildClient(),
      stateBackend: IoStorageBackend(directoryProvider: () async => tempDir),
      audioStorage: audio1,
      clock: () => now,
      retryDelay: (_) async {},
    );
    await service1.initialize();
    expect(await service1.signIn('cold@example.com', 'pw'), isTrue);
    final nb = _buildNotebook();
    expect(await service1.publishNotebook(nb), isTrue);
    service1.dispose();

    // Verify full session + manifest fields on disk in Documents/noteflow/.
    final persistedFile = File(
      '${tempDir.path}${Platform.pathSeparator}noteflow${Platform.pathSeparator}noteflow_cloud_reader_sync_v1.json',
    );
    expect(await persistedFile.exists(), isTrue);
    final savedMap =
        jsonDecode(await persistedFile.readAsString()) as Map<String, dynamic>;
    expect(savedMap['accessToken'], 'cold-jwt-1');
    expect(savedMap['refreshToken'], 'cold-refresh-1');
    expect(savedMap['userId'], 'u-cold');
    expect(savedMap['userEmail'], 'cold@example.com');
    expect(savedMap['expiresAt'], isA<String>());
    expect(savedMap['lastPublishedHashes'], isA<Map<String, dynamic>>());
    expect(savedMap['uploadedClipIds'], contains('clip-1'));

    // Cold restart #1 (still valid token): session & tokens restored, publishes with cold-jwt-1.
    seenAuthHeaders.clear();
    final service2 = CloudReaderSyncService(
      client: buildClient(),
      stateBackend: IoStorageBackend(directoryProvider: () async => tempDir),
      clock: () => now,
      retryDelay: (_) async {},
    );
    await service2.initialize();
    expect(service2.isAuthenticated, isTrue);
    expect(service2.userEmail, 'cold@example.com');
    expect(service2.userId, 'u-cold');
    expect(service2.hasRefreshToken, isTrue);
    expect(service2.tokenExpiresAt, isNotNull);
    expect(service2.uploadedClipIds, contains('clip-1'));
    expect(await service2.publishNotebook(nb.copyWith(title: 'Updated')), isTrue);
    expect(seenAuthHeaders, contains('Bearer cold-jwt-1'));
    service2.dispose();

    // Cold restart #2 with EXPIRED token while offline (SocketException, TimeoutException, 503):
    // must NEVER clear the saved session.
    now = now.add(const Duration(hours: 3));
    for (final mode in const <String>['socket', 'timeout', '503']) {
      refreshMode = mode;
      final offlineService = CloudReaderSyncService(
        client: buildClient(),
        stateBackend: IoStorageBackend(directoryProvider: () async => tempDir),
        clock: () => now,
        retryDelay: (_) async {},
      );
      await offlineService.initialize();
      expect(offlineService.isAuthenticated, isTrue, reason: 'mode=$mode');
      expect(offlineService.userEmail, 'cold@example.com');
      expect(offlineService.hasRefreshToken, isTrue);

      // Attempting a publish/refresh offline fails gracefully without logging out.
      expect(
        await offlineService.publishNotebook(
          nb.copyWith(title: 'Offline edit $mode'),
        ),
        isFalse,
      );
      expect(offlineService.isAuthenticated, isTrue, reason: 'mode=$mode');
      expect(offlineService.userEmail, 'cold@example.com');
      expect(offlineService.hasRefreshToken, isTrue);
      offlineService.dispose();
    }

    // Confirmed 400 invalid/revoked refresh token from Auth DOES clear session.
    refreshMode = '400';
    final revokedService = CloudReaderSyncService(
      client: buildClient(),
      stateBackend: IoStorageBackend(directoryProvider: () async => tempDir),
      clock: () => now,
      retryDelay: (_) async {},
    );
    await revokedService.initialize();
    expect(await revokedService.refreshSession(), isFalse);
    expect(revokedService.isAuthenticated, isFalse);
    expect(revokedService.hasRefreshToken, isFalse);
    revokedService.dispose();

    // Re-verifies logged-out state stays persisted across restart.
    final afterRevoke = CloudReaderSyncService(
      client: buildClient(),
      stateBackend: IoStorageBackend(directoryProvider: () async => tempDir),
      clock: () => now,
    );
    await afterRevoke.initialize();
    expect(afterRevoke.isAuthenticated, isFalse);
    afterRevoke.dispose();
  });

  test(
      '409 recovery: standard duplicate audio & mutable HTML delete+reupload, plus metadata upsert 409 fallback and stage errors',
      () async {
    final calls = <_RecordedCall>[];
    var htmlFirstPost409 = true;
    var metadataFirstPost409 = true;

    final client = MockClient((http.Request req) async {
      calls.add(
        _RecordedCall(
          method: req.method,
          url: req.url,
          headers: Map<String, String>.from(req.headers),
          bodyBytes: Uint8List.fromList(req.bodyBytes),
        ),
      );
      if (req.url.path.endsWith('/auth/v1/token')) {
        return http.Response(
          jsonEncode(<String, dynamic>{
            'access_token': 'jwt-409-std',
            'refresh_token': 'ref-409-std',
            'expires_in': 3600,
            'user': <String, dynamic>{'id': 'u-409', 'email': 'u@409.com'},
          }),
          200,
        );
      }
      if (req.method == 'POST' && req.url.path.endsWith('/audio/clip-1.m4a')) {
        // Content-addressed audio already exists on server after local cache reset.
        return http.Response(
          jsonEncode(<String, dynamic>{
            'statusCode': '409',
            'error': 'Duplicate',
            'message': 'The resource already exists',
          }),
          409,
        );
      }
      if (req.method == 'POST' &&
          req.url.path.contains('/notebooks/nb-1/') &&
          req.url.path.endsWith('.html')) {
        expect(req.headers['x-upsert'], 'true');
        if (htmlFirstPost409) {
          htmlFirstPost409 = false;
          return http.Response(
            jsonEncode(<String, dynamic>{
              'statusCode': '409',
              'error': 'Duplicate',
              'message': 'The resource already exists',
            }),
            409,
          );
        }
        return http.Response(jsonEncode(<String, dynamic>{'Key': req.url.path}), 200);
      }
      if (req.method == 'DELETE' &&
          req.url.path.contains('/notebooks/nb-1/') &&
          req.url.path.endsWith('.html')) {
        return http.Response('', 200);
      }
      if (req.method == 'POST' &&
          req.url.path.endsWith('/rest/v1/noteflow_cloud_notebooks')) {
        expect(req.url.queryParameters['on_conflict'], 'user_id,notebook_id');
        expect(
          req.headers['Prefer'],
          'resolution=merge-duplicates,return=representation',
        );
        if (metadataFirstPost409) {
          metadataFirstPost409 = false;
          return http.Response(
            jsonEncode(<String, dynamic>{
              'code': '23505',
              'message': 'duplicate key value violates unique constraint',
            }),
            409,
          );
        }
        return http.Response('[]', 200);
      }
      if (req.method == 'PATCH' &&
          req.url.path.endsWith('/rest/v1/noteflow_cloud_notebooks')) {
        return http.Response('[]', 200);
      }
      return http.Response('', 200);
    });

    final audio = InMemoryAudioStorage();
    await audio.saveAudioBytes('clip-1', Uint8List.fromList(<int>[1, 2, 3, 4]));
    final service = CloudReaderSyncService(
      client: client,
      stateBackend: InMemoryStorageBackend(),
      audioStorage: audio,
      retryDelay: (_) async {},
    );
    addTearDown(service.dispose);
    await service.signIn('u@409.com', 'pw');
    calls.clear();

    final nb = _buildNotebook();
    expect(await service.publishNotebook(nb), isTrue);
    expect(service.uploadedClipIds, contains('clip-1'));
    expect(
      calls.any(
        (c) =>
            c.method == 'DELETE' &&
            c.url.path.contains('/notebooks/nb-1/') &&
            c.url.path.endsWith('.html'),
      ),
      isTrue,
    );
    expect(
      calls.where(
        (c) =>
            c.method == 'POST' &&
            c.url.path.contains('/notebooks/nb-1/') &&
            c.url.path.endsWith('.html'),
      ),
      hasLength(2),
    );
    expect(
      calls.any(
        (c) =>
            c.method == 'PATCH' &&
            c.url.path.endsWith('/rest/v1/noteflow_cloud_notebooks'),
      ),
      isTrue,
    );

    // Unrecoverable 409 on metadata upsert surfaces exact 'metadata upsert' stage + server msg.
    final failMetaService = CloudReaderSyncService(
      client: MockClient((http.Request req) async {
        if (req.url.path.endsWith('/auth/v1/token')) {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'access_token': 'jwt-meta-409',
              'refresh_token': 'ref-meta-409',
              'expires_in': 3600,
              'user': <String, dynamic>{'id': 'u-m', 'email': 'm@m.com'},
            }),
            200,
          );
        }
        if (req.url.path.endsWith('/rest/v1/noteflow_cloud_notebooks')) {
          return http.Response(
            jsonEncode(<String, dynamic>{'message': 'row conflict persisted'}),
            409,
          );
        }
        return http.Response('', 200);
      }),
      stateBackend: InMemoryStorageBackend(),
      retryDelay: (_) async {},
    );
    addTearDown(failMetaService.dispose);
    await failMetaService.signIn('m@m.com', 'pw');
    expect(
      await failMetaService.publishNotebook(
        _buildNotebook(audioNotes: const <AudioNote>[]),
      ),
      isFalse,
    );
    expect(failMetaService.lastError, contains('metadata upsert'));
    expect(failMetaService.lastError, contains('row conflict persisted'));
  });

  test(
      '409 recovery on TUS: POST 409 deletes stale object/TUS lock and retries; PATCH 409 resyncs via HEAD and falls back to recreate',
      () async {
    final largeAudio = Uint8List(kCloudTusChunkSizeBytes + 256 * 1024);
    for (var i = 0; i < largeAudio.length; i++) {
      largeAudio[i] = (i * 7) % 251;
    }

    // Scenario A: POST 409 (with stale Location) -> DELETE TUS + DELETE object -> retry POST -> PATCH 409 -> HEAD resync (server offset 0) -> completes.
    final callsA = <_RecordedCall>[];
    final uploadedChunksA = <int, Uint8List>{};
    var tusInitAttemptsA = 0;
    var patchConflictInjectedA = false;

    final clientA = MockClient((http.Request req) async {
      callsA.add(
        _RecordedCall(
          method: req.method,
          url: req.url,
          headers: Map<String, String>.from(req.headers),
          bodyBytes: Uint8List.fromList(req.bodyBytes),
        ),
      );
      if (req.url.path.endsWith('/auth/v1/token')) {
        return http.Response(
          jsonEncode(<String, dynamic>{
            'access_token': 'jwt-tus-409',
            'refresh_token': 'ref-tus-409',
            'expires_in': 3600,
            'user': <String, dynamic>{'id': 'u-tus409', 'email': 't@409.com'},
          }),
          200,
        );
      }
      if (req.method == 'POST' &&
          req.url.path == '/storage/v1/upload/resumable') {
        tusInitAttemptsA++;
        if (tusInitAttemptsA == 1) {
          return http.Response(
            jsonEncode(<String, dynamic>{'message': 'The resource already exists'}),
            409,
            headers: const <String, String>{
              'location':
                  'https://myprojref.storage.supabase.co/storage/v1/upload/resumable/stale-lock-1',
            },
          );
        }
        return http.Response(
          '',
          201,
          headers: const <String, String>{
            'location':
                'https://myprojref.storage.supabase.co/storage/v1/upload/resumable/fresh-sess-2',
          },
        );
      }
      if (req.method == 'DELETE' &&
          req.url.path == '/storage/v1/upload/resumable/stale-lock-1') {
        expect(req.headers['Tus-Resumable'], '1.0.0');
        return http.Response('', 204);
      }
      if (req.method == 'DELETE' &&
          req.url.path.contains('/storage/v1/object/noteflow-reader/')) {
        return http.Response('', 404);
      }
      if (req.method == 'PATCH' &&
          req.url.path == '/storage/v1/upload/resumable/fresh-sess-2') {
        final offset = int.parse(req.headers['Upload-Offset']!);
        if (offset == kCloudTusChunkSizeBytes && !patchConflictInjectedA) {
          patchConflictInjectedA = true;
          return http.Response('Offset conflict', 409);
        }
        uploadedChunksA[offset] = Uint8List.fromList(req.bodyBytes);
        return http.Response(
          '',
          204,
          headers: <String, String>{
            'upload-offset': '${offset + req.bodyBytes.length}',
          },
        );
      }
      if (req.method == 'HEAD' &&
          req.url.path == '/storage/v1/upload/resumable/fresh-sess-2') {
        // Server reports offset 0 (needs chunk 0 resent cleanly even though client was at 6MB).
        return http.Response(
          '',
          200,
          headers: const <String, String>{'upload-offset': '0'},
        );
      }
      return http.Response('', 200);
    });

    final audioA = InMemoryAudioStorage();
    await audioA.saveAudioBytes('clip-tus-409', largeAudio);
    final serviceA = CloudReaderSyncService(
      client: clientA,
      supabaseUrl: 'https://myprojref.supabase.co',
      stateBackend: InMemoryStorageBackend(),
      audioStorage: audioA,
      retryDelay: (_) async {},
    );
    addTearDown(serviceA.dispose);
    await serviceA.signIn('t@409.com', 'pw');
    callsA.clear();

    final nbA = _buildNotebook(
      audioNotes: <AudioNote>[
        AudioNote(
          id: 'clip-tus-409',
          title: 'Big Clip',
          createdAt: DateTime.utc(2026, 6, 1),
          durationMs: 120000,
          mimeType: 'audio/mp4',
          pageId: 'p1',
        ),
      ],
    );
    expect(await serviceA.publishNotebook(nbA), isTrue);
    expect(tusInitAttemptsA, 2);
    expect(
      callsA.any(
        (c) =>
            c.method == 'DELETE' &&
            c.url.path == '/storage/v1/upload/resumable/stale-lock-1',
      ),
      isTrue,
    );
    expect(
      callsA.any(
        (c) =>
            c.method == 'DELETE' &&
            c.url.path ==
                '/storage/v1/object/noteflow-reader/u-tus409/audio/clip-tus-409.m4a',
      ),
      isTrue,
    );
    expect(
      callsA.any(
        (c) =>
            c.method == 'HEAD' &&
            c.url.path == '/storage/v1/upload/resumable/fresh-sess-2',
      ),
      isTrue,
    );
    final rebuiltA = BytesBuilder()
      ..add(uploadedChunksA[0]!)
      ..add(uploadedChunksA[kCloudTusChunkSizeBytes]!);
    expect(rebuiltA.toBytes(), equals(largeAudio));

    // Scenario B: Unrecoverable PATCH 409 (HEAD 404) terminates stale TUS session, deletes object, and recreates once.
    var tusInitB = 0;
    final uploadedChunksB = <int, Uint8List>{};
    final callsB = <_RecordedCall>[];
    final clientB = MockClient((http.Request req) async {
      callsB.add(
        _RecordedCall(
          method: req.method,
          url: req.url,
          headers: Map<String, String>.from(req.headers),
          bodyBytes: Uint8List.fromList(req.bodyBytes),
        ),
      );
      if (req.url.path.endsWith('/auth/v1/token')) {
        return http.Response(
          jsonEncode(<String, dynamic>{
            'access_token': 'jwt-tus-b',
            'refresh_token': 'ref-tus-b',
            'expires_in': 3600,
            'user': <String, dynamic>{'id': 'u-tusb', 'email': 'b@409.com'},
          }),
          200,
        );
      }
      if (req.method == 'POST' &&
          req.url.path == '/storage/v1/upload/resumable') {
        tusInitB++;
        return http.Response(
          '',
          201,
          headers: <String, String>{
            'location':
                'https://myprojref.storage.supabase.co/storage/v1/upload/resumable/sess-b-$tusInitB',
          },
        );
      }
      if (req.method == 'PATCH' &&
          req.url.path == '/storage/v1/upload/resumable/sess-b-1') {
        return http.Response('Locked upload', 409);
      }
      if (req.method == 'HEAD' &&
          req.url.path == '/storage/v1/upload/resumable/sess-b-1') {
        return http.Response('', 404);
      }
      if (req.method == 'DELETE') {
        return http.Response('', 204);
      }
      if (req.method == 'PATCH' &&
          req.url.path == '/storage/v1/upload/resumable/sess-b-2') {
        final offset = int.parse(req.headers['Upload-Offset']!);
        uploadedChunksB[offset] = Uint8List.fromList(req.bodyBytes);
        return http.Response(
          '',
          204,
          headers: <String, String>{
            'upload-offset': '${offset + req.bodyBytes.length}',
          },
        );
      }
      return http.Response('', 200);
    });

    final audioB = InMemoryAudioStorage();
    await audioB.saveAudioBytes('clip-tus-409', largeAudio);
    final serviceB = CloudReaderSyncService(
      client: clientB,
      supabaseUrl: 'https://myprojref.supabase.co',
      stateBackend: InMemoryStorageBackend(),
      audioStorage: audioB,
      retryDelay: (_) async {},
    );
    addTearDown(serviceB.dispose);
    await serviceB.signIn('b@409.com', 'pw');
    expect(await serviceB.publishNotebook(nbA), isTrue);
    expect(tusInitB, 2);
    expect(
      callsB.any(
        (c) =>
            c.method == 'DELETE' &&
            c.url.path == '/storage/v1/upload/resumable/sess-b-1',
      ),
      isTrue,
    );
    final rebuiltB = BytesBuilder()
      ..add(uploadedChunksB[0]!)
      ..add(uploadedChunksB[kCloudTusChunkSizeBytes]!);
    expect(rebuiltB.toBytes(), equals(largeAudio));

    // Scenario C: Persistent TUS POST 409 on > 25 MB payload surfaces exact 'TUS init' stage & server message.
    final overFallbackAudio = Uint8List(kCloudStandardFallbackMaxBytes + 1024 * 1024);
    await audioB.saveAudioBytes('clip-tus-409', overFallbackAudio);
    final failTusService = CloudReaderSyncService(
      client: MockClient((http.Request req) async {
        if (req.url.path.endsWith('/auth/v1/token')) {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'access_token': 'jwt-tus-c',
              'refresh_token': 'ref-tus-c',
              'expires_in': 3600,
              'user': <String, dynamic>{'id': 'u-tusc', 'email': 'c@409.com'},
            }),
            200,
          );
        }
        if (req.method == 'POST' &&
            req.url.path == '/storage/v1/upload/resumable') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'message': 'The resource already exists',
            }),
            409,
          );
        }
        if (req.method == 'DELETE') {
          return http.Response('', 409);
        }
        return http.Response('', 200);
      }),
      supabaseUrl: 'https://myprojref.supabase.co',
      stateBackend: InMemoryStorageBackend(),
      audioStorage: audioB,
      retryDelay: (_) async {},
    );
    addTearDown(failTusService.dispose);
    await failTusService.signIn('c@409.com', 'pw');
    expect(await failTusService.publishNotebook(nbA), isFalse);
    expect(failTusService.lastError, contains('TUS init'));
    expect(failTusService.lastError, contains('The resource already exists'));
  });

  test(
      'TUS cleanup returning HTTP 409 or network failure never aborts upload and succeeds',
      () async {
    final largeAudio = Uint8List(kCloudTusChunkSizeBytes + 128 * 1024);
    for (var i = 0; i < largeAudio.length; i++) {
      largeAudio[i] = i % 251;
    }

    var tusCreateCount = 0;
    var deleteHitCount = 0;
    final client = MockClient((http.Request req) async {
      if (req.url.path.endsWith('/auth/v1/token')) {
        return http.Response(
          jsonEncode(<String, dynamic>{
            'access_token': 'jwt-cleanup-409',
            'refresh_token': 'ref-cleanup-409',
            'expires_in': 3600,
            'user': <String, dynamic>{'id': 'u-clean', 'email': 'clean@x.com'},
          }),
          200,
        );
      }
      if (req.method == 'POST' &&
          req.url.path == '/storage/v1/upload/resumable') {
        tusCreateCount++;
        if (tusCreateCount == 1) {
          return http.Response(
            jsonEncode(<String, dynamic>{'message': 'Resource locked'}),
            409,
            headers: const <String, String>{
              'location':
                  'https://myprojref.storage.supabase.co/storage/v1/upload/resumable/locked-1',
            },
          );
        }
        return http.Response(
          '',
          201,
          headers: const <String, String>{
            'location':
                'https://myprojref.storage.supabase.co/storage/v1/upload/resumable/clean-2',
          },
        );
      }
      if (req.method == 'DELETE') {
        deleteHitCount++;
        // First DELETE (TUS termination) returns HTTP 409; second (object delete) throws SocketException.
        if (deleteHitCount == 1) {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'statusCode': '409',
              'error': 'Conflict',
              'message': 'Upload lock active',
            }),
            409,
          );
        }
        throw const SocketException('Temporary cleanup failure');
      }
      if (req.method == 'PATCH' &&
          req.url.path == '/storage/v1/upload/resumable/clean-2') {
        final offset = int.parse(req.headers['Upload-Offset']!);
        return http.Response(
          '',
          204,
          headers: <String, String>{
            'upload-offset': '${offset + req.bodyBytes.length}',
          },
        );
      }
      return http.Response('', 200);
    });

    final audio = InMemoryAudioStorage();
    await audio.saveAudioBytes('clip-clean', largeAudio);
    final service = CloudReaderSyncService(
      client: client,
      supabaseUrl: 'https://myprojref.supabase.co',
      stateBackend: InMemoryStorageBackend(),
      audioStorage: audio,
      retryDelay: (_) async {},
    );
    addTearDown(service.dispose);
    await service.signIn('clean@x.com', 'pw');

    final nb = _buildNotebook(
      audioNotes: <AudioNote>[
        AudioNote(
          id: 'clip-clean',
          title: 'Cleanup Test',
          createdAt: DateTime.utc(2026, 6, 1),
          durationMs: 60000,
          mimeType: 'audio/mp4',
          pageId: 'p1',
        ),
      ],
    );
    expect(await service.publishNotebook(nb), isTrue);
    expect(tusCreateCount, 2);
    expect(deleteHitCount, 2);
    expect(service.lastError, isNull);
  });

  test(
      'versioned HTML path updates metadata html_path and best-effort deletes old HTML after upsert (ignoring delete errors)',
      () async {
    final recorded = <_RecordedCall>[];
    var deleteShouldFailWith409 = true;
    final client = MockClient((http.Request req) async {
      recorded.add(
        _RecordedCall(
          method: req.method,
          url: req.url,
          headers: Map<String, String>.from(req.headers),
          bodyBytes: Uint8List.fromList(req.bodyBytes),
        ),
      );
      if (req.url.path.endsWith('/auth/v1/token')) {
        return http.Response(
          jsonEncode(<String, dynamic>{
            'access_token': 'jwt-ver',
            'refresh_token': 'ref-ver',
            'expires_in': 3600,
            'user': <String, dynamic>{'id': 'u-ver', 'email': 'v@x.com'},
          }),
          200,
        );
      }
      if (req.method == 'DELETE' && deleteShouldFailWith409) {
        return http.Response(
          jsonEncode(<String, dynamic>{'error': 'Conflict'}),
          409,
        );
      }
      return http.Response('', 200);
    });

    final service = CloudReaderSyncService(
      client: client,
      stateBackend: InMemoryStorageBackend(),
      retryDelay: (_) async {},
    );
    addTearDown(service.dispose);
    await service.signIn('v@x.com', 'pw');
    recorded.clear();

    final nb1 = _buildNotebook(id: 'nb-v', title: 'Draft 1', audioNotes: const <AudioNote>[]);
    expect(await service.publishNotebook(nb1), isTrue);
    final hash1 = service.computeHashForNotebook(nb1).substring(0, 12);
    final path1 = 'u-ver/notebooks/nb-v/index-$hash1.html';
    expect(service.publishedHtmlPaths['nb-v'], path1);
    expect(
      recorded.any((c) => c.method == 'DELETE'),
      isFalse,
    );

    // Edit notebook -> uploads index-<hash2>.html, upserts html_path, then best-effort deletes path1 even if DELETE returns 409.
    recorded.clear();
    final nb2 = nb1.copyWith(title: 'Draft 2');
    expect(await service.publishNotebook(nb2), isTrue);
    final hash2 = service.computeHashForNotebook(nb2).substring(0, 12);
    final path2 = 'u-ver/notebooks/nb-v/index-$hash2.html';
    expect(path2, isNot(path1));
    expect(service.publishedHtmlPaths['nb-v'], path2);

    final upsertCall = recorded.singleWhere(
      (c) =>
          c.method == 'POST' &&
          c.url.path.endsWith('/rest/v1/noteflow_cloud_notebooks'),
    );
    final upsertRow = jsonDecode(upsertCall.bodyText) as Map<String, dynamic>;
    expect(upsertRow['html_path'], path2);

    final deleteOldCall = recorded.singleWhere((c) => c.method == 'DELETE');
    expect(deleteOldCall.url.path, '/storage/v1/object/noteflow-reader/$path1');
    // Old HTML deletion happened AFTER metadata upsert.
    expect(
      recorded.indexOf(deleteOldCall),
      greaterThan(recorded.indexOf(upsertCall)),
    );

    // Permanent delete removes tracked versioned HTML path too.
    deleteShouldFailWith409 = false;
    recorded.clear();
    expect(await service.deleteCloudNotebook('nb-v'), isTrue);
    expect(
      recorded.any(
        (c) =>
            c.method == 'DELETE' &&
            c.url.path == '/storage/v1/object/noteflow-reader/$path2',
      ),
      isTrue,
    );
    expect(service.publishedHtmlPaths.containsKey('nb-v'), isFalse);
  });

  test(
      'unrecoverable TUS 409 on 9.7 MB HTML falls back to standard PUT overwrite with x-upsert, Connection: close, and fresh client',
      () async {
    final recorded = <_RecordedCall>[];
    var createdClients = 0;
    var closedClients = 0;

    http.Client buildClient() => _TrackingClientWrapper(
          MockClient((http.Request req) async {
            recorded.add(
              _RecordedCall(
                method: req.method,
                url: req.url,
                headers: Map<String, String>.from(req.headers),
                bodyBytes: Uint8List.fromList(req.bodyBytes),
              ),
            );
            if (req.url.path.endsWith('/auth/v1/token')) {
              return http.Response(
                jsonEncode(<String, dynamic>{
                  'access_token': 'jwt-put-fb',
                  'refresh_token': 'ref-put-fb',
                  'expires_in': 3600,
                  'user': <String, dynamic>{'id': 'u-fb', 'email': 'fb@x.com'},
                }),
                200,
              );
            }
            if (req.url.path.startsWith('/storage/v1/upload/resumable')) {
              if (req.method == 'DELETE') {
                return http.Response('', 409);
              }
              return http.Response(
                jsonEncode(<String, dynamic>{
                  'statusCode': '409',
                  'error': 'Conflict',
                  'message': 'TUS session locked',
                }),
                409,
                headers: const <String, String>{
                  'location':
                      'https://myprojref.storage.supabase.co/storage/v1/upload/resumable/locked-9mb',
                },
              );
            }
            if (req.method == 'DELETE' &&
                req.url.path.contains('/storage/v1/object/')) {
              return http.Response('', 409);
            }
            if (req.method == 'PUT' &&
                req.url.path.contains('/storage/v1/object/noteflow-reader/')) {
              return http.Response(
                jsonEncode(<String, dynamic>{'Key': req.url.path}),
                200,
              );
            }
            return http.Response('', 200);
          }),
          onClose: () => closedClients++,
        );

    final service = CloudReaderSyncService(
      client: buildClient(),
      clientFactory: () {
        createdClients++;
        return buildClient();
      },
      supabaseUrl: 'https://myprojref.supabase.co',
      stateBackend: InMemoryStorageBackend(),
      retryDelay: (_) async {},
    );
    addTearDown(service.dispose);
    await service.signIn('fb@x.com', 'pw');
    recorded.clear();
    createdClients = 0;
    closedClients = 0;

    // ~9.7 MB HTML payload (> 5 MB TUS threshold, <= 25 MB PUT fallback threshold).
    final hugeText = 'A' * (9700 * 1024);
    final bigHtmlNb = _buildNotebook(
      id: 'nb-9mb',
      audioNotes: const <AudioNote>[],
    ).copyWith(
      pages: <NotePage>[
        NotePage(
          id: 'p-9mb',
          index: 0,
          textBoxes: <PageTextBox>[
            PageTextBox(id: 'tb-9mb', text: hugeText, x: 10, y: 10),
          ],
        ),
      ],
    );

    expect(await service.publishNotebook(bigHtmlNb), isTrue);
    final putCalls = recorded
        .where(
          (c) =>
              c.method == 'PUT' &&
              c.url.path.contains('/storage/v1/object/noteflow-reader/u-fb/notebooks/nb-9mb/'),
        )
        .toList();
    expect(putCalls, hasLength(1));
    expect(putCalls.single.headers['x-upsert'], 'true');
    expect(putCalls.single.headers['Connection'], 'close');
    expect(putCalls.single.headers['Content-Type'], 'text/html; charset=utf-8');
    expect(createdClients, greaterThanOrEqualTo(1));
    expect(closedClients, createdClients);
  });

  test(
      'surfaced HTTP errors include concise sanitized response body snippet (<= 200 chars) and redact secrets',
      () async {
    final longServerMsg =
        'Detailed server failure Bearer super-secret-jwt-999 ${'Z' * 260}';
    final service = CloudReaderSyncService(
      client: MockClient((http.Request req) async {
        if (req.url.path.endsWith('/auth/v1/token')) {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'access_token': 'jwt-err',
              'refresh_token': 'ref-err',
              'expires_in': 3600,
              'user': <String, dynamic>{'id': 'u-err', 'email': 'e@x.com'},
            }),
            200,
          );
        }
        if (req.method == 'POST' &&
            req.url.path.contains('/storage/v1/object/')) {
          return http.Response(
            longServerMsg,
            403,
            reasonPhrase: 'Forbidden',
          );
        }
        return http.Response('', 200);
      }),
      stateBackend: InMemoryStorageBackend(),
      retryDelay: (_) async {},
    );
    addTearDown(service.dispose);
    await service.signIn('e@x.com', 'pw');

    expect(
      await service.publishNotebook(
        _buildNotebook(id: 'nb-err', audioNotes: const <AudioNote>[]),
      ),
      isFalse,
    );
    final err = service.lastError!;
    expect(err, contains('storage upload'));
    expect(err, contains('HTTP 403 (Forbidden): Detailed server failure'));
    expect(err, contains('[REDACTED]'));
    expect(err, isNot(contains('super-secret-jwt-999')));
    expect(err, endsWith('...'));
    final snippetStart = err.indexOf('HTTP 403 (Forbidden): ');
    final snippetPart = err.substring(
      snippetStart + 'HTTP 403 (Forbidden): '.length,
    );
    expect(snippetPart.length, lessThanOrEqualTo(200));
  });
}

class _TrackingClientWrapper extends http.BaseClient {
  _TrackingClientWrapper(this._inner, {required this.onClose});

  final http.Client _inner;
  final void Function() onClose;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    return _inner.send(request);
  }

  @override
  void close() {
    onClose();
    _inner.close();
  }
}
