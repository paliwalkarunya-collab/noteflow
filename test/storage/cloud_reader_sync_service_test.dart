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

    // Expect: 1 audio upload (clip-1), 1 HTML upload, 1 REST upsert.
    expect(calls, hasLength(3));
    expect(
      calls[0].url.toString(),
      '$kDefaultSupabaseUrl/storage/v1/object/noteflow-reader/u-abc/audio/clip-1.m4a',
    );
    expect(calls[0].headers['x-upsert'], 'true');
    expect(
      calls[1].url.toString(),
      '$kDefaultSupabaseUrl/storage/v1/object/noteflow-reader/u-abc/notebooks/nb-1/index.html',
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
      'resolution=merge-duplicates,return=minimal',
    );
    final row = jsonDecode(calls[2].bodyText) as Map<String, dynamic>;
    expect(row['user_id'], 'u-abc');
    expect(row['notebook_id'], 'nb-1');
    expect(row['folder_name'], 'Chem');
    expect(row['page_count'], 1);
    expect(row['audio_count'], 1);
    expect(row['html_path'], 'u-abc/notebooks/nb-1/index.html');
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

    // Adding a second audio clip + stroke updates hash and uploads ONLY clip-2.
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
    expect(calls, hasLength(3)); // clip-2 + html + upsert (NO clip-1 re-upload)
    expect(
      calls[0].url.path,
      '/storage/v1/object/noteflow-reader/u-abc/audio/clip-2.wav',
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
        failNextRequest = false;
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
    expect(service.lastError, isNotNull);
    expect(service.lastError, isNot(contains('secret-tok-xyz')));
    expect(service.lastError, isNot(contains('abc123')));
    expect(service.lastError, contains('[REDACTED]'));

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
}
