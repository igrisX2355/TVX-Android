import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/chart.dart';
import 'package:tvx_pro/markets.dart';
import 'package:tvx_pro/trading.dart';

void main() {
  test(
    'indicator fractions survive serialization and reject invalid sizes',
    () {
      final view = ChartView();
      view.restorePaneFractions({'qt': .24, 'plot:RSI 14': .19, 'bad': -1});
      final restored = ChartView()
        ..restorePaneFractions(jsonDecode(jsonEncode(view.toJson())));
      expect(restored.toJson(), {'qt': .24, 'plot:RSI 14': .19});
    },
  );

  test('paper defaults use thirty pips for gold, forex and indices', () {
    const cases = [
      (
        Instrument('XAUUSD', 'Gold', 'Dukascopy', 'xauusd', 'Metal', 2),
        2500.0,
        3.0,
      ),
      (
        Instrument('EURUSD', 'Euro', 'Dukascopy', 'eurusd', 'Forex', 5),
        1.1,
        .003,
      ),
      (
        Instrument('USDJPY', 'Yen', 'Dukascopy', 'usdjpy', 'Forex', 3),
        150.0,
        .3,
      ),
      (
        Instrument('US30', 'Dow', 'Dukascopy', 'usa30idxusd', 'Index', 2),
        42000.0,
        30.0,
      ),
    ];
    for (final (market, price, distance) in cases) {
      for (final side in ['long', 'short']) {
        final book = TradingBook();
        book.place(
          market,
          '1m',
          Candle(60, price, price, price, price, 1),
          replay: false,
          side: side,
          quantity: 1,
        );
        final position = book.positions(market, '1m', false).single;
        final direction = side == 'long' ? 1 : -1;
        expect(
          position['stopLossPrice'],
          closeTo(price - direction * distance, 1e-8),
        );
        expect(
          position['takeProfitPrice'],
          closeTo(price + direction * distance, 1e-8),
        );
      }
    }
  });
}
