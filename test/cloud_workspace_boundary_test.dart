import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/chart.dart';
import 'package:tvx_pro/chart_tools.dart';
import 'package:tvx_pro/drawing_settings.dart';
import 'package:tvx_pro/main.dart';
import 'package:tvx_pro/markets.dart';
import 'package:tvx_pro/storage.dart';
import 'package:tvx_pro/tvx_cloud_client.dart';

class _TrackedWorkspace extends Workspace {
  _TrackedWorkspace(super.file);

  final writes = <(Map<String, dynamic>, Completer<void>)>[];
  Map<String, dynamic> committed = {};
  bool failWrites = false;

  @override
  Future<void> write(Map<String, dynamic> data) {
    final completion = Completer<void>();
    writes.add((
      jsonDecode(jsonEncode(data)) as Map<String, dynamic>,
      completion,
    ));
    return completion.future;
  }

  Future<void> flush(WidgetTester tester) async {
    while (writes.isNotEmpty) {
      final (snapshot, completion) = writes.removeAt(0);
      if (failWrites) {
        completion.completeError(
          const FileSystemException('Fixture write failure'),
        );
        continue;
      }
      await tester.runAsync(() => super.write(snapshot));
      committed = snapshot;
      completion.complete();
    }
  }
}

class _Cloud extends HttpOverrides {
  final alerts = <Map<String, dynamic>>[];
  final requests = <String>[];
  final uploads = <Map<String, dynamic>>[];
  Map<String, dynamic> payload = {};
  int revision = 0;
  int resetGeneration = 0;
  int matches = 0;
  String accountId = 'a';
  String loginId = 'b';
  int getStatus = 200;
  int putStatus = 200;
  final putStatuses = <int>[];
  Completer<void>? heldRead;
  Completer<void>? heldWrite;
  Future<void> Function()? beforeWorkspace;

  @override
  HttpClient createHttpClient(SecurityContext? context) => _Client(this);

  Future<HttpClientResponse> respond(_Request request) async {
    final path = request.uri.path;
    if (!path.startsWith('/api/')) return _Response(200, []);
    requests.add('${request.method} $path');
    if (path == '/api/auth/me') {
      return _Response(200, {
        'resetGeneration': resetGeneration,
        'id': accountId,
        'name': 'Fixture $accountId',
        'email': '$accountId@example.invalid',
      });
    }
    if (path == '/api/auth/login') {
      accountId = loginId;
      return _Response(200, {
        'token': 'fixture-$loginId',
        'user': {
          'id': loginId,
          'name': 'Fixture',
          'email': '$loginId@example.invalid',
        },
      });
    }
    if (path == '/api/auth/logout') return _Response(200, {});
    final generation = (request.headers as _Headers).resetGeneration;
    if (path == '/api/account/reset') {
      final data = jsonDecode(request.body.toString());
      if (data['password'] != 'fixture' || data['confirmation'] != 'RESET') {
        return _Response(403, {});
      }
      if (generation != resetGeneration) return _Response(412, {});
      payload = {'version': 1};
      alerts.clear();
      return _Response(200, {
        'revision': ++revision,
        'resetGeneration': ++resetGeneration,
      });
    }
    if (path == '/api/alerts') return _Response(200, alerts);
    if (path == '/api/bot/status') return _Response(200, {'linked': false});
    if (path != '/api/workspace') {
      throw StateError('Unexpected fake endpoint: $path');
    }
    await beforeWorkspace?.call();
    if (request.method == 'GET') {
      if (revision > 0 &&
          getStatus == 200 &&
          heldRead == null &&
          (request.headers as _Headers).digest == workspaceDigest(payload)) {
        matches++;
        return _Response(200, {
          'revision': revision,
          'unchanged': true,
          'resetGeneration': resetGeneration,
        });
      }
      final result = _Response(getStatus, {
        'resetGeneration': resetGeneration,
        'revision': revision,
        'payload': jsonDecode(jsonEncode(payload)),
      });
      await heldRead?.future;
      return result;
    }
    final body = jsonDecode(request.body.toString()) as Map<String, dynamic>;
    uploads.add(body);
    await heldWrite?.future;
    if (generation != resetGeneration) return _Response(412, {});
    final status = putStatuses.isEmpty ? putStatus : putStatuses.removeAt(0);
    if (status == 200) {
      revision++;
      payload = body['payload'] as Map<String, dynamic>;
    }
    return _Response(status, {
      'revision': revision,
      'payload': payload,
      'resetGeneration': resetGeneration,
    });
  }
}

class _Client implements HttpClient {
  _Client(this.cloud);
  final _Cloud cloud;
  @override
  Duration? connectionTimeout;
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _Request(cloud, method, url);
  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);
  @override
  void close({bool force = false}) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Headers implements HttpHeaders {
  String? digest;
  int? resetGeneration;
  @override
  ContentType? contentType;
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    if (name == 'x-tvx-workspace-sha256') digest = value as String;
    if (name == 'x-tvx-reset-generation') {
      resetGeneration = int.parse(value as String);
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Request implements HttpClientRequest {
  _Request(this.cloud, this.method, this.uri);
  final _Cloud cloud;
  @override
  final String method;
  @override
  final Uri uri;
  final body = StringBuffer();
  @override
  final HttpHeaders headers = _Headers();
  @override
  bool followRedirects = false;
  @override
  void write(Object? object) => body.write(object);
  @override
  Future<HttpClientResponse> close() => cloud.respond(this);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Response extends Stream<List<int>> implements HttpClientResponse {
  _Response(this.statusCode, Object body)
    : bytes = utf8.encode(jsonEncode(body));
  @override
  final int statusCode;
  final List<int> bytes;
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream.value(bytes).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _EventClient extends TvxCloudClient {
  _EventClient() : super(Uri.parse('https://fixture.invalid'));

  void Function()? refresh;

  @override
  void connectUpdates(void Function() callback) => refresh = callback;

  @override
  void disconnectUpdates() => refresh = null;
}

class _TerminalFixture {
  _TerminalFixture(this.tester, this.store, this.cloud, this.markets);
  final WidgetTester tester;
  final _TrackedWorkspace store;
  final _Cloud cloud;
  final List<Instrument> markets;
  dynamic state;

  static Future<_TerminalFixture> create(WidgetTester tester) async {
    final markets = (await tester.runAsync(loadMarkets))!;
    final directory = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('tvx-sync-boundary-'),
    ))!;
    addTearDown(() => directory.delete(recursive: true));
    final cloud = _Cloud();
    final previous = HttpOverrides.current;
    HttpOverrides.global = cloud;
    addTearDown(() => HttpOverrides.global = previous);
    const channel = MethodChannel('tvx/session');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'readSession') {
        return {'id': 'a', 'token': 'fixture-a'};
      }
      return null;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    return _TerminalFixture(
      tester,
      _TrackedWorkspace(File('${directory.path}/workspace.json')),
      cloud,
      markets,
    );
  }

  Future<void> mount([Map<String, dynamic>? saved]) async {
    await tester.pumpWidget(
      TvxApp(
        markets,
        cloudClient: _EventClient(),
        store: store,
        initial:
            saved ??
            {
              'telegramPromptShown': true,
              'records': {'tvx_cloud_auto_sync_v1': 'false'},
            },
        history: (market, frame, {int? before}) async => [
          for (var index = 0; index < 20; index++)
            Candle(index * 300, 100, 102, 99, 101, 2),
        ],
      ),
    );
    state = tester.state(
      find.byWidgetPredicate(
        (widget) => widget.runtimeType.toString() == '_Terminal',
      ),
    );
    await drain();
    expect(state.cloudClient.signedIn, isTrue);
  }

  Future<void> drain() async {
    for (var pass = 0; pass < 8; pass++) {
      await tester.pump();
      await store.flush(tester);
    }
  }

  Future<void> sync() async {
    final Future<void> pending = state.syncWorkspace(manual: true);
    await drain();
    await pending;
  }

  Future<void> seedWorkspace() async {
    await mount();
    state.change(() {
      state.watchlists['Metals'] = <String>{'Dukascopy:xauusd'};
      state.listName = 'Metals';
      state.p.starredFrames.add('15m');
      state.p.starredStyles.add('Line');
      state.starredDrawingTools.add('ray');
      state.p.activeIndicators.add('sma20');
      state.p.replaceDrawings(<ChartDrawing>[
        ChartDrawing('hline', [ChartPoint(300, 101)], width: 3),
      ]);
    });
    await sync();
    await close();
  }

  Future<Map<String, dynamic>> disk() async =>
      (await tester.runAsync(() => Workspace(store.file).read()))!;

  Future<void> close() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await store.flush(tester);
  }
}

void main() {
  testWidgets('replay saves separately, survives restart and never replaces the live chart', (tester) async {
    final fixture = await _TerminalFixture.create(tester);
    await fixture.mount();
    final state = fixture.state;
    state.open(fixture.markets.firstWhere((market) => market.key == 'Dukascopy:xauusd'), frame:'5m');
    await fixture.drain();
    final live = state.p;
    live.view.pan = 4.0;
    live.replaceDrawings(<ChartDrawing>[const ChartDrawing('hline',[ChartPoint(300,101)])]);
    state.selectReplay();
    expect(state.p, isNot(same(live)));
    expect(state.p.drawings, isEmpty);
    state.startReplay(2);
    final first = state.book.activeReplayId;
    await state.commitDrawing(state.p, const ChartDrawing('hline',[ChartPoint(300,98)]),allowContext:true);
    await fixture.sync();
    final cloud = fixture.cloud.payload;
    expect(cloud['charts'].first['drawings'].single['points'].first['price'],101);
    final session=cloud['backtests'].single;
    expect(session['nativeDrawings'].single['backtestSessionId'],first);
    expect(session['chartState'],isNot(contains('drawings')));
    expect(session['replayData'],isNot(contains('bars')));
    state.exitReplay();
    expect(state.p,same(live));
    expect(state.p.view.pan,4);
    expect(state.p.undo,isNotEmpty);
    state.selectReplay();
    state.startReplay(3);
    expect(state.p.drawings,isEmpty);
    expect(state.book.activeReplayId,isNot(first));
    state.exitReplay();
    await state.resumeSession(state.book.sessions.first);
    await fixture.drain();
    expect(state.p.drawings.single.sessionId,first);
    expect(state.p.drawings.single.points.first.price,98);
    final disk=await fixture.disk();
    await fixture.close();
    await fixture.mount(disk);
    expect(fixture.state.replay,isTrue);
    expect(fixture.state.p.drawings.single.sessionId,first);
    fixture.state.exitReplay();
    expect(fixture.state.p.drawings.single.points.first.price,101);
    await fixture.close();
  });

  testWidgets('failed reset save must retry before acknowledging sync', (
    tester,
  ) async {
    final fixture = await _TerminalFixture.create(tester);
    await fixture.seedWorkspace();
    await fixture.mount();
    await fixture.sync();
    final state = fixture.state;
    fixture.store.failWrites = true;
    final failed = expectLater(
      state.resetAccountData('fixture', 'RESET') as Future<void>,
      throwsA(isA<FileSystemException>()),
    );
    await fixture.drain();
    await failed;
    expect(state.workspaceStatus.value, contains('Local save failed'));
    fixture.store.failWrites = false;
    await fixture.sync();
    final disk = await fixture.disk();
    expect(disk['accountWorkspaces']['a']['resetGeneration'], 1);
    expect(disk['panes'].first['drawings'], isEmpty);
    expect(fixture.cloud.uploads, hasLength(1));
    await fixture.close();
  });

  testWidgets(
    'repairs five cloud panes once, keeping drawings from every group',
    (tester) async {
      final fixture = await _TerminalFixture.create(tester);
      await fixture.seedWorkspace();
      final cloud = fixture.cloud;
      final charts = cloud.payload['charts'] as List;
      final first = charts.first as Map;
      for (var index = 1; index < 5; index++) {
        charts.add({...first, 'syncId': 'legacy-$index'});
      }
      final other = fixture.markets.firstWhere(
        (market) => market.key == 'Dukascopy:xauusd',
      );
      charts.last['style'] = 'Line';
      charts.last['drawings'] = [
        {...first['drawings'].first as Map, 'width': 5, 'visible': false},
      ];
      charts.last['savedDrawings'] = {
        other.key: [
          ChartDrawing('hline', [ChartPoint(400, 119)]).toJson(),
        ],
      };
      cloud.putStatuses.addAll([409, 200]);
      await fixture.mount();
      await fixture.sync();
      final state = fixture.state;
      expect(state.workspaceStatus.value, contains('Synced successfully'));
      expect(cloud.payload['charts'], hasLength(4));
      expect(state.savedLayouts.values.single['panes'].single['style'], 'Line');
      expect(state.p.drawings, hasLength(2));
      expect(state.p.drawings.last.original['visible'], false);
      expect(state.p.savedDrawings[other.key].single.points.single.price, 119);
      expect(cloud.uploads, hasLength(3));
      await fixture.sync();
      expect(cloud.uploads, hasLength(3));
      state.change(() => state.p.replaceDrawings(<ChartDrawing>[]));
      await fixture.sync();
      expect(cloud.payload['charts'].first['drawings'], isEmpty);
      for (final pane in state.panes) {
        expect(pane.drawings, isEmpty);
      }
      final saved = await fixture.disk();
      await fixture.close();
      await fixture.mount(saved);
      expect(fixture.state.p.savedDrawings[other.key], hasLength(1));
      expect(fixture.state.savedLayouts, hasLength(1));
      await fixture.close();
    },
  );

  testWidgets('socket and manual pulls never navigate or replace a live view', (
    tester,
  ) async {
    final fixture = await _TerminalFixture.create(tester);
    await fixture.seedWorkspace();
    await fixture.mount({'telegramPromptShown': true});
    final state = fixture.state;
    final previous = state.p.m.key;
    final id = state.p.syncId;
    final gold = fixture.markets.firstWhere(
      (market) => market.key == 'Dukascopy:xauusd',
    );
    state.open(gold, frame: '15m');
    await fixture.drain();
    final live = state.p;
    expect(live.syncId, id);
    live.view.pan = 7.0;
    live.view.spacing = 11.0;
    final bars = live.bars;
    final chart = fixture.cloud.payload['charts'].first;
    chart['syncId'] = 'old-device';
    chart['frame'] = '1h';
    chart['style'] = 'Line';
    chart['savedDrawings'][gold.key] = [
      ChartDrawing('hline', [ChartPoint(400, 112)]).toJson(),
    ];
    fixture.cloud.payload['layout'] = 'Stacked';
    fixture.cloud.payload['activePane'] = 1;
    fixture.cloud.payload['charts'].add({...chart as Map, 'syncId': 'second'});
    fixture.cloud.revision++;
    state.cloudClient.refresh();
    await fixture.drain();
    await fixture.sync();
    expect(state.p, same(live));
    expect(live.bars, same(bars));
    expect(live.m.key, gold.key);
    expect(live.frame, '15m');
    expect(live.style, 'Line');
    expect(live.view.pan, 7);
    expect(live.view.spacing, 11);
    expect(live.drawings.single.points.single.price, 112);
    expect(live.savedDrawings[previous], hasLength(1));
    expect(state.tab, 1);
    expect(state.layout, 'Single');
    expect(state.active, 0);
    expect(fixture.cloud.payload['charts'], hasLength(2));
    await fixture.close();
  });

  testWidgets(
    'profile reset requires exact confirmation and the correct password',
    (tester) async {
      final fixture = await _TerminalFixture.create(tester);
      await fixture.seedWorkspace();
      await fixture.mount();
      await fixture.sync();
      final state = fixture.state;
      await expectLater(
        state.resetAccountData('bad', 'RESET') as Future<void>,
        throwsA(isA<TvxCloudException>()),
      );
      expect(state.p.drawings, hasLength(1));
      state.change(() => state.scripts['pending'] = 'old');
      unawaited(state.cloudAccount() as Future<void>);
      await tester.pumpAndSettle();
      final danger = find.text('Reset all account data');
      await tester.scrollUntilVisible(
        danger,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(danger);
      await tester.pumpAndSettle();
      final fields = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(fields.first, 'fixture');
      await tester.enterText(fields.last, 'reset');
      await tester.pump();
      final button = find.widgetWithText(FilledButton, 'Delete permanently');
      expect(tester.widget<FilledButton>(button).onPressed, isNull);
      await tester.enterText(fields.last, 'RESET');
      await tester.pump();
      await tester.tap(button);
      await fixture.drain();
      await tester.pumpAndSettle();
      expect(state.cloudClient.signedIn, isTrue);
      expect(state.cloudClient.resetGeneration, 1);
      expect(state.scripts, isEmpty);
      expect(state.p.drawings, isEmpty);
      expect(state.p.starredFrames, isEmpty);
      expect(state.starredDrawingTools, isEmpty);
      expect(state.pinned, isEmpty);
      expect(fixture.cloud.payload, {'version': 1});
      final saved = await fixture.disk();
      expect(saved['accountWorkspaces']['a']['workspaceDirty'], false);
      expect(saved['accountWorkspaces']['a']['resetGeneration'], 1);
      expect(jsonEncode(saved), isNot(contains('fixture')));
      await fixture.close();
    },
  );

  testWidgets('reset during an old PUT cannot republish pending edits', (
    tester,
  ) async {
    final fixture = await _TerminalFixture.create(tester);
    await fixture.mount();
    final state = fixture.state;
    state.change(() => state.scripts['pending'] = 'stale');
    final held = fixture.cloud.heldWrite = Completer<void>();
    final Future<void> outgoing = state.syncWorkspace(manual: true);
    await fixture.drain();
    expect(fixture.cloud.uploads, hasLength(1));
    final Future<void> reset = state.resetAccountData('fixture', 'RESET');
    await fixture.drain();
    await reset;
    held.complete();
    await fixture.drain();
    await outgoing;
    expect(fixture.cloud.payload, {'version': 1});
    expect(state.scripts, isEmpty);
    state.change(() => state.scripts['new'] = 'fresh');
    await fixture.sync();
    expect(fixture.cloud.payload['scripts'], {'new': 'fresh'});
    await fixture.close();
  });

  testWidgets(
    'reset fences pending edits on reconnect and keeps other accounts',
    (tester) async {
      final fixture = await _TerminalFixture.create(tester);
      await fixture.seedWorkspace();
      final saved = await fixture.disk();
      saved['accountWorkspaces']['b'] = {
        'scripts': {'keep': 'other'},
      };
      saved['guestWorkspace'] = {
        'scripts': {'keep': 'guest'},
      };
      await fixture.mount(saved);
      final state = fixture.state;
      state.change(() {
        state.scripts['pending'] = 'discard';
        state.book.paper.add(<String, dynamic>{'id': 'old-paper'});
      });
      await fixture.drain();
      fixture.cloud.resetGeneration++;
      fixture.cloud.payload = {
        'version': 1,
        'scripts': {'after': 'new'},
      };
      fixture.cloud.revision++;
      await fixture.sync();
      expect(fixture.cloud.uploads, hasLength(1));
      expect(state.book.paper, isEmpty);
      expect(state.p.drawings, isEmpty);
      expect(state.scripts, {'after': 'new'});
      final disk = await fixture.disk();
      expect(disk['accountWorkspaces']['b']['scripts']['keep'], 'other');
      expect(disk['guestWorkspace']['scripts']['keep'], 'guest');
      expect(disk['accountWorkspaces']['a']['workspaceDirty'], false);
      await fixture.close();
      await fixture.mount(disk);
      expect(fixture.state.scripts, {'after': 'new'});
      await fixture.close();
    },
  );

  testWidgets(
    'restores custom symbols, saved drawings and one alert per pane without uploading overlays',
    (tester) async {
      final fixture = await _TerminalFixture.create(tester);
      await fixture.seedWorkspace();
      final payload = fixture.cloud.payload;
      const custom = Instrument(
        'TVXUSDT',
        'Test',
        'Binance',
        'TVXUSDT',
        'Crypto',
        3,
      );
      payload['customMarkets'].add(custom.toJson());
      payload['watchlists']['Metals'].add(custom.key);
      final chart = payload['charts'].first;
      final market = fixture.markets.firstWhere(
        (item) => item.key == chart['key'],
      );
      chart['savedDrawings'][custom.key] = [
        ChartDrawing(
          'hline',
          [ChartPoint(400, 105)],
          width: 4,
          style: 'dotted',
        ).toJson(),
      ];
      payload['savedLayouts']['Saved'] = {
        'layout': 'Single',
        'active': 0,
        'panes': [chart],
      };
      payload['charts'].add({...chart as Map, 'syncId': 'other'});
      payload['layout'] = 'Stacked';
      fixture.cloud.alerts.add({
        'id': 'remote-alert',
        'market_id': market.key,
        'symbol': market.symbol,
        'direction': 'above',
        'target_price': 120,
        'status': 'active',
      });
      await fixture.mount();
      for (var pass = 0; pass < 2; pass++) {
        final Future<void> pending = fixture.state.manualSyncCloudWorkspace();
        await fixture.drain();
        await pending;
        for (final pane in fixture.state.panes) {
          expect(pane.drawings, hasLength(2));
          expect(pane.drawings.first.width, 3);
          expect(pane.drawings.last.original['cloudAlertId'], 'remote-alert');
          expect(pane.savedDrawings[custom.key].single.style, 'dotted');
        }
      }
      expect(fixture.cloud.uploads, hasLength(1));
      final saved = await fixture.disk();
      expect(saved['accountWorkspaces']['a']['workspaceDirty'], isFalse);
      await fixture.close();
      await fixture.mount(saved);
      expect(fixture.state.watch.last.key, custom.key);
      expect(
        fixture.state.savedLayouts['Saved']['panes'].single['drawings'],
        hasLength(1),
      );
      expect(fixture.state.p.savedDrawings[custom.key].single.width, 4);
      await fixture.close();
    },
  );

  testWidgets(
    'a failed apply write stays retryable and cannot report success',
    (tester) async {
      final fixture = await _TerminalFixture.create(tester);
      await fixture.seedWorkspace();
      await fixture.mount();
      fixture.cloud.beforeWorkspace = () async =>
          fixture.store.failWrites = true;
      final Future<void> pending = fixture.state.syncWorkspace(manual: true);
      final failed = expectLater(pending, throwsA(isA<FileSystemException>()));
      await fixture.drain();
      await failed;
      expect(fixture.state.workspaceStatus.value, contains('Sync failed'));
      expect(
        (await fixture.disk())['accountWorkspaces']['a']['cloudBase'],
        isNull,
      );
      fixture.cloud.beforeWorkspace = null;
      fixture.store.failWrites = false;
      await fixture.sync();
      expect(
        (await fixture.disk())['accountWorkspaces']['a']['listName'],
        'Metals',
      );
      expect(
        fixture.state.workspaceStatus.value,
        contains('Synced successfully'),
      );
      await fixture.close();
    },
  );

  testWidgets(
    'confirmed import applies and saves the latest revision with auto sync off',
    (tester) async {
      final fixture = await _TerminalFixture.create(tester);
      await fixture.seedWorkspace();
      await fixture.mount();
      final state = fixture.state;
      unawaited(state.cloudAccount() as Future<void>);
      await tester.pumpAndSettle();
      for (final label in ['Check cloud workspace', 'Review and import']) {
        await tester.scrollUntilVisible(
          find.text(label),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }
      expect(state.listName, 'Watchlist');
      fixture.cloud.payload['globalFavorites']['timeframes'] = ['1h'];
      fixture.cloud.revision++;
      await tester.tap(find.text('Apply synced items'));
      await fixture.drain();
      await tester.pumpAndSettle();
      expect(state.workspaceStatus.value, '✓ Synced successfully');
      await tester.pump(const Duration(seconds: 10));
      expect(state.workspaceStatus.value, isEmpty);
      expect(state.p.starredFrames, {'1h'});
      expect(state.starredDrawingTools, contains('ray'));
      expect(state.listName, 'Metals');
      expect(
        (await fixture.disk())['accountWorkspaces']['a']['listName'],
        'Metals',
      );
      expect(fixture.cloud.uploads, hasLength(1));
      await fixture.close();
    },
  );

  testWidgets(
    'event refresh applies reverse edits to named lists and shared stars without an echo',
    (tester) async {
      final fixture = await _TerminalFixture.create(tester);
      await fixture.seedWorkspace();
      final firstPhone = await fixture.disk();
      final payload = fixture.cloud.payload;
      payload['charts'].add({
        ...payload['charts'].first as Map,
        'syncId': 'second',
      });
      payload['layout'] = 'Stacked';
      payload['activePane'] = 1;
      await fixture.mount();
      await fixture.sync();
      final second = fixture.state;
      expect(second.panes.length, 2);
      second.change(() {
        second.p.starredFrames.remove('15m');
        second.p.starredStyles.remove('Line');
        second.starredDrawingTools.remove('ray');
        second.watchlists.remove('Metals');
        second.watchlists['Forex'] = <String>{
          'Dukascopy:eurusd',
          'Dukascopy:xauusd',
        };
        second.listName = 'Forex';
        second.p.drawings.add(
          ChartDrawing(
            'hline',
            [ChartPoint(300, 105)],
            original: {'alert': true, 'alertId': 'local-marker'},
          ),
        );
      });
      expect(second.panes.first.starredFrames, isEmpty);
      await fixture.sync();
      expect(
        jsonEncode(fixture.cloud.payload),
        isNot(contains('local-marker')),
      );
      await fixture.close();
      final edited = jsonDecode(jsonEncode(fixture.cloud.payload));
      fixture.cloud.payload = firstPhone['accountWorkspaces']['a']['cloudBase'];
      firstPhone['records']['tvx_cloud_auto_sync_v1'] = 'true';
      await fixture.mount(firstPhone);
      expect(fixture.state.listName, 'Metals');
      fixture.cloud.payload = edited;
      fixture.cloud.revision++;
      fixture.state.cloudClient.refresh();
      await fixture.drain();
      expect(fixture.state.listName, 'Forex');
      expect(fixture.state.watchlists.keys, isNot(contains('Metals')));
      expect(fixture.state.pinned.toList(), [
        'Dukascopy:eurusd',
        'Dukascopy:xauusd',
      ]);
      expect(fixture.state.starredDrawingTools, isEmpty);
      expect(fixture.state.panes.first.starredFrames, isEmpty);
      expect(fixture.state.p.starredStyles, isEmpty);
      expect(fixture.cloud.uploads, hasLength(2));
      await fixture.close();
    },
  );

  testWidgets(
    'malformed sections remain retryable without blocking good records or losing cloud data',
    (tester) async {
      final fixture = await _TerminalFixture.create(tester);
      await fixture.seedWorkspace();
      final payload = fixture.cloud.payload;
      payload['charts'].first['drawings'].add({'tool': 'broken'});
      payload['backtests'].add({'id': 'bad-ledger'});
      await fixture.mount();
      await fixture.sync();
      expect(fixture.state.listName, 'Metals');
      expect(fixture.state.p.drawings.single.width, 3);
      expect(fixture.state.workspaceStatus.value, contains('Partially synced'));
      fixture.state.change(() => fixture.state.p.starredFrames.add('1h'));
      await fixture.sync();
      final updated = fixture.cloud.payload;
      expect(updated['globalFavorites']['timeframes'], contains('1h'));
      expect(updated['charts'].first['drawings'].last['tool'], 'broken');
      expect(updated['backtests'].single['id'], 'bad-ledger');
      expect(fixture.state.workspaceStatus.value, contains('Partially synced'));
      updated['charts'].first['drawings'].removeLast();
      updated['backtests'].clear();
      fixture.cloud.revision++;
      await fixture.sync();
      expect(
        fixture.state.workspaceStatus.value,
        contains('Synced successfully'),
      );
      expect(
        (await fixture.disk())['accountWorkspaces']['a']['workspaceDirty'],
        isFalse,
      );
      await fixture.close();
    },
  );

  testWidgets(
    'an unrelated pending edit before first pull does not replace cloud charts or list selection',
    (tester) async {
      final fixture = await _TerminalFixture.create(tester);
      await fixture.seedWorkspace();
      await fixture.mount();
      fixture.state.change(() => fixture.state.records['tv_theme'] = 'edited');
      await fixture.sync();
      expect(fixture.state.listName, 'Metals');
      expect(fixture.state.p.drawings.single.width, 3);
      expect(fixture.cloud.payload['charts'], hasLength(1));
      expect(fixture.cloud.payload['records']['tv_theme'], 'edited');
      await fixture.close();
    },
  );

  testWidgets(
    'fresh login applies stars, watchlists and drawings despite legacy alert markers',
    (tester) async {
      final fixture = await _TerminalFixture.create(tester);
      await fixture.seedWorkspace();
      final chart = fixture.cloud.payload['charts'].first;
      final marker = {
        ...ChartDrawing('hline', [
          ChartPoint(300, 105),
        ], style: 'dotted').toJson(),
        'id': 'legacy',
        'alert': true,
        'alertId': 'local',
        'cloudAlertId': 'remote',
        'alertStatus': 'triggered',
      };
      chart['drawings'].add(marker);
      chart['savedDrawings']['Dukascopy:xauusd'] = [marker];
      await fixture.mount();
      await fixture.state.cloudClient.logout();
      fixture.cloud.loginId = 'a';
      await fixture.state.cloudClient.login(
        email: 'a@example.invalid',
        password: 'fixture',
      );
      fixture.state.records['tvx_cloud_auto_sync_v1'] = 'true';
      final Future<void> login = fixture.state.signedInCloudAccount();
      await fixture.drain();
      await login;
      expect(fixture.state.listName, 'Metals');
      expect(fixture.state.watch.single.key, 'Dukascopy:xauusd');
      expect(fixture.state.p.starredFrames, contains('15m'));
      expect(fixture.state.p.starredStyles, contains('Line'));
      expect(fixture.state.starredDrawingTools, contains('ray'));
      expect(fixture.state.p.activeIndicators, contains('sma20'));
      expect(fixture.state.p.drawings.single.width, 3);
      expect(fixture.state.p.savedDrawings, isEmpty);
      final saved = await fixture.disk();
      expect(saved['accountWorkspaces']['a']['listName'], 'Metals');
      await fixture.close();
      await fixture.mount(saved);
      expect(fixture.state.p.drawings.single.width, 3);
      expect(fixture.state.listName, 'Metals');
      await fixture.close();
    },
  );

  testWidgets(
    'second client restores a saved ledger without local candle caches',
    (tester) async {
      final fixture = await _TerminalFixture.create(tester);
      await fixture.mount();
      Future<void> sync() async {
        final Future<void> pending = fixture.state.syncWorkspace(manual: true);
        await fixture.drain();
        await pending;
      }

      final book = fixture.state.book;
      final id = book.startReplay(
        fixture.state.p.m,
        '5m',
        Candle(300, 100, 102, 99, 101, 2),
      );
      final bars = [
        [300, 100, 102, 99, 101, 2],
      ];
      book.captureReplaySession(
        id,
        chartState: <String, dynamic>{
          'comparisonBars': {'test': bars},
          'replayView': {'bars': bars},
        },
        nativeDrawings: <Map<String, dynamic>>[],
        replayData: <String, dynamic>{
          'bars': bars,
          'cursor': 1,
          'offline': false,
          'barsFile': 'private',
        },
      );
      book.finishReplay();
      await sync();
      final remote = fixture.cloud.payload['backtests'].single;
      expect(remote['replayBar']['time'], 300);
      expect(remote['replayData'], {
        'offline': false,
        'portable': true,
        'reviewTime': 300,
      });
      expect(remote['chartState'], isEmpty);
      expect(book.sessions.single['replayData']['bars'], bars);
      await fixture.close();
      await fixture.mount();
      await sync();
      expect(fixture.state.book.sessions.single['id'], id);
      expect(fixture.state.book.activeReplayId, isNull);
      expect(fixture.state.book.sessions.single['replayData']['bars'], isNull);
      await fixture.close();
    },
  );

  test('workspace SHA-256 matches Rust across key order and JSON types', () {
    expect(
      workspaceDigest({
        'z': '🌐',
        'a': [3, 1.5, true, false, null],
      }),
      '2c2d4e2d0831590ba7e6eeb6ae46f2b43e2603640a0303c5a1ff503c8d5397ac',
    );
  });

  testWidgets('digest skips unchanged downloads without dropping edits', (
    tester,
  ) async {
    final fixture = await _TerminalFixture.create(tester);
    await fixture.mount();
    Future<void> sync() async {
      final Future<void> pending = fixture.state.syncWorkspace(manual: true);
      await fixture.drain();
      await pending;
    }

    await sync();
    await sync();
    expect(fixture.cloud.matches, 1);
    expect(fixture.cloud.uploads, hasLength(1));
    fixture.state.change(() => fixture.state.records['tv_theme'] = 'edited');
    await sync();
    expect(fixture.cloud.matches, 2);
    expect(fixture.cloud.uploads, hasLength(2));
    fixture.cloud.payload['records']['tv_theme'] = 'remote';
    fixture.cloud.revision++;
    await sync();
    expect(fixture.cloud.matches, 2);
    expect(fixture.state.records['tv_theme'], 'remote');
    await fixture.close();
  });
  testWidgets(
    'real favorite and selection callbacks persist and auto dispatch',
    (tester) async {
      final fixture = await _TerminalFixture.create(tester);
      await fixture.mount();
      unawaited(fixture.state.draw() as Future<void>);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Add Ray to favorites'));
      await tester.pump(const Duration(milliseconds: 300));
      await fixture.drain();
      expect(
        (await fixture.disk())['records']['tvx_starred_drawing_tools_v1'],
        contains('ray'),
      );
      await tester.tap(find.byTooltip('Remove Ray from favorites'));
      await tester.pump(const Duration(milliseconds: 300));
      await fixture.drain();
      expect(
        (await fixture.disk())['records']['tvx_starred_drawing_tools_v1'],
        '[]',
      );
      await tester.tap(find.text('Ray').last);
      await tester.pumpAndSettle();
      await fixture.drain();
      expect((await fixture.disk())['panes'].first['drawingTool'], 'ray');
      unawaited(fixture.state.frames() as Future<void>);
      await tester.pumpAndSettle();
      final dynamic picker = tester.widget(
        find.byWidgetPredicate(
          (widget) => widget.runtimeType.toString() == 'TimeframePicker',
        ),
      );
      picker.onToggleStar('15m');
      await tester.pump(const Duration(milliseconds: 300));
      await fixture.drain();
      expect(
        (await fixture.disk())['panes'].first['starredFrames'],
        contains('15m'),
      );
      picker.onToggleStar('15m');
      await tester.pump(const Duration(milliseconds: 300));
      await fixture.drain();
      expect((await fixture.disk())['panes'].first['starredFrames'], isEmpty);
      picker.onToggleStar('15m');
      Navigator.of(
        tester.element(
          find.byWidgetPredicate(
            (widget) => widget.runtimeType.toString() == 'TimeframePicker',
          ),
        ),
      ).pop('15m');
      await tester.pumpAndSettle();
      await fixture.drain();
      expect(fixture.state.p.frame, '15m');
      unawaited(fixture.state.chartType() as Future<void>);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('Star Line'));
      await tester.tap(find.byTooltip('Star Line'));
      await tester.pump(const Duration(milliseconds: 300));
      await fixture.drain();
      expect(
        (await fixture.disk())['panes'].first['starredStyles'],
        contains('Line'),
      );
      await tester.tap(find.byTooltip('Star Line'));
      await tester.pump(const Duration(milliseconds: 300));
      await fixture.drain();
      expect((await fixture.disk())['panes'].first['starredStyles'], isEmpty);
      await tester.tap(find.byTooltip('Star Line'));
      await tester.tap(find.text('Line').last);
      await tester.pumpAndSettle();
      await fixture.drain();
      expect((await fixture.disk())['panes'].first['style'], 'Line');
      expect(fixture.cloud.uploads, isEmpty);
      fixture.state.change(
        () => fixture.state.records['tvx_cloud_auto_sync_v1'] = 'true',
      );
      await fixture.drain();
      await tester.pump(const Duration(milliseconds: 500));
      await fixture.drain();
      expect(
        fixture.cloud.payload['charts'].first['drawingTool'],
        fixture.state.p.drawingTool,
      );
      expect(fixture.cloud.payload['charts'].first['frame'], '15m');
      expect(fixture.cloud.payload['charts'].first['style'], 'Line');
      expect(
        (await fixture.disk())['accountWorkspaces']['a']['workspaceDirty'],
        isFalse,
      );
      await fixture.close();
    },
  );

  testWidgets(
    'failed disk commit prevents HTTP and leaves durable pending marker',
    (tester) async {
      final fixture = await _TerminalFixture.create(tester);
      await fixture.mount();
      fixture.state.change(() => fixture.state.records['tv_theme'] = 'durable');
      await fixture.drain();
      fixture.store.failWrites = true;
      final Future<void> sync = fixture.state.syncWorkspace(manual: true);
      final failed = expectLater(sync, throwsA(isA<FileSystemException>()));
      await fixture.drain();
      await failed;
      expect(
        fixture.cloud.requests.where((call) => call.contains('workspace')),
        isEmpty,
      );
      expect(
        (await fixture.disk())['accountWorkspaces']['a']['workspaceDirty'],
        isTrue,
      );
      fixture.store.failWrites = false;
      await fixture.close();
    },
  );

  testWidgets('held A response is fenced across explicit logout then B login', (
    tester,
  ) async {
    final fixture = await _TerminalFixture.create(tester);
    await fixture.mount();
    fixture.state.change(() => fixture.state.records['tv_theme'] = 'account-a');
    await fixture.drain();
    final held = Completer<void>();
    fixture.cloud.heldRead = held;
    final Future<void> outgoing = fixture.state.syncWorkspace(
      manual: true,
      hydrate: true,
    );
    await fixture.drain();
    await fixture.state.cloudClient.logout();
    await fixture.state.syncWorkspace(manual: true);
    expect(fixture.state.cloudClient.signedIn, isFalse);
    await fixture.state.cloudClient.login(
      email: 'b@example.invalid',
      password: 'fixture',
    );
    await fixture.state.signedInCloudAccount();
    fixture.state.change(() => fixture.state.records['tv_theme'] = 'account-b');
    final Future<void> incoming = fixture.state.syncWorkspace(
      manual: true,
      hydrate: true,
    );
    await fixture.drain();
    expect(fixture.cloud.uploads, isEmpty);
    fixture.cloud.heldRead = null;
    held.complete();
    await fixture.drain();
    await outgoing;
    await incoming;
    expect(fixture.state.records['tv_theme'], 'account-b');
    expect(fixture.cloud.uploads, hasLength(1));
    expect(fixture.cloud.payload['records']['tv_theme'], 'account-b');
    final saved = await fixture.disk();
    expect(saved['accountWorkspaces']['a']['records']['tv_theme'], 'account-a');
    expect(saved['accountWorkspaces']['a']['workspaceDirty'], isTrue);
    expect(saved['accountWorkspaces']['b']['records']['tv_theme'], 'account-b');
    expect(saved['accountWorkspaces']['b']['workspaceDirty'], isFalse);
    await fixture.close();
  });

  for (final boundary in ['GET', 'PUT']) {
    testWidgets(
      'edit during delayed $boundary survives memory disk restart and follow-up',
      (tester) async {
        final fixture = await _TerminalFixture.create(tester);
        await fixture.mount();
        fixture.state.change(() {
          fixture.state.records['tv_theme'] = 'first';
        });
        await fixture.drain();
        var persistedBeforeHttp = false;
        fixture.cloud.beforeWorkspace = () async {
          final saved = fixture.store.committed;
          persistedBeforeHttp =
              saved['accountWorkspaces']['a']['workspaceDirty'] == true;
        };
        final held = Completer<void>();
        if (boundary == 'GET') {
          fixture.cloud.heldRead = held;
        } else {
          fixture.cloud.heldWrite = held;
        }
        final Future<void> first = fixture.state.syncWorkspace(
          manual: true,
          hydrate: true,
        );
        await fixture.drain();
        expect(persistedBeforeHttp, isTrue);
        fixture.cloud.beforeWorkspace = null;
        fixture.state.change(() {
          fixture.state.records['tv_theme'] = 'newer';
          fixture.state.records['tvx_cloud_auto_sync_v1'] = 'true';
          fixture.state.p.frame = '15m';
          fixture.state.p.drawingTool = 'ray';
          fixture.state.p.style = 'Line';
          fixture.state.p.replaceDrawings(<ChartDrawing>[
            ChartDrawing('hline', [ChartPoint(0, 107)]),
          ]);
          fixture.state.p.starredFrames.add('15m');
        });
        await fixture.drain();
        expect((await fixture.disk())['records']['tv_theme'], 'newer');
        held.complete();
        await fixture.drain();
        await first;
        expect(fixture.state.records['tv_theme'], 'newer');
        expect(fixture.state.p.frame, '15m');
        expect(fixture.state.p.drawingTool, 'ray');
        expect(fixture.state.p.drawings.single.points.single.price, 107);
        expect(fixture.cloud.payload['records']['tv_theme'], 'newer');
        expect(fixture.cloud.payload['charts'].first['frame'], '15m');
        expect(fixture.cloud.payload['charts'].first['drawingTool'], 'ray');
        expect(fixture.cloud.payload['charts'].first['style'], 'Line');
        expect(
          fixture
              .cloud
              .payload['charts']
              .first['drawings']
              .single['points']
              .single['price'],
          107,
        );
        final saved = await fixture.disk();
        expect(saved['accountWorkspaces']['a']['workspaceDirty'], isFalse);
        await fixture.close();
        saved['records']['tvx_cloud_auto_sync_v1'] = 'false';
        await fixture.mount(saved);
        expect(fixture.state.records['tv_theme'], 'newer');
        expect(fixture.state.p.frame, '15m');
        expect(fixture.state.p.drawingTool, 'ray');
        expect(fixture.state.p.starredFrames, contains('15m'));
        expect(fixture.state.p.drawings.single.points.single.price, 107);
        await fixture.close();
      },
    );
  }

  testWidgets(
    'production mutation categories reach disk dirty queue and acknowledged cloud',
    (tester) async {
      final fixture = await _TerminalFixture.create(tester);
      await fixture.mount();
      final dynamic state = fixture.state;
      final dynamic pane = state.p;
      await state.commitDrawing(
        pane,
        ChartDrawing('hline', [ChartPoint(0, 100)]),
        allowContext: true,
      );
      await fixture.drain();
      expect((await fixture.disk())['panes'].first['drawings'], hasLength(1));
      final original = pane.drawings.single as ChartDrawing;
      final moved = ChartDrawing('hline', [ChartPoint(0, 105)]);
      state.go(1);
      await tester.pumpAndSettle();
      tester.widget<PricePane>(find.byType(PricePane).first).onMove!(
        original,
        moved,
      );
      await fixture.drain();
      expect(
        (await fixture.disk())['panes'].first['drawings'],
        isNot(equals([original.toJson()])),
      );
      await tester.tap(find.byTooltip('Drawing templates'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save current as template'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), 'Boundary template');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      await fixture.drain();
      expect(
        (await fixture.disk())['records']['tv_ultra_drawing_templates_v1'],
        contains('Boundary template'),
      );
      await tester.tap(find.byTooltip('Drawing templates'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete saved template'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Boundary template'));
      await tester.pumpAndSettle();
      await fixture.drain();
      expect(
        (await fixture.disk())['records']['tv_ultra_drawing_templates_v1'],
        '[]',
      );
      final edited = ChartDrawing('hline', [ChartPoint(0, 110)], width: 3);
      unawaited(state.editDrawing(pane, moved) as Future<void>);
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.byType(DrawingSettings))).pop(edited);
      await tester.pumpAndSettle();
      await fixture.drain();
      expect(
        (await fixture.disk())['panes'].first['drawings'].single['width'],
        3,
      );
      unawaited(state.editDrawing(pane, pane.drawings.single) as Future<void>);
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.byType(DrawingSettings))).pop('delete');
      await tester.pumpAndSettle();
      await fixture.drain();
      expect((await fixture.disk())['panes'].first['drawings'], isEmpty);
      state.change(() {
        pane.frame = '15m';
        pane.drawingTool = 'ray';
        pane.style = 'Line';
        pane.starredFrames.add('15m');
        pane.starredStyles.add('Line');
        state.starredDrawingTools.add('ray');
        state.records['tv_theme'] = 'portable';
        state.records['tv_ultra_drawing_defaults_v1'] = '{"width":3}';
        state.records['tv_ultra_drawing_templates_v1'] = '[]';
        state.scripts['boundary'] = 'indicator';
        for (final key in const [
          'tv_watchlist',
          'tv_last_symbol_v1',
          'tv_last_timeframe_v1',
          'tv_ultra_drawings_v1',
          'tv_ultra_indicators_v1',
          'tv_pine_scripts_v1',
          'tv_ultra_market_providers_v1',
          'tv_ultra_chart_appearance_v1',
          'tv_ultra_chart_layouts_v1',
          'tv_ultra_chart_quick_access_v1',
          'tv_ultra_drawing_toolbar_v1',
          'tv_ultra_keyboard_shortcuts_v1',
          'tv_ultra_extension_v1',
          'tvx_starred_extension_v1',
        ]) {
          state.records[key] = 'boundary-value';
        }
        state.records['tvx_display_scale_v1'] = '1.0';
      });
      await fixture.drain();
      var saved = await fixture.disk();
      expect(saved['accountWorkspaces']['a']['workspaceDirty'], isTrue);
      expect(saved['panes'].first['frame'], '15m');
      expect(saved['panes'].first['drawingTool'], 'ray');
      expect(saved['panes'].first['drawings'], isEmpty);
      final Future<void> sync = state.syncWorkspace(manual: true);
      await fixture.drain();
      await sync;
      expect(fixture.cloud.payload['charts'].first['frame'], '15m');
      expect(fixture.cloud.payload['charts'].first['drawingTool'], 'ray');
      expect(fixture.cloud.payload['charts'].first['style'], 'Line');
      expect(
        fixture.cloud.payload['globalFavorites']['timeframes'],
        contains('15m'),
      );
      expect(
        fixture.cloud.payload['globalFavorites']['chartStyles'],
        contains('Line'),
      );
      expect(
        fixture.cloud.payload['globalFavorites']['drawingTools'],
        contains('ray'),
      );
      expect(
        fixture.cloud.payload['records']['tv_ultra_drawing_defaults_v1'],
        '{"width":3}',
      );
      expect(
        fixture.cloud.payload['records']['tv_ultra_drawing_templates_v1'],
        '[]',
      );
      for (final entry in (saved['records'] as Map).entries) {
        if (entry.key == 'tvx_cloud_auto_sync_v1') {
          expect(fixture.cloud.payload['records'], isNot(contains(entry.key)));
          continue;
        }
        expect(
          fixture.cloud.payload['records'][entry.key],
          entry.value,
          reason: '${entry.key} reaches acknowledged snapshot',
        );
      }
      state.change(() {
        state.p.starredFrames.clear();
        state.p.starredStyles.clear();
        state.starredDrawingTools.clear();
      });
      await fixture.drain();
      final Future<void> remove = state.syncWorkspace(manual: true);
      await fixture.drain();
      await remove;
      expect(fixture.cloud.payload['globalFavorites']['timeframes'], isEmpty);
      expect(fixture.cloud.payload['globalFavorites']['chartStyles'], isEmpty);
      expect(fixture.cloud.payload['globalFavorites']['drawingTools'], isEmpty);
      saved = await fixture.disk();
      expect(saved['accountWorkspaces']['a']['workspaceDirty'], isFalse);
      await fixture.close();
    },
  );

  testWidgets('successful real 409 retry preserves deleted drawing', (
    tester,
  ) async {
    final fixture = await _TerminalFixture.create(tester);
    await fixture.mount();
    await fixture.state.commitDrawing(
      fixture.state.p,
      ChartDrawing('hline', [ChartPoint(0, 100)]),
      allowContext: true,
    );
    await fixture.drain();
    final Future<void> first = fixture.state.syncWorkspace(manual: true);
    await fixture.drain();
    await first;
    fixture.state.change(
      () => fixture.state.p.replaceDrawings(<ChartDrawing>[]),
    );
    fixture.cloud.putStatuses.addAll([409, 200]);
    final Future<void> second = fixture.state.syncWorkspace(manual: true);
    await fixture.drain();
    await second;
    expect(fixture.cloud.uploads, hasLength(3));
    expect(fixture.cloud.payload['charts'].first['drawings'], isEmpty);
    expect(fixture.state.p.drawings, isEmpty);
    final saved = await fixture.disk();
    expect(saved['panes'].first['drawings'], isEmpty);
    expect(saved['accountWorkspaces']['a']['workspaceDirty'], isFalse);
    await fixture.close();
  });

  testWidgets(
    'production saves persist dirty state across disk restart with auto sync off',
    (tester) async {
      final fixture = await _TerminalFixture.create(tester);
      await fixture.mount();
      fixture.state.change(() {
        fixture.state.records['tv_theme'] = 'boundary-theme';
      });
      await fixture.drain();
      final saved = await fixture.disk();
      expect(saved['accountWorkspaces']['a']['workspaceDirty'], isTrue);
      expect(saved['records']['tv_theme'], 'boundary-theme');
      expect(
        fixture.cloud.requests.where((call) => call.contains('workspace')),
        isEmpty,
      );
      await fixture.close();
      await fixture.mount(saved);
      expect(fixture.state.records['tv_theme'], 'boundary-theme');
      expect(fixture.cloud.uploads, isEmpty);
      final Future<void> manual = fixture.state.syncWorkspace(manual: true);
      await fixture.drain();
      await manual;
      expect(fixture.cloud.uploads, hasLength(1));
      expect(fixture.cloud.payload['records']['tv_theme'], 'boundary-theme');
      expect(
        (await fixture.disk())['accountWorkspaces']['a']['workspaceDirty'],
        isFalse,
      );
      await fixture.close();
    },
  );

  for (final failure in ['GET', 'PUT', 'conflict']) {
    testWidgets('production $failure failure retains durable local state', (
      tester,
    ) async {
      final fixture = await _TerminalFixture.create(tester);
      await fixture.mount();
      fixture.state.change(() {
        fixture.state.records['tv_theme'] = 'retained';
      });
      await fixture.drain();
      fixture.cloud.getStatus = failure == 'GET' ? 503 : 200;
      fixture.cloud.putStatus = failure == 'conflict' ? 409 : 503;
      final Future<void> manual = fixture.state.syncWorkspace(manual: true);
      final failed = expectLater(manual, throwsException);
      await fixture.drain();
      await failed;
      expect(fixture.state.records['tv_theme'], 'retained');
      final saved = await fixture.disk();
      expect(saved['records']['tv_theme'], 'retained');
      expect(saved['accountWorkspaces']['a']['workspaceDirty'], isTrue);
      expect(
        fixture.cloud.uploads,
        hasLength(
          failure == 'GET'
              ? 0
              : failure == 'conflict'
              ? 3
              : 1,
        ),
      );
      await fixture.close();
    });
  }
}
