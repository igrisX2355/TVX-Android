import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/main.dart';
import 'package:tvx_pro/markets.dart';
import 'package:tvx_pro/chart.dart';
import 'package:tvx_pro/chart_tools.dart';
import 'package:tvx_pro/trading.dart';

const _bars = [
  Candle(60, 100, 102, 99, 100, 2),
  Candle(120, 100, 106, 99, 105, 3),
  Candle(180, 105, 106, 102, 103, 4),
  Candle(240, 103, 108, 102, 107, 5),
  Candle(300, 107, 109, 106, 108, 6),
];
const _dataset = 'tvx-csv-persisted-widget-fixture';

Map<String, dynamic> _fixture(
  Instrument market, {
  bool review = false,
  bool archived = false,
}) {
  final book = TradingBook();
  final id = book.startReplay(
    market,
    '1m',
    _bars.first,
    datasetId: _dataset,
    label: 'CSV durable session',
  );
  book.place(
    market,
    '1m',
    _bars.first,
    replay: true,
    side: 'long',
    quantity: 2,
    attachBrackets: false,
  );
  book.seekReplay(market, '1m', _bars, 1, 3, datasetId: _dataset);
  final position = book.positions(market, '1m', true).single['id'];
  book.close(
    market,
    '1m',
    _bars[2],
    replay: true,
    positionId: position,
    quantity: 1,
  );
  if (review) book.seekReplay(market, '1m', _bars, 3, 2, datasetId: _dataset);
  book.captureReplaySession(
    id,
    chartState: {
      'key': market.key,
      'frame': '1m',
      'style': 'Area',
      'grid': true,
      'timezone': 'UTC',
    },
    nativeDrawings: [
      const ChartDrawing('hline', [ChartPoint(60, 100)]).ownedBy(id).toJson(),
    ],
    replayData: {
      'bars': [
        for (final b in _bars)
          [b.time, b.open, b.high, b.low, b.close, b.volume],
      ],
      'cursor': review ? 2 : 3,
      'offline': true,
      'csvId': _dataset,
      'speed': 4,
    },
  );
  if (archived) book.finishReplay();
  final saved = book.toJson();
  book.dispose();
  return {
    'book': saved,
    'layout': 'Single',
    'telegramPromptShown': true,
    'active': 0,
    'records': <String, String>{},
    'panes': [
      {'key': market.key, 'frame': '1m'},
    ],
  };
}

String _ledger(Map<String, dynamic> session) => jsonEncode({
  for (final key in [
    'balance',
    'equity',
    'trades',
    'openPositions',
    'equityCurve',
    'replayTime',
    'replayBar',
    'executionTimeframe',
    'timeframe',
  ])
    key: session[key],
});

void main() {
  testWidgets(
    'restart in review restores visible cursor without changing canonical ledger',
    (t) async {
      final markets = (await t.runAsync(loadMarkets))!;
      final market = markets.firstWhere((m) => m.key == 'Dukascopy:xauusd');
      final initial = _fixture(market, review: true);
      final session =
          initial['book']['sessions'].single as Map<String, dynamic>;
      final canonical = _ledger(session);
      await t.pumpWidget(
        TvxApp(
          markets,
          initial: initial,
          history: (m, f, {int? before}) async => _bars,
        ),
      );
      await t.pumpAndSettle();
      PricePane pane() => t.widget<PricePane>(find.byType(PricePane));
      expect(pane().bars.last.time, 120);
      expect(pane().positions.single['quantity'], 2);
      expect(pane().drawings.single.sessionId, session['id']);
      expect(pane().style, 'Area');
      expect(pane().grid, true);
      expect(_ledger(session), canonical);
      await t.pump(const Duration(seconds: 6));
      await t.pumpAndSettle();
      expect(pane().bars.last.time, 120);
      expect(_ledger(session), canonical);
      await t.tap(find.byTooltip('Seek backtest'));
      await t.pumpAndSettle();
      await t.tap(find.text('Latest saved bar'));
      await t.pumpAndSettle();
      expect(pane().bars.last.time, 180);
      expect(pane().positions.single['quantity'], 1);
      expect(_ledger(session), canonical);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'archived CSV snapshot resumes paused without history or original file',
    (t) async {
      final markets = (await t.runAsync(loadMarkets))!;
      final market = markets.firstWhere((m) => m.key == 'Dukascopy:xauusd');
      final initial = _fixture(market, archived: true);
      final session =
          initial['book']['sessions'].single as Map<String, dynamic>;
      final canonical = _ledger(session);
      var historyRequests = 0;
      await t.pumpWidget(
        TvxApp(
          markets,
          initial: initial,
          history: (m, f, {int? before}) async {
            historyRequests++;
            return _bars;
          },
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Backtest dashboard'));
      await t.pumpAndSettle();
      final beforeResume = historyRequests;
      await t.tap(find.text('Resume backtest'));
      await t.pumpAndSettle();
      PricePane pane() => t.widget<PricePane>(find.byType(PricePane));
      expect(pane().instrument.key, market.key);
      expect(pane().bars.last.time, 180);
      expect(pane().positions.single['quantity'], 1);
      expect(pane().drawings.single.sessionId, session['id']);
      expect(pane().style, 'Area');
      expect(session['status'], 'active');
      expect(_ledger(session), canonical);
      expect(historyRequests, beforeResume);
      expect(find.textContaining('Select the original CSV'), findsNothing);
      await t.pump(const Duration(seconds: 6));
      await t.pumpAndSettle();
      expect(pane().bars.last.time, 180);
      expect(_ledger(session), canonical);
      expect(historyRequests, beforeResume);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'offline alternate timeframe advances displayed bucket and processes every source bar',
    (t) async {
      final markets = (await t.runAsync(loadMarkets))!;
      final market = markets.firstWhere((m) => m.key == 'Dukascopy:xauusd');
      final initial = _fixture(market);
      final session =
          initial['book']['sessions'].single as Map<String, dynamic>;
      final canonical = _ledger(session);
      await t.pumpWidget(
        TvxApp(
          markets,
          initial: initial,
          history: (m, f, {int? before}) async => _bars,
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Timeframe'));
      await t.pumpAndSettle();
      await t.tap(find.text('5m').last);
      await t.pumpAndSettle();
      PricePane pane() => t.widget<PricePane>(find.byType(PricePane));
      expect(pane().frame, '5m');
      expect(pane().bars.last.close, 103);
      expect(_ledger(session), canonical);
      await t.tap(find.byTooltip('Next bar'));
      await t.pumpAndSettle();
      expect(pane().frame, '5m');
      // The next available display bucket starts at 300; this short offline
      // dataset ends inside it, so consume all remaining original observations.
      expect(pane().bars.last.time, 300);
      expect(pane().bars.last.close, 108);
      expect(session['executionTimeframe'], '1m');
      expect(session['timeframe'], '1m');
      expect(session['replayTime'], 300);
      expect(session['replayBar']['close'], 108);
      expect(session['replayCutoff'], 360);
      expect((session['replayCheckpoints'] as List).last['replayTime'], 240);
      expect(session['trades'], hasLength(1));
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final corrupt in [false, true]) {
    testWidgets('alternate display cache survives restart, corrupt=$corrupt', (
      t,
    ) async {
      final markets = (await t.runAsync(loadMarkets))!;
      final market = markets.firstWhere((m) => m.key == 'Dukascopy:xauusd');
      final initial = _fixture(market);
      final session =
          initial['book']['sessions'].single as Map<String, dynamic>;
      final canonical = _ledger(session);
      session['marketSource'].remove('datasetId');
      session['replayData']
        ..['offline'] = false
        ..['csvId'] = null
        ..['closedOnly'] = true;
      final chart = session['chartState'] as Map<String, dynamic>;
      chart['replayFrame'] = '30s';
      chart['comparisonSymbols'] = {market.key: false};
      chart['replayView'] = {
        'frame': '30s',
        'until': 240,
        'before': 30,
        'exhausted': false,
        'bars': [
          [60, 100, 102, 99, 100, 2],
          [90, 100, 104, 99, 103, 1],
          [180, 103, 106, 102, 104, 2],
          [210, 104, 106, corrupt ? 200 : 102, 103, 2],
        ],
        'comparisons': {
          market.key: [
            [210, 100, 102, 99, 101, 1],
          ],
        },
      };
      var displayRequests = 0;
      await t.pumpWidget(
        TvxApp(
          markets,
          initial: initial,
          history: (m, f, {int? before}) async {
            if (f == '30s') displayRequests++;
            return _bars;
          },
        ),
      );
      await t.pumpAndSettle();
      final pane = t.widget<PricePane>(find.byType(PricePane));
      expect(pane.frame, '30s');
      expect(pane.bars.last.time, corrupt ? 180 : 210);
      // A damaged cache reloads both primary and enabled comparison series.
      expect(displayRequests, corrupt ? 2 : 0);
      expect(_ledger(session), canonical);
      // Capture uses the same validated cache on subsequent saves.
      await t.tap(find.byTooltip('Exit backtest'));
      await t.pumpAndSettle();
      expect(session['chartState']['replayView']['frame'], '30s');
      expect(
        session['chartState']['replayView']['bars'].last[0],
        corrupt ? 180 : 210,
      );
      expect(
        session['chartState']['replayView']['comparisons'][market.key],
        isNotEmpty,
      );
      await t.pumpWidget(const SizedBox.shrink());
    });
  }
}
