import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/storage.dart';

void main() {
  late Directory dir;
  late File file;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('session-recovery-');
    file = File(dir.path + '/workspace.json');
  });
  tearDown(() async => dir.delete(recursive: true));

  test(
    'one missing sidecar preserves ledger and other restored sessions',
    () async {
      final good = File(dir.path + '/session-bars-1-1.json');
      await good.writeAsString('[[60,1,1,1,1,1]]');
      await file.writeAsString(
        jsonEncode({
          'book': {
            'sessions': [
              {
                'id': 'lost',
                'balance': 10100,
                'trades': [
                  {'id': 'kept'},
                ],
                'replayData': {
                  'cursor': 1,
                  'barsFile': 'session-bars-1-0.json',
                },
              },
              {
                'id': 'good',
                'replayData': {
                  'cursor': 1,
                  'barsFile': 'session-bars-1-1.json',
                },
              },
            ],
          },
        }),
      );
      final restored = await Workspace(file).read();
      final sessions = restored['book']['sessions'];
      expect(sessions[0]['balance'], 10100);
      expect(sessions[0]['trades'].single['id'], 'kept');
      expect(sessions[0]['replayData']['barsFile'], isNull);
      expect(sessions[1]['replayData']['bars'].single.first, 60);
    },
  );

  test(
    'malformed sidecars and path traversal recover without reading outside cache',
    () async {
      await File(dir.path + '/session-bars-2-0.json').writeAsString('bad json');
      await File(dir.path + '/session-bars-2-1.json').writeAsString('{}');
      await file.writeAsString(
        jsonEncode({
          'book': {
            'sessions': [
              for (final name in [
                'session-bars-2-0.json',
                'session-bars-2-1.json',
                '../outside.json',
              ])
                {
                  'id': name,
                  'balance': 10000,
                  'replayData': {'cursor': 1, 'barsFile': name},
                },
            ],
          },
          'replay': {'slot': 12},
        }),
      );
      final restored = await Workspace(file).read();
      expect(restored['replay'], isNull);
      for (final session in restored['book']['sessions']) {
        expect(session['balance'], 10000);
        expect(session['replayData']['barsFile'], isNull);
        expect(session['replayData']['bars'], isNull);
      }
    },
  );

  test(
    'queued writes freeze ledger metadata and publish new candles before pointers',
    () async {
      final store = Workspace(file);
      final session = <String, dynamic>{
        'id': 'one',
        'balance': 10000,
        'replayData': {
          'cursor': 1,
          'bars': [
            [60, 1, 1, 1, 1, 1],
          ],
        },
      };
      final state = <String, dynamic>{
        'book': {
          'sessions': [session],
        },
      };
      final first = store.write(state);
      session['balance'] = 10100;
      session['replayData'] = {
        'cursor': 2,
        'bars': [
          [60, 1, 1, 1, 1, 1],
          [120, 2, 2, 2, 2, 2],
        ],
      };
      final second = store.write(state);
      session['balance'] = 99999;
      await Future.wait([first, second]);
      final restored = await Workspace(file).read();
      final saved = restored['book']['sessions'].single;
      expect(saved['balance'], 10100);
      expect(saved['replayData']['bars'], hasLength(2));
      final remaining = await dir
          .list()
          .where((entry) => entry.path.contains('session-bars-'))
          .toList();
      expect(remaining, hasLength(1));
    },
  );

  test(
    'failed candle write can be retried with the same immutable rows',
    () async {
      final nested = Directory(dir.path + '/not-yet');
      final store = Workspace(File(nested.path + '/workspace.json'));
      final state = <String, dynamic>{
        'book': {
          'sessions': [
            {
              'id': 'one',
              'replayData': {
                'cursor': 1,
                'bars': [
                  [60, 1, 1, 1, 1, 1],
                ],
              },
            },
          ],
        },
      };
      await expectLater(
        store.write(state),
        throwsA(isA<FileSystemException>()),
      );
      await nested.create();
      await store.write(state);
      final restored = await Workspace(store.file).read();
      expect(
        restored['book']['sessions'].single['replayData']['bars'],
        hasLength(1),
      );
    },
  );
}
