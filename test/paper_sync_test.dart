import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/markets.dart';
import 'package:tvx_pro/paper_sync.dart';
import 'package:tvx_pro/trading.dart';
import 'package:tvx_pro/tvx_cloud_client.dart';

const market = Instrument('XAUUSD', 'Gold', 'Dukascopy', 'xauusd', 'Metals', 2);
const firstBar = Candle(60, 100, 101, 99, 100, 1);
const secondBar = Candle(120, 100, 103, 99, 102, 2);

class _Offline extends _Phone {
  _Offline() : super(1) {
    offline = true;
  }
  @override
  bool get signedIn => true;
}

class _Phone extends TvxCloudClient {
  _Phone(int port)
    : super(Uri.parse('http://127.0.0.1:$port'), allowLoopbackHttp: true);
  bool loseReply = false;
  bool offline = false;
  @override
  Future<RowData> paper(String method, String suffix, {RowData? body}) async {
    if (offline) throw const SocketException('Offline');
    final response = await super.paper(method, suffix, body: body);
    if (loseReply && method == 'PUT') {
      loseReply = false;
      throw const SocketException('Dropped response');
    }
    return response;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'offline local-only intent can be withdrawn and never crosses an account reset',
    () async {
      final client = _Offline();
      addTearDown(client.close);
      final state = <String, dynamic>{};
      final book = TradingBook()..paperAccess = () => false;
      final snapshots = <RowData>[];
      PaperSync phone() => PaperSync(
        client: client,
        book: book,
        state: state,
        persist: () async => snapshots.add(jsonDecode(jsonEncode(state))),
        changed: () {},
        reset: () {},
        history: (row) async => () {},
        marketFor: (key) => market,
        limitHistory: (market, item) async => const [],
      );
      final sync = phone();
      addTearDown(sync.dispose);
      final order = paperLimitRequest(
        market,
        '1m',
        firstBar,
        side: 'long',
        price: 99,
        quantity: 1,
      );
      await sync.placeLimit(market, order);
      expect(snapshots.last['limits'].single['id'], order['id']);
      expect(book.paper, isEmpty);
      await sync.cancelLimit(market, '1m', order['id']);
      expect(sync.limits(market, '1m'), isEmpty);
      expect(snapshots.last['limits'], isEmpty);
      await sync.placeLimit(market, order);
      client.resetGeneration++;
      final fresh = phone();
      addTearDown(fresh.dispose);
      expect(fresh.limits(market, '1m'), isEmpty);
    },
  );
  test(
    'read-only mirrors cannot create, fill, cancel, amend or close paper orders',
    () {
      final book = TradingBook();
      book.place(
        market,
        '1m',
        firstBar,
        replay: false,
        side: 'long',
        quantity: 1,
        attachBrackets: false,
      );
      final position = book.positions(market, '1m', false).single['id'];
      final pending = book.schedule(
        market,
        '1m',
        firstBar,
        replay: false,
        kind: 'stop',
        price: 102,
      );
      book.schedule(
        market,
        '1m',
        firstBar,
        replay: false,
        kind: 'alert',
        price: 102,
      );
      final before = portablePaper(book.paper.single);
      expect(before['priceActions'], hasLength(1));
      book.paperAccess = () => false;
      book.markPaperHistory(market, '1m', [secondBar]);
      book.mark(market, '1m', secondBar, replay: false);
      expect(book.paper.single['priceActions'].last['status'], 'triggered');
      expect(
        () => book.cancelAction(market, '1m', false, pending),
        throwsStateError,
      );
      expect(
        () => book.schedule(
          market,
          '1m',
          firstBar,
          replay: false,
          kind: 'limit',
          price: 98,
        ),
        throwsStateError,
      );
      expect(
        () => book.place(
          market,
          '5m',
          firstBar,
          replay: false,
          side: 'long',
          quantity: 1,
        ),
        throwsStateError,
      );
      expect(
        () => book.close(
          market,
          '1m',
          firstBar,
          replay: false,
          positionId: position,
          quantity: 1,
        ),
        throwsStateError,
      );
      expect(
        () => book.amend(
          market,
          '1m',
          firstBar,
          replay: false,
          positionId: position,
          stop: 98,
        ),
        throwsStateError,
      );
      expect(portablePaper(book.paper.single), before);
      book.startReplay(market, '1m', firstBar);
      book.place(
        market,
        '1m',
        firstBar,
        replay: true,
        side: 'long',
        quantity: 1,
      );
      expect(book.positions(market, '1m', true), hasLength(1));
    },
  );

  const port = int.fromEnvironment('TVX_TEST_PORT');
  test(
    'two clients, WS events, lost fill acknowledgement, transfer, archive and reset',
    () async {
      final previous = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previous);
      const session = MethodChannel('tvx/session');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(session, (call) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(session, null));
      final first = _Phone(port), second = _Phone(port);
      addTearDown(first.close);
      addTearDown(second.close);
      final email =
          'paper-${DateTime.now().microsecondsSinceEpoch}@example.invalid';
      const password = 'local-paper-fixture';
      await first.register(name: 'Test', email: email, password: password);
      await second.login(email: email, password: password);
      expect(second.user!['paperSync'], 1);
      final events = StreamController<String>.broadcast();
      addTearDown(events.close);
      final opened = Completer<void>();
      second.paperEvent = events.add;
      second.connectUpdates(() {
        if (!opened.isCompleted) opened.complete();
      });
      await opened.future.timeout(const Duration(seconds: 4));
      PaperSync phone(_Phone client, {RowData? saved, RowData? records}) {
        final book = TradingBook();
        if (records != null) book.restore(records);
        final sync = PaperSync(
          client: client,
          book: book,
          state: saved ?? {},
          persist: () async {},
          changed: () {},
          history: (row) async => () {},
          marketFor: (key) => key == market.key ? market : null,
          limitHistory: (market, request) async => const [],
          reset: () {},
        );
        book.paperAccess = () => sync.writable;
        book.addListener(() {
          if (book.notifyingPaper) sync.edited();
        });
        addTearDown(sync.dispose);
        return sync;
      }

      final writer = phone(first), mirror = phone(second);
      await writer.sync();
      expect(writer.writable, isTrue, reason: writer.status);
      final notice = events.stream.firstWhere((event) => event == 'paper');
      writer.book.place(
        market,
        '1m',
        firstBar,
        replay: false,
        side: 'long',
        quantity: 1,
        attachBrackets: false,
      );
      for (final side in ['long', 'short']) {
        writer.book.place(
          market,
          '1m',
          firstBar,
          replay: false,
          side: side,
          quantity: 2,
          attachBrackets: false,
        );
      }
      await writer.sync();
      await notice.timeout(const Duration(seconds: 4));
      await mirror.sync();
      expect(mirror.writable, isFalse);
      expect(mirror.summary, 'Read only');
      expect(mirror.book.paper.single['openPositions'], hasLength(3));
      expect(mirror.book.paper.single, portablePaper(writer.book.paper.single));
      first.loseReply = true;
      writer.book.close(
        market,
        '1m',
        firstBar,
        replay: false,
        positionId: writer.book.paper.single['openPositions'].first['id'],
        quantity: 1,
      );
      await writer.sync();
      expect(writer.state['pending'], isNotNull);
      expect(writer.writable, isFalse);
      await writer.sync();
      expect(writer.state['pending'], isNull);
      await mirror.sync();
      expect(mirror.book.paper.single['trades'], hasLength(1));
      expect(mirror.book.paper.single['openPositions'], hasLength(2));
      final transfer = events.stream.firstWhere((event) => event == 'control');
      await mirror.sync(takeControl: true);
      await transfer.timeout(const Duration(seconds: 4));
      await writer.sync();
      expect(writer.writable, isFalse);
      expect(mirror.writable, isTrue, reason: mirror.status);
      final order = paperLimitRequest(
        market,
        '1m',
        secondBar,
        side: 'long',
        price: 98,
        quantity: 2,
        submitted: DateTime.fromMillisecondsSinceEpoch(135000),
      );
      final touched = paperLimitRequest(
        market,
        '1m',
        secondBar,
        side: 'long',
        price: 100,
        quantity: 3,
        submitted: DateTime.fromMillisecondsSinceEpoch(135000),
      );
      first.offline = true;
      await writer.placeLimit(market, order);
      expect(writer.limits(market, '1m').single['progress'], 'Queued');
      await writer.placeLimit(market, touched);
      writer.observeLimits(market, '1m', const [
        Candle(120, 100, 103, 97, 97, 3, tickMs: 134000),
        Candle(120, 100, 103, 97, 99, 4, tickMs: 136000),
        Candle(120, 100, 103, 97, 102, 5, tickMs: 137000),
      ]);
      writer.dispose();
      final restored = phone(
        first,
        saved: jsonDecode(jsonEncode(writer.state)),
        records: jsonDecode(jsonEncode(writer.book.toJson())),
      );
      first.offline = false;
      first.loseReply = true;
      await restored.sync();
      expect(restored.state['pending'], isNotNull, reason: restored.status);
      await restored.sync();
      expect(restored.state['pending'], isNull);
      expect(restored.state['limits'], isEmpty);
      expect(restored.writable, isTrue, reason: restored.status);
      await mirror.sync();
      expect(mirror.writable, isFalse);
      expect(mirror.limits(market, '1m').single['id'], order['id']);
      expect(mirror.book.positions(market, '1m', false), hasLength(3));
      expect(
        mirror.book.positions(market, '1m', false).last['entryPrice'],
        100,
      );
      second.offline = true;
      await mirror.cancelLimit(market, '1m', order['id']);
      expect(mirror.limits(market, '1m').single['progress'], 'Cancelling');
      second.offline = false;
      await mirror.sync();
      expect(mirror.writable, isTrue, reason: mirror.status);
      await Future.wait([restored.sync(), restored.sync()]);
      expect(restored.writable, isFalse);
      expect(restored.limits(market, '1m'), isEmpty);
      expect(
        restored.book
            .priceActions(market, '1m', false)
            .map((row) => row['status']),
        ['cancelled', 'filled'],
      );
      final archived = {
        ...portablePaper(restored.book.paper.single),
        'label': 'Other account',
      };
      await first.paper(
        'POST',
        '/import',
        body: {'ledger': archived, 'mutation': 'copy'},
      );
      await mirror.sync();
      expect(mirror.accounts, hasLength(2));
      await mirror.sync(activate: mirror.accounts.last);
      expect(mirror.book.paper.single['label'], 'Other account');
      await first.resetAccount(password, 'RESET');
      await expectLater(
        second.paper('GET', ''),
        throwsA(
          isA<TvxCloudException>().having(
            (error) => error.statusCode,
            'status',
            412,
          ),
        ),
      );
      second.resetGeneration = 1;
      final empty = await second.paper('GET', '');
      expect(empty['owner'], isNull);
      expect(empty['accounts'], isEmpty);
      second.disconnectUpdates();
    },
    skip: port == 0,
  );
}
