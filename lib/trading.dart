import 'dart:convert';
import 'terminal_ui.dart';
import 'dart:math' as math;
import 'package:cryptography/dart.dart' show DartSha256;
import 'package:flutter/material.dart';
import 'browse.dart';
import 'markets.dart';
import 'timeframe.dart';
import 'storage.dart';

typedef RowData = Map<String, dynamic>;
String serializeManualSessionCsv(RowData s, {bool includeNotes = false}) {
  final columns =
      'record_type session_id session_label symbol timeframe execution_timeframe data_provider source_provider source_exchange source_pair instrument_name instrument_kind status created_at updated_at start_time replay_time replay_cutoff initial_balance balance equity peak_equity max_drawdown max_drawdown_percent profit_factor record_id position_id side quantity entry_time entry_price exit_time exit_price gross_pnl commission net_pnl duration_seconds exit_reason note opened_at position_updated_at stop_loss_price take_profit_price mark_time mark_price drawdown drawdown_percent period period_trades period_win_rate_percent period_net_profit'
          .split(' ');
  if (!includeNotes) columns.remove('note');
  final out = StringBuffer('${columns.join(',')}\r\n');
  String field(dynamic value) {
    if (value == null) return '';
    if (value is num) {
      return value == value.truncate()
          ? value.truncate().toString()
          : value.toString();
    }
    var text = value.toString();
    if (RegExp(r'^\s*[=+@-]').hasMatch(text)) text = "'$text";
    return RegExp('[,\r\n"]').hasMatch(text)
        ? '"${text.replaceAll('"', '""')}"'
        : text;
  }

  final src = s['marketSource'] ?? {};
  final common = {
    'sessionId': s['id'],
    'sessionLabel': s['label'],
    'sourceProvider': src['provider'],
    'sourceExchange': src['exchange'],
    'sourcePair': src['pair'],
    'instrumentName': src['instrumentName'],
    'instrumentKind': src['instrumentKind'],
    for (final k in [
      'symbol',
      'timeframe',
      'executionTimeframe',
      'dataProvider',
      'status',
      'createdAt',
      'updatedAt',
      'startTime',
      'replayTime',
      'replayCutoff',
    ])
      k: s[k],
  };
  void row(String type, RowData extra) {
    final r = {...common, ...extra, 'recordType': type};
    out.write(
      '${columns.map((c) {
        final k = c.replaceAllMapped(RegExp('_(.)'), (m) => m[1]!.toUpperCase());
        final v = r[k];
        if (v is String && const {'dataProvider', 'sourceProvider', 'sourceExchange'}.contains(k)) {
          return field(marketLabel(v));
        }
        return field(v is num && (k.endsWith('Time') || k == 'replayCutoff') ? _utc(v) : v);
      }).join(',')}\r\n',
    );
  }

  final trades = s['trades'] as List;
  num gains = 0, loss = 0;
  for (final t in trades) {
    final num pnl = t['netPnl'];
    if (pnl > 0) {
      gains += pnl;
    } else {
      loss -= pnl;
    }
  }
  row('summary', {
    ...s,
    'profitFactor': loss > 0
        ? gains / loss
        : gains > 0
        ? 'infinite'
        : '',
  });
  for (final t in trades) {
    row('trade', {...t, 'recordId': t['id']});
  }
  for (final p in s['openPositions']) {
    row('open_position', {
      ...p,
      'recordId': p['id'],
      'updatedAt': s['updatedAt'],
      'positionUpdatedAt': p['updatedAt'],
      'markPrice': s['lastMarketPrice'],
    });
  }
  for (final p in s['equityCurve']) {
    row('equity_point', {...p, 'markTime': p['time']});
  }
  for (final n in [10, 7]) {
    final periods = <String, List<num>>{};
    for (final t in trades) {
      (periods[_utc(t['exitTime']).substring(0, n)] ??= []).add(t['netPnl']);
    }
    for (final e in periods.entries) {
      final profits = e.value;
      row(n == 10 ? 'day_summary' : 'month_summary', {
        'period': e.key,
        'periodTrades': profits.length,
        'periodWinRatePercent':
            100 * profits.where((p) => p > 0).length / profits.length,
        'periodNetProfit': profits.reduce((a, b) => a + b),
      });
    }
  }
  return out.toString();
}

String _utc(num seconds) => DateTime.fromMillisecondsSinceEpoch(
  (seconds * 1000).round(),
  isUtc: true,
).toIso8601String();
String _id() =>
    '${DateTime.now().microsecondsSinceEpoch}-${math.Random.secure().nextInt(1 << 30)}';
String providerId(Instrument m) => m.provider.toLowerCase().replaceAll(' ', '');
String tradeError(Object error) => switch (error) {
  StateError(:final message) => message,
  ArgumentError(:final message) => '$message',
  FormatException() => 'Enter a valid number.',
  _ => 'Could not update this trade. Check the position and try again.',
};
int barEnd(Candle b, String f) => timeframeEnd(b.time, f);

RowData _range(Candle b) => {'time': b.time, 'high': b.high, 'low': b.low};
RowData _bar(Candle b) => {
  ..._range(b),
  'open': b.open,
  'close': b.close,
  'volume': b.volume,
};

RowData paperLimitRequest(
  Instrument market,
  String frame,
  Candle quote, {
  required String side,
  required double price,
  required double quantity,
  DateTime? submitted,
}) => {
  'id': _id(),
  'market': market.key,
  'frame': frame,
  'side': side,
  'price': price,
  'quantity': _round(quantity),
  'quote': _bar(quote),
  'createdAt': (submitted ?? DateTime.now()).toUtc().toIso8601String(),
};

class LimitSample extends Candle {
  LimitSample(Candle bar)
    : super(
        bar.time,
        bar.open,
        bar.high,
        bar.low,
        bar.close,
        bar.volume,
        tickMs: bar.tickMs,
      );
}

// One pip is 0.10 for gold, 0.0001 for forex (0.01 for JPY),
// one point for indices, and one quoted increment for other instruments.
double paperPipSize(Instrument market) {
  final symbol = market.symbol.toUpperCase().replaceAll('/', '');
  if (symbol.startsWith('XAU')) return .1;
  if (market.category.toLowerCase() == 'forex') {
    return symbol.endsWith('JPY') ? .01 : .0001;
  }
  if (market.category.toLowerCase().contains('indice') ||
      market.category.toLowerCase() == 'index')
    return 1;
  return math.pow(10, -market.decimals).toDouble();
}

({double stop, double target}) _brackets(
  Instrument market,
  Candle b,
  String side,
  bool replay,
) {
  final direction = side == 'long' ? 1 : -1;
  final distance = math.min(
    math.max((b.high - b.low) * 1.5, math.max(b.close * .002, 1e-6)),
    b.close * .99,
  );
  return (
    stop:
        b.close -
        direction *
            (replay
                ? distance
                : math.min(30 * paperPipSize(market), b.close * .99)),
    target:
        b.close +
        direction *
            (replay
                ? distance
                : math.min(30 * paperPipSize(market), b.close * .99)),
  );
}

double _round(num value) => (value * 1e8).roundToDouble() / 1e8;
double _fee(num price, num quantity) =>
    (price * quantity * .05).roundToDouble() / 100;

double _pnl(RowData p, num price, num quantity) => _round(
  (price - p['entryPrice']) * quantity * (p['side'] == 'long' ? 1 : -1),
);

bool _sameBar(Candle a, Candle b) =>
    a.time == b.time &&
    a.open == b.open &&
    a.high == b.high &&
    a.low == b.low &&
    a.close == b.close &&
    a.volume == b.volume;

bool _validLabel(String label) =>
    label.length <= 512 && !label.contains('\u0000');

Future<({String label, double balance})?> backtestSettings(
  BuildContext context, {
  required String label,
  double? balance,
  bool csv = false,
}) {
  final form = GlobalKey<FormState>();
  final rename = balance == null;
  var name = label;
  var amount = balance ?? 0.0;
  return showDialog<({String label, double balance})>(
    context: context,
    builder: (ctx) => AlertDialog(
      scrollable: true,
      title: Text(rename ? 'Rename session' : 'Backtest settings'),
      content: Form(
        key: form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              key: const ValueKey('Session name'),
              decoration: const InputDecoration(labelText: 'Session name'),
              initialValue: label,
              onChanged: (v) => name = v.trim(),
              validator: (_) {
                if (rename && name.isEmpty || !_validLabel(name)) {
                  return 'Enter a name up to 512 characters.';
                }
                if (!csv && name.startsWith('CSV / ')) {
                  return 'Reserved for CSV imports.';
                }
                return null;
              },
            ),
            if (!rename)
              TextFormField(
                key: const ValueKey('Starting balance'),
                decoration: const InputDecoration(
                  labelText: 'Starting balance',
                ),
                initialValue: amount.toString().replaceFirst(
                  RegExp(r'\.0$'),
                  '',
                ),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                validator: (v) {
                  amount = _round(double.tryParse(v ?? '') ?? 0);
                  return amount.isFinite && amount > 0
                      ? null
                      : 'Enter a positive balance.';
                },
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            if (form.currentState!.validate()) {
              Navigator.pop(ctx, (label: name, balance: amount));
            }
          },
          child: Text(rename ? 'Rename' : 'Apply'),
        ),
      ],
    ),
  );
}

class TradingBook extends ChangeNotifier {
  bool Function()? paperAccess;
  bool get canExecutePaper => paperAccess?.call() ?? true;
  bool notifyingPaper = false;

  void requirePaperAccess() {
    if (!canExecutePaper) throw StateError('Paper trading paused. Take control in Paper trading.');
  }

  void paperChanged() {
    notifyingPaper = true;
    try {
      notifyListeners();
    } finally {
      notifyingPaper = false;
    }
  }

  final sessions = <RowData>[], paper = <RowData>[];
  String? activeReplayId;
  RowData? _review;
  bool get reviewing => _review != null;
  static const _checkpointLimit = 500;

  /// Workspace encodes metadata immediately and stores immutable bar rows apart.
  RowData toWorkspaceJson() => {
    'version': 1,
    'sessions': sessions,
    'paper': paper,
    if (activeReplayId != null) 'activeReplayId': activeReplayId,
    if (reviewing) 'reviewTime': _review!['replayTime'],
  };
  RowData toJson() => jsonDecode(
    jsonEncode({
      'version': 1,
      'sessions': sessions,
      'paper': paper,
      if (activeReplayId != null) 'activeReplayId': activeReplayId,
      if (reviewing) 'reviewTime': _review!['replayTime'],
    }),
  );
  void restore(RowData data) {
    sessions
      ..clear()
      ..addAll((data['sessions'] as List? ?? []).cast<RowData>());
    paper
      ..clear()
      ..addAll((data['paper'] as List? ?? []).cast<RowData>());
    activeReplayId = data['activeReplayId'];
    _review = null;
    if (activeReplayId != null && data['reviewTime'] != null) {
      final s = sessions.where((s) => s['id'] == activeReplayId).firstOrNull;
      if (s != null) _review = _checkpointAt(s, data['reviewTime']);
    }
  }

  RowData _session(String id) => sessions.firstWhere(
    (session) => session['id'] == id,
    orElse: () => throw StateError('Backtest session no longer exists'),
  );

  /// Completion is an annotation, not a lock on the ledger or chart.
  void setSessionCompleted(String id, bool completed) {
    final session = _session(id);
    session['completed'] = completed;
    session['updatedAt'] = DateTime.now().toUtc().toIso8601String();
    notifyListeners();
  }

  /// The terminal must save and leave an active chart before deleting it.
  void deleteSession(String id) {
    _session(id);
    if (id == activeReplayId) {
      throw StateError('Leave the active backtest before deleting it');
    }
    sessions.removeWhere((session) => session['id'] == id);
    notifyListeners();
  }

  void resumeReplay(String id) {
    final session = _session(id);
    if (activeReplayId != null && activeReplayId != id) {
      throw StateError('Pause the current backtest before resuming another');
    }
    session['status'] = 'active';
    session['updatedAt'] = DateTime.now().toUtc().toIso8601String();
    activeReplayId = id;
    _review = null;
    // The terminal publishes the restored pane before saving/notifying.
  }

  /// Remove a recorded result without reopening its position, matching desktop.
  /// Rewind snapshots are invalid once their historical ledger has changed.
  void deleteManualTrade(String sessionId, String tradeId) {
    final session = _session(sessionId);
    if (session['status'] != 'active') {
      throw StateError('Resume the session before deleting a trade.');
    }
    if (sessionId == activeReplayId && reviewing) {
      throw StateError('Return to the latest saved bar to delete a trade.');
    }
    final trades = session['trades'] as List;
    final trade = trades.where((t) => t['id'] == tradeId).firstOrNull;
    if (trade == null) return;
    final amount = trade['netPnl'] as num;
    final accountTime = trade['accountTime'] ?? trade['exitTime'];
    num peak = session['initialBalance'];
    num maxDrawdown = 0, maxPercent = 0;
    final curve = <RowData>[];
    for (final point in session['equityCurve'] as List) {
      final adjustment = point['time'] >= accountTime ? amount : 0;
      final balance = _round(point['balance'] - adjustment);
      final equity = _round(point['equity'] - adjustment);
      peak = math.max(peak, equity);
      final drawdown = _round(math.max<num>(0, peak - equity));
      final percent = peak > 0 ? _round(drawdown / peak * 100) : 0.0;
      maxDrawdown = math.max(maxDrawdown, drawdown);
      maxPercent = math.max(maxPercent, percent);
      curve.add({
        ...point as Map<String, dynamic>,
        'balance': balance,
        'equity': equity,
        'drawdown': drawdown,
        'drawdownPercent': percent,
      });
    }
    session.addAll({
      'trades': trades.where((t) => t['id'] != tradeId).toList(),
      'balance': _round(session['balance'] - amount),
      'equity': _round(session['equity'] - amount),
      'peakEquity': peak,
      'maxDrawdown': maxDrawdown,
      'maxDrawdownPercent': maxPercent,
      'equityCurve': curve,
      'replayCheckpoints': <dynamic>[],
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
    });
    notifyListeners();
  }

  /// Capture UI state independently of the execution ledger and checkpoints.
  /// No notification: this runs inside the terminal's save listener.
  void captureReplaySession(
    String id, {
    required RowData chartState,
    required RowData replayData,
    required List<RowData> nativeDrawings,
  }) {
    final session = _session(id);
    final bars = replayData['bars'];
    final cursor = replayData['cursor'];
    if (bars is! List ||
        bars.isEmpty ||
        cursor is! int ||
        cursor < 1 ||
        cursor > bars.length) {
      throw ArgumentError('Invalid replay snapshot');
    }
    session['chartState'] = jsonDecode(jsonEncode(chartState));
    session['nativeDrawings'] = jsonDecode(jsonEncode(nativeDrawings));
    // Bar rows are immutable cached snapshots owned by the terminal.
    session['replayData'] = {
      ...replayData,
      if (reviewing) 'reviewTime': _review!['replayTime'],
    };
  }

  List<RowData> previewSessions(Iterable<RowData> incoming) {
    // Object key order can change across backup round trips. List order matters.
    Object? canonical(Object? value) {
      if (value is List) return value.map(canonical).toList();
      if (value is Map) {
        return {
          for (final key in value.keys.cast<String>().toList()..sort())
            key: canonical(value[key]),
        };
      }
      return value;
    }

    final existing = {for (final s in sessions) s['id']: s};
    final copies = <RowData>[];
    for (final original in incoming) {
      final id = original['id'] as String;
      final prior = existing[id];
      if (prior == null) {
        copies.add(original);
        existing[id] = original;
        continue;
      }
      final encoded = jsonEncode(canonical(original));
      if (jsonEncode(canonical(prior)) == encoded) continue;
      final digest = const DartSha256().hashSync(utf8.encode(encoded));
      final importedId =
          'imported-${base64Url.encode(digest.bytes).replaceAll('=', '')}';
      if (existing.containsKey(importedId)) continue;
      final copy = jsonDecode(encoded) as RowData;
      copy['id'] = importedId;
      if ((copy['label'] as String).length <= 501) {
        copy['label'] += ' (imported)';
      }
      void remapOwnership(dynamic value) {
        if (value is List) {
          for (final child in value) {
            remapOwnership(child);
          }
        } else if (value is Map) {
          for (final key in ['backtestSessionId', 'sessionId']) {
            if (value[key] == id) value[key] = importedId;
          }
          for (final child in value.values) {
            remapOwnership(child);
          }
        }
      }

      for (final key in [
        'drawings',
        'nativeDrawings',
        'replayCheckpoints',
        'chartState',
      ]) {
        remapOwnership(copy[key]);
      }
      copies.add(copy);
      existing[importedId] = copy;
    }
    return copies;
  }

  RowData _create(
    Instrument m,
    String f,
    Candle b,
    double amount,
    String label,
  ) {
    final now = DateTime.now().toUtc().toIso8601String();
    return {
      'id': _id(),
      'label': label,
      'symbol': m.symbol,
      'timeframe': f,
      'executionTimeframe': f,
      'startTime': b.time,
      'status': 'active',
      'createdAt': now,
      'updatedAt': now,
      'dataProvider': providerId(m),
      'marketSource': {
        'provider': providerId(m),
        'pair': m.id,
        'exchange': m.provider.toUpperCase(),
        'label': providerLabel(m.provider),
        'instrumentName': m.name,
      },
      'initialBalance': amount,
      'balance': amount,
      'equity': amount,
      'peakEquity': amount,
      'maxDrawdown': 0,
      'maxDrawdownPercent': 0,
      'openPositions': [],
      'trades': [],
      'equityCurve': [],
    };
  }

  String startReplay(
    Instrument m,
    String f,
    Candle b, {
    double initialBalance = 10000,
    String? label,
    String? datasetId,
  }) {
    initialBalance = _round(initialBalance);
    if (!initialBalance.isFinite || initialBalance <= 0) {
      throw ArgumentError('Invalid balance');
    }
    if (label != null && !_validLabel(label.trim())) {
      throw ArgumentError('Invalid session name');
    }
    if (activeReplayId != null) {
      throw StateError('End the current backtest first');
    }
    final s = _create(
      m,
      f,
      b,
      initialBalance,
      label?.trim().isNotEmpty == true ? label!.trim() : '${m.symbol} $f',
    );
    if (datasetId != null) s['marketSource']['datasetId'] = datasetId;
    sessions.add(s);
    activeReplayId = s['id'];
    _update(s, b);
    return activeReplayId!;
  }

  void finishReplay({bool archive = true}) {
    if (archive) {
      for (final s in sessions.where((s) => s['id'] == activeReplayId)) {
        s['status'] = 'closed';
      }
    }
    activeReplayId = null;
    _review = null;
    notifyListeners();
  }

  List<RowData> positions(Instrument m, String f, bool replay) {
    final s = _find(m, f, replay);
    if (s == null) return [];
    final state = replay && reviewing ? _review! : s;
    return (state['openPositions'] as List).cast<RowData>();
  }

  List<RowData> priceActions(Instrument m, String f, bool replay) {
    final s = _find(m, f, replay);
    final state = replay && reviewing ? _review : s;
    return (state?['priceActions'] as List? ?? const []).cast<RowData>();
  }

  static bool hasActivity(RowData account) =>
      (account['openPositions'] as List).isNotEmpty ||
      (account['priceActions'] as List? ?? const []).any(
        (a) => a['status'] == 'pending',
      );

  void validateLimit(Instrument market, RowData request) {
    if (market.key != request['market']) throw StateError('Market changed.');
    _validate(
      request['side'],
      (request['quantity'] as num).toDouble(),
      (request['price'] as num).toDouble(),
      null,
      null,
    );
    final pending = priceActions(
      market,
      request['frame'],
      false,
    ).where((action) => action['status'] == 'pending');
    if (pending.length >= 100) {
      throw StateError('Limit this chart to 100 active orders and alerts.');
    }
  }

  void applyPaperLimit(
    Instrument market,
    RowData request,
    List<Candle> missed,
  ) {
    requirePaperAccess();
    final frame = request['frame'] as String;
    if (priceActions(
      market,
      frame,
      false,
    ).any((row) => row['id'] == request['id'])) {
      return;
    }
    validateLimit(market, request);
    final quote = _readBar(request['quote']);
    var account = _find(market, frame, false);
    if (account == null) {
      account = _create(
        market,
        frame,
        quote,
        100000,
        'Paper ${market.symbol} $frame',
      );
      paper.add(account);
      _update(account, quote, notify: false);
    } else if (account['status'] != 'active') {
      throw StateError('Paper account is no longer active.');
    } else if (quote.time > account['replayTime'] ||
        quote.time == account['replayTime'] &&
            (quote.volume > account['replayBar']['volume'] ||
                quote.volume == account['replayBar']['volume'] &&
                    !DateTime.parse(
                      request['createdAt'],
                    ).isBefore(DateTime.parse(account['updatedAt'])))) {
      _mark(account, quote, false);
    }
    final submitted = DateTime.parse(
      request['createdAt'],
    ).millisecondsSinceEpoch;
    final start = timeframeBucket(submitted ~/ 1000, frame);
    final action = <String, dynamic>{
      for (final key in ['id', 'side', 'quantity', 'price', 'createdAt'])
        key: request[key],
      'kind': 'limit',
      'status': 'pending',
      'above': request['side'] == 'short',
      'entryBar': start <= quote.time
          ? _range(quote)
          : {'time': start, 'low': quote.close, 'high': quote.close},
    };
    (account['priceActions'] ??= <RowData>[]).add(action);
    final latest = _readBar(account['replayBar']);
    final price = (action['price'] as num).toDouble();
    if (action['above'] ? quote.close >= price : quote.close <= price) {
      _fillAction(account, action, quote, price);
    }
    final evidence = [...missed];
    if (request['touch'] case {
      'time': int stamp,
      'bid': num bid,
    } when stamp > submitted) {
      final value = bid.toDouble();
      evidence.add(
        LimitSample(
          Candle(
            timeframeBucket(stamp ~/ 1000, frame),
            value,
            value,
            value,
            value,
            0,
            tickMs: stamp,
          ),
        ),
      );
    }
    if (latest.time > quote.time ||
        latest.time == quote.time && latest.volume > quote.volume) {
      evidence.add(latest);
    }
    for (final bar in evidence) {
      if (bar.time < start || bar.time < quote.time) continue;
      if (action['status'] == 'pending' && _touches(action, bar)) {
        _fillAction(account, action, bar, price);
      }
      if (bar is LimitSample && bar.time <= account['replayTime']) continue;
      if (bar.time > account['replayTime'] ||
          bar.time == account['replayTime'] &&
              bar.volume > account['replayBar']['volume']) {
        _mark(account, bar, false);
      }
    }
    _update(account, _readBar(account['replayBar']));
  }

  void recoverLimit(RowData account, RowData action, List<Candle> samples) {
    requirePaperAccess();
    if (!paper.contains(account) ||
        action['kind'] != 'limit' ||
        action['status'] != 'pending' ||
        !(account['priceActions'] as List).contains(action)) {
      return;
    }
    for (final bar in samples) {
      if (!_touches(action, bar)) continue;
      _fillAction(account, action, bar, (action['price'] as num).toDouble());
      _update(account, _readBar(account['replayBar']));
      return;
    }
  }

  String schedule(
    Instrument m,
    String f,
    Candle b, {
    required bool replay,
    required String kind,
    required double price,
    String side = 'long',
    double quantity = 1,
  }) {
    quantity = _round(quantity);
    _validate(side, quantity, price, null, null);
    if (!['limit', 'stop', 'alert'].contains(kind))
      throw ArgumentError('Invalid order type');
    if (!replay && kind == 'limit') {
      final request = paperLimitRequest(
        m,
        f,
        b,
        side: side,
        quantity: quantity,
        price: price,
        submitted: DateTime.fromMillisecondsSinceEpoch(b.time * 1000),
      );
      applyPaperLimit(m, request, const []);
      return request['id'];
    }
    if (kind != 'alert') {
      if (!replay) requirePaperAccess();
      final below = (side == 'long') == (kind == 'limit');
      if (below ? price >= b.close : price <= b.close) {
        throw ArgumentError(
          'The selected level has already been crossed. Check the current bid.',
        );
      }
    }
    if (!replay && _find(m, f, false) == null) {
      final s = _create(m, f, b, 100000, 'Paper ${m.symbol} $f');
      paper.add(s);
      _update(s, b, notify: false);
    }
    final s = !replay && kind == 'alert' ? _find(m, f, false)! : _check(m, f, b, replay);
    final actions = s['priceActions'] ??= <RowData>[];
    if (actions.where((a) => a['status'] == 'pending').length >= 100) {
      throw StateError('Limit this chart to 100 active orders and alerts.');
    }
    final id = _id();
    actions.add(<String, dynamic>{
      'id': id,
      'kind': kind,
      'side': side,
      'price': price,
      'quantity': quantity,
      'status': 'pending',
      'createdAt': _utc(b.time),
      'above': price >= b.close,
      'entryBar': _range(b),
    });
    if (!replay && kind != 'alert') {
      paperChanged();
    } else {
      notifyListeners();
    }
    return id;
  }

  void amendAlert(
    Instrument m,
    String f,
    bool replay,
    String id,
    Candle b,
    double price,
  ) {
    if (replay && reviewing) {
      throw StateError('Return to the latest saved bar first.');
    }
    _validate('long', 1, price, null, null);
    final s = _find(m, f, replay);
    final action = s == null
        ? null
        : (s['priceActions'] as List? ?? const [])
              .where((a) => a['id'] == id)
              .firstOrNull;
    if (action == null || action['kind'] != 'alert') {
      throw StateError('Alert is no longer available.');
    }
    if (action['status'] != 'pending') {
      throw StateError('Only pending alerts can be moved.');
    }
    action['price'] = _round(price);
    action['above'] = price >= b.close;
    action['entryBar'] = _range(b);
    notifyListeners();
  }

  void cancelAction(Instrument m, String f, bool replay, String id) {
    if (replay && reviewing)
      throw StateError('Return to the latest saved bar first.');
    final action = priceActions(
      m,
      f,
      replay,
    ).where((a) => a['id'] == id).firstOrNull;
    if (action != null && action['status'] == 'pending') {
      final shared = !replay && action['kind'] != 'alert';
      if (shared) requirePaperAccess();
      action['status'] = 'cancelled';
      if (shared) { paperChanged(); } else { notifyListeners(); }
    }
  }

  void removeAction(RowData account, RowData action) {
    final shared = paper.contains(account) && action['kind'] != 'alert';
    if (shared) requirePaperAccess();
    if (sessions.contains(account) && reviewing) {
      throw StateError(
        'Return to the latest saved bar before deleting replay history.',
      );
    }
    (account['priceActions'] as List? ?? const []).remove(action);
    if (shared) { paperChanged(); } else { notifyListeners(); }
  }

  void clearAllAlerts() {
    for (final account in [...paper, ...sessions]) {
      (account['priceActions'] as List? ?? const []).removeWhere(
        (action) => action['kind'] == 'alert',
      );
    }
    notifyListeners();
  }

  RowData? addCloudAlert({
    required Instrument market,
    required String id,
    required double price,
    required bool above,
    required String createdAt,
  }) {
    final existing = paper
        .expand((account) => account['priceActions'] as List? ?? const [])
        .where((action) => action['cloudAlertId'] == id)
        .firstOrNull;
    if (existing != null) return existing as RowData;
    var account = paper
        .where(
          (candidate) =>
              candidate['symbol'] == market.symbol &&
              candidate['marketSource']?['pair'] == market.id &&
              candidate['dataProvider'] == providerId(market),
        )
        .firstOrNull;
    if (account == null) {
      account = _create(
        market,
        '1m',
        const Candle(0, 1, 1, 1, 1, 0),
        100000,
        'Paper ${market.symbol} 1m',
      );
      paper.add(account);
    }
    final action = <String, dynamic>{
      'id': id,
      'cloudAlertId': id,
      'kind': 'alert',
      'side': 'long',
      'price': price,
      'quantity': 1.0,
      'status': 'pending',
      'createdAt': createdAt,
      'above': above,
      'entryBar': <String, dynamic>{'time': 0, 'low': price, 'high': price},
    };
    final actions = account.putIfAbsent('priceActions', () => <RowData>[]);
    (actions as List).add(action);
    notifyListeners();
    return action;
  }

  void linkCloudAlert(String localId, String cloudId) {
    for (final account in paper) {
      final action = (account['priceActions'] as List? ?? const [])
          .where((candidate) => candidate['id'] == localId)
          .firstOrNull;
      if (action != null && action['kind'] == 'alert') {
        action['cloudAlertId'] = cloudId;
        notifyListeners();
        return;
      }
    }
  }

  bool _touches(RowData action, Candle bar, {bool replay = false}) {
    final reference = action['entryBar'];
    if (bar.time < reference['time']) return false;
    final same = bar.time == reference['time'] && bar is! LimitSample;
    if (!replay && action['kind'] == 'limit' && (bar.tickMs != null || same)) {
      final submitted = DateTime.parse(
        action['createdAt'],
      ).millisecondsSinceEpoch;
      if (bar.tickMs != null && bar.tickMs! <= submitted) return false;
      if (bar.tickMs != null || submitted > bar.time * 1000) {
        return action['side'] == 'long'
            ? bar.close <= action['price']
            : bar.close >= action['price'];
      }
    }
    final low = same && bar.low >= reference['low'] ? bar.close : bar.low;
    final high = same && bar.high <= reference['high'] ? bar.close : bar.high;
    final above = action['kind'] == 'alert'
        ? action['above'] as bool
        : (action['side'] == 'long') == (action['kind'] == 'stop');
    return above ? high >= action['price'] : low <= action['price'];
  }

  void _fillAction(RowData account, RowData action, Candle bar, double fill) {
    final execution = Candle(
      bar.time,
      bar.open,
      bar.high,
      bar.low,
      fill,
      bar.volume,
    );
    _fill(
      account,
      execution,
      side: action['side'],
      quantity: (action['quantity'] as num).toDouble(),
      attachBrackets: false,
    );
    action.addAll({
      'status': 'filled',
      'filledAt': _utc(bar.time),
      'fillPrice': fill,
    });
  }

  void _triggerActions(RowData s, Candle b, bool replay) {
    for (final action in s['priceActions'] as List? ?? const []) {
      if (!replay && !canExecutePaper && action['kind'] != 'alert') continue;
      if (action['status'] != 'pending') continue;
      if (action['cloudAlertId'] is String) continue;
      if (!_touches(action, b, replay: replay)) continue;
      if (action['kind'] == 'alert') {
        action.addAll({'status': 'triggered', 'triggeredAt': _utc(b.time)});
        notifyListeners();
        continue;
      }
      final price = (action['price'] as num).toDouble();
      if (!replay && action['kind'] == 'limit') {
        _fillAction(s, action, b, price);
        continue;
      }
      final same = b.time == action['entryBar']['time'];
      final above = (action['side'] == 'long') == (action['kind'] == 'stop');
      final crossedAtOpen =
          !same && (above ? b.open >= price : b.open <= price);
      final crossedAtBid =
          same && (above ? b.close >= price : b.close <= price);
      final fill = crossedAtOpen
          ? b.open
          : crossedAtBid
          ? b.close
          : price;
      _fillAction(s, action, b, fill);
    }
  }

  RowData? _find(Instrument m, String f, bool replay) =>
      (replay ? sessions : paper)
          .where(
            (s) =>
                (!replay || s['id'] == activeReplayId) &&
                s['symbol'] == m.symbol &&
                s['timeframe'] == f &&
                s['dataProvider'] == providerId(m) &&
                s['marketSource']?['provider'] == providerId(m) &&
                s['marketSource']?['pair'] == m.id,
          )
          .firstOrNull;
  void _update(
    RowData s,
    Candle b, {
    bool notify = true,
    String? observationFrame,
    bool batch = false,
  }) {
    double equity = (s['balance'] as num).toDouble();
    final chargeFees = paper.contains(s);
    for (final p in s['openPositions']) {
      equity += _pnl(p, b.close, p['quantity']);
      if (chargeFees) equity -= _fee(p['entryPrice'], p['quantity']);
    }
    equity = _round(equity);
    final peak = math.max<num>(s['peakEquity'], equity),
        dd = _round(peak - equity),
        percent = _round(dd / peak * 100);
    s.addAll({
      'lastMarketPrice': b.close,
      'lastMarketTime': b.time,
      'replayTime': b.time,
      'replayCutoff': barEnd(
        b,
        observationFrame ?? s['observationFrame'] ?? s['timeframe'],
      ),
      if (observationFrame != null) 'observationFrame': observationFrame,
      'replayBar': _bar(b),
      'equity': equity,
      'peakEquity': peak,
      'maxDrawdown': math.max<num>(dd, s['maxDrawdown']),
      'maxDrawdownPercent': math.max<num>(percent, s['maxDrawdownPercent']),
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
    });
    final curve = s['equityCurve'] as List;
    if (curve.isNotEmpty && curve.last['time'] == b.time) curve.removeLast();
    curve.add({
      'time': b.time,
      'balance': s['balance'],
      'equity': equity,
      'drawdown': dd,
      'drawdownPercent': percent,
    });
    // Batch replay has no intermediate notifications. Amortize front removals
    // while retaining at most 1,000 extra points until the batch completes.
    if (!batch || curve.length >= 21000) _trimEquityCurve(s);
    if (notify) {
      if (chargeFees) { paperChanged(); } else { notifyListeners(); }
    }
  }

  void _trimEquityCurve(RowData s) {
    final curve = s['equityCurve'] as List;
    if (curve.length <= 20000) return;
    final dropped = curve.length - 20000;
    curve.removeRange(0, dropped);
    final checkpoints = s['replayCheckpoints'] as List?;
    checkpoints?.removeWhere((c) => c['equityCurveLength'] <= dropped);
    for (final c in checkpoints ?? const []) {
      c['equityCurveLength'] -= dropped;
    }
  }

  int? paperHistoryStart(Instrument m, String f) {
    final account = _find(m, f, false);
    if (account == null ||
        account['status'] != 'active' ||
        !hasActivity(account)) {
      return null;
    }
    return account['replayTime'] as int;
  }

  // A newly subscribed stream sends cumulative extremes that may predate
  // a restored entry. Establish the range, while still executing at the bid.
  void firstPaperSnapshot(Instrument m, String f, Candle b) {
    if (!canExecutePaper) return markPaperHistory(m, f, [b]);
    final account = _find(m, f, false);
    if (account == null || account['replayTime'] != b.time) return;
    for (final pos in account['openPositions']) {
      final ref = pos['bracketBar'] ?? pos['entryBar'];
      if (ref?['time'] == b.time) pos['bracketBar'] = _range(b);
    }
    for (final action in account['priceActions'] as List? ?? const []) {
      if (action['status'] == 'pending' &&
          action['entryBar']?['time'] == b.time) {
        action['entryBar'] = _range(b);
      }
    }
    markPaperHistory(m, f, [b]);
  }

  void markPaperHistory(Instrument m, String f, List<Candle> sorted) {
    final s = _find(m, f, false);
    if (s == null) return;
    var changed = false;
    for (final b in sorted) {
      if (!canExecutePaper) {
        _triggerActions(s, b, false);
        continue;
      }
      if (b.time < s['replayTime']) continue;
      if (_mark(s, b, false)) changed = true;
    }
    if (changed) paperChanged();
  }

  void mark(Instrument m, String f, Candle b, {required bool replay}) {
    if (!replay) return markPaperHistory(m, f, [b]);
    if (replay && reviewing) return;
    final s = _find(m, f, replay);
    if (s != null && _mark(s, b, replay)) notifyListeners();
  }

  void _checkpoint(RowData s, int? cursor) {
    final history = s['replayCheckpoints'] ??= <dynamic>[];
    final curve = s['equityCurve'] as List;
    history.add(<String, dynamic>{
      for (final key in const [
        'timeframe',
        'observationFrame',
        'replayTime',
        'replayCutoff',
        'replayBar',
        'lastMarketTime',
        'lastMarketPrice',
        'balance',
        'equity',
        'peakEquity',
        'maxDrawdown',
        'maxDrawdownPercent',
      ])
        if (s[key] != null) key: s[key],
      'replayIndex':
          cursor ?? (history.isEmpty ? 1 : history.last['replayIndex'] + 1),
      // Position quantities and protection change in place on a fill or edit.
      'openPositions': [
        for (final p in s['openPositions'])
          <String, dynamic>{
            ...p,
            for (final key in ['entryBar', 'bracketBar'])
              if (p[key] != null) key: <String, dynamic>{...p[key]},
          },
      ],
      'priceActions': [
        for (final a in s['priceActions'] as List? ?? const [])
          <String, dynamic>{
            ...a,
            'entryBar': <String, dynamic>{...a['entryBar']},
          },
      ],
      'tradesLength': s['trades'].length,
      'equityCurveLength': curve.length,
      if (curve.isNotEmpty) 'lastEquityPoint': <String, dynamic>{...curve.last},
    });
    if (history.length > _checkpointLimit) {
      history.removeRange(0, history.length - _checkpointLimit);
    }
  }

  RowData? _checkpointAt(RowData s, int time) {
    if (time >= s['replayTime'] || time < (s['startTime'] ?? time)) return null;
    for (final c in (s['replayCheckpoints'] as List? ?? const []).reversed) {
      if (c['timeframe'] != s['timeframe'] || c['replayTime'] != time) continue;
      final n = c['tradesLength'], k = c['equityCurveLength'];
      final trades = s['trades'] as List, curve = s['equityCurve'] as List;
      if (n is! int ||
          n < 0 ||
          n > trades.length ||
          k is! int ||
          k < 1 ||
          k > curve.length ||
          curve[k - 1]['time'] != time ||
          (n > 0 && trades[n - 1]['exitTime'] > time) ||
          (n < trades.length && trades[n]['exitTime'] < time) ||
          c['replayBar']?['time'] != time ||
          c['openPositions'] is! List) {
        return null;
      }
      return c;
    }
    return null;
  }

  // Review is a projection. The saved ledger, trade IDs and later orders stay intact.
  RowData get replayState {
    final s = sessions.firstWhere((s) => s['id'] == activeReplayId);
    final c = _review;
    if (c == null) return s;
    if (c['observationProjection'] == true) return {...s, ...c};
    final curve = (s['equityCurve'] as List)
        .take(c['equityCurveLength'])
        .toList();
    if (c['lastEquityPoint'] != null) curve.last = c['lastEquityPoint'];
    return {
      ...s,
      ...c,
      'trades': (s['trades'] as List).take(c['tradesLength']).toList(),
      'equityCurve': curve,
    };
  }

  ({int first, int latest}) replayRange(List<Candle> bars) {
    final s = sessions.firstWhere((s) => s['id'] == activeReplayId);
    final latest = bars.indexWhere((b) => b.time == s['replayTime']) + 1;
    var first = latest;
    for (final c in (s['replayCheckpoints'] as List? ?? const []).reversed) {
      if (first <= 1 ||
          c['timeframe'] != s['timeframe'] ||
          !_matches(c['replayBar'], bars[first - 2])) {
        break;
      }
      first--;
    }
    return (first: first, latest: latest);
  }

  bool _matches(dynamic saved, Candle b) =>
      saved != null &&
      saved['time'] == b.time &&
      saved['open'] == b.open &&
      saved['high'] == b.high &&
      saved['low'] == b.low &&
      saved['close'] == b.close &&
      saved['volume'] == b.volume;

  int _observationEnd(Candle bar, String frame) {
    final validFrame =
        frame == '1M' || RegExp(r'^[1-9][0-9]*[smhDW]$').hasMatch(frame);
    if (!validFrame ||
        bar.time < 0 ||
        ![
          bar.open,
          bar.high,
          bar.low,
          bar.close,
          bar.volume,
        ].every((value) => value.isFinite) ||
        bar.volume < 0 ||
        bar.low > bar.high ||
        bar.open < bar.low ||
        bar.open > bar.high ||
        bar.close < bar.low ||
        bar.close > bar.high) {
      throw StateError('Invalid replay candle or observation timeframe.');
    }
    return barEnd(bar, frame);
  }

  void seekReplay(
    Instrument m,
    String f,
    List<Candle> bars,
    int cursor,
    int target, {
    String? datasetId,
    Map<int, String> candleFrames = const {},
  }) {
    final s = _find(m, f, true);
    if (s == null ||
        s['status'] != 'active' ||
        (s['executionTimeframe'] ?? f) != f ||
        s['marketSource']['datasetId'] != datasetId ||
        cursor < 1 ||
        cursor > bars.length ||
        target < 1 ||
        target > bars.length ||
        !_matches(
          (_review?['observationProjection'] == true
              ? s
              : _review ?? s)['replayBar'],
          bars[cursor - 1],
        )) {
      throw StateError('Backtest does not match the current chart.');
    }
    if (target == cursor) return;
    final bar = bars[target - 1];
    if (bar.time < s['replayTime']) {
      final c = _checkpointAt(s, bar.time);
      if (c == null || !_matches(c['replayBar'], bar)) {
        throw StateError('No matching checkpoint for this candle.');
      }
      _review = c;
    } else {
      final latest = reviewing
          ? bars.indexWhere((b) => b.time == s['replayTime']) + 1
          : cursor;
      if (latest < 1 ||
          latest > target ||
          !_matches(s['replayBar'], bars[latest - 1])) {
        throw StateError('Saved candle unavailable.');
      }
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      var cutoff =
          s['replayCutoff'] as int? ??
          barEnd(bars[latest - 1], s['observationFrame'] ?? f);
      for (var i = latest; i < target; i++) {
        final observationFrame = candleFrames[bars[i].time] ?? f;
        final end = _observationEnd(bars[i], observationFrame);
        if (bars[i].time < cutoff ||
            bars[i].time <= bars[i - 1].time ||
            end <= bars[i].time ||
            datasetId == null && end > now) {
          throw StateError('Choose a closed candle in chronological history.');
        }
        cutoff = end;
      }
      _review = null;
      for (var i = latest; i < target; i++) {
        _mark(
          s,
          bars[i],
          true,
          cursor: i,
          observationFrame: candleFrames[bars[i].time] ?? f,
          batch: true,
        );
      }
      _trimEquityCurve(s);
    }
    notifyListeners();
  }

  /// Projects an earlier display-frame clock without rewriting the saved ledger.
  /// Only observations wholly after the base checkpoint and closed at the target
  /// contribute. The caller supplies a complete, ordered display-history window.
  void reviewReplayObservations(
    Instrument m,
    String identityFrame,
    List<Candle> bars, {
    required String observationFrame,
    required int targetCutoff,
    String? datasetId,
  }) {
    final s = _find(m, identityFrame, true);
    if (s == null ||
        s['status'] != 'active' ||
        s['marketSource']['datasetId'] != datasetId) {
      throw StateError('Backtest does not match the current chart.');
    }
    final latestCutoff =
        s['replayCutoff'] as int? ??
        barEnd(
          _readBar(s['replayBar']),
          s['observationFrame'] ?? identityFrame,
        );
    if (targetCutoff == latestCutoff) {
      _review = null;
      notifyListeners();
      return;
    }
    if (targetCutoff > latestCutoff) {
      throw StateError('Advance the replay to select a future candle.');
    }
    RowData? base;
    var baseCutoff = -1;
    for (final raw in s['replayCheckpoints'] as List? ?? const []) {
      final c = raw as RowData;
      final time = c['replayTime'];
      if (time is! int || _checkpointAt(s, time) != c) continue;
      final cutoff =
          c['replayCutoff'] as int? ??
          barEnd(
            _readBar(c['replayBar']),
            c['observationFrame'] ?? identityFrame,
          );
      if (cutoff <= targetCutoff && cutoff > baseCutoff) {
        base = c;
        baseCutoff = cutoff;
      }
    }
    if (base == null) {
      throw StateError('No saved checkpoint before this candle.');
    }
    final curve = (s['equityCurve'] as List)
        .take(base['equityCurveLength'])
        .toList();
    if (base['lastEquityPoint'] != null) curve.last = base['lastEquityPoint'];
    final detached =
        jsonDecode(
              jsonEncode({
                // Large immutable chart/candle snapshots do not belong to a ledger copy.
                for (final entry in s.entries)
                  if (!const {
                    'replayData',
                    'chartState',
                    'nativeDrawings',
                    'drawings',
                    'replayCheckpoints',
                  }.contains(entry.key))
                    entry.key: entry.value,
                ...base,
                'trades': (s['trades'] as List)
                    .take(base['tradesLength'])
                    .toList(),
                'equityCurve': curve,
                'replayCheckpoints': <dynamic>[],
              }),
            )
            as RowData;
    var cutoff = baseCutoff;
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    for (final bar in bars) {
      if (bar.time >= targetCutoff) continue;
      final end = _observationEnd(bar, observationFrame);
      if (end <= baseCutoff) continue;
      if (bar.time < cutoff ||
          end > targetCutoff ||
          end <= bar.time ||
          datasetId == null && end > now) {
        throw StateError('Choose closed candles after the saved checkpoint.');
      }
      _mark(
        detached,
        bar,
        true,
        observationFrame: observationFrame,
        batch: true,
      );
      cutoff = end;
    }
    if (cutoff != targetCutoff) {
      throw StateError('Load the display candles through the selected time.');
    }
    _trimEquityCurve(detached);
    detached['observationProjection'] = true;
    _review = detached;
    notifyListeners();
  }

  Candle _readBar(RowData row) => Candle(
    row['time'],
    (row['open'] as num).toDouble(),
    (row['high'] as num).toDouble(),
    (row['low'] as num).toDouble(),
    (row['close'] as num).toDouble(),
    (row['volume'] as num).toDouble(),
  );

  bool _mark(
    RowData s,
    Candle b,
    bool replay, {
    int? cursor,
    String? observationFrame,
    bool batch = false,
  }) {
    if (s['status'] != 'active' ||
        b.time < s['replayTime'] ||
        replay && b.time == s['replayTime'] ||
        jsonEncode(s['replayBar']) == jsonEncode(_bar(b))) {
      return false;
    }
    if (replay) _checkpoint(s, cursor);
    for (final p in List.of(s['openPositions'])) {
      final entered =
          DateTime.parse(p['openedAt']).millisecondsSinceEpoch ~/ 1000;
      if (b.time < entered || replay && b.time == entered) continue;
      final long = p['side'] == 'long';
      final ref = p['bracketBar'] ?? p['entryBar'];
      if (ref != null && b.time < ref['time'] ||
          ref == null && b.time == entered) {
        continue;
      }
      final same = ref?['time'] == b.time;
      final low = same && b.low >= ref['low'] ? b.close : b.low,
          high = same && b.high <= ref['high'] ? b.close : b.high;
      final stop = p['stopLossPrice'], target = p['takeProfitPrice'];
      // The open is known to precede both extremes on a new bar.
      if (!same && stop != null && (long ? b.open <= stop : b.open >= stop)) {
        _exit(s, p, b, p['quantity'], b.open, 'stop_loss');
      } else if (!same &&
          target != null &&
          (long ? b.open >= target : b.open <= target)) {
        _exit(s, p, b, p['quantity'], target, 'take_profit');
      } else if (stop != null && (long ? low <= stop : high >= stop)) {
        _exit(s, p, b, p['quantity'], stop, 'stop_loss');
      } else if (target != null && (long ? high >= target : low <= target)) {
        _exit(s, p, b, p['quantity'], target, 'take_profit');
      }
    }
    _triggerActions(s, b, replay);
    _update(
      s,
      b,
      notify: false,
      observationFrame: observationFrame,
      batch: batch,
    );
    return true;
  }

  void _exit(
    RowData s,
    RowData p,
    Candle b,
    num quantity,
    num price,
    String reason,
  ) {
    final entry = DateTime.parse(p['openedAt']).millisecondsSinceEpoch ~/ 1000;
    final remaining = _round(p['quantity'] - quantity);
    final gross = _pnl(p, price, quantity);
    // Charge the difference in accrued fees so partial closes cannot lose cents.
    final commission = paper.contains(s)
        ? _round(
            _fee(p['entryPrice'], p['quantity']) -
                _fee(p['entryPrice'], remaining) +
                _fee(price, quantity),
          )
        : 0.0;
    final net = _round(gross - commission);
    s['balance'] = _round(s['balance'] + net);
    s['trades'].add({
      'id': _id(),
      'positionId': p['id'],
      'side': p['side'],
      'quantity': quantity,
      'entryTime': entry,
      'entryPrice': p['entryPrice'],
      'exitTime': b.time,
      'exitPrice': price,
      'grossPnl': gross,
      'netPnl': net,
      'commission': commission,
      'durationSeconds': math.max(0, b.time - entry),
      'exitReason': reason,
      if (p['note'] != null) 'note': p['note'],
    });
    p['quantity'] = remaining;
    p['updatedAt'] = _utc(b.time);
    if (remaining <= 0) s['openPositions'].remove(p);
  }

  String? paperAccountId(Instrument market, String frame) =>
      _find(market, frame, false)?['id'];

  Candle paperQuote(Instrument market, String frame, Candle displayed) {
    final saved = _find(market, frame, false)?['replayBar'];
    if (saved is Map<String, dynamic> && saved['time'] > displayed.time) {
      return _readBar(saved);
    }
    return displayed;
  }

  RowData _check(Instrument m, String f, Candle b, bool replay) {
    if (!replay) requirePaperAccess();
    if (replay && reviewing) {
      throw StateError('Return to the latest saved bar to place an order.');
    }
    final s = _find(m, f, replay);
    if (s == null ||
        s['status'] != 'active' ||
        s['replayTime'] != b.time ||
        s['lastMarketPrice'] != b.close ||
        s['replayBar']['high'] != b.high ||
        s['replayBar']['low'] != b.low ||
        s['replayBar']['open'] != b.open ||
        s['replayBar']['volume'] != b.volume) {
      throw StateError('Chart session changed. Reopen the order.');
    }
    return s;
  }

  void _validate(
    String side,
    double quantity,
    double price,
    double? stop,
    double? target,
  ) {
    if (!price.isFinite || price <= 0) {
      throw ArgumentError('Enter a positive price');
    }
    if (!quantity.isFinite ||
        quantity <= 0 ||
        !(price * quantity * 1e8).isFinite ||
        !['long', 'short'].contains(side)) {
      throw ArgumentError('Enter a positive quantity');
    }
    final long = side == 'long';
    if (stop != null &&
        (!stop.isFinite ||
            stop <= 0 ||
            (long ? stop >= price : stop <= price))) {
      throw ArgumentError('Invalid stop price');
    }
    if (target != null &&
        (!target.isFinite ||
            target <= 0 ||
            (long ? target <= price : target >= price))) {
      throw ArgumentError('Invalid target price');
    }
  }

  void place(
    Instrument m,
    String f,
    Candle b, {
    required bool replay,
    required String side,
    required double quantity,
    bool attachBrackets = true,
    double? stop,
    double? target,
    String? note,
  }) {
    if (!replay) requirePaperAccess();
    if (attachBrackets) {
      final automatic = _brackets(m, b, side, replay);
      stop ??= automatic.stop;
      target ??= automatic.target;
    } else {
      stop = target = null;
    }
    quantity = _round(quantity);
    _validate(side, quantity, b.close, stop, target);
    if (!replay && _find(m, f, false) == null) {
      final s = _create(m, f, b, 100000, 'Paper ${m.symbol} $f');
      paper.add(s);
      _update(s, b, notify: false);
    }
    final s = _check(m, f, b, replay);
    _fill(
      s,
      b,
      side: side,
      quantity: quantity,
      attachBrackets: attachBrackets,
      stop: stop,
      target: target,
      note: note,
    );
    _update(s, b);
  }

  void _fill(
    RowData s,
    Candle b, {
    required String side,
    required double quantity,
    required bool attachBrackets,
    double? stop,
    double? target,
    String? note,
  }) {
    s['openPositions'].add(<String, dynamic>{
      'id': _id(),
      'side': side,
      'quantity': quantity,
      'entryPrice': b.close,
      'openedAt': _utc(b.time),
      'updatedAt': _utc(b.time),
      'entryBar': _range(b),
      if (attachBrackets) 'bracketBar': _range(b),
      if (stop != null) 'stopLossPrice': stop,
      if (target != null) 'takeProfitPrice': target,
      if (note != null) 'note': note,
    });
  }

  void amend(
    Instrument m,
    String f,
    Candle b, {
    required bool replay,
    required String positionId,
    double? stop,
    double? target,
  }) {
    final s = _check(m, f, b, replay);
    final p = (s['openPositions'] as List).firstWhere(
      (p) => p['id'] == positionId,
      orElse: () => throw StateError('This position is already closed.'),
    );
    _validate(
      p['side'],
      (p['quantity'] as num).toDouble(),
      b.close,
      stop,
      target,
    );
    p.addAll({
      'updatedAt': _utc(b.time),
      'bracketBar': _range(b),
      if (stop != null) 'stopLossPrice': stop,
      if (target != null) 'takeProfitPrice': target,
    });
    _update(s, b);
  }

  void close(
    Instrument m,
    String f,
    Candle b, {
    required bool replay,
    required String positionId,
    required double quantity,
  }) {
    final s = _check(m, f, b, replay);
    final p = (s['openPositions'] as List).firstWhere(
      (p) => p['id'] == positionId,
      orElse: () => throw StateError('This position is already closed.'),
    );
    if (quantity != p['quantity']) quantity = _round(quantity);
    if (!quantity.isFinite || quantity <= 0 || quantity > p['quantity']) {
      throw ArgumentError('Invalid close size');
    }
    _exit(s, p, b, quantity, b.close, 'manual');
    _update(s, b);
  }

  Future<void> order(
    BuildContext context,
    Instrument m,
    String f,
    Candle b, {
    required bool replay,
    required Candle? Function() current,
    Listenable? updates,
    VoidCallback? onDashboard,
  }) async {
    await showTerminalSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: false,
      backgroundColor: TerminalColors.panel,
      builder: (_) => _Ticket(
        book: this,
        market: m,
        frame: f,
        initial: b,
        replay: replay,
        current: current,
        updates: replay ? null : updates,
        dashboard: onDashboard,
      ),
    );
  }

  Future<void> dashboard(
    BuildContext context, {
    required VoidCallback onBackup,
    ValueChanged<RowData>? onResume,
    VoidCallback? onStart,
    ValueChanged<RowData>? onDelete,
  }) async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (ctx) => Scaffold(
          appBar: AppBar(
            title: const Text('Backtest dashboard'),
            actions: [
              IconButton(
                tooltip: 'Backup',
                onPressed: () {
                  Navigator.pop(ctx);
                  onBackup();
                },
                icon: const Icon(Icons.backup_outlined),
              ),
            ],
          ),
          body: ListenableBuilder(
            listenable: this,
            builder: (ctx, _) => ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (onStart != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: FilledButton.icon(
                      icon: const Icon(Icons.replay),
                      label: const Text('New backtest'),
                      onPressed: () {
                        Navigator.pop(ctx);
                        onStart();
                      },
                    ),
                  ),
                if (sessions.isEmpty && paper.isEmpty)
                  const Text(
                    'Start a backtest or place a paper order to see results.',
                  ),
                for (final session in [...sessions.reversed, ...paper])
                  _sessionCard(ctx, session, onResume, onDelete),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _sessionCard(
    BuildContext ctx,
    RowData session,
    ValueChanged<RowData>? onResume,
    ValueChanged<RowData>? onDelete,
  ) {
    final current = session['id'] == activeReplayId;
    final s = current && reviewing ? replayState : session;
    final manual = sessions.contains(session);
    final csv =
        (s['marketSource']?['datasetId'] as String?)?.startsWith('tvx-csv-') ==
        true;
    final legacyCsv = !csv && (s['label'] as String).startsWith('CSV / ');
    return Card(
      color: panel,
      margin: const EdgeInsets.only(bottom: 16),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: TerminalColors.line),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    s['label'],
                    style: Theme.of(ctx).textTheme.titleLarge,
                  ),
                ),
                if (manual && !legacyCsv)
                  IconButton(
                    tooltip: 'Rename session',
                    onPressed: () async {
                      final result = await backtestSettings(
                        ctx,
                        label: s['label'],
                        csv: csv,
                      );
                      if (result == null ||
                          !ctx.mounted ||
                          !sessions.contains(session)) {
                        return;
                      }
                      session['label'] = result.label;
                      session['updatedAt'] = DateTime.now()
                          .toUtc()
                          .toIso8601String();
                      notifyListeners();
                    },
                    icon: const Icon(Icons.edit_outlined),
                  ),
              ],
            ),
            Text(
              '${s['symbol']}   /   ${providerLabel('${s['dataProvider'] ?? ''}')}${csv || legacyCsv ? ' CSV' : ''}   /   ${s['timeframe']}   /   ${!manual
                  ? 'Paper'
                  : session['completed'] == true
                  ? 'Completed'
                  : current && reviewing
                  ? 'Review'
                  : current
                  ? 'In progress'
                  : s['status'] == 'active'
                  ? 'Paused'
                  : 'Closed'}',
              style: const TextStyle(color: muted),
            ),
            if (manual && s['replayTime'] != null)
              Text(
                '${_utc(s['replayTime']).substring(0, 19).replaceFirst('T', ' ')} UTC',
                style: const TextStyle(color: muted),
              ),
            if (manual)
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  if (onResume != null)
                    TextButton.icon(
                      icon: const Icon(Icons.play_arrow),
                      onPressed: () {
                        Navigator.pop(ctx);
                        onResume(session);
                      },
                      label: Text(
                        current ? 'Return to backtest' : 'Resume backtest',
                      ),
                    ),
                  TextButton.icon(
                    icon: Icon(
                      session['completed'] == true
                          ? Icons.check_circle
                          : Icons.radio_button_unchecked,
                    ),
                    onPressed: () => setSessionCompleted(
                      session['id'],
                      session['completed'] != true,
                    ),
                    label: Text(
                      session['completed'] == true
                          ? 'Mark incomplete'
                          : 'Mark complete',
                    ),
                  ),
                  TextButton.icon(
                    icon: const Icon(Icons.delete_outline),
                    onPressed: current && onDelete == null
                        ? null
                        : () async {
                            final confirmed = await showDialog<bool>(
                              context: ctx,
                              builder: (dialog) => AlertDialog(
                                title: const Text('Delete backtest session?'),
                                content: Text(
                                  'Delete "${session['label']}" and its saved trades, drawings and replay state? This cannot be undone.',
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () =>
                                        Navigator.pop(dialog, false),
                                    child: const Text('Cancel'),
                                  ),
                                  TextButton(
                                    onPressed: () =>
                                        Navigator.pop(dialog, true),
                                    child: const Text('Delete'),
                                  ),
                                ],
                              ),
                            );
                            if (confirmed != true ||
                                !ctx.mounted ||
                                !sessions.contains(session))
                              return;
                            if (onDelete != null) {
                              onDelete(session);
                            } else {
                              deleteSession(session['id']);
                            }
                          },
                    label: const Text('Delete session'),
                  ),
                ],
              ),
            const SizedBox(height: 12),
            _Performance(s),
            const Divider(),
            const Text(
              'Open positions',
              style: TextStyle(
                color: TerminalColors.muted,
                fontSize: 11,
                fontWeight: FontWeight.w600,
                letterSpacing: .8,
              ),
            ),
            const SizedBox(height: 8),
            if ((s['openPositions'] as List).isEmpty)
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Text(
                  'No open positions',
                  style: TextStyle(color: TerminalColors.muted, fontSize: 13),
                ),
              ),
            for (final p in s['openPositions'])
              Text(
                '${p['side']}  ${p['quantity']} @ ${p['entryPrice']}\nSL ${p['stopLossPrice'] ?? 'Off'}   TP ${p['takeProfitPrice'] ?? 'Off'}',
              ),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text('Trades (${s['trades'].length})'),
              children: [
                for (final t in s['trades'])
                  ListTile(
                    title: Text(
                      '${t['side']} ${t['quantity']}   ${t['netPnl'].toStringAsFixed(2)}',
                    ),
                    subtitle: Text(
                      '${t['entryPrice']} to ${t['exitPrice']}   Fees ${t['commission']}\n${t['exitReason']}  ${t['note'] ?? ''}',
                    ),
                    trailing: manual && session['status'] == 'active'
                        ? IconButton(
                            tooltip: 'Delete trade result',
                            onPressed: current && reviewing
                                ? null
                                : () async {
                                    final confirmed = await showDialog<bool>(
                                      context: ctx,
                                      builder: (dialog) => AlertDialog(
                                        title: const Text(
                                          'Delete trade result?',
                                        ),
                                        content: const Text(
                                          'This removes its profit or loss from the session. Positions stay as they are. Earlier replay review checkpoints will be cleared.',
                                        ),
                                        actions: [
                                          TextButton(
                                            onPressed: () =>
                                                Navigator.pop(dialog, false),
                                            child: const Text('Cancel'),
                                          ),
                                          TextButton(
                                            onPressed: () =>
                                                Navigator.pop(dialog, true),
                                            child: const Text('Delete'),
                                          ),
                                        ],
                                      ),
                                    );
                                    if (confirmed != true || !ctx.mounted)
                                      return;
                                    try {
                                      deleteManualTrade(session['id'], t['id']);
                                    } catch (error) {
                                      ScaffoldMessenger.of(ctx).showSnackBar(
                                        SnackBar(content: Text('$error')),
                                      );
                                    }
                                  },
                            icon: const Icon(Icons.delete_outline),
                          )
                        : null,
                  ),
              ],
            ),
            Wrap(
              children: [
                for (final notes in [false, true])
                  TextButton(
                    onPressed: () async {
                      try {
                        await saveDocument(
                          'tvx-${notes ? 'notes-' : ''}${DateTime.now().millisecondsSinceEpoch}.csv',
                          utf8.encode(
                            '\uFEFF${serializeManualSessionCsv(s, includeNotes: notes)}',
                          ),
                        );
                      } catch (e) {
                        if (ctx.mounted) {
                          ScaffoldMessenger.of(
                            ctx,
                          ).showSnackBar(SnackBar(content: Text('$e')));
                        }
                      }
                    },
                    child: Text(notes ? 'CSV with notes' : 'Export CSV'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Performance extends StatelessWidget {
  const _Performance(this.session);
  final RowData session;
  @override
  Widget build(BuildContext context) {
    final trades = session['trades'] as List;
    final won = trades.where((t) => t['netPnl'] > 0).length;
    final realized = session['balance'] - session['initialBalance'];
    num gains = 0, losses = 0, seconds = 0;
    for (final t in trades) {
      final num result = t['netPnl'];
      if (result > 0) {
        gains += result;
      } else {
        losses -= result;
      }
      seconds += t['durationSeconds'] as num;
    }
    final pnl = session['equity'] - session['initialBalance'];
    final color = pnl >= 0 ? positive : negative;
    final curve = [
      for (final point in session['equityCurve'])
        (point['equity'] as num).toDouble(),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Equity curve',
          style: TextStyle(color: muted, fontSize: 12),
        ),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            children: [
              Text(
                session['equity'].toStringAsFixed(2),
                style: const TextStyle(
                  fontSize: 27,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -.8,
                ),
              ),
              const SizedBox(width: 12),
              Text(
                '${pnl >= 0 ? '+' : ''}${pnl.toStringAsFixed(2)}',
                style: TextStyle(color: color, fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ),
        if (curve.length > 1)
          SizedBox(
            height: 88,
            width: double.infinity,
            child: RepaintBoundary(
              child: CustomPaint(painter: _EquityPlot(curve, color)),
            ),
          ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 20,
          runSpacing: 8,
          children: [
            for (final (key, value) in [
              ('Balance', session['balance'].toStringAsFixed(2)),
              (
                'Starting balance',
                session['initialBalance'].toStringAsFixed(2),
              ),
              ('Realized P&L', realized.toStringAsFixed(2)),
              (
                'Return',
                '${(realized / session['initialBalance'] * 100).toStringAsFixed(2)}%',
              ),
              (
                'Profit factor',
                losses > 0
                    ? (gains / losses).toStringAsFixed(2)
                    : gains > 0
                    ? 'Infinite'
                    : 'N/A',
              ),
              (
                'Average trade',
                trades.isEmpty
                    ? 'N/A'
                    : (realized / trades.length).toStringAsFixed(2),
              ),
              (
                'Average duration',
                trades.isEmpty
                    ? 'N/A'
                    : '${(seconds / trades.length).round()}s',
              ),
              (
                'Open P&L',
                (session['equity'] - session['balance']).toStringAsFixed(2),
              ),
              (
                'Win rate',
                trades.isEmpty
                    ? 'N/A'
                    : '${(won / trades.length * 100).toStringAsFixed(1)}%',
              ),
              (
                'Max drawdown',
                '${session['maxDrawdownPercent'].toStringAsFixed(2)}%',
              ),
            ])
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(key, style: const TextStyle(color: muted, fontSize: 11)),
                  Text(
                    value,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ],
              ),
          ],
        ),
        const SizedBox(height: 10),
      ],
    );
  }
}

class _EquityPlot extends CustomPainter {
  _EquityPlot(this.values, this.color);
  final List<double> values;
  final Color color;
  @override
  void paint(Canvas c, Size size) {
    final low = values.reduce(math.min), span = values.reduce(math.max) - low;
    final ink = Paint()..color = surface;
    for (final line in [.25, .5, .75]) {
      c.drawLine(
        Offset(0, size.height * line),
        Offset(size.width, size.height * line),
        ink,
      );
    }
    final path = Path();
    for (final (i, v) in values.indexed) {
      final x = size.width * i / (values.length - 1),
          y = span == 0
              ? size.height / 2
              : 6 + (size.height - 12) * (1 - (v - low) / span);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    c.drawPath(
      path,
      ink
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = color,
    );
    path
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    c.drawPath(
      path,
      ink
        ..style = PaintingStyle.fill
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color.withValues(alpha: .28), color.withValues(alpha: 0)],
        ).createShader(Offset.zero & size),
    );
  }

  @override
  bool shouldRepaint(_EquityPlot old) => old.values != values;
}

class _Ticket extends StatefulWidget {
  const _Ticket({
    required this.book,
    required this.market,
    required this.frame,
    required this.initial,
    required this.replay,
    required this.current,
    required this.updates,
    required this.dashboard,
  });
  final TradingBook book;
  final Instrument market;
  final String frame;
  final Candle initial;
  final bool replay;
  final VoidCallback? dashboard;
  final Candle? Function() current;
  final Listenable? updates;
  @override
  State<_Ticket> createState() => _TicketState();
}

class _TicketState extends State<_Ticket> {
  static const gain = Color(0xff089981),
      loss = Color(0xfff23645),
      blue = Color(0xff2962ff);
  static const caption = TextStyle(fontSize: 12, color: Color(0xffa4adbf));
  late final initialSize = widget.replay ? 1.0 : 2500 / widget.initial.close;
  late final fields = [
    TextEditingController(text: price(initialSize)),
    for (var i = 0; i < 3; i++) TextEditingController(),
  ];
  final distances = <int, double>{};
  bool submitting = false;
  bool attach = true;
  String? error;
  String price(num? value) => value == null
      ? 'Off'
      : value
            .toStringAsFixed(math.max(8, widget.market.decimals))
            .replaceFirst(RegExp(r'[.]?0+$'), '');
  @override
  void dispose() {
    for (final field in fields) {
      field.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final updates = widget.updates;
    return updates == null
        ? panel(widget.initial)
        : ListenableBuilder(
            listenable: updates,
            builder: (_, _) => panel(widget.current()),
          );
  }

  String quote(num? v) => v == null
      ? 'Off'
      : v
            .toStringAsFixed(widget.market.decimals)
            .replaceFirstMapped(RegExp(r'([.][0-9]*?)0+$'), (m) => m[1]!)
            .replaceFirst(RegExp(r'[.]$'), '');
  Widget panel(Candle? shown) {
    final b = shown ?? widget.initial,
        m = widget.market,
        f = widget.frame,
        replay = widget.replay,
        book = widget.book;
    final size = double.tryParse(fields.first.text) ?? 0;
    final value = size * b.close;
    double? level(int i, String side, [Candle? base]) {
      if (!attach) return null;
      if (fields[i].text.trim().isNotEmpty) {
        return double.tryParse(fields[i].text) ?? double.nan;
      }
      final distance = distances[i];
      if (distance == null) return null;
      final sign = (side == 'long') == (i == 2) ? 1 : -1;
      final close = (base ?? b).close;
      return close + sign * close * distance / 100;
    }

    void execute(String side, {RowData? position, double? closeSize}) {
      if (submitting) return;
      submitting = true;
      try {
        final latest = widget.current();
        if (latest == null || !latest.close.isFinite || latest.close <= 0) {
          throw StateError('No valid chart quote. Reopen the order.');
        }
        if (replay && (shown == null || !_sameBar(latest, shown))) {
          throw StateError('Replay bar changed. Return to the selected bar.');
        }
        final stop = level(1, side, latest), target = level(2, side, latest);
        if (!replay) {
          book.requirePaperAccess();
          book.mark(m, f, latest, replay: false);
        }
        if (position == null) {
          book.place(
            m,
            f,
            latest,
            replay: replay,
            side: side,
            quantity: double.parse(fields.first.text),
            attachBrackets: attach,
            stop: stop,
            target: target,
            note: fields[3].text.trim().isEmpty ? null : fields[3].text.trim(),
          );
        } else if (closeSize != null) {
          book.close(
            m,
            f,
            latest,
            replay: replay,
            positionId: position['id'],
            quantity: closeSize,
          );
        } else {
          if (stop == null && target == null) {
            throw ArgumentError('Set a stop or target first');
          }
          book.amend(
            m,
            f,
            latest,
            replay: replay,
            positionId: position['id'],
            stop: stop,
            target: target,
          );
        }
        Navigator.pop(context);
      } catch (e) {
        submitting = false;
        setState(() => error = tradeError(e));
      }
    }

    Widget field(int i, String label) => Expanded(
      child: TextField(
        controller: fields[i],
        style: const TextStyle(
          fontSize: 14,
          color: TerminalColors.ink,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
        decoration: InputDecoration(
          labelText: label,
          labelStyle: caption,
          floatingLabelBehavior: FloatingLabelBehavior.always,
          filled: true,
          fillColor: TerminalColors.field,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(7),
            borderSide: BorderSide.none,
          ),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 11,
          ),
          isDense: true,
          hintText: i == 0 || i == 3
              ? null
              : distances[i] == null
              ? 'Auto'
              : '${price(distances[i])}%',
        ),
        keyboardType: i == 3
            ? TextInputType.text
            : const TextInputType.numberWithOptions(decimal: true),
        onChanged: (_) => setState(() {
          distances.remove(i);
          error = null;
        }),
      ),
    );
    Widget slider(int i, String label, Color color) {
      final max = i == 0 ? initialSize * 4 : math.max(10.0, distances[i] ?? 0);
      final auto = _brackets(m, b, 'long', replay);
      final pct =
          (b.close - (i == 1 ? auto.stop : auto.target)).abs() / b.close * 100;
      final v = i == 0 ? size : distances[i] ?? pct;
      return SizedBox(
        height: 35,
        child: Row(
          children: [
            Text(label, style: caption),
            Expanded(
              child: Slider(
                key: ValueKey(label),
                activeColor: color,
                max: math.max(max, i == 0 ? 0.0 : pct),
                value: v.isFinite
                    ? v.clamp(0, math.max(max, i == 0 ? 0.0 : pct))
                    : 0,
                onChanged: (d) => setState(() {
                  error = null;
                  if (i == 0) {
                    fields[0].text = price(d);
                  } else {
                    fields[i].clear();
                    distances[i] = double.parse(d.toStringAsFixed(2));
                  }
                }),
              ),
            ),
            if (i != 0)
              Text(
                fields[i].text.isEmpty ? '${v.toStringAsFixed(2)}%' : 'Fixed',
                style: caption,
              ),
          ],
        ),
      );
    }

    Widget preview(String side) {
      final auto = _brackets(m, b, side, replay),
          stop = level(1, side) ?? auto.stop,
          target = level(2, side) ?? auto.target;
      final long = side == 'long',
          risk = (b.close - stop) * (long ? 1 : -1),
          reward = (target - b.close) * (long ? 1 : -1);
      final good =
          risk > 0 &&
          reward > 0 &&
          stop > 0 &&
          target > 0 &&
          risk.isFinite &&
          reward.isFinite;
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          children: [
            Icon(
              long ? Icons.north_east : Icons.south_east,
              size: 16,
              color: long ? gain : loss,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                good
                    ? 'SL ${quote(stop)}   TP ${quote(target)}   Risk ${(size * risk).toStringAsFixed(2)}   1:${(reward / risk).toStringAsFixed(2)}'
                    : 'Check levels for ${long ? "buy" : "sell"}',
                style: const TextStyle(fontSize: 12, color: Colors.white),
              ),
            ),
          ],
        ),
      );
    }

    Widget positionSummary(RowData position) {
      final amount = roundedPnl(_pnl(position, b.close, position['quantity']));
      return Text(
        "${position['side']}  ${price(position['quantity'])} @ ${price(position['entryPrice'])}   P&L ${amount.toStringAsFixed(2)}",
        style: caption.copyWith(
          color: switch (amount) {
            > 0 => gain,
            < 0 => loss,
            _ => caption.color,
          },
        ),
      );
    }

    final positions = book.positions(m, f, replay);
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 8, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          m.symbol,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 19,
                            color: TerminalColors.ink,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '${providerLabel(m.provider)} / $f',
                          style: caption,
                        ),
                      ],
                    ),
                  ),
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        shown == null
                            ? 'Quote paused'
                            : b.close.toStringAsFixed(m.decimals),
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                          color: shown == null ? loss : TerminalColors.ink,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
                  if (widget.dashboard != null)
                    IconButton(
                      tooltip: 'Dashboard',
                      onPressed: () {
                        Navigator.pop(context);
                        widget.dashboard!();
                      },
                      icon: const Icon(
                        Icons.account_balance_wallet_outlined,
                        size: 20,
                      ),
                    ),
                  IconButton(
                    tooltip: 'Close order ticket',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close, size: 20),
                  ),
                ],
              ),
            ),
            const Divider(),
            Flexible(
              child: SingleChildScrollView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                child: Column(
                  children: [
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        field(0, 'Quantity'),
                        const SizedBox(width: 10),
                        field(3, 'Note'),
                      ],
                    ),
                    slider(0, 'Order size', blue),
                    Wrap(
                      spacing: 10,
                      children: [
                        Text(replay ? 'Backtest' : 'Paper', style: caption),
                        const Text('Value', style: caption),
                        Text(value.toStringAsFixed(2), style: caption),
                        if (!replay) ...[
                          const Text('Fee 0.05%', style: caption),
                          Text(
                            _fee(b.close, size).toStringAsFixed(2),
                            style: caption,
                          ),
                        ],
                      ],
                    ),
                    SwitchListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        'Attach TP / SL',
                        style: TextStyle(color: Colors.white),
                      ),
                      activeTrackColor: blue,
                      value: attach,
                      onChanged: (v) => setState(() {
                        attach = v;
                        error = null;
                      }),
                    ),
                    if (attach) ...[
                      Row(
                        children: [
                          field(1, 'Stop loss'),
                          const SizedBox(width: 10),
                          field(2, 'Take profit'),
                        ],
                      ),
                      slider(1, 'Stop distance', loss),
                      slider(2, 'Target distance', gain),
                      preview('long'),
                      preview('short'),
                    ],
                    if (positions.isNotEmpty) ...[
                      const Divider(),
                      const Text(
                        'Amend applies edited levels only',
                        style: caption,
                      ),
                    ],
                    for (final pos in positions) ...[
                      positionSummary(pos),
                      Text(
                        "SL ${quote(pos['stopLossPrice'])}   TP ${quote(pos['takeProfitPrice'])}",
                        style: caption,
                      ),
                      Wrap(
                        children: [
                          for (final (name, fraction) in [
                            ('Amend', 0.0),
                            ('Close 50%', .5),
                            ('Close', 1.0),
                          ])
                            TextButton(
                              onPressed:
                                  shown == null || fraction == 0 && !attach
                                  ? null
                                  : () => execute(
                                      pos['side'],
                                      position: pos,
                                      closeSize: fraction == 0
                                          ? null
                                          : fraction * pos['quantity'],
                                    ),
                              child: Text(name),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const Divider(),
            if (error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 2),
                child: Text(
                  error!,
                  style: const TextStyle(color: loss, fontSize: 12),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (final side in ['long', 'short'])
                    Flexible(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(116, 44),
                            padding: const EdgeInsets.symmetric(horizontal: 18),
                            backgroundColor: side == 'long' ? gain : loss,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(7),
                            ),
                          ),
                          onPressed: shown == null ? null : () => execute(side),
                          child: Text(side == 'long' ? 'Buy' : 'Sell'),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
