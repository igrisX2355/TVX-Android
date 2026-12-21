import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/chart_time.dart';

void main() {
  test(
    'chart labels use selected timezone including fractional offsets and DST',
    () {
      final winter =
          DateTime.utc(2026, 1, 15, 12).millisecondsSinceEpoch ~/ 1000;
      final summer =
          DateTime.utc(2026, 7, 15, 12).millisecondsSinceEpoch ~/ 1000;
      expect(chartDate(winter, 'Asia/Kolkata').hour, 17);
      expect(chartDate(winter, 'Asia/Kolkata').minute, 30);
      expect(chartDate(winter, 'America/New_York').hour, 7);
      expect(chartDate(summer, 'America/New_York').hour, 8);
      expect(
        chartTimezoneLabel('America/New_York', at: DateTime.utc(2026, 1, 15)),
        'America/New_York (UTC−05:00)',
      );
      expect(
        chartTimezoneLabel('America/New_York', at: DateTime.utc(2026, 7, 15)),
        'America/New_York (UTC−04:00)',
      );
      expect(chartDate(winter, 'Unknown/Zone'), chartDate(winter, 'UTC'));
      expect(
        chartMidnight(2026, 7, 15, 'America/New_York'),
        DateTime.utc(2026, 7, 15, 4).millisecondsSinceEpoch ~/ 1000,
      );
      final monday =
          DateTime.utc(2026, 12, 21, 14, 5).millisecondsSinceEpoch ~/ 1000;
      expect(chartWeekdayLabel(monday, 'UTC'), 'Mon');
      expect(chartCrosshairLabel(monday, 'UTC'), 'Mon 2026-12-21  14:05');
      expect(
        chartCrosshairLabel(monday, 'UTC', includeSeconds: true),
        'Mon 2026-12-21  14:05:00',
      );
      final nextDay = monday + 86400;
      expect(chartDayBoundary(monday, nextDay, 'UTC'), isTrue);
      expect(chartDayBoundary(monday, monday + 3600, 'UTC'), isFalse);
      final kolkataBoundary =
          DateTime.utc(2026, 12, 20, 18, 29, 30).millisecondsSinceEpoch ~/ 1000;
      expect(
        chartDayBoundary(kolkataBoundary, kolkataBoundary + 60, 'Asia/Kolkata'),
        isTrue,
      );
    },
  );
}
