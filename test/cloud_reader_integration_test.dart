import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noteflow/app.dart';
import 'package:noteflow/core/theme/app_theme.dart';
import 'package:noteflow/core/theme/app_theme_tokens.dart';
import 'package:noteflow/features/editor/editor_screen.dart';
import 'package:noteflow/features/library/library_settings_dialog.dart';
import 'package:noteflow/models/models.dart';
import 'package:noteflow/state/noteflow_controller.dart';
import 'package:noteflow/storage/cloud_reader_sync_service.dart';
import 'package:noteflow/storage/in_memory_audio_storage.dart';
import 'package:noteflow/storage/in_memory_image_storage.dart';
import 'package:noteflow/storage/in_memory_storage_backend.dart';
import 'package:noteflow/storage/notebook_repository.dart';
import 'package:noteflow/storage/storage_backend_io.dart';

class _CapturedRequest {
  _CapturedRequest({
    required this.method,
    required this.uri,
    required this.headers,
    required this.bodyBytes,
  });

  final String method;
  final Uri uri;
  final Map<String, String> headers;
  final Uint8List bodyBytes;

  String get bodyText => utf8.decode(bodyBytes, allowMalformed: true);
}

class _MockCloudHarness {
  _MockCloudHarness({
    this.failSignIn = false,
  }) {
    client = MockClient((http.Request req) async {
      final path = req.url.path;
      final authHeader = req.headers['Authorization'] ?? '';
      expect(authHeader.contains('sb_publishable_'), isFalse);
      expect(authHeader.contains('sb_secret_'), isFalse);

      requests.add(
        _CapturedRequest(
          method: req.method,
          uri: req.url,
          headers: Map<String, String>.from(req.headers),
          bodyBytes: Uint8List.fromList(req.bodyBytes),
        ),
      );

      if (path.endsWith('/auth/v1/token') &&
          req.url.queryParameters['grant_type'] == 'password') {
        if (failSignIn) {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'error': 'invalid_grant',
              'error_description': 'Invalid login credentials',
            }),
            400,
          );
        }
        return http.Response(
          jsonEncode(<String, dynamic>{
            'access_token': 'jwt-access-token-1',
            'refresh_token': 'refresh-token-1',
            'expires_in': 3600,
            'user': <String, dynamic>{
              'id': 'user-uuid-1',
              'email': 'reader@example.com',
            },
          }),
          200,
        );
      }

      if (path.endsWith('/auth/v1/logout')) {
        return http.Response('', 204);
      }

      if (failUploads) {
        return http.Response('Network temporarily unavailable', 503);
      }

      if (path.contains('/storage/v1/object/noteflow-reader/')) {
        return http.Response(jsonEncode(<String, dynamic>{'Key': path}), 200);
      }

      if (path.endsWith('/rest/v1/noteflow_cloud_notebooks')) {
        return http.Response('', 201);
      }

      return http.Response('Not Found', 404);
    });
  }

  bool failSignIn;
  bool failUploads = false;
  late final MockClient client;
  final List<_CapturedRequest> requests = <_CapturedRequest>[];

  int get htmlUploadCount => requests
      .where(
        (_CapturedRequest r) =>
            r.method == 'POST' &&
            r.uri.path.contains('/storage/v1/object/noteflow-reader/') &&
            r.uri.path.contains('/notebooks/') &&
            r.uri.path.endsWith('.html'),
      )
      .length;

  int get audioUploadCount => requests
      .where(
        (_CapturedRequest r) =>
            r.method == 'POST' &&
            r.uri.path.contains('/storage/v1/object/noteflow-reader/') &&
            r.uri.path.contains('/audio/'),
      )
      .length;

  int get metadataUpsertCount => requests
      .where(
        (_CapturedRequest r) =>
            r.method == 'POST' &&
            r.uri.path.endsWith('/rest/v1/noteflow_cloud_notebooks'),
      )
      .length;

  List<_CapturedRequest> get trashPatchCalls => requests
      .where(
        (_CapturedRequest r) =>
            r.method == 'PATCH' &&
            r.uri.path.endsWith('/rest/v1/noteflow_cloud_notebooks'),
      )
      .toList();

  int get deleteRowCount => requests
      .where(
        (_CapturedRequest r) =>
            r.method == 'DELETE' &&
            r.uri.path.endsWith('/rest/v1/noteflow_cloud_notebooks'),
      )
      .length;
}

Future<NoteflowController> _createAppController(
  _MockCloudHarness harness, {
  InMemoryAudioStorage? audioStorage,
}) async {
  final repo = LocalNotebookRepository(backend: InMemoryStorageBackend());
  final audio = audioStorage ?? InMemoryAudioStorage();
  final images = InMemoryImageStorage();
  late NoteflowController controller;
  final cloudService = CloudReaderSyncService(
    client: harness.client,
    stateBackend: InMemoryStorageBackend(),
    audioStorage: audio,
    imageStorage: images,
    notebookLookup: (String id) => controller.findNotebook(id),
    retryDelay: (_) async {},
  );
  controller = NoteflowController(
    repository: repo,
    audioStorage: audio,
    imageStorage: images,
    cloudReaderSyncService: cloudService,
  );
  await controller.initialize();
  return controller;
}

Future<void> _centerScrollTo(WidgetTester tester, Finder finder) async {
  await Scrollable.ensureVisible(
    tester.element(finder),
    alignment: 0.5,
  );
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
      'Close-only publishing: writing while open triggers 0 uploads, modified close triggers 1, unmodified close triggers 0',
      (WidgetTester tester) async {
    final harness = _MockCloudHarness();
    final nf = await _createAppController(harness);
    addTearDown(nf.dispose);

    final signedIn =
        await nf.cloudReaderSyncService.signIn('reader@example.com', 'pw123');
    expect(signedIn, isTrue);
    expect(harness.htmlUploadCount, 0);

    await tester.pumpWidget(NoteFlowApp(controller: nf));
    await tester.pumpAndSettle();

    // Open starter notebook in EditorScreen.
    await tester.tap(find.text('Welcome to NoteFlow'));
    await tester.pumpAndSettle();
    expect(find.byType(EditorScreen), findsOneWidget);

    // Draw a real stroke while editor stays open.
    final ivRect = tester.getRect(find.byType(InteractiveViewer));
    final start = Offset(ivRect.center.dx, ivRect.top + 180);
    final gesture = await tester.startGesture(start, pointer: 201);
    await tester.pump();
    for (var i = 0; i < 6; i++) {
      await gesture.moveBy(const Offset(10, 4));
      await tester.pump();
    }
    await gesture.up();
    await tester.pumpAndSettle();
    expect(
      nf.notebooks.single.pages.single.layers.single.strokes,
      hasLength(1),
    );
    expect(nf.isNotebookDirtyForCloudReader(nf.notebooks.single.id), isTrue);

    // Simulate long idle pause in open editor: still ZERO cloud uploads.
    await tester.pump(const Duration(seconds: 12));
    expect(harness.htmlUploadCount, 0);
    expect(harness.metadataUpsertCount, 0);

    // Close modified notebook back to Library -> triggers exactly 1 upload.
    await tester.tap(find.byTooltip('Back to Library').first);
    await tester.pumpAndSettle();
    expect(find.byType(EditorScreen), findsNothing);
    expect(harness.htmlUploadCount, 1);
    expect(harness.metadataUpsertCount, 1);
    expect(nf.isNotebookDirtyForCloudReader(nf.notebooks.single.id), isFalse);
    expect(
      find.textContaining('Published "Welcome to NoteFlow" to Web Reader'),
      findsOneWidget,
    );

    // Re-open without modifying anything and close -> 0 extra uploads.
    await tester.tap(find.text('Welcome to NoteFlow'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Back to Library').first);
    await tester.pumpAndSettle();
    expect(harness.htmlUploadCount, 1);
    expect(harness.metadataUpsertCount, 1);
  });

  testWidgets(
      'Close-only triggers on tab switch, tab close, and navigator pop, plus trash/restore/delete sync',
      (WidgetTester tester) async {
    final harness = _MockCloudHarness();
    final audio = InMemoryAudioStorage();
    final nf = await _createAppController(harness, audioStorage: audio);
    addTearDown(nf.dispose);

    await nf.cloudReaderSyncService.signIn('reader@example.com', 'pw123');
    final nbA = nf.notebooks.first;
    final nbB = nf.createNotebook(title: 'Second Tab');
    await audio.saveAudioBytes(
      'clip-rec-1',
      Uint8List.fromList(<int>[1, 2, 3, 4]),
      mimeType: 'audio/mp4',
    );

    await tester.pumpWidget(NoteFlowApp(controller: nf));
    await tester.pumpAndSettle();

    // Open Tab A and make sure Tab B is also an open tab.
    await tester.tap(find.text('Welcome to NoteFlow'));
    await tester.pumpAndSettle();
    nf.ensureOpenNotebookTab(nbB.id);
    await tester.pumpAndSettle();

    // Modify Tab A with an audio recording while open -> still 0 uploads.
    nf.updateNotebook(
      nbA.copyWith(
        audioNotes: <AudioNote>[
          AudioNote(
            id: 'clip-rec-1',
            title: 'Voice Note 1',
            createdAt: DateTime.utc(2026, 6, 1),
            durationMs: 2500,
            mimeType: 'audio/mp4',
            pageId: nbA.pages.first.id,
          ),
        ],
      ),
    );
    await tester.pump(const Duration(seconds: 8));
    expect(harness.htmlUploadCount, 0);
    expect(harness.audioUploadCount, 0);

    // Switch away to Second Tab -> publishes Tab A once (audio + HTML + row).
    await tester.tap(find.text('Second Tab'));
    await tester.pumpAndSettle();
    expect(harness.audioUploadCount, 1);
    expect(harness.htmlUploadCount, 1);
    expect(harness.metadataUpsertCount, 1);

    // Modify Second Tab and close via Navigator.pop (system back gesture) -> publishes Tab B once.
    nf.updateNotebook(nbB.copyWith(title: 'Second Tab Edited'));
    expect(harness.htmlUploadCount, 1);
    Navigator.of(tester.element(find.byType(EditorScreen))).pop();
    await tester.pumpAndSettle();
    expect(harness.htmlUploadCount, 2);
    expect(harness.metadataUpsertCount, 2);

    // Trash -> Restore -> Permanent Delete cloud hooks.
    expect(nf.moveToTrash(nbA.id), isTrue);
    await nf.cloudReaderSyncService.flushPendingQueue();
    await tester.pumpAndSettle();
    expect(harness.trashPatchCalls, isNotEmpty);
    expect(harness.trashPatchCalls.last.bodyText, contains('"is_trashed":true'));

    expect(nf.restoreFromTrash(nbA.id), isTrue);
    await nf.cloudReaderSyncService.flushPendingQueue();
    await tester.pumpAndSettle();
    expect(
      harness.trashPatchCalls.last.bodyText,
      contains('"is_trashed":false'),
    );

    nf.permanentlyDeleteNotebook(nbA.id);
    await nf.cloudReaderSyncService.flushPendingQueue();
    await tester.pumpAndSettle();
    expect(harness.deleteRowCount, 1);
  });

  testWidgets(
      'Web Reader Sync Settings UI fits cleanly at 320x800 Slide Over with >=44x44px hit targets',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final errors = <FlutterErrorDetails>[];
    final prevOnError = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      errors.add(details);
    };
    addTearDown(() => FlutterError.onError = prevOnError);

    final harness = _MockCloudHarness(failSignIn: true);
    final nf = await _createAppController(harness);
    addTearDown(nf.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.buildTheme(AppThemeMode.lightPaper),
        home: Builder(
          builder: (BuildContext context) {
            return Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => showLibrarySettingsDialog(
                    context,
                    controller: nf,
                  ),
                  child: const Text('Open Settings'),
                ),
              ),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open Settings'));
    await tester.pumpAndSettle();

    final sectionFinder = find.byKey(
      const ValueKey<String>('web-reader-sync-section'),
    );
    await _centerScrollTo(tester, sectionFinder);

    // Verify pre-filled default URLs & publishable key.
    final supaUrlField = tester.widget<TextField>(
      find.byKey(const ValueKey<String>('web-reader-supabase-url')),
    );
    final anonKeyField = tester.widget<TextField>(
      find.byKey(const ValueKey<String>('web-reader-anon-key')),
    );
    final readerUrlField = tester.widget<TextField>(
      find.byKey(const ValueKey<String>('web-reader-url')),
    );
    expect(supaUrlField.controller?.text, kDefaultSupabaseUrl);
    expect(anonKeyField.controller?.text, kDefaultSupabaseAnonKey);
    expect(readerUrlField.controller?.text, kDefaultReaderUrl);

    // Hit target checks >= 44x44px while signed out.
    final signInFinder = find.byKey(
      const ValueKey<String>('web-reader-signin-button'),
    );
    final autoSwitchFinder = find.byKey(
      const ValueKey<String>('web-reader-auto-publish-switch'),
    );
    final publishAllFinder = find.byKey(
      const ValueKey<String>('web-reader-publish-all-button'),
    );

    for (final finder in <Finder>[
      signInFinder,
      autoSwitchFinder,
      publishAllFinder,
    ]) {
      final sz = tester.getSize(finder);
      expect(sz.width, greaterThanOrEqualTo(44.0));
      expect(sz.height, greaterThanOrEqualTo(44.0));
    }

    // Wrong credentials show clear inline auth error without crashing or overflowing.
    final emailFinder = find.byKey(const ValueKey<String>('web-reader-email'));
    final passwordFinder =
        find.byKey(const ValueKey<String>('web-reader-password'));
    await _centerScrollTo(tester, emailFinder);
    await tester.enterText(emailFinder, 'reader@example.com');
    await _centerScrollTo(tester, passwordFinder);
    await tester.enterText(passwordFinder, 'wrong-password');
    await _centerScrollTo(tester, signInFinder);
    await tester.tap(signInFinder);
    await tester.pumpAndSettle();
    await _centerScrollTo(
      tester,
      find.byKey(const ValueKey<String>('web-reader-error-text')),
    );
    expect(
      find.byKey(const ValueKey<String>('web-reader-error-text')),
      findsOneWidget,
    );
    expect(find.textContaining('Invalid login credentials'), findsOneWidget);

    // Sign in succeeds, clears password, defaults auto-publish ON, shows Sign Out (>=44px).
    harness.failSignIn = false;
    await _centerScrollTo(tester, signInFinder);
    await tester.tap(signInFinder);
    await tester.pumpAndSettle();
    await _centerScrollTo(
      tester,
      find.byKey(const ValueKey<String>('web-reader-signed-in-email')),
    );
    expect(
      find.byKey(const ValueKey<String>('web-reader-signed-in-email')),
      findsOneWidget,
    );
    expect(find.text('Signed in: reader@example.com'), findsOneWidget);
    expect(nf.cloudReaderSyncService.autoPublishOnClose, isTrue);

    final signOutFinder = find.byKey(
      const ValueKey<String>('web-reader-signout-button'),
    );
    expect(tester.getSize(signOutFinder).width, greaterThanOrEqualTo(44.0));
    expect(tester.getSize(signOutFinder).height, greaterThanOrEqualTo(44.0));

    // Toggle auto-publish OFF and verify persisted state updates.
    await _centerScrollTo(tester, autoSwitchFinder);
    await tester.tap(autoSwitchFinder);
    await tester.pumpAndSettle();
    expect(nf.cloudReaderSyncService.autoPublishOnClose, isFalse);

    // Trigger Publish All Now while offline, verify Pending offline queue count updates cleanly.
    harness.failUploads = true;
    await _centerScrollTo(tester, publishAllFinder);
    await tester.tap(publishAllFinder);
    await tester.pumpAndSettle();
    await _centerScrollTo(
      tester,
      find.byKey(const ValueKey<String>('web-reader-pending-count-label')),
    );
    expect(find.text('Pending offline queue: 1'), findsOneWidget);

    // Retry Publish All Now online -> clears queue and updates Last synced timestamp.
    harness.failUploads = false;
    await _centerScrollTo(tester, publishAllFinder);
    await tester.tap(publishAllFinder);
    await tester.pumpAndSettle();
    await _centerScrollTo(
      tester,
      find.byKey(const ValueKey<String>('web-reader-last-synced-label')),
    );
    expect(find.text('Pending offline queue: 0'), findsOneWidget);
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('web-reader-last-synced-label')),
          )
          .data,
      isNot('Last synced: Never'),
    );

    FlutterError.onError = prevOnError;
    expect(errors, isEmpty);
  });

  test(
      'NoteflowController shares IoStorageBackend with auto-created CloudReaderSyncService',
      () async {
    final tempDir = await Directory.systemTemp.createTemp('noteflow_ctrl_io_');
    addTearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    final io1 = IoStorageBackend(directoryProvider: () async => tempDir);
    final nf1 = NoteflowController(
      repository: LocalNotebookRepository(backend: io1),
    );
    await nf1.initialize();
    await nf1.cloudReaderSyncService.configure(
      readerUrl: 'https://custom-reader.example.com',
      autoPublishOnClose: false,
    );
    nf1.dispose();

    final io2 = IoStorageBackend(directoryProvider: () async => tempDir);
    final nf2 = NoteflowController(
      repository: LocalNotebookRepository(backend: io2),
    );
    addTearDown(nf2.dispose);
    await nf2.initialize();
    expect(
      nf2.cloudReaderSyncService.readerUrl,
      'https://custom-reader.example.com',
    );
    expect(nf2.cloudReaderSyncService.autoPublishOnClose, isFalse);
  });

  testWidgets(
      'True cold restart on filesystem temp dir persists session across dispose, Save, offline expired-token boot, and re-publish 409 recovery',
      (WidgetTester tester) async {
    late Directory tempDir;
    await tester.runAsync(() async {
      tempDir =
          await Directory.systemTemp.createTemp('noteflow_cold_restart_ui_');
    });
    addTearDown(() {
      try {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      } on FileSystemException {
        // Best-effort cleanup on Windows temp dir.
      }
    });

    var now = DateTime.utc(2026, 6, 1, 12, 0);
    var offlineRefresh = false;
    var simulateServer409Once = false;
    final seenAuthTokens = <String>[];
    final metadataRequests = <({Uri url, Map<String, String> headers})>[];

    http.Client buildClient() => MockClient((http.Request req) async {
          final auth = req.headers['Authorization'];
          if (auth != null) {
            seenAuthTokens.add(auth);
          }
          if (req.url.path.endsWith('/auth/v1/token') &&
              req.url.queryParameters['grant_type'] == 'password') {
            return http.Response(
              jsonEncode(<String, dynamic>{
                'access_token': 'persist-jwt-1',
                'refresh_token': 'persist-refresh-1',
                'expires_in': 3600,
                'user': <String, dynamic>{
                  'id': 'u-persist',
                  'email': 'reader@example.com',
                },
              }),
              200,
            );
          }
          if (req.url.path.endsWith('/auth/v1/token') &&
              req.url.queryParameters['grant_type'] == 'refresh_token') {
            if (offlineRefresh) {
              throw const SocketException('Network unreachable');
            }
            return http.Response(
              jsonEncode(<String, dynamic>{
                'access_token': 'persist-jwt-2',
                'refresh_token': 'persist-refresh-2',
                'expires_in': 3600,
                'user': <String, dynamic>{
                  'id': 'u-persist',
                  'email': 'reader@example.com',
                },
              }),
              200,
            );
          }
          if (req.url.path.contains('/storage/v1/object/noteflow-reader/')) {
            if (req.method == 'POST' && simulateServer409Once) {
              simulateServer409Once = false;
              return http.Response(
                jsonEncode(<String, dynamic>{
                  'error': 'Duplicate',
                  'message': 'The resource already exists',
                }),
                409,
              );
            }
            return http.Response(jsonEncode(<String, dynamic>{'Key': req.url.path}), 200);
          }
          if (req.url.path.endsWith('/rest/v1/noteflow_cloud_notebooks')) {
            metadataRequests.add((
              url: req.url,
              headers: Map<String, String>.from(req.headers),
            ));
            return http.Response('[]', 200);
          }
          return http.Response('', 200);
        });

    Future<NoteflowController> bootFromDisk() async {
      final ioBackend = IoStorageBackend(directoryProvider: () async => tempDir);
      final repo = LocalNotebookRepository(backend: ioBackend);
      final images = InMemoryImageStorage();
      final audio = InMemoryAudioStorage();
      late NoteflowController ctrl;
      final cloud = CloudReaderSyncService(
        client: buildClient(),
        stateBackend: ioBackend,
        audioStorage: audio,
        imageStorage: images,
        notebookLookup: (String id) => ctrl.findNotebook(id),
        clock: () => now,
        retryDelay: (_) async {},
      );
      ctrl = NoteflowController(
        repository: repo,
        audioStorage: audio,
        imageStorage: images,
        cloudReaderSyncService: cloud,
      );
      await ctrl.initialize();
      return ctrl;
    }

    Future<void> pumpRealIo([bool Function()? condition]) async {
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        if (condition != null && condition()) {
          await tester.pumpAndSettle();
          return;
        }
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
      }
      await tester.pumpAndSettle();
    }

    // Boot 1: Open Settings, Sign In, and close via Cancel (WITHOUT tapping Save).
    final nf1 = (await tester.runAsync(bootFromDisk))!;
    await tester.pumpWidget(NoteFlowApp(key: UniqueKey(), controller: nf1));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('library-settings-button')));
    await tester.pumpAndSettle();
    await _centerScrollTo(
      tester,
      find.byKey(const ValueKey<String>('web-reader-email')),
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('web-reader-email')),
      'reader@example.com',
    );
    await _centerScrollTo(
      tester,
      find.byKey(const ValueKey<String>('web-reader-password')),
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('web-reader-password')),
      'secret-pass',
    );
    await _centerScrollTo(
      tester,
      find.byKey(const ValueKey<String>('web-reader-signin-button')),
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('web-reader-signin-button')),
    );
    await pumpRealIo(
      () =>
          nf1.cloudReaderSyncService.isAuthenticated &&
          find.text('Signed in: reader@example.com').evaluate().isNotEmpty &&
          find.text('Signing In...').evaluate().isEmpty,
    );
    expect(find.text('Signed in: reader@example.com'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await pumpRealIo(
      () => find.byKey(const ValueKey<String>('web-reader-sync-section')).evaluate().isEmpty,
    );
    await tester.runAsync(() => nf1.flush());

    // Unmount widget tree and dispose controller/service completely.
    await tester.pumpWidget(const SizedBox.shrink());
    nf1.dispose();

    // Boot 2: Fresh controller & service initialized from the same tempDir.
    final nf2 = (await tester.runAsync(bootFromDisk))!;
    expect(nf2.cloudReaderSyncService.isAuthenticated, isTrue);
    expect(nf2.cloudReaderSyncService.userEmail, 'reader@example.com');
    expect(nf2.cloudReaderSyncService.hasRefreshToken, isTrue);

    await tester.pumpWidget(NoteFlowApp(key: UniqueKey(), controller: nf2));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('library-settings-button')));
    await tester.pumpAndSettle();
    await _centerScrollTo(
      tester,
      find.byKey(const ValueKey<String>('web-reader-signed-in-email')),
    );
    expect(find.text('Signed in: reader@example.com'), findsOneWidget);

    // Tapping Save must NOT clear or overwrite the active session.
    await tester.tap(find.byKey(const ValueKey<String>('drive-save-button')));
    await pumpRealIo(
      () => find.byKey(const ValueKey<String>('web-reader-sync-section')).evaluate().isEmpty,
    );
    await tester.runAsync(() => nf2.flush());
    expect(nf2.cloudReaderSyncService.isAuthenticated, isTrue);
    expect(nf2.cloudReaderSyncService.userEmail, 'reader@example.com');

    // Verify restored token works and recovers from a server 409 on re-publish.
    simulateServer409Once = true;
    seenAuthTokens.clear();
    bool? publishedOk;
    final publishFuture = nf2.publishAllToCloudReaderNow().then((bool value) {
      publishedOk = value;
    });
    await pumpRealIo(() => publishedOk != null);
    await publishFuture;
    expect(publishedOk, isTrue);
    expect(seenAuthTokens, contains('Bearer persist-jwt-1'));
    expect(metadataRequests, hasLength(1));
    expect(
      metadataRequests.single.url.queryParameters['on_conflict'],
      'user_id,notebook_id',
    );
    expect(
      metadataRequests.single.headers['Prefer'],
      'resolution=merge-duplicates,return=representation',
    );

    await tester.pumpWidget(const SizedBox.shrink());
    nf2.dispose();

    // Boot 3: Cold restart with EXPIRED token while OFFLINE must remain signed in.
    now = now.add(const Duration(hours: 2));
    offlineRefresh = true;
    final nf3 = (await tester.runAsync(bootFromDisk))!;
    addTearDown(nf3.dispose);
    expect(nf3.cloudReaderSyncService.isAuthenticated, isTrue);
    expect(nf3.cloudReaderSyncService.userEmail, 'reader@example.com');

    await tester.pumpWidget(NoteFlowApp(key: UniqueKey(), controller: nf3));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('library-settings-button')));
    await tester.pumpAndSettle();
    await _centerScrollTo(
      tester,
      find.byKey(const ValueKey<String>('web-reader-signed-in-email')),
    );
    expect(find.text('Signed in: reader@example.com'), findsOneWidget);
  });
}
