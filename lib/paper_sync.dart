import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'backup.dart';
import 'markets.dart';
import 'trading.dart';
import 'tvx_cloud_client.dart';

String paperMarket(RowData row) => jsonEncode([
  row['dataProvider'],
  row['marketSource']['pair'],
  row['timeframe'],
]);

bool hasPaperTrades(RowData row) =>
    (row['trades'] as List).isNotEmpty ||
    (row['openPositions'] as List).isNotEmpty ||
    (row['priceActions'] as List? ?? const []).any(
      (action) => action['kind'] != 'alert',
    );

RowData portablePaper(RowData row) {
  final result =
      <String, dynamic>{
          ...row,
          'priceActions': [
            for (final action in row['priceActions'] as List? ?? const [])
              if (action['kind'] != 'alert') action,
          ],
        }
        ..remove('drawings')
        ..remove('replayCheckpoints')
        ..remove('liveMarketData');
  return readPaperLedger([jsonDecode(jsonEncode(result))]).single;
}

String _unique() {
  final random = Random.secure();
  return base64UrlEncode(List.generate(18, (_) => random.nextInt(256)));
}

class PaperSync {
  PaperSync({
    required this.client,
    required this.book,
    required this.state,
    required this.persist,
    required this.changed,
    required this.history,
    required this.marketFor,
    required this.limitHistory,
    required this.reset,
  }) : generation = client.sessionGeneration,
       resetGeneration = client.resetGeneration {
    state['device'] ??= 'Android-${_unique()}';
    state['known'] ??= <String, dynamic>{};
    state['limits'] ??= <RowData>[];
    _limits.removeWhere((item) => item['reset'] != resetGeneration);
    _autoClaim = state['observer'] != true;
    _dirty = state['dirty'] == true;
  }

  final TvxCloudClient client;
  final TradingBook book;
  final RowData state;
  final int generation, resetGeneration;
  final Future<void> Function() persist;
  final void Function() changed;
  final Future<void Function()> Function(RowData) history;
  final Instrument? Function(String) marketFor;
  final Future<List<Candle>> Function(Instrument, RowData) limitHistory;
  final void Function() reset;
  String get device => state['device'];
  Map get _known => state['known'];
  List<RowData> accounts = [];
  RowData? owner;
  int? _fence;
  bool _ready = false, _closed = false, _busy = false;
  bool _dirty = false, _renewing = false, _paused = false;
  late bool _autoClaim;
  Timer? _timer, _debounce;
  final _clock = Stopwatch()..start();
  int _until = 0;
  String status = 'Connecting to paper trading…';
  bool get _current =>
      !_closed &&
      client.signedIn &&
      generation == client.sessionGeneration &&
      resetGeneration == client.resetGeneration;
  bool get _leased =>
      _current &&
      !_paused &&
      _fence != null &&
      _clock.elapsedMilliseconds < _until;
  bool get writable => _ready && _leased;
  RowData get _credentials => {'device': device, 'fence': _fence};
  List<RowData> get _limits => (state['limits'] as List).cast<RowData>();
  int _saving = 0;
  bool get _requested =>
      _saving == 0 && _limits.any((item) => marketFor(item['market']) != null);
  bool _unconfirmed(String key) =>
      !_known.containsKey(key) &&
      _limits.any((item) => item['key'] == key && item['submitted'] == true);
  String get summary =>
      _limits.isEmpty ? status : '$status · ${_limits.length} queued';

  List<RowData> limits(Instrument market, String frame) {
    final rows = {
      for (final action in book.priceActions(market, frame, false))
        if (action['kind'] == 'limit' && action['status'] == 'pending')
          action['id']: action,
    };
    for (final item in _limits) {
      if (item['market'] != market.key || item['frame'] != frame) continue;
      rows[item['id']] = {
        ...item,
        'kind': 'limit',
        'status': 'pending',
        'progress': item['cancel'] == true ? 'Cancelling' : 'Queued',
      };
    }
    return rows.values.toList();
  }

  Future<void> placeLimit(Instrument market, RowData request) {
    book.validateLimit(market, request);
    final frame = request['frame'] as String;
    final pending = book
        .priceActions(market, frame, false)
        .where(
          (action) =>
              action['kind'] != 'limit' && action['status'] == 'pending',
        );
    if (limits(market, frame).length + pending.length >= 100) {
      throw StateError('Limit this chart to 100 active orders and alerts.');
    }
    final key = jsonEncode([providerId(market), market.id, frame]);
    return _saveLimit(null, {
      ...request,
      'reset': resetGeneration,
      'key': key,
      'ledger': _known[key]?['id'],
    });
  }

  void observeLimits(Instrument market, String frame, List<Candle> bars) {
    if (!_current || _limits.isEmpty) return;
    var touched = false;
    for (final item in _limits) {
      if (item['market'] != market.key ||
          item['frame'] != frame ||
          item['cancel'] == true ||
          item['touch'] != null) {
        continue;
      }
      final since = DateTime.parse(item['createdAt']).millisecondsSinceEpoch;
      for (final bar in bars) {
        if ((bar.tickMs ?? 0) <= since) continue;
        if (item['side'] == 'long'
            ? bar.close <= item['price']
            : bar.close >= item['price']) {
          item['touch'] = {'time': bar.tickMs, 'bid': bar.close};
          touched = true;
          break;
        }
      }
    }
    if (touched) unawaited(persist().catchError((Object _) {}));
  }

  Future<void> cancelLimit(Instrument market, String frame, String id) async {
    final action = limits(
      market,
      frame,
    ).where((row) => row['id'] == id).firstOrNull;
    if (action == null || action['cancel'] == true) return;
    final key = jsonEncode([providerId(market), market.id, frame]);
    final queued = _limits
        .where((item) => item['key'] == key && item['id'] == id)
        .firstOrNull;
    await _saveLimit(
      queued,
      queued != null && queued['submitted'] != true
          ? null
          : {
              ...action,
              'market': market.key,
              'frame': frame,
              'cancel': true,
              'reset': resetGeneration,
              'key': key,
              'ledger': _known[key]?['id'],
            },
    );
  }

  Future<void> _saveLimit(RowData? previous, RowData? next) async {
    if (!_current) throw StateError('Paper account changed. Reopen the chart.');
    _saving++;
    if (previous != null) _limits.remove(previous);
    if (next != null) _limits.add(next);
    try {
      await persist();
    } catch (_) {
      if (next != null) _limits.remove(next);
      if (previous != null) _limits.add(previous);
      throw StateError('Could not save the paper order. Try again.');
    } finally {
      _saving--;
      if (_current) changed();
    }
    if (_requested) unawaited(sync());
  }

  Future<void> _drainLimits() async {
    for (final item in _limits.toList()) {
      if (!writable || !_requested) return;
      final market = marketFor(item['market']);
      if (market == null || !_limits.contains(item)) continue;
      final frame = item['frame'] as String, id = item['id'] as String;
      final known = _known[item['key']];
      if (item['ledger'] != null && item['ledger'] != known?['id']) {
        _limits.remove(item);
        await persist();
        continue;
      }
      final action = book
          .priceActions(market, frame, false)
          .where((row) => row['id'] == id && row['kind'] == 'limit')
          .firstOrNull;
      if (item['cancel'] == true) {
        if (action?['status'] == 'pending') {
          book.cancelAction(market, frame, false, id);
          if (!_dirty) edited();
        }
      } else if (action == null) {
        final missed = item['touch'] != null
            ? const <Candle>[]
            : await limitHistory(market, item);
        if (!writable || _saving != 0) return;
        if (!_limits.contains(item)) continue;
        book.validateLimit(market, item);
        item['submitted'] = true;
        book.applyPaperLimit(market, item, missed);
        if (!_dirty) edited();
      }
      if (action != null && _unconfirmed(item['key'])) edited();
      if (_dirty) await _flush();
      if (!_current) return;
      if ((action != null || item['cancel'] == true) && _limits.remove(item)) {
        await persist();
      }
    }
  }

  Future<RowData> _request(
    String method,
    String suffix, {
    RowData? body,
  }) async {
    if (!_current) throw const TvxCloudException(412);
    final response = await client.paper(method, suffix, body: body);
    if (!_current) throw const TvxCloudException(412);
    return response;
  }

  void start() {
    _timer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (_paused || !_current) return;
      if (_leased && (_busy || !_requested && state['pending'] == null)) {
        unawaited(_heartbeat());
      } else {
        unawaited(sync());
      }
    });
    unawaited(sync());
  }

  void pause(bool value) {
    _paused = value;
    _ready = false;
    if (!value) unawaited(sync());
  }

  void dispose() {
    _closed = true;
    _timer?.cancel();
    _debounce?.cancel();
  }

  void _stop(String reason) {
    _ready = false;
    _until = 0;
    status = reason;
    if (_current) changed();
  }

  Future<void> _heartbeat() async {
    if (_renewing) return;
    _renewing = true;
    final fence = _fence;
    final start = _clock.elapsedMilliseconds;
    try {
      await _request('POST', '/heartbeat', body: _credentials);
      if (fence == _fence && _until > 0) _until = start + 28000;
    } catch (_) {
      if (fence == _fence) _stop('Offline or control lost · execution paused');
    } finally {
      _renewing = false;
    }
  }

  void event(String event) {
    if (event == 'control') _ready = false;
    unawaited(sync());
  }

  void edited() {
    if (!writable) return;
    _dirty = true;
    state['dirty'] = true;
    _debounce ??= Timer(const Duration(milliseconds: 500), () {
      _debounce = null;
      unawaited(sync());
    });
  }

  Future<void> release() async {
    if (!_leased) return;
    _ready = false;
    try {
      if (_busy) await _idle?.future;
      if (_dirty && _leased) await _flush();
      await _request('POST', '/release', body: _credentials);
    } catch (_) {
      status = 'Execution paused · pending changes saved locally';
    } finally {
      _until = 0;
    }
  }

  Completer<void>? _idle, _repeat;
  Future<void> sync({bool takeControl = false, RowData? activate}) async {
    if (!_current || _paused) return;
    if (_busy) {
      if (takeControl || activate != null) {
        await _idle!.future;
        return sync(takeControl: takeControl, activate: activate);
      }
      return (_repeat ??= Completer<void>()).future;
    }
    _busy = true;
    _idle = Completer<void>();
    try {
      if (state['pending'] != null) await _sendPending();
      if (_dirty && _leased) await _flush();
      if (activate != null && writable) {
        _ready = false;
        await _write('POST', '/${activate['id']}/activate', {
          ..._credentials,
          'revision': activate['revision'],
        });
      }
      var index = await _request('GET', '');
      if (index['paperSync'] != 1 ||
          index['resetGeneration'] != resetGeneration) {
        throw const TvxCloudException(412);
      }
      owner = index['owner'];
      final mine = owner?['mine'] == true && owner?['device'] == device;
      if (!mine || owner?['fence'] != _fence || !_leased) {
        _ready = false;
        _until = 0;
        _fence = null;
      }
      final transfer = takeControl || _requested && !mine;
      if (transfer || mine && !_leased || owner == null && _autoClaim) {
        final start = _clock.elapsedMilliseconds;
        final result = await _request(
          'POST',
          '/control',
          body: {'device': device, if (transfer) 'takeOver': owner?['fence']},
        );
        _until = start + 28000;
        _fence = result['fence'];
        _autoClaim = true;
        state['observer'] = false;
        index = await _request('GET', '');
        owner = index['owner'];
        if (owner?['mine'] != true || owner?['fence'] != _fence) {
          throw const TvxCloudException(409);
        }
      } else if (!mine && owner != null) {
        _autoClaim = false;
        state['observer'] = true;
      }
      if (_dirty && !_ready) {
        final live = (index['accounts'] as List).where(
          (row) => row['active'] == true,
        );
        final safe = live.every((row) {
          final cached = _known[row['market']];
          return cached == null
              ? !_unconfirmed(row['market'])
              : (cached['id'] == row['id'] &&
                    cached['revision'] == row['revision']);
        });
        if (_leased && safe) {
          await _flush();
          index = await _request('GET', '');
        } else {
          _dirty = false;
          state.remove('dirty');
        }
      }
      var imported = false;
      final legacy = book.paper
          .where(
            (row) =>
                hasPaperTrades(row) &&
                !_known.containsKey(paperMarket(row)) &&
                !_unconfirmed(paperMarket(row)),
          )
          .toList();
      for (final row in legacy) {
        final ledger = portablePaper(row);
        await _write('POST', '/import', {
          'ledger': ledger,
        }, market: paperMarket(row));
        imported = true;
      }
      if (imported) index = await _request('GET', '');
      accounts = (index['accounts'] as List).cast<RowData>();
      final replacements = <String, RowData>{};
      for (final meta in accounts.where((row) => row['active'] == true)) {
        final key = meta['market'] as String;
        final localRows = book.paper.where((row) => paperMarket(row) == key);
        final local = localRows.length == 1 && hasPaperTrades(localRows.first)
            ? localRows.first
            : null;
        final cached = _known[key];
        if (local != null &&
            cached?['id'] == meta['id'] &&
            cached?['digest'] == meta['digest'] &&
            (writable ||
                workspaceDigest(portablePaper(local)) == meta['digest'])) {
          continue;
        }
        if (writable && _dirty) {
          _repeat ??= Completer<void>();
          return;
        }
        _ready = false;
        replacements[key] = await _download(
          meta,
          cached?['id'] == meta['id'] ? local : null,
        );
      }
      if (!_current || _paused) return;
      for (final entry in replacements.entries) {
        final rows = book.paper
            .where((row) => paperMarket(row) == entry.key)
            .toList();
        final actions = entry.value['priceActions'] ??= <dynamic>[];
        for (final row in rows) {
          actions.addAll(
            (row['priceActions'] as List? ?? const []).where(
              (action) => action['kind'] == 'alert',
            ),
          );
          book.paper.remove(row);
        }
        book.paper.add(entry.value);
      }
      for (final meta in accounts.where((row) => row['active'] == true)) {
        _known[meta['market']] = meta;
      }
      if (replacements.isNotEmpty) book.paperChanged();
      if (imported ||
          replacements.isNotEmpty ||
          state['lastObserver'] != state['observer']) {
        state['lastObserver'] = state['observer'];
        await persist();
      }
      if (_leased && !_ready) {
        status = 'Checking missed prices…';
        changed();
        final batch = <void Function()>[];
        for (final row
            in book.paper
                .where(hasPaperTrades)
                .where(TradingBook.hasActivity)) {
          batch.add(await history(row));
        }
        if (!_leased) return;
        await _request('POST', '/heartbeat', body: _credentials);
        if (!_leased) return;
        _ready = true;
        for (final apply in batch) {
          apply();
        }
      }
      if (writable && _requested) await _drainLimits();
      status = writable ? 'Trading on this device' : 'Read only';
      if (_current) changed();
    } on TvxCloudException catch (error) {
      if (!_current) return;
      if (error.statusCode == 409) {
        state.remove('pending');
        _dirty = false;
        state.remove('dirty');
        _stop('Control or ledger changed · refreshing');
        await persist();
      } else if (error.statusCode == 412) {
        _stop('Account changed · execution paused');
        reset();
      } else {
        _stop('Paper server unavailable · execution paused');
      }
    } on FormatException {
      _stop('Ledger or price history incomplete · execution paused');
    } catch (_) {
      _stop('Offline · execution paused');
    } finally {
      _busy = false;
      _idle!.complete();
      final next = _repeat;
      _repeat = null;
      if (next != null) next.complete(sync());
    }
  }

  Future<RowData> _download(RowData meta, RowData? cached) async {
    final trades = [...?cached?['trades'] as List?];
    if (trades.length > meta['trades']) trades.clear();
    final previous = cached?['equityCurve'] as List? ?? const [];
    final curve = <dynamic>[
      if (previous.isNotEmpty &&
          previous.first['time'] == meta['curveStart'] &&
          previous.length <= (meta['curve'] ?? 0))
        ...previous.take(previous.length - 1),
    ];
    late RowData ledger;
    while (true) {
      final page = await _request(
        'GET',
        '/${meta['id']}?revision=${meta['revision']}&trades=${trades.length}&curve=${curve.length}',
      );
      ledger = page['ledger'];
      trades.addAll(ledger['trades']);
      curve.addAll(ledger['equityCurve']);
      if (page['more'] != true) break;
      if (ledger['trades'].isEmpty && ledger['equityCurve'].isEmpty) {
        throw const FormatException();
      }
    }
    ledger['trades'] = trades;
    ledger['equityCurve'] = curve;
    if (workspaceDigest(ledger) != meta['digest'] ||
        paperMarket(ledger) != meta['market']) {
      if (cached != null) return _download(meta, null);
      throw const FormatException();
    }
    return readPaperLedger([ledger]).single;
  }

  Future<void> _flush() async {
    _debounce?.cancel();
    _debounce = null;
    _dirty = false;
    for (final row in book.paper.where(hasPaperTrades).toList()) {
      if (!_leased) throw const TvxCloudException(409);
      final ledger = portablePaper(row);
      final key = paperMarket(row);
      final cached = _known[key];
      if (cached?['digest'] == workspaceDigest(ledger)) continue;
      final keep = cached?['trades'] as int? ?? 0;
      ledger['trades'] = (ledger['trades'] as List).skip(keep).toList();
      final curve = ledger['equityCurve'] as List;
      final keepCurve =
          curve.isNotEmpty && cached?['curveStart'] == curve.first['time']
          ? max(0, min(curve.length, cached['curve'] as int) - 1)
          : 0;
      ledger['equityCurve'] = curve.skip(keepCurve).toList();
      await _write(
        cached == null ? 'POST' : 'PUT',
        cached == null ? '/import' : '/${cached['id']}',
        {
          ..._credentials,
          'live': true,
          'ledger': ledger,
          'revision': cached?['revision'],
          'keep': {'trades': keep, 'equityCurve': keepCurve},
        },
        market: key,
      );
    }
    if (!_dirty) state.remove('dirty');
  }

  Future<void> _write(
    String method,
    String path,
    RowData body, {
    String? market,
  }) async {
    state['pending'] = {
      'method': method,
      'path': path,
      'body': {...body, 'mutation': _unique()},
      'market': market,
    };
    await persist();
    await _sendPending();
  }

  Future<void> _sendPending() async {
    final pending = state['pending'] as RowData;
    final response = await _request(
      pending['method'],
      pending['path'],
      body: pending['body'],
    );
    final market = pending['market'];
    if (market != null) {
      response['trades'] =
          (pending['body']['keep']?['trades'] ?? 0) +
          pending['body']['ledger']['trades'].length;
      _known[market] = response;
      if (response['active'] == true) {
        final actions =
            pending['body']['ledger']['priceActions'] as List? ?? const [];
        _limits.removeWhere(
          (item) =>
              item['key'] == market &&
              actions.any(
                (action) =>
                    action['id'] == item['id'] &&
                    (item['cancel'] != true || action['status'] != 'pending'),
              ),
        );
      }
      if (response['active'] != true) _ready = false;
    }
    state.remove('pending');
    await persist();
  }
}
