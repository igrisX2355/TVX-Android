import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/chart.dart';
import 'package:tvx_pro/chart_tools.dart';
import 'package:tvx_pro/main.dart';
import 'package:tvx_pro/markets.dart';
import 'package:tvx_pro/trading.dart';

final _day = DateTime.utc(2025, 2, 11).millisecondsSinceEpoch ~/ 1000;
final _fine = [
  for (var i = 0; i < 96; i++)
    Candle(
      _day + i * 300,
      100 + i * .1,
      100 + i * .1 + .3,
      100 + i * .1 - .2,
      100 + (i + 1) * .1,
      1,
    ),
];
final _hourly = [
  for (var i = 0; i < 8; i++)
    Candle(
      _day + i * 3600,
      100 + i * 1.2,
      100 + i * 1.2 + 1.4,
      100 + i * 1.2 - .2,
      100 + (i + 1) * 1.2,
      12,
    ),
];

Map<String, dynamic> _fixture(Instrument market) {
  final book = TradingBook();
  final id = book.startReplay(market, '1h', _hourly.first);
  book.place(
    market,
    '1h',
    _hourly.first,
    replay: true,
    side: 'long',
    quantity: 1,
    attachBrackets: false,
  );
  book.seekReplay(market, '1h', _hourly, 1, 5);
  book.captureReplaySession(
    id,
    chartState: {
      'key': market.key,
      'frame': '1h',
      'timezone': 'UTC',
      'activeIndicators': <String>[],
      'replayFrame': null,
    },
    nativeDrawings: [
      const ChartDrawing('hline', [ChartPoint(0, 101)]).ownedBy(id).toJson(),
    ],
    replayData: {
      'bars': [
        for (final b in _hourly)
          [b.time, b.open, b.high, b.low, b.close, b.volume],
      ],
      'cursor': 5,
      'offline': false,
      'closedOnly': true,
      'speed': 1,
    },
  );
  final saved = book.toJson();
  book.dispose();
  return {
    'book': saved,
    'layout': 'Single',
    'telegramPromptShown': true,
    'active': 0,
    'records': <String, String>{},
    'panes': [
      {'key': market.key, 'frame': '1h'},
    ],
  };
}

String _ledger(Map<String, dynamic> session) => jsonEncode({
  for (final key in [
    'id',
    'balance',
    'equity',
    'trades',
    'openPositions',
    'equityCurve',
    'replayTime',
    'replayBar',
    'replayCheckpoints',
  ])
    key: session[key],
});

PricePane _pane(WidgetTester t) => t.widget<PricePane>(find.byType(PricePane));

Future<Map<String, dynamic>> _boot(WidgetTester t) async {
  final markets = (await t.runAsync(loadMarkets))!;
  final market = markets.firstWhere((m) => m.key == 'Dukascopy:xauusd');
  final initial = _fixture(market);
  await t.pumpWidget(
    TvxApp(
      markets,
      initial: initial,
      history: (m, f, {int? before}) async => f == '5m' ? _fine : _hourly,
    ),
  );
  await t.pumpAndSettle();
  expect(_pane(t).bars.last.time, _day + 4 * 3600);
  return initial['book']['sessions'].single as Map<String, dynamic>;
}

Future<void> _frame(WidgetTester t, String frame) async {
  await t.tap(find.byTooltip('Timeframe'));
  await t.pumpAndSettle();
  await t.tap(find.text(switch (frame[frame.length - 1]) {
    's' => 'Seconds',
    'm' => 'Minutes',
    _ => 'Hours',
  }));
  await t.pumpAndSettle();
  await t.tap(find.text(frame).last);
  await t.pumpAndSettle();
  expect(_pane(t).frame, frame);
}

Future<void> _tap(WidgetTester t, String tooltip) async {
  await t.tap(find.byTooltip(tooltip));
  await t.pumpAndSettle();
}

void main() {
  testWidgets(
    'H1 to M5 previous and return move one displayed candle without rewriting ledger',
    (t) async {
      final session = await _boot(t);
      final canonical = _ledger(session);
      await _frame(t, '5m');
      final boundary = _day + 5 * 3600 - 300;
      expect(_pane(t).bars.last.time, boundary);
      expect(_ledger(session), canonical);
      await _tap(t, 'Previous bar');
      expect(_pane(t).bars.last.time, boundary - 300);
      expect(_ledger(session), canonical);
      await _tap(t, 'Next bar');
      expect(_pane(t).bars.last.time, boundary);
      expect(_ledger(session), canonical);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'M5 forward after H1 start reveals exactly one closed fine bar and orders at its price',
    (t) async {
      final session = await _boot(t);
      final id = session['id'];
      await _frame(t, '5m');
      final previous = _pane(t).bars.last.time;
      await _tap(t, 'Next bar');
      final shown = _pane(t).bars.last;
      expect(shown.time, previous + 300);
      expect(shown.close, _fine.firstWhere((b) => b.time == shown.time).close);
      expect(_pane(t).bars.where((b) => b.time > shown.time), isEmpty);
      expect(session['id'], id);
      await _tap(t, 'Backtest order');
      await t.tap(find.text('Sell'));
      await t.pumpAndSettle();
      // Opposite orders net against the existing long position. The fill is
      // therefore a close in the trade ledger, rather than a new short entry.
      expect(_pane(t).positions, isEmpty);
      final fill = (session['trades'] as List).single;
      expect(fill['exitPrice'], shown.close);
      expect(fill['exitTime'], shown.time);
      expect(session['replayCutoff'], shown.time + 300);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('autoplay advances M5 once per timer tick after H1 start', (
    t,
  ) async {
    await _boot(t);
    await _frame(t, '5m');
    final previous = _pane(t).bars.last.time;
    await t.tap(find.byTooltip('Play or pause'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 1000));
    await t.pump();
    expect(_pane(t).bars.last.time, previous + 300);
    await t.tap(find.byTooltip('Play or pause'));
    await t.pumpAndSettle();
    final paused = _pane(t).bars.last.time;
    await t.pump(const Duration(seconds: 3));
    expect(_pane(t).bars.last.time, paused);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'active candle selection can cancel and selecting current candle preserves session',
    (t) async {
      final session = await _boot(t);
      final canonical = _ledger(session);
      final time = _pane(t).bars.last.time;
      final drawings = _pane(t).drawings.map((d) => d.toJson()).toList();
      await _tap(t, 'Select candle');
      expect(_pane(t).choose, isNotNull);
      await _tap(t, 'Cancel candle selection');
      expect(_pane(t).choose, isNull);
      expect(_pane(t).bars.last.time, time);
      await _tap(t, 'Select candle');
      _pane(t).choose!(_pane(t).bars.length - 1);
      await t.pumpAndSettle();
      expect(_pane(t).choose, isNull);
      expect(_pane(t).bars.last.time, time);
      expect(_ledger(session), canonical);
      expect(_pane(t).drawings.map((d) => d.toJson()).toList(), drawings);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'active candle selection seeks earlier H1 candle without creating another session',
    (t) async {
      final session = await _boot(t);
      final canonical = _ledger(session);
      await _tap(t, 'Select candle');
      final selected = _pane(t).bars.length - 2;
      final time = _pane(t).bars[selected].time;
      _pane(t).choose!(selected);
      await t.pumpAndSettle();
      expect(_pane(t).choose, isNull);
      expect(_pane(t).bars.last.time, time);
      expect(_ledger(session), canonical);
      await _tap(t, 'Next bar');
      expect(_pane(t).bars.last.time, _day + 4 * 3600);
      expect(_ledger(session), canonical);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'M5 candle selection maps displayed timestamp rather than H1 array index',
    (t) async {
      final session = await _boot(t);
      final canonical = _ledger(session);
      await _frame(t, '5m');
      await _tap(t, 'Select candle');
      final selected = _pane(t).bars.length - 3;
      final time = _pane(t).bars[selected].time;
      expect(selected, greaterThan(_hourly.length));
      _pane(t).choose!(selected);
      await t.pumpAndSettle();
      expect(_pane(t).choose, isNull);
      expect(_pane(t).bars.last.time, time);
      expect(_ledger(session), canonical);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'M5 to H1 partial boundary consumes only unexecuted fine candles',
    (t) async {
      final session = await _boot(t);
      await _frame(t, '5m');
      await _tap(t, 'Next bar');
      expect(_pane(t).bars.last.time, _day + 18000);
      final prefix = jsonEncode(session['equityCurve']);
      final curveLength = (session['equityCurve'] as List).length;
      await _frame(t, '1h');
      expect(_pane(t).bars.last.time, _day + 14400);
      await _tap(t, 'Next bar');
      expect(_pane(t).bars.last.time, _day + 18000);
      expect(session['replayCutoff'], _day + 21600);
      expect(
        jsonEncode((session['equityCurve'] as List).take(curveLength).toList()),
        prefix,
      );
      expect(session['lastMarketPrice'], _fine[71].close);
      await _tap(t, 'Previous bar');
      expect(_pane(t).bars.last.time, _day + 14400);
      await _tap(t, 'Next bar');
      expect(_pane(t).bars.last.time, _day + 18000);
      expect(session['replayCutoff'], _day + 21600);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'stale M5 history cannot overwrite newer H1 frame or replay clock',
    (t) async {
      final markets = (await t.runAsync(loadMarkets))!;
      final market = markets.firstWhere((m) => m.key == 'Dukascopy:xauusd');
      final initial = _fixture(market);
      final session =
          initial['book']['sessions'].single as Map<String, dynamic>;
      final canonical = _ledger(session);
      final pending = Completer<List<Candle>>();
      await t.pumpWidget(
        TvxApp(
          markets,
          initial: initial,
          history: (m, f, {int? before}) =>
              f == '5m' ? pending.future : Future.value(_hourly),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Timeframe'));
      await t.pumpAndSettle();
      await t.tap(find.text('Minutes'));
      await t.pumpAndSettle();
      await t.tap(find.text('5m').last);
      await t.pump();
      await t.pump(const Duration(milliseconds: 350));
      await t.tap(find.byTooltip('Timeframe'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 350));
      await t.tap(find.text('Hours'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 350));
      await t.ensureVisible(find.text('1h').last);
      await t.pump(const Duration(milliseconds: 350));
      await t.tap(find.text('1h').last);
      await t.pump(const Duration(milliseconds: 350));
      pending.complete(_fine);
      await t.pumpAndSettle();
      expect(_pane(t).frame, '1h');
      expect(_pane(t).bars.last.time, _day + 14400);
      expect(_ledger(session), canonical);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final coarseReview in [false, true]) {
    testWidgets(
      'mixed H1 M5 restart restores review and canonical latest, coarse=$coarseReview',
      (t) async {
        final markets = (await t.runAsync(loadMarkets))!;
        final market = markets.firstWhere((m) => m.key == 'Dukascopy:xauusd');
        final initial = _fixture(market);
        final book = TradingBook()..restore(initial['book']);
        final session = book.sessions.single;
        final fine = _fine
            .where((b) => b.time >= _day + 18000 && b.time < _day + 18600)
            .toList();
        final tape = [..._hourly.take(5), ...fine];
        book.seekReplay(
          market,
          '1h',
          tape,
          5,
          7,
          candleFrames: {for (final b in fine) b.time: '5m'},
        );
        final cache = _fine.where((b) => b.time + 300 <= _day + 18600).toList();
        final canonical = _ledger(session);
        book.reviewReplayObservations(
          market,
          '1h',
          cache,
          observationFrame: '5m',
          targetCutoff: _day + 18300,
        );
        book.captureReplaySession(
          session['id'],
          chartState: {
            ...session['chartState'] as Map,
            'replayFrame': coarseReview ? null : '5m',
            'replayView': {
              'frame': coarseReview ? '1h' : '5m',
              'bars': [
                for (final b in coarseReview ? _hourly.take(5) : cache)
                  [b.time, b.open, b.high, b.low, b.close, b.volume],
              ],
              'until': _day + 18600,
              'before': cache.first.time,
              'exhausted': false,
              'comparisons': {},
            },
          },
          nativeDrawings: session['nativeDrawings']
              .cast<Map<String, dynamic>>(),
          replayData: {
            'bars': [
              for (final b in tape)
                [b.time, b.open, b.high, b.low, b.close, b.volume],
            ],
            'cursor': 7,
            'offline': false,
            'closedOnly': true,
            'speed': 1,
            'dynamicClock': true,
            'reviewCutoff': _day + 18300,
            'candleFrames': {for (final b in fine) '${b.time}': '5m'},
            if (coarseReview)
              'reviewObservation': {
                'frame': '5m',
                'bars': [
                  for (final b in fine.take(1))
                    [b.time, b.open, b.high, b.low, b.close, b.volume],
                ],
              },
          },
        );
        initial['book'] = jsonDecode(jsonEncode(book.toJson()));
        book.dispose();
        await t.pumpWidget(
          TvxApp(
            markets,
            initial: initial,
            history: (m, f, {int? before}) async => f == '5m' ? _fine : _hourly,
          ),
        );
        await t.pumpAndSettle();
        expect(_pane(t).frame, coarseReview ? '1h' : '5m');
        expect(_pane(t).bars.last.time, _day + (coarseReview ? 14400 : 18000));
        final restored =
            initial['book']['sessions'].single as Map<String, dynamic>;
        expect(_ledger(restored), canonical);
        if (coarseReview) {
          await _tap(t, 'Seek backtest');
          await t.tap(find.text('Latest saved bar'));
          await t.pumpAndSettle();
          expect(_pane(t).bars.last.time, _day + 14400);
          expect(find.text('Backtest'), findsWidgets);
        } else {
          await _tap(t, 'Next bar');
          expect(_pane(t).bars.last.time, _day + 18300);
        }
        expect(_ledger(restored), canonical);
        await t.pumpWidget(const SizedBox.shrink());
      },
    );
  }
  testWidgets(
    'M5 to 45s completes partial overlap with aligned 15s observations',
    (t) async {
      final markets = (await t.runAsync(loadMarkets))!;
      final market = markets.firstWhere((m) => m.key == 'Dukascopy:xauusd');
      final initial = _fixture(market);
      List<Candle> subminute(int width) => [
        for (var i = 0; i < 28800 ~/ width; i++)
          Candle(
            _day + i * width,
            100 + i * width / 300 * .1,
            100 + (i + 1) * width / 300 * .1 + .03,
            100 + i * width / 300 * .1 - .02,
            100 + (i + 1) * width / 300 * .1,
            1,
          ),
      ];
      final seconds15 = subminute(15), seconds45 = subminute(45);
      await t.pumpWidget(
        TvxApp(
          markets,
          initial: initial,
          history: (m, f, {int? before}) async => switch (f) {
            '5m' => _fine,
            '45s' => seconds45,
            '15s' => seconds15,
            _ => _hourly,
          },
        ),
      );
      await t.pumpAndSettle();
      await _frame(t, '5m');
      await _tap(t, 'Next bar');
      final session =
          initial['book']['sessions'].single as Map<String, dynamic>;
      expect(session['replayCutoff'], _day + 18300);
      await _frame(t, '45s');
      expect(_pane(t).bars.last.time, _day + 18225);
      await _tap(t, 'Next bar');
      expect(_pane(t).bars.last.time, _day + 18270);
      expect(session['replayCutoff'], _day + 18315);
      expect(session['observationFrame'], '15s');
      expect(session['replayBar']['time'], _day + 18300);
      expect(
        session['lastMarketPrice'],
        seconds15.firstWhere((b) => b.time == _day + 18300).close,
      );
      await t.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'M5 rewind survives H1 display switch and restart without changing ledger',
    (t) async {
      final markets = (await t.runAsync(loadMarkets))!;
      final market = markets.firstWhere((m) => m.key == 'Dukascopy:xauusd');
      final initial = _fixture(market);
      final session =
          initial['book']['sessions'].single as Map<String, dynamic>;
      final canonical = _ledger(session);
      Future<List<Candle>> history(
        Instrument m,
        String f, {
        int? before,
      }) async => f == '5m' ? _fine : _hourly;
      await t.pumpWidget(TvxApp(markets, initial: initial, history: history));
      await t.pumpAndSettle();
      await _frame(t, '5m');
      await _tap(t, 'Previous bar');
      expect(_pane(t).bars.last.time, _day + 17400);
      expect(session['replayData']['reviewCutoff'], _day + 17700);
      await _frame(t, '1h');
      expect(_pane(t).bars.last.time, _day + 10800);
      expect(session['replayData']['reviewCutoff'], _day + 17700);
      expect(session['replayData']['reviewObservation']['frame'], '5m');
      final snapshot = jsonDecode(jsonEncode(initial)) as Map<String, dynamic>;
      expect(_ledger(session), canonical);
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpWidget(TvxApp(markets, initial: snapshot, history: history));
      await t.pumpAndSettle();
      expect(_pane(t).frame, '1h');
      expect(_pane(t).bars.last.time, _day + 10800);
      final restored =
          snapshot['book']['sessions'].single as Map<String, dynamic>;
      expect(restored['replayData']['reviewCutoff'], _day + 17700);
      expect(_ledger(restored), canonical);
      await _frame(t, '5m');
      expect(_pane(t).bars.last.time, _day + 17400);
      expect(_ledger(restored), canonical);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );
}
