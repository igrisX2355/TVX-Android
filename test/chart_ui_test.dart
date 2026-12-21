import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/chart.dart';
import 'package:tvx_pro/chart_tools.dart';
import 'package:tvx_pro/main.dart';
import 'package:tvx_pro/markets.dart';
import 'package:tvx_pro/qt.dart';

void main() {
  const trend = ChartDrawing(
    'trendline',
    [ChartPoint(7200, 100), ChartPoint(9600, 100)],
    sessionId: 'replay',
    original: {'id': 'line'},
  );
  const start = Offset(102.5, 100), middle = Offset(202.5, 100);
  final bars = [
    for (int i = 0; i < 200; i++) Candle(i * 60, 100, 108, 92, 104, 10),
  ];
  late ChartView view;
  late List<ChartDrawing> moves;
  Future<void> chart(
    WidgetTester t, {
    ChartDrawing drawing = trend,
    bool magnet = false,
    bool qt = false,
  }) async {
    await t.binding.setSurfaceSize(Size(572, qt ? 132 : 222));
    addTearDown(() => t.binding.setSurfaceSize(null));
    moves = [];
    view = ChartView();
    if (magnet) view.pan = 12;
    if (!qt) {
      view.mode = ScaleMode.regular;
      view.base = 100;
      view.lock = const Rect.fromLTRB(0, 90, 500, 110);
    }
    await t.pumpWidget(
      PricePane(
        instrument: const Instrument(
          'SPX500',
          'Index',
          'test',
          '1',
          'Index',
          2,
        ),
        frame: '1m',
        bars: bars,
        series: const {},
        panels: const {},
        drawings: [drawing],
        style: 'Candles',
        grid: true,
        positions: const [],
        view: view,
        autoScale: false,
        magnet: magnet,
        study: qt ? calculateQt(bars) : null,
        onOlder: () {},
        onAutoScaleChanged: (_) {},
        onMove: (original, moved) {
          expect(original, same(drawing));
          moves.add(moved);
        },
      ),
    );
  }

  testWidgets(
    'body drag translates both anchors and retains replay ownership',
    (t) async {
      await chart(t);
      await t.dragFrom(middle, const Offset(30, -40));
      expect(moves.single.points, const [
        ChartPoint(7560, 104),
        ChartPoint(9960, 104),
      ]);
      expect(moves.single.sessionId, 'replay');
      expect(moves.single.original, trend.original);
      expect(view.pan, 0);
    },
  );
  testWidgets('magnet snaps only the dragged endpoint', (t) async {
    await chart(t, magnet: true);
    await t.dragFrom(start, const Offset(30, -34));
    expect(moves.single.points, const [
      ChartPoint(7560, 104),
      ChartPoint(9600, 100),
    ]);
  });
  testWidgets('locked trendline lets the chart pan', (t) async {
    await chart(
      t,
      drawing: ChartDrawing('trendline', trend.points, locked: true),
    );
    await t.dragFrom(middle, const Offset(60, 0));
    expect(moves, isEmpty);
    expect(view.pan, greaterThan(0));
  });
  testWidgets('pinch interrupts a drag without committing the preview', (
    t,
  ) async {
    await chart(t);
    final first = await t.startGesture(start);
    await first.moveBy(const Offset(0, -30));
    await first.moveBy(const Offset(0, -10));
    await t.pump();
    final second = await t.startGesture(middle);
    await second.moveBy(const Offset(50, 0));
    await second.moveBy(const Offset(50, 0));
    await second.up();
    await first.up();
    expect(moves, isEmpty);
    expect(view.spacing, greaterThan(5));
  });
  testWidgets('short landscape splits price and three QT rows below it', (
    t,
  ) async {
    await chart(t, qt: true);
    final bounds = view.lock!;
    final paint = find.descendant(
      of: find.byType(PricePane),
      matching: find.byType(CustomPaint),
    );
    expect(
      paint.first,
      paints
        ..clipRect(rect: const Rect.fromLTWH(0, 0, 500, 55))
        ..clipRect() // Price overlays stop at the last candle.
        ..clipRect(rect: const Rect.fromLTRB(0, 88, 500, 109)),
    );
    expect(
      (bounds.bottom - 108) * 55 / bounds.height,
      greaterThanOrEqualTo(20),
    );
    expect((92 - bounds.top) * 55 / bounds.height, closeTo(8, .01));
  });
  testWidgets(
    'symbol changes retain drawings and replay uses its own drawing list',
    (t) async {
      final catalog = (await t.runAsync(loadMarkets))!;
      await t.pumpWidget(
        TvxApp(
          catalog,
          initial: {'telegramPromptShown': true},
          history: (m, f, {int? before}) async => [
            for (int i = 0; i < 200; i++)
              Candle(i * 300, 100, 102, 99, 101, 15),
          ],
        ),
      );
      await t.pumpAndSettle();
      Future<void> tap(Finder f) async {
        await t.tap(f.first);
        await t.pumpAndSettle();
      }

      final chart = find.byType(PricePane);
      PricePane pane() => t.widget<PricePane>(chart);
      await tap(find.text('SPX500'));
      await tap(find.byTooltip('Drawing tools'));
      await t.ensureVisible(find.text('Horizontal Line'));
      await tap(find.text('Horizontal Line'));
      await tap(chart);
      final line = pane().drawings.single;
      await t.tapAt(t.getCenter(find.byType(PricePane)) + const Offset(0, 80));
      await t.pumpAndSettle();
      await tap(find.text('Watchlist'));
      await tap(find.text('US30'));
      expect(pane().drawings, isEmpty);
      await tap(find.text('Watchlist'));
      await tap(find.text('SPX500'));
      expect(pane().drawings.single.points, line.points);
      await tap(find.text('Backtest'));
      await tap(chart);
      expect(pane().drawings.single.points, line.points);
      await tap(find.byTooltip('Drawing tools'));
      await t.ensureVisible(find.text('Vertical Line'));
      await tap(find.text('Vertical Line'));
      await tap(chart);
      expect(pane().drawings.last.tool, 'vline');
      expect(pane().drawings, hasLength(2));
      expect(pane().drawings, hasLength(2));
      await tap(find.byTooltip('Play or pause'));
      await tap(find.byTooltip('Exit backtest'));
      await t.pump(const Duration(seconds: 2));
      expect(find.byTooltip('Next bar'), findsNothing);
      expect(pane().drawings.single.points, line.points);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets('chart exposes drawing groups and places a selected drawing', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 740);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final catalog = (await tester.runAsync(loadMarkets))!;
    await tester.pumpWidget(
      TvxApp(
        catalog,
        initial: {'telegramPromptShown': true},
        history: (m, f, {int? before}) async => [
          for (int i = 0; i < 60; i++)
            Candle(
              i * 60,
              100 + i.toDouble(),
              102.0 + i,
              99.0 + i,
              101.0 + i,
              10,
            ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('SPX500').first);
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byTooltip('Trade'));
    expect(find.byTooltip('Trade').hitTestable(), findsOneWidget);
    expect(find.text('Paper'), findsNothing);
    await tester.ensureVisible(find.byTooltip('Drawing tools'));
    await tester.tap(find.byTooltip('Drawing tools'));
    await tester.pumpAndSettle();
    expect(find.text('Trendline'), findsOneWidget);
    await tester.ensureVisible(find.text('Gann and Fibonacci'));
    await tester.tap(find.text('Gann and Fibonacci'));
    await tester.pumpAndSettle();
    expect(find.text('Fib Retracement'), findsOneWidget);
    await tester.ensureVisible(find.text('Trend tools'));
    await tester.tap(find.text('Trend tools'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Forecast & Measurement'));
    await tester.tap(find.text('Forecast & Measurement'));
    await tester.pumpAndSettle();
    expect(find.text('Long Position'), findsOneWidget);
    await tester.ensureVisible(find.text('Annotations'));
    await tester.tap(find.text('Annotations'));
    await tester.pumpAndSettle();
    expect(find.text('Text Note'), findsOneWidget);
    expect(find.text('AI Range'), findsNothing);
    await tester.ensureVisible(find.text('Trend tools'));
    await tester.tap(find.text('Trend tools'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Horizontal Line'));
    await tester.pumpAndSettle();
    final center = tester.getCenter(find.byType(PricePane));
    await tester.tapAt(center);
    await tester.pumpAndSettle();
    expect(
      tester.widget<PricePane>(find.byType(PricePane)).drawings,
      hasLength(1),
    );
    expect(
      tester.widget<PricePane>(find.byType(PricePane)).drawings.single.tool,
      'hline',
    );
    double price() => tester
        .widget<PricePane>(find.byType(PricePane))
        .drawings
        .single
        .points
        .first
        .price;
    final original = price();
    await tester.dragFrom(center, const Offset(0, -60));
    await tester.pumpAndSettle();
    expect(price(), greaterThan(original));
    final moved = price();
    Future<void> tapToolbar(Finder target) async {
      final scroll = find
          .ancestor(of: target, matching: find.byType(SingleChildScrollView))
          .first;
      final rect = tester.getRect(target);
      final width =
          tester.view.physicalSize.width / tester.view.devicePixelRatio;
      if (rect.left < 0 || rect.right > width) {
        await tester.drag(
          scroll,
          Offset(
            rect.right > width ? width - rect.right - 12 : 12 - rect.left,
            0,
          ),
        );
        await tester.pumpAndSettle();
      }
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    final undo = find.byTooltip('Undo drawing');
    await tapToolbar(undo);
    expect(price(), original);
    final redo = find.byTooltip('Redo drawing');
    await tapToolbar(redo);
    expect(price(), moved);
    await tester.tapAt(center - const Offset(0, 60));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Delete drawing'));
    await tester.pumpAndSettle();
    expect(tester.widget<PricePane>(find.byType(PricePane)).drawings, isEmpty);
    await tapToolbar(undo);
    expect(
      tester.widget<PricePane>(find.byType(PricePane)).drawings,
      hasLength(1),
    );

    final scale = find.byTooltip('Scale mode');
    await tester.tap(scale);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Percent').last);
    await tester.pumpAndSettle();
    expect(
      tester.widget<PricePane>(find.byType(PricePane)).scaleMode.name,
      'percent',
    );
    final auto = find.byTooltip('Auto scale');
    await tester.tap(auto);
    await tester.pumpAndSettle();
    expect(tester.widget<PricePane>(find.byType(PricePane)).autoScale, isFalse);
    await tester.tap(auto);
    await tester.pumpAndSettle();
    await tester.dragFrom(Offset(340, center.dy), const Offset(0, 80));
    await tester.pumpAndSettle();
    expect(tester.widget<PricePane>(find.byType(PricePane)).autoScale, isFalse);
    await tapToolbar(find.byTooltip('More chart tools'));
    await tester.ensureVisible(find.text('Crosshair'));
    await tester.tap(find.text('Crosshair'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Backtest'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(PricePane));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Next bar'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('indicator picker adds a native RSI panel to the chart', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 740);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final catalog = (await tester.runAsync(loadMarkets))!;
    await tester.pumpWidget(
      TvxApp(
        catalog,
        initial: {'telegramPromptShown': true},
        history: (m, f, {int? before}) async => [
          for (int i = 0; i < 60; i++)
            Candle(
              i * 60,
              100 + i.toDouble(),
              102.0 + i,
              99.0 + i,
              101.0 + i,
              10,
            ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('SPX500').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Indicators'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'rsi');
    await tester.pumpAndSettle();
    await tester.tap(find.text('RSI 14'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<PricePane>(find.byType(PricePane)).panels,
      contains('RSI 14'),
    );
    await tester.tap(find.byTooltip('RSI 14 settings').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Period'), '7');
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    final plots = tester.widget<PricePane>(find.byType(PricePane)).panels;
    expect(plots['RSI 7']![7], 100);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
