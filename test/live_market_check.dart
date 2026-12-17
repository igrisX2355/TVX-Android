import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/feeds.dart';
import 'package:tvx_pro/markets.dart';

// Opt-in network smoke check. Keep connection failures out of the offline suite.
void main() {
  test(
    'live BTCUSDT history and successive minute and daily updates',
    () async {
      const market = Instrument(
        'BTCUSDT',
        'Bitcoin',
        'Binance',
        'BTCUSDT',
        'Crypto',
        2,
      );
      final history = await fetchHistory(market, '1m');
      expect(history.length, greaterThan(1));
      final channels = {
        for (final f in ['1m', '1D']) binanceChannel(market, f): 0,
      };
      var trades = 0;
      final ready = Completer<void>();
      final live = BinanceLive(
        connectBinance,
        (name, candle) {
          channels[name] = channels[name]! + 1;
          if (trades >= 2 &&
              channels.values.every((n) => n >= 2) &&
              !ready.isCompleted) {
            ready.complete();
          }
        },
        () {},
        trade: (pair, ms, price) {
          if (pair == 'BTCUSDT' && price > 0) trades++;
        },
      );
      try {
        live.subscribe({...channels.keys, 'btcusdt@trade'});
        await ready.future.timeout(const Duration(seconds: 30));
      } finally {
        live.subscribe({});
      }
    },
    timeout: const Timeout(Duration(seconds: 70)),
  );
}
