import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/chart.dart';
import 'package:tvx_pro/chart_tools.dart';
import 'package:tvx_pro/markets.dart';

void main() {
  final bars = [
    for (var i = 0; i < 200; i++) Candle(i * 60, 100, 108, 92, 104, 10),
  ];
  const line = ChartDrawing('hline', [ChartPoint(6000, 100)]);
  dynamic plot(WidgetTester t) => t
      .widgetList<CustomPaint>(
        find.descendant(
          of: find.byType(PricePane),
          matching: find.byType(CustomPaint),
        ),
      )
      .firstWhere((p) => p.painter.runtimeType.toString() == '_Plot')
      .painter;

  Future<void> mount(WidgetTester t, {bool selected = false}) async {
    await t.binding.setSurfaceSize(const Size(400, 500));
    addTearDown(() => t.binding.setSurfaceSize(null));
    var selection = selected ? line : null;
    final view = ChartView();
    await t.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, update) => PricePane(
            instrument: const Instrument(
              'TEST',
              'Test',
              'test',
              '1',
              'Index',
              2,
            ),
            frame: '1m',
            bars: bars,
            series: const {},
            panels: {'RSI 14': List.filled(bars.length, 50)},
            drawings: const [line],
            selectedDrawing: selection,
            onDeselect: () => update(() => selection = null),
            style: 'Candles',
            grid: false,
            positions: const [],
            view: view,
            onOlder: () {},
            onAutoScaleChanged: (_) {},
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  testWidgets('one outside tap clears selection and inspection together', (
    t,
  ) async {
    await mount(t, selected: true);
    await t.longPressAt(const Offset(80, 110));
    await t.pumpAndSettle();
    expect(plot(t).cross, isNotNull);
    await t.tapAt(const Offset(210, 90));
    await t.pump();
    expect(
      plot(t).cross,
      isNull,
      reason: 'dismissal does not wait for double tap',
    );
    expect(t.widget<PricePane>(find.byType(PricePane)).selectedDrawing, isNull);
    await t.pump(const Duration(milliseconds: 350));
    await t.pumpAndSettle();
    expect(t.widget<PricePane>(find.byType(PricePane)).selectedDrawing, isNull);
    expect(plot(t).cross, isNull);
    await t.tapAt(const Offset(170, 120));
    await t.pump(const Duration(milliseconds: 350));
    await t.pumpAndSettle();
    expect(
      plot(t).cross,
      isNull,
      reason: 'ordinary taps do not reopen inspection',
    );
  });

  testWidgets('indicator tap dismisses inspection instead of relocating it', (
    t,
  ) async {
    await mount(t);
    await t.longPressAt(const Offset(80, 110));
    await t.pumpAndSettle();
    expect(plot(t).cross, isNotNull);
    final area = (plot(t).areas as Map<String, Rect>).values.single;
    await t.tapAt(area.center);
    await t.pump(const Duration(milliseconds: 350));
    await t.pumpAndSettle();
    expect(plot(t).cross, isNull);
  });

  testWidgets('retained inspection moves by drag and dismisses with one tap', (
    t,
  ) async {
    await mount(t);
    await t.longPressAt(const Offset(80, 110));
    await t.pumpAndSettle();
    final initial = plot(t).cross as Offset;
    await t.dragFrom(const Offset(180, 140), const Offset(45, 20));
    await t.pumpAndSettle();
    expect(plot(t).cross, isNotNull);
    expect(plot(t).cross, isNot(initial));
    await t.tapAt(const Offset(240, 110));
    await t.pump(const Duration(milliseconds: 350));
    await t.pumpAndSettle();
    expect(plot(t).cross, isNull);
  });
}
