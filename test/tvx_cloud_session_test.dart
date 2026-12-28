import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/account_workspace_snapshots.dart';
import 'package:tvx_pro/cloud_account.dart';
import 'package:tvx_pro/main.dart';
import 'package:tvx_pro/markets.dart';
import 'package:tvx_pro/storage.dart';
import 'package:tvx_pro/tvx_cloud_client.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('tvx/session');
  late Map<String, String> tokens;
  String? activeId, legacy, failingMethod;
  late List<String> calls;

  setUp(() {
    tokens = {'account-a': 'token-a'};
    activeId = 'account-a';
    legacy = null;
    failingMethod = null;
    calls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          if (call.method == failingMethod) {
            throw PlatformException(code: 'SESSION_STORAGE');
          }
          switch (call.method) {
            case 'readSession':
              final selected = tokens[activeId];
              final oldToken = activeId == null && tokens.isEmpty
                  ? legacy
                  : null;
              tokens.removeWhere((key, value) => key != activeId);
              if (selected == null) activeId = null;
              if (oldToken == null) legacy = null;
              return selected != null
                  ? {'id': activeId, 'token': selected}
                  : oldToken == null
                  ? null
                  : {'token': oldToken};
            case 'writeSession':
              final data = Map<String, dynamic>.from(call.arguments as Map);
              activeId = data['id'] as String;
              tokens = {activeId!: data['token'] as String};
              legacy = null;
              return null;
            case 'clearSession':
              tokens.clear();
              activeId = null;
              legacy = null;
              return null;
          }
          throw MissingPluginException(call.method);
        });
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null),
  );

  Map<String, dynamic> user(String id) => {
    'id': id,
    'name': id,
    'email': '$id@example.test',
  };
  HttpClientResponse authResponse(HttpClientRequest request) {
    final data =
        jsonDecode((request as _FakeHttpRequest).body.toString()) as Map;
    final id = (data['email'] as String).split('@').first;
    return _jsonResponse(200, {
      'token': 'token-${id.split('-').last}',
      'user': user(id),
    });
  }

  TvxCloudClient clientFor(
    FutureOr<HttpClientResponse> Function(HttpClientRequest) respond,
  ) => TvxCloudClient(
    Uri.parse('https://example.test'),
    httpClientFactory: () =>
        _FakeHttpClient((request) async => respond(request)),
  );
  TvxCloudClient healthyClient() => clientFor((request) {
    if (request.uri.path == '/api/auth/login' ||
        request.uri.path == '/api/auth/register') {
      return authResponse(request);
    }
    if (request.uri.path == '/api/auth/me') {
      return _jsonResponse(200, user(activeId!));
    }
    return _jsonResponse(200, {'revision': 0, 'payload': {}, 'linked': false});
  });
  Future<void> login(TvxCloudClient client, String id) async {
    await client.login(
      email: '$id@example.test',
      password: 'synthetic-password',
    );
  }

  test(
    'replacement login and registration require completed explicit logout',
    () async {
      final client = healthyClient();
      await client.restoreSession();
      await expectLater(login(client, 'account-b'), throwsStateError);
      await expectLater(
        client.register(
          email: 'b@example.test',
          password: 'fixture',
          name: 'B',
        ),
        throwsStateError,
      );
      expect(client.user?['id'], 'account-a');
      await client.logout();
      expect(tokens, isEmpty);
      await login(client, 'account-b');
      expect(tokens.keys, ['account-b']);
      client.close();
    },
  );

  for (final selected in [true, false]) {
    test(
      'migration retains only active credential; selected=$selected',
      () async {
        tokens['account-b'] = 'unreadable-dormant-fixture';
        if (!selected) activeId = null;
        final client = healthyClient();
        await client.restoreSession();
        expect(tokens.keys, selected ? ['account-a'] : isEmpty);
        expect(client.signedIn, selected);
        client.close();
      },
    );
  }

  for (final failure in [
    'timeout',
    'socket',
    'malformed',
    '403',
    '503',
    'storage',
  ]) {
    test(
      'transient $failure retains recoverable credential and blocks replacement',
      () async {
        if (failure == 'storage') failingMethod = 'readSession';
        final client = clientFor((request) {
          switch (failure) {
            case 'timeout':
              throw TimeoutException('private-timeout');
            case 'socket':
              throw const SocketException('private-socket');
            case 'malformed':
              return _FakeHttpResponse(200, utf8.encode('{'));
            default:
              return _jsonResponse(int.tryParse(failure) ?? 503, {
                'detail': 'private-response',
              });
          }
        });
        await client.restoreSession();
        expect(client.signedIn, isFalse);
        expect(client.requiresLogout, isTrue);
        expect(tokens['account-a'], 'token-a');
        await expectLater(login(client, 'account-b'), throwsStateError);
        expect(calls, isNot(contains('clearSession')));
        expect(client.sessionMessage, contains('retry'));
        expect(client.sessionMessage, isNot(contains('private-')));
        client.close();
      },
    );
  }

  test(
    'same recoverable session can be retried without replacement login',
    () async {
      var unavailable = true;
      final client = clientFor(
        (request) => unavailable
            ? _jsonResponse(503, {})
            : _jsonResponse(200, user('account-a')),
      );
      await client.restoreSession();
      unavailable = false;
      await client.restoreSession();
      expect(client.user?['id'], 'account-a');
      client.close();
    },
  );

  test(
    'fresh client cannot bypass a stored session with direct login',
    () async {
      final client = healthyClient();
      await expectLater(login(client, 'account-b'), throwsStateError);
      expect(tokens.keys, ['account-a']);
      client.close();
    },
  );

  test(
    'authentication storage failure blocks replacement until explicit cleanup',
    () async {
      tokens.clear();
      activeId = null;
      final client = healthyClient();
      failingMethod = 'writeSession';
      await expectLater(
        login(client, 'account-a'),
        throwsA(isA<PlatformException>()),
      );
      expect(client.signedIn, isFalse);
      expect(client.requiresLogout, isTrue);
      await expectLater(login(client, 'account-b'), throwsStateError);
      failingMethod = null;
      await client.logout();
      await login(client, 'account-b');
      expect(client.user?['id'], 'account-b');
      client.close();
    },
  );

  test(
    'replacement is blocked while explicit logout awaits server completion',
    () async {
      final held = Completer<HttpClientResponse>();
      final started = Completer<void>();
      final client = clientFor((request) {
        if (request.uri.path == '/api/auth/logout') {
          started.complete();
          return held.future;
        }
        return _jsonResponse(200, user('account-a'));
      });
      await client.restoreSession();
      final loggingOut = client.logout();
      await started.future;
      expect(tokens, isEmpty);
      await expectLater(login(client, 'account-b'), throwsStateError);
      held.complete(_jsonResponse(503, {}));
      await loggingOut;
      expect(client.requiresLogout, isFalse);
      expect(client.sessionMessage, contains('Server revocation'));
      client.close();
    },
  );

  test(
    'legacy transient validation keeps credential; validated legacy migrates',
    () async {
      tokens.clear();
      activeId = null;
      legacy = 'legacy-fixture';
      var unavailable = true;
      final client = clientFor(
        (request) => unavailable
            ? _jsonResponse(503, {})
            : _jsonResponse(200, user('account-a')),
      );
      await client.restoreSession();
      expect(legacy, 'legacy-fixture');
      unavailable = false;
      await client.restoreSession();
      expect(tokens, {'account-a': 'legacy-fixture'});
      expect(legacy, isNull);
      client.close();
    },
  );

  test(
    'stored identity mismatch never authenticates another account',
    () async {
      final client = clientFor(
        (request) => _jsonResponse(200, user('account-b')),
      );
      await client.restoreSession();
      expect(client.signedIn, isFalse);
      expect(client.requiresLogout, isTrue);
      expect(tokens.keys, ['account-a']);
      client.close();
    },
  );

  for (final deletionFails in [false, true]) {
    test(
      '401 clears authentication safely; deletion failure=$deletionFails',
      () async {
        if (deletionFails) failingMethod = 'clearSession';
        final client = clientFor(
          (request) => _jsonResponse(401, {'detail': 'private-response'}),
        );
        await client.restoreSession();
        expect(client.signedIn, isFalse);
        expect(client.requiresLogout, deletionFails);
        expect(tokens.isEmpty, !deletionFails);
        expect(client.sessionMessage, contains('Sign in again'));
        for (final sensitive in [
          'token-a',
          'private-response',
          'Bearer',
          'SESSION_STORAGE',
        ]) {
          expect(client.sessionMessage, isNot(contains(sensitive)));
        }
        if (deletionFails) {
          await expectLater(login(client, 'account-b'), throwsStateError);
          failingMethod = null;
          await client.logout();
          expect(tokens, isEmpty);
        }
        client.close();
      },
    );
  }

  test(
    'offline explicit logout clears credential; deletion failure blocks login',
    () async {
      var offline = false;
      final client = clientFor((request) {
        if (offline) throw const SocketException('private-offline');
        return _jsonResponse(200, user('account-a'));
      });
      await client.restoreSession();
      failingMethod = 'clearSession';
      await expectLater(client.logout(), throwsStateError);
      final retained = Map<String, String>.from(tokens);
      tokens.clear();
      await client.restoreSession();
      expect(client.requiresLogout, isTrue);
      tokens.addAll(retained);
      await expectLater(login(client, 'account-b'), throwsStateError);
      expect(tokens.keys, ['account-a']);
      failingMethod = null;
      offline = true;
      await client.logout();
      expect(tokens, isEmpty);
      expect(client.requiresLogout, isFalse);
      client.close();
    },
  );

  for (final status in [200, 401]) {
    test(
      'late old A validation $status cannot replace or revoke later A login',
      () async {
        final held = Completer<HttpClientResponse>();
        var first = true;
        final client = clientFor((request) {
          if (request.uri.path == '/api/auth/login') {
            return authResponse(request);
          }
          if (first) {
            first = false;
            return held.future;
          }
          return _jsonResponse(200, user(activeId ?? 'account-a'));
        });
        final restoring = client.restoreSession();
        await Future<void>.delayed(Duration.zero);
        await client.logout();
        await login(client, 'account-b');
        await client.logout();
        await login(client, 'account-a');
        held.complete(_jsonResponse(status, user('account-a')));
        await restoring;
        expect(client.user?['id'], 'account-a');
        expect(tokens.keys, ['account-a']);
        client.close();
      },
    );
  }

  Map<String, dynamic> snapshot(String owner) => {
    'scripts': {'owner': owner},
    'records': {'tvx_cloud_auto_sync_v1': 'false'},
    'panes': [
      {
        'key': 'Dukascopy:xauusd',
        'frame': owner == 'account-a' ? '1m' : '15m',
        'indicators': [],
        'drawings': [],
      },
    ],
  };
  Future<dynamic> mountTerminal(
    WidgetTester tester,
    TvxCloudClient client,
    _MemoryWorkspace store,
    Map<String, dynamic> initial,
  ) async {
    await tester.pumpWidget(
      TvxApp(
        const [Instrument('XAUUSD', 'Gold', 'Dukascopy', 'xauusd', 'Metal', 2)],
        cloudClient: client,
        store: store,
        initial: initial,
        history: (market, frame, {int? before}) async => [],
      ),
    );
    await tester.pump();
    await tester.pump();
    return tester.allStates.firstWhere(
      (state) => state.runtimeType.toString() == '_TerminalState',
    );
  }

  Map<String, dynamic> initialWorkspace() => {
    ...snapshot('wrong-top-level'),
    'telegramPromptShown': true,
    'accountWorkspaces': {
      'account-a': snapshot('account-a'),
      'account-b': snapshot('account-b'),
    },
  };
  Future<void> terminalLogin(
    dynamic terminal,
    TvxCloudClient client,
    String id,
  ) async {
    await terminal.signOutCloudAccount();
    await login(client, id);
    await terminal.signedInCloudAccount();
  }

  testWidgets(
    'production logout login A B A, missing snapshot and 49-hour restart are isolated',
    (tester) async {
      final client = healthyClient();
      final store = _MemoryWorkspace();
      final dynamic terminal = await mountTerminal(
        tester,
        client,
        store,
        initialWorkspace(),
      );
      expect(terminal.scripts['owner'], 'account-a');
      terminal.scripts['local-edit'] = 'a-only';
      await terminalLogin(terminal, client, 'account-b');
      expect(terminal.panes.first.frame, '15m');
      expect(terminal.scripts['local-edit'], isNull);
      await terminalLogin(terminal, client, 'account-a');
      expect(terminal.scripts['local-edit'], 'a-only');
      await terminalLogin(terminal, client, 'account-empty');
      expect(terminal.scripts, isEmpty);
      expect(terminal.panes.first.frame, '5m');
      await terminalLogin(terminal, client, 'account-b');
      terminal.save();
      final saved = jsonDecode(jsonEncode(store.saved)) as Map<String, dynamic>;
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(hours: 49));
      final dynamic restarted = await mountTerminal(
        tester,
        healthyClient(),
        store,
        saved,
      );
      expect(restarted.scripts['owner'], 'account-b');
      expect(restarted.panes.first.frame, '15m');
      for (final sensitive in [
        'token-a',
        'token-b',
        'synthetic-password',
        'Bearer',
      ]) {
        expect(jsonEncode(store.saved), isNot(contains(sensitive)));
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'failed durable save prevents logout; offline logout preserves outgoing edits',
    (tester) async {
      var offline = false;
      final client = clientFor(
        (request) => offline
            ? throw const SocketException('offline')
            : _jsonResponse(200, user('account-a')),
      );
      final store = _MemoryWorkspace();
      final dynamic terminal = await mountTerminal(
        tester,
        client,
        store,
        initialWorkspace(),
      );
      terminal.scripts['pending'] = 'durable-a';
      store.fail = true;
      await expectLater(
        terminal.signOutCloudAccount() as Future<void>,
        throwsStateError,
      );
      expect(client.signedIn, isTrue);
      expect(tokens.keys, ['account-a']);
      store.fail = false;
      offline = true;
      await terminal.signOutCloudAccount();
      expect(tokens, isEmpty);
      expect(
        store.saved['accountWorkspaces']['account-a']['scripts']['pending'],
        'durable-a',
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final bounceBack in [false, true]) {
    testWidgets(
      'held outgoing PUT cannot hydrate ${bounceBack ? 'later A' : 'B'} after logout login',
      (tester) async {
        final held = Completer<HttpClientResponse>();
        final started = Completer<void>();
        final uploads = <Map<String, dynamic>>[];
        var first = true;
        final client = clientFor((request) {
          if (request.uri.path == '/api/auth/login') {
            return authResponse(request);
          }
          if (request.uri.path == '/api/auth/me') {
            return _jsonResponse(200, user(activeId!));
          }
          if (request.uri.path == '/api/alerts') {
            return _jsonResponse(200, []);
          }
          if (request.method == 'PUT') {
            uploads.add(
              jsonDecode((request as _FakeHttpRequest).body.toString())
                  as Map<String, dynamic>,
            );
            if (first) {
              first = false;
              started.complete();
              return held.future;
            }
          }
          return _jsonResponse(200, {'revision': 0, 'payload': {}});
        });
        final store = _MemoryWorkspace();
        final dynamic terminal = await mountTerminal(
          tester,
          client,
          store,
          initialWorkspace(),
        );
        final syncing = terminal.manualSyncCloudWorkspace() as Future<void>;
        await started.future;
        await terminalLogin(terminal, client, 'account-b');
        if (bounceBack) await terminalLogin(terminal, client, 'account-a');
        final owner = bounceBack ? 'account-a' : 'account-b';
        terminal.scripts['new-edit'] = 'incoming';
        held.complete(_jsonResponse(200, {'revision': 1}));
        await syncing;
        expect(terminal.scripts['owner'], owner);
        expect(terminal.scripts['new-edit'], 'incoming');
        await terminal.manualSyncCloudWorkspace();
        expect(uploads.last['payload']['scripts']['owner'], owner);
        expect(uploads.last['payload']['scripts']['new-edit'], 'incoming');
        expect(
          store.saved['accountWorkspaces'][owner]['scripts']['new-edit'],
          'incoming',
        );
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'logout waits for durable save and keeps edits after failed cloud sync',
    (tester) async {
      var rejectWorkspace = false;
      final client = clientFor((request) {
        if (request.uri.path == '/api/auth/login') return authResponse(request);
        if (request.uri.path == '/api/auth/me') {
          return _jsonResponse(200, user(activeId!));
        }
        return _jsonResponse(rejectWorkspace ? 503 : 200, {
          'revision': 0,
          'payload': {},
        });
      });
      final store = _MemoryWorkspace();
      final dynamic terminal = await mountTerminal(
        tester,
        client,
        store,
        initialWorkspace(),
      );
      terminal.scripts['pending'] = 'keep-a';
      rejectWorkspace = true;
      await expectLater(
        terminal.manualSyncCloudWorkspace() as Future<void>,
        throwsA(isA<TvxCloudException>()),
      );
      final disk = Completer<void>();
      store.pending = disk;
      final loggingOut = terminal.signOutCloudAccount() as Future<void>;
      await tester.pump();
      expect(client.signedIn, isTrue);
      expect(tokens.keys, ['account-a']);
      disk.complete();
      await loggingOut;
      store.pending = null;
      expect(tokens, isEmpty);
      expect(
        store.saved['accountWorkspaces']['account-a']['scripts']['pending'],
        'keep-a',
      );
      await login(client, 'account-b');
      await terminal.signedInCloudAccount();
      expect(terminal.scripts['pending'], isNull);
      expect(
        store.saved['accountWorkspaces']['account-a']['scripts']['pending'],
        'keep-a',
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test('account snapshots copy nested state in both directions', () {
    final snapshots = <String, dynamic>{};
    final source = snapshot('account-a');
    saveAccountWorkspaceSnapshot(snapshots, 'account-a', source);
    source['scripts']['owner'] = 'changed';
    final restored = accountWorkspaceSnapshot(snapshots, 'account-a')!;
    expect(restored['scripts']['owner'], 'account-a');
    restored['scripts']['owner'] = 'changed-again';
    expect(
      accountWorkspaceSnapshot(snapshots, 'account-a')!['scripts']['owner'],
      'account-a',
    );
    expect(accountWorkspaceSnapshot(snapshots, null), isNull);
  });

  Future<dynamic> mountScreen(
    WidgetTester tester,
    TvxCloudClient client,
    List<String?> published,
    List<Map<String, dynamic>> imported,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: CloudAccountScreen(
          client: client,
          workspace: () => const {},
          onRestore: imported.add,
          onSessionChanged: (value) => published.add(value?['id'] as String?),
          onSignedIn: () async {},
          onSignedOut: client.logout,
          onManualSync: () async {},
          autoSyncEnabled: false,
          onAutoSyncChanged: (_) {},
          avatarStyle: 'tvx_mark',
          onAvatarStyleChanged: (_) {},
        ),
      ),
    );
    await tester.pump();
    return tester.state(find.byType(CloudAccountScreen));
  }

  testWidgets(
    'actual account screen has no switcher and visible sign out removes credentials',
    (tester) async {
      final client = healthyClient();
      await client.restoreSession();
      await mountScreen(tester, client, [], []);
      await tester.pumpAndSettle();
      expect(find.text('Saved accounts'), findsNothing);
      expect(find.byIcon(Icons.switch_account), findsNothing);
      await tester.tap(find.text('Sign out'));
      await tester.pumpAndSettle();
      expect(tokens, isEmpty);
      expect(find.text('Sign in'), findsOneWidget);
      expect(find.text('Saved accounts'), findsNothing);
      client.close();
    },
  );

  for (final pendingDialog in [false, true]) {
    for (final incoming in ['account-b', 'account-a']) {
      testWidgets(
        'A preview and pending confirmation cannot import into $incoming; dialog=$pendingDialog',
        (tester) async {
          final client = clientFor((request) {
            if (request.uri.path == '/api/auth/login') {
              return authResponse(request);
            }
            if (request.uri.path == '/api/workspace') {
              return _jsonResponse(200, {
                'revision': 1,
                'payload': {
                  'scripts': {'owner': 'account-a'},
                  'charts': [],
                },
              });
            }
            if (request.uri.path == '/api/auth/me') {
              return _jsonResponse(200, user(activeId!));
            }
            return _jsonResponse(200, {'linked': false});
          });
          await client.restoreSession();
          final imported = <Map<String, dynamic>>[];
          final dynamic screen = await mountScreen(
            tester,
            client,
            [],
            imported,
          );
          await tester.pumpAndSettle();
          await screen.syncDownload();
          expect(screen.preview['scripts']['owner'], 'account-a');
          Future<void>? confirming;
          if (pendingDialog) {
            confirming = screen.restoreCloud() as Future<void>;
            await tester.pumpAndSettle();
          }
          await screen.signOut();
          screen.email.text = '$incoming@example.test';
          screen.password.text = 'synthetic-password';
          await screen.authenticate();
          expect(screen.preview, isNull);
          expect(screen.workspaceRevision, 0);
          expect(screen.linkCode, isNull);
          if (pendingDialog) {
            await tester.tap(find.text('Apply synced items'));
            await tester.pumpAndSettle();
            await confirming;
          } else {
            await screen.restoreCloud();
          }
          expect(imported, isEmpty);
          expect(client.user?['id'], incoming);
          client.close();
        },
      );
    }
  }

  for (final endpoint in ['/api/workspace', '/api/bot/status']) {
    testWidgets(
      'held account-screen $endpoint completion is fenced after logout login',
      (tester) async {
        final held = Completer<HttpClientResponse>();
        final started = Completer<void>();
        var hold = false;
        final client = clientFor((request) {
          if (request.uri.path == '/api/auth/login') {
            return authResponse(request);
          }
          if (request.uri.path == '/api/auth/me') {
            return _jsonResponse(200, user(activeId!));
          }
          if (hold && request.uri.path == endpoint) {
            hold = false;
            started.complete();
            return held.future;
          }
          return _jsonResponse(200, {'linked': false});
        });
        await client.restoreSession();
        final dynamic screen = await mountScreen(tester, client, [], []);
        await tester.pumpAndSettle();
        hold = true;
        final pending =
            (endpoint == '/api/workspace'
                    ? screen.syncDownload()
                    : screen.refreshBot())
                as Future<void>;
        await started.future;
        await client.logout();
        await login(client, 'account-b');
        held.complete(
          _jsonResponse(200, {
            'linked': true,
            'revision': 5,
            'payload': {
              'scripts': {'owner': 'account-a'},
            },
          }),
        );
        await pending;
        await tester.pump();
        expect(screen.preview, isNull);
        expect(screen.workspaceRevision, 0);
        expect(screen.status, isNot('Telegram is linked.'));
        client.close();
      },
    );
  }

  testWidgets(
    'held account-screen me cannot publish old identity after logout login',
    (tester) async {
      final held = Completer<HttpClientResponse>();
      var reads = 0;
      final client = clientFor((request) {
        if (request.uri.path == '/api/auth/login') return authResponse(request);
        if (request.uri.path == '/api/auth/me' && ++reads == 2) {
          return held.future;
        }
        return _jsonResponse(200, user(activeId ?? 'account-a'));
      });
      await client.restoreSession();
      final published = <String?>[];
      final dynamic screen = await mountScreen(tester, client, published, []);
      await screen.signOut();
      screen.email.text = 'account-b@example.test';
      screen.password.text = 'synthetic-password';
      await screen.authenticate();
      held.complete(_jsonResponse(200, user('account-a')));
      await tester.pumpAndSettle();
      expect(published, isNot(contains('account-a')));
      expect(client.user?['id'], 'account-b');
      expect(screen.accountName, 'account-b');
      client.close();
    },
  );
}

HttpClientResponse _jsonResponse(int status, Object body) =>
    _FakeHttpResponse(status, utf8.encode(jsonEncode(body)));

class _MemoryWorkspace extends Workspace {
  _MemoryWorkspace() : super(File('unused-session-test'));
  Map<String, dynamic> saved = {};
  bool fail = false;
  Completer<void>? pending;
  @override
  Future<void> write(Map<String, dynamic> data) async {
    final captured = jsonDecode(jsonEncode(data)) as Map<String, dynamic>;
    if (pending != null) await pending!.future;
    if (fail) throw StateError('synthetic-write-failure');
    saved = captured;
  }
}

class _FakeHttpClient implements HttpClient {
  _FakeHttpClient(this.respond);
  final Future<HttpClientResponse> Function(HttpClientRequest) respond;
  Duration? _connectionTimeout;
  @override
  set connectionTimeout(Duration? value) => _connectionTimeout = value;
  @override
  Duration? get connectionTimeout => _connectionTimeout;
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _FakeHttpRequest(method, url, respond);
  @override
  void close({bool force = false}) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpRequest implements HttpClientRequest {
  _FakeHttpRequest(this.method, this.uri, this.respond);
  @override
  final String method;
  @override
  final Uri uri;
  final Future<HttpClientResponse> Function(HttpClientRequest) respond;
  final body = StringBuffer();
  @override
  final HttpHeaders headers = _FakeHttpHeaders();
  @override
  bool followRedirects = true;
  @override
  Future<HttpClientResponse> close() => respond(this);
  @override
  void write(Object? object) => body.write(object);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpHeaders implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
  @override
  set contentType(ContentType? value) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpResponse extends Stream<List<int>>
    implements HttpClientResponse {
  _FakeHttpResponse(this.statusCode, this.data);
  @override
  final int statusCode;
  final List<int> data;
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream<List<int>>.value(data).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
