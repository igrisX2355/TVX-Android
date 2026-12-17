import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/markets.dart';
import 'package:tvx_pro/replay_view.dart';

int utc(int year, int month, int day) =>
    DateTime.utc(year, month, day).millisecondsSinceEpoch ~/ 1000;
List<num> values(Candle bar) => [
  bar.time,
  bar.open,
  bar.high,
  bar.low,
  bar.close,
  bar.volume,
];

void main() {
  test(
    'freezing excludes a forming snapshot even after the clock advances',
    () {
      final t = utc(2025, 2, 3);
      final closed = Candle(t, 10, 12, 9, 11, 2);
      final forming = Candle(t + 60, 11, 11, 10, 10, 1);
      final snapshot = [closed, forming];
      final frozen = freezeReplayBars(snapshot, '1m', t + 90);
      expect(frozen, [closed]);
      expect(identical(frozen.single, closed), isTrue);
      // A later replay clock cannot reveal the discarded stale partial candle.
      expect(freezeReplayBars(frozen, '1m', t + 600), [closed]);
      expect(snapshot, [closed, forming]);
    },
  );

  test(
    'freezing preserves canonical prefix and only closed unexecuted suffix',
    () {
      final t = utc(2025, 2, 3);
      final bars = [
        Candle(t, 10, 12, 9, 11, 2),
        Candle(t + 60, 11, 13, 10, 12, 3),
        Candle(t + 120, 12, 14, 11, 13, 4),
        Candle(t + 180, 13, 15, 12, 14, 5),
      ];
      final frozen = freezeReplayBars(bars, '1m', t + 180, executed: 1);
      expect(frozen, bars.take(3).toList());
      expect(identical(frozen[0], bars[0]), isTrue);
      // Canonical executed history survives an older imported cutoff.
      expect(
        freezeReplayBars(bars, '1m', t - 1, executed: 2),
        bars.take(2).toList(),
      );
      expect(
        () => freezeReplayBars(bars, '1m', t, executed: 5),
        throwsRangeError,
      );
      expect(freezeReplayBars([], '1m', t), isEmpty);
    },
  );

  test(
    'safe aggregation respects execution boundaries and calendar months',
    () {
      for (final pair in [
        ('1m', '5m'),
        ('45s', '15m'),
        ('4h', '1W'),
        ('1D', '1M'),
        ('1h', '1M'),
        ('1M', '1M'),
      ]) {
        expect(canAggregateReplay(pair.$1, pair.$2), isTrue, reason: '$pair');
      }
      for (final pair in [
        ('5m', '1m'),
        ('45s', '1m'),
        ('45s', '5m'),
        ('1D', '4h'),
        ('1W', '1M'),
        ('1M', '1W'),
        ('1M', '1D'),
      ]) {
        expect(canAggregateReplay(pair.$1, pair.$2), isFalse, reason: '$pair');
      }
    },
  );

  test('display OHLCV uses only the revealed execution prefix', () {
    final t = utc(2025, 2, 3);
    final dataset = [
      Candle(t, 10, 13, 9, 12, 2),
      Candle(t + 60, 12, 15, 11, 14, 3),
      Candle(t + 120, 14, 14, 7, 8, 4),
      Candle(t + 180, 8, 999, 1, 900, 1000),
    ];
    final prefix = dataset.take(3).toList();
    final projected = aggregateReplayView(prefix, '5m');
    expect(projected, hasLength(1));
    expect(values(projected.single), [t, 10, 15, 7, 8, 9]);
    // Revealing the next execution candle updates the same display bucket;
    // its high/low/close/volume must never appear before that reveal.
    expect(values(aggregateReplayView(dataset, '5m').single), [
      t,
      10,
      999,
      1,
      900,
      1009,
    ]);
    expect(prefix.last.close, 8);
  });

  test(
    'truncated first bucket is removed once a full-boundary bucket exists',
    () {
      final t = utc(2025, 2, 3);
      final prefix = [
        Candle(t + 60, 10, 999, 1, 20, 100),
        Candle(t + 240, 20, 25, 19, 22, 50),
        Candle(t + 300, 22, 24, 21, 23, 2),
        Candle(t + 360, 23, 28, 22, 27, 3),
      ];
      expect(aggregateReplayView(prefix, '5m').map(values).toList(), [
        [t + 300, 22, 28, 21, 27, 5],
      ]);
      // Until a later bucket is revealed, retain the only current partial bar.
      expect(aggregateReplayView(prefix.take(2).toList(), '5m'), hasLength(1));
      expect(aggregateReplayView([], '5m'), isEmpty);
    },
  );

  test(
    'weekly projection starts Monday and monthly projection rolls calendars',
    () {
      final monday = utc(2025, 2, 3);
      final week = [
        Candle(monday, 10, 12, 9, 11, 2),
        Candle(monday + 4 * 86400, 11, 16, 10, 15, 3),
        Candle(monday + 7 * 86400, 15, 18, 14, 17, 4),
      ];
      expect(aggregateReplayView(week, '1W').map(values).toList(), [
        [monday, 10, 16, 9, 15, 5],
        [monday + 7 * 86400, 15, 18, 14, 17, 4],
      ]);
      final feb = utc(2024, 2, 1), march = utc(2024, 3, 1);
      expect(
        aggregateReplayView([
          Candle(feb, 10, 12, 9, 11, 2),
          Candle(utc(2024, 2, 29), 11, 16, 10, 15, 3),
          Candle(march, 15, 18, 14, 17, 4),
        ], '1M').map(values).toList(),
        [
          [feb, 10, 16, 9, 15, 5],
          [march, 15, 18, 14, 17, 4],
        ],
      );
    },
  );
}
