import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:path_provider/path_provider.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'markets.dart';
import 'duka_native.dart';

List<Candle> readDukaCsv(String csv, String frame) {
  final lines = LineSplitter.split(csv.trim());
  final header = lines.firstOrNull?.toLowerCase().trim();
  final goTicks = header == 'timestamp,bid,ask,bid_volume,ask_volume';
  final dailyTicks = header == 'timestamp,ask,bid,ask_volume,bid_volume';
  final ticks =
      goTicks ||
      dailyTicks ||
      header == 'gmt time,ask,bid,askvolume,bidvolume' ||
      header == 'utc time,ask,bid,askvolume,bidvolume';
  final isoBars =
      header == 'timestamp,open,high,low,close,volume' ||
      header == 'utc,open,high,low,close,volume' ||
      header == 'etc/utc,open,high,low,close,volume';
  if (!ticks &&
      !isoBars &&
      header != 'gmt time,open,high,low,close,volume' &&
      header != 'utc time,open,high,low,close,volume') {
    throw const FormatException(
      'Expected a TVX UTC OHLCV or bid/ask tick export with volumes.',
    );
  }
  // Dukascopy's daily BI5 export examples write UTC without a zone suffix.
  final iso = isoBars || goTicks || dailyTicks;
  final stamp = RegExp(
    iso
        ? r'^(\d{4})-(\d{2})-(\d{2})[T ](\d{2}):(\d{2}):(\d{2})(?:\.(\d{1,3})(?:000)?)?(Z|\+00:00)?$'
        : r'^(\d{2})\.(\d{2})\.(\d{4}) (\d{2}):(\d{2}):(\d{2})(?:\.(\d{3}))?$',
  );
  final bidIndex = goTicks ? 0 : 1;
  final bars = <Candle>[];
  int? previousMs;
  for (final (i, line) in lines.skip(1).indexed) {
    final fields = line.split(',');
    final match = stamp.firstMatch(fields.first.trim());
    if (fields.length != (ticks ? 5 : 6) ||
        match == null ||
        iso && !dailyTicks && match[8] == null) {
      throw FormatException('Invalid TVX CSV row at line ${i + 2}');
    }
    int n(int k) => int.parse(match[k]!);
    final year = n(iso ? 1 : 3), day = n(iso ? 3 : 1);
    final ms = match[7] == null ? 0 : int.parse(match[7]!.padRight(3, '0'));
    final date = DateTime.utc(year, n(2), day, n(4), n(5), n(6), ms);
    final t = date.millisecondsSinceEpoch ~/ 1000;
    final bucket = dukaBucket(t, frame);
    if (date.year != year ||
        date.month != n(2) ||
        date.day != day ||
        date.hour != n(4) ||
        date.minute != n(5) ||
        date.second != n(6) ||
        previousMs != null && date.millisecondsSinceEpoch < previousMs ||
        !ticks &&
            (ms != 0 ||
                bucket != t ||
                previousMs == date.millisecondsSinceEpoch)) {
      throw FormatException(
        'Invalid or out-of-order $frame UTC timestamp at line ${i + 2}',
      );
    }
    previousMs = date.millisecondsSinceEpoch;
    final v = fields
        .skip(1)
        .map((s) => double.tryParse(s) ?? double.nan)
        .toList();
    if (v.any((e) => !e.isFinite) ||
        (ticks
            ? v[bidIndex] <= 0 ||
                  v[1 - bidIndex] < v[bidIndex] ||
                  v[2] < 0 ||
                  v[3] < 0
            : v[2] <= 0 ||
                  v[2] > min(v[0], v[3]) ||
                  v[1] < max(v[0], v[3]) ||
                  v[4] < 0)) {
      throw FormatException('Invalid prices or volume at line ${i + 2}');
    }
    if (ticks) {
      // Preserve export order for simultaneous quotes and sizes in CSV units.
      final bid = v[bidIndex];
      _appendBar(bars, bucket, bid, bid, bid, bid, v[bidIndex + 2]);
    } else {
      bars.add(Candle(t, v[0], v[1], v[2], v[3], v[4]));
    }
    if (bars.length > 50000) {
      throw const FormatException('Choose at most 50,000 candles.');
    }
  }
  if (bars.length < 2) {
    throw FormatException('Backtest requires at least two $frame candles.');
  }
  return bars;
}

void _appendBar(
  List<Candle> out,
  int t,
  double o,
  double h,
  double l,
  double c,
  double v,
) {
  if (out.isNotEmpty && out.last.time == t) {
    final a = out.removeLast();
    o = a.open;
    h = max(a.high, h);
    l = min(a.low, l);
    v += a.volume;
  }
  if (!v.isFinite) throw const FormatException('Invalid TVX volume');
  out.add(Candle(t, o, h, l, c, v));
}

const _frameSeconds = {
  '15s': 15,
  '30s': 30,
  '45s': 45,
  '1m': 60,
  '5m': 300,
  '15m': 900,
  '30m': 1800,
  '45m': 2700,
  '1h': 3600,
  '2h': 7200,
  '4h': 14400,
  '1D': 86400,
  '1W': 604800,
};

int dukaBucket(int time, String f) {
  if (f == '1M') {
    final date = DateTime.fromMillisecondsSinceEpoch(time * 1000, isUtc: true);
    return DateTime.utc(date.year, date.month).millisecondsSinceEpoch ~/ 1000;
  }
  final step = _frameSeconds[f]!;
  return time - (time + (f == '1W' ? 259200 : 0)) % step;
}

int _bucketEnd(int time, String frame) {
  if (frame == '1M') {
    final date = DateTime.fromMillisecondsSinceEpoch(time * 1000, isUtc: true);
    return DateTime.utc(date.year, date.month + 1).millisecondsSinceEpoch ~/
        1000;
  }
  return time + _frameSeconds[frame]!;
}

List<Candle> decodeDuka(
  Map<String, dynamic> data,
  String frame, {
  int? fromMs,
  int? untilMs,
}) {
  if (data['rows'] case List rows) {
    final bars = <Candle>[];
    var last = -1;
    for (final row in rows) {
      if (row case [int ms, num o, num h, num l, num c, num v]
          when ms >= last &&
              [o, h, l, c, v].every((x) => x.isFinite) &&
              l > 0 &&
              l <= min(o, c) &&
              h >= max(o, c) &&
              v >= 0) {
        last = ms;
        if ((fromMs != null && ms < fromMs) ||
            (untilMs != null && ms >= untilMs) ||
            (!frame.endsWith('s') && v == 0)) {
          continue;
        }
        _appendBar(
          bars,
          dukaBucket(ms ~/ 1000, frame),
          o.toDouble(),
          h.toDouble(),
          l.toDouble(),
          c.toDouble(),
          v.toDouble(),
        );
      } else {
        throw const FormatException('Invalid TVX history row');
      }
    }
    return bars;
  }
  final times = data['times'];
  if (times is! List) throw const FormatException('Missing time deltas');
  final tick = frame.endsWith('s');
  final fields = tick ? ['bid'] : ['open', 'high', 'low', 'close'];
  num number(dynamic value) {
    if (value is! num || !value.isFinite) {
      throw const FormatException('Invalid TVX number');
    }
    return value;
  }

  for (final key in [
    for (final field in fields) '${field}s',
    if (!tick) 'volumes' else if (data.containsKey('bidVolumes')) 'bidVolumes',
    if (tick &&
        (data.containsKey('asks') || data.containsKey('askVolumes'))) ...[
      'asks',
      'askVolumes',
    ],
  ]) {
    final column = data[key];
    if (column is! List ||
        column.length != times.length ||
        column.any((v) => v is! num || !v.isFinite)) {
      throw FormatException('Invalid $key column');
    }
  }
  if (times.isEmpty) return [];
  final step = number(data['multiplier']).toDouble();
  num ms = number(data['timestamp']);
  final shift = tick ? 1 : number(data['shift']);
  final out = <Candle>[];
  if (shift <= 0 || step <= 0) {
    throw const FormatException('Invalid price scale');
  }
  final units = <num>[for (final k in fields) (number(data[k]) / step).round()];
  final parts = step.toString().split('e');
  final scale =
      ((parts.first.split('.').elementAtOrNull(1)?.length ?? 0) -
              (parts.length == 2 ? int.parse(parts.last) : 0))
          .clamp(0, 20);
  double price(num n) => double.parse((n * step).toStringAsFixed(scale));
  void add(num timestamp, double o, double h, double l, double c, double v) {
    final t = dukaBucket(timestamp ~/ 1000, frame);
    if (l <= 0 || l > min(o, c) || h < max(o, c) || v < 0) {
      throw const FormatException('Invalid TVX bar');
    }
    _appendBar(out, t, o, h, l, c, v);
  }

  for (final (i, raw) in times.indexed) {
    final delta = number(raw);
    if (delta < 0 || (!tick && delta % 1 != 0)) {
      throw const FormatException('Invalid time delta');
    }
    ms += delta * shift;
    for (final (j, k) in fields.indexed) {
      units[j] += data['${k}s'][i] as num;
    }
    if ((fromMs != null && ms < fromMs) || (untilMs != null && ms >= untilMs)) {
      continue;
    }
    // Jetta sends candle volume in millions and bid sizes in units.
    final volume = tick
        ? (data['bidVolumes'] == null
              ? 1.0
              : number(data['bidVolumes'][i]).toDouble())
        : number(data['volumes'][i]) * 1e6;
    if (!tick && volume == 0) continue;
    final o = price(units.first);
    add(
      ms,
      o,
      tick ? o : price(units[1]),
      tick ? o : price(units[2]),
      tick ? o : price(units.last),
      volume,
    );
  }
  return out;
}

Future<Directory> _root() async =>
    Directory('${(await getTemporaryDirectory()).path}/dukascopy');
int _generation = 0;
final _downloads = <Uri, Future<List<int>>>{};
DateTime? _retryAt;

Future<void> clearDukascopyCache() async {
  _generation++;
  _downloads.clear();
  final d = await _root();
  if (await d.exists()) await d.delete(recursive: true);
}

Future<List<int>> _download(HttpClient client, Uri url) async {
  for (var attempt = 0; ; attempt++) {
    final retryAt = _retryAt;
    if (retryAt != null && retryAt.isAfter(DateTime.now())) {
      throw HttpException(
        'TVX downloads paused until ${retryAt.toIso8601String()}.',
      );
    }
    final req = await client.getUrl(url);
    req.headers.set(HttpHeaders.acceptHeader, 'application/json');
    final res = await req.close().timeout(const Duration(seconds: 12));
    final action = res.headers.value('x-amzn-waf-action')?.trim().toLowerCase();
    if (action == 'challenge' || action == 'captcha') {
      final reason = action == 'challenge' ? 'browser verification' : 'CAPTCHA';
      throw HttpException(
        'TVX data requires $reason (HTTP ${res.statusCode}). Use CSV replay.',
      );
    }
    if (res.statusCode != 200) {
      final retry = res.headers.value(HttpHeaders.retryAfterHeader)?.trim();
      if (res.statusCode == 429 || res.statusCode == 503 && retry != null) {
        final now = DateTime.now().toUtc();
        final seconds = int.tryParse(retry ?? '');
        var until = now.add(const Duration(minutes: 1));
        if (seconds != null && seconds > 0 && seconds <= 8640000000) {
          until = now.add(Duration(seconds: seconds));
        } else if (retry != null) {
          try {
            final date = HttpDate.parse(retry);
            if (date.isAfter(now)) until = date;
          } on HttpException {
            // Keep the default cooldown for malformed Retry-After values.
          }
        }
        if (_retryAt == null || until.isAfter(_retryAt!)) _retryAt = until;
        throw HttpException(
          'TVX data unavailable (HTTP ${res.statusCode}). Retry after ${_retryAt!.toIso8601String()}.',
        );
      }
      if (attempt < 2 &&
          const [502, 503, 504].contains(res.statusCode) &&
          retry == null) {
        await res.drain<void>().timeout(const Duration(seconds: 12));
        await Future<void>.delayed(Duration(milliseconds: 250 << attempt));
        continue;
      }
      throw HttpException('TVX data unavailable (HTTP ${res.statusCode})');
    }
    final type = res.headers
        .value(HttpHeaders.contentTypeHeader)
        ?.split(';')
        .first
        .trim()
        .toLowerCase();
    if (type != null && type != 'application/json') {
      throw const FormatException('Expected a TVX JSON history archive.');
    }
    final bytes = <int>[];
    await for (final chunk in res.timeout(const Duration(seconds: 12))) {
      bytes.addAll(chunk);
      if (bytes.length > 16000000) {
        throw const FormatException('Oversized response');
      }
    }
    if (bytes.isEmpty) throw const FormatException('Empty TVX data response.');
    return bytes;
  }
}

class DukaHistoryPage {
  const DukaHistoryPage(
    this.bars, {
    required this.nextBefore,
    required this.exhausted,
    required this.earliest,
  });
  final List<Candle> bars;
  final int nextBefore, earliest;
  final bool exhausted;
}

Future<Map<String, dynamic>>? _historyStarts;

Future<int> dukascopyEarliest(Instrument market, String frame) async {
  final metadata = await (_historyStarts ??= rootBundle
      .loadString('assets/dukascopy/history-starts.json')
      .then((value) => jsonDecode(value) as Map<String, dynamic>));
  final dates = metadata[market.code?.toUpperCase()] ?? metadata[market.id];
  if (dates is! List || dates.length != 4) {
    throw StateError('Missing TVX history availability metadata');
  }
  final index = frame.endsWith('s')
      ? 0
      : frame.endsWith('m')
      ? 1
      : frame.endsWith('h')
      ? 2
      : 3;
  return (dates[index] as num).toInt();
}

Future<List<Candle>> dukascopyHistory(
  Instrument m,
  String frame, {
  int? before,
}) async => (await dukascopyHistoryPage(m, frame, before: before)).bars;

Future<DukaHistoryPage> dukascopyHistoryPage(
  Instrument m,
  String frame, {
  int? before,
}) => _dukascopyHistoryPage(m, frame, before: before);

class DukaForwardPage {
  const DukaForwardPage(
    this.bars, {
    required this.nextAfter,
    required this.exhausted,
  });
  final List<Candle> bars;
  final int nextAfter;
  final bool exhausted;
}

Future<DukaForwardPage> dukascopyForwardPage(
  Instrument m,
  String frame, {
  required int after,
}) async {
  final page = await _dukascopyHistoryPage(m, frame, after: after);
  return DukaForwardPage(
    page.bars,
    nextAfter: page.nextBefore,
    exhausted: page.exhausted,
  );
}

Future<DukaHistoryPage> _dukascopyHistoryPage(
  Instrument m,
  String frame, {
  int? before,
  int? after,
}) async {
  final forward = after != null;
  final code = m.code;
  if (code == null || code.isEmpty) {
    throw UnsupportedError('Missing TVX instrument mapping.');
  }
  final generation = _generation;
  final earliest = await dukascopyEarliest(m, frame);
  final kind = frame.endsWith('s')
      ? 'tick'
      : frame.endsWith('m')
      ? 'minute'
      : frame.endsWith('h')
      ? 'hour'
      : 'day';
  final path = kind == 'tick' ? 'ticks/$code' : 'candles/$kind/$code/BID';
  final now = DateTime.now().toUtc();
  final nowEnd = now.millisecondsSinceEpoch + 1;
  final end = before == null ? nowEnd : min(before * 1000, nowEnd);
  var cursor = DateTime.fromMillisecondsSinceEpoch(
    forward ? max(after * 1000, earliest * 1000) : end - 1,
    isUtc: true,
  );
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  final out = <Candle>[];
  final dir = await _root();
  final maxPages = switch (frame) {
    '15s' => 63,
    '30s' => 78,
    '45s' => 93,
    '15m' => 12,
    '30m' => 10,
    '45m' => 20,
    '2h' => 10,
    '1M' => 26,
    _ => 8,
  };
  try {
    for (
      int page = 0;
      page < maxPages &&
          out.length < 300 &&
          (forward
              ? cursor.millisecondsSinceEpoch < end
              : cursor.millisecondsSinceEpoch >= earliest * 1000);
      page++
    ) {
      final y = cursor.year, mo = cursor.month, d = cursor.day, h = cursor.hour;
      final (start, next, suffix) = switch (kind) {
        'tick' => (
          DateTime.utc(y, mo, d, h),
          DateTime.utc(y, mo, d, h + 1),
          '$y/$mo/$d/$h',
        ),
        'minute' => (
          DateTime.utc(y, mo, d),
          DateTime.utc(y, mo, d + 1),
          '$y/$mo/$d',
        ),
        'hour' => (DateTime.utc(y, mo), DateTime.utc(y, mo + 1), '$y/$mo'),
        _ => (DateTime.utc(y), DateTime.utc(y + 1), '$y'),
      };
      final active = next.isAfter(now);
      final cache = File('${dir.path}/$path/$suffix.gz');
      List<Candle> decode(List<int> bytes) {
        final payload = jsonDecode(utf8.decode(bytes));
        if (payload is! Map<String, dynamic>) {
          throw const FormatException('Invalid TVX history archive');
        }
        return decodeDuka(
          payload,
          frame,
          // Decode whole source buckets before filtering the forward cursor.
          // Filtering raw minutes after an existing 5m candle would replay
          // its remaining four minutes as a second, incomplete candle.
          fromMs: max(start.millisecondsSinceEpoch, earliest * 1000),
          untilMs: min(end, next.millisecondsSinceEpoch),
        );
      }

      List<Candle>? rows;
      if (!active && await cache.exists()) {
        try {
          rows = decode(gzip.decode(await cache.readAsBytes()));
        } on FormatException {
          // Replace corrupt archives only after validating a fresh response.
        } on FileSystemException {
          // Cache eviction can race a read.
        }
      }
      if (rows == null) {
        final url = Uri.https(
          'jetta.dukascopy.com',
          '/v1/$path${active ? '' : '/$suffix'}',
          active ? {'from': '${start.millisecondsSinceEpoch}'} : null,
        );
        final owner =
            !active &&
            generation == _generation &&
            !_downloads.containsKey(url);
        Future<List<int>> download() => Platform.isAndroid
            ? nativeArchive(
                code,
                kind,
                start.millisecondsSinceEpoch,
                active ? 0 : next.millisecondsSinceEpoch,
              )
            : _download(client, url);
        final pending = active || generation != _generation
            ? download()
            : _downloads.putIfAbsent(url, download);
        try {
          final bytes = await pending;
          rows = decode(bytes);
          if (owner && generation == _generation) {
            final tmp = File(
              '${cache.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
            );
            try {
              await cache.parent.create(recursive: true);
              await tmp.writeAsBytes(gzip.encode(bytes));
              if (generation == _generation) {
                await tmp.rename(cache.path);
              } else {
                await tmp.delete();
              }
            } on FileSystemException {
              // A cache write failure must not discard validated history.
            }
          }
        } finally {
          if (owner && generation == _generation) _downloads.remove(url);
        }
      }
      if (forward) {
        for (final row in rows) {
          if (row.time <= after) continue;
          _appendBar(
            out,
            row.time,
            row.open,
            row.high,
            row.low,
            row.close,
            row.volume,
          );
        }
        cursor = next;
        continue;
      }
      if (rows.isNotEmpty &&
          out.isNotEmpty &&
          rows.last.time == out.first.time) {
        final a = rows.removeLast(), b = out.removeAt(0);
        rows.add(
          Candle(
            a.time,
            a.open,
            max(a.high, b.high),
            min(a.low, b.low),
            b.close,
            a.volume + b.volume,
          ),
        );
      }
      out.insertAll(0, rows);
      cursor = start.subtract(const Duration(milliseconds: 1));
    }
    if (forward) {
      // Year archives can end inside a weekly bucket. Do not publish that
      // bucket until its remaining source days have been scanned. The same
      // cutoff excludes the live forming candle from replay execution.
      final scannedUntil = min(end, cursor.millisecondsSinceEpoch) ~/ 1000;
      final complete = out
          .where((bar) => _bucketEnd(bar.time, frame) <= scannedUntil)
          .toList();
      final bars = complete.length > 300 ? complete.sublist(0, 300) : complete;
      final pending = out
          .where((bar) => _bucketEnd(bar.time, frame) > scannedUntil)
          .firstOrNull;
      return DukaHistoryPage(
        bars,
        nextBefore: bars.isNotEmpty
            ? bars.last.time
            : max(
                after,
                pending == null
                    ? dukaBucket(scannedUntil, frame) - 1
                    : pending.time - 1,
              ),
        earliest: earliest,
        exhausted:
            complete.length <= 300 && cursor.millisecondsSinceEpoch >= end,
      );
    }
    final scannedFrom = (cursor.millisecondsSinceEpoch + 1) ~/ 1000;
    // A weekly bucket straddling the oldest scanned year is incomplete until
    // the preceding archive is loaded. Return it on the following page.
    if (out.isNotEmpty &&
        scannedFrom > earliest &&
        out.first.time < scannedFrom) {
      out.removeAt(0);
    }
    final bars = out.length > 300 ? out.sublist(out.length - 300) : out;
    final nextBefore = bars.isNotEmpty
        ? bars.first.time
        : max(earliest, scannedFrom);
    return DukaHistoryPage(
      bars,
      nextBefore: nextBefore,
      earliest: earliest,
      exhausted:
          nextBefore <= earliest ||
          bars.length < 300 && scannedFrom <= earliest,
    );
  } finally {
    client.close(force: true);
  }
}
