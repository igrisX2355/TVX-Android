import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/chart.dart';
import 'package:tvx_pro/main.dart';
import 'package:tvx_pro/markets.dart';

Future<void> tap(WidgetTester t, Finder target) async {
  await t.tap(target);
  await t.pumpAndSettle(
    const Duration(milliseconds: 100),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 5),
  );
}

Future<void> openPicker(WidgetTester t) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(360, 800);
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  final markets = (await t.runAsync(loadMarkets))!;
  await t.pumpWidget(
    TvxApp(
      markets,
      initial: {'telegramPromptShown': true},
      history: (m, f, {int? before}) async => [
        for (var i = 1; i <= 60; i++) Candle(i * 60, 10, 12, 8, 11, 1),
      ],
    ),
  );
  await t.pumpAndSettle();
  if (find.text('Okay').evaluate().isNotEmpty) {
    await tap(t, find.text('Okay'));
  }
  await tap(t, find.text('SPX500').first);
  await tap(t, find.byTooltip('Drawing tools'));
}

void main() {
  testWidgets('drawing tool stars remain in the picker and toolbar popup', (
    t,
  ) async {
    await openPicker(t);
    await tap(t, find.byTooltip('Add Trendline to favorites'));
    expect(find.text('Trendline'), findsOneWidget);
    expect(find.byTooltip('Remove Trendline from favorites'), findsOneWidget);
    await tap(t, find.text('Favorites'));
    expect(find.text('Trendline'), findsOneWidget);
    expect(find.text('Ray'), findsNothing);
    await tap(t, find.byTooltip('Close drawing tools'));
    await tap(t, find.byKey(const ValueKey('starred-items-menu')));
    expect(find.text('DRAWING TOOLS'), findsOneWidget);
    await tap(t, find.text('Trendline').last);
    expect(
      t.widget<PricePane>(find.byType(PricePane)).drawingTool,
      'trendline',
    );
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Forecasting and Measurement share one picker group', (t) async {
    await openPicker(t);
    await t.ensureVisible(find.text('Forecast & Measurement'));
    await tap(t, find.text('Forecast & Measurement'));
    for (final name in [
      'Long Position',
      'Short Position',
      'Price Range',
      'Date Range',
      'Measure',
    ]) {
      expect(find.text(name), findsOneWidget, reason: name);
    }
    expect(find.text('Trendline'), findsNothing);
    expect(find.text('Forecasting'), findsNothing);
    expect(find.text('Measurement'), findsNothing);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Trend tools fit 17 cards in three columns and select a fork', (
    t,
  ) async {
    await openPicker(t);
    expect(find.text('Drawings'), findsOneWidget);
    expect(find.text('Objects (0)'), findsOneWidget);
    expect(find.text('Trend tools'), findsOneWidget);
    const names = [
      'Trendline',
      'Ray',
      'Info Line',
      'Extended Line',
      'Trend Angle',
      'Horizontal Line',
      'Horizontal Ray',
      'Vertical Line',
      'Crossline',
      'Parallel Channel',
      'Regression Trend',
      'Flat Top/Bottom',
      'Disjoint Channel',
      'Pitchfork',
      'Schiff Pitchfork',
      'Modified Schiff Pitchfork',
      'Inside Pitchfork',
    ];
    for (final (i, name) in names.indexed) {
      final label = find.text(name);
      expect(label.hitTestable(), findsOneWidget, reason: name);
      expect(t.getCenter(label).dx, closeTo(68 + (i % 3) * 112, 1));
    }
    await tap(t, find.text('Modified Schiff Pitchfork'));
    expect(
      t.widget<PricePane>(find.byType(PricePane)).drawingTool,
      'modified_schiff_pitchfork',
    );
    final chart = find.byType(PricePane);
    for (var i = 0; i < 3; i++) {
      expect(find.text('${i == 0 ? 1 : 2 * i + 2} of 6'), findsOneWidget);
      final touch =
          t.getTopLeft(chart) + Offset(60.0 + 70 * i, i == 1 ? 320 : 180);
      if (i == 0) {
        await t.tapAt(touch);
      } else {
        await t.dragFrom(touch, const Offset(0, 32));
      }
      await t.pumpAndSettle();
      expect(find.text('${2 * i + 2} of 6'), findsOneWidget);
      expect(t.widget<PricePane>(chart).drawings, isEmpty);
      await tap(t, chart);
    }
    expect(t.widget<PricePane>(chart).drawings.single.points, hasLength(3));
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('search spans groups, clears to previous tab and selects', (
    t,
  ) async {
    await openPicker(t);
    await t.ensureVisible(find.text('Gann and Fibonacci'));
    await tap(t, find.text('Gann and Fibonacci'));
    expect(find.text('Fib Retracement'), findsOneWidget);
    expect(find.text('Trendline'), findsNothing);
    Future<void> search(String query) async {
      await t.enterText(find.byType(TextField), query);
      await t.pumpAndSettle();
    }

    await search('  ScHiFF  ');
    expect(find.text('Schiff Pitchfork'), findsOneWidget);
    expect(find.text('Modified Schiff Pitchfork'), findsOneWidget);
    expect(find.text('Fib Retracement'), findsNothing);
    await search('impossible tool');
    expect(find.text('No drawings found'), findsOneWidget);
    await tap(t, find.byTooltip('Clear search'));
    expect(find.text('Fib Retracement'), findsOneWidget);
    await search('long position');
    await tap(t, find.text('Long Position'));
    expect(
      t.widget<PricePane>(find.byType(PricePane)).drawingTool,
      'long_position',
    );
    for (final (i, label) in ['entry', 'stop', 'target'].indexed) {
      expect(
        find.text(
          i == 0
              ? 'Position $label'
              : i == 2
              ? 'Tap to finish up'
              : 'Tap to set $label',
        ),
        findsOneWidget,
      );
      final touch = Offset(80 + 50.0 * i, [300.0, 380.0, 180.0][i]);
      if (i == 0) {
        await t.tapAt(touch);
      } else {
        await t.dragFrom(touch, Offset(0, i == 1 ? 20 : -20));
      }
      await t.pumpAndSettle();
      await tap(t, find.byType(PricePane));
    }
    final pane = t.widget<PricePane>(find.byType(PricePane));
    expect(pane.positions, isEmpty);
    final points = pane.drawings.single.points;
    expect(points[1].price, lessThan(points.first.price));
    expect(points[2].price, greaterThan(points.first.price));
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'picker keeps search and close reachable in landscape with keyboard',
    (t) async {
      await openPicker(t);
      t.view.physicalSize = const Size(800, 390);
      t.view.viewInsets = const FakeViewPadding(bottom: 170);
      addTearDown(t.view.resetViewInsets);
      await t.pumpAndSettle();
      expect(
        find.byTooltip('Close drawing tools').hitTestable(),
        findsOneWidget,
      );
      expect(find.byType(TextField).hitTestable(), findsOneWidget);
      await t.enterText(find.byType(TextField), 'fib');
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await tap(t, find.byTooltip('Close drawing tools'));
      expect(find.text('Drawings'), findsNothing);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('Tools keeps drawing controls and Objects opens placed lines', (
    t,
  ) async {
    await openPicker(t);
    await tap(t, find.text('Tools'));
    for (final name in ['Magnet', 'Keep drawing', 'Lock all', 'Hide all']) {
      await tap(t, find.text(name));
      final chip = find.ancestor(
        of: find.text(name),
        matching: find.byType(FilterChip),
      );
      expect(t.widget<FilterChip>(chip).selected, isTrue);
      await tap(t, find.text(name));
    }
    await tap(t, find.text('Trend tools'));
    await tap(t, find.text('Horizontal Line'));
    await tap(t, find.byType(PricePane));
    final selectedBeforeGlobalLock = t
        .widget<PricePane>(find.byType(PricePane))
        .selectedDrawing;
    expect(selectedBeforeGlobalLock, isNotNull);
    await tap(t, find.byTooltip('Drawing tools'));
    await tap(t, find.text('Tools'));
    await tap(t, find.text('Lock all'));
    expect(t.widget<PricePane>(find.byType(PricePane)).selectedDrawing, isNull);
    await tap(t, find.text('Lock all'));
    expect(
      t.widget<PricePane>(find.byType(PricePane)).selectedDrawing,
      same(selectedBeforeGlobalLock),
    );
    await tap(t, find.text('Trend tools'));
    await tap(t, find.text('Objects (1)'));
    expect(find.text('Clear unlocked drawings'), findsOneWidget);
    await t.pumpWidget(const SizedBox.shrink());
  });
}
