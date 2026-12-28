import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/duka_go.dart';
import 'package:tvx_pro/dukascopy.dart';
import 'package:tvx_pro/markets.dart';

void main() {
  test(
    'older limit recovery clips the submission minute before aggregating',
    () async {
      const instrument = Instrument(
        'ABC',
        'Index',
        'Dukascopy',
        'abc',
        'Index',
        2,
        code: 'ABC',
      );
      final calls = <(String, int, int)>[];
      final bars = await dukaLimitBars(
        instrument,
        '5m',
        75000,
        300000,
        archive: (code, kind, from, until) async {
          calls.add((kind, from, until));
          return utf8.encode(
            jsonEncode({
              'rows': [
                [75000, 90, 90, 90, 90, 1],
                [76000, 100, 100, 100, 100, 0],
                [120000, 100, 110, 94, 101, 2],
                [300000, 90, 90, 90, 90, 1],
              ],
            }),
          );
        },
      );
      expect(calls, [('tick', 75001, 120000), ('minute', 120000, 300000)]);
      expect(bars.map((bar) => bar.low), [100, 94]);
    },
  );

  test('Go archive rows clip before aggregation and preserve bid volume', () {
    final data = {
      'rows': [
        [60000, 100, 102, 98, 101, 7],
        [120000, 101, 105, 99, 105, 3],
        [180000, 105, 109, 90, 97, 1],
      ],
    };
    final bar = decodeDuka(data, '5m', untilMs: 180000).single;
    expect(
      [bar.open, bar.high, bar.low, bar.close, bar.volume],
      [100, 105, 98, 105, 10],
    );
    expect(
      () => decodeDuka({
        'rows': [
          [60000, 100, 90, 80, 100, 1],
        ],
      }, '1m'),
      throwsFormatException,
    );
  });
  test('live bids roll at UTC boundaries and skip already applied ticks', () {
    final bars =
        dukaUpdates(const Candle(60, 100, 103, 99, 102, 5), '1m', const [
          DukaTick(65000, 105, 2),
          DukaTick(119999, 104, 3),
          DukaTick(120000, 103, 1),
          DukaTick(120001, 99, 2),
        ], 65000);
    expect(bars.map((b) => b.volume), [8, 1, 3]);
    expect(bars.first.high, 104);
    expect(bars.last.time, 120);
    expect(bars.last.open, 103);
    expect(bars.last.close, 99);
  });
  test('invalid and out of order ticks cannot drive a fill', () {
    for (final raw in ['[[2,1,1],[1,2,1]]', '[[1,0,3]]', '[[1,2,-1]]']) {
      expect(() => decodeDukaTicks(raw), throwsFormatException);
    }
  });
  test('reads native UTC milliseconds, bid and bid volume', () {
    final ticks = decodeDukaTicks('[[1767693600001,1.25,2]]');
    const expected = DukaTick(1767693600001, 1.25, 2);
    expect(ticks.single.timeMs, expected.timeMs);
    expect(ticks.single.bid, expected.bid);
    expect(ticks.single.volume, expected.volume);
    expect(decodeDukaTicks('[]'), isEmpty);
  });

  test('propagates native HTTP errors', () {
    expect(
      () => decodeDukaTicks('HTTP 429 rate limited'),
      throwsA(predicate((e) => e.toString().contains('HTTP 429'))),
    );
  });

  test('requires the catalog code before loading native libraries', () async {
    const market = Instrument('EURUSD', 'Euro', 'Dukascopy', '1', 'FX', 5);
    await expectLater(fetchDukaTicks(market, 0), throwsArgumentError);
  });
}
