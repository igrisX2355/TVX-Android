import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/markets.dart';
import 'package:tvx_pro/trading.dart';

const market = Instrument('XAUUSD', 'Gold', 'Dukascopy', 'XAUUSD', 'Metal', 2);
const bars = [
  Candle(60, 100, 100, 100, 100, 1),
  Candle(120, 100, 110, 100, 110, 1),
  Candle(180, 110, 110, 95, 95, 1),
];
void main() {
  test(
    'deleting a partial close adjusts equity without reopening positions',
    () {
      final book = TradingBook();
      final id = book.startReplay(market, '1m', bars.first);
      book.place(
        market,
        '1m',
        bars.first,
        replay: true,
        side: 'long',
        quantity: 2,
        attachBrackets: false,
      );
      final position = book.positions(market, '1m', true).single['id'];
      book.seekReplay(market, '1m', bars, 1, 2);
      book.close(
        market,
        '1m',
        bars[1],
        replay: true,
        positionId: position,
        quantity: 1,
      );
      final win = book.sessions.single['trades'].single['id'];
      book.seekReplay(market, '1m', bars, 2, 3);
      book.close(
        market,
        '1m',
        bars[2],
        replay: true,
        positionId: position,
        quantity: 1,
      );
      final session = book.sessions.single;
      final loss = session['trades'].last['id'];
      expect(session['balance'], 10005);
      expect(session['replayCheckpoints'], isNotEmpty);
      book.deleteManualTrade(id, win);
      expect(session['balance'], 9995);
      expect(session['equity'], 9995);
      expect(session['peakEquity'], 10010);
      expect(session['maxDrawdown'], 15);
      expect(session['equityCurve'][0]['balance'], 10000);
      expect(session['equityCurve'][1]['balance'], 10000);
      expect(session['equityCurve'][1]['equity'], 10010);
      expect(session['openPositions'], isEmpty);
      expect(session['replayCheckpoints'], isEmpty);
      expect(session['trades'].single['id'], loss);
      book.deleteManualTrade(id, loss);
      expect(session['balance'], 10000);
      expect(session['equity'], 10000);
      expect(session['trades'], isEmpty);
      final unchanged = jsonEncode(session);
      book.deleteManualTrade(id, loss);
      expect(jsonEncode(session), unchanged);
    },
  );

  test('deletion rejects rewind review and closed sessions', () {
    final book = TradingBook();
    final id = book.startReplay(market, '1m', bars.first);
    book.place(
      market,
      '1m',
      bars.first,
      replay: true,
      side: 'long',
      quantity: 1,
      attachBrackets: false,
    );
    final position = book.positions(market, '1m', true).single['id'];
    book.seekReplay(market, '1m', bars, 1, 2);
    book.close(
      market,
      '1m',
      bars[1],
      replay: true,
      positionId: position,
      quantity: 1,
    );
    final trade = book.sessions.single['trades'].single['id'];
    book.seekReplay(market, '1m', bars, 2, 1);
    final unchanged = jsonEncode(book.sessions);
    expect(() => book.deleteManualTrade(id, trade), throwsStateError);
    expect(jsonEncode(book.sessions), unchanged);
    book.finishReplay();
    expect(() => book.deleteManualTrade(id, trade), throwsStateError);
  });

  test(
    'conflict import remaps nested drawing histories without touching others',
    () {
      final book = TradingBook();
      final id = book.startReplay(market, '1m', bars.first);
      final original = book.toJson()['sessions'].single as Map<String, dynamic>;
      original['chartState'] = {
        'undoDrawings': [
          [
            {'backtestSessionId': id},
            {'backtestSessionId': 'other'},
          ],
        ],
        'redoDrawings': [
          [
            {'sessionId': id},
            {'tool': 'normal'},
          ],
        ],
      };
      final imported = book.previewSessions([original]).single;
      final importedId = imported['id'];
      expect(importedId, startsWith('imported-'));
      expect(
        imported['chartState']['undoDrawings'][0][0]['backtestSessionId'],
        importedId,
      );
      expect(
        imported['chartState']['redoDrawings'][0][0]['sessionId'],
        importedId,
      );
      expect(
        imported['chartState']['undoDrawings'][0][1]['backtestSessionId'],
        'other',
      );
      expect(
        original['chartState']['undoDrawings'][0][0]['backtestSessionId'],
        id,
      );
      expect(book.previewSessions([original]).single['id'], importedId);
    },
  );
}
