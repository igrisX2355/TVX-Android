import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:tvx_pro/pine.dart';
import 'package:tvx_pro/duka_go.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/chart.dart';
import 'package:tvx_pro/main.dart';
import 'package:tvx_pro/markets.dart';

void main() {
  testWidgets('heavy Pine publishes while ticks continue and catches up', (
    t,
  ) async {
    final markets = (await t.runAsync(loadMarkets))!;
    const channel = MethodChannel('tvx/pine');
    final first = Completer<String>();
    final second = Completer<String>();
    final inputs = <Map<String, dynamic>>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      inputs.add(jsonDecode(call.arguments as String));
      return inputs.length == 1 ? first.future : second.future;
    });
    addTearDown(
      () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    final now = DateTime.now().millisecondsSinceEpoch ~/ 60000 * 60;
    await t.pumpWidget(
      TvxApp(
        markets,
        initial: {
          'telegramPromptShown': true,
          'watch': ['Dukascopy:xauusd'],
          'layout': 'Single',
          'active': 0,
          'records': {},
          'panes': [
            {
              'key': 'Dukascopy:xauusd',
              'frame': '1m',
              'pine': true,
              'source': defaultPine,
            },
          ],
        },
        history: (m, f, {int? before}) async => [
          for (var i = 9; i >= 0; i--)
            Candle(now - i * 60, 100, 102, 99, 101, 2),
        ],
        dukaSource: (m, since) async => [DukaTick(since + 1, 103, 1)],
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('XAUUSD').first);
    await t.pumpAndSettle();
    expect(inputs, hasLength(1));
    await t.pump(const Duration(seconds: 2));
    String reply(Map<String, dynamic> input) => jsonEncode({
      'plots': {
        'Close': [for (final row in input['bars']) row[4]],
      },
    });
    first.complete(reply(inputs.first));
    await t.pump();
    await t.pump();
    PricePane pane() => t.widget<PricePane>(find.byType(PricePane));
    expect(pane().series['Pine Close'], isNotNull);
    expect(pane().series['Pine Close']!.last, 101);
    expect(inputs, hasLength(2));
    second.complete(reply(inputs.last));
    await t.pumpAndSettle();
    expect(pane().series['Pine Close']!.last, 103);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'price plus opens orders first and preserves selected line price',
    (t) async {
      final markets = (await t.runAsync(loadMarkets))!;
      await t.pumpWidget(
        TvxApp(
          markets,
          history: (m, f, {int? before}) async => [
            for (var i = 0; i < 100; i++) Candle(i * 300, 100, 105, 95, 101, 5),
          ],
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('SPX500').first);
      await t.pumpAndSettle();
      final chart = find.byType(PricePane);
      // Inspection begins with a long press; moving it retains the crosshair
      // and dismisses the stationary-hold context menu candidate.
      final inspection = await t.startGesture(
        t.getTopLeft(chart) + const Offset(120, 150),
      );
      await t.pump(const Duration(milliseconds: 600));
      await inspection.moveBy(const Offset(24, 0));
      await t.pump();
      await inspection.up();
      await t.pumpAndSettle();
      final plus = find.byTooltip('Price actions');
      expect(plus, findsOneWidget);
      await t.tap(plus);
      await t.pumpAndSettle();
      expect(find.textContaining('Buy 1 SPX500 @'), findsOneWidget);
      expect(find.textContaining('Sell 1 SPX500 @'), findsOneWidget);
      expect(
        t.getTopLeft(find.textContaining('Buy 1 SPX500 @')).dy,
        lessThan(
          t.getTopLeft(find.textContaining('Add alert on SPX500 at')).dy,
        ),
      );
      await t.tap(find.textContaining('Draw horizontal line at'));
      await t.pumpAndSettle();
      expect(t.widget<PricePane>(chart).drawings, hasLength(1));
      await t.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'swipe exposes screenshot and reset returns to readable latest bars',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(360, 740);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      final markets = (await t.runAsync(loadMarkets))!;
      await t.pumpWidget(
        TvxApp(
          markets,
          history: (m, f, {int? before}) async => [
            for (int i = 0; i < 300; i++) Candle(i * 300, 100, 102, 99, 101, 5),
          ],
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('SPX500').first);
      await t.pumpAndSettle();
      final pane = t.widget<PricePane>(find.byType(PricePane));
      pane.view
        ..spacing = .5
        ..pan = 120
        ..lock = const Rect.fromLTRB(0, 1, 200, 2000);
      await t.fling(find.byTooltip('Indicators'), const Offset(-310, 0), 2000);
      await t.pumpAndSettle();
      expect(find.byTooltip('Chart screenshot').hitTestable(), findsOneWidget);
      await t.tap(find.byTooltip('Reset chart view'));
      await t.pumpAndSettle();
      expect(pane.view.spacing, greaterThanOrEqualTo(9));
      expect(pane.view.pan, 0);
      expect(pane.view.lock, isNull);
      expect(find.byTooltip('Bar Replay'), findsNothing);
      expect(find.text('Backtest'), findsOneWidget);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'reduced motion keeps a single chart and skips rail and pane fades',
    (t) async {
      final platform = t.binding.platformDispatcher;
      platform.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
        disableAnimations: true,
      );
      addTearDown(platform.clearAccessibilityFeaturesTestValue);
      final markets = (await t.runAsync(loadMarkets))!;
      await t.pumpWidget(
        TvxApp(
          markets,
          history: (m, f, {int? before}) async => [
            for (int i = 0; i < 80; i++) Candle(i * 300, 100, 102, 99, 101, 5),
          ],
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('SPX500').first);
      await t.pumpAndSettle();
      expect(find.byType(IndexedStack), findsOneWidget);
      expect(find.byType(PricePane), findsOneWidget);
      expect(find.byKey(const ValueKey('chart-rail')), findsNothing);
      await t.tap(find.byTooltip('Drawing tools'));
      await t.pumpAndSettle();
      await t.tap(find.text('Trendline'));
      await t.pumpAndSettle();
      expect(find.byType(PricePane), findsOneWidget);
      expect(find.byTooltip('Exit tool').hitTestable(), findsOneWidget);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'compact rail keeps primary actions reachable and changes drawing controls',
    (t) async {
      await t.binding.setSurfaceSize(const Size(360, 740));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final markets = (await t.runAsync(loadMarkets))!;
      await t.pumpWidget(
        TvxApp(
          markets,
          history: (m, f, {int? before}) async => [
            for (int i = 0; i < 80; i++) Candle(i * 300, 100, 102, 99, 101, 5),
          ],
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('SPX500'));
      await t.pumpAndSettle();
      for (final tip in [
        'Analysis Hub',
        'More chart tools',
        'Change symbol',
        'Timeframe',
        'Drawing tools',
        'Indicators',
        'Trade',
      ]) {
        expect(find.byTooltip(tip).hitTestable(), findsOneWidget, reason: tip);
      }
      final roller = find.byTooltip('Change symbol');
      final hub = find.byTooltip('Analysis Hub');
      final more = find.byTooltip('More chart tools');
      expect(t.getCenter(hub).dx, lessThan(t.getCenter(more).dx));
      expect(t.getCenter(more).dx, lessThan(t.getCenter(roller).dx));
      await t.drag(roller, const Offset(0, -50));
      await t.pump();
      await t.pump(const Duration(milliseconds: 65));
      expect(
        find.descendant(of: roller, matching: find.byType(ListWheelScrollView)),
        findsWidgets,
      );
      await t.pumpAndSettle();
      expect(
        t.widget<PricePane>(find.byType(PricePane)).instrument.symbol,
        'US30',
      );
      await t.tap(find.byTooltip('Drawing tools'));
      await t.pumpAndSettle();
      await t.tap(find.text('Trendline'));
      await t.pumpAndSettle();
      for (final tip in [
        'Exit tool',
        'Magnet',
        'Keep drawing',
        'Hide drawings',
        'Object tree',
        'Fullscreen',
      ]) {
        expect(find.byTooltip(tip).hitTestable(), findsOneWidget, reason: tip);
      }
      await t.tap(find.byTooltip('Magnet'));
      await t.pumpAndSettle();
      expect(t.widget<PricePane>(find.byType(PricePane)).magnet, isTrue);
      await t.tap(find.byTooltip('Exit tool'));
      await t.pumpAndSettle();
      expect(roller, findsOneWidget);
      await t.tap(hub);
      await t.pumpAndSettle();
      expect(find.text('Layout setup'), findsOneWidget);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets('portrait chart menu copies replay price and manages objects', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(360, 740);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);
    final catalog = (await t.runAsync(loadMarkets))!;
    String? copied;
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await t.pumpWidget(
      TvxApp(
        catalog,
        history: (m, f, {int? before}) async => [
          for (int i = 0; i < 130; i++)
            Candle(i * 300, 100.0 + i, 102.0 + i, 99.0 + i, 101.0 + i, 10),
        ],
      ),
    );
    await t.pumpAndSettle();
    Future<void> tap(String text) async {
      final target = find.text(text).hitTestable();
      if (target.evaluate().isEmpty) {
        await t.scrollUntilVisible(
          target,
          180,
          scrollable: find.byType(Scrollable).last,
        );
      }
      await t.tap(target);
      await t.pumpAndSettle();
    }

    await tap('SPX500');
    final chart = find.byType(PricePane);
    Future<void> menu() async {
      await t.longPress(chart);
      await t.pumpAndSettle();
    }

    await menu();
    expect(find.text('Copy current price'), findsOneWidget);
    await tap('Copy current price');
    expect(copied, '230.00');
    await menu();
    await tap('Add horizontal line');
    expect(t.widget<PricePane>(chart).drawings, hasLength(1));
    await menu();
    await tap('Clone drawing');
    expect(t.widget<PricePane>(chart).drawings, hasLength(2));
    await menu();
    await tap('Start backtest here');
    final bars = t.widget<PricePane>(chart).bars;
    expect(bars.length, lessThan(130));
    await menu();
    await tap('Copy current price');
    expect(copied, bars.last.close.toStringAsFixed(2));
    await t.pumpWidget(const SizedBox.shrink());
  });
}
