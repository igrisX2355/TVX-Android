import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/chart.dart';
import 'package:tvx_pro/chart_tools.dart';
import 'package:tvx_pro/markets.dart';
import 'package:tvx_pro/pine.dart';

class _Canvas implements Canvas {
  final fills = <(Rect, Color)>[];
  final dots = <(Offset, Color)>[];
  final paths = <Rect>[];
  final lines = <(Offset, Offset)>[];

  @override
  void drawPath(Path path, Paint paint) {
    if (path.getBounds().width > 0) paths.add(path.getBounds());
  }
  @override
  void drawRect(Rect rect, Paint paint) => fills.add((rect, paint.color));
  @override
  void drawCircle(Offset center, double radius, Paint paint) =>
      dots.add((center, paint.color));
  @override
  void drawLine(Offset start, Offset end, Paint paint) => lines.add((start, end));
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

_Canvas _paintChart(WidgetTester t) {
  final plot = t.widget<CustomPaint>(find.byType(CustomPaint));
  final canvas = _Canvas();
  plot.painter!.paint(canvas, plot.size);
  return canvas;
}

void main() {
  final bars = [
    for (int i = 0; i < 200; i++) Candle(i * 60, 100, 108, 92, 104, 10),
  ];
  late ChartView view;
  late List<bool> autoChanges;
  late List<(int, double)> menus;

  Future<void> mount(
    WidgetTester t, {
    ValueChanged<int>? choose,
    Map<String, List<double?>> panels = const {},
    bool monochrome = true,
    String? tool,
    ValueChanged<ChartDrawing>? draw,
    void Function(ChartDrawing, ChartDrawing)? onMove,
    bool magnet = false,
    List<ChartDrawing> drawings = const [],
  }) async {
    await t.binding.setSurfaceSize(const Size(372, 322));
    addTearDown(() => t.binding.setSurfaceSize(null));
    view = ChartView();
    autoChanges = [];
    menus = [];
    var auto = true;
    await t.pumpWidget(
      StatefulBuilder(
        builder: (context, update) => PricePane(
          instrument: const Instrument('ABC', 'Index', 'test', '1', 'Index', 2),
          frame: '1m',
          bars: bars,
          series: const {},
          panels: panels,
          monochrome: monochrome,
          drawings: drawings,
          style: 'Candles',
          grid: true,
          positions: const [],
          view: view,
          autoScale: auto,
          onAutoScaleChanged: (value) {
            autoChanges.add(value);
            update(() => auto = value);
          },
          onOlder: () {},
          onContextMenu: (index, price) => menus.add((index, price)),
          choose: choose,
          drawingTool: tool,
          onDrawing: draw,
          magnet: magnet,
          onMove: onMove,
        ),
      ),
    );
  }

  testWidgets('pan keeps fractional movement and can expose future space', (
    t,
  ) async {
    await mount(t);
    final finger = await t.startGesture(const Offset(180, 140));
    await finger.moveBy(const Offset(-51, 0));
    await t.pump();
    expect(view.pan, closeTo(-10.2, .001));
    await finger.moveBy(const Offset(1, 0));
    await t.pump();
    expect(view.pan, closeTo(-10, .001));
    await finger.up();
    await t.pump(const Duration(milliseconds: 50));
    expect(autoChanges, isEmpty);
  });

  testWidgets('diagonal drag unlocks once and keeps shifting after rebuild', (
    t,
  ) async {
    await mount(t);
    final finger = await t.startGesture(const Offset(100, 140));
    await finger.moveBy(const Offset(40, 30));
    await t.pump();
    expect(autoChanges, [false]);
    final first = view.lock!;
    await finger.moveBy(const Offset(15, 30));
    await t.pump();
    expect(view.lock!.top - first.top, closeTo(first.height / 10, .001));
    expect(view.pan, closeTo(11, .001));
    expect(autoChanges, [false]);
    await finger.up();
    await t.pump(const Duration(milliseconds: 50));
  });

  testWidgets('price axis scales independently of time', (t) async {
    await mount(t);
    final finger = await t.startGesture(const Offset(330, 110));
    await finger.moveBy(const Offset(0, 40));
    await t.pump();
    final span = view.lock!.height;
    await finger.moveBy(const Offset(10, 45));
    await t.pump();
    expect(view.lock!.height, greaterThan(span));
    expect(view.pan, 0);
    expect(view.spacing, 5);
    expect(autoChanges, [false]);
    await finger.up();
    await t.pump(const Duration(milliseconds: 50));
  });

  testWidgets('time axis drag scales spacing without changing price bounds', (t) async {
    await mount(t);
    await t.dragFrom(const Offset(150, 310), const Offset(-50, 0));
    await t.pump(const Duration(milliseconds: 50));
    expect(view.spacing, greaterThan(5));
    expect(view.pan, closeTo(0, .001));
    expect(view.lock, isNull);
    expect(autoChanges, isEmpty);
  });

  testWidgets('pinch holds the original bar under a moving focal point', (
    t,
  ) async {
    final picks = <int>[];
    await mount(t, choose: picks.add);
    await t.tapAt(const Offset(102, 140));
    final a = await t.startGesture(const Offset(52, 140));
    final b = await t.startGesture(const Offset(152, 140));
    await a.moveBy(const Offset(-25, 0));
    await t.pump();
    await b.moveBy(const Offset(75, 0));
    await t.pump();
    await b.up();
    await a.up();
    expect(view.spacing, closeTo(10, .001));
    await t.tapAt(const Offset(127, 140));
    expect(picks, hasLength(2));
    expect(picks.last, picks.first);
  });

  testWidgets('stationary release gives the raw price and topmost drawing', (
    t,
  ) async {
    const line = ChartDrawing('hline', [ChartPoint(9600, 100)]);
    await mount(t, drawings: [line]);
    final finger = await t.startGesture(const Offset(295, 160.5));
    await t.pump(const Duration(milliseconds: 600));
    expect(menus, isEmpty);
    await finger.up();
    expect(menus.single.$1, 199);
    expect(menus.single.$2, closeTo(100, .001));
    expect(view.contextDrawing, same(line));
    await t.longPressAt(const Offset(100, 48));
    expect(menus.last.$1, 167);
    expect(menus.last.$2, closeTo(108, .001));
    expect(view.contextDrawing, isNull);
  });

  testWidgets('magnet follows the painted endpoint after fractional pan', (t) async {
    const trend = ChartDrawing('trendline', [ChartPoint(9600, 100), ChartPoint(10800, 100)]);
    final moved = <ChartDrawing>[];
    await mount(t, drawings: [trend], magnet: true,
      onMove: (_, drawing) => moved.add(drawing));
    await t.dragFrom(const Offset(100, 80), const Offset(43, 0));
    await t.pump();
    final endpoint = _paintChart(t).paths.single.centerLeft;
    await t.dragFrom(endpoint, const Offset(30, -50));
    expect(moved.single.points, const [ChartPoint(9960, 104), ChartPoint(10800, 100)]);
  });

  testWidgets('inspection across RSI and back never opens a menu', (t) async {
    await mount(t, panels: {'RSI 14': List.filled(200, 50.0)});
    const start = Offset(120, 130);
    final finger = await t.startGesture(start);
    await t.pump(const Duration(milliseconds: 600));
    await finger.moveTo(const Offset(230, 275));
    await t.pump();
    expect(_paintChart(t).lines.any((l) => l.$1.dy == 275 && l.$2.dy == 275), isTrue);
    await finger.moveTo(start);
    await finger.up();
    await t.longPressAt(const Offset(230, 275));
    await t.longPressAt(const Offset(340, 90));
    expect(menus, isEmpty);
    expect(view.pan, 0);
    expect(autoChanges, isEmpty);
  });

  testWidgets('drawing and replay modes retain their tap and hold gestures', (
    t,
  ) async {
    final drawings = <ChartDrawing>[];
    const pos = Offset(100, 100);
    await mount(t, tool: 'vline', draw: drawings.add);
    await t.longPressAt(pos);
    expect(menus, isEmpty);
    await t.tapAt(pos);
    expect(drawings.single.points.single.time, 167 * 60);
    final picks = <int>[];
    await mount(t, choose: picks.add);
    await t.longPressAt(pos);
    expect(menus, isEmpty);
    await t.tapAt(pos);
    expect(picks, [167]);
  });

  testWidgets('grey candles and black price tag switch back to color', (t) async {
    await mount(t);
    final chart = _paintChart(t);
    final body = chart.fills.first.$2;
    expect(body.r, body.g);
    expect(body.r, body.b);
    expect(body.r, inExclusiveRange(0, 1));
    expect(chart.fills.any((f) => f.$1.left == 300 && f.$2 == Colors.black), isTrue);
    await mount(t, monochrome: false);
    expect(_paintChart(t).fills.first.$2.g, greaterThan(body.g));
  });

  testWidgets('Pine plots share a panel and keep isolated colored markers', (
    t,
  ) async {
    final values = List<double?>.filled(200, null)..last = 60;
    await mount(t, panels: {
      'base': PineSeries(List.filled(200, 30.0), 'Momentum', {'style': 'line'}),
      'signal': PineSeries(values, 'Momentum', {
        'style': 'circles',
        'color': '#ff0000',
        'colors': List<String?>.filled(200, null)..last = '#445566',
      }),
    });
    await t.longPressAt(const Offset(120, 200));
    expect(menus, hasLength(1));
    final dot = _paintChart(t).dots.single;
    expect(dot.$2.toARGB32(), 0xff445566);
    expect(dot.$1.dy, inExclusiveRange(237, 300));
  });
}
