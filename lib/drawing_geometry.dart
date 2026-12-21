import 'dart:math';
import 'dart:ui';
import 'chart_tools.dart';
import 'markets.dart';

int drawingBarCount(List<Candle> bars, int first, int second) {
  final start = min(first, second);
  final end = max(first, second);
  return bars.where((bar) => bar.time >= start && bar.time <= end).length;
}

String drawingDurationLabel(int seconds) {
  var remaining = seconds.abs();
  final days = remaining ~/ 86400;
  remaining %= 86400;
  final hours = remaining ~/ 3600;
  remaining %= 3600;
  final minutes = remaining ~/ 60;
  final parts = <String>[];
  if (days > 0) parts.add('${days}d');
  if (hours > 0) parts.add('${hours}h');
  if (minutes > 0) parts.add('${minutes}m');
  if (parts.isEmpty) parts.add('${remaining}s');
  return parts.join(' ');
}

/// Returns the three price ratios displayed by a Cypher pattern. The values
/// describe AB/XA, XC/XA, and CD/XC respectively; invalid zero-length legs are
/// omitted so degenerate anchors never produce infinite labels.
List<(int, String, double)> cypherPatternRatios(ChartDrawing drawing) {
  if (drawing.tool != 'cypher' || drawing.points.length < 5) return const [];
  final points = drawing.points;
  final xa = (points[1].price - points[0].price).abs();
  final xc = (points[3].price - points[0].price).abs();
  final legs = [
    (2, 'AB/XA', (points[2].price - points[1].price).abs(), xa),
    (3, 'XC/XA', xc, xa),
    (4, 'CD/XC', (points[4].price - points[3].price).abs(), xc),
  ];
  return [
    for (final (anchorIndex, name, numerator, denominator) in legs)
      if (denominator > 0 && (numerator / denominator).isFinite)
        (anchorIndex, name, numerator / denominator),
  ];
}

int drawingPointCount(String tool) => switch (tool) {
  'hline' ||
  'hray' ||
  'vline' ||
  'crossline' ||
  'text' ||
  'callout' ||
  'anchored_vwap' => 1,
  'triangle' ||
  'channel' ||
  'flat_top_bottom' ||
  'pitchfork' ||
  'schiff_pitchfork' ||
  'modified_schiff_pitchfork' ||
  'inside_pitchfork' ||
  'fib_ext' ||
  'fib_channel' ||
  'long_position' ||
  'short_position' ||
  'bars_pattern' ||
  'projection' ||
  'sector' => 3,
  'forecast' || 'ghost_feed' => 2,
  'abcd' || 'disjoint_channel' || 'triangle_pattern' => 4,
  'xabcd' || 'cypher' => 5,
  'elliott_wave' => 6,
  'head_shoulders' || 'three_drives' => 7,
  _ => 2,
};

List<Path> drawingPaths(
  ChartDrawing d,
  List<Candle> bars,
  double Function(int) x,
  double Function(num) y,
  Size size,
) {
  if (d.points.length < drawingPointCount(d.tool)) return [];
  final points = [for (final p in d.points) Offset(x(p.time), y(p.price))];
  final a = points.first,
      b = points.length > 1 ? points[1] : a,
      c = points.length > 2 ? points[2] : b;
  final r = Rect.fromPoints(a, b), w = size.width, h = size.height;
  Path line(Offset p, Offset q) => Path()
    ..moveTo(p.dx, p.dy)
    ..lineTo(q.dx, q.dy);
  Path horizontal(double height, double from, double to) =>
      line(Offset(from, height), Offset(to, height));
  Path vertical(double left) => line(Offset(left, 0), Offset(left, h));
  Offset edge(Offset start, Offset direction) {
    if (direction.distanceSquared < 1e-10) return start;
    final t = direction.dx.abs() < .00001
        ? ((direction.dy > 0 ? h : 0) - start.dy) / direction.dy
        : ((direction.dx > 0 ? w : 0) - start.dx) / direction.dx;
    return start + direction * max(0.0, t);
  }

  final levels = [
    for (final level in drawingActiveFibLevels(d))
      (level['value'] as num).toDouble(),
  ];
  switch (d.tool) {
    case 'hline':
      return [horizontal(a.dy, 0, w)];
    case 'hray':
      return [horizontal(a.dy, a.dx, w)];
    case 'vline':
      return [vertical(a.dx)];
    case 'crossline':
      return [vertical(a.dx), horizontal(a.dy, 0, w)];
    case 'ray':
      return [line(a, edge(a, b - a))];
    case 'extended':
      return [line(edge(b, a - b), edge(a, b - a))];
    case 'trendline':
      return [
        line(
          d.original?['extendLeft'] == true ? edge(b, a - b) : a,
          d.original?['extendRight'] == true ? edge(a, b - a) : b,
        ),
      ];
    case 'info_line':
      return [
        line(a, b),
        for (final point in [a, b])
          Path()..addOval(Rect.fromCircle(center: point, radius: 3)),
      ];
    case 'trend_angle':
      final delta = b - a;
      final radius = min(24.0, delta.distance / 2);
      return [
        line(a, b),
        horizontal(a.dy, a.dx, a.dx + radius + 10),
        if (radius > 0)
          Path()..addArc(
            Rect.fromCircle(center: a, radius: radius),
            0,
            delta.direction,
          ),
      ];
    case 'text':
      return [Path()..addOval(Rect.fromCircle(center: a, radius: 2))];
    case 'callout':
      return [
        line(a, a + const Offset(6, -6)),
        Path()..addRect(Rect.fromLTWH(a.dx, a.dy - 19, 128, 20)),
      ];
    case 'arrow':
      final angle = (b - a).direction;
      return [
        line(a, b),
        for (final offset in [-.45, .45])
          line(b, b - Offset.fromDirection(angle + offset, 10)),
      ];
    case 'disjoint_channel':
      return [line(a, b), line(c, points[3])];
    case 'cypher':
      return [
        for (var i = 1; i < points.length; i++) line(points[i - 1], points[i]),
      ];
    case 'triangle_pattern':
      return [line(a, c), line(b, points[3])];
    case 'three_drives':
      return [
        for (var i = 1; i < points.length; i++) line(points[i - 1], points[i]),
      ];
    case 'forecast':
      return [line(a, b), horizontal(b.dy, a.dx, b.dx)];
    case 'bars_pattern':
      final source = Rect.fromPoints(a, b);
      final anchor = c;
      final width = max(1.0, source.width);
      final height = max(1.0, source.height);
      final projected = Rect.fromLTWH(anchor.dx, anchor.dy, width, height);
      return [
        Path()..addRect(source),
        Path()..addRect(projected),
        line(
          Offset(source.left, source.bottom),
          Offset(projected.left, projected.bottom),
        ),
      ];
    case 'ghost_feed':
      final delta = b - a;
      final mid = a + delta * .5;
      return [line(a, b), line(mid, b + delta * .35)];
    case 'projection':
      final delta = c - a;
      return [
        line(a, b),
        line(a + delta, b + delta),
        line(a, a + delta),
        line(b, b + delta),
      ];
    case 'sector':
      final radius = max(1.0, (b - a).distance);
      final start = (b - a).direction;
      final end = (c - a).direction;
      var sweep = end - start;
      if (sweep <= 0) sweep += 2 * pi;
      final oval = Rect.fromCircle(center: a, radius: radius);
      return [line(a, b), line(a, c), Path()..addArc(oval, start, sweep)];
    case 'flat_top_bottom':
      return [line(a, b), horizontal(c.dy, a.dx, b.dx)];
    case 'channel':
      // Anchor the opposite rail at C without shifting the time interval.
      final delta = b - a;
      final shift = delta.dx.abs() < 1e-6
          ? Offset(c.dx - a.dx, 0)
          : Offset(0, c.dy - a.dy - delta.dy * (c.dx - a.dx) / delta.dx);
      return [
        line(a, b),
        if (d.original?['showMidline'] != false)
          line(a + shift / 2, b + shift / 2),
        line(a + shift, b + shift),
      ];
    case 'pitchfork':
    case 'schiff_pitchfork':
    case 'modified_schiff_pitchfork':
    case 'inside_pitchfork':
      // The inside fork projects from the midpoint of AB through C.
      final inside = d.tool == 'inside_pitchfork';
      final origin = switch (d.tool) {
        'schiff_pitchfork' => Offset(a.dx, (a.dy + b.dy) / 2),
        'modified_schiff_pitchfork' || 'inside_pitchfork' => (a + b) / 2,
        _ => a,
      };
      final direction = (inside ? c : (b + c) / 2) - origin;
      final end = inside ? a : c;
      return [
        line(b, end),
        for (final o in [origin, b, end]) line(o, edge(o, direction)),
        if (origin != a && !inside) line(a, origin),
      ];
    case 'fib':
    case 'fib_ext':
      final ext = d.tool == 'fib_ext';
      return [
        if (d.original?['showTrendLine'] != false)
          Path()..addPolygon(points, false),
        for (final ratio in levels)
          horizontal(
            y(drawingFibPrice(d, ratio)),
            d.original?['extendLeft'] == true
                ? 0
                : ext
                ? c.dx
                : r.left,
            d.original?['extendRight'] == true ||
                    (ext && d.original?['extendRight'] != false)
                ? w
                : r.right,
          ),
      ];
    case 'fib_channel':
      final delta = b - a;
      final shift = delta.dx.abs() < 1e-6
          ? Offset(c.dx - a.dx, 0)
          : Offset(0, c.dy - a.dy - delta.dy * (c.dx - a.dx) / delta.dx);
      return [
        if (d.original?['showTrendLine'] != false) line(a, b),
        for (final ratio in levels) line(a + shift * ratio, b + shift * ratio),
      ];
    case 'fib_time_zone':
      final interval = b.dx - a.dx;
      return [for (final ratio in levels) vertical(a.dx + interval * ratio)];
    case 'fib_fan':
      return [
        if (d.original?['showTrendLine'] != false) line(a, b),
        for (final ratio in levels)
          line(a, edge(a, Offset(b.dx - a.dx, (b.dy - a.dy) * ratio))),
      ];
    case 'fib_circle':
      return [
        if (d.original?['showTrendLine'] != false) line(a, b),
        for (final ratio in levels)
          Path()..addOval(
            Rect.fromCenter(
              center: a,
              width: (b.dx - a.dx).abs() * 2 * ratio.abs(),
              height: (b.dy - a.dy).abs() * 2 * ratio.abs(),
            ),
          ),
      ];
    case 'gann_fan':
      return [
        for (final ratio in levels)
          line(a, edge(a, Offset(b.dx - a.dx, (b.dy - a.dy) * ratio))),
      ];
    case 'gann_box':
    case 'gann_square':
      // The existing two-anchor drawing model has no independent price/time
      // scale ratio. Keep Gann Square bounded to the same deterministic grid
      // geometry as Gann Box until the chart supplies that scale metadata.
      return [
        for (int i = 0; i <= 8; i++) ...[
          horizontal(r.top + i * r.height / 8, r.left, r.right),
          line(
            Offset(r.left + i * r.width / 8, r.top),
            Offset(r.left + i * r.width / 8, r.bottom),
          ),
        ],
        line(a, b),
        line(Offset(a.dx, b.dy), Offset(b.dx, a.dy)),
      ];
    case 'circle':
      return [Path()..addOval(r)];
    case 'date_range':
      return [vertical(a.dx), vertical(b.dx), horizontal(a.dy, a.dx, b.dx)];
    case 'rect':
    case 'price_range':
    case 'measure':
      return [Path()..addRect(r), if (d.tool == 'measure') line(a, b)];
    case 'short_position':
    case 'long_position':
      return [
        for (final p in points) horizontal(p.dy, a.dx, c.dx),
        line(Offset(a.dx, b.dy), Offset(a.dx, c.dy)),
      ];
    case 'anchored_vwap':
    case 'anchored_vp':
    case 'regression':
      final vwap = d.tool == 'anchored_vwap';
      final start = vwap
          ? d.points.first.time
          : min(d.points.first.time, d.points.last.time);
      final stop = vwap
          ? bars.last.time
          : max(d.points.first.time, d.points.last.time);
      final sample = bars
          .where((bar) => bar.time >= start && bar.time <= stop)
          .toList();
      if (sample.length < 2) return [line(a, b)];
      if (vwap) {
        double sum = 0, vol = 0;
        final path = Path();
        for (final bar in sample) {
          sum += bar.volume * (bar.high + bar.low + bar.close) / 3;
          vol += bar.volume;
          if (vol == 0) continue;
          if (vol == bar.volume) {
            path.moveTo(x(bar.time), y(sum / vol));
          } else {
            path.lineTo(x(bar.time), y(sum / vol));
          }
        }
        return [path];
      }
      if (d.tool == 'anchored_vp') {
        final lo = sample.map((b) => b.low).reduce(min),
            hi = sample.map((b) => b.high).reduce(max);
        final step = max(1e-10, (hi - lo) / 24), bins = List.filled(24, 0.0);
        for (final bar in sample) {
          final low = ((bar.low - lo) / step).floor().clamp(0, 23),
              high = ((bar.high - lo) / step).floor().clamp(0, 23);
          for (var i = low; i <= high; i++) {
            bins[i] += bar.volume / (high - low + 1);
          }
        }
        final peak = bins.reduce(max);
        return [
          if (peak > 0)
            for (int i = 0; i < 24; i++)
              if (bins[i] > 0)
                Path()..addRect(
                  Rect.fromPoints(
                    Offset(r.left, y(lo + step * i)),
                    Offset(
                      r.left + r.width * bins[i] / peak,
                      y(lo + step * (i + 1)),
                    ),
                  ),
                ),
        ];
      }
      final center = (sample.length - 1) / 2,
          mean =
              sample.fold<double>(0, (sum, b) => sum + b.close) / sample.length;
      double xy = 0, xx = 0, sse = 0;
      for (final (i, bar) in sample.indexed) {
        xy += (i - center) * (bar.close - mean);
        xx += (i - center) * (i - center);
      }
      final slope = xy / xx;
      for (final (i, bar) in sample.indexed) {
        final residual = bar.close - mean - (i - center) * slope;
        sse += residual * residual;
      }
      final dev = sqrt(sse / sample.length) * 2;
      return [
        for (final delta in [-dev, 0.0, dev])
          line(
            Offset(r.left, y(mean - center * slope + delta)),
            Offset(r.right, y(mean + center * slope + delta)),
          ),
      ];
    default:
      return [Path()..addPolygon(points, d.tool == 'triangle')];
  }
}
