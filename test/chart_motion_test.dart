import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/chart.dart';
import 'package:tvx_pro/markets.dart';

void main() {
  for (final reduced in [false, true]) {
    testWidgets(
      'chart fling respects reduced motion $reduced and interrupts on touch',
      (t) async {
        final view = ChartView();
        await t.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(disableAnimations: reduced),
              child: Center(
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
                      for (var i = 0; i < 500; i++)
                        Candle(i * 60, 100, 108, 92, 104, 10),
                    ],
                    series: const {},
                    panels: const {},
                    drawings: const [],
                    positions: const [],
                    style: 'Candles',
                    grid: true,
                    view: view,
                    onOlder: () {},
                    onAutoScaleChanged: (_) {},
                  ),
                ),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        await t.fling(find.byType(PricePane), const Offset(100, 0), 1000);
        await t.pump();
        final released = view.pan;
        await t.pump(const Duration(milliseconds: 100));
        if (reduced) {
          expect(view.pan, released);
        } else {
          expect(view.pan, greaterThan(released));
          await t.pump(const Duration(milliseconds: 500));
          final settled = view.pan;
          expect((settled - released) * view.spacing, lessThan(120));
          await t.pump(const Duration(milliseconds: 100));
          expect(view.pan, closeTo(settled, .01));
        }
        // Interrupt a fresh fling while it is still moving.
        await t.fling(find.byType(PricePane), const Offset(100, 0), 1000);
        await t.pump();
        await t.pump(const Duration(milliseconds: 100));
        final finger = await t.startGesture(
          t.getCenter(find.byType(PricePane)),
        );
        final stopped = view.pan;
        await t.pump(const Duration(milliseconds: 200));
        expect(view.pan, stopped);
        await finger.cancel();
        await t.fling(find.byType(PricePane), const Offset(60, 0), 250);
        await t.pump();
        final slowReleased = view.pan;
        await t.pump(const Duration(milliseconds: 200));
        expect(view.pan, closeTo(slowReleased, .01));
        final drag = await t.startGesture(t.getCenter(find.byType(PricePane)));
        // Cross the scale recognizer's touch slop before measuring deltas.
        await drag.moveBy(const Offset(50, 0));
        await t.pump();
        final beforeMove = view.pan;
        await drag.moveBy(const Offset(40, 0));
        await t.pump();
        expect((view.pan - beforeMove) * view.spacing, closeTo(40, .1));
        await drag.cancel();
        await t.pump(const Duration(milliseconds: 350));
        await t.pumpWidget(const SizedBox.shrink());
        expect(t.takeException(), isNull);
      },
    );
  }
}
