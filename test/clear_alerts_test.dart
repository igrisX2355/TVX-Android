import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/markets.dart';
import 'package:tvx_pro/trading.dart';
import 'package:tvx_pro/main.dart';

const _instrument = Instrument(
  'BTCUSD',
  'Bitcoin',
  'Dukascopy',
  'BTCUSD',
  'Crypto',
  2,
);
const _bar = Candle(60, 100, 110, 90, 100, 1);

void main() {
  test('cloud alerts restore once as linked paper alerts', () {
    final book = TradingBook();
    final first = book.addCloudAlert(
      market: _instrument,
      id: 'cloud-alert-1',
      price: 105.12345,
      above: true,
      createdAt: DateTime.utc(2026, 12, 22).toIso8601String(),
    );
    final duplicate = book.addCloudAlert(
      market: _instrument,
      id: 'cloud-alert-1',
      price: 105.12345,
      above: true,
      createdAt: DateTime.utc(2026, 12, 22).toIso8601String(),
    );

    expect(first, same(duplicate));
    expect(first?['cloudAlertId'], 'cloud-alert-1');
    expect(first?['price'], 105.12345);
    expect(book.paper, hasLength(1));
    expect(book.paper.single['priceActions'], hasLength(1));
  });

  test('clear all removes paper and replay alerts but keeps orders', () {
    final book = TradingBook();
    book.schedule(
      _instrument,
      '1m',
      _bar,
      replay: false,
      kind: 'alert',
      price: 105,
    );
    book.schedule(
      _instrument,
      '1m',
      _bar,
      replay: false,
      kind: 'limit',
      price: 95,
    );
    book.startReplay(_instrument, '1m', _bar);
    book.schedule(
      _instrument,
      '1m',
      _bar,
      replay: true,
      kind: 'alert',
      price: 106,
    );

    book.clearAllAlerts();

    expect(book.paper.single['priceActions'], hasLength(1));
    expect(book.paper.single['priceActions'].single['kind'], 'limit');
    expect(book.sessions.single['priceActions'], isEmpty);
  });
}
