import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/backup.dart';
import 'package:tvx_pro/markets.dart';
import 'package:tvx_pro/trading.dart';

const _market = Instrument('XAUUSD', 'Gold', 'Dukascopy', 'xauusd', 'Metal', 2);
const _bars = [
  Candle(60, 100, 102, 99, 100, 1),
  Candle(120, 100, 106, 98, 105, 2),
  Candle(180, 105, 107, 103, 106, 3),
];

TradingBook _book() {
  final book = TradingBook();
  book.startReplay(_market, '1m', _bars.first);
  book.schedule(
    _market,
    '1m',
    _bars.first,
    replay: true,
    kind: 'limit',
    price: 99,
  );
  book.schedule(
    _market,
    '1m',
    _bars.first,
    replay: true,
    kind: 'alert',
    price: 104,
  );
  book.schedule(
    _market,
    '1m',
    _bars.first,
    replay: true,
    kind: 'stop',
    price: 110,
  );
  book.seekReplay(_market, '1m', _bars, 1, 3);
  return book;
}

void main() {
  test(
    'generated checkpoints and scheduled actions survive backup and rewind',
    () async {
      final book = _book();
      addTearDown(book.dispose);
      final session = book.sessions.single;
      expect(session['priceActions'].map((a) => a['status']), [
        'filled',
        'triggered',
        'pending',
      ]);
      expect(
        session['replayCheckpoints'].first['priceActions'].map(
          (a) => a['status'],
        ),
        everyElement('pending'),
      );
      expect(readPaperLedger([session]), [session]);
      final restored = await importBackup(
        await exportBackup({}, book.sessions),
      );
      expect(restored.sessions.single, session);
      final resumed = TradingBook()
        ..restore({
          'sessions': restored.sessions,
          'activeReplayId': session['id'],
        });
      addTearDown(resumed.dispose);
      resumed.seekReplay(_market, '1m', _bars, 3, 1);
      expect(
        resumed.priceActions(_market, '1m', true).map((a) => a['status']),
        everyElement('pending'),
      );
      resumed.seekReplay(_market, '1m', _bars, 1, 3);
      expect(resumed.sessions.single, session);
    },
  );

  test(
    'announced triggered alerts and mixed observation clocks survive archive',
    () async {
      final book = _book();
      addTearDown(book.dispose);
      final session = book.sessions.single;
      session['priceActions'][1]['announced'] = true;
      const fine = Candle(240, 106, 108, 105, 107, 1);
      final tape = [..._bars, fine];
      book.seekReplay(_market, '1m', tape, 3, 4, candleFrames: {240: '15s'});
      book.captureReplaySession(
        session['id'],
        chartState: {'frame': '1m', 'replayFrame': '15s'},
        nativeDrawings: [],
        replayData: {
          'bars': [
            for (final b in tape)
              [b.time, b.open, b.high, b.low, b.close, b.volume],
          ],
          'cursor': 4,
          'offline': false,
          'dynamicClock': true,
          'reviewCutoff': 240,
          'candleFrames': {'240': '15s'},
          'reviewObservation': {
            'frame': '15s',
            'bars': [
              [225, 106, 107, 105, 106, 1],
            ],
          },
        },
      );
      final restored = await importBackup(
        await exportBackup({}, book.sessions),
      );
      expect(restored.sessions.single, session);
      expect(restored.sessions.single['observationFrame'], '15s');
      expect(
        restored
            .sessions
            .single['replayCheckpoints']
            .last['priceActions'][1]['announced'],
        true,
      );
    },
  );

  for (final bad in [
    'announced',
    'dynamicClock',
    'reviewCutoff',
    'candleFrames',
    'reviewObservation',
  ]) {
    test(
      'archive rejects malformed clock or notification field: $bad',
      () async {
        final book = _book();
        addTearDown(book.dispose);
        final session = book.sessions.single;
        book.captureReplaySession(
          session['id'],
          chartState: {},
          nativeDrawings: [],
          replayData: {
            'bars': [
              for (final b in _bars)
                [b.time, b.open, b.high, b.low, b.close, b.volume],
            ],
            'cursor': 3,
            'offline': false,
          },
        );
        if (bad == 'announced') {
          session['priceActions'][1]['announced'] = 1;
        } else {
          session['replayData'][bad] = switch (bad) {
            'dynamicClock' => 'true',
            'reviewCutoff' => session['replayCutoff'] + 1,
            'candleFrames' => {'9999': '15s'},
            _ => {
              'frame': '2s',
              'bars': [
                [60, 100, 101, 99, 100, 1],
              ],
            },
          };
        }
        await expectLater(exportBackup({}, book.sessions), throwsArgumentError);
      },
    );
  }

  test(
    'archive rejects a review candle opening before but closing after cutoff',
    () async {
      final book = _book();
      addTearDown(book.dispose);
      final session = book.sessions.single;
      book.captureReplaySession(
        session['id'],
        chartState: {},
        nativeDrawings: [],
        replayData: {
          'bars': [
            for (final b in _bars)
              [b.time, b.open, b.high, b.low, b.close, b.volume],
          ],
          'cursor': 3,
          'offline': false,
          'dynamicClock': true,
          'reviewCutoff': 240,
          'reviewObservation': {
            'frame': '15s',
            'bars': [
              [226, 106, 107, 105, 106, 1],
            ],
          },
        },
      );
      // Open 226 is earlier than 240, but its close at 241 leaks future OHLC.
      await expectLater(exportBackup({}, book.sessions), throwsArgumentError);
    },
  );

  test('legacy checkpoints with no action list remain valid', () {
    final book = _book();
    addTearDown(book.dispose);
    final session =
        jsonDecode(jsonEncode(book.sessions.single)) as Map<String, dynamic>;
    session.remove('priceActions');
    for (final checkpoint in session['replayCheckpoints']) {
      checkpoint.remove('priceActions');
    }
    expect(readPaperLedger([session]), [session]);
  });

  for (final checkpoint in [false, true]) {
    for (final corruption in [
      'not-list',
      'duplicate-id',
      'bad-kind',
      'negative-quantity',
      'bad-range',
      'missing-fill',
      'extra-field',
    ]) {
      test(
        'rejects malformed ${checkpoint ? 'checkpoint' : 'session'} action: $corruption',
        () {
          final book = _book();
          addTearDown(book.dispose);
          final session =
              jsonDecode(jsonEncode(book.sessions.single))
                  as Map<String, dynamic>;
          final owner = checkpoint
              ? session['replayCheckpoints'].last
              : session;
          final actions = owner['priceActions'] as List;
          final action = actions.first as Map;
          switch (corruption) {
            case 'not-list':
              owner['priceActions'] = {};
              break;
            case 'duplicate-id':
              actions.add(jsonDecode(jsonEncode(action)));
              break;
            case 'bad-kind':
              action['kind'] = 'market';
              break;
            case 'negative-quantity':
              action['quantity'] = -1;
              break;
            case 'bad-range':
              action['entryBar']['low'] = 999;
              break;
            case 'missing-fill':
              action.remove('fillPrice');
              break;
            case 'extra-field':
              action['unknown'] = true;
              break;
          }
          expect(() => readPaperLedger([session]), throwsA(isA<Exception>()));
        },
      );
    }
  }
}
