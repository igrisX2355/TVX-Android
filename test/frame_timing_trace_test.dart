import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/frame_timing_trace.dart';

void main() {
  test('reports UI/raster budgets independently and clears samples', () {
    final window = FrameTimingWindow();
    for (var i = 0; i < 100; i++) {
      window.add(i * 100, i * 200);
    }
    final report = window.takeReport(8333);
    expect(report['samples'], 100);
    expect(report['buildP95Us'], 9400);
    expect(report['rasterP95Us'], 18800);
    expect(report['slowBuildFrames'], 16);
    expect(report['slowRasterFrames'], 58);
    final empty = window.takeReport(16667);
    expect(empty['samples'], 0);
    expect(empty['buildP95Us'], 0);
    expect(empty['rasterP95Us'], 0);
  });
}
