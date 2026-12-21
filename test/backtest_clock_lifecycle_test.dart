import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/chart.dart';
import 'package:tvx_pro/main.dart';
import 'package:tvx_pro/markets.dart';
import 'package:tvx_pro/trading.dart';

const _csvBars = [
  Candle(60, 100, 102, 99, 101, 1),
  Candle(120, 101, 103, 100, 102, 1),
  Candle(180, 102, 104, 101, 103, 1),
  Candle(240, 103, 105, 102, 104, 1),
  Candle(300, 104, 106, 103, 105, 1),
];
List<num> _row(Candle b) => [b.time, b.open, b.high, b.low, b.close, b.volume];

void main() {
  testWidgets(
    'CSV final partial display bucket stops autoplay instead of spinning forever',
    (t) async {
      final markets = (await t.runAsync(loadMarkets))!;
      final market = markets.firstWhere((m) => m.key == 'Dukascopy:xauusd');
      final book = TradingBook();
      final id = book.startReplay(
        market,
        '1m',
        _csvBars.first,
        datasetId: 'tvx-csv-end',
      );
      book.seekReplay(
        market,
        '1m',
        _csvBars,
        1,
        _csvBars.length,
        datasetId: 'tvx-csv-end',
      );
      book.captureReplaySession(
        id,
        chartState: {'key': market.key, 'frame': '1m', 'replayFrame': '5m'},
        nativeDrawings: [],
        replayData: {
          'bars': _csvBars.map(_row).toList(),
          'cursor': 5,
          'offline': true,
          'csvId': 'tvx-csv-end',
          'closedOnly': true,
          'speed': 1,
        },
      );
      final saved = book.toJson();
      book.dispose();
      await t.pumpWidget(
        TvxApp(
          markets,
          initial: {
          'telegramPromptShown': true,
            'book': saved,
            'layout': 'Single',
            'active': 0,
            'records': <String, String>{},
            'panes': [
              {'key': market.key, 'frame': '1m'},
            ],
          },
          history: (m, f, {int? before}) async => _csvBars,
        ),
      );
      await t.pumpAndSettle();
      expect(t.widget<PricePane>(find.byType(PricePane)).frame, '5m');
      await t.tap(find.byTooltip('Play or pause'));
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      await t.pump();
      expect(find.byIcon(Icons.pause), findsNothing);
      expect(
        find.text('Reached the last available CSV candle.'),
        findsOneWidget,
      );
      await t.pump(const Duration(seconds: 3));
      expect(t.widget<PricePane>(find.byType(PricePane)).bars.last.close, 105);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'new replay clears mixed observation metadata left by prior session',
    (t) async {
      final markets = (await t.runAsync(loadMarkets))!;
      final market = markets.firstWhere((m) => m.key == 'Dukascopy:xauusd');
      final day = DateTime.utc(2025, 2, 11).millisecondsSinceEpoch ~/ 1000;
      final hours = [
        for (var i = 0; i < 5; i++)
          Candle(
            day + i * 3600,
            100 + i.toDouble(),
            102 + i.toDouble(),
            99 + i.toDouble(),
            101 + i.toDouble(),
            1,
          ),
      ];
      await t.pumpWidget(
        TvxApp(markets, history: (m, f, {int? before}) async => hours),
      );
      await t.pumpAndSettle();
      // Exercise the same terminal entry points used by chart commands while
      // retaining the pane, as exit/reload does in the application.
      final dynamic terminal = t.state(
        find.byWidgetPredicate((w) => w.runtimeType.toString() == '_Terminal'),
      );
      terminal.open(market, frame: '1h');
      await t.pumpAndSettle();
      terminal.startReplay(0);
      await t.pumpAndSettle();
      terminal.p.dynamicClock = true;
      terminal.p.observationFrames[hours[1].time] = '5m';
      terminal.p.reviewFrame = '5m';
      terminal.p.reviewBars = [hours.first];
      terminal.exitReplay();
      await t.pumpAndSettle();
      expect(terminal.p.dynamicClock, false);
      expect(terminal.p.observationFrames, isEmpty);
      expect(terminal.p.reviewBars, isEmpty);
      terminal.startReplay(0);
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Next bar'));
      await t.pumpAndSettle();
      expect(terminal.book.replayState['replayCutoff'], day + 7200);
      expect(terminal.book.replayState['executionTimeframe'], '1h');
      await t.pumpWidget(const SizedBox.shrink());
    },
  );
}
