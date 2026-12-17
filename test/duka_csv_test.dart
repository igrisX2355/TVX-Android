import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/dukascopy.dart';

void main() {
  test('Go simple UTC bars retain exact intervals and volume', () {
    const csv =
        'timestamp,open,high,low,close,volume\n'
        '2025-02-11T00:00:00Z,100,103,98,102,25\n'
        '2025-02-11T00:05:00Z,102,103,96,97,28';
    final bars = readDukaCsv(csv, '5m');
    expect(bars.map((b) => (b.time, b.close, b.volume)), [
      (1739232000, 102, 25),
      (1739232300, 97, 28),
    ]);
    for (final bad in [
      csv.replaceFirst('Z', ''),
      csv.replaceFirst('Z', '.001Z'),
      csv.replaceFirst('05:00', '04:00'),
    ]) {
      expect(() => readDukaCsv(bad, '5m'), throwsFormatException);
    }
  });

  test('Go full tick CSV preserves bid-first order and fractional seconds', () {
    const csv =
        'timestamp,bid,ask,bid_volume,ask_volume\n'
        '2025-02-11T00:00:14.9Z,101,106,1.5,90\n'
        '2025-02-11T00:00:14.91Z,104,106,2,80\n'
        '2025-02-11T00:00:15Z,103,108,4,70';
    final bars = readDukaCsv(csv, '15s');
    expect(bars.map((b) => (b.time, b.open, b.close, b.volume)), [
      (1739232000, 101, 104, 3.5),
      (1739232015, 103, 103, 4),
    ]);
    for (final bad in [
      csv.replaceFirst('14.91Z', '14.899Z'),
      csv.replaceFirst('Z', ''),
      csv.replaceFirst('Z', '+02:00'),
      csv.replaceFirst('101,106', '107,106'),
      csv.replaceFirst('1.5,90', '1.5,-1'),
    ]) {
      expect(() => readDukaCsv(bad, '15s'), throwsFormatException);
    }
  });

  test('official daily tick export uses UTC and ask-first column order', () {
    const csv =
        'timestamp,ask,bid,ask_volume,bid_volume\n'
        '2025-02-11T00:00:14.999000,106,101,90,1.5\n'
        '2025-02-11T00:00:15,108,103,70,4';
    for (final input in [csv, csv.replaceAll('T', ' ')]) {
      final bars = readDukaCsv(input, '15s');
      expect(bars.map((b) => (b.time, b.close, b.volume)), [
        (1739232000, 101, 1.5),
        (1739232015, 103, 4),
      ]);
    }
    for (final bad in [
      csv.replaceFirst('999000', '999123'),
      csv.replaceFirst('02-11', '02-31'),
      csv.replaceFirst('999000', '999000+02:00'),
      csv.replaceFirst('90,1.5', '90,NaN'),
    ]) {
      expect(() => readDukaCsv(bad, '15s'), throwsFormatException);
    }
  });
}
