import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// A snapshot: live accounts mutate their curve list in place. Never retain it
/// as a paint delegate's old data or use its identity as a change detector.
class EquityCurveData {
  EquityCurveData(Iterable<Map<String, dynamic>> rows) {
    final values = <double>[], stamps = <num>[];
    var low = double.infinity, high = double.negativeInfinity;
    for (final row in rows) {
      final value = (row['equity'] as num).toDouble();
      values.add(value);
      stamps.add(row['time'] as num);
      low = math.min(low, value);
      high = math.max(high, value);
    }
    points = List.unmodifiable(values);
    times = List.unmodifiable(stamps);
    minimum = values.isEmpty ? 0 : low;
    maximum = values.isEmpty ? 0 : high;
  }

  late final List<double> points;
  late final List<num> times;
  late final double minimum, maximum;

  bool sameValues(EquityCurveData other) =>
      listEquals(points, other.points) && listEquals(times, other.times);

  /// Keep extrema and endpoints in chronological order for every screen column.
  /// Work is bounded by the source count; the resulting path has <= 4*columns
  /// vertices even for a full 20,000-point account history.
  List<int> sampleIndices(int columns) {
    if (points.isEmpty) return const [];
    columns = math.max(1, columns);
    if (points.length <= columns * 4) {
      return List.generate(points.length, (i) => i, growable: false);
    }
    final result = <int>[];
    for (var bucket = 0; bucket < columns; bucket++) {
      final start = bucket * points.length ~/ columns;
      final end = (bucket + 1) * points.length ~/ columns;
      var lo = start, hi = start;
      for (var i = start + 1; i < end; i++) {
        if (points[i] < points[lo]) lo = i;
        if (points[i] > points[hi]) hi = i;
      }
      result.addAll(({start, lo, hi, end - 1}.toList()..sort()));
    }
    return result;
  }

  Offset at(int index, Size size) => Offset(
    points.length == 1 ? size.width : size.width * index / (points.length - 1),
    maximum == minimum
        ? size.height / 2
        : 10 +
              (size.height - 20) *
                  (maximum - points[index]) /
                  (maximum - minimum),
  );
}

/// Dragging only rebuilds the cursor and caption. The account statistics,
/// data snapshot, and static curve are outside that notification boundary.
class EquityCurvePlot extends StatefulWidget {
  const EquityCurvePlot({
    super.key,
    required this.rows,
    required this.color,
    required this.caption,
    required this.captionStyle,
  });
  final List<Map<String, dynamic>> rows;
  final Color color;
  final String Function(num time, double equity) caption;
  final TextStyle captionStyle;

  @override
  State<EquityCurvePlot> createState() => _EquityCurvePlotState();
}

class _EquityCurvePlotState extends State<EquityCurvePlot> {
  late EquityCurveData data = EquityCurveData(widget.rows);
  final cursor = ValueNotifier<int?>(null);

  @override
  void didUpdateWidget(EquityCurvePlot oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = EquityCurveData(widget.rows);
    if (!data.sameValues(next)) data = next;
  }

  @override
  void dispose() {
    cursor.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (data.points.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, bounds) {
        void select(double dx) {
          if (bounds.maxWidth <= 0) return;
          cursor.value =
              ((data.points.length - 1) * (dx / bounds.maxWidth).clamp(0, 1))
                  .round();
        }

        int index(int? value) =>
            (value ?? data.points.length - 1).clamp(0, data.points.length - 1);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GestureDetector(
              key: const ValueKey('paper-equity-plot'),
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) => select(d.localPosition.dx),
              onHorizontalDragUpdate: (d) => select(d.localPosition.dx),
              child: SizedBox(
                width: bounds.maxWidth,
                height: 80,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    RepaintBoundary(
                      key: const ValueKey('paper-equity-static'),
                      child: CustomPaint(
                        painter: EquityCurvePainter(data, widget.color),
                      ),
                    ),
                    RepaintBoundary(
                      child: ValueListenableBuilder<int?>(
                        valueListenable: cursor,
                        builder: (_, value, _) => CustomPaint(
                          painter: _EquityCursor(
                            data,
                            index(value),
                            widget.color,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            ValueListenableBuilder<int?>(
              valueListenable: cursor,
              builder: (_, value, _) {
                final i = index(value);
                return FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    widget.caption(data.times[i], data.points[i]),
                    style: widget.captionStyle,
                  ),
                );
              },
            ),
          ],
        );
      },
    );
  }
}

class EquityCurvePainter extends CustomPainter {
  EquityCurvePainter(this.data, this.color);
  final EquityCurveData data;
  final Color color;
  Path? _line;
  Size? _size;

  @override
  void paint(Canvas canvas, Size size) {
    if (data.points.isEmpty) return;
    if (_size != size || _line == null) {
      final indices = data.sampleIndices(size.width.ceil());
      final line = Path()..moveTo(0, data.at(0, size).dy);
      for (final i in indices) {
        final point = data.at(i, size);
        line.lineTo(point.dx, point.dy);
      }
      _line = line;
      _size = size;
    }
    canvas.drawPath(
      Path.from(_line!)
        ..lineTo(size.width, size.height)
        ..lineTo(0, size.height)
        ..close(),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color.withValues(alpha: .3), color.withValues(alpha: 0)],
        ).createShader(Offset.zero & size),
    );
    canvas.drawPath(
      _line!,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(EquityCurvePainter oldDelegate) =>
      data != oldDelegate.data || color != oldDelegate.color;
}

class _EquityCursor extends CustomPainter {
  _EquityCursor(this.data, this.index, this.color);
  final EquityCurveData data;
  final int index;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final pt = data.at(index, size);
    canvas.drawLine(
      Offset(pt.dx, 0),
      Offset(pt.dx, size.height),
      Paint()..color = Colors.white30,
    );
    canvas.drawCircle(pt, 4, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_EquityCursor oldDelegate) =>
      data != oldDelegate.data ||
      index != oldDelegate.index ||
      color != oldDelegate.color;
}
