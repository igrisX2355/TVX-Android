import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/timeframe.dart';

int stamp(int year, int month, int day) =>
    DateTime.utc(year, month, day).millisecondsSinceEpoch ~/ 1000;

void main() {
  test('interval parser preserves unit case and rejects malformed values', () {
    expect(parseTimeframe('7m')!.seconds, 420);
    expect(parseTimeframe('1M')!.seconds, isNull);
    for (final value in ['', '0m', '01m', '-1h', '2M', '1000s', '1d', ' 5m']) {
      expect(parseTimeframe(value), isNull, reason: value);
    }
  });

  test('calendar month boundaries handle leap years and year rollover', () {
    expect(timeframeBucket(stamp(2024, 2, 29), '1M'), stamp(2024, 2, 1));
    expect(timeframeEnd(stamp(2024, 2, 1), '1M'), stamp(2024, 3, 1));
    expect(timeframeEnd(stamp(2025, 2, 1), '1M'), stamp(2025, 3, 1));
    expect(timeframeEnd(stamp(2026, 12, 1), '1M'), stamp(2027, 1, 1));
  });

  test('weekly aggregation requires aligned bucket origins', () {
    expect(timeframeBucket(stamp(2026, 12, 23), '1W'), stamp(2026, 12, 21));
    expect(canAggregateTimeframes('1D', '1W'), isTrue);
    expect(canAggregateTimeframes('2D', '2W'), isFalse);
    expect(canAggregateTimeframes('7D', '1W'), isFalse);
    expect(canAggregateTimeframes('1W', '2W'), isTrue);
    expect(canAggregateTimeframes('5m', '45m'), isTrue);
    expect(canAggregateTimeframes('7m', '1M'), isFalse);
    expect(canAggregateTimeframes('1D', '1M'), isTrue);
    expect(canAggregateTimeframes('invalid', 'invalid'), isFalse);
  });
}
