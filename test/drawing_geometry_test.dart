import 'dart:ui';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/backup.dart';
import 'package:tvx_pro/chart_tools.dart';
import 'package:tvx_pro/drawing_geometry.dart';
import 'package:tvx_pro/markets.dart';

void main() {
  test('Cypher ratios are calculated from the three measured legs', () {
    final drawing = ChartDrawing('cypher', [
      ChartPoint(0, 0),
      ChartPoint(1, 10),
      ChartPoint(2, 5),
      ChartPoint(3, 15),
      ChartPoint(4, 7.5),
    ]);
    expect(cypherPatternRatios(drawing), [
      (2, 'AB/XA', .5),
      (3, 'XC/XA', 1.5),
      (4, 'CD/XC', .5),
    ]);
  });

  test('Cypher ratios omit zero-length and non-Cypher anchors', () {
    expect(
      cypherPatternRatios(
        ChartDrawing('cypher', [
          ChartPoint(0, 1),
          ChartPoint(1, 1),
          ChartPoint(2, 1),
          ChartPoint(3, 1),
          ChartPoint(4, 1),
        ]),
      ),
      isEmpty,
    );
    expect(
      cypherPatternRatios(
        ChartDrawing('xabcd', [
          ChartPoint(0, 0),
          ChartPoint(1, 10),
          ChartPoint(2, 5),
          ChartPoint(3, 15),
          ChartPoint(4, 7.5),
        ]),
      ),
      isEmpty,
    );
  });

  test(
    'Cypher keeps later ratio anchors aligned when an earlier leg is flat',
    () {
      expect(
        cypherPatternRatios(
          ChartDrawing('cypher', [
            ChartPoint(0, 1),
            ChartPoint(1, 1),
            ChartPoint(2, 2),
            ChartPoint(3, 3),
            ChartPoint(4, 2),
          ]),
        ),
        [(4, 'CD/XC', .5)],
      );
    },
  );

  final bars = [for (int i = 1; i <= 12; i++) Candle(i, 10, 12, 8, 11, 1)];
  List<Path> paths(String tool) => drawingPaths(
    ChartDrawing(tool, [
      for (int i = 0; i < drawingPointCount(tool); i++)
        ChartPoint(9 - i * 2, 12.0 - i),
    ]),
    bars,
    (t) => t * 10.0,
    (v) => 100 - v * 5.0,
    const Size(120, 100),
  );
  test(
    'rays extend toward the second anchor, extended lines cross both edges',
    () {
      expect(paths('ray').first.getBounds().left, closeTo(0, .01));
      expect(paths('extended').first.getBounds().right, closeTo(120, .01));
    },
  );

  test('measurement context reports bars and human-readable duration', () {
    expect(drawingBarCount(bars, 2, 5), 4);
    expect(drawingBarCount(bars, 5, 2), 4);
    expect(drawingDurationLabel(0), '0s');
    expect(drawingDurationLabel(3661), '1h 1m');
    expect(drawingDurationLabel(90061), '1d 1h 1m');
  });
  test('every drawing supplies hit-testable geometry', () {
    for (final tool in drawingToolCatalog.where((t) => t.id != 'crosshair')) {
      expect(
        paths(
          tool.id,
        ).expand((p) => p.computeMetrics()).any((m) => m.length > 0),
        isTrue,
        reason: tool.id,
      );
    }
    expect(paths('fib').length, greaterThanOrEqualTo(7));
    expect(paths('fib_channel').length, greaterThanOrEqualTo(8));
    expect(paths('fib_time_zone').length, greaterThanOrEqualTo(7));
    expect(paths('gann_fan').length, greaterThanOrEqualTo(8));
    expect(paths('gann_square').length, greaterThanOrEqualTo(18));
    expect(paths('channel').length, greaterThanOrEqualTo(2));
    expect(drawingPointCount('cypher'), 5);
    expect(paths('cypher'), hasLength(4));
    expect(drawingPointCount('triangle_pattern'), 4);
    expect(paths('triangle_pattern'), hasLength(2));
    expect(drawingPointCount('three_drives'), 7);
    expect(paths('three_drives'), hasLength(6));
    expect(drawingPointCount('forecast'), 2);
    expect(paths('forecast'), hasLength(2));
    expect(drawingPointCount('bars_pattern'), 3);
    expect(paths('bars_pattern'), hasLength(3));
    expect(drawingPointCount('ghost_feed'), 2);
    expect(paths('ghost_feed'), hasLength(2));
    expect(drawingPointCount('projection'), 3);
    expect(paths('projection'), hasLength(4));
    expect(drawingPointCount('sector'), 3);
    expect(paths('sector'), hasLength(3));
  });

  test('Fib Channel uses the third anchor for parallel level spacing', () {
    final paths = drawingPaths(
      ChartDrawing('fib_channel', [
        const ChartPoint(10, 70),
        const ChartPoint(50, 20),
        const ChartPoint(30, 90),
      ]),
      bars,
      (t) => t.toDouble(),
      (v) => v.toDouble(),
      const Size(120, 100),
    );
    expect(paths.first.getBounds(), const Rect.fromLTRB(10, 20, 50, 70));
    expect(paths[2].getBounds().top, closeTo(30.62, .01));
    expect(paths[2].getBounds().bottom, closeTo(80.62, .01));
  });

  test('Fib Time Zone places vertical levels from the anchor interval', () {
    final paths = drawingPaths(
      ChartDrawing('fib_time_zone', [
        const ChartPoint(10, 70),
        const ChartPoint(30, 20),
      ]),
      bars,
      (t) => t.toDouble(),
      (v) => v.toDouble(),
      const Size(120, 100),
    );
    expect(paths.first.getBounds(), const Rect.fromLTRB(10, 0, 10, 100));
    expect(paths[1].getBounds(), const Rect.fromLTRB(30, 0, 30, 100));
    expect(paths[2].getBounds(), const Rect.fromLTRB(50, 0, 50, 100));
  });

  const anchors = [
    ChartPoint(10, 70),
    ChartPoint(50, 20),
    ChartPoint(90, 80),
    ChartPoint(110, 95),
  ];
  List<Path> project(String id, int count) => drawingPaths(
    ChartDrawing(id, anchors.take(count).toList()),
    bars,
    (t) => t.toDouble(),
    (v) => v.toDouble(),
    const Size(120, 100),
  );

  test('angle draws a reference and arc, info line marks both endpoints', () {
    final angle = project('trend_angle', 2);
    expect(angle.first.getBounds(), const Rect.fromLTRB(10, 20, 50, 70));
    expect(angle[1].getBounds().height, 0);
    expect(angle[2].getBounds().height, greaterThan(0));
    final info = project('info_line', 2);
    expect(info.first.getBounds(), angle.first.getBounds());
    expect(info[1].getBounds().center, const Offset(10, 70));
    expect(info[2].getBounds().center, const Offset(50, 20));
  });

  test('channel variants constrain only the appropriate rail', () {
    expect(drawingPointCount('flat_top_bottom'), 3);
    expect(project('flat_top_bottom', 2), isEmpty);
    final flat = project('flat_top_bottom', 3);
    expect(flat.first.getBounds(), const Rect.fromLTRB(10, 20, 50, 70));
    expect(flat.last.getBounds(), const Rect.fromLTRB(10, 80, 50, 80));
    expect(drawingPointCount('disjoint_channel'), 4);
    expect(project('disjoint_channel', 3), isEmpty);
    final disjoint = project('disjoint_channel', 4);
    expect(disjoint.first.getBounds(), const Rect.fromLTRB(10, 20, 50, 70));
    expect(disjoint.last.getBounds(), const Rect.fromLTRB(90, 80, 110, 95));
    final parallel = project('channel', 3);
    expect(parallel.last.getBounds(), const Rect.fromLTRB(10, 130, 50, 180));
  });

  test('each pitchfork projects a different median through its target', () {
    for (final (tool, origin, target) in [
      ('pitchfork', const Offset(10, 70), const Offset(70, 50)),
      ('schiff_pitchfork', const Offset(10, 45), const Offset(70, 50)),
      ('modified_schiff_pitchfork', const Offset(30, 45), const Offset(70, 50)),
      ('inside_pitchfork', const Offset(30, 45), const Offset(90, 80)),
    ]) {
      expect(drawingPointCount(tool), 3, reason: tool);
      final median = project(tool, 3)[1].computeMetrics().single;
      expect(median.getTangentForOffset(0)!.position, origin, reason: tool);
      final hit = median.getTangentForOffset((target - origin).distance)!;
      expect((hit.position - target).distance, lessThan(.001), reason: tool);
      expect(median.length, greaterThan((target - origin).distance));
    }
  });

  test('mobile tools survive workspace and validated Windows records', () {
    for (final (id, windowsTool, style) in [
      ('schiff_pitchfork', 'pitchfork', 'schiff'),
      ('modified_schiff_pitchfork', 'pitchfork', 'modified_schiff'),
      ('inside_pitchfork', 'pitchfork', 'inside'),
      ('info_line', 'trendline', null),
      ('trend_angle', 'trendline', null),
      ('flat_top_bottom', 'path', null),
      ('disjoint_channel', 'path', null),
      ('cypher', 'cypher', null),
      ('triangle_pattern', 'triangle_pattern', null),
      ('three_drives', 'three_drives', null),
      ('forecast', 'forecast', null),
      ('bars_pattern', 'bars_pattern', null),
      ('ghost_feed', 'ghost_feed', null),
      ('projection', 'projection', null),
      ('sector', 'sector', null),
    ]) {
      final pts = anchors.take(drawingPointCount(id)).toList();
      final drawing = ChartDrawing(id, pts, text: 'note');
      expect(ChartDrawing.fromJson(drawing.toJson()).tool, id);
      final record = drawing.windows('test', 'SPX500', '1h');
      expect(record['tool'], windowsTool, reason: id);
      expect(record['pitchforkStyle'], style);
      validateSharedDrawing(record);
      final restored = ChartDrawing.fromJson(record);
      expect(restored.tool, id);
      expect(restored.points, pts);
      expect(restored.text, 'note');
    }
  });
}
