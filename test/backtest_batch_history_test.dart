import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/markets.dart';
import 'package:tvx_pro/trading.dart';

const _market = Instrument('XAUUSD', 'Gold', 'Dukascopy', 'xauusd', 'Metal', 2);

Map<String, dynamic> _financials(Map<String, dynamic> state) => {
  for (final key in [
    'balance',
    'equity',
    'peakEquity',
    'maxDrawdown',
    'maxDrawdownPercent',
    'replayTime',
    'replayCutoff',
    'replayBar',
  ])
    key: state[key],
  'positions': [
    for (final p in state['openPositions'])
      {
        for (final entry in (p as Map).entries)
          if (entry.key != 'id') entry.key: entry.value,
      },
  ],
  'trades': [
    for (final trade in state['trades'])
      {
        for (final entry in (trade as Map).entries)
          if (!const {'id', 'positionId'}.contains(entry.key))
            entry.key: entry.value,
      },
  ],
};

void main() {
  test(
    'large replay seek matches individual marks across repeated curve trims and rewinds',
    () {
      // The last batch exceeds 21,000 observations, crosses two trim chunks and
      // leaves a non-round remainder. Sawtooth prices exercise retained drawdown
      // maxima that cannot be recomputed solely from the capped curve tail.
      const count = 23037, partialIndex = 1000;
      final bars = List.generate(count, (i) {
        final price = 100 + (i % 301) / 100;
        return Candle(60 + i * 60, price, price + .01, price - .01, price, 1);
      });
      final bulk = TradingBook(), sequential = TradingBook();
      addTearDown(bulk.dispose);
      addTearDown(sequential.dispose);
      for (final book in [bulk, sequential]) {
        book.startReplay(_market, '1m', bars.first);
        book.place(
          _market,
          '1m',
          bars.first,
          replay: true,
          side: 'long',
          quantity: 2,
          attachBrackets: false,
        );
      }
      bulk.seekReplay(_market, '1m', bars, 1, partialIndex + 1);
      for (var i = 1; i <= partialIndex; i++) {
        sequential.mark(_market, '1m', bars[i], replay: true);
      }
      for (final book in [bulk, sequential]) {
        book.close(
          _market,
          '1m',
          bars[partialIndex],
          replay: true,
          positionId: book.positions(_market, '1m', true).single['id'],
          quantity: 1,
        );
      }
      var bulkNotifications = 0;
      bulk.addListener(() => bulkNotifications++);
      bulk.seekReplay(_market, '1m', bars, partialIndex + 1, count);
      for (var i = partialIndex + 1; i < count; i++) {
        sequential.mark(_market, '1m', bars[i], replay: true);
      }
      expect(
        bulkNotifications,
        1,
        reason: 'A seek must publish only a complete batch.',
      );
      final canonical = bulk.sessions.single;
      final reference = sequential.sessions.single;
      expect(_financials(canonical), _financials(reference));
      expect(canonical['maxDrawdown'], 6);
      expect(canonical['trades'], hasLength(1));
      expect(canonical['trades'].single['netPnl'], .97);
      expect(canonical['balance'], 10000.97);
      final curve = canonical['equityCurve'] as List;
      expect(curve, hasLength(20000));
      expect(curve, reference['equityCurve']);
      expect(
        curve.map((point) => point['time']).toList(),
        bars.skip(count - 20000).map((bar) => bar.time).toList(),
      );
      final checkpoints = canonical['replayCheckpoints'] as List;
      expect(checkpoints, hasLength(500));
      for (final c in checkpoints) {
        final length = c['equityCurveLength'] as int;
        expect(length, inInclusiveRange(1, 20000));
        expect(curve[length - 1]['time'], c['replayTime']);
        expect(curve[length - 1], c['lastEquityPoint']);
        expect(c['tradesLength'], 1);
      }
      final saved = jsonEncode(canonical);
      for (final distance in [1, 199, 499]) {
        final target = count - distance;
        bulk.seekReplay(_market, '1m', bars, count, target);
        sequential.seekReplay(_market, '1m', bars, count, target);
        expect(bulk.reviewing, true);
        expect(
          _financials(bulk.replayState),
          _financials(sequential.replayState),
        );
        expect(bulk.replayState['replayTime'], bars[target - 1].time);
        expect(
          bulk.replayState['equityCurve'],
          curve.take(20000 - distance).toList(),
        );
        expect(
          jsonEncode(canonical),
          saved,
          reason: 'Historical inspection must preserve canonical history.',
        );
        bulk.seekReplay(_market, '1m', bars, target, count);
        sequential.seekReplay(_market, '1m', bars, target, count);
        expect(bulk.reviewing, false);
        expect(jsonEncode(canonical), saved);
      }
      // Persisted checkpoint lengths must remain usable after batch trimming.
      final restored = TradingBook()..restore(bulk.toJson());
      addTearDown(restored.dispose);
      restored.seekReplay(_market, '1m', bars, count, count - 200);
      expect(restored.reviewing, true);
      expect(restored.replayState['replayTime'], bars[count - 201].time);
      expect(restored.replayState['equityCurve'], curve.take(19800).toList());
    },
  );
}
