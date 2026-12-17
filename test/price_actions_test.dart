import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/markets.dart';
import 'package:tvx_pro/trading.dart';

const market = Instrument(
  'EURCHF',
  'Euro / Franc',
  'Dukascopy',
  'eurchf',
  'Forex',
  5,
  code: 'EUR-CHF',
);
const bar = Candle(60, 100, 108, 92, 100, 5);

void main() {
  test('limit ignores old extremes, survives restart and fills only once', () {
    final book = TradingBook();
    book.schedule(
      market,
      '1m',
      bar,
      replay: false,
      kind: 'limit',
      side: 'long',
      price: 95,
      quantity: 2,
    );
    final restored = TradingBook()..restore(book.toJson());
    expect(restored.paper.single['label'], 'Paper EURCHF 1m');
    restored.mark(
      market,
      '1m',
      const Candle(60, 100, 108, 92, 99, 6),
      replay: false,
    );
    expect(restored.positions(market, '1m', false), isEmpty);
    restored.mark(
      market,
      '1m',
      const Candle(60, 100, 108, 92, 94, 7),
      replay: false,
    );
    final p = restored.positions(market, '1m', false).single;
    expect(p['entryPrice'], 94); // executable bid improves a buy limit
    expect(p['quantity'], 2);
    expect(
      restored.priceActions(market, '1m', false).single['status'],
      'filled',
    );
    restored.mark(
      market,
      '1m',
      const Candle(60, 100, 108, 91, 93, 8),
      replay: false,
    );
    expect(restored.positions(market, '1m', false).single['quantity'], 2);
  });

  test('stop gap fills at the open and cancelled orders never fill', () {
    final book = TradingBook();
    book.schedule(
      market,
      '1m',
      bar,
      replay: false,
      kind: 'stop',
      side: 'long',
      price: 105,
    );
    book.schedule(
      market,
      '1m',
      bar,
      replay: false,
      kind: 'limit',
      side: 'short',
      price: 106,
    );
    final cancel = book.priceActions(market, '1m', false).last;
    book.cancelAction(market, '1m', false, cancel['id']);
    book.mark(
      market,
      '1m',
      const Candle(120, 110, 112, 108, 111, 2),
      replay: false,
    );
    expect(book.positions(market, '1m', false).single['entryPrice'], 110);
    expect(cancel['status'], 'cancelled');
  });

  test(
    'alerts trigger once on new movement and replay review is read only',
    () {
      final book = TradingBook()..startReplay(market, '1m', bar);
      book.schedule(market, '1m', bar, replay: true, kind: 'alert', price: 104);
      book.mark(
        market,
        '1m',
        const Candle(120, 100, 106, 99, 105, 8),
        replay: true,
      );
      expect(
        book.priceActions(market, '1m', true).single['status'],
        'triggered',
      );
      expect(book.positions(market, '1m', true), isEmpty);
      final restored = TradingBook()..restore(book.toJson());
      expect(
        restored.priceActions(market, '1m', true).single['status'],
        'triggered',
      );
    },
  );
}
