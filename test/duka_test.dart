import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/dukascopy.dart';
import 'package:tvx_pro/markets.dart';
import 'package:tvx_pro/trading.dart';

void main() {
  const candles = <String, dynamic>{
    'timestamp': 0,
    'times': [2, 3],
    'shift': 60000,
    'multiplier': 1,
    'open': 100,
    'high': 102,
    'low': 99,
    'close': 101,
    'opens': [5, -4],
    'highs': [5, -4],
    'lows': [5, -4],
    'closes': [5, -4],
    'volumes': [3.5, 4],
  };
  const ticks = <String, dynamic>{
    'timestamp': 14999,
    'times': [0.5, 0.5],
    'multiplier': 0.1,
    'bid': 0.2,
    'bids': [1, 2],
    'bidVolumes': [250000, 500000],
    'ask': 1,
    'asks': [2, 3],
    'askVolumes': [1000000, 2000000],
  };

  test('history skips leading and interior gaps and keeps unit volume', () {
    final bars = decodeDuka(candles, '1m');
    expect(bars.map((b) => b.time), [120, 300]);
    expect(bars.map((b) => b.close), [106, 102]);
    expect(bars.map((b) => b.volume), [3500000, 4000000]);
  });

  test('gaps never supply opens or extremes when resampling', () {
    final bars = decodeDuka({
      ...candles,
      'times': [2, 9],
    }, '5m');
    expect(
      bars.map((b) => (b.time, b.open, b.high, b.low, b.close, b.volume)),
      [(0, 105, 107, 104, 106, 3500000), (600, 101, 103, 100, 102, 4000000)],
    );
  });

  test('fractional tick times preserve bid precision and volume', () {
    final bars = decodeDuka(ticks, '15s');
    expect(bars.map((b) => (b.time, b.close, b.volume)), [
      (0, 0.3, 250000),
      (15, 0.5, 500000),
    ]);
  });

  test('missing bid volumes count ticks while explicit zero stays zero', () {
    final data = {
      ...ticks,
      'times': [0, 0],
    }..remove('bidVolumes');
    expect(decodeDuka(data, '45s').single.volume, 2);
    data['bidVolumes'] = [0, 0];
    expect(decodeDuka(data, '45s').single.volume, 0);
  });

  test('scientific multipliers round prices after accumulating units', () {
    final bars = decodeDuka({
      ...ticks,
      'times': [0, 15000],
      'bid': 0.0000002,
      'multiplier': 1e-7,
      'bids': [1.0, 4.0],
    }, '15s');
    expect(bars.map((b) => b.close), [0.0000003, 0.0000007]);
  });

  test('UTC buckets roll at quarter hour, hour, four hours and midnight', () {
    for (final (frame, seconds, shift) in [
      ('15m', 900, 60000),
      ('1h', 3600, 3600000),
      ('4h', 14400, 3600000),
      ('1D', 86400, 86400000),
    ]) {
      final bars = decodeDuka({
        ...candles,
        'timestamp': seconds * 1000 - shift,
        'shift': shift,
        'times': [0, 1],
      }, frame);
      expect(bars.map((b) => b.time), [0, seconds], reason: frame);
    }
  });

  test('weekly and monthly buckets roll on Monday and the first UTC day', () {
    final data = {
      ...candles,
      'timestamp': DateTime.utc(2023, 12, 31).millisecondsSinceEpoch,
      'shift': 86400000,
      'times': [0, 1],
    };
    for (final (frame, day) in [('1W', 25), ('1M', 1)]) {
      final bars = decodeDuka(data, frame);
      expect(bars.map((b) => b.time), [
        DateTime.utc(2023, 12, day).millisecondsSinceEpoch ~/ 1000,
        DateTime.utc(2024).millisecondsSinceEpoch ~/ 1000,
      ]);
    }
  });

  test('malformed columns and metadata raise FormatException', () {
    for (final bad in [
      {
        'opens': [1],
      },
      {
        'volumes': [1, 2, 3],
      },
      {
        'highs': [1, double.infinity],
      },
      {'close': null},
      {'shift': 0},
      {'timestamp': double.nan},
      {'multiplier': 0},
      {
        'times': [0, 1.5],
      },
      {
        'times': [0, -1],
      },
      {'times': []},
    ]) {
      expect(
        () => decodeDuka({...candles, ...bad}, '1m'),
        throwsFormatException,
        reason: '$bad',
      );
    }
    for (final bad in [
      {
        'asks': [1],
      },
      {
        'askVolumes': [1, double.nan],
      },
      {
        'bidVolumes': [1, double.infinity],
      },
      {'bid': double.nan},
      {
        'times': [0, -0.5],
      },
    ]) {
      expect(
        () => decodeDuka({
          ...ticks,
          'times': [0, 1],
          ...bad,
        }, '15s'),
        throwsFormatException,
        reason: '$bad',
      );
    }
  });

  test('Dukascopy folds bid deltas at millisecond boundaries', () {
    for (final step in [15, 30, 45]) {
      final bars = decodeDuka({
        'times': [0, step * 1000 - 1, 1],
        'timestamp': 0,
        'multiplier': 0.01,
        'bid': 100,
        'bids': [0, 2, -3],
        'bidVolumes': [1000000, 2000000, 500000],
      }, '${step}s');
      expect(bars.map((b) => b.time), [0, step]);
      expect(bars.first.volume, 3000000);
      expect(bars.first.close, closeTo(100.02, 0.00001));
      expect(bars.last.close, closeTo(99.99, 0.00001));
    }
  });
  test('minute candles retain OHLC deltas when resampled', () {
    final bars = decodeDuka({
      'times': [0, 1, 4],
      'timestamp': 0,
      'shift': 60000,
      'multiplier': 1,
      'open': 100,
      'close': 101,
      'low': 98,
      'high': 102,
      'opens': [0, 1, 2],
      'highs': [0, 2, 0],
      'lows': [0, 1, 2],
      'closes': [0, 2, -1],
      'volumes': [2, 3, 4],
    }, '5m');
    expect(bars.first.close, 103);
    expect(bars.first.high, 104);
    expect(bars.last.time, 300);
  });

  test('widget UTC export retains gaps, volume and exact replay times', () {
    const csv =
        '\ufeffUTC,Open,High,Low,Close,Volume\r\n'
        '2025-02-11T00:00:00+00:00,100,103,98,102,25\r\n'
        '2025-02-11T00:10:00+00:00,102,103,96,97,28';
    for (final header in ['UTC', 'Etc/UTC']) {
      final bars = readDukaCsv(csv.replaceFirst('UTC', header), '5m');
      expect(bars.map((b) => (b.time, b.close, b.volume)), [
        (1739232000, 102, 25),
        (1739232600, 97, 28),
      ]);
    }
    for (final bad in [
      csv.replaceFirst('+00:00', '+02:00'),
      csv.replaceFirst('02-11', '02-29'),
      csv.replaceFirst('00:10', '00:00'),
      csv.replaceFirst('00:10', '00:11'),
    ]) {
      expect(() => readDukaCsv(bad, '5m'), throwsFormatException);
    }
  });

  const tickCsv =
      'Gmt time,Ask,Bid,AskVolume,BidVolume\n'
      '11.02.2025 00:00:00.125,106,101,90,1.5\n'
      '11.02.2025 00:00:00.125,106,104,80,2\n'
      '11.02.2025 00:00:14.998,105,99,60,0\n'
      '11.02.2025 00:00:14.999,107,102,70,3\n'
      '11.02.2025 00:00:15.000,108,103,80,4\n'
      '11.02.2025 00:02:00.000,104,100,60,5';

  test('tick replay uses ordered bids, bid size and no gap candles', () {
    final bars = readDukaCsv(tickCsv, '15s');
    expect(
      bars.map((b) => (b.time, b.open, b.high, b.low, b.close, b.volume)),
      [
        (1739232000, 101, 104, 99, 102, 6.5),
        (1739232015, 103, 103, 103, 103, 4),
        (1739232120, 100, 100, 100, 100, 5),
      ],
    );
    final minutes = readDukaCsv(tickCsv, '1m');
    expect(minutes.map((b) => (b.time, b.close, b.volume)), [
      (1739232000, 103, 10.5),
      (1739232120, 100, 5),
    ]);
  });

  test(
    'replay restores the imported tick cursor and advances across a gap',
    () {
      const market = Instrument(
        'XAUUSD',
        'Gold',
        'Dukascopy',
        'xauusd',
        'Metals',
        2,
        code: 'XAU-USD',
      );
      final bars = readDukaCsv(tickCsv, '15s');
      final book = TradingBook();
      book.startReplay(market, '15s', bars.first, label: 'CSV / XAUUSD 15s');
      book.mark(market, '15s', bars[1], replay: true);
      final restored = TradingBook()..restore(book.toJson());
      final session = restored.sessions.single;
      expect(session['dataProvider'], 'dukascopy');
      expect(session['replayTime'], 1739232015);
      expect(session['lastMarketPrice'], 103);
      final resumed = readDukaCsv(tickCsv, '15s');
      final index = resumed.indexWhere((b) => b.time == session['replayTime']);
      restored.mark(market, '15s', resumed[index + 1], replay: true);
      expect(session['replayTime'], 1739232120);
      expect(session['lastMarketPrice'], 100);
      expect(session['equityCurve'], hasLength(3));
    },
  );

  test('tick replay validates timestamps, both sides and minimum history', () {
    for (final bad in [
      tickCsv.replaceFirst('Gmt', 'Local'),
      tickCsv.replaceFirst('14.999', '14.997'),
      tickCsv.replaceFirst('14.999', '14.9999'),
      tickCsv.replaceFirst('106,101', '100,101'),
      tickCsv.replaceFirst('106,101', '106,0'),
      tickCsv.replaceFirst('90,1.5', 'NaN,1.5'),
      tickCsv.replaceFirst('90,1.5', '90,-1'),
      tickCsv.replaceFirst('90,1.5', '90'),
      tickCsv.replaceFirst('BidVolume', 'AskVolume'),
    ]) {
      expect(() => readDukaCsv(bad, '15s'), throwsFormatException);
    }
    expect(() => readDukaCsv(tickCsv, '1h'), throwsFormatException);
  });

  test('UTC Dukascopy exports reject malformed prices and wrong intervals', () {
    const csv =
        'Gmt time,Open,High,Low,Close,Volume\r\n11.02.2025 00:00:00.000,100,103,98,102,25\r\n11.02.2025 00:05:00.000,102,103,96,97,28';
    final bars = readDukaCsv(csv, '5m');
    expect(
      bars.last.time,
      DateTime.utc(2025, 2, 11, 0, 5).millisecondsSinceEpoch ~/ 1000,
    );
    expect(bars.last.close, 97);
    for (final bad in [
      csv.replaceFirst('103', '91'),
      csv.replaceFirst('Gmt', 'Local'),
      csv.replaceFirst('100', 'NaN'),
      csv.replaceFirst('11.02', '31.02'),
    ]) {
      expect(() => readDukaCsv(bad, '5m'), throwsFormatException);
    }
    expect(() => readDukaCsv(csv, '15m'), throwsFormatException);
  });
}
