import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/dukascopy.dart';
import 'package:tvx_pro/feeds.dart';
import 'package:tvx_pro/markets.dart';

void main() {
  const duka = Instrument('EURUSD', 'Euro', 'Dukascopy', 'eurusd', 'Forex', 5);
  const binance = Instrument(
    'BTCUSDT',
    'Bitcoin / TetherUS',
    'Binance',
    'BTCUSDT',
    'Crypto',
    2,
  );

  test('both providers expose the requested candle intervals', () {
    expect(timeframesFor(duka), containsAll(['30m', '45m', '2h']));
    expect(timeframesFor(binance), containsAll(['30m', '45m', '2h']));
  });

  test(
    'history rejects custom intervals until live transport supports them',
    () async {
      for (final market in [duka, binance]) {
        expect(providerSupportsTimeframe(market, '45m'), isTrue);
        expect(providerSupportsTimeframe(market, '7m'), isFalse);
        await expectLater(fetchHistory(market, '7m'), throwsArgumentError);
      }
      expect(() => binanceChannel(binance, '7m'), throwsArgumentError);
    },
  );

  test('Binance uses a distinct logical 45m channel', () {
    expect(binanceChannel(binance, '30m'), 'btcusdt@kline_30m');
    expect(binanceChannel(binance, '45m'), 'btcusdt@kline_45m');
    expect(binanceChannel(binance, '2h'), 'btcusdt@kline_2h');
  });

  test('Dukascopy buckets the requested periods at their UTC boundaries', () {
    expect(dukaBucket(1799, '30m'), 0);
    expect(dukaBucket(1800, '30m'), 1800);
    expect(dukaBucket(2699, '45m'), 0);
    expect(dukaBucket(2700, '45m'), 2700);
    expect(dukaBucket(7199, '2h'), 0);
    expect(dukaBucket(7200, '2h'), 7200);
  });

  test('45m aggregation combines OHLCV on UTC boundaries', () {
    final bars = aggregateCandles([
      const Candle(0, 100, 102, 99, 101, 2),
      const Candle(900, 101, 104, 100, 103, 3),
      const Candle(1800, 103, 105, 102, 104, 4),
      const Candle(2700, 104, 106, 103, 105, 5),
    ], '45m');
    expect(
      bars
          .map((b) => (b.time, b.open, b.high, b.low, b.close, b.volume))
          .toList(),
      [(0, 100, 105, 99, 104, 9), (2700, 104, 106, 103, 105, 5)],
    );
  });

  test(
    'Binance live replaces a source candle and projects 45m updates',
    () async {
      final socket = StreamController<String>();
      final connected = Completer<Uri>();
      final emitted = <Candle>[];
      var nextUpdate = Completer<void>();
      final channel = binanceChannel(binance, '45m');
      final live = BinanceLive(
        (uri) {
          connected.complete(uri);
          return socket.stream;
        },
        (name, bar) {
          expect(name, channel);
          emitted.add(bar);
          if (!nextUpdate.isCompleted) nextUpdate.complete();
        },
        () {},
        seed: (_) async => const [
          Candle(0, 100, 103, 99, 102, 2),
          Candle(900, 102, 106, 101, 104, 3),
          Candle(1800, 104, 107, 103, 106, 4),
        ],
      );
      live.subscribe({channel});
      final uri = await connected.future.timeout(const Duration(seconds: 2));
      expect(uri.queryParameters['streams'], 'btcusdt@kline_15m');

      void send(
        int time,
        int event,
        String high,
        String low,
        String close,
        String volume, {
        bool closed = false,
      }) {
        socket.add(
          jsonEncode({
            'stream': 'btcusdt@kline_15m',
            'data': {
              'e': 'kline',
              'E': event,
              's': 'BTCUSDT',
              'k': {
                't': time * 1000,
                'i': '15m',
                's': 'BTCUSDT',
                'x': closed,
                'o': time == 2700 ? '110' : '104',
                'h': high,
                'l': low,
                'c': close,
                'v': volume,
              },
            },
          }),
        );
      }

      nextUpdate = Completer<void>();
      send(1800, 1000, '110', '102', '108', '5');
      await nextUpdate.future.timeout(const Duration(seconds: 2));
      expect(
        (
          emitted.last.time,
          emitted.last.open,
          emitted.last.high,
          emitted.last.low,
          emitted.last.close,
          emitted.last.volume,
        ),
        (0, 100, 110, 99, 108, 10),
      );

      // The same 15m candle is cumulative; replacing it must not add its old volume.
      nextUpdate = Completer<void>();
      send(1800, 1001, '111', '101', '109', '6');
      await nextUpdate.future.timeout(const Duration(seconds: 2));
      expect(emitted.last.volume, 11);

      nextUpdate = Completer<void>();
      send(1800, 1002, '111', '101', '109', '6', closed: true);
      await nextUpdate.future.timeout(const Duration(seconds: 2));
      nextUpdate = Completer<void>();
      send(2700, 1003, '112', '109', '111', '2');
      await nextUpdate.future.timeout(const Duration(seconds: 2));
      expect(emitted.last.time, 2700);
      live.subscribe(const {});
      await socket.close();
    },
  );
}
