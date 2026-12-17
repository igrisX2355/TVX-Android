import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/chart.dart';
import 'package:tvx_pro/chart_tools.dart';
import 'package:tvx_pro/markets.dart';

// Observe the rendered geometry, rather than the painter's private draft state.
class _GeometryCanvas implements Canvas {
  final paths = <Rect>[];
  @override
  void drawPath(Path path, Paint paint) {
    if (paint.style == PaintingStyle.stroke &&
        paint.strokeWidth == 1.5 &&
        (path.getBounds().width > 0 || path.getBounds().height > 0)) {
      paths.add(path.getBounds());
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

List<Rect> geometry(WidgetTester t) {
  final plot = t.widget<CustomPaint>(
    find
        .descendant(
          of: find.byType(PricePane),
          matching: find.byType(CustomPaint),
        )
        .first,
  );
  final canvas = _GeometryCanvas();
  plot.painter!.paint(canvas, t.getSize(find.byType(PricePane)));
  return canvas.paths;
}

PricePane previewPane(
  String? tool,
  ChartView view,
  List<ChartDrawing> drawings,
  Widget Function(int, VoidCallback?) guide, {
  bool snap45 = false,
}) => PricePane(
  instrument: const Instrument('ABC', 'Index', 'test', '1', 'Index', 2),
  frame: '1m',
  bars: [for (var i = 0; i < 200; i++) Candle(i * 60, 100, 108, 92, 104, 10)],
  series: const {},
  panels: const {},
  drawings: const [],
  style: 'Candles',
  grid: false,
  positions: const [],
  view: view,
  onOlder: () {},
  onAutoScaleChanged: (_) {},
  drawingTool: tool,
  onDrawing: drawings.add,
  trendGuide: guide,
  snap45: snap45,
);

void expectSameGeometry(List<Rect> actual, List<Rect> expected) {
  expect(actual, hasLength(expected.length));
  for (var i = 0; i < actual.length; i++) {
    expect(actual[i].left, closeTo(expected[i].left, .01));
    expect(actual[i].top, closeTo(expected[i].top, .01));
    expect(actual[i].right, closeTo(expected[i].right, .01));
    expect(actual[i].bottom, closeTo(expected[i].bottom, .01));
  }
}

void main() {
  for (final tool in ['fib', 'fib_circle', 'fib_ext']) {
    testWidgets(
      '$tool shows real geometry before confirming anchors and cancels cleanly',
      (t) async {
        await t.binding.setSurfaceSize(const Size(420, 600));
        addTearDown(() => t.binding.setSurfaceSize(null));
        final drawings = <ChartDrawing>[];
        final view = ChartView();
        VoidCallback? confirm;
        StateSetter? update;
        String? activeTool = tool;
        await t.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, setState) {
                  update = setState;
                  return previewPane(activeTool, view, drawings, (
                    step,
                    action,
                  ) {
                    confirm = action;
                    return const SizedBox.shrink();
                  });
                },
              ),
            ),
          ),
        );
        await t.pump();
        expect(geometry(t), isEmpty);
        await t.tapAt(const Offset(110, 250));
        await t.pumpAndSettle();
        final first = geometry(t);
        if (tool != 'fib_ext') {
          final footprint = first.reduce((a, b) => a.expandToInclude(b));
          expect(footprint.width, lessThan(120));
          expect(footprint.height, lessThan(120));
        }
        if (tool == 'fib_circle') {
          expect(
            first.where((r) => r.width > 0 && r.height > 0).length,
            greaterThan(3),
          );
        } else {
          expect(
            first.where((r) => r.width > 0 && r.height == 0).length,
            greaterThan(3),
          );
        }
        expect(drawings, isEmpty);
        await t.dragFrom(const Offset(110, 250), const Offset(50, 70));
        await t.pumpAndSettle();
        expect(geometry(t), isNot(equals(first)));
        expect(drawings, isEmpty);
        // A fresh drag can start away from the tool without teleporting it
        // underneath the finger. Only the movement delta moves the anchor.
        final beforeRelativeDrag = geometry(t);
        final finger = await t.startGesture(const Offset(260, 450));
        await t.pump();
        expect(geometry(t), equals(beforeRelativeDrag));
        await finger.moveBy(const Offset(0, -20));
        await t.pump();
        expect(
          geometry(t).first.top,
          closeTo(beforeRelativeDrag.first.top - 20, .1),
        );
        await finger.up();
        await t.pumpAndSettle();
        expect(confirm, isNotNull);
        final beforeConfirm = geometry(t);
        confirm!();
        await t.pumpAndSettle();
        // Confirming one anchor still leaves a full, provisional Fib on screen.
        expect(geometry(t).length, greaterThan(3));
        expectSameGeometry(geometry(t), beforeConfirm);
        expect(drawings, isEmpty);
        if (tool == 'fib_ext') {
          final beforeSecondConfirm = geometry(t);
          confirm!();
          await t.pumpAndSettle();
          expectSameGeometry(geometry(t), beforeSecondConfirm);
          expect(drawings, isEmpty);
        }
        update!(() => activeTool = null);
        await t.pumpAndSettle();
        expect(geometry(t), isEmpty);
        expect(drawings, isEmpty);
        await t.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  for (final tool in ['fib', 'fib_circle']) {
    testWidgets(
      '$tool keeps its suggestion direction while moving near edges',
      (t) async {
        await t.binding.setSurfaceSize(const Size(420, 600));
        addTearDown(() => t.binding.setSurfaceSize(null));
        await t.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: previewPane(
                tool,
                ChartView(),
                [],
                (_, _) => const SizedBox.shrink(),
              ),
            ),
          ),
        );
        await t.tapAt(const Offset(110, 250));
        await t.pumpAndSettle();
        final before = geometry(t);
        await t.dragFrom(const Offset(110, 250), const Offset(90, 0));
        await t.pumpAndSettle();
        final after = geometry(t);
        expectSameGeometry(after, [
          for (final r in before) r.shift(const Offset(90, 0)),
        ]);
      },
    );

    testWidgets('$tool constrains preview and saved anchors to 45 degrees', (
      t,
    ) async {
      await t.binding.setSurfaceSize(const Size(420, 600));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final drawings = <ChartDrawing>[];
      VoidCallback? confirm;
      var snap = false;
      StateSetter? update;
      final view = ChartView();
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, state) {
                update = state;
                return previewPane(tool, view, drawings, (_, action) {
                  confirm = action;
                  return const SizedBox.shrink();
                }, snap45: snap);
              },
            ),
          ),
        ),
      );
      await t.tapAt(const Offset(110, 250));
      await t.pumpAndSettle();
      confirm!();
      await t.pumpAndSettle();
      // Turning the control on during placement constrains the existing preview.
      update!(() => snap = true);
      await t.pumpAndSettle();
      var diagonal = geometry(t).first;
      expect(diagonal.width, closeTo(diagonal.height, .01));
      await t.dragFrom(const Offset(260, 450), const Offset(52, -176));
      await t.pumpAndSettle();
      diagonal = geometry(t).first;
      expect(diagonal.width, greaterThan(0));
      expect(diagonal.width, closeTo(diagonal.height, .01));
      confirm!();
      await t.pumpAndSettle();
      expect(drawings, hasLength(1));
      expect(drawings.single.original?['snap45'], isTrue);
      expect(drawings.single.original?['fibOneColor'], isFalse);
    });
  }
}
