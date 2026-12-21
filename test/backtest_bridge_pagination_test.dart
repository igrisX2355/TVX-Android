import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/chart.dart';
import 'package:tvx_pro/main.dart';
import 'package:tvx_pro/markets.dart';
import 'package:tvx_pro/trading.dart';

final _start = DateTime.utc(2025, 2, 11).millisecondsSinceEpoch ~/ 1000;
Candle _bar(int time, {bool stop = false}) =>
    Candle(time, 100, 101, stop ? 90 : 99, 100, 1);
PricePane _pane(WidgetTester t) => t.widget<PricePane>(find.byType(PricePane));

Future<void> _frame(WidgetTester t, String frame) async {
  await t.tap(find.byTooltip('Timeframe'));
  await t.pumpAndSettle();
  // TimeframePicker uses lazily built grid chips, not ListTile rows. Find the
  // visible label directly and scroll the sheet until its chip is built.
  final option = find.text(frame);
  final group = frame.endsWith('M')
      ? 'Days+'
      : switch (frame.substring(frame.length - 1).toLowerCase()) {
          's' => 'Seconds',
          'm' => 'Minutes',
          'h' => 'Hours',
          _ => 'Days+',
        };
  await t.tap(find.text(group));
  await t.pumpAndSettle();
  final scrollable = find
      .descendant(
        of: find.byType(BottomSheet).last,
        matching: find.byType(Scrollable),
      )
      .last;
  await t.scrollUntilVisible(
    option,
    180,
    scrollable: scrollable,
    maxScrolls: 20,
  );
  await t.pumpAndSettle();
  await Scrollable.ensureVisible(t.element(option), alignment: .5);
  await t.pumpAndSettle();
  expect(option.hitTestable(), findsOneWidget);
  await t.tap(option);
  await t.pumpAndSettle();
  expect(_pane(t).frame, frame);
}

void main() {
  for (final scenario in [
    (frame: '1W', repeated: false),
    (frame: '1M', repeated: false),
    (frame: '1W', repeated: true),
  ]) {
    final frame = scenario.frame;
    testWidgets('M5 to $frame paged bridge, repeated page=${scenario.repeated}', (
      t,
    ) async {
      final markets = (await t.runAsync(loadMarkets))!;
      final market = markets.firstWhere((m) => m.key == 'Dukascopy:xauusd');
      final hourly = [for (var i = 0; i < 8; i++) _bar(_start + i * 3600)];
      final book = TradingBook();
      final id = book.startReplay(market, '1h', hourly.first);
      book.place(
        market,
        '1h',
        hourly.first,
        replay: true,
        side: 'long',
        quantity: 1,
        stop: 95,
        target: 120,
      );
      book.seekReplay(market, '1h', hourly, 1, 5);
      book.captureReplaySession(
        id,
        chartState: {'key': market.key, 'frame': '1h'},
        nativeDrawings: [],
        replayData: {
          'bars': [
            for (final b in hourly)
              [b.time, b.open, b.high, b.low, b.close, b.volume],
          ],
          'cursor': 5,
          'offline': false,
          'closedOnly': true,
        },
      );
      final initial = {
        'book': book.toJson(),
        'layout': 'Single',
        'active': 0,
        'records': <String, String>{},
        'telegramPromptShown': true,
        'panes': [
          {'key': market.key, 'frame': '1h'},
        ],
      };
      book.dispose();
      final end =
          DateTime.utc(
            2025,
            frame == '1W' ? 2 : 3,
            frame == '1W' ? 17 : 1,
          ).millisecondsSinceEpoch ~/
          1000;
      final target =
          DateTime.utc(
            2025,
            2,
            frame == '1W' ? 10 : 1,
          ).millisecondsSinceEpoch ~/
          1000;
      final previous =
          DateTime.utc(
            2025,
            frame == '1W' ? 2 : 1,
            frame == '1W' ? 3 : 1,
          ).millisecondsSinceEpoch ~/
          1000;
      final fine = [
        for (var time = _start; time < end; time += 300)
          _bar(time, stop: time == _start + 86400),
      ];
      final requests = <int>[];
      var bridging = false;
      await t.pumpWidget(
        TvxApp(
          markets,
          initial: initial,
          history: (m, f, {int? before}) async {
            if (f == '1h') return hourly;
            if (f == frame) return [_bar(previous), _bar(target)];
            if (f != '5m') throw StateError('Unexpected source frame $f');
            requests.add(before ?? end + 1);
            final eligible = fine
                .where(
                  (b) =>
                      bridging && scenario.repeated ||
                      before == null ||
                      b.time < before,
                )
                .toList();
            // Real providers return pages, never this entire multi-day interval.
            return eligible
                .skip(eligible.length > 300 ? eligible.length - 300 : 0)
                .toList();
          },
        ),
      );
      await t.pumpAndSettle();
      await _frame(t, '5m');
      await t.tap(find.byTooltip('Next bar'));
      await t.pumpAndSettle();
      final session = (initial['book'] as Map)['sessions'].single as Map;
      expect(session['replayCutoff'], _start + 18300);
      await _frame(t, frame);
      final before = requests.length;
      bridging = true;
      await t.tap(find.byTooltip('Next bar'));
      await t.pumpAndSettle();
      if (scenario.repeated) {
        expect(session['replayCutoff'], _start + 18300);
        expect(session['trades'], isEmpty);
        expect(session['openPositions'], hasLength(1));
        expect(requests.length - before, 2);
        expect(
          find.text('Source history did not advance. Tap Next to retry.'),
          findsOneWidget,
        );
        await t.pumpWidget(const SizedBox.shrink());
        return;
      }
      expect(session['replayCutoff'], end);
      expect(_pane(t).bars.last.time, target);
      expect(requests.length - before, greaterThan(1));
      expect(session['trades'], hasLength(1));
      expect(session['trades'].single['exitReason'], 'stop_loss');
      expect(session['trades'].single['exitPrice'], 95);
      expect(session['trades'].single['exitTime'], _start + 86400);
      expect(session['openPositions'], isEmpty);
      await t.pumpWidget(const SizedBox.shrink());
    });
  }
}
