import 'dart:convert';
import 'dart:math';
import 'dukascopy.dart';
import 'duka_node.dart';
import 'markets.dart';

class DukaTick {
  const DukaTick(this.timeMs, this.bid, this.volume);
  final int timeMs;
  final double bid, volume;
}

List<DukaTick> decodeDukaTicks(String raw) {
  if (!raw.startsWith('[')) throw StateError(raw);
  final ticks = <DukaTick>[];
  var last = 0;
  for (final row in jsonDecode(raw) as List) {
    if (row case [int ms, num bid, num volume]
        when ms > 0 &&
            ms >= last &&
            bid.isFinite &&
            bid > 0 &&
            volume.isFinite &&
            volume >= 0) {
      ticks.add(DukaTick(ms, bid.toDouble(), volume.toDouble()));
      last = ms;
    } else {
      throw const FormatException('Invalid TVX tick');
    }
  }
  return ticks;
}

typedef DukaSource = Future<List<DukaTick>> Function(Instrument, int);
Future<List<DukaTick>> fetchDukaTicks(Instrument market, int since) async {
  final code = market.code;
  if (market.provider != 'Dukascopy' || code == null || code.isEmpty) {
    throw ArgumentError('Missing TVX instrument code');
  }
  return decodeDukaTicks(await DukaNode.ticks(code, since));
}

// Return successive snapshots so a stop and target touched in a single poll
// are evaluated in tick order. Never re-add volume from an earlier poll.
List<Candle> dukaUpdates(
  Candle previous,
  String frame,
  List<DukaTick> ticks,
  int since,
) {
  final out = <Candle>[];
  var bar = previous;
  for (final t in ticks) {
    final time = dukaBucket(t.timeMs ~/ 1000, frame);
    if (t.timeMs <= since || time < bar.time) continue;
    bar = time == bar.time
        ? Candle(
            time,
            bar.open,
            max(t.bid, bar.high),
            min(t.bid, bar.low),
            t.bid,
            bar.volume + t.volume,
          )
        : Candle(time, t.bid, t.bid, t.bid, t.bid, t.volume);
    out.add(bar);
  }
  return out;
}

// A delayed archive must not move a newer live candle backwards. Completed
// historical intervals remain authoritative; preserve only intervals touched
// by ticks since the previous snapshot.
List<Candle> mergeDukaSnapshot(
  List<Candle> current,
  List<Candle> history, {
  int? liveSince,
}) {
  final combined = {for (final b in current) b.time: b};
  for (final b in history) {
    final live = combined[b.time];
    if (live != null &&
        liveSince != null &&
        b.time * 1000 <= liveSince &&
        b.time == current.last.time) {
      combined[b.time] = Candle(
        b.time,
        b.open,
        max(b.high, live.high),
        min(b.low, live.low),
        live.close,
        max(b.volume, live.volume),
      );
    } else {
      combined[b.time] = b;
    }
  }
  return combined.values.toList()..sort((a, b) => a.time.compareTo(b.time));
}
