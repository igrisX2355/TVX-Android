import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/chart.dart';
import 'package:tvx_pro/duka_go.dart';
import 'package:tvx_pro/main.dart';
import 'package:tvx_pro/markets.dart';

void main() {
  testWidgets(
    'a buy limit remains a limit when the bid crosses before confirmation',
    (tester) async {
      final markets = (await tester.runAsync(loadMarkets))!;
      final now = DateTime.now().millisecondsSinceEpoch ~/ 300000 * 300;
      var bid = 100.0;
      await tester.pumpWidget(
        TvxApp(
          markets,
          initial: const {
            'telegramPromptShown': true,
            'watch': ['Dukascopy:xauusd'],
          },
          history: (market, frame, {int? before}) async => [
            Candle(now, 100, 101, 99, 100, 7),
          ],
          dukaSource: (market, since) async => [DukaTick(since + 1, bid, 1)],
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('XAUUSD').first);
      await tester.pumpAndSettle();
      PricePane pane() => tester.widget<PricePane>(find.byType(PricePane));
      pane().onPriceActions!(0, 95);
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Buy 1 XAUUSD'));
      await tester.pumpAndSettle();
      bid = 93;
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(pane().bars.last.close, 93);
      await tester.tap(find.text('Place order'));
      await tester.pumpAndSettle();
      expect(pane().positions.single['entryPrice'], 95);
      expect(pane().pendingLimits, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('pending limit alone supports the eye and one-tap cancellation', (
    tester,
  ) async {
    final markets = (await tester.runAsync(loadMarkets))!;
    final now = DateTime.now().millisecondsSinceEpoch ~/ 300000 * 300;
    await tester.pumpWidget(
      TvxApp(
        markets,
        initial: const {
          'telegramPromptShown': true,
          'watch': ['Dukascopy:xauusd'],
        },
        history: (market, frame, {int? before}) async => [
          Candle(now, 100, 101, 94, 100, 7),
        ],
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('XAUUSD').first);
    await tester.pumpAndSettle();
    PricePane pane() => tester.widget<PricePane>(find.byType(PricePane));
    pane().onPriceActions!(0, 95);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Buy 1 XAUUSD'));
    await tester.pumpAndSettle();
    expect(find.text('Limit'), findsOneWidget);
    await tester.tap(find.text('Place order'));
    await tester.pumpAndSettle();
    final id = pane().pendingLimits.single['id'];
    expect(pane().positions, isEmpty);
    await tester.tap(find.byTooltip('Hide trades on chart'));
    await tester.pumpAndSettle();
    expect(pane().pendingLimits, isEmpty);
    await tester.tap(find.byTooltip('Show trades on chart'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('cancel-limit-$id')));
    await tester.pumpAndSettle();
    expect(pane().pendingLimits, isEmpty);
    expect(find.byTooltip('Hide trades on chart'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'Dukascopy bid updates the paper ticket and closes at the first bracket touched',
    (t) async {
      final instruments = (await t.runAsync(loadMarkets))!;
      final now = DateTime.now().millisecondsSinceEpoch;
      final start = (now ~/ 300000) * 300;
      var calls = 0;
      await t.pumpWidget(
        TvxApp(
          instruments,
          initial: const {
            'telegramPromptShown': true,
            'watch': ['Dukascopy:xauusd'],
          },
          history: (m, f, {int? before}) async => [
            for (var i = 9; i >= 0; i--)
              Candle(start - i * 300, 100, 102, 99, 101, 7),
          ],
          dukaSource: (market, since) async {
            expect(market.key, 'Dukascopy:xauusd');
            calls++;
            return calls <= 2
                ? [DukaTick(since + 1, 103, 1)]
                : [DukaTick(since + 1, 110, 1), DukaTick(since + 2, 92, 1)];
          },
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('XAUUSD').first);
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Trade'));
      await t.pumpAndSettle();
      await t.tap(find.text('Buy'));
      await t.pumpAndSettle();
      PricePane pane() => t.widget<PricePane>(find.byType(PricePane));
      expect(pane().positions.single['entryPrice'], 103);
      await t.pump(const Duration(seconds: 3));
      await t.pumpAndSettle();
      expect(pane().positions, isEmpty);
      expect(pane().bars.last.close, 92);
      await t.tap(find.byTooltip('Trade'));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Dashboard'));
      await t.pumpAndSettle();
      await t.drag(
        find.byKey(const ValueKey('paper-ledger')),
        const Offset(0, -450),
      );
      await t.pumpAndSettle();
      expect(find.text('Take profit'), findsOneWidget);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets('paper fills at the displayed price during tick cooldown', (
    t,
  ) async {
    final markets = (await t.runAsync(loadMarkets))!;
    var calls = 0;
    await t.pumpWidget(
      TvxApp(
        markets,
        initial: const {
          'telegramPromptShown': true,
          'watch': ['Dukascopy:xauusd'],
        },
        history: (m, f, {int? before}) async => [
          const Candle(60, 100, 101, 99, 100, 1),
        ],
        dukaSource: (m, since) async {
          calls++;
          if (calls == 1) throw StateError('Unavailable');
          return [DukaTick(since + 1, 101, 1)];
        },
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('XAUUSD').first);
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Trade'));
    await t.pumpAndSettle();
    expect(calls, 1);
    expect(find.text('Quote paused'), findsNothing);
    await t.tap(find.text('Buy'));
    await t.pumpAndSettle();
    expect(
      t
          .widget<PricePane>(find.byType(PricePane))
          .positions
          .single['entryPrice'],
      100,
    );
    expect(find.text('Buy'), findsOneWidget);
    await t.tap(find.byTooltip('Hide trades on chart'));
    await t.pumpAndSettle();
    expect(find.text('Buy'), findsNothing);
    await t.tap(find.byTooltip('Show trades on chart'));
    await t.pumpAndSettle();
    expect(find.text('Buy'), findsOneWidget);
    await t.pump(const Duration(minutes: 1));
    await t.pumpAndSettle();
    expect(calls, greaterThanOrEqualTo(2));
    expect(find.text('Quote paused'), findsNothing);
    await t.pumpWidget(const SizedBox.shrink());
  });
}
