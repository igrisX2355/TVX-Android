import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/browse.dart';
import 'package:tvx_pro/duka_go.dart';
import 'package:tvx_pro/main.dart';
import 'package:tvx_pro/markets.dart';

void main() {
  testWidgets('watchlist and Explore Dukascopy quotes stay synchronized', (
    tester,
  ) async {
    final markets = (await tester.runAsync(loadMarkets))!;
    final day = DateTime.now().millisecondsSinceEpoch ~/ 86400000 * 86400;
    final entered = <String>{};
    final bothStarted = Completer<void>();
    final release = Completer<void>();
    var inFlight = 0, peak = 0;

    await tester.pumpWidget(
      TvxApp(
        markets,
        initial: const {
            'telegramPromptShown': true,
          'watch': ['Dukascopy:eurusd', 'Dukascopy:gbpjpy'],
        },
        history: (market, frame, {int? before}) async => [
          Candle(day, 100, 102, 99, 101, 10),
        ],
        dukaSource: (market, since) async {
          entered.add(market.key);
          inFlight++;
          if (inFlight > peak) peak = inFlight;
          if (entered.contains('Dukascopy:eurusd') &&
              entered.contains('Dukascopy:gbpjpy') &&
              !bothStarted.isCompleted) {
            bothStarted.complete();
          }
          await release.future;
          inFlight--;
          return [
            DukaTick(since + 1, market.symbol == 'EURUSD' ? 1.2345 : 103, 1),
          ];
        },
      ),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    expect(bothStarted.isCompleted, isTrue);
    expect(peak, entered.length);
    release.complete();
    await tester.pump(const Duration(milliseconds: 60));
    await tester.pump();

    await tester.tap(find.text('Explore').last);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(milliseconds: 60));
    await tester.pump();
    QuoteView quote(String symbol) => [
      for (final element in find.byType(QuoteView).evaluate())
        element.widget as QuoteView,
    ].singleWhere((view) => view.m.symbol == symbol);
    expect(quote('XAUUSD').bars.last.close, 103);
    await tester.tap(find.text('Watchlist').last);
    await tester.pumpAndSettle();
    expect(quote('EURUSD').bars.last.close, 1.2345);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
