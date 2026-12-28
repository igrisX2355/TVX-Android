import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/duka_go.dart';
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
  test(
    'restored limit ignores delayed ticks and earlier extremes but recovers a reversal',
    () async {
      final book = TradingBook();
      final order = paperLimitRequest(
        market,
        '1m',
        bar,
        side: 'long',
        price: 95,
        quantity: 2,
        submitted: DateTime.fromMillisecondsSinceEpoch(75000),
      );
      book.applyPaperLimit(market, order, const []);
      book.markPaperHistory(
        market,
        '1m',
        dukaUpdates(bar, '1m', const [
          DukaTick(74000, 88, 1),
          DukaTick(75000, 91, 1),
          DukaTick(76000, 102, 1),
        ], 73000),
      );
      final restored = TradingBook()..restore(book.toJson());
      final action = restored.priceActions(market, '1m', false).single;
      final account = restored.paper.single;
      expect(action['status'], 'pending');
      final recovered = await dukaLimitBars(
        market,
        '1m',
        75000,
        120000,
        source: (instrument, since) async => const [
          DukaTick(75000, 89, 1),
          DukaTick(78000, 94, 1),
          DukaTick(79000, 102, 1),
          DukaTick(120000, 87, 1),
        ],
      );
      expect(recovered.map((sample) => sample.close), [94, 102]);
      for (var attempt = 0; attempt < 2; attempt++) {
        restored.recoverLimit(
          account,
          action,
          recovered.map(LimitSample.new).toList(),
        );
      }
      expect(restored.positions(market, '1m', false).single['entryPrice'], 95);
      expect(account['lastMarketPrice'], 102);
    },
  );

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
    expect(p['entryPrice'], 95);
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

  for (final side in ['long', 'short']) {
    test(
      '$side paper limits fill at the chosen level on confirmation or gap',
      () {
        final book = TradingBook();
        final buy = side == 'long';
        final price = buy ? 95.0 : 105.0;
        final beyond = buy ? 90.0 : 110.0;
        final gap = Candle(120, beyond, 112, 89, beyond, 2);
        book.schedule(
          market,
          '1m',
          bar,
          replay: false,
          kind: 'limit',
          side: side,
          price: price,
        );
        book.mark(market, '1m', gap, replay: false);
        for (final limit in [price, beyond]) {
          book.schedule(
            market,
            '1m',
            gap,
            replay: false,
            kind: 'limit',
            side: side,
            price: limit,
          );
        }
        expect(
          book.positions(market, '1m', false).map((row) => row['entryPrice']),
          [price, price, beyond],
        );
        expect(
          book.priceActions(market, '1m', false).map((row) => row['fillPrice']),
          [price, price, beyond],
        );
      },
    );
  }

  test('a missed limit touch fills once without rewinding the latest mark', () {
    final book = TradingBook();
    final order = paperLimitRequest(
      market,
      '1m',
      bar,
      side: 'long',
      price: 95,
      quantity: 2,
      submitted: DateTime.fromMillisecondsSinceEpoch(75000),
    );
    const rebound = Candle(180, 103, 105, 100, 104, 3);
    book.place(
      market,
      '1m',
      rebound,
      replay: false,
      side: 'short',
      quantity: 1,
      attachBrackets: false,
    );
    for (var attempt = 0; attempt < 2; attempt++) {
      book.applyPaperLimit(market, order, const [
        Candle(60, 100, 108, 92, 99, 7),
        Candle(120, 99, 103, 93, 102, 1),
        rebound,
      ]);
    }
    final positions = book.positions(market, '1m', false);
    expect(positions, hasLength(2));
    expect(positions.last['entryPrice'], 95);
    expect(positions.last['entryBar']['time'], 120);
    expect(book.paper.single['lastMarketPrice'], 104);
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
