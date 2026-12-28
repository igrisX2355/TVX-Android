import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'markets.dart' show Candle;
import 'trading.dart' show barEnd;

import 'package:dart_duckdb/dart_duckdb.dart';
import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart' show DartSha256;

Future<Map<String, String>> mergeRecords(
  Map<String, String> local,
  Map<String, String> incoming,
) async {
  final result = {...local};
  for (final MapEntry(:key, :value) in incoming.entries) {
    if (result[key] == value) continue;
    if (!result.containsKey(key)) {
      result[key] = value;
      continue;
    }
    final digest = await Sha256().hash(utf8.encode(jsonEncode(value)));
    final suffix = digest.bytes
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    final copy = '${_recordBase(key)}:imported:$suffix';
    if (result.containsKey(copy) && result[copy] != value) {
      throw const FormatException('Conflicting backup copy');
    }
    result[copy] = value;
  }
  return result;
}

void validateSharedDrawing(Map<String, dynamic> d) {
  if (d.containsKey('backtestSessionId') ||
      (d['points'] as List).length > 4096) {
    throw const FormatException('Invalid shared drawing');
  }
  _validateDrawing(d, '');
}

List<Map<String, dynamic>> readPaperLedger(List<dynamic> rows) {
  final result = rows.cast<Map<String, dynamic>>();
  for (final row in result) {
    _validateSession(row);
    if (row['replayTime'] is! int ||
        row['lastMarketTime'] != row['replayTime'] ||
        row['replayBar']?['time'] != row['replayTime'] ||
        row['lastMarketPrice'] is! num ||
        row['lastMarketPrice'] != row['replayBar']['close'] ||
        row['marketSource'] == null ||
        row['marketSource']['provider'] != row['dataProvider']) {
      throw const FormatException('Invalid paper execution state');
    }
  }
  return result;
}

const int _maxArchiveBytes = 512 * 1024 * 1024;
const int _maxJsonBytes = 64 * 1024 * 1024;
const int _maxRecordBytes = 16 * 1024 * 1024;
const int _maxRows = 1000000;
const String _formatName = 'tv-ultra-local-data';
const String _formatVersion = '1';

const List<String> _timeframes = <String>[
  '15s',
  '30s',
  '45s',
  '1m',
  '5m',
  '15m',
  '30m',
  '45m',
  '1h',
  '2h',
  '4h',
  '1D',
  '1W',
  '1M',
];

const List<String> _marketProviders = <String>['binance', 'dukascopy', 'mt5'];

const List<String> _drawingTools = <String>[
  'trendline',
  'hline',
  'vline',
  'ray',
  'extended',
  'hray',
  'crossline',
  'channel',
  'regression',
  'fib',
  'fib_ext',
  'fib_fan',
  'fib_channel',
  'fib_time_zone',
  'fib_circle',
  'gann_box',
  'gann_fan',
  'gann_square',
  'pitchfork',
  'elliott_wave',
  'xabcd',
  'abcd',
  'cypher',
  'triangle_pattern',
  'three_drives',
  'head_shoulders',
  'long_position',
  'short_position',
  'forecast',
  'bars_pattern',
  'ghost_feed',
  'projection',
  'sector',
  'anchored_vwap',
  'anchored_vp',
  'price_range',
  'date_range',
  'rect',
  'circle',
  'triangle',
  'arrow',
  'path',
  'brush',
  'highlighter',
  'text',
  'callout',
  'measure',
];

const Set<String> _recordKeys = <String>{
  'tv_theme',
  'tv_watchlist',
  'tv_last_symbol_v1',
  'tv_last_timeframe_v1',
  'tv_ultra_drawings_v1',
  'tv_ultra_indicators_v1',
  'tv_ultra_drawing_templates_v1',
  'tv_ultra_drawing_defaults_v1',
  'tv_pine_scripts_v1',
  'tv_ultra_market_providers_v1',
  'tv_ultra_chart_appearance_v1',
  'tv_ultra_chart_layouts_v1',
  'tv_ultra_chart_quick_access_v1',
  'tv_ultra_drawing_toolbar_v1',
  'tv_ultra_keyboard_shortcuts_v1',
  'tvx_display_scale_v1',
  'tvx_starred_drawing_tools_v1',
};

const List<String> _sessionRequiredFields = <String>[
  'id',
  'symbol',
  'timeframe',
  'label',
  'initialBalance',
  'balance',
  'equity',
  'peakEquity',
  'maxDrawdown',
  'maxDrawdownPercent',
  'createdAt',
  'updatedAt',
  'status',
  'openPositions',
  'trades',
  'equityCurve',
];

const Set<String> _sessionOptionalFields = <String>{
  'startTime',
  'replayTime',
  'executionTimeframe',
  'observationFrame',
  'replayCutoff',
  'replayBar',
  'dataProvider',
  'marketSource',
  'lastMarketTime',
  'lastMarketPrice',
  'liveMarketData',
  'barsSource',
  'drawings',
  'replayCheckpoints',
  'priceActions',
};

const Map<String, List<List<String>>> _schema = <String, List<List<String>>>{
  'local_meta': <List<String>>[
    <String>['key', 'VARCHAR'],
    <String>['value', 'VARCHAR'],
  ],
  'sessions': <List<String>>[
    <String>['id', 'VARCHAR'],
    <String>['revision', 'INTEGER'],
    <String>['payload', 'VARCHAR'],
  ],
  'positions': <List<String>>[
    <String>['session_id', 'VARCHAR'],
    <String>['ordinal', 'INTEGER'],
    <String>['payload', 'VARCHAR'],
  ],
  'trades': <List<String>>[
    <String>['session_id', 'VARCHAR'],
    <String>['ordinal', 'INTEGER'],
    <String>['payload', 'VARCHAR'],
  ],
  'equity_points': <List<String>>[
    <String>['session_id', 'VARCHAR'],
    <String>['ordinal', 'INTEGER'],
    <String>['payload', 'VARCHAR'],
  ],
  'drawings': <List<String>>[
    <String>['session_id', 'VARCHAR'],
    <String>['ordinal', 'INTEGER'],
    <String>['payload', 'VARCHAR'],
  ],
  'checkpoints': <List<String>>[
    <String>['session_id', 'VARCHAR'],
    <String>['ordinal', 'INTEGER'],
    <String>['payload', 'VARCHAR'],
  ],
  'workspace_records': <List<String>>[
    <String>['key', 'VARCHAR'],
    <String>['value', 'VARCHAR'],
    <String>['revision', 'INTEGER'],
  ],
  'migrations': <List<String>>[
    <String>['id', 'VARCHAR'],
  ],
  'tombstones': <List<String>>[
    <String>['id', 'VARCHAR'],
    <String>['revision', 'INTEGER'],
  ],
  'import_receipts': <List<String>>[
    <String>['kind', 'VARCHAR'],
    <String>['source_id', 'VARCHAR'],
    <String>['content_hash', 'VARCHAR'],
    <String>['target_id', 'VARCHAR'],
  ],
};

const Map<String, String> _childTables = <String, String>{
  'openPositions': 'positions',
  'trades': 'trades',
  'equityCurve': 'equity_points',
  'drawings': 'drawings',
  'replayCheckpoints': 'checkpoints',
};

const Map<String, String> _safeSettings = <String, String>{
  'enable_external_access': 'false',
  'autoload_known_extensions': 'false',
  'autoinstall_known_extensions': 'false',
  'allow_unsigned_extensions': 'false',
  'threads': '1',
  'memory_limit': '256MB',
  'max_temp_directory_size': '0B',
};

/// The portable portion of the Windows local-data database.
class BackupData {
  final Map<String, String> records;
  final List<Map<String, dynamic>> sessions;

  const BackupData({required this.records, required this.sessions});
}

class _BackupValidationError implements Exception {
  final String message;

  const _BackupValidationError(this.message);

  @override
  String toString() => message;
}

class _PayloadBudget {
  int bytes = 0;

  void add(String value) {
    bytes += utf8.encode(value).length;
    if (bytes > _maxArchiveBytes) {
      _invalid('Decoded archive payloads exceed $_maxArchiveBytes bytes');
    }
  }
}

/// Writes a DuckDB archive compatible with the Windows local-data store.
Future<Uint8List> exportBackup(
  Map<String, String> records,
  List<Map<String, dynamic>> sessions,
) async {
  late final Map<String, String> normalizedRecords;
  late final List<Map<String, dynamic>> normalizedSessions;
  try {
    final portableRecords = Map<String, String>.from(records);
    portableRecords.removeWhere((key, value) {
      if (!key.startsWith('tv_ultra_chart_quick_access_v1:imported:'))
        return false;
      try {
        final parsed = jsonDecode(value);
        return parsed is Map && parsed.containsKey('tvxBacktestSnapshot');
      } on FormatException {
        // Leave malformed records for the existing archive validator.
        return false;
      }
    });
    normalizedSessions = sessions
        .map((session) {
          final normalized = Map<String, dynamic>.from(
            _object(session, 'session'),
          );
          final extension = <String, dynamic>{
            for (final key in _androidSessionFields)
              if (normalized.containsKey(key)) key: normalized.remove(key),
          };
          _validateSession(normalized);
          if (extension.isNotEmpty) {
            _validateAndroidSnapshot(extension, normalized);
            final envelope = jsonEncode({
              'tvxBacktestSnapshot': {
                'version': 1,
                'sessionId': normalized['id'],
                'ledgerHash': _sessionHash(normalized),
                'state': extension,
              },
            });
            portableRecords['tv_ultra_chart_quick_access_v1:imported:' +
                    _sessionHash({'snapshot': envelope})] =
                envelope;
          }
          // Freeze child lists before opening DuckDB yields to the live UI.
          return jsonDecode(jsonEncode(normalized)) as Map<String, dynamic>;
        })
        .toList(growable: false);
    normalizedRecords = _normalizeRecords(portableRecords);
    _checkUniqueSessionIds(normalizedSessions);
    _checkRowCount(normalizedSessions.length, 'sessions');
    final budget = _PayloadBudget();
    for (final session in normalizedSessions) {
      budget.add(_encodeJson(_sessionMetadata(session), 'session'));
      for (final child in _childTables.entries) {
        final values = session[child.key] as List? ?? const <Object?>[];
        for (final value in values) {
          budget.add(_encodeJson(value, '${child.key} item'));
        }
      }
    }
    _checkRowCount(normalizedRecords.length, 'workspace records');
    for (final value in normalizedRecords.values) {
      budget.add(value);
    }
  } on _BackupValidationError catch (error) {
    throw ArgumentError(error.message);
  }

  final directory = await Directory.systemTemp.createTemp('tvx-backup-');
  final file = File(
    '${directory.path}${Platform.pathSeparator}workspace.duckdb',
  );
  Database? database;
  Connection? connection;
  try {
    database = await duckdb.open(file.path, settings: _safeSettings);
    connection = await duckdb.connect(database);
    await connection.execute('BEGIN TRANSACTION');
    try {
      await _createSchema(connection);
      await _appendRows(connection, 'local_meta', <List<Object?>>[
        <Object?>['format', _formatName],
        <Object?>['version', _formatVersion],
      ]);
      await _appendRows(
        connection,
        'sessions',
        normalizedSessions
            .map(
              (session) => <Object?>[
                session['id'],
                1,
                _encodeJson(_sessionMetadata(session), 'session'),
              ],
            )
            .toList(growable: false),
      );
      for (final entry in normalizedSessions) {
        for (final child in _childTables.entries) {
          final values = entry[child.key];
          if (values is! List) {
            if (child.key == 'drawings' || child.key == 'replayCheckpoints') {
              continue;
            }
            throw StateError('Validated session child is not a list');
          }
          await _appendRows(
            connection,
            child.value,
            values
                .asMap()
                .entries
                .map(
                  (item) => <Object?>[
                    entry['id'],
                    item.key,
                    _encodeJson(item.value, '${child.key} item'),
                  ],
                )
                .toList(growable: false),
          );
        }
      }
      await _appendRows(
        connection,
        'workspace_records',
        normalizedRecords.entries
            .map((entry) => <Object?>[entry.key, entry.value, 1])
            .toList(growable: false),
      );
      await connection.execute('COMMIT');
    } catch (_) {
      await connection.execute('ROLLBACK');
      rethrow;
    }
    await connection.dispose();
    connection = null;
    await database.dispose();
    database = null;
    final bytes = await file.readAsBytes();
    if (bytes.length > _maxArchiveBytes) {
      throw StateError('DuckDB archive exceeds $_maxArchiveBytes bytes');
    }
    return Uint8List.fromList(bytes);
  } finally {
    await connection?.dispose();
    await database?.dispose();
    await directory.delete(recursive: true);
  }
}

/// Reads a Windows-compatible DuckDB archive without executing archive code.
Future<BackupData> importBackup(Uint8List bytes) async {
  if (bytes.length > _maxArchiveBytes) {
    throw const FormatException('Backup exceeds the maximum archive size');
  }
  final directory = await Directory.systemTemp.createTemp('tvx-backup-');
  final file = File(
    '${directory.path}${Platform.pathSeparator}workspace.duckdb',
  );
  Database? database;
  Connection? connection;
  try {
    await file.writeAsBytes(bytes, flush: true);
    database = await duckdb.open(
      file.path,
      settings: <String, String>{..._safeSettings, 'access_mode': 'READ_ONLY'},
    );
    connection = await duckdb.connect(database);
    await _validateCatalog(connection);
    return await _readBackup(connection);
  } on _BackupValidationError catch (error) {
    throw FormatException(error.message);
  } on FormatException {
    rethrow;
  } catch (error) {
    throw FormatException('Invalid or unsupported DuckDB backup: $error');
  } finally {
    await connection?.dispose();
    await database?.dispose();
    await directory.delete(recursive: true);
  }
}

Future<void> _createSchema(Connection connection) async {
  const statements = <String>[
    'CREATE TABLE main.local_meta ("key" VARCHAR NOT NULL, "value" VARCHAR NOT NULL, PRIMARY KEY ("key"))',
    'CREATE TABLE main.sessions (id VARCHAR NOT NULL, revision INTEGER NOT NULL, payload VARCHAR NOT NULL, PRIMARY KEY (id))',
    'CREATE TABLE main.positions (session_id VARCHAR NOT NULL, ordinal INTEGER NOT NULL, payload VARCHAR NOT NULL, PRIMARY KEY (session_id, ordinal))',
    'CREATE TABLE main.trades (session_id VARCHAR NOT NULL, ordinal INTEGER NOT NULL, payload VARCHAR NOT NULL, PRIMARY KEY (session_id, ordinal))',
    'CREATE TABLE main.equity_points (session_id VARCHAR NOT NULL, ordinal INTEGER NOT NULL, payload VARCHAR NOT NULL, PRIMARY KEY (session_id, ordinal))',
    'CREATE TABLE main.drawings (session_id VARCHAR NOT NULL, ordinal INTEGER NOT NULL, payload VARCHAR NOT NULL, PRIMARY KEY (session_id, ordinal))',
    'CREATE TABLE main.checkpoints (session_id VARCHAR NOT NULL, ordinal INTEGER NOT NULL, payload VARCHAR NOT NULL, PRIMARY KEY (session_id, ordinal))',
    'CREATE TABLE main.workspace_records ("key" VARCHAR NOT NULL, "value" VARCHAR NOT NULL, revision INTEGER NOT NULL, PRIMARY KEY ("key"))',
    'CREATE TABLE main.migrations (id VARCHAR NOT NULL, PRIMARY KEY (id))',
    'CREATE TABLE main.tombstones (id VARCHAR NOT NULL, revision INTEGER NOT NULL, PRIMARY KEY (id))',
    'CREATE TABLE main.import_receipts (kind VARCHAR NOT NULL, source_id VARCHAR NOT NULL, content_hash VARCHAR NOT NULL, target_id VARCHAR NOT NULL, PRIMARY KEY (kind, source_id, content_hash))',
  ];
  for (final statement in statements) {
    await connection.execute(statement);
  }
}

Future<void> _appendRows(
  Connection connection,
  String table,
  List<List<Object?>> rows,
) async {
  if (rows.isEmpty) return;
  Appender? appender;
  try {
    appender = await connection.append(table, 'main');
    for (final row in rows) {
      for (final value in row) {
        appender.append(value);
      }
      appender.endRow();
    }
    appender.flush();
  } finally {
    appender?.dispose();
  }
}

Future<List<List<Object?>>> _queryRows(
  Connection connection,
  String sql,
) async {
  final result = await connection.query(sql);
  try {
    return result.fetchAll();
  } finally {
    await result.dispose();
  }
}

Future<void> _forEachRow(
  Connection connection,
  String sql,
  Future<void> Function(List<Object?> row) visit,
) async {
  final result = await connection.query(sql);
  try {
    await for (final row in result.fetchAllStream()) {
      await visit(row);
    }
  } finally {
    await result.dispose();
  }
}

Future<void> _validateCatalog(Connection connection) async {
  final actualTables = <String>[];
  await _forEachRow(
    connection,
    'SELECT schema_name, table_name FROM system.main.duckdb_tables() '
    'WHERE NOT internal ORDER BY schema_name, table_name',
    (row) async {
      if (row.length != 2 || row[0] is! String || row[1] is! String) {
        _invalid('Invalid DuckDB table catalog');
      }
      if (row[0] != 'main' || !_schema.containsKey(row[1])) {
        _invalid('Unsupported database tables');
      }
      actualTables.add(row[1] as String);
    },
  );
  if (actualTables.length != _schema.length ||
      actualTables.toSet().length != _schema.length ||
      !actualTables.every(_schema.containsKey)) {
    _invalid('Unsupported database tables');
  }

  final views = await _queryRows(
    connection,
    'SELECT view_name FROM system.main.duckdb_views() WHERE NOT internal',
  );
  if (views.isNotEmpty) _invalid('Archives cannot contain views');
  final functions = await _queryRows(
    connection,
    'SELECT function_name FROM system.main.duckdb_functions() WHERE NOT internal',
  );
  if (functions.isNotEmpty) _invalid('Archives cannot contain macros');

  final columns = <String, List<List<String>>>{};
  await _forEachRow(
    connection,
    'SELECT table_name, column_name, data_type, column_index, column_default '
    'FROM system.main.duckdb_columns() WHERE NOT internal '
    'ORDER BY table_name, column_index',
    (row) async {
      if (row.length != 5 ||
          row[0] is! String ||
          row[1] is! String ||
          row[2] is! String ||
          row[4] != null) {
        _invalid('Unsupported database columns');
      }
      final table = row[0] as String;
      if (!_schema.containsKey(table)) _invalid('Unsupported database columns');
      columns.putIfAbsent(table, () => <List<String>>[]).add(<String>[
        row[1] as String,
        row[2] as String,
      ]);
    },
  );
  for (final entry in _schema.entries) {
    final actual = columns[entry.key];
    if (actual == null || !_sameNestedList(actual, entry.value)) {
      _invalid('Unsupported schema for ${entry.key}');
    }
  }

  final meta = await _queryRows(
    connection,
    'SELECT "key", "value" FROM main.local_meta ORDER BY "key"',
  );
  if (meta.length != 2 ||
      !meta.any(
        (row) => row.length == 2 && row[0] == 'format' && row[1] == _formatName,
      ) ||
      !meta.any(
        (row) =>
            row.length == 2 && row[0] == 'version' && row[1] == _formatVersion,
      )) {
    _invalid('Unsupported local database format/version');
  }
}

Future<BackupData> _readBackup(Connection connection) async {
  final budget = _PayloadBudget();
  final metadata = <String, Map<String, dynamic>>{};
  final revisions = <String, int>{};
  await _forEachRow(
    connection,
    'SELECT id, revision, payload FROM main.sessions ORDER BY id',
    (row) async {
      if (row.length != 3 ||
          row[0] is! String ||
          row[1] is! int ||
          row[2] is! String) {
        _invalid('Invalid stored session row');
      }
      final id = row[0] as String;
      final revision = row[1] as int;
      _validateText(id, 'session id', 512);
      _validateRevision(revision, 'session revision');
      final payload = row[2] as String;
      budget.add(payload);
      final value = _decodeObject(payload, 'stored session');
      if (value['id'] != id) _invalid('Stored session id mismatch');
      _validateSessionMetadata(value);
      if (metadata.containsKey(id)) _invalid('Duplicate stored session id');
      metadata[id] = value;
      revisions[id] = revision;
    },
  );

  final childRows = <String, Map<String, List<Map<String, dynamic>>>>{
    for (final table in _childTables.values)
      table: <String, List<Map<String, dynamic>>>{},
  };
  for (final child in _childTables.entries) {
    final table = child.value;
    await _forEachRow(
      connection,
      'SELECT session_id, ordinal, payload FROM main.$table '
      'ORDER BY session_id, ordinal',
      (row) async {
        if (row.length != 3 ||
            row[0] is! String ||
            row[1] is! int ||
            row[2] is! String) {
          _invalid('Invalid $table row');
        }
        final sessionId = row[0] as String;
        final ordinal = row[1] as int;
        if (!metadata.containsKey(sessionId)) {
          _invalid('Archive contains orphaned session children');
        }
        if (ordinal < 0) _invalid('Invalid child sequence');
        final values = childRows[table]!.putIfAbsent(
          sessionId,
          () => <Map<String, dynamic>>[],
        );
        if (ordinal != values.length) _invalid('Invalid child sequence');
        _checkRowCount(values.length + 1, '$table rows');
        final payload = row[2] as String;
        budget.add(payload);
        values.add(_decodeObject(payload, '$table payload'));
      },
    );
  }

  final sessions = <Map<String, dynamic>>[];
  for (final entry in metadata.entries) {
    final session = entry.value;
    for (final child in _childTables.entries) {
      final values =
          childRows[child.value]![entry.key] ?? <Map<String, dynamic>>[];
      if (child.key == 'openPositions' ||
          child.key == 'trades' ||
          child.key == 'equityCurve' ||
          session[child.key] == true ||
          values.isNotEmpty) {
        session[child.key] = values;
      } else {
        session.remove(child.key);
      }
    }
    _validateSession(session);
    sessions.add(session);
  }

  final records = <String, String>{};
  await _forEachRow(
    connection,
    'SELECT "key", "value", revision FROM main.workspace_records ORDER BY "key"',
    (row) async {
      if (row.length != 3 ||
          row[0] is! String ||
          row[1] is! String ||
          row[2] is! int) {
        _invalid('Invalid workspace record row');
      }
      final key = row[0] as String;
      final value = row[1] as String;
      _validateRevision(row[2] as int, 'workspace revision');
      _validateRecord(key, value);
      budget.add(value);
      if (records.containsKey(key)) _invalid('Duplicate workspace record');
      records[key] = value;
      _checkRowCount(records.length, 'workspace records');
    },
  );
  _checkUniqueSessionIds(sessions);
  _checkRowCount(sessions.length, 'sessions');
  _restoreAndroidSnapshots(records, sessions);
  return BackupData(records: records, sessions: sessions);
}

// Android snapshots use workspace records, preserving the Windows session schema.
// Fingerprints prevent stale snapshots attaching to a ledger changed on desktop.
Map<String, dynamic> portableBacktest(Map<String, dynamic> session) {
  final ledger = Map<String, dynamic>.from(session);
  final extension = <String, dynamic>{
    for (final key in _androidSessionFields)
      if (ledger.containsKey(key)) key: ledger.remove(key),
  };
  if (extension['chartState'] case final Map chart) {
    extension['chartState'] = Map<String, dynamic>.from(chart)
      ..remove('drawings')
      ..remove('savedDrawings')
      ..remove('lines')
      ..remove('comparisonBars')
      ..remove('replayView')
      ..remove('historyBefore')
      ..remove('historyExhausted');
    for (final key in ['undoDrawings', 'redoDrawings']) {
      if (chart[key] is List) {
        extension['chartState'][key] = [
          for (final step in chart[key])
            [for (final row in step) if (row['backtestSessionId'] == session['id']) row],
        ];
      }
    }
  }
  if (extension['replayData'] case final Map data) {
    final bars = data['bars'];
    final cursor = data['cursor'];
    final review = bars is List && cursor is int && cursor > 0 && cursor <= bars.length
        ? bars[cursor - 1]
        : null;
    extension['replayData'] = <String, dynamic>{
      'portable': true,
      for (final key in const [
        'offline', 'csvId', 'speed', 'closedOnly', 'forwardAfter',
        'dynamicClock', 'candleFrames', 'reviewCutoff',
      ])
        if (data.containsKey(key)) key: data[key],
      if (review is List && review.isNotEmpty)
        'reviewTime': review.first
      else if (data.containsKey('reviewTime'))
        'reviewTime': data['reviewTime'],
    };
  }
  _validateSession(ledger);
  _validateAndroidSnapshot(extension, ledger);
  return {...ledger, ...extension};
}

const _androidSessionFields = {
  'completed',
  'chartState',
  'nativeDrawings',
  'replayData',
};
String _sessionHash(Map<String, dynamic> session) {
  Object? canonical(Object? value) {
    if (value is List) return value.map(canonical).toList();
    if (value is Map)
      return {
        for (final key in value.keys.cast<String>().toList()..sort())
          key: canonical(value[key]),
      };
    return value;
  }

  return const DartSha256()
      .hashSync(utf8.encode(jsonEncode(canonical(session))))
      .bytes
      .map((b) => b.toRadixString(16).padLeft(2, '0'))
      .join();
}

void _restoreAndroidSnapshots(
  Map<String, String> records,
  List<Map<String, dynamic>> sessions,
) {
  final owners = {for (final session in sessions) session['id']: session};
  for (final entry in records.entries) {
    if (_recordBase(entry.key) != 'tv_ultra_chart_quick_access_v1') continue;
    final record = jsonDecode(entry.value);
    if (record is! Map || !record.containsKey('tvxBacktestSnapshot')) continue;
    final snapshot = _object(record['tvxBacktestSnapshot'], 'Android snapshot');
    if (snapshot['version'] != 1)
      _invalid('Unsupported Android snapshot version');
    final session = owners[snapshot['sessionId']];
    if (session == null) continue;
    final portable = Map<String, dynamic>.from(session)
      ..removeWhere((key, _) => _androidSessionFields.contains(key));
    if (snapshot['ledgerHash'] != _sessionHash(portable)) continue;
    final state = _object(snapshot['state'], 'Android snapshot state');
    _validateAndroidSnapshot(state, session);
    session.addAll(state);
  }
}

void _validateAndroidSnapshot(
  Map<String, dynamic> state,
  Map<String, dynamic> session,
) {
  _validateJsonValue(state, name: 'Android snapshot');
  if (state.keys.any((key) => !_androidSessionFields.contains(key)))
    _invalid('Invalid Android snapshot fields');
  if (state.containsKey('completed') && state['completed'] is! bool)
    _invalid('Invalid completion status');
  void drawing(Object? raw) {
    final value = _object(raw, 'native drawing');
    if (value['tool'] is! String ||
        value['points'] is! List ||
        (value['points'] as List).isEmpty)
      _invalid('Invalid native drawing');
    if (value['backtestSessionId'] != null &&
        value['backtestSessionId'] != session['id'])
      _invalid('Invalid native drawing owner');
    for (final point in value['points']) {
      final p = _object(point, 'drawing point');
      if (p['time'] is! int ||
          p['price'] is! num ||
          !(p['price'] as num).isFinite)
        _invalid('Invalid native drawing anchor');
    }
  }

  if (state.containsKey('nativeDrawings')) {
    if (state['nativeDrawings'] is! List) _invalid('Invalid native drawings');
    for (final row in state['nativeDrawings']) drawing(row);
  }
  if (state.containsKey('chartState')) {
    final chart = _object(state['chartState'], 'chart state');
    for (final key in ['undoDrawings', 'redoDrawings']) {
      if (!chart.containsKey(key)) continue;
      if (chart[key] is! List) _invalid('Invalid drawing history');
      for (final step in chart[key]) {
        if (step is! List) _invalid('Invalid drawing history step');
        for (final row in step) drawing(row);
      }
    }
  }
  if (state.containsKey('replayData')) {
    final replay = _object(state['replayData'], 'replay data');
    final rows = replay['bars'];
    final portable = replay['portable'] == true && !replay.containsKey('bars');
    if (!portable && (rows is! List ||
        rows.isEmpty ||
        replay['cursor'] is! int ||
        replay['cursor'] < 1 ||
        replay['cursor'] > rows.length))
      _invalid('Invalid replay snapshot');
    if (replay['offline'] is! bool ||
        replay['offline'] == true &&
            replay['csvId'] != session['marketSource']?['datasetId'])
      _invalid('Invalid replay dataset');
    if (replay.containsKey('dynamicClock') && replay['dynamicClock'] is! bool) {
      _invalid('Invalid dynamic replay clock');
    }
    if (replay.containsKey('reviewCutoff')) {
      final cutoff = replay['reviewCutoff'];
      if (cutoff is! int ||
          cutoff <= 0 ||
          session['replayCutoff'] is! num ||
          cutoff > session['replayCutoff']) {
        _invalid('Invalid replay review cutoff');
      }
    }
    if (portable) {
      if (replay.containsKey('reviewTime') && replay['reviewTime'] is! int) {
        _invalid('Invalid replay review timestamp');
      }
      if (replay.containsKey('barsFile') || replay.containsKey('reviewObservation')) {
        _invalid('Unexpected replay cache');
      }
      if (replay.containsKey('candleFrames')) {
        final frames = _object(replay['candleFrames'], 'candle frames');
        for (final entry in frames.entries) {
          if (int.tryParse(entry.key) == null) _invalid('Invalid candle timestamp');
          _choice(entry.value, 'candle frame', _timeframes);
        }
      }
      return;
    }
    if (replay.containsKey('reviewObservation')) {
      final review = _object(replay['reviewObservation'], 'review observation');
      _fields(review, const ['frame', 'bars']);
      _choice(review['frame'], 'review observation frame', _timeframes);
      final bars = review['bars'];
      if (bars is! List || bars.isEmpty)
        _invalid('Invalid review observations');
      _checkRowCount(bars.length, 'review observations');
      int? previousTime;
      for (final row in bars) {
        if (row is! List ||
            row.length != 6 ||
            row[0] is! int ||
            row.any((v) => v is! num || !v.isFinite) ||
            previousTime != null && row[0] <= previousTime ||
            row[3] <= 0 ||
            row[3] > row[1] ||
            row[3] > row[4] ||
            row[2] < row[1] ||
            row[2] < row[4] ||
            row[5] < 0 ||
            replay['reviewCutoff'] is! int ||
            row[0] >= replay['reviewCutoff']) {
          _invalid('Invalid review observation candle');
        }
        final candle = Candle(
          row[0],
          (row[1] as num).toDouble(),
          (row[2] as num).toDouble(),
          (row[3] as num).toDouble(),
          (row[4] as num).toDouble(),
          (row[5] as num).toDouble(),
        );
        if (barEnd(candle, review['frame']) > replay['reviewCutoff']) {
          _invalid('Review observation exceeds the replay cutoff');
        }
        previousTime = row[0];
      }
    }
    int? previous;
    if (replay.containsKey('candleFrames')) {
      final frames = _object(replay['candleFrames'], 'candle frames');
      final times = {
        for (final row in rows)
          if (row is List && row.isNotEmpty) '${row[0]}',
      };
      for (final entry in frames.entries) {
        if (!times.contains(entry.key))
          _invalid('Unknown candle frame timestamp');
        _choice(entry.value, 'candle frame', _timeframes);
      }
    }
    for (final row in rows) {
      if (row is! List ||
          row.length != 6 ||
          row[0] is! int ||
          row.any((v) => v is! num || !v.isFinite) ||
          previous != null && row[0] <= previous ||
          row[3] <= 0 ||
          row[3] > row[1] ||
          row[3] > row[4] ||
          row[2] < row[1] ||
          row[2] < row[4] ||
          row[5] < 0)
        _invalid('Invalid replay candle');
      previous = row[0];
    }
    final ledger = session['replayBar'];
    final matching = (rows as List)
        .where((row) => row[0] == session['replayTime'])
        .firstOrNull;
    if (ledger is! Map ||
        matching == null ||
        [
          ledger['time'],
          ledger['open'],
          ledger['high'],
          ledger['low'],
          ledger['close'],
          ledger['volume'],
        ].indexed.any((v) => v.$2 != matching[v.$1]))
      _invalid('Replay snapshot differs from ledger');
  }
}

Map<String, String> _normalizeRecords(Map<String, String> records) {
  final normalized = <String, String>{};
  for (final entry in records.entries) {
    final key = entry.key;
    final value = entry.value;
    _validateRecord(key, value);
    if (normalized.containsKey(key)) _invalid('Duplicate workspace record');
    normalized[key] = value;
    _checkRowCount(normalized.length, 'workspace records');
  }
  return Map<String, String>.fromEntries(
    normalized.entries.toList()..sort((a, b) => a.key.compareTo(b.key)),
  );
}

Map<String, dynamic> _sessionMetadata(Map<String, dynamic> session) {
  final metadata = Map<String, dynamic>.from(session);
  for (final child in _childTables.entries) {
    final values = metadata.remove(child.key);
    if ((child.key == 'drawings' || child.key == 'replayCheckpoints') &&
        values != null) {
      metadata[child.key] = true;
    }
  }
  return metadata;
}

void _validateSessionMetadata(Map<String, dynamic> session) {
  _validateSessionCore(session, requireChildren: false);
  for (final child in <String>['openPositions', 'trades', 'equityCurve']) {
    if (session.containsKey(child)) {
      _invalid('Stored session contains $child in metadata');
    }
  }
  for (final child in <String>['drawings', 'replayCheckpoints']) {
    if (session.containsKey(child) && session[child] != true) {
      _invalid('Invalid $child metadata marker');
    }
  }
}

void _validateSession(Map<String, dynamic> session) {
  _validateSessionCore(session);
  for (final child in <String>['openPositions', 'trades', 'equityCurve']) {
    _validateChildList(session[child], child, session);
  }
  for (final child in <String>['drawings', 'replayCheckpoints']) {
    if (session.containsKey(child)) {
      _validateChildList(session[child], child, session);
    }
  }
}

void _validateSessionCore(
  Map<String, dynamic> session, {
  bool requireChildren = true,
}) {
  _validateJsonValue(session, name: 'session');
  final allowed = <String>{
    ..._sessionRequiredFields,
    ..._sessionOptionalFields,
  };
  if (session.keys.any((key) => !allowed.contains(key))) {
    _invalid('Invalid session fields');
  }
  final requiredFields = requireChildren
      ? _sessionRequiredFields
      : _sessionRequiredFields.where(
          (field) => !_childTables.containsKey(field),
        );
  for (final field in requiredFields) {
    if (!session.containsKey(field)) _invalid('Session is missing $field');
  }
  final id = _text(session['id'], 'session id', 512);
  _text(session['symbol'], 'symbol', 256);
  _text(session['label'], 'label', 512);
  _choice(session['timeframe'], 'timeframe', _timeframes);
  _choice(session['status'], 'status', <String>['active', 'closed']);
  _number(
    session['initialBalance'],
    'initialBalance',
    min: 0,
    exclusiveMin: true,
  );
  for (final key in <String>['balance', 'equity', 'peakEquity']) {
    _number(session[key], key);
  }
  for (final key in <String>['maxDrawdown', 'maxDrawdownPercent']) {
    _number(session[key], key, min: 0);
  }
  _date(session['createdAt'], 'createdAt');
  _date(session['updatedAt'], 'updatedAt');
  for (final key in <String>[
    'startTime',
    'replayTime',
    'replayCutoff',
    'lastMarketTime',
    'lastMarketPrice',
  ]) {
    if (session.containsKey(key)) _number(session[key], key);
  }
  if (session.containsKey('executionTimeframe')) {
    _choice(session['executionTimeframe'], 'executionTimeframe', _timeframes);
  }
  if (session.containsKey('observationFrame')) {
    _choice(session['observationFrame'], 'observationFrame', _timeframes);
  }
  if (session.containsKey('priceActions')) {
    _validatePriceActions(session['priceActions']);
  }
  if (session.containsKey('dataProvider')) {
    _choice(session['dataProvider'], 'dataProvider', _marketProviders);
  }
  if (session.containsKey('barsSource')) {
    final source = session['barsSource'];
    if (source != null &&
        !<String>['seeded', 'live', 'ultra_hybrid'].contains(source)) {
      _invalid('Invalid barsSource');
    }
  }
  if (session.containsKey('liveMarketData') &&
      session['liveMarketData'] is! bool) {
    _invalid('Invalid liveMarketData');
  }
  if (session.containsKey('replayBar')) {
    _validateBar(session['replayBar'], full: true);
    if (session['replayTime'] != null &&
        (session['replayBar'] as Map)['time'] != session['replayTime']) {
      _invalid('replayBar time mismatch');
    }
  }
  if (session.containsKey('marketSource')) {
    _validateMarketSource(session['marketSource']);
  }
  _validateOptionalTime(session, 'replayCutoff', 'replayTime');
  _text(id, 'session id', 512);
}

void _validateChildList(
  Object? value,
  String name,
  Map<String, dynamic> session,
) {
  if (value is! List) _invalid('$name must be an array');
  _checkRowCount(value.length, name);
  final sessionId = session['id'] as String;
  final ids = <String>{};
  for (final child in value) {
    final item = _object(child, name);
    _validateJsonValue(item, name: name);
    if (name == 'openPositions') {
      _validatePosition(item);
    } else if (name == 'trades') {
      _validateTrade(item);
    } else if (name == 'equityCurve') {
      _validateEquityPoint(item);
    } else if (name == 'drawings') {
      _validateDrawing(item, sessionId);
    } else if (name == 'replayCheckpoints') {
      _validateCheckpoint(item, session);
    }
    if (name == 'openPositions' || name == 'trades' || name == 'drawings') {
      final id = item['id'] as String;
      if (!ids.add(id)) _invalid('Duplicate id in $name');
    }
  }
}

void _validatePosition(Map<String, dynamic> item) {
  _fields(
    item,
    const <String>[
      'id',
      'side',
      'quantity',
      'entryPrice',
      'openedAt',
      'updatedAt',
    ],
    const <String>[
      'stopLossPrice',
      'takeProfitPrice',
      'entryBar',
      'bracketBar',
      'note',
    ],
  );
  _text(item['id'], 'position id', 1024);
  _choice(item['side'], 'side', const <String>['long', 'short']);
  _number(item['quantity'], 'quantity', min: 0, exclusiveMin: true);
  _number(item['entryPrice'], 'entryPrice', min: 0, exclusiveMin: true);
  for (final key in const <String>['stopLossPrice', 'takeProfitPrice']) {
    if (item.containsKey(key)) {
      _number(item[key], key, min: 0, exclusiveMin: true);
    }
  }
  _date(item['openedAt'], 'openedAt');
  _date(item['updatedAt'], 'updatedAt');
  if (item.containsKey('entryBar')) _validateBar(item['entryBar'], full: false);
  if (item.containsKey('bracketBar')) {
    _validateBar(item['bracketBar'], full: false);
  }
  _optionalString(item, 'note', 1000000);
}

void _validateTrade(Map<String, dynamic> item) {
  _fields(
    item,
    const <String>[
      'id',
      'positionId',
      'side',
      'quantity',
      'entryTime',
      'entryPrice',
      'exitTime',
      'exitPrice',
      'grossPnl',
      'commission',
      'netPnl',
      'durationSeconds',
      'exitReason',
    ],
    const <String>['note', 'accountTime'],
  );
  _text(item['id'], 'trade id', 1024);
  _text(item['positionId'], 'positionId', 1024);
  _choice(item['side'], 'side', const <String>['long', 'short']);
  for (final key in const <String>[
    'entryTime',
    'exitTime',
    'grossPnl',
    'netPnl',
  ]) {
    _number(item[key], key);
  }
  for (final key in const <String>['quantity', 'entryPrice', 'exitPrice']) {
    _number(item[key], key, min: 0, exclusiveMin: true);
  }
  for (final key in const <String>['commission', 'durationSeconds']) {
    _number(item[key], key, min: 0);
  }
  if (item.containsKey('accountTime')) {
    _number(item['accountTime'], 'accountTime');
  }
  _choice(item['exitReason'], 'exitReason', const <String>[
    'manual',
    'stop_loss',
    'take_profit',
    'session_reset',
  ]);
  _optionalString(item, 'note', 1000000);
}

void _validateEquityPoint(Map<String, dynamic> item) {
  _fields(item, const <String>[
    'time',
    'balance',
    'equity',
    'drawdown',
    'drawdownPercent',
  ]);
  for (final key in item.keys) {
    _number(
      item[key],
      key,
      min: key.startsWith('drawdown') ? 0 : double.negativeInfinity,
    );
  }
}

void _validateBar(Object? value, {required bool full}) {
  final item = _object(value, 'bar');
  _fields(
    item,
    full
        ? const <String>['time', 'open', 'high', 'low', 'close', 'volume']
        : const <String>['time', 'high', 'low'],
    full ? const <String>['tickVolume', 'realVolume'] : const <String>[],
  );
  for (final entry in item.entries) {
    _number(entry.value, entry.key);
  }
  if ((item['high'] as num) < (item['low'] as num)) {
    _invalid('Bar high must be >= low');
  }
}

void _validateDrawing(Map<String, dynamic> item, String owner) {
  const numericFields = <String>[
    'lineWidth',
    'lineOpacity',
    'borderWidth',
    'borderOpacity',
    'fontSize',
    'stopPrice',
    'targetPrice',
    'riskAmountUsd',
    'accountSize',
    'lotSize',
    'riskValue',
    'leverage',
    'pointValue',
    'qtyPrecision',
    'tickSize',
    'fillOpacity',
    'zIndex',
    'paneIndex',
  ];
  const booleanFields = <String>[
    'showBorder',
    'showTrendLine',
    'showLevelLabels',
    'fibOneColor',
    'fibPercent',
    'fibLog',
    'textBold',
    'textItalic',
    'compactStats',
    'alwaysShowStats',
    'showFill',
    'extendLeft',
    'extendRight',
    'showMidline',
    'showPriceLabels',
    'showStats',
    'arrowStart',
    'arrowEnd',
    'reverseFib',
    'snap45',
  ];
  const stringFields = <String>[
    'templateId',
    'title',
    'borderColor',
    'text',
    'textColor',
    'stopColor',
    'targetColor',
    'fillColor',
    'fibLabelAlign',
    'textVerticalAlign',
  ];
  _fields(
    item,
    const <String>[
      'id',
      'tool',
      'symbol',
      'timeframe',
      'points',
      'color',
      'visible',
      'locked',
    ],
    <String>[
      'backtestSessionId',
      'templateId',
      'width',
      'style',
      'lineStyle',
      'borderStyle',
      'textAlign',
      'riskMode',
      'fibLevels',
      'fibLevelStyles',
      'pitchforkStyle',
      'visibleTimeframes',
      ...numericFields,
      ...booleanFields,
      ...stringFields,
    ],
  );
  for (final key in const <String>['id', 'symbol', 'color']) {
    _text(item[key], key, key == 'symbol' ? 256 : 1024);
  }
  if (item.containsKey('backtestSessionId') &&
      item['backtestSessionId'] != owner) {
    _invalid('Drawing belongs to another session');
  }
  _choice(item['tool'], 'drawing tool', _drawingTools);
  _choice(item['timeframe'], 'timeframe', _timeframes);
  if (item['visible'] is! bool || item['locked'] is! bool) {
    _invalid('Invalid drawing flags');
  }
  final points = item['points'];
  if (points is! List || points.isEmpty) _invalid('Drawing needs points');
  _checkRowCount(points.length, 'drawing points');
  for (final value in points) {
    final point = _object(value, 'point');
    _fields(point, const <String>['time', 'price']);
    _number(point['time'], 'time');
    _number(point['price'], 'price');
  }
  for (final key in numericFields) {
    if (item.containsKey(key)) _number(item[key], key);
  }
  for (final key in booleanFields) {
    if (item.containsKey(key) && item[key] is! bool) _invalid('Invalid $key');
  }
  for (final key in stringFields) {
    _optionalString(item, key, 1000000);
  }
  for (final key in const <String>['lineStyle', 'borderStyle']) {
    if (item.containsKey(key)) {
      _choice(item[key], key, const <String>['solid', 'dashed', 'dotted']);
    }
  }
  if (item.containsKey('textAlign')) {
    _choice(item['textAlign'], 'textAlign', const <String>[
      'left',
      'center',
      'right',
    ]);
  }
  if (item.containsKey('riskMode')) {
    _choice(item['riskMode'], 'riskMode', const <String>['amount', 'percent']);
  }
  if (item.containsKey('pitchforkStyle')) {
    _choice(item['pitchforkStyle'], 'pitchforkStyle', const <String>[
      'original',
      'schiff',
      'modified_schiff',
      'inside',
    ]);
  }
  if (item.containsKey('visibleTimeframes')) {
    final values = item['visibleTimeframes'];
    if (values is! List) _invalid('visibleTimeframes must be an array');
    for (final timeframe in values) {
      _choice(timeframe, 'timeframe', _timeframes);
    }
  }
  if (item.containsKey('fibLevelStyles')) {
    final rows = item['fibLevelStyles'];
    if (rows is! List || rows.length > 64) _invalid('Invalid Fibonacci levels');
    for (final raw in rows) {
      final level = _object(raw, 'Fibonacci level');
      _fields(level, const ['value', 'enabled', 'color']);
      _number(level['value'], 'Fibonacci value', min: -10000, max: 10000);
      _number(level['color'], 'Fibonacci color', min: 0, max: 0xffffffff);
      if (level['color'] is! int)
        _invalid('Fibonacci color must be an integer');
      if (level['enabled'] is! bool) _invalid('Invalid Fibonacci visibility');
    }
  }
  if (item.containsKey('fibLevels')) {
    final values = item['fibLevels'];
    if (values is! List) _invalid('fibLevels must be an array');
    for (final level in values) {
      _number(level, 'fibLevel');
    }
  }
}

void _validateMarketSource(Object? value) {
  final source = _object(value, 'marketSource');
  const numericFields = <String>[
    'digits',
    'point',
    'contractSize',
    'tickSize',
    'tickValue',
    'volumeMin',
    'volumeMax',
    'volumeStep',
    'calculationMode',
  ];
  _fields(
    source,
    const <String>['provider', 'exchange', 'pair', 'label'],
    <String>[
      'datasetId',
      'instrumentName',
      'instrumentKind',
      'volumeBasis',
      'priceBasis',
      'baseCurrency',
      'quoteCurrency',
      ...numericFields,
    ],
  );
  _choice(source['provider'], 'market provider', _marketProviders);
  for (final key in const <String>['exchange', 'pair', 'label']) {
    _text(source[key], key, 1024);
  }
  if (source.containsKey('datasetId')) {
    _text(source['datasetId'], 'datasetId', 256);
  }
  if (source.containsKey('instrumentName')) {
    _text(source['instrumentName'], 'instrumentName', 1024);
  }
  if (source.containsKey('instrumentKind')) {
    _choice(source['instrumentKind'], 'instrumentKind', const <String>[
      'cash',
      'cfd',
      'spot',
      'crypto',
      'futures',
    ]);
  }
  if (source.containsKey('volumeBasis')) {
    _choice(source['volumeBasis'], 'volumeBasis', const <String>[
      'tick',
      'real',
      'mixed',
    ]);
  }
  if (source.containsKey('priceBasis')) {
    _choice(source['priceBasis'], 'priceBasis', const <String>['bid', 'last']);
  }
  for (final key in const <String>['baseCurrency', 'quoteCurrency']) {
    _optionalString(source, key, 256);
  }
  for (final key in numericFields) {
    if (source.containsKey(key)) _number(source[key], key, min: 0);
  }
}

void _validateCheckpoint(
  Map<String, dynamic> item,
  Map<String, dynamic> session,
) {
  _fields(
    item,
    const <String>[
      'timeframe',
      'replayIndex',
      'replayTime',
      'balance',
      'equity',
      'peakEquity',
      'maxDrawdown',
      'maxDrawdownPercent',
      'openPositions',
      'tradesLength',
      'equityCurveLength',
    ],
    const <String>[
      'replayCutoff',
      'replayBar',
      'lastMarketTime',
      'lastMarketPrice',
      'lastEquityPoint',
      'priceActions',
      'observationFrame',
    ],
  );
  _choice(item['timeframe'], 'timeframe', _timeframes);
  if (item.containsKey('observationFrame')) {
    _choice(item['observationFrame'], 'observationFrame', _timeframes);
  }
  if (item.containsKey('priceActions')) {
    _validatePriceActions(item['priceActions']);
  }
  for (final key in const <String>[
    'replayTime',
    'balance',
    'equity',
    'peakEquity',
    'maxDrawdown',
    'maxDrawdownPercent',
  ]) {
    _number(item[key], key);
  }
  for (final key in const <String>[
    'replayIndex',
    'tradesLength',
    'equityCurveLength',
  ]) {
    final number = item[key];
    if (number is! int ||
        number < (key == 'replayIndex' ? 1 : 0) ||
        number > 9007199254740991) {
      _invalid('Invalid $key');
    }
  }
  final trades = session['trades'];
  final equityCurve = session['equityCurve'];
  if (trades is List && (item['tradesLength'] as int) > trades.length ||
      equityCurve is List &&
          (item['equityCurveLength'] as int) > equityCurve.length) {
    _invalid('Checkpoint exceeds history length');
  }
  for (final key in const <String>[
    'replayCutoff',
    'lastMarketTime',
    'lastMarketPrice',
  ]) {
    if (item.containsKey(key)) _number(item[key], key);
  }
  if (item.containsKey('replayCutoff') &&
      (item['replayCutoff'] as num) <= (item['replayTime'] as num)) {
    _invalid('Invalid replayCutoff');
  }
  if (item.containsKey('replayBar')) {
    _validateBar(item['replayBar'], full: true);
    if ((item['replayBar'] as Map)['time'] != item['replayTime']) {
      _invalid('Checkpoint replayBar time mismatch');
    }
  }
  final openPositions = item['openPositions'];
  if (openPositions is! List) _invalid('checkpoint positions must be an array');
  _checkRowCount(openPositions.length, 'checkpoint positions');
  final ids = <String>{};
  for (final value in openPositions) {
    final position = _object(value, 'position');
    _validatePosition(position);
    if (!ids.add(position['id'] as String)) {
      _invalid('Duplicate id in checkpoint positions');
    }
  }
  if (item.containsKey('lastEquityPoint')) {
    _validateEquityPoint(_object(item['lastEquityPoint'], 'equity point'));
  }
}

// Both live session state and rewind checkpoints retain scheduled orders/alerts.
// Missing lists remain valid for archives created before scheduled actions.
void _validatePriceActions(Object? value) {
  if (value is! List) _invalid('priceActions must be an array');
  _checkRowCount(value.length, 'price actions');
  final ids = <String>{};
  for (final raw in value) {
    final item = _object(raw, 'price action');
    _fields(
      item,
      const [
        'id',
        'kind',
        'side',
        'price',
        'quantity',
        'status',
        'createdAt',
        'above',
        'entryBar',
      ],
      const [
        'filledAt',
        'fillPrice',
        'triggeredAt',
        'announced',
        'cloudAlertId',
      ],
    );
    final id = _text(item['id'], 'price action id', 1024);
    if (item.containsKey('cloudAlertId')) {
      _text(item['cloudAlertId'], 'cloud alert id', 1024);
    }
    if (!ids.add(id)) _invalid('Duplicate price action id');
    _choice(item['kind'], 'price action kind', const [
      'limit',
      'stop',
      'alert',
    ]);
    _choice(item['side'], 'price action side', const ['long', 'short']);
    _choice(item['status'], 'price action status', const [
      'pending',
      'cancelled',
      'filled',
      'triggered',
    ]);
    _number(item['price'], 'price action price', min: 0, exclusiveMin: true);
    _number(
      item['quantity'],
      'price action quantity',
      min: 0,
      exclusiveMin: true,
    );
    _date(item['createdAt'], 'price action createdAt');
    if (item['above'] is! bool) _invalid('Invalid price action direction');
    _validateBar(item['entryBar'], full: false);
    final filled = item['status'] == 'filled';
    final triggered = item['status'] == 'triggered';
    if (filled && item['kind'] == 'alert' ||
        triggered && item['kind'] != 'alert' ||
        item.containsKey('filledAt') != filled ||
        item.containsKey('fillPrice') != filled ||
        item.containsKey('triggeredAt') != triggered) {
      _invalid('Invalid price action execution state');
    }
    if (filled) {
      _date(item['filledAt'], 'price action filledAt');
      _number(
        item['fillPrice'],
        'price action fillPrice',
        min: 0,
        exclusiveMin: true,
      );
    }
    if (triggered) _date(item['triggeredAt'], 'price action triggeredAt');
    if (item.containsKey('announced') &&
        (item['announced'] is! bool || !triggered)) {
      _invalid('Invalid alert announcement state');
    }
  }
}

void _validateOptionalTime(
  Map<String, dynamic> item,
  String cutoff,
  String time,
) {
  if (item.containsKey(cutoff) &&
      item.containsKey(time) &&
      (item[cutoff] as num) <= (item[time] as num)) {
    _invalid('Invalid $cutoff');
  }
}

void _fields(
  Map<String, dynamic> item,
  List<String> required, [
  List<String> optional = const <String>[],
]) {
  final allowed = <String>{...required, ...optional};
  if (item.keys.any((key) => !allowed.contains(key)) ||
      required.any((key) => !item.containsKey(key))) {
    _invalid('Invalid record fields');
  }
}

void _optionalString(Map<String, dynamic> item, String key, int maxLength) {
  if (!item.containsKey(key)) return;
  final value = item[key];
  if (value is! String || value.length > maxLength) _invalid('Invalid $key');
}

void _validateRecord(String key, String value) {
  _validateText(key, 'record key', 256);
  final base = _recordBase(key);
  if (!_recordKeys.contains(base)) _invalid('Unsupported workspace record key');
  if (utf8.encode(value).length > _maxRecordBytes) {
    _invalid('Workspace record exceeds $_maxRecordBytes bytes');
  }
  if (base == 'tv_theme') {
    _choice(value, 'theme', <String>['dark', 'light']);
    return;
  }
  if (base == 'tv_last_symbol_v1') {
    _validateText(value, 'symbol', 128);
    if (RegExp(r'[\u0000-\u001f\u007f]').hasMatch(value)) {
      _invalid('Invalid symbol');
    }
    return;
  }
  if (base == 'tv_last_timeframe_v1') {
    _choice(value, 'timeframe', _timeframes);
    return;
  }
  try {
    final parsed = jsonDecode(value);
    _validateJsonValue(parsed, name: base);
  } catch (error) {
    if (error is _BackupValidationError) rethrow;
    _invalid('$base must contain valid JSON');
  }
}

String _recordBase(String key) {
  final match = RegExp(r'^(.+):imported:([a-f0-9]{64})$').firstMatch(key);
  return match?.group(1) ?? key;
}

Map<String, dynamic> _object(Object? value, String name) {
  if (value is! Map) _invalid('$name must be an object');
  final result = <String, dynamic>{};
  for (final entry in value.entries) {
    if (entry.key is! String) _invalid('$name has a non-string property');
    result[entry.key as String] = entry.value;
  }
  return result;
}

Map<String, dynamic> _decodeObject(String value, String name) {
  try {
    return _object(jsonDecode(value), name);
  } catch (error) {
    if (error is _BackupValidationError) rethrow;
    _invalid('$name must contain valid JSON');
  }
}

String _encodeJson(Object? value, String name) {
  _validateJsonValue(value, name: name);
  try {
    final result = jsonEncode(value);
    if (utf8.encode(result).length > _maxJsonBytes) {
      _invalid('$name exceeds $_maxJsonBytes bytes');
    }
    return result;
  } catch (error) {
    if (error is _BackupValidationError) rethrow;
    _invalid('$name must be serializable JSON');
  }
}

void _validateJsonValue(Object? value, {required String name, int depth = 0}) {
  if (depth > 32) _invalid('$name JSON nesting exceeds 32 levels');
  if (value == null || value is bool) return;
  if (value is String) {
    if (value.length > _maxJsonBytes || value.contains('\u0000')) {
      _invalid('Invalid $name string');
    }
    return;
  }
  if (value is num) {
    if (!value.isFinite) _invalid('Invalid $name number');
    return;
  }
  if (value is List) {
    _checkRowCount(value.length, name);
    for (final child in value) {
      _validateJsonValue(child, name: name, depth: depth + 1);
    }
    return;
  }
  if (value is Map) {
    for (final entry in value.entries) {
      if (entry.key is! String) _invalid('$name has a non-string property');
      final key = entry.key as String;
      if (<String>['__proto__', 'prototype', 'constructor'].contains(key)) {
        _invalid('Unsafe workspace property');
      }
      _validateJsonValue(entry.value, name: name, depth: depth + 1);
    }
    return;
  }
  _invalid('$name must contain JSON values');
}

String _text(Object? value, String name, int maxLength) {
  if (value is! String) _invalid('$name must be a nonempty string');
  _validateText(value, name, maxLength);
  return value;
}

void _validateText(String value, String name, int maxLength) {
  if (value.trim().isEmpty ||
      value.length > maxLength ||
      value.contains('\u0000')) {
    _invalid('$name must be a nonempty string (maximum $maxLength characters)');
  }
}

void _number(
  Object? value,
  String name, {
  double min = double.negativeInfinity,
  double max = double.infinity,
  bool exclusiveMin = false,
}) {
  if (value is! num || !value.isFinite) _invalid('$name must be finite');
  final number = value.toDouble();
  if ((exclusiveMin ? number <= min : number < min) || number > max) {
    _invalid('$name is out of range');
  }
}

void _validateRevision(int value, String name) {
  if (value <= 0 || value > 9007199254740991) _invalid('$name is invalid');
}

void _choice(Object? value, String name, List<String> options) {
  if (value is! String || !options.contains(value)) {
    _invalid('$name is invalid');
  }
}

void _date(Object? value, String name) {
  final string = _text(value, name, 80);
  if (DateTime.tryParse(string) == null) _invalid('$name must be a valid date');
}

void _checkUniqueSessionIds(List<Map<String, dynamic>> sessions) {
  final ids = <String>{};
  for (final session in sessions) {
    final id = session['id'];
    if (id is! String || !ids.add(id)) _invalid('Duplicate session ids');
  }
}

void _checkRowCount(int count, String name) {
  if (count > _maxRows) _invalid('$name exceeds $_maxRows rows');
}

bool _sameNestedList(List<List<String>> a, List<List<String>> b) {
  if (a.length != b.length) return false;
  for (var index = 0; index < a.length; index++) {
    if (a[index].length != b[index].length ||
        a[index][0] != b[index][0] ||
        a[index][1] != b[index][1]) {
      return false;
    }
  }
  return true;
}

Never _invalid(String message) => throw _BackupValidationError(message);
