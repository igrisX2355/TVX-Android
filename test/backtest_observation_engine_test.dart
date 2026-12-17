import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/markets.dart';
import 'package:tvx_pro/trading.dart';

const market = Instrument('XAUUSD', 'Gold', 'Dukascopy', 'XAUUSD', 'Metal', 2);
Candle candle(int time, [double close = 100]) => Candle(
  time,
  100,
  close > 100 ? close : 100,
  close < 100 ? close : 100,
  close,
  1,
);

void main() {
  test(
    'H1 identity advances M5 observations and retains frame through orders',
    () {
      final book = TradingBook();
      final tape = [
        candle(3600),
        candle(7200, 101),
        candle(7500, 102),
        candle(10800, 103),
      ];
      book.startReplay(market, '1h', tape.first);
      final frames = {7200: '5m', 7500: '5m', 10800: '1h'};
      book.seekReplay(market, '1h', tape, 1, 2, candleFrames: frames);
      final s = book.sessions.single;
      expect(s['timeframe'], '1h');
      expect(s['executionTimeframe'], '1h');
      expect(s['observationFrame'], '5m');
      expect(s['replayCutoff'], 7500);
      book.place(
        market,
        '1h',
        tape[1],
        replay: true,
        side: 'long',
        quantity: 1,
        attachBrackets: false,
      );
      expect(s['replayCutoff'], 7500);
      book.seekReplay(market, '1h', tape, 2, 3, candleFrames: frames);
      expect(s['replayCutoff'], 7800);
      expect(s['replayCheckpoints'].last['observationFrame'], '5m');
      final id = book.positions(market, '1h', true).single['id'];
      book.amend(market, '1h', tape[2], replay: true, positionId: id, stop: 95);
      book.close(
        market,
        '1h',
        tape[2],
        replay: true,
        positionId: id,
        quantity: 1,
      );
      expect(s['replayCutoff'], 7800);
      expect(s['balance'], 10001);
      book.seekReplay(market, '1h', tape, 3, 4, candleFrames: frames);
      expect(s['replayCutoff'], 14400);
      expect(s['observationFrame'], '1h');
      final canonical = jsonEncode(s);
      book.seekReplay(market, '1h', tape, 4, 2, candleFrames: frames);
      expect(book.replayState['replayCutoff'], 7500);
      expect(jsonEncode(s), canonical);
      book.seekReplay(market, '1h', tape, 2, 4, candleFrames: frames);
      expect(book.reviewing, false);
      expect(jsonEncode(s), canonical);
    },
  );

  test('overlapping lower-frame future bars reject atomically', () {
    final book = TradingBook();
    final tape = [candle(3600), candle(7200), candle(7350)];
    book.startReplay(market, '1h', tape.first);
    final canonical = jsonEncode(book.sessions);
    expect(
      () => book.seekReplay(
        market,
        '1h',
        tape,
        1,
        3,
        candleFrames: {7200: '5m', 7350: '5m'},
      ),
      throwsStateError,
    );
    expect(jsonEncode(book.sessions), canonical);
    expect(book.reviewing, false);
  });

  test(
    'finer historical projection simulates stops on detached ledger only',
    () {
      final book = TradingBook();
      final coarse = [candle(3600), candle(7200, 110), candle(10800, 120)];
      book.startReplay(market, '1h', coarse.first);
      book.place(
        market,
        '1h',
        coarse.first,
        replay: true,
        side: 'long',
        quantity: 1,
        attachBrackets: true,
        stop: 95,
        target: 108,
      );
      book.seekReplay(market, '1h', coarse, 1, 3);
      final canonical = jsonEncode(book.sessions);
      final fine = [candle(7200, 101), candle(7500, 102), candle(7800, 109)];
      book.reviewReplayObservations(
        market,
        '1h',
        fine,
        observationFrame: '5m',
        targetCutoff: 8100,
      );
      expect(book.reviewing, true);
      expect(book.replayState['observationFrame'], '5m');
      expect(book.replayState['replayTime'], 7800);
      expect(book.replayState['replayCutoff'], 8100);
      expect(book.replayState['balance'], 10008);
      expect(book.replayState['trades'].single['exitTime'], 7800);
      expect(book.positions(market, '1h', true), isEmpty);
      expect(jsonEncode(book.sessions), canonical);
      expect(
        () => book.place(
          market,
          '1h',
          fine.last,
          replay: true,
          side: 'long',
          quantity: 1,
          attachBrackets: false,
        ),
        throwsStateError,
      );
      expect(jsonEncode(book.sessions), canonical);
      book.reviewReplayObservations(
        market,
        '1h',
        fine,
        observationFrame: '5m',
        targetCutoff: 14400,
      );
      expect(book.reviewing, false);
      expect(jsonEncode(book.sessions), canonical);
    },
  );

  test('projection failure preserves prior review and canonical ledger', () {
    final book = TradingBook();
    final coarse = [candle(3600), candle(7200), candle(10800)];
    book.startReplay(market, '1h', coarse.first);
    book.seekReplay(market, '1h', coarse, 1, 3);
    book.reviewReplayObservations(
      market,
      '1h',
      [candle(7200)],
      observationFrame: '5m',
      targetCutoff: 7500,
    );
    final canonical = jsonEncode(book.sessions);
    final review = jsonEncode(book.replayState);
    for (final cutoff in [7000, 7800, 15000]) {
      expect(
        () => book.reviewReplayObservations(
          market,
          '1h',
          [candle(7200)],
          observationFrame: '5m',
          targetCutoff: cutoff,
        ),
        throwsStateError,
      );
      expect(jsonEncode(book.sessions), canonical);
      expect(jsonEncode(book.replayState), review);
    }
  });

  test('projected review can advance canonical tape exactly once', () {
    final book = TradingBook();
    final coarse = [
      candle(3600),
      candle(7200),
      candle(10800),
      candle(14400, 103),
    ];
    book.startReplay(market, '1h', coarse.first);
    book.seekReplay(market, '1h', coarse, 1, 3);
    book.reviewReplayObservations(
      market,
      '1h',
      [candle(7200)],
      observationFrame: '5m',
      targetCutoff: 7500,
    );
    book.seekReplay(market, '1h', coarse, 3, 4);
    expect(book.reviewing, false);
    expect(book.replayState['replayCutoff'], 18000);
    expect(book.replayState['equityCurve'], hasLength(4));
  });

  test('mixed observation checkpoint survives restore and exact review', () {
    final book = TradingBook();
    final tape = [candle(3600), candle(7200), candle(7500)];
    final frames = {7200: '5m', 7500: '5m'};
    book.startReplay(market, '1h', tape.first);
    book.seekReplay(market, '1h', tape, 1, 3, candleFrames: frames);
    book.seekReplay(market, '1h', tape, 3, 2, candleFrames: frames);
    final restored = TradingBook()..restore(book.toJson());
    expect(restored.reviewing, true);
    expect(restored.replayState['replayCutoff'], 7500);
    expect(restored.replayState['observationFrame'], '5m');
    restored.seekReplay(market, '1h', tape, 2, 3, candleFrames: frames);
    expect(restored.reviewing, false);
    expect(restored.replayState['replayCutoff'], 7800);
  });
  test(
    'invalid observations reject a whole mixed-frame batch before mutation',
    () {
      final invalid = <Candle>[
        Candle(7500, 100, 101, 99, double.nan, 1),
        Candle(7500, 100, double.infinity, 99, 100, 1),
        Candle(7500, 100, 99, 101, 100, 1),
        Candle(7500, 100, 101, 99, 102, 1),
        Candle(7500, 100, 101, 99, 100, -1),
      ];
      for (final bad in invalid) {
        final book = TradingBook();
        final tape = [candle(3600), candle(7200), bad];
        book.startReplay(market, '1h', tape.first);
        final canonical = jsonEncode(book.sessions);
        expect(
          () => book.seekReplay(
            market,
            '1h',
            tape,
            1,
            3,
            candleFrames: {7200: '5m', 7500: '5m'},
          ),
          throwsStateError,
        );
        expect(jsonEncode(book.sessions), canonical);
        book.dispose();
      }
    },
  );

  test('invalid frame is a controlled atomic navigation failure', () {
    for (final frame in ['', '0m', '-5m', '5x', '2M', 'nonsense']) {
      final book = TradingBook();
      final tape = [candle(3600), candle(7200), candle(7500)];
      book.startReplay(market, '1h', tape.first);
      final canonical = jsonEncode(book.sessions);
      expect(
        () => book.seekReplay(
          market,
          '1h',
          tape,
          1,
          3,
          candleFrames: {7200: '5m', 7500: frame},
        ),
        throwsStateError,
      );
      expect(jsonEncode(book.sessions), canonical);
      book.dispose();
    }
  });

  test(
    'long mixed clock tape preserves every canonical checkpoint during review',
    () {
      final book = TradingBook();
      final tape = [candle(3600)];
      final frames = <int, String>{};
      var cutoff = 7200;
      for (var i = 0; i < 150; i++) {
        final frame = ['45s', '5m', '1h'][i % 3];
        // Explicit gaps represent periods with no quotes, not invented candles.
        final time = cutoff + (i % 17 == 0 ? 3600 : 0);
        final bar = candle(time, 100 + i / 100);
        tape.add(bar);
        frames[time] = frame;
        cutoff = barEnd(bar, frame);
      }
      book.startReplay(market, '1h', tape.first);
      book.seekReplay(market, '1h', tape, 1, tape.length, candleFrames: frames);
      final canonical = jsonEncode(book.sessions);
      final curve = book.sessions.single['equityCurve'] as List;
      expect(curve, hasLength(tape.length));
      var cursor = tape.length;
      for (var target = tape.length - 1; target >= 1; target -= 7) {
        book.seekReplay(
          market,
          '1h',
          tape,
          cursor,
          target,
          candleFrames: frames,
        );
        cursor = target;
        expect(book.replayState['replayTime'], tape[target - 1].time);
        expect(
          book.replayState['replayCutoff'],
          barEnd(tape[target - 1], frames[tape[target - 1].time] ?? '1h'),
        );
        expect(jsonEncode(book.sessions), canonical);
      }
      book.seekReplay(
        market,
        '1h',
        tape,
        cursor,
        tape.length,
        candleFrames: frames,
      );
      expect(book.reviewing, false);
      expect(jsonEncode(book.sessions), canonical);
      final restored = TradingBook()..restore(book.toJson());
      expect(jsonEncode(restored.sessions), canonical);
      book.dispose();
      restored.dispose();
    },
  );

  test('coarse overlapping OHLC cannot trigger an already elapsed stop', () {
    final book = TradingBook();
    final tape = [candle(3600), candle(7200, 101)];
    book.startReplay(market, '1h', tape.first);
    book.seekReplay(market, '1h', tape, 1, 2, candleFrames: {7200: '5m'});
    book.place(
      market,
      '1h',
      tape.last,
      replay: true,
      side: 'long',
      quantity: 1,
      attachBrackets: true,
      stop: 95,
      target: 110,
    );
    final canonical = jsonEncode(book.sessions);
    final overlap = Candle(7200, 100, 103, 90, 102, 1);
    expect(
      () => book.seekReplay(market, '1h', [...tape, overlap], 2, 3),
      throwsStateError,
    );
    expect(jsonEncode(book.sessions), canonical);
    final next = Candle(7500, 101, 103, 100, 102, 1);
    book.seekReplay(
      market,
      '1h',
      [...tape, next],
      2,
      3,
      candleFrames: {7200: '5m', 7500: '5m'},
    );
    expect(book.positions(market, '1h', true), hasLength(1));
    expect(book.sessions.single['trades'], isEmpty);
    book.dispose();
  });

  test(
    'unclosed future observation rejects before any preceding bar executes',
    () {
      final book = TradingBook();
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final tape = [candle(3600), candle(7200), candle(now)];
      book.startReplay(market, '1h', tape.first);
      final canonical = jsonEncode(book.sessions);
      expect(
        () => book.seekReplay(
          market,
          '1h',
          tape,
          1,
          3,
          candleFrames: {7200: '5m', now: '45s'},
        ),
        throwsStateError,
      );
      expect(jsonEncode(book.sessions), canonical);
      book.dispose();
    },
  );
  test(
    'exact display checkpoint projection advances from canonical cursor',
    () {
      final book = TradingBook();
      final tape = [candle(3600), candle(7200), candle(10800), candle(14400)];
      book.startReplay(market, '1h', tape.first);
      book.seekReplay(market, '1h', tape, 1, 3);
      final canonical = jsonEncode(book.sessions);
      book.reviewReplayObservations(
        market,
        '1h',
        [],
        observationFrame: '5m',
        targetCutoff: 10800,
      );
      expect(book.replayState['replayTime'], 7200);
      expect(book.replayState['equityCurve'], hasLength(2));
      expect(jsonEncode(book.sessions), canonical);
      book.seekReplay(market, '1h', tape, 3, 4);
      expect(book.reviewing, false);
      expect(book.replayState['replayCutoff'], 18000);
      expect(book.replayState['equityCurve'], hasLength(4));
      book.dispose();
    },
  );
}
