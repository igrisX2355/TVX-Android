import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/equity_curve.dart';

void main() {
  test('sampling preserves extrema and endpoints within a pixel budget', () {
    final rows = List.generate(
      20000,
      (i) => <String, dynamic>{
        'time': i,
        'equity': i == 121
            ? -30000
            : i == 122
            ? 40000
            : i,
      },
    );
    final data = EquityCurveData(rows);
    final indices = data.sampleIndices(320);
    expect(indices.length, lessThanOrEqualTo(1280));
    expect(indices.first, 0);
    expect(indices.last, 19999);
    expect(indices, containsAll([121, 122]));
    expect(indices.toSet().length, indices.length);
    expect(indices, orderedEquals([...indices]..sort()));
    expect(data.minimum, -30000);
    expect(data.maximum, 40000);
    rows[121]['equity'] = 5;
    expect(
      data.points[121],
      -30000,
      reason: 'snapshot must not alias a mutable live account',
    );
    expect(EquityCurveData(rows).sameValues(data), isFalse);
  });

  test('empty, singleton and flat curves have finite coordinates', () {
    expect(EquityCurveData([]).sampleIndices(0), isEmpty);
    for (final count in [1, 20]) {
      final data = EquityCurveData(
        List.generate(count, (i) => {'time': i, 'equity': 4}),
      );
      for (final i in data.sampleIndices(0)) {
        expect(data.at(i, const Size(320, 80)).dy, 40);
        expect(data.at(i, const Size(320, 80)).dx.isFinite, isTrue);
      }
    }
  });

  testWidgets(
    'drag only changes cursor; live data updates still invalidate curve',
    (t) async {
      final rows = List.generate(
        20000,
        (i) => <String, dynamic>{'time': i, 'equity': i},
      );
      Widget app() => MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 360,
            child: EquityCurvePlot(
              rows: rows,
              color: Colors.green,
              caption: (time, equity) => '$time / $equity',
              captionStyle: const TextStyle(fontSize: 12),
            ),
          ),
        ),
      );
      await t.pumpWidget(app());
      EquityCurvePainter painter() =>
          t
                  .widget<CustomPaint>(
                    find.descendant(
                      of: find.byKey(const ValueKey('paper-equity-static')),
                      matching: find.byType(CustomPaint),
                    ),
                  )
                  .painter!
              as EquityCurvePainter;
      final original = painter();
      final plot = find.byKey(const ValueKey('paper-equity-plot'));
      await t.dragFrom(
        t.getTopLeft(plot) + const Offset(5, 40),
        const Offset(280, 0),
      );
      await t.pump();
      expect(painter(), same(original));
      expect(find.text('19999 / 19999.0'), findsNothing);
      rows.last = {'time': 19999, 'equity': -10};
      await t.pumpWidget(app());
      expect(painter().data.points.last, -10);
      expect(painter().shouldRepaint(original), isTrue);
      final unchanged = painter();
      await t.pumpWidget(app());
      expect(painter().shouldRepaint(unchanged), isFalse);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );
}
