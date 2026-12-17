import 'dart:math' as math;
import 'dukascopy.dart' show dukaBucket;
import 'markets.dart';
import 'trading.dart' show barEnd;

int replayFrameSeconds(String frame) {
  if (frame == '1M') return 2678400;
  return int.parse(frame.substring(0, frame.length - 1)) *
      const {
        's': 1,
        'm': 60,
        'h': 3600,
        'D': 86400,
        'W': 604800,
      }[frame[frame.length - 1]]!;
}

/// Aggregation is safe only when a display bucket never splits an execution bar.
bool canAggregateReplay(String execution, String display) {
  if (execution == display) return true;
  if (execution == '1M') return false;
  final source = replayFrameSeconds(execution);
  if (display == '1M') return source <= 86400 && 86400 % source == 0;
  final target = replayFrameSeconds(display);
  return target >= source && target % source == 0;
}

/// Only the supplied execution prefix contributes. The current display bucket
/// may be partial, exactly as it would have appeared at the replay clock.
List<Candle> aggregateReplayView(List<Candle> prefix, String frame) {
  final out = <Candle>[];
  for (final bar in prefix) {
    final time = dukaBucket(bar.time, frame);
    if (out.isEmpty || out.last.time != time) {
      out.add(Candle(time, bar.open, bar.high, bar.low, bar.close, bar.volume));
    } else {
      final old = out.removeLast();
      out.add(
        Candle(
          time,
          old.open,
          math.max(old.high, bar.high),
          math.min(old.low, bar.low),
          bar.close,
          old.volume + bar.volume,
        ),
      );
    }
  }
  // The first visible bucket can be truncated by the saved dataset boundary.
  if (out.length > 1 && prefix.first.time != out.first.time) out.removeAt(0);
  return out;
}

/// Freeze a sorted remote snapshot at its acquisition cutoff. Already executed
/// candles are canonical ledger data and remain unchanged even if an imported
/// cutoff predates them. Offline datasets bypass this helper at the call site.
List<Candle> freezeReplayBars(
  List<Candle> bars,
  String frame,
  int closedAt, {
  int executed = 0,
}) {
  if (executed < 0 || executed > bars.length) {
    throw RangeError.range(executed, 0, bars.length, 'executed');
  }
  return [
    for (var i = 0; i < bars.length; i++)
      if (i < executed || barEnd(bars[i], frame) <= closedAt) bars[i],
  ];
}
