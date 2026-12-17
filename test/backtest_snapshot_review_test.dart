import 'dart:convert';
import 'dart:io';
import 'package:dart_duckdb/dart_duckdb.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/backup.dart';
import 'package:tvx_pro/chart_tools.dart';
import 'package:tvx_pro/markets.dart';
import 'package:tvx_pro/trading.dart';

const market = Instrument('XAUUSD', 'Gold', 'Dukascopy', 'xauusd', 'Metal', 2);
const bar = Candle(60, 100, 110, 90, 100, 7);

TradingBook snapshotBook() {
  final book = TradingBook();
  final id = book.startReplay(market, '1m', bar, datasetId: 'tvx-csv-original');
  final drawing = ChartDrawing('hline', [
    const ChartPoint(60, 100),
  ]).ownedBy(id);
  book.captureReplaySession(
    id,
    chartState: {
      'style': 'Area',
      'replayFrame': '30s',
      'replayView': {
        'frame': '30s',
        'until': 120,
        'before': 30,
        'exhausted': false,
        'bars': [
          [60, 100, 110, 90, 100, 7],
        ],
        'comparisons': <String, dynamic>{},
      },
      'undoDrawings': [
        [drawing.toJson()],
      ],
    },
    replayData: {
      'bars': [
        [60, 100, 110, 90, 100, 7],
      ],
      'cursor': 1,
      'offline': true,
      'csvId': 'tvx-csv-original',
    },
    nativeDrawings: [drawing.toJson()],
  );
  book.setSessionCompleted(id, true);
  return book;
}

void main() {
  test(
    'Android snapshots round trip while portable session rows remain Windows compatible',
    () async {
      final book = snapshotBook();
      addTearDown(book.dispose);
      final records = {
        'tv_ultra_chart_quick_access_v1': jsonEncode({
          'tvx': {'layout': 'Single'},
        }),
      };
      final bytes = await exportBackup(records, book.sessions);
      final result = await importBackup(bytes);
      expect(result.sessions, book.sessions);
      expect(
        result.records['tv_ultra_chart_quick_access_v1'],
        records.values.single,
      );
      final dir = await Directory.systemTemp.createTemp('snapshot-review-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File(dir.path + '/review.duckdb');
      await file.writeAsBytes(bytes);
      final database = await duckdb.open(file.path);
      final connection = await duckdb.connect(database);
      try {
        final rows = await connection.query('SELECT payload FROM sessions');
        try {
          final portable =
              jsonDecode(rows.fetchAll().single.single as String) as Map;
          expect(portable.keys, isNot(contains('completed')));
          expect(portable.keys, isNot(contains('chartState')));
          expect(portable.keys, isNot(contains('replayData')));
          expect(portable.keys, isNot(contains('nativeDrawings')));
        } finally {
          await rows.dispose();
        }
      } finally {
        await connection.dispose();
        await database.dispose();
      }
      final repeated = await importBackup(
        await exportBackup(result.records, result.sessions),
      );
      expect(repeated.sessions, book.sessions);
      expect(repeated.records.length, result.records.length);
    },
  );

  test('desktop ledger edit invalidates an older Android snapshot', () async {
    final book = snapshotBook();
    addTearDown(book.dispose);
    final dir = await Directory.systemTemp.createTemp('snapshot-stale-');
    addTearDown(() => dir.delete(recursive: true));
    final file = File(dir.path + '/review.duckdb');
    await file.writeAsBytes(await exportBackup({}, book.sessions));
    final database = await duckdb.open(file.path);
    final connection = await duckdb.connect(database);
    try {
      final rows = await connection.query('SELECT payload FROM sessions');
      late Map<String, dynamic> portable;
      try {
        portable =
            jsonDecode(rows.fetchAll().single.single as String)
                as Map<String, dynamic>;
      } finally {
        await rows.dispose();
      }
      portable['label'] = 'Edited on desktop';
      final payload = jsonEncode(portable).replaceAll("'", "''");
      await connection.execute(
        "UPDATE sessions SET payload = '" + payload + "'",
      );
    } finally {
      await connection.dispose();
      await database.dispose();
    }
    final result = await importBackup(await file.readAsBytes());
    expect(result.sessions.single['label'], 'Edited on desktop');
    expect(result.sessions.single.containsKey('replayData'), false);
    expect(result.sessions.single.containsKey('nativeDrawings'), false);
  });

  test(
    'snapshot export rejects candles that differ from the execution ledger',
    () async {
      final book = snapshotBook();
      addTearDown(book.dispose);
      book.sessions.single['replayData']['bars'][0][4] = 101;
      await expectLater(exportBackup({}, book.sessions), throwsArgumentError);
    },
  );

  test('snapshot export rejects foreign drawing owners', () async {
    final book = snapshotBook();
    addTearDown(book.dispose);
    book
            .sessions
            .single['chartState']['undoDrawings'][0][0]['backtestSessionId'] =
        'other';
    await expectLater(exportBackup({}, book.sessions), throwsArgumentError);
  });
}
