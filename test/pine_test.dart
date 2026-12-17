import 'dart:convert';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/markets.dart';
import 'package:tvx_pro/pine.dart';

const bars = [Candle(60, 1, 2, 0, 2, 7), Candle(120, 2, 3, 1, 3, 8)];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('tvx/pine');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const success = '{"plots":{"Mean":[null,2.5],"Price":[2,3]}}';

  test(
    'Pine history limit defaults to 500 and accepts saved custom limits',
    () {
      expect(defaultPineBarLimit, 500);
      expect(readPineBarLimit(1000), 1000);
      expect(readPineBarLimit(5000), 5000);
      expect(readPineBarLimit(0), 500);
      expect(readPineBarLimit(40001), 500);
    },
  );

  test(
    'Pine runs only the requested trailing bars and aligns older gaps',
    () async {
      final longBars = [
        for (var i = 1; i <= 10; i++) Candle(i * 60, 1, 2, 0, i.toDouble(), 1),
      ];
      messenger.setMockMethodCallHandler(channel, (call) async {
        final payload = jsonDecode(call.arguments as String) as Map;
        final sent = payload['bars'] as List;
        expect(sent, hasLength(5));
        expect(sent.first.first, 6 * 60);
        return jsonEncode({
          'plots': {
            'Close': [6, 7, 8, 9, 10],
          },
        });
      });
      final result = await runPine(defaultPine, longBars, barLimit: 5);
      expect(result['Close'], [null, null, null, null, null, 6, 7, 8, 9, 10]);
    },
  );

  test('Pine series preserves plot styles and point metadata', () {
    final series = PineSeries(
      [2, 3],
      'Styled',
      {
        'color': '#ff0000',
        'colors': ['#ff0000', '#00ff00'],
        'markers': ['up', 'down'],
        'style': 'columns',
        'overlay': false,
        'lineWidth': 3,
        'histBase': 1,
      },
    );
    expect(series, [2, 3]);
    expect(series.colorAt(1), const Color(0xff00ff00));
    expect(series.markerAt(1), 'down');
    expect(series.overlay, false);
    expect(series.style, 'columns');
    expect(series.histBase, 1);
    expect(series.lineWidth, 3);
  });

  test('heavy Pine runs serialize and coalesce waiting live updates', () async {
    final runner = PineWorkQueue();
    final first = Completer<void>();
    final finished = Completer<void>();
    final seen = <int>[];
    runner.schedule(() async {
      seen.add(1);
      await first.future;
    });
    runner.schedule(() async {
      seen.add(2);
    });
    runner.schedule(() async {
      seen.add(3);
      finished.complete();
    });
    expect(seen, [1]);
    first.complete();
    await finished.future;
    expect(seen, [1, 3]);
  });
  test(
    'sends only the requested bars and preserves gaps and numeric types',
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'run');
        expect(jsonDecode(call.arguments as String), {
          'source': defaultPine,
          'bars': [
            [60, 1, 2, 0, 2, 7],
            [120, 2, 3, 1, 3, 8],
          ],
        });
        return success;
      });
      final result = await runPine(defaultPine, bars);
      expect(result, {
        'Mean': [null, 2.5],
        'Price': [2, 3],
      });
      expect(result['Price']!.first, isA<double>());
    },
  );

  test(
    'rejects empty, unordered and oversized inputs before dispatch',
    () async {
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => fail('Unexpected run'),
      );
      await expectLater(runPine(defaultPine, []), throwsFormatException);
      await expectLater(
        runPine(defaultPine, bars.reversed.toList()),
        throwsFormatException,
      );
      await expectLater(runPine('a' * 128001, bars), throwsFormatException);
    },
  );

  test('invalid series cannot reach the painter', () async {
    for (final reply in [
      '{}',
      '{"plots":{}}',
      '{"plots":{"x":[0]}}',
      '{"plots":{"x":[true,null]}}',
      '{"plots":{"x":[1e999,2]}}',
    ]) {
      messenger.setMockMethodCallHandler(channel, (_) async => reply);
      await expectLater(runPine(defaultPine, bars), throwsFormatException);
    }
  });

  test(
    'preserves colors and pane placement on list-compatible plots',
    () async {
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => jsonEncode({
          'title': 'Oscillator',
          'plots': {
            'x': [1, 2],
          },
          'styles': {
            'x': {
              'style': 'columns',
              'overlay': false,
              'colors': ['#ff000080', '#00ff00'],
              'lineWidth': 3,
            },
          },
        }),
      );
      final series = (await runPine(defaultPine, bars))['x']! as PineSeries;
      expect(series, [1, 2]);
      expect(series.title, 'Oscillator');
      expect(series.overlay, false);
      expect(series.colorAt(0), const Color(0x80ff0000));
      expect(series.colorAt(1), const Color(0xff00ff00));
      expect(series.lineWidth, 3);
    },
  );

  Future<BuildContext> host(WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: SizedBox())),
    );
    return tester.element(find.byType(Scaffold));
  }

  testWidgets(
    'editor keeps a rejected draft, validates and applies corrected source',
    (tester) async {
      const corrected = '//@version=6\nindicator("Mean")\nplot(close)';
      messenger.setMockMethodCallHandler(
        channel,
        (call) async =>
            jsonDecode(call.arguments as String)['source'] == corrected
            ? success
            : '{"error":"Invalid plot"}',
      );
      final result = editPine(await host(tester), defaultPine, bars);
      await tester.pumpAndSettle();
      expect(find.text(defaultPine), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('pine-source-code')),
        'bad',
      );
      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Invalid plot'), findsOneWidget);
      expect(find.text('bad'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('pine-source-code')),
        corrected,
      );
      await tester.tap(find.text('Validate'));
      await tester.pumpAndSettle();
      expect(find.textContaining('2 plots'), findsOneWidget);
      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();
      expect(await result, corrected);
    },
  );

  testWidgets('editor saves custom Pine bar limit on validation', (
    tester,
  ) async {
    var savedLimit = 500;
    messenger.setMockMethodCallHandler(channel, (call) async => success);
    final result = editPine(
      await host(tester),
      defaultPine,
      bars,
      onBarLimitChanged: (value) => savedLimit = value,
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('pine-bar-limit')),
      '5000',
    );
    await tester.tap(find.text('Validate'));
    await tester.pumpAndSettle();
    expect(savedLimit, 5000);
    await tester.tap(find.byTooltip('Cancel'));
    await tester.pumpAndSettle();
    expect(await result, isNull);
  });

  testWidgets('cancel on a narrow screen returns null', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 480));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final result = editPine(await host(tester), defaultPine, bars);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Cancel'));
    await tester.pumpAndSettle();
    expect(await result, isNull);
  });

  testWidgets('Pine chart inputs edit numeric, source and boolean fields', (
    tester,
  ) async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(jsonDecode(call.arguments as String)['action'], 'compile');
      return jsonEncode({
        'inputs': [
          {
            'id': 'in_0',
            'varId': 'length',
            'type': 'int',
            'title': 'Length',
            'defval': 20,
            'minval': 1,
            'group': 'Calculation',
          },
          {
            'id': 'in_1',
            'varId': 'source',
            'type': 'source',
            'title': 'Source',
            'defval': 'close',
            'options': ['open', 'high', 'low', 'close'],
            'group': 'Calculation',
          },
          {
            'id': 'in_2',
            'varId': 'visible',
            'type': 'bool',
            'title': 'Visible',
            'defval': false,
          },
        ],
      });
    });
    const source =
        '//@version=6\nindicator("Example")\nlength = input.int(20, "Length")\nplot(close)';
    final result = editPineInputs(await host(tester), source);
    await tester.pumpAndSettle();
    expect(find.text('Calculation'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).first, '5');
    await tester.tap(find.byType(DropdownButtonFormField<dynamic>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('high').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Visible'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Update'));
    await tester.pumpAndSettle();
    final updated = await result;
    expect(updated, contains('"length":5'));
    expect(updated, contains('"source":"high"'));
    expect(updated, contains('"visible":true'));
  });

  testWidgets('compile without bars and modify inputs before applying', (
    tester,
  ) async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      final payload = jsonDecode(call.arguments as String);
      if (payload['action'] == 'compile') {
        expect(payload['bars'], isEmpty);
        return '{"inputs":[{"id":"in_0","varId":"length","type":"int","title":"Length","defval":20,"minval":1}]}';
      }
      expect(payload['inputs']['length'], 5);
      return success;
    });
    final result = editPine(await host(tester), defaultPine, bars);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Inputs'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, '0');
    await tester.tap(find.text('Update'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Minimum'), findsWidgets);
    await tester.enterText(find.byType(TextFormField).last, '5');
    await tester.tap(find.text('Update'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    final source = await result;
    expect(source, contains(defaultPine));
    await runPine(source!, bars);
  });

  testWidgets('saving and opening a draft never skips validation', (
    tester,
  ) async {
    final saved = <String, String>{};
    const other = '//@version=6\nindicator("Example")\nplot(open)';
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(jsonDecode(call.arguments as String)['source'], other);
      return '{"error":"Run failed"}';
    });
    editPine(
      await host(tester),
      defaultPine,
      bars,
      scripts: const {'Other': other},
      onSave: (name, source) async {
        saved[name] = source;
      },
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'Saved');
    await tester.tap(find.text('Save').last);
    await tester.pumpAndSettle();
    expect(saved, {'Saved': defaultPine});
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Other'));
    await tester.pumpAndSettle();
    expect(find.text(other), findsOneWidget);
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    expect(find.text('Run failed'), findsOneWidget);
  });
}
