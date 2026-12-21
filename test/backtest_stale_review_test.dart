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

PricePane _pane(WidgetTester t) => t.widget<PricePane>(find.byType(PricePane));
Future<void> _tap(WidgetTester t, String tooltip) async {
  await t.tap(find.byTooltip(tooltip));
  await t.pumpAndSettle();
}

void main() {
  testWidgets(
    'stale fine review cannot overwrite history loaded after a newer seek',
    (t) async {
      final markets = (await t.runAsync(loadMarkets))!;
      final market = markets.firstWhere((m) => m.key == 'Dukascopy:xauusd');
      final initial = _fixture(market);
      final book = TradingBook()..restore(initial['book']);
      final seconds45 = [
        for (var i = 0; i <= 80; i++)
          Candle(_day + 18000 + i * 45, 106, 107, 105, 106, 1),
      ];
      final tape = [..._hourly.take(5), ...seconds45];
      book.seekReplay(
        market,
        '1h',
        tape,
        5,
        tape.length,
        candleFrames: {for (final b in seconds45) b.time: '45s'},
      );
      final session = book.sessions.single;
      book.captureReplaySession(
        session['id'],
        chartState: {
          ...session['chartState'] as Map<String, dynamic>,
          'replayFrame': '5m',
          'replayView': {
            'frame': '5m',
            'bars': [
              for (final b in _fine.where((b) => b.time < _day + 21600))
                [b.time, b.open, b.high, b.low, b.close, b.volume],
            ],
            'until': _day + 21645,
            'before': _day,
            'exhausted': false,
            'comparisons': <String, dynamic>{},
          },
        },
        nativeDrawings: (session['nativeDrawings'] as List)
            .cast<Map<String, dynamic>>(),
        replayData: {
          'bars': [
            for (final b in tape)
              [b.time, b.open, b.high, b.low, b.close, b.volume],
          ],
          'cursor': tape.length,
          'offline': false,
          'closedOnly': true,
          'speed': 1,
          'dynamicClock': true,
          'reviewCutoff': _day + 21645,
          'candleFrames': {for (final b in seconds45) '${b.time}': '45s'},
        },
      );
      initial['book'] = book.toJson();
      book.dispose();
      final gate = Completer<List<Candle>>();
      var requested = false;
      final older = Candle(_day - 300, 100, 101, 99, 100, 1);
      await t.pumpWidget(
        TvxApp(
          markets,
          initial: initial,
          history: (m, f, {int? before}) async {
            if (f == '15s') {
              requested = true;
              return gate.future;
            }
            if (f == '5m')
              return before != null && before <= _day ? [older] : _fine;
            return _hourly;
          },
        ),
      );
      await t.pumpAndSettle();
      await _tap(t, 'Previous bar');
      expect(_pane(t).bars.last.time, _day + 21300);
      await t.tap(find.byTooltip('Previous bar'));
      await t.pump();
      expect(requested, true);
      await t.tap(find.byTooltip('Seek backtest'));
      await t.pump(const Duration(milliseconds: 300));
      await t.pump();
      t.widget<Slider>(find.byType(Slider)).onChanged!(4);
      await t.pump();
      await t.tap(find.text('Go'));
      await t.pump(const Duration(milliseconds: 300));
      await t.pump();
      expect(_pane(t).bars.last.time, _day + 14100);
      _pane(t).onOlder();
      await t.pump();
      await t.pump();
      expect(_pane(t).bars.first.time, older.time);
      final saved = initial['book']['sessions'].single as Map<String, dynamic>;
      final ledgerBefore = jsonEncode(saved['replayData']);
      gate.complete([Candle(_day + 21285, 106, 107, 105, 106, 1)]);
      await t.pumpAndSettle();
      expect(_pane(t).bars.first.time, older.time);
      expect(_pane(t).bars.last.time, _day + 14100);
      expect(jsonEncode(saved['replayData']), ledgerBefore);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );
}
