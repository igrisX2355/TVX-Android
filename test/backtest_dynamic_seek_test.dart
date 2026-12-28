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

PricePane _pane(WidgetTester t) => t.widget<PricePane>(find.byType(PricePane));
Future<void> _tap(WidgetTester t, String tooltip) async {
  await t.tap(find.byTooltip(tooltip));
  await t.pumpAndSettle();
}

Future<void> _frame(WidgetTester t, String frame) async {
  await _tap(t, 'Timeframe');
  await t.tap(find.text(frame.endsWith('m') ? 'Minutes' : 'Hours'));
  await t.pumpAndSettle();
  await t.tap(find.text(frame).last);
  await t.pumpAndSettle();
  expect(_pane(t).frame, frame);
}

void main() {
  testWidgets(
    'dynamic seek checkpoint then coarse next crosses canonical once',
    (t) async {
      final markets = (await t.runAsync(loadMarkets))!;
      final market = markets.firstWhere((m) => m.key == 'Dukascopy:xauusd');
      final initial = _fixture(market);
      final session =
          initial['book']['sessions'].single as Map<String, dynamic>;
      final id = session['id'];
      final coarse = [
        for (var i = 0; i < 2; i++)
          Candle(
            _day + i * 14400,
            100 + i * 4.8,
            105 + i * 4.8,
            99 + i * 4.8,
            104.8 + i * 4.8,
            48,
          ),
      ];
      await t.pumpWidget(
        TvxApp(
          markets,
          initial: initial,
          history: (m, f, {int? before}) async => switch (f) {
            '5m' => _fine,
            '4h' => coarse,
            _ => _hourly,
          },
        ),
      );
      await t.pumpAndSettle();
      await _frame(t, '5m');
      await _tap(t, 'Seek backtest');
      final slider = t.widget<Slider>(find.byType(Slider));
      slider.onChanged!(4);
      await t.pump();
      await t.tap(find.text('Go'));
      await t.pumpAndSettle();
      expect(_pane(t).bars.last.time, _day + 4 * 3600 - 300);
      expect(session['replayTime'], _day + 4 * 3600);
      await _frame(t, '4h');
      expect(_pane(t).bars.last.time, _day);
      await _tap(t, 'Next bar');
      expect(_pane(t).bars.last.time, _day + 14400);
      expect(session['id'], id);
      expect(session['replayCutoff'], _day + 8 * 3600);
      expect(
        (session['equityCurve'] as List).map((p) => p['time']).toSet(),
        hasLength(8),
      );
      expect(session['trades'], isEmpty);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets('dynamic seek replaces earlier projection cache for restart', (
    t,
  ) async {
    final markets = (await t.runAsync(loadMarkets))!;
    final market = markets.firstWhere((m) => m.key == 'Dukascopy:xauusd');
    final initial = _fixture(market);
    Future<List<Candle>> history(Instrument m, String f, {int? before}) async =>
        f == '5m' ? _fine : _hourly;
    await t.pumpWidget(TvxApp(markets, initial: initial, history: history));
    await t.pumpAndSettle();
    await _frame(t, '5m');
    await _tap(t, 'Previous bar');
    expect(_pane(t).bars.last.time, _day + 5 * 3600 - 600);
    await _tap(t, 'Seek backtest');
    t.widget<Slider>(find.byType(Slider)).onChanged!(4);
    await t.pump();
    await t.tap(find.text('Go'));
    await t.pumpAndSettle();
    expect(_pane(t).bars.last.time, _day + 4 * 3600 - 300);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpWidget(TvxApp(markets, initial: initial, history: history));
    await t.pumpAndSettle();
    expect(_pane(t).bars.last.time, _day + 4 * 3600 - 300);
    expect(initial['book']['sessions'].single['replayTime'], _day + 4 * 3600);
    await t.pumpWidget(const SizedBox.shrink());
  });
}
