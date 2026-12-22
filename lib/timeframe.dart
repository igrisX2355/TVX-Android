/// Canonical candle interval values shared by chart, replay, and persistence.
///
/// Uppercase M is reserved for the existing calendar-month interval. Other
/// units are fixed UTC durations and may use a positive count up to 999.
class TimeframeSpec {
  const TimeframeSpec._(this.count, this.unit);

  final int count;
  final String unit;

  String get value => '$count$unit';
  bool get isCalendarMonth => unit == 'M';

  /// Fixed duration in seconds. Calendar months intentionally have no fixed
  /// duration; callers that need an ordering estimate can use [replaySeconds].
  int? get seconds => isCalendarMonth
      ? null
      : count *
            const <String, int>{
              's': 1,
              'm': 60,
              'h': 3600,
              'D': 86400,
              'W': 604800,
            }[unit]!;

  /// Stable duration used by replay ordering for the calendar month.
  int get replaySeconds => seconds ?? 31 * 86400;

  static TimeframeSpec? parse(String raw) {
    if (raw.isEmpty || raw.trim() != raw) return null;
    final match = RegExp(r'^([1-9][0-9]{0,2})(s|m|h|D|W|M)$').firstMatch(raw);
    if (match == null) return null;
    final count = int.parse(match.group(1)!);
    final unit = match.group(2)!;
    if (unit == 'M' && count != 1) return null;
    return TimeframeSpec._(count, unit);
  }

  int bucket(int timestamp) {
    if (isCalendarMonth) {
      final date = DateTime.fromMillisecondsSinceEpoch(
        timestamp * 1000,
        isUtc: true,
      );
      return DateTime.utc(date.year, date.month).millisecondsSinceEpoch ~/ 1000;
    }
    final step = seconds!;
    // Keep the existing Monday-aligned weekly candles (Unix epoch is Thursday).
    final offset = unit == 'W' ? 259200 : 0;
    return timestamp - (timestamp + offset) % step;
  }

  int end(int timestamp) {
    if (isCalendarMonth) {
      final date = DateTime.fromMillisecondsSinceEpoch(
        timestamp * 1000,
        isUtc: true,
      );
      return DateTime.utc(date.year, date.month + 1).millisecondsSinceEpoch ~/
          1000;
    }
    return timestamp + seconds!;
  }
}

TimeframeSpec? parseTimeframe(String value) => TimeframeSpec.parse(value);

bool isValidTimeframe(String value) => parseTimeframe(value) != null;

bool isCustomTimeframe(String value, Iterable<String> known) =>
    isValidTimeframe(value) && !known.contains(value);

/// Returns whether every source candle can be placed into an integral target
/// bucket without splitting an execution candle. Calendar month rules remain
/// explicit because month lengths vary.
bool canAggregateTimeframes(String source, String target) {
  final from = parseTimeframe(source), to = parseTimeframe(target);
  if (from == null || to == null) return false;
  if (source == target) return true;
  if (from.isCalendarMonth) return false;
  if (to.isCalendarMonth) {
    final seconds = from.seconds!;
    return seconds <= 86400 && 86400 % seconds == 0;
  }
  final sourceSeconds = from.seconds!, targetSeconds = to.seconds!;
  // Weekly buckets start on Monday; other fixed buckets use the Unix epoch.
  final sourceOrigin = from.unit == 'W' ? -259200 : 0;
  final targetOrigin = to.unit == 'W' ? -259200 : 0;
  return targetSeconds >= sourceSeconds &&
      targetSeconds % sourceSeconds == 0 &&
      (targetOrigin - sourceOrigin) % sourceSeconds == 0;
}

int timeframeBucket(int timestamp, String frame) {
  final spec = parseTimeframe(frame);
  if (spec == null) throw ArgumentError.value(frame, 'frame');
  return spec.bucket(timestamp);
}

int timeframeEnd(int timestamp, String frame) {
  final spec = parseTimeframe(frame);
  if (spec == null) throw ArgumentError.value(frame, 'frame');
  return spec.end(timestamp);
}
