import 'dart:ui';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/chart.dart';

void main() {
  test('session viewport restoration replaces prior price lock and ranges', () {
    final view = ChartView()
      ..lock = const Rect.fromLTRB(1, 2, 3, 4)
      ..panelRanges['old-study'] = (low: 1, high: 2);
    view.restoreViewport({
      'spacing': 7,
      'pan': 12.5,
      'panelRanges': {
        'rsi': [0, 100],
      },
    });
    expect(view.lock, isNull);
    expect(view.spacing, 7);
    expect(view.pan, 12.5);
    expect(view.panelRanges, {'rsi': (low: 0.0, high: 100.0)});
    view.restoreViewport({
      'lock': [0, 0, -1, 1],
    });
    expect(view.lock, isNull);
    expect(view.panelRanges, isEmpty);
    view.restoreViewport({
      'lock': [1, 2, 3, 4],
    });
    expect(view.lock, const Rect.fromLTRB(1, 2, 3, 4));
  });
}
