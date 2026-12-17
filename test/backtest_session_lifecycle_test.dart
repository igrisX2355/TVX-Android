import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/markets.dart';
import 'package:tvx_pro/storage.dart';
import 'package:tvx_pro/trading.dart';

const market = Instrument('XAUUSD', 'Gold', 'Dukascopy', 'XAUUSD', 'Metal', 2);
const bar = Candle(60, 100, 110, 90, 100, 7);
void main() {
  test(
    'completion is reversible, archive resumes, delete targets one session',
    () {
      final book = TradingBook();
      final id = book.startReplay(market, '1m', bar);
      book.setSessionCompleted(id, true);
      expect(() => book.deleteSession(id), throwsStateError);
      book.finishReplay();
      book.resumeReplay(id);
      expect(book.sessions.single['completed'], true);
      expect(book.sessions.single['status'], 'active');
      book.setSessionCompleted(id, false);
      book.finishReplay(archive: false);
      final second = book.startReplay(market, '1m', bar);
      book.deleteSession(id);
      expect(book.sessions.single['id'], second);
    },
  );
  test(
    'workspace persists session candles separately and reuses their file',
    () async {
      final dir = await Directory.systemTemp.createTemp('sessions-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/workspace.json');
      final store = Workspace(file);
      final book = TradingBook();
      final id = book.startReplay(market, '1m', bar);
      final chart = <String, dynamic>{'style': 'Area'};
      final bars = [
        [60, 100, 110, 90, 100, 7],
      ];
      book.captureReplaySession(
        id,
        chartState: chart,
        nativeDrawings: [
          {'tool': 'fib', 'sessionId': id},
        ],
        replayData: {'bars': bars, 'cursor': 1},
      );
      chart['style'] = 'Candles';
      expect(book.sessions.single['chartState']['style'], 'Area');
      expect(identical(book.sessions.single['replayData']['bars'], bars), true);
      await store.write({'book': book.toWorkspaceJson()});
      final first = jsonDecode(await file.readAsString());
      final filename =
          first['book']['sessions'].single['replayData']['barsFile'];
      expect(first['book']['sessions'].single['replayData']['bars'], isNull);
      book.setSessionCompleted(id, true);
      await store.write({'book': book.toWorkspaceJson()});
      final second = jsonDecode(await file.readAsString());
      expect(
        second['book']['sessions'].single['replayData']['barsFile'],
        filename,
      );
      final loaded = await Workspace(file).read();
      expect(loaded['book']['sessions'].single['replayData']['bars'], bars);
      expect(loaded['book']['sessions'].single['completed'], true);
      book.finishReplay(archive: false);
      book.deleteSession(id);
      await store.write({'book': book.toWorkspaceJson()});
      expect(await File('${dir.path}/$filename').exists(), false);
    },
  );
}
