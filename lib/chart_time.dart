import 'package:timezone/data/latest.dart' as data;
import 'package:timezone/timezone.dart' as tz;

bool _ready = false;
void _initialize() {
  if (!_ready) {
    data.initializeTimeZones();
    _ready = true;
  }
}

List<String> get chartTimezones {
  _initialize();
  return [
    'UTC',
    'Local',
    ...tz.timeZoneDatabase.locations.keys.where((z) => z != 'UTC').toList()
      ..sort(),
  ];
}

String chartTimezoneLabel(String timezone, {DateTime? at}) {
  final instant = at ?? DateTime.now();
  final offset = timezone == 'Local'
      ? instant.timeZoneOffset
      : timezone == 'UTC'
      ? Duration.zero
      : tz.TZDateTime.from(
          instant.toUtc(),
          tz.getLocation(validChartTimezone(timezone)),
        ).timeZoneOffset;
  final minutes = offset.inMinutes.abs();
  final sign = offset.isNegative ? '−' : '+';
  final hh = (minutes ~/ 60).toString().padLeft(2, '0');
  final mm = (minutes % 60).toString().padLeft(2, '0');
  return '$timezone (UTC$sign$hh:$mm)';
}

String validChartTimezone(Object? value) {
  if (value == 'Local' || value == 'UTC') return value as String;
  _initialize();
  return value is String && tz.timeZoneDatabase.locations.containsKey(value)
      ? value
      : 'UTC';
}

DateTime chartDate(int stamp, String timezone) {
  final utc = DateTime.fromMillisecondsSinceEpoch(stamp * 1000, isUtc: true);
  if (timezone == 'Local') return utc.toLocal();
  if (validChartTimezone(timezone) == 'UTC') return utc;
  _initialize();
  return tz.TZDateTime.from(utc, tz.getLocation(validChartTimezone(timezone)));
}

int chartMidnight(int year, int month, int day, String timezone) {
  if (timezone == 'Local')
    return DateTime(year, month, day).millisecondsSinceEpoch ~/ 1000;
  if (validChartTimezone(timezone) == 'UTC')
    return DateTime.utc(year, month, day).millisecondsSinceEpoch ~/ 1000;
  _initialize();
  return tz.TZDateTime(
        tz.getLocation(validChartTimezone(timezone)),
        year,
        month,
        day,
      ).millisecondsSinceEpoch ~/
      1000;
}
