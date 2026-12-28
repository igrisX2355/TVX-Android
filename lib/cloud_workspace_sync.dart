import 'dart:async';
import 'dart:convert';

const cloudSyncMetadataKey = 'syncMetadata';

class _PendingWorkspaceSync {
  _PendingWorkspaceSync(this.generation, this.manual, this.hydrate);

  final int generation;
  bool manual;
  bool hydrate;
  final completion = Completer<void>();
}

class CloudWorkspaceSyncScheduler {
  CloudWorkspaceSyncScheduler({required this.sync, required this.canSync});

  final Future<void> Function(bool manual, bool hydrate) sync;
  final bool Function(bool manual) canSync;
  Timer? _debounce;
  Timer? _deadline;
  String? _accountId;
  int _generation = 0;
  bool _running = false;
  bool _disposed = false;
  _PendingWorkspaceSync? _pending;

  void activate(String? accountId) {
    if (_accountId == accountId) return;
    _accountId = accountId;
    _generation++;
    cancel();
    _pending?.completion.complete();
    _pending = null;
  }

  void cancel() {
    _debounce?.cancel();
    _deadline?.cancel();
    _debounce = null;
    _deadline = null;
  }

  void schedule() {
    if (_disposed || _accountId == null || !canSync(false)) return;
    if (_running) {
      _dispatch();
      return;
    }
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 500), _dispatch);
    _deadline ??= Timer(const Duration(seconds: 2), _dispatch);
  }

  void _dispatch() {
    unawaited(request().catchError((Object error) {}));
  }

  Future<void> request({bool manual = false, bool hydrate = false}) {
    if (_disposed || _accountId == null || !canSync(manual)) {
      return Future.value();
    }
    cancel();
    if (_running) {
      final pending = _pending ??= _PendingWorkspaceSync(
        _generation,
        manual,
        hydrate,
      );
      pending.manual |= manual;
      pending.hydrate |= hydrate;
      return pending.completion.future;
    }
    final request = _PendingWorkspaceSync(_generation, manual, hydrate);
    unawaited(_execute(request));
    return request.completion.future;
  }

  Future<void> _execute(_PendingWorkspaceSync request) async {
    _running = true;
    try {
      if (!_disposed &&
          request.generation == _generation &&
          canSync(request.manual)) {
        await sync(request.manual, request.hydrate);
      }
      request.completion.complete();
    } catch (error, stackTrace) {
      request.completion.completeError(error, stackTrace);
    } finally {
      _running = false;
      final pending = _pending;
      _pending = null;
      if (pending != null) unawaited(_execute(pending));
    }
  }

  void dispose() {
    _disposed = true;
    cancel();
    _pending?.completion.complete();
    _pending = null;
  }
}

bool shouldRunCloudWorkspaceSync({
  required bool manual,
  required bool autoSyncEnabled,
  required bool signedIn,
  required bool replay,
}) => signedIn && !replay && (manual || autoSyncEnabled);

class CloudWorkspaceSyncTicket {
  const CloudWorkspaceSyncTicket(
    this.accountId,
    this.generation,
    this.revision,
  );

  final String accountId;
  final int generation;
  final int revision;
}

class CloudWorkspaceSyncQueue {
  final _dirty = <String>{};
  final _revisions = <String, int>{};
  String? _accountId;
  int generation = 0;

  void activate(String? accountId) {
    if (_accountId == accountId) return;
    _accountId = accountId;
    generation++;
  }

  void restore(String accountId, bool dirty) {
    if (dirty) _dirty.add(accountId);
  }

  void discard(String accountId) {
    if (_accountId == accountId) generation++;
    _dirty.remove(accountId);
    _revisions.remove(accountId);
  }

  void markDirty(String accountId) {
    _dirty.add(accountId);
    _revisions[accountId] = (_revisions[accountId] ?? 0) + 1;
  }

  bool isDirty(String accountId) => _dirty.contains(accountId);

  CloudWorkspaceSyncTicket begin(String accountId) => CloudWorkspaceSyncTicket(
    accountId,
    generation,
    _revisions[accountId] ?? 0,
  );

  bool isCurrent(CloudWorkspaceSyncTicket ticket) =>
      ticket.accountId == _accountId && ticket.generation == generation;

  bool hasNewEdits(CloudWorkspaceSyncTicket ticket) =>
      ticket.revision != (_revisions[ticket.accountId] ?? 0);

  bool acknowledge(CloudWorkspaceSyncTicket ticket) {
    if (!isCurrent(ticket) || hasNewEdits(ticket)) return false;
    _dirty.remove(ticket.accountId);
    return true;
  }
}

Map<String, dynamic> mergeCloudWorkspaceSnapshots({
  required Map<String, dynamic> local,
  required Map<String, dynamic> cloud,
  required Map<String, dynamic> base,
  required int now,
  bool legacyCloudBaseline = false,
}) {
  final localMeta = _metadata(local[cloudSyncMetadataKey]);
  final cloudMeta = _metadata(cloud[cloudSyncMetadataKey]);
  final baseMeta = _metadata(base[cloudSyncMetadataKey]);
  final stamps = <String, int>{
    ...baseMeta['stamps'] as Map<String, int>,
    ...localMeta['stamps'] as Map<String, int>,
    ...cloudMeta['stamps'] as Map<String, int>,
  };
  final tombstones = <String, int>{
    ...baseMeta['tombstones'] as Map<String, int>,
    ...localMeta['tombstones'] as Map<String, int>,
    ...cloudMeta['tombstones'] as Map<String, int>,
  };
  final logicalNow =
      [
        ...stamps.values,
        ...tombstones.values,
      ].fold<int>(0, (maximum, value) => value > maximum ? value : maximum) +
      1;
  final merged = <String, dynamic>{...cloud};
  for (final section in const [
    'scripts',
    'records',
    'savedLayouts',
    'customMarkets',
    'globalFavorites',
    'activePane',
    'layout',
    'listName',
    'indicators',
    'book',
  ]) {
    if (legacyCloudBaseline) continue;
    final localValue = local[section];
    final cloudValue = cloud[section];
    final baseValue = base[section];
    if (_same(localValue, baseValue)) continue;
    final localStamp = logicalNow;
    final cloudStamp = cloudMeta['stamps']!['section:$section'] as int? ?? 0;
    if (!_same(cloudValue, baseValue) && cloudStamp > localStamp) continue;
    merged[section] = localValue;
    stamps['section:$section'] = localStamp;
  }

  final chartsByKey = _paneMap(cloud['charts'] as List? ?? const []);
  final localCharts = _paneMap(local['charts'] as List? ?? const []);
  final baseCharts = _paneMap(base['charts'] as List? ?? const []);
  for (final key in {...chartsByKey.keys, ...localCharts.keys}) {
    final remote = chartsByKey[key];
    final localChart = localCharts[key];
    final baseChart = baseCharts[key];
    if (legacyCloudBaseline) {
      if (remote == null && localChart != null) {
        chartsByKey[key] = localChart;
      } else if (remote != null && localChart != null) {
        final chosen = Map<String, dynamic>.from(remote);
        chosen['drawings'] = _unionRows(
          remote['drawings'] as List? ?? const [],
          localChart['drawings'] as List? ?? const [],
        );
        final saved = <String, List<dynamic>>{};
        final remoteSaved = remote['savedDrawings'] as Map? ?? const {};
        final localSaved = localChart['savedDrawings'] as Map? ?? const {};
        for (final symbol in {...remoteSaved.keys, ...localSaved.keys}) {
          saved[symbol as String] = _unionRows(
            remoteSaved[symbol] as List? ?? const [],
            localSaved[symbol] as List? ?? const [],
          );
        }
        chosen['savedDrawings'] = saved;
        chartsByKey[key] = chosen;
      }
      continue;
    }
    if (localChart == null || remote == null) {
      final token = 'chart:$key';
      if (localChart == null && baseChart != null) {
        final remoteStamp = cloudMeta['stamps']!['chart:$key'] as int? ?? 0;
        if (_same(remote, baseChart) || remoteStamp <= logicalNow) {
          tombstones[token] = logicalNow;
          chartsByKey.remove(key);
        }
      } else if (remote == null && localChart != null) {
        if (baseChart == null || !_same(localChart, baseChart)) {
          if (tombstones[token] == null || logicalNow > tombstones[token]!) {
            chartsByKey[key] = localChart;
            tombstones.remove(token);
            stamps[token] = logicalNow;
          }
        }
      }
      continue;
    }
    final remoteStamp = cloudMeta['stamps']!['chart:$key'] as int? ?? 0;
    if (!_same(localChart, baseChart) &&
        (_same(remote, baseChart) || logicalNow >= remoteStamp)) {
      final chosen = Map<String, dynamic>.from(localChart);
      chosen['drawings'] = _mergeRows(
        token: 'drawing:$key',
        local: localChart['drawings'] as List? ?? const [],
        cloud: remote['drawings'] as List? ?? const [],
        base: baseChart?['drawings'] as List? ?? const [],
        stamps: stamps,
        tombstones: tombstones,
        now: logicalNow,
      );
      chosen['savedDrawings'] = _mergeSavedDrawings(
        key,
        localChart['savedDrawings'] as Map? ?? const {},
        remote['savedDrawings'] as Map? ?? const {},
        baseChart?['savedDrawings'] as Map? ?? const {},
        stamps,
        tombstones,
        logicalNow,
      );
      chartsByKey[key] = chosen;
      stamps['chart:$key'] = logicalNow;
    } else {
      final chosen = Map<String, dynamic>.from(remote);
      chosen['drawings'] = _mergeRows(
        token: 'drawing:$key',
        local: localChart['drawings'] as List? ?? const [],
        cloud: remote['drawings'] as List? ?? const [],
        base: baseChart?['drawings'] as List? ?? const [],
        stamps: stamps,
        tombstones: tombstones,
        now: logicalNow,
      );
      chosen['savedDrawings'] = _mergeSavedDrawings(
        key,
        localChart['savedDrawings'] as Map? ?? const {},
        remote['savedDrawings'] as Map? ?? const {},
        baseChart?['savedDrawings'] as Map? ?? const {},
        stamps,
        tombstones,
        logicalNow,
      );
      chartsByKey[key] = chosen;
    }
  }
  merged['charts'] = chartsByKey.values.toList();

  merged['watchlists'] = _mergeWatchlists(
    local['watchlists'] as Map? ?? const {},
    cloud['watchlists'] as Map? ?? const {},
    base['watchlists'] as Map? ?? const {},
    stamps,
    tombstones,
    logicalNow,
    legacyCloudBaseline: legacyCloudBaseline,
  );
  final mergedLists = Map<String, List<String>>.from(
    merged['watchlists'] as Map<String, List<String>>,
  );
  final activeList = merged['listName'] is String
      ? merged['listName'] as String
      : local['listName'] is String
      ? local['listName'] as String
      : cloud['listName'] is String
      ? cloud['listName'] as String
      : 'Watchlist';
  final localWatch = (local['watch'] as List? ?? const [])
      .whereType<String>()
      .toSet();
  if (localWatch.isNotEmpty) {
    mergedLists[activeList] = {
      ...?mergedLists[activeList],
      ...localWatch,
    }.toList()..sort();
  }
  merged['listName'] = activeList;
  merged['watchlists'] = mergedLists;
  merged['watch'] = mergedLists[activeList] ?? const <String>[];
  merged[cloudSyncMetadataKey] = {
    'version': 1,
    'stamps': stamps,
    'tombstones': tombstones,
  };
  return merged;
}

Map<String, dynamic> _mergeSavedDrawings(
  String chartKey,
  Map local,
  Map cloud,
  Map base,
  Map<String, int> stamps,
  Map<String, int> tombstones,
  int now,
) => {
  for (final symbol in {...cloud.keys, ...local.keys}.whereType<String>())
    symbol: _mergeRows(
      token: 'drawing:$chartKey:$symbol',
      local: local[symbol] as List? ?? const [],
      cloud: cloud[symbol] as List? ?? const [],
      base: base[symbol] as List? ?? const [],
      stamps: stamps,
      tombstones: tombstones,
      now: now,
    ),
};

List<dynamic> _mergeRows({
  required String token,
  required List local,
  required List cloud,
  required List base,
  required Map<String, int> stamps,
  required Map<String, int> tombstones,
  required int now,
}) {
  Map<String, dynamic> keyed(List rows) => {
    for (final row in rows.whereType<Map>())
      _rowId(row): Map<String, dynamic>.from(row),
  };
  final localRows = keyed(local);
  final cloudRows = keyed(cloud);
  final baseRows = keyed(base);
  final result = <String, Map<String, dynamic>>{...cloudRows};
  for (final id in {...localRows.keys, ...cloudRows.keys, ...baseRows.keys}) {
    final itemToken = '$token:$id';
    final localRow = localRows[id];
    final cloudRow = cloudRows[id];
    final baseRow = baseRows[id];
    if (_same(localRow, baseRow)) continue;
    if (localRow == null) {
      final cloudStamp = stamps[itemToken] ?? 0;
      if (baseRow != null && (_same(cloudRow, baseRow) || cloudStamp <= now)) {
        result.remove(id);
        tombstones[itemToken] = now;
      }
      continue;
    }
    final cloudStamp = stamps[itemToken] ?? 0;
    if (_isDeleted(itemToken, tombstones) &&
        tombstones[itemToken]! >= cloudStamp) {
      if (now > tombstones[itemToken]!) {
        tombstones.remove(itemToken);
      } else {
        continue;
      }
    }
    if (cloudRow == null || _same(cloudRow, baseRow) || now >= cloudStamp) {
      result[id] = localRow;
      stamps[itemToken] = now;
      tombstones.remove(itemToken);
    }
  }
  for (final id in cloudRows.keys) {
    final itemToken = '$token:$id';
    if (_isDeleted(itemToken, tombstones)) result.remove(id);
  }
  return result.values.toList();
}

String _rowId(Map row) {
  if (row['id'] is String) return row['id'] as String;
  return 'drawing-${_stableHash(jsonEncode(row))}';
}

Map<String, Map<String, dynamic>> _paneMap(List charts) {
  final result = <String, Map<String, dynamic>>{};
  for (final chart in charts.whereType<Map>()) {
    if (chart['key'] is! String) continue;
    final identity = chart['syncId'] is String
        ? chart['syncId'] as String
        : 'legacy:${chart['key']}';
    result[identity] = Map<String, dynamic>.from(chart);
  }
  return result;
}

List<dynamic> _unionRows(List first, List second) {
  final rows = <String, dynamic>{};
  for (final row in [...first, ...second]) {
    if (row is Map) rows[_rowId(row)] = row;
  }
  return rows.values.toList();
}

String _stableHash(String value) {
  var hash = 2166136261;
  for (final byte in utf8.encode(value)) {
    hash ^= byte;
    hash = (hash * 16777619) & 0xffffffff;
  }
  return hash.toRadixString(16).padLeft(8, '0');
}

Map<String, List<String>> _mergeWatchlists(
  Map local,
  Map cloud,
  Map base,
  Map<String, int> stamps,
  Map<String, int> tombstones,
  int now, {
  bool legacyCloudBaseline = false,
}) {
  final output = <String, List<String>>{};
  for (final name in {...cloud.keys, ...local.keys}.whereType<String>()) {
    final localItems = (local[name] as List? ?? const [])
        .whereType<String>()
        .toSet();
    final cloudItems = (cloud[name] as List? ?? const [])
        .whereType<String>()
        .toSet();
    final baseItems = (base[name] as List? ?? const [])
        .whereType<String>()
        .toSet();
    final items = <String>{...cloudItems};
    if (legacyCloudBaseline) {
      items.addAll(localItems);
      output[name] = items.toList()..sort();
      continue;
    }
    for (final symbol in {...localItems, ...cloudItems, ...baseItems}) {
      final token = 'watch:$name:$symbol';
      final localHas = localItems.contains(symbol);
      final cloudHas = cloudItems.contains(symbol);
      final baseHas = baseItems.contains(symbol);
      if (localHas == baseHas) continue;
      final cloudStamp = stamps[token] ?? 0;
      if (!localHas && baseHas && cloudHas && cloudStamp <= now) {
        items.remove(symbol);
        tombstones[token] = now;
      } else if (localHas && !baseHas && !cloudHas) {
        if (tombstones[token] == null || now > tombstones[token]!) {
          items.add(symbol);
          stamps[token] = now;
          tombstones.remove(token);
        }
      } else if (localHas &&
          baseHas &&
          !cloudHas &&
          !_isDeleted(token, tombstones)) {
        items.add(symbol);
        stamps[token] = now;
      }
    }
    for (final symbol in cloudItems) {
      if (_isDeleted('watch:$name:$symbol', tombstones)) items.remove(symbol);
    }
    output[name] = items.toList()..sort();
  }
  return output;
}

bool _isDeleted(String token, Map<String, int> tombstones) =>
    tombstones.containsKey(token);

bool cloudSettingsEqual(Object? left, Object? right) {
  if (left is Map && right is Map) {
    return left.length == right.length && left.keys.every(
      (key) => right.containsKey(key) && cloudSettingsEqual(left[key], right[key]),
    );
  }
  if (left is List && right is List) {
    return left.length == right.length && left.indexed.every(
      (entry) => cloudSettingsEqual(entry.$2, right[entry.$1]),
    );
  }
  return left == right;
}

Map<String, dynamic> reconcileWorkspace(Map local, Map remote, Map base, {
  void Function()? onBacktestConflict,
}) {
  List<String> order(Iterable<String> here, Iterable<String> there, Iterable<String> before) {
    final left = here.toSet();
    final right = there.toSet();
    final original = before.toSet();
    final shared = original.intersection(left).intersection(right);
    final localReordered = !cloudSettingsEqual(
      left.where(shared.contains).toList(),
      original.where(shared.contains).toList(),
    );
    final ordered = localReordered ? {...left, ...right} : {...right, ...left};
    return ordered.where((item) => !original.contains(item) || shared.contains(item)).toList();
  }

  Object? reconcile(String field, Object? here, Object? there, Object? before) {
    if (cloudSettingsEqual(here, before)) return there;
    if (cloudSettingsEqual(there, before) || cloudSettingsEqual(here, there)) return here;
    if (field == 'tv_ultra_drawing_defaults_v1' && here is String && there is String) {
      try {
        final left = jsonDecode(here), right = jsonDecode(there);
        final prior = before is String ? jsonDecode(before) : null;
        if (left is Map && right is Map && left['tools'] is Map && right['tools'] is Map) {
          final original = prior is Map && prior['tools'] is Map ? prior['tools'] as Map : const {};
          final tools = <String,dynamic>{};
          for (final key in {...right['tools'].keys, ...left['tools'].keys}) {
            final source = cloudSettingsEqual(left['tools'][key], original[key]) ? right : left;
            if (source['tools'].containsKey(key)) tools[key] = source['tools'][key];
          }
          return jsonEncode({...right, ...left, 'tools': tools});
        }
      } on FormatException {
        return here;
      }
    }
    if (field == 'backtests' && here is List && there is List) {
      Map<String, dynamic> index(List rows) => {
        for (final row in rows) row['id'] as String: row,
      };
      final left = index(here), right = index(there);
      final prior = index(before is List ? before : const []);
      final sessions = <dynamic>[];
      for (final id in {...right.keys, ...left.keys}) {
        final localChanged = !cloudSettingsEqual(left[id], prior[id]);
        final remoteChanged = !cloudSettingsEqual(right[id], prior[id]);
        if (localChanged && remoteChanged && !cloudSettingsEqual(left[id], right[id])) {
          if (onBacktestConflict == null) {
            throw StateError('Backtest changed on both devices. Both copies were kept.');
          }
          onBacktestConflict();
        }
        final winner = localChanged ? left[id] : right[id];
        if (winner != null) sessions.add(winner);
      }
      return sessions;
    }
    if (here is Map && there is Map) {
      final original = before is Map ? before : const {};
      return <String, dynamic>{
        for (final key in {...there.keys, ...here.keys}.whereType<String>())
          if (!original.containsKey(key) || (here.containsKey(key) && there.containsKey(key)))
            key: reconcile(key, here[key], there[key], original[key]),
      };
    }
    if (here is List && there is List) {
      final original = before is List ? before : const [];
      final id = field == 'charts' ? 'syncId' : 'id';
      final items = [...here, ...there, ...original];
      if (items.every((row) => row is Map && row[id] is String)) {
        Map<String, dynamic> index(List rows) => {for (final row in rows) row[id] as String: row};
        final left = index(here), right = index(there), prior = index(original);
        final rows = reconcile(field, left, right, prior) as Map;
        return [for (final key in order(left.keys, right.keys, prior.keys)) rows[key]];
      }
      if (items.every((item) => item is String)) {
        return order(here.cast<String>(), there.cast<String>(), original.cast<String>());
      }
    }
    return here;
  }
  return Map<String, dynamic>.from(reconcile('', local, remote, base) as Map);
}

Map<String, dynamic> mergeCloudSettings({
  required Map<String, dynamic> local,
  required Map<String, dynamic> remote,
  required Map<String, dynamic> base,
}) {
  Map<String, dynamic> merge(Map local, Map remote, Map base, int depth) {
    final result = <String, dynamic>{};
    for (final key in {...remote.keys, ...local.keys}.whereType<String>()) {
      final before = base[key], here = local[key], there = remote[key];
      if (here is Map && there is Map &&
          (depth == 0 || (depth == 1 && int.tryParse(key) != null))) {
        result[key] = merge(here, there, before is Map ? before : const {}, depth + 1);
      } else if (!remote.containsKey(key) && !base.containsKey(key)) {
        result[key] = here;
      } else if (!local.containsKey(key) && depth <= 1 && !base.containsKey(key)) {
        result[key] = there;
      } else if (cloudSettingsEqual(here, before)) {
        if (remote.containsKey(key)) result[key] = there;
      } else if (local.containsKey(key)) {
        result[key] = here;
      }
    }
    return result;
  }

  if (remote.isEmpty) return local;
  return merge(local, remote, base, 0);
}

bool _same(Object? left, Object? right) =>
    jsonEncode(left) == jsonEncode(right);

Map<String, dynamic> _metadata(Object? value) {
  if (value is! Map)
    return {'stamps': <String, int>{}, 'tombstones': <String, int>{}};
  Map<String, int> ints(Object? raw) => {
    for (final entry in (raw as Map? ?? const {}).entries)
      if (entry.key is String && entry.value is int)
        entry.key as String: entry.value as int,
  };
  return {
    'stamps': ints(value['stamps']),
    'tombstones': ints(value['tombstones']),
  };
}
