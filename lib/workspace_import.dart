part of 'main.dart';

class _WorkspaceIssues {
  bool repairCharts = false;
  final sections = <String>{};
  final reasons = <String>{};

  void reject(String section, String reason) {
    sections.add(section);
    reasons.add(reason);
  }

  void preserve(RowData target, Map source) {
    for (final key in {
      ...sections,
      if (sections.contains('charts')) ...['layout', 'activePane'],
      if (sections.contains('watchlists')) ...['watch', 'listName'],
    }) {
      if (source.containsKey(key)) {
        target[key] = source[key];
      } else {
        target.remove(key);
      }
    }
  }
}

bool _alertMarker(Map drawing) =>
    drawing['alert'] == true ||
    drawing['alertId'] != null ||
    drawing['cloudAlertId'] != null;

RowData _portablePane(
  RowData pane, {
  _WorkspaceIssues? issues,
  Map<String, Instrument>? available,
  String section = 'charts',
  String label = 'Chart',
}) {
  List<RowData> drawings(dynamic rows, String group) {
    final result = <RowData>[];
    if (rows == null) return result;
    if (rows is! List) {
      issues?.reject(section, '$group: invalid drawing list');
      return result;
    }
    for (final (index, row) in rows.indexed) {
      if (row is Map && _alertMarker(row)) continue;
      try {
        final data = Map<String, dynamic>.from(row as Map);
        if (issues != null) {
          final points = data['points'];
          if (points is! List ||
              points.length > 4096 ||
              data['backtestSessionId'] != null) {
            throw const FormatException();
          }
          final drawing = ChartDrawing.fromJson(data);
          if (!drawingToolCatalog.any((tool) => tool.id == drawing.tool) ||
              drawing.points.length < drawingPointCount(drawing.tool) ||
              drawing.points.any((point) => !point.price.isFinite)) {
            throw const FormatException();
          }
        }
        if (data['id'] is! String || (data['id'] as String).isEmpty) {
          data['id'] = _stableDrawingId(data);
        }
        result.add(data);
      } catch (_) {
        issues?.reject(
          section,
          '$group drawing ${index + 1}: invalid tool, points or style',
        );
      }
    }
    return result;
  }

  final saved = <String, List<RowData>>{};
  if (pane['savedDrawings'] case final Map groups) {
    for (final (index, entry) in groups.entries.indexed) {
      final group = drawings(entry.value, '$label saved group ${index + 1}');
      if (group.isNotEmpty &&
          available != null &&
          !available.containsKey(entry.key)) {
        issues?.reject(
          section,
          '$label saved group ${index + 1}: unknown symbol',
        );
        continue;
      }
      if (group.isNotEmpty) saved[entry.key as String] = group;
    }
  } else if (pane['savedDrawings'] != null) {
    issues?.reject(section, '$label: invalid saved drawings');
  }
  return {
    for (final key in const {
      ..._TerminalState._cloudPaneKeys,
      'syncId',
      'key',
      'viewport',
      'replayFrame',
      'source',
      'pine',
      'lines',
      'line',
      'sma',
    })
      if (pane.containsKey(key)) key: pane[key],
    'drawings': drawings(pane['drawings'], label),
    'savedDrawings': saved,
  };
}

typedef _DrawingGroups = Map<String, List<RowData>>;

_DrawingGroups _drawingGroups(List charts) {
  final indexed = <String, Map<String, RowData>>{};
  void collect(String key, List rows) {
    if (rows.isEmpty) return;
    final group = indexed.putIfAbsent(key, () => {});
    for (final raw in rows.cast<RowData>()) {
      var id = raw['id'] as String;
      if (group.containsKey(id) && !cloudSettingsEqual(group[id], raw)) {
        id = '$id-${_stableDrawingId(raw)}';
        while (group.containsKey(id) &&
            !cloudSettingsEqual(group[id], {...raw, 'id': id})) {
          id = '$id-2';
        }
      }
      group[id] = {...raw, 'id': id};
    }
  }

  for (final chart in charts) {
    collect(chart['key'], chart['drawings']);
    for (final entry in (chart['savedDrawings'] as Map).entries) {
      collect(entry.key, entry.value);
    }
  }
  return indexed.map((key, values) => MapEntry(key, values.values.toList()));
}

List<RowData> _packCharts(List charts, _DrawingGroups groups) {
  final remaining = {...groups};
  final packed = <RowData>[
    for (final chart in charts.take(4))
      {
        ...chart as Map,
        'drawings': remaining.remove(chart['key']) ?? <RowData>[],
        'savedDrawings': <String, List<RowData>>{},
      },
  ];
  if (packed.isNotEmpty) packed.first['savedDrawings'] = remaining;
  return packed;
}

RowData _sharedPreferences(Map chart) => {
  for (final key in {..._TerminalState._cloudPaneKeys, 'source', 'pine'})
    if (key != 'frame' && key != 'paneSizes' && chart.containsKey(key))
      key: chart[key],
};

RowData _mergeWorkspace(
  RowData local,
  RowData remote,
  RowData base, {
  required void Function() onBacktestConflict,
}) {
  RowData withoutCharts(RowData value) => {...value}..remove('charts');
  var conflict = false;
  final result = reconcileWorkspace(
    withoutCharts(local),
    withoutCharts(remote),
    withoutCharts(base),
    onBacktestConflict: () => conflict = true,
  );
  if (conflict) {
    final copies = TradingBook()..sessions.addAll((result['backtests'] as List).cast<RowData>());
    for (final row in (remote['backtests'] as List).cast<RowData>()) {
      final previous = (base['backtests'] as List? ?? const []).where((item) => item['id'] == row['id']).firstOrNull;
      if (!cloudSettingsEqual(row, previous)) copies.sessions.addAll(copies.previewSessions([row]));
    }
    result['backtests'] = copies.sessions;
    onBacktestConflict();
  }
  final here = local['charts'] as List? ?? const [];
  final there = remote['charts'] as List? ?? const [];
  final before = base['charts'] as List? ?? const [];
  final slots = <RowData>[];
  for (var index = 0; index < max(here.length, there.length); index++) {
    final left = here.elementAtOrNull(index);
    final right = there.elementAtOrNull(index);
    final prior = before.elementAtOrNull(index);
    if (left == null || right == null) {
      slots.add(left ?? right);
      continue;
    }
    final preferences = reconcileWorkspace(
      _sharedPreferences(left),
      _sharedPreferences(right),
      prior == null ? const {} : _sharedPreferences(prior),
    );
    slots.add({
      ...right as Map,
      if (left['syncId'] == right['syncId'] && left['key'] == right['key'])
        'frame': left['frame'],
      ...preferences,
    });
  }
  final mine = _drawingGroups(here);
  final theirs = _drawingGroups(there);
  final previous = _drawingGroups(before);
  final groups = <String, List<RowData>>{};
  for (final key in {...mine.keys, ...theirs.keys}) {
    final originalIds = {
      for (final row in previous[key] ?? <RowData>[]) row['id'],
    };
    final incoming = {
      for (final row in theirs[key] ?? <RowData>[]) row['id']: row,
    };
    final localRows = <RowData>[];
    for (final row in mine[key] ?? <RowData>[]) {
      final id = row['id'];
      if (!originalIds.contains(id) &&
          incoming.containsKey(id) &&
          !cloudSettingsEqual(row, incoming[id])) {
        localRows.add({...row, 'id': '$id-${_stableDrawingId(row)}'});
      } else {
        localRows.add(row);
      }
    }
    final merged = reconcileWorkspace(
      {'rows': localRows},
      {'rows': theirs[key] ?? []},
      {'rows': previous[key] ?? []},
    );
    if (merged['rows'].isNotEmpty) {
      groups[key] = List<RowData>.from(merged['rows']);
    }
  }
  if (slots.isNotEmpty) result['charts'] = _packCharts(slots, groups);
  return result;
}

extension _WorkspaceImport on _TerminalState {
  void _mirrorDrawings(_DrawingGroups groups) {
    for (final pane in _workspacePanes) {
      final local = _portablePane(pane.json());
      final rows = groups[pane.m.key] ?? <RowData>[];
      if (!cloudSettingsEqual(local['drawings'], rows)) {
        pane.drawings = [
          ...rows.map(ChartDrawing.fromJson),
          for (final drawing in pane.drawings)
            if (drawing.sessionId != null ||
                _alertMarker(drawing.original ?? {}))
              drawing,
        ];
      }
      pane.mirroredRows = rows;
      final saved = {...groups}..remove(pane.m.key);
      if (!cloudSettingsEqual(local['savedDrawings'], saved)) {
        pane.savedDrawings = saved.map(
          (key, values) =>
              MapEntry(key, values.map(ChartDrawing.fromJson).toList()),
        );
      }
    }
  }

  void _shareLocalDrawings() {
    if (panes.length < 2 || replay || panes.any((pane) => pane.offline)) return;
    final charts = [for (final pane in panes) _portablePane(pane.json())];
    final groups = _drawingGroups(charts);
    for (final (index, pane) in panes.indexed) {
      final current = charts[index]['drawings'] as List<RowData>;
      if (pane.mirroredRows != null &&
          !cloudSettingsEqual(current, pane.mirroredRows)) {
        if (current.isEmpty) {
          groups.remove(pane.m.key);
        } else {
          groups[pane.m.key] = current;
        }
      }
    }
    _mirrorDrawings(groups);
  }

  RowData _firstPullBase(RowData local, RowData remote) {
    final charts = local['charts'] as List? ?? const [];
    final initial = _Pane(
      overview.first,
      syncId: charts.isEmpty ? null : charts.first['syncId'],
    );
    final defaults = <String, dynamic>{
      'charts': [_portablePane(initial.json())],
      'layout': 'Single',
      'activePane': 0,
      'watchlists': {'Watchlist': <String>[]},
      'listName': 'Watchlist',
      'watch': <String>[],
    };
    return {
      for (final entry in defaults.entries)
        if (remote.containsKey(entry.key) &&
            cloudSettingsEqual(local[entry.key], entry.value))
          entry.key: entry.value,
    };
  }

  _Pane _nativePane(RowData raw, Map<String, Instrument> available) {
    final market = available[raw['key']];
    if (market == null || !timeframesFor(market).contains(raw['frame'])) {
      throw const FormatException('Unknown market or interval');
    }
    final pane = _Pane(market);
    _restorePaneState(pane, raw);
    return pane;
  }

  RowData _workspaceProjection(
    Map raw, {
    _WorkspaceIssues? issues,
    bool local = false,
  }) {
    final result = _cloudSettings(raw);
    final overrides = result.remove('panes') as Map? ?? const {};
    final settings = raw['settings'] is Map ? raw['settings'] as Map : raw;
    final records = settings['records'];
    if (records != null &&
        (records is! Map || records.values.any((value) => value is! String))) {
      issues?.reject('records', 'Invalid preference records');
    }
    final stars = raw['globalFavorites'] ?? settings['globalFavorites'];
    if (stars != null &&
        (stars is! Map ||
            stars.values.any(
              (value) => value is! List || value.any((item) => item is! String),
            ))) {
      issues?.reject('globalFavorites', 'Invalid starred items');
    }
    List rows(String key) {
      if (raw[key] is List) return raw[key] as List;
      if (raw.containsKey(key)) issues?.reject(key, '$key: invalid list');
      return const [];
    }

    final available = raw.containsKey('customMarkets')
        ? {for (final market in widget.app.markets) market.key: market}
        : {...catalog};
    if (raw.containsKey('customMarkets')) {
      final markets = <RowData>[];
      for (final (index, row) in rows('customMarkets').indexed) {
        final market = Instrument.fromJson(row);
        if (market == null) {
          issues?.reject(
            'customMarkets',
            'Market ${index + 1}: invalid instrument',
          );
          continue;
        }
        available[market.key] = market;
        markets.add(market.toJson());
      }
      result['customMarkets'] = markets;
    }
    final lists =
        raw['watchlists'] ??
        (raw['watch'] is List
            ? {raw['listName'] ?? 'Watchlist': raw['watch']}
            : null);
    if (lists is Map) {
      final normalized = <String, List<String>>{};
      for (final (index, entry) in lists.entries.indexed) {
        final keys = entry.value;
        if (entry.key is! String || keys is! List) {
          issues?.reject('watchlists', 'Watchlist ${index + 1}: invalid list');
          continue;
        }
        final symbols = <String>{};
        for (final key in keys) {
          final market = available[key];
          if (market == null) {
            issues?.reject(
              'watchlists',
              'Watchlist ${index + 1}: unknown symbol',
            );
          } else {
            symbols.add(primaryMarket(market, available.values).key);
          }
        }
        normalized[entry.key as String] = symbols.toList();
      }
      if (normalized.isNotEmpty) {
        final name = normalized.containsKey(raw['listName'])
            ? raw['listName']
            : normalized.keys.first;
        result['watchlists'] = normalized;
        result['listName'] = name;
        result['watch'] = normalized[name];
      }
    } else if (lists != null) {
      issues?.reject('watchlists', 'Watchlists: invalid format');
    }
    final charts = rows('charts');
    final overflow = <RowData>[];
    if (charts.isNotEmpty || overrides.isNotEmpty) {
      final ready = <RowData>[];
      final identities = <String>{};
      final count = charts.isEmpty ? panes.length : charts.length;
      for (var index = 0; index < count; index++) {
        try {
          final pane = _portablePane(
            {
              if (charts.isEmpty)
                ...panes[index].json()
              else
                ...Map<String, dynamic>.from(charts[index]),
              ...?overrides['$index'] as Map<String, dynamic>?,
            },
            issues: issues,
            available: available,
            label: 'Chart ${index + 1}',
          );
          pane['syncId'] ??= 'legacy-pane-$index';
          if (!identities.add(pane['syncId'])) {
            pane['syncId'] = 'recovered-$index-${pane['syncId']}';
            identities.add(pane['syncId']);
          }
          if (!local) _nativePane(pane, available);
          ready.add(pane);
        } catch (_) {
          issues?.reject(
            'charts',
            'Chart ${index + 1}: invalid market, interval or preferences',
          );
        }
      }
      if (ready.isNotEmpty) {
        result['charts'] = _packCharts(ready, _drawingGroups(ready));
        overflow.addAll(ready.skip(4));
        if (raw['layout'] is String) result['layout'] = raw['layout'];
        final selected = raw['activePane'] ?? raw['active'];
        if (selected is int) {
          final visible = _TerminalState.layouts[raw['layout']] ?? 1;
          result['activePane'] = selected.clamp(
            0,
            min(ready.length, visible) - 1,
          );
        }
      }
    }
    if (raw['scripts'] case final Map scripts) {
      result['scripts'] = <String, String>{
        for (final entry in scripts.entries)
          if (entry.value is String) entry.key as String: entry.value as String,
      };
      if (result['scripts'].length != scripts.length) {
        issues?.reject('scripts', 'Invalid script source');
      }
    } else if (raw.containsKey('scripts')) {
      issues?.reject('scripts', 'Invalid scripts');
    }
    if (raw['savedLayouts'] case final Map layouts) {
      final saved = <String, RowData>{};
      for (final (index, entry) in layouts.entries.indexed) {
        try {
          final layout = Map<String, dynamic>.from(entry.value as Map);
          final count = _TerminalState.layouts[layout['layout']];
          final selected = layout['active'];
          final panes = layout['panes'];
          if (count == null ||
              selected is! int ||
              selected < 0 ||
              selected >= count ||
              panes is! List ||
              panes.length < count ||
              panes.length > 4) {
            throw const FormatException();
          }
          final portable = [
            for (final pane in panes)
              _portablePane(
                Map<String, dynamic>.from(pane),
                issues: issues,
                available: available,
                section: 'savedLayouts',
                label: 'Layout ${index + 1}',
              ),
          ];
          for (final pane in portable) {
            _nativePane(pane, available);
          }
          saved[entry.key as String] = {
            'layout': layout['layout'],
            'active': selected,
            'panes': portable,
          };
        } catch (_) {
          issues?.reject('savedLayouts', 'Layout ${index + 1}: invalid chart');
        }
      }
      result['savedLayouts'] = saved;
    } else if (raw.containsKey('savedLayouts')) {
      issues?.reject('savedLayouts', 'Invalid layouts');
    }
    if (overflow.isNotEmpty) {
      final saved = result['savedLayouts'] ??= <String, RowData>{};
      for (final (index, pane) in overflow.indexed) {
        final layout = {
          'layout': 'Single',
          'active': 0,
          'panes': [pane],
        };
        final prefix = 'Recovered chart ${index + 5} · ${pane['key']}';
        var name = prefix;
        var suffix = 1;
        while (saved.containsKey(name) &&
            !cloudSettingsEqual(saved[name], layout)) {
          name = '$prefix (${++suffix})';
        }
        saved[name] = layout;
      }
      issues?.repairCharts = true;
    }
    final sessions = <RowData>[];
    for (final (index, row) in rows('backtests').indexed) {
      try {
        sessions.add(portableBacktest(Map<String, dynamic>.from(row)));
      } catch (_) {
        issues?.reject(
          'backtests',
          'Backtest ${index + 1}: invalid ledger or replay data',
        );
      }
    }
    if (raw.containsKey('backtests')) result['backtests'] = sessions;
    return result;
  }
}
