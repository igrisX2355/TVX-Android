import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/chart.dart';
import 'package:tvx_pro/chart_tools.dart';
import 'package:tvx_pro/markets.dart';

void main() {
  test('live countdown ends and formats longer frames', () {
    expect(candleCountdown(0), '');
    expect(candleCountdown(61), '01:01');
    expect(candleCountdown(3600), '01:00:00');
    expect(candleCountdown(90000), '1d 01:00:00');
  });
  late ChartView view;
  late Map<String, dynamic> position;
  final changes = <(String, String, double)>[];

  setUp(() {
    view = ChartView();
    changes.clear();
    position = {
      'id': 'p1',
      'side': 'long',
      'quantity': 2.5,
      'entryPrice': 100,
      'stopLossPrice': 94,
      'takeProfitPrice': 110,
    };
  });

  Future<void> mount(
    WidgetTester t, {
    double close = 104,
    ScaleMode mode = ScaleMode.regular,
    bool editable = true,
    int bar = 99,
    ValueChanged<int>? choose,
    int count = 1,
    List<Map<String, dynamic>> pending = const [],
    ValueChanged<String>? cancel,
  }) async {
    // The regular plot spans 30 price units over 300 px before margins.
    await t.pumpWidget(
      Align(
        alignment: Alignment.center,
        child: SizedBox(
          width: 372,
          height: 422,
          child: PricePane(
            instrument: const Instrument(
              'ABC',
              'Index',
              'test',
              '1',
              'Index',
              2,
            ),
            frame: '1m',
            bars: [
              for (var i = 0; i <= bar; i++)
                Candle(i * 60, 100, 115, 85, close, 1),
            ],
            scaleMode: mode,
            series: const {},
            panels: const {},
            drawings: const [],
            style: 'Candles',
            grid: true,
            positions: [
              if (count > 0) position,
              for (var index = 2; index <= count; index++)
                {...position, 'id': 'p$index', 'side': 'short'},
            ],
            pendingLimits: pending,
            onLimitCancel: cancel,
            onBracketChanged: editable
                ? (id, field, price) => changes.add((id, field, price))
                : null,
            choose: choose,
            view: view,
            onAutoScaleChanged: (_) => fail('Bracket drag changed the scale'),
            onOlder: () {},
            onContextMenu: (_, _) => fail('Bracket opened the chart menu'),
          ),
        ),
      ),
    );
  }

  testWidgets('limit anchors stay at price, labels stack and cancel by ID', (
    tester,
  ) async {
    final cancelled = <String>[];
    final orders = [
      {'id': 'first', 'side': 'long', 'quantity': 2, 'price': 97.0},
      {
        'id': 'second',
        'side': 'short',
        'quantity': 1.5,
        'price': 97.0,
        'progress': 'Queued',
      },
      {
        'id': 'last',
        'side': 'long',
        'quantity': 1,
        'price': 97.0,
        'progress': 'Cancelling',
      },
    ];
    await mount(
      tester,
      count: 0,
      pending: orders,
      cancel: cancelled.add,
      editable: false,
    );
    final buy = find.text('Buy Limit  2 @ 97.00');
    final sell = find.text('Sell Limit  1.5 @ 97.00 · Queued');
    expect(tester.getRect(buy).overlaps(tester.getRect(sell)), isFalse);
    expect(
      tester.getCenter(find.byKey(const ValueKey(('first', 'limit')))).dy,
      tester.getCenter(find.byKey(const ValueKey(('second', 'limit')))).dy,
    );
    expect(find.byKey(const ValueKey('cancel-limit-last')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('cancel-limit-second')));
    await tester.pumpAndSettle();
    expect(cancelled, ['second']);
    await mount(tester, count: 0, pending: orders, choose: (_) {});
    expect(buy, findsNothing);
  });

  testWidgets('overlapping trades keep independent controls and P&L colors', (
    tester,
  ) async {
    await mount(tester, count: 2);
    expect(
      tester.widget<Text>(find.text('+10.00')).style!.color,
      const Color(0xff008874),
    );
    expect(
      tester.widget<Text>(find.text('-10.00')).style!.color,
      const Color(0xffd63748),
    );
    expect(
      tester
          .getRect(find.text('Buy'))
          .overlaps(tester.getRect(find.text('Sell'))),
      isFalse,
    );
    await mount(tester, count: 10);
    await tester.tap(find.byKey(const ValueKey('more-trade-levels')));
    await tester.pump();
    expect(find.text('Buy'), findsNothing);
    expect(find.text('Sell'), findsWidgets);
  });

  testWidgets('read-only levels show size and signed live and exit P&L', (
    t,
  ) async {
    await mount(t, editable: false);
    expect(find.text('Buy'), findsOneWidget);
    expect(find.text('2.5'), findsOneWidget);
    expect(find.text('+10.00'), findsOneWidget);
    expect(find.text('-15.00'), findsOneWidget);
    expect(find.text('+25.00'), findsOneWidget);
    await t.drag(find.text('SL'), const Offset(45, 0), warnIfMissed: false);
    await t.pump();
    expect(view.pan, greaterThan(0));
    expect(find.text('94.00'), findsOneWidget);
    await t.pumpAndSettle();
  });

  testWidgets('SL previews price and P&L and emits once on release', (t) async {
    await mount(t);
    final start = t.getCenter(find.text('SL'));
    final finger = await t.startGesture(start);
    await finger.moveBy(const Offset(12, -30));
    await t.pump();
    expect(find.text('97.00'), findsOneWidget);
    expect(find.text('-7.50'), findsOneWidget);
    expect(t.getCenter(find.text('SL')).dy, closeTo(start.dy - 30, .1));
    await finger.moveBy(const Offset(5, -10));
    await t.pump();
    expect(find.text('98.00'), findsOneWidget);
    expect(changes, isEmpty);
    expect(position['stopLossPrice'], 94);
    await finger.up();
    await t.pump();
    expect(changes, [('p1', 'stopLossPrice', 98.0)]);
    expect(view.pan, 0);
    expect(view.lock, isNull);
  });

  testWidgets('short TP uses the transformed scale and opposite P&L sign', (
    t,
  ) async {
    position.addAll({
      'side': 'short',
      'stopLossPrice': 110,
      'takeProfitPrice': 94,
    });
    await mount(t, mode: ScaleMode.log);
    expect(find.text('Sell'), findsOneWidget);
    expect(find.text('-10.00'), findsOneWidget);
    expect(find.text('+15.00'), findsOneWidget);
    await t.drag(find.text('TP'), const Offset(0, 30));
    await t.pump();
    // 94 * (85 / 115) ^ (30 / 300), rounded to instrument precision.
    expect(changes, [('p1', 'takeProfitPrice', 91.2)]);
  });

  testWidgets('tap target then drag its value to move it', (t) async {
    await mount(t);
    await t.tap(find.text('TP'));
    await t.pump();
    expect(find.byIcon(Icons.drag_indicator), findsOneWidget);
    await t.drag(find.text('+25.00'), const Offset(0, 30));
    await t.pump();
    expect(changes, [('p1', 'takeProfitPrice', 107.0)]);
  });
  testWidgets('tap, cancel and crossing the market discard any prior draft', (
    t,
  ) async {
    await mount(t);
    await t.tap(find.text('TP'));
    final start = t.getCenter(find.text('TP'));
    final finger = await t.startGesture(start);
    await finger.moveBy(const Offset(0, 30));
    await t.pump();
    expect(find.text('107.00'), findsOneWidget);
    await finger.cancel();
    await t.pump();
    expect(find.text('110.00'), findsOneWidget);
    // Release above entry but below the current market of 104.
    await t.dragFrom(start, const Offset(0, 80));
    await t.pump();
    expect(changes, isEmpty);
    expect(find.text('110.00'), findsOneWidget);
  });

  testWidgets('entry, exit price and dashed line pass drags through to pan', (
    t,
  ) async {
    await mount(t);
    for (final point in [
      t.getCenter(find.text('Buy')),
      t.getCenter(find.text('110.00')),
      t.getTopLeft(find.byType(PricePane)) + const Offset(12, 274),
    ]) {
      final before = view.pan;
      await t.dragFrom(point, const Offset(45, 0));
      await t.pump();
      expect(view.pan, greaterThan(before));
    }
    expect(changes, isEmpty);
    await t.pumpAndSettle();
  });

  testWidgets('replay selection owns taps and a new bar cancels a drag', (
    t,
  ) async {
    final picks = <int>[];
    await mount(t, choose: picks.add);
    await t.tapAt(t.getCenter(find.text('SL')));
    expect(picks, hasLength(1));
    await mount(t);
    final finger = await t.startGesture(t.getCenter(find.text('SL')));
    await finger.moveBy(const Offset(0, -40));
    await t.pump();
    expect(find.text('98.00'), findsOneWidget);
    await mount(t, bar: 100);
    await finger.up();
    await t.pump();
    expect(changes, isEmpty);
    expect(find.text('94.00'), findsOneWidget);
  });

  testWidgets('only valid committed prices participate in autoscaling', (
    t,
  ) async {
    position.addAll({'stopLossPrice': double.nan, 'takeProfitPrice': 170});
    await mount(t);
    expect(find.text('SL'), findsNothing);
    expect(find.text('170.00'), findsOneWidget);
    expect(
      t.getRect(find.byType(PricePane)).contains(t.getCenter(find.text('TP'))),
      isTrue,
    );
    position.addAll({'stopLossPrice': 0, 'takeProfitPrice': double.infinity});
    await mount(t);
    expect(find.text('SL'), findsNothing);
    expect(find.text('TP'), findsNothing);
    expect(find.text('Buy'), findsOneWidget);
  });
}
