import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/chart_tools.dart';
import 'package:tvx_pro/cloud_workspace_sync.dart';

void main() {
  test('every tool retains only presentation properties across restart', () {
    for (final tool in drawingToolCatalog) {
      final saved = DrawingDefaults(null).save(
        ChartDrawing(
          tool.id,
          const [ChartPoint(1, 10)],
          sessionId: 'owner',
          text: 'secret',
          locked: true,
          color: 0xff113355,
          width: 4,
          style: 'dashed',
          original: const {
            'id': 'old',
            'templateId': 'preset',
            'alertId': 'alert',
            'symbol': 'EURUSD',
            'textAlign': 'right',
            'visibleTimeframes': ['1h'],
            'snap45': true,
            'visibilityRanges': {
              'days': {'min': 2, 'max': 4},
            },
            'reverseFib': true,
            'fibLog': true,
            'fibLevelStyles': [
              {'enabled': false, 'value': 0.786, 'color': 0xff123456},
            ],
          },
        ),
      );
      final defaults = DrawingDefaults(saved);
      final draft = ChartDrawing(tool.id, const [ChartPoint(20, 500)]);
      final next = defaults.apply(draft);
      expect(next.points.single.price, 500);
      expect(next.text, isEmpty);
      expect(next.locked, isFalse);
      expect(next.sessionId, isNull);
      expect(next.width, 4);
      expect(next.style, 'dashed');
      expect(next.color, 0xff113355);
      expect(next.original!['fibLevelStyles'].single['enabled'], false);
      expect(next.original!['visibleTimeframes'], ['1h']);
      expect(next.original!['textAlign'], 'right');
      for (final key in ['id', 'symbol', 'alertId', 'templateId']) {
        expect(next.original!.containsKey(key), isFalse);
      }
      next.original!['fibLevelStyles'].clear();
      expect(defaults.apply(draft).original!['fibLevelStyles'], hasLength(1));
      expect(
        DrawingDefaults(defaults.reset(tool.id)).apply(draft),
        same(draft),
      );
    }
  });

  test(
    'per-tool three-way merge keeps independent edits and factory resets',
    () {
      Map record(String raw) => {
        'records': {drawingDefaultsKey: raw},
      };
      final base = DrawingDefaults(
        '{"width":3}',
      ).save(const ChartDrawing('fib', [], width: 4));
      final local = DrawingDefaults(base).reset('fib');
      final remote = DrawingDefaults(
        base,
      ).save(const ChartDrawing('ray', [], width: 2));
      final merged = reconcileWorkspace(
        record(local),
        record(remote),
        record(base),
      );
      final defaults = DrawingDefaults(merged['records'][drawingDefaultsKey]);
      expect(defaults.record['width'], 3);
      expect(defaults.tools.keys, ['ray']);
    },
  );
}
