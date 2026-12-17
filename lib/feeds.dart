import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'dukascopy.dart';
import 'markets.dart';

const _binanceIntervals = <String, String>{
  '1m': '1m',
  '5m': '5m',
  '15m': '15m',
  '1h': '1h',
  '4h': '4h',
  '1D': '1d',
  '1W': '1w',
  '1M': '1M',
};

const _resultBars = 300;

typedef BinanceSocket = Stream<String> Function(Uri uri);

Stream<String> connectBinance(Uri uri) async* {
  final socket = await WebSocket.connect(uri.toString())
      .timeout(const Duration(seconds: 12));
  socket.pingInterval = const Duration(seconds: 20);
  try {
    yield* socket.where((e) => e is String).cast<String>();
  } finally {
    await socket.close();
  }
}

String binanceChannel(Instrument m, String frame) =>
    '${m.id.toLowerCase()}@kline_${_binanceIntervals[frame]}';

class BinanceLive {
  BinanceLive(this.connect, this.update, this.catchUp, {this.trade});
  final void Function(String, int, double)? trade;
  final _lastTrades = <String, (int, int)>{};
  final BinanceSocket connect;
  final void Function(String, Candle) update;
  final void Function() catchUp;
  StreamSubscription<String>? _socket;
  Timer? _retry;
  String _channels = '';
  int _generation = 0, _delay = 1;
  final _latest = <String, (int, Candle, bool)>{};

  void subscribe(Set<String> names) {
    final channels = (names.toList()..sort()).join('/');
    if (_channels == channels) return;
    _generation++;
    _socket?.cancel();
    _retry?.cancel();
    _latest.clear();
    _lastTrades.clear();
    _channels = channels;
    _delay = 1;
    if (names.isNotEmpty) _listen(names);
  }

  void _listen(Set<String> names) {
    final generation = ++_generation;
    void retry() {
      if (generation != _generation) return;
      _generation++;
      _retry = Timer(Duration(seconds: _delay), () {
        _listen(names);
        catchUp();
      });
      if (_delay < 30) _delay *= 2;
    }

    final uri = Uri(
      scheme: 'wss',
      host: 'data-stream.binance.vision',
      path: '/stream',
      queryParameters: {'streams': _channels},
    );
    _socket = connect(uri)
        .timeout(const Duration(seconds: 45))
        .listen(
          (raw) {
            if (generation != _generation) return;
            final Object? payload;
            try {
              payload = jsonDecode(raw);
            } on FormatException {
              return;
            }
            if (payload case {
              'stream': String channel,
              'data': {
                'e': 'trade',
                's': String pair,
                't': int id,
                'T': int time,
                'p': final p,
                'q': final q,
              },
            }) {
              final price = _number(p), last = _lastTrades[pair];
              if (!names.contains(channel) ||
                  channel != '${pair.toLowerCase()}@trade' ||
                  time <= 0 ||
                  id < 0 ||
                  price == null ||
                  price <= 0 ||
                  (_number(q) ?? 0) <= 0 ||
                  last != null && (id <= last.$1 || time < last.$2)) {
                return;
              }
              _lastTrades[pair] = (id, time);
              _delay = 1;
              trade?.call(pair, time, price);
              return;
            }
            if (payload case {
              'stream': String channel,
              'data': {
                'e': 'kline',
                'E': int event,
                's': String symbol,
                'k': {
                  't': int ms,
                  'i': String interval,
                  's': String pair,
                  'x': bool closed,
                  'o': final o,
                  'h': final h,
                  'l': final l,
                  'c': final c,
                  'v': final v,
                },
              },
            }) {
              if (!names.contains(channel) ||
                  pair != symbol ||
                  channel != '${pair.toLowerCase()}@kline_$interval') {
                return;
              }
              final open = _number(o),
                  high = _number(h),
                  low = _number(l),
                  close = _number(c),
                  volume = _number(v);
              if (open == null ||
                  high == null ||
                  low == null ||
                  close == null ||
                  volume == null ||
                  low <= 0 ||
                  high < open ||
                  high < close ||
                  low > open ||
                  low > close ||
                  volume < 0 ||
                  ms <= 0) {
                return;
              }
              final bar = Candle(ms ~/ 1000, open, high, low, close, volume);
              final last = _latest[channel];
              if (last != null &&
                  (event < last.$1 ||
                      bar.time < last.$2.time ||
                      (bar.time == last.$2.time &&
                          (last.$3 || volume < last.$2.volume)))) {
                return;
              }
              _delay = 1;
              _latest[channel] = (event, bar, closed);
              final latest = _lastTrades[pair];
              final lastId = (payload as Map)['data']['k']['L'];
              if (!closed &&
                  latest != null &&
                  (lastId is int ? lastId < latest.$1 : event < latest.$2)) {
                return;
              }
              update(channel, bar);
            }
          },
          onDone: retry,
          onError: (Object _) => retry(),
          cancelOnError: true,
        );
  }
}

// Binance volume is cumulative. A delayed REST page must not undo a newer tick.
List<Candle> mergeBinance(List<Candle> current, List<Candle> incoming) {
  final byTime = {for (final bar in current) bar.time: bar};
  for (final bar in incoming) {
    final old = byTime[bar.time];
    if (old == null || bar.volume >= old.volume) byTime[bar.time] = bar;
  }
  return byTime.values.toList()..sort((a, b) => a.time.compareTo(b.time));
}

List<String> timeframesFor(Instrument instrument) {
  switch (instrument.provider) {
    case 'Dukascopy':
      return const ['15s', '30s', '45s', ..._standardTimeframes];
    case 'Binance':
      return _standardTimeframes;
    default:
      throw ArgumentError.value(instrument.provider, 'instrument.provider');
  }
}

const _standardTimeframes = ['1m', '5m', '15m', '1h', '4h', '1D', '1W', '1M'];

Future<List<Candle>> fetchHistory(
  Instrument instrument,
  String timeframe, {
  int? before,
}) async {
  if (!timeframesFor(instrument).contains(timeframe)) {
    throw ArgumentError.value(timeframe, 'timeframe');
  }
  if (instrument.id.trim().isEmpty) {
    throw ArgumentError.value(instrument.id, 'instrument.id');
  }

  if (instrument.provider == 'Dukascopy') {
    return dukascopyHistory(instrument, timeframe, before: before);
  }
  if (!Instrument.validTicker(instrument.provider, instrument.id)) {
    throw ArgumentError.value(instrument.id, 'instrument.id');
  }
  final bars = await _fetchBinance(
    instrument,
    _binanceIntervals[timeframe]!,
    before,
  );
  // Apply the cutoff to source hours before computing four-hour OHLCV.
  final unique = <int, Candle>{};
  for (final bar in bars) {
    if (before == null || bar.time < before) unique[bar.time] = bar;
  }
  final ordered = unique.values.toList()
    ..sort((a, b) => a.time.compareTo(b.time));
  final result = ordered;
  return result.length <= _resultBars
      ? result
      : result.sublist(result.length - _resultBars);
}

Future<List<Candle>> _fetchBinance(
  Instrument instrument,
  String interval,
  int? before,
) async {
  final query = <String, String>{
    'symbol': instrument.id,
    'interval': interval,
    'limit': '$_resultBars',
    if (before != null) 'endTime': '${before * 1000 - 1}',
  };
  Object? payload;
  try {
    payload = await _getJson(
      Uri.https('data-api.binance.vision', '/api/v3/klines', query),
    );
  } catch (error) {
    if (error is! SocketException && error is! TimeoutException) rethrow;
    payload = await _getJson(
      Uri.https('api.binance.com', '/api/v3/klines', query),
    );
  }
  if (payload is! List) {
    throw const FormatException('Unexpected Binance klines response.');
  }
  final bars = <Candle>[];
  for (final row in payload) {
    if (row is! List || row.length < 6 || row[0] is! num) continue;
    final open = _number(row[1]);
    final high = _number(row[2]);
    final low = _number(row[3]);
    final close = _number(row[4]);
    final volume = _number(row[5]);
    if (open == null ||
        high == null ||
        low == null ||
        close == null ||
        volume == null ||
        open <= 0 ||
        high <= 0 ||
        low <= 0 ||
        close <= 0) {
      continue;
    }
    bars.add(
      Candle((row[0] as num).toInt() ~/ 1000, open, high, low, close, volume),
    );
  }
  return bars;
}

Future<Object?> _getJson(Uri uri) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
  try {
    final request = await client.getUrl(uri);
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    final response = await request.close().timeout(const Duration(seconds: 15));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpException(
        '${uri.host} returned HTTP ${response.statusCode}',
        uri: uri,
      );
    }
    final body = await utf8.decoder
        .bind(response)
        .join()
        .timeout(const Duration(seconds: 15));
    return jsonDecode(body);
  } finally {
    client.close(force: true);
  }
}

double? _number(Object? value) {
  final number = value is num ? value.toDouble() : double.tryParse('$value');
  return number != null && number.isFinite ? number : null;
}
