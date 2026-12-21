import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/backup.dart';
import 'package:tvx_pro/chart_tools.dart';
import 'package:tvx_pro/drawing_geometry.dart';
import 'package:tvx_pro/drawing_settings.dart';

void main() {
  const points = [ChartPoint(60, 100), ChartPoint(120, 200)];
  final original = ChartDrawing(
    'fib',
    points,
    original: {
      'custom': 'retained',
      'fibLevelStyles': [
        {'value': 0.0, 'enabled': true, 'color': 0xff089981},
        {'value': .5, 'enabled': true, 'color': 0xff2962ff},
      ],
    },
  );
  ChartDrawing? result;
  Future<void> open(WidgetTester t, ChartDrawing drawing) async {
    result = null;
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(440, 1000);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showModalBottomSheet<ChartDrawing>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) => DrawingSettings(
                    drawing: drawing,
                    frames: const ['1m', '5m', '1h'],
                    bars: const [],
                  ),
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('Open'));
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, Finder finder) async {
    await t.ensureVisible(finder.first);
    await t.tap(finder.first);
    await t.pumpAndSettle();
  }

  for (final tool in ['trendline', 'fib', 'fib_circle']) {
    testWidgets('$tool exposes and persists 45-degree endpoint snapping', (
      t,
    ) async {
      await open(t, ChartDrawing(tool, points));
      await tap(t, find.text('Snap endpoints to 45 degrees'));
      await tap(t, find.text('Ok'));
      expect(result!.original!['snap45'], true);
      final restored = ChartDrawing.fromWindowsJson(
        result!.windows('id', 'SPX500', '1m'),
      );
      expect(restored.original!['snap45'], true);
      if (tool.startsWith('fib')) {
        expect(restored.original!['fibOneColor'], false);
      }
    });
  }

  testWidgets('hline price label setting persists through edit and import', (
    t,
  ) async {
    await open(
      t,
      ChartDrawing(
        'hline',
        const [ChartPoint(60, 100)],
        original: {'showPriceLabels': true},
      ),
    );
    expect(find.text('Price label', skipOffstage: false), findsOneWidget);
    await tap(t, find.text('Price label'));
    await tap(t, find.text('Ok'));
    expect(result!.original!['showPriceLabels'], false);
    final restored = ChartDrawing.fromWindowsJson(
      result!.windows('line-1', 'SPX500', '1m'),
    );
    expect(restored.original!['showPriceLabels'], false);
  });

  testWidgets('Cypher measured ratio visibility persists with drawing edits', (
    t,
  ) async {
    await open(
      t,
      ChartDrawing('cypher', const [
        ChartPoint(60, 80),
        ChartPoint(120, 100),
        ChartPoint(180, 90),
        ChartPoint(240, 110),
        ChartPoint(300, 95),
      ]),
    );
    expect(
      find.text('Show measured ratios', skipOffstage: false),
      findsOneWidget,
    );
    await tap(t, find.text('Show measured ratios'));
    await tap(t, find.text('Ok'));
    expect(result!.original!['showLevelLabels'], false);
  });

  testWidgets(
    'drawing edits apply levels, colors, coordinates and intervals together',
    (t) async {
      await open(t, original);
      await t.enterText(find.byKey(const ValueKey('fib-level-1')), '.618');
      await tap(t, find.byTooltip('Level color 1'));
      await tap(t, find.text('#f23645'));
      await tap(t, find.text('Coordinates'));
      await t.enterText(find.byKey(const ValueKey('drawing-price-0')), '110');
      await t.enterText(find.byKey(const ValueKey('drawing-time-1')), '180');
      await tap(t, find.text('Visibility'));
      await tap(t, find.text('Specific intervals'));
      await tap(t, find.text('5m'));
      await tap(t, find.text('Ok'));
      expect(result!.points, const [ChartPoint(60, 110), ChartPoint(180, 200)]);
      expect(result!.original!['custom'], 'retained');
      expect(drawingFibSettings(result!)[1], {
        'value': .618,
        'enabled': true,
        'color': 0xfff23645,
      });
      expect(drawingVisibleOnFrame(result!, '1m'), isTrue);
      expect(drawingVisibleOnFrame(result!, '5m'), isFalse);
      expect(drawingFibSettings(original)[1]['value'], .5);
    },
  );

  testWidgets('cancel leaves original levels and coordinates untouched', (
    t,
  ) async {
    await open(t, original);
    await t.enterText(find.byKey(const ValueKey('fib-level-0')), '9');
    await tap(t, find.text('Coordinates'));
    await t.enterText(find.byKey(const ValueKey('drawing-price-0')), '1');
    await tap(t, find.text('Cancel'));
    expect(result, isNull);
    expect(original.points, points);
    expect(drawingFibSettings(original).first['value'], 0);
  });

  testWidgets(
    'rejects logarithmic overflow without dismissing the drawing settings',
    (t) async {
      await open(
        t,
        ChartDrawing(
          'fib',
          points,
          original: {
            'fibLog': true,
            'fibLevelStyles': [
              {'value': .5, 'enabled': true, 'color': 0xff089981},
            ],
          },
        ),
      );
      await t.enterText(find.byKey(const ValueKey('fib-level-0')), '-10000');
      await tap(t, find.text('Ok'));
      expect(result, isNull);
      expect(
        find.text('These Fibonacci levels exceed the supported price range.'),
        findsOneWidget,
      );
      await tap(t, find.text('Cancel'));
    },
  );

  testWidgets(
    'drawing settings keep header and actions usable with keyboard on a short landscape viewport',
    (t) async {
      await open(t, original);
      t.view.physicalSize = const Size(800, 390);
      t.view.viewInsets = const FakeViewPadding(bottom: 170);
      addTearDown(t.view.resetViewInsets);
      await t.pumpAndSettle();
      expect(find.text('Style'), findsOneWidget);
      expect(find.text('Coordinates'), findsOneWidget);
      expect(find.text('Text'), findsOneWidget);
      expect(find.text('Visibility'), findsOneWidget);
      expect(find.text('Cancel').hitTestable(), findsOneWidget);
      expect(find.text('Ok').hitTestable(), findsOneWidget);
      await tap(t, find.text('Coordinates'));
      await t.scrollUntilVisible(
        find.byKey(const ValueKey('drawing-price-0')),
        50,
        scrollable: find
            .descendant(
              of: find.byType(DrawingSettings),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.byKey(const ValueKey('drawing-price-0')), findsOneWidget);
      await tap(t, find.text('Visibility'));
      await t.scrollUntilVisible(
        find.text('All intervals'),
        50,
        scrollable: find
            .descendant(
              of: find.byType(DrawingSettings),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.text('All intervals'), findsOneWidget);
      await tap(t, find.text('Style'));
      await tap(t, find.text('Cancel'));
      expect(result, isNull);
      t.view.resetViewInsets();
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  test(
    'Fibonacci metadata and visibility survive validated backup records',
    () {
      final drawing = ChartDrawing(
        'fib',
        points,
        original: {
          'fibLog': true,
          'showLevelLabels': false,
          'showPriceLabels': true,
          'visibleTimeframes': ['1h'],
          'fillOpacity': .3,
          'fibLevelStyles': [
            {'value': .5, 'enabled': true, 'color': 0xff089981},
            {'value': 1.0, 'enabled': false, 'color': 0xfff23645},
          ],
        },
      );
      final record = drawing.windows('fib-1', 'XAUUSD', '1m');
      validateSharedDrawing(record);
      final restored = ChartDrawing.fromWindowsJson(record);
      expect(drawingActiveFibLevels(restored), hasLength(1));
      expect(drawingFibPrice(restored, .5), closeTo(141.421356, .000001));
      expect(drawingVisibleOnFrame(restored, '1m'), isFalse);
      expect(drawingVisibleOnFrame(restored, '1h'), isTrue);
      final badLevel = {
        ...record,
        'fibLevelStyles': [
          {'value': 10001, 'enabled': true, 'color': 0xff089981},
        ],
      };
      expect(() => validateSharedDrawing(badLevel), throwsA(isA<Exception>()));
      final badColor = {
        ...record,
        'fibLevelStyles': [
          {'value': 1, 'enabled': true, 'color': 1.5},
        ],
      };
      expect(() => validateSharedDrawing(badColor), throwsA(isA<Exception>()));
    },
  );

  test('nonfinite imported Fibonacci levels never reach drawing paths', () {
    final drawing = ChartDrawing(
      'fib',
      points,
      original: {
        'fibLog': true,
        'showTrendLine': false,
        'fibLevelStyles': [
          {'value': -10000, 'enabled': true, 'color': 0xff089981},
          {'value': .5, 'enabled': true, 'color': 0xff089981},
        ],
      },
    );
    expect(drawingActiveFibLevels(drawing), hasLength(1));
    final paths = drawingPaths(
      drawing,
      const [],
      (t) => t.toDouble(),
      (v) => v.toDouble(),
      const Size(300, 300),
    );
    expect(paths, hasLength(1));
    expect(paths.single.getBounds().top.isFinite, isTrue);
  });

  testWidgets('text style persists on Ok and Cancel discards edits', (t) async {
    final drawing = ChartDrawing('text', points, text: 'Original');
    await open(t, drawing);
    await tap(t, find.text('Text'));
    await t.enterText(find.byType(TextField).first, 'Updated note');
    await tap(t, find.byTooltip('Text color'));
    await tap(t, find.text('#f23645'));
    await tap(t, find.byTooltip('Bold'));
    await tap(t, find.byTooltip('Italic'));
    await tap(t, find.text('Ok'));
    expect(result!.text, 'Updated note');
    expect(result!.original!['textColor'], 0xfff23645);
    expect(result!.original!['textBold'], isTrue);
    expect(result!.original!['textItalic'], isTrue);

    await open(t, result!);
    await tap(t, find.text('Text'));
    await t.enterText(find.byType(TextField).first, 'Discard this');
    await tap(t, find.text('Cancel'));
    expect(result, isNull);
    expect(drawing.text, 'Original');
  });
}
