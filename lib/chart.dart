import 'dart:async';
import 'dart:collection';
import 'dart:math';
import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart' show listEquals, mapEquals;
import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/material.dart';
import 'chart_tools.dart';
import 'chart_time.dart';
import 'drawing_geometry.dart';
import 'markets.dart';
import 'pine.dart' show PineSeries;
import 'qt.dart';

const _panelHeaderHeight = 32.0;

Rect _panelPlot(Rect frame) => Rect.fromLTRB(
  frame.left,
  frame.height > _panelHeaderHeight
      ? frame.top + _panelHeaderHeight
      : frame.top,
  frame.right,
  frame.bottom,
);

class ChartView {
  final _paneOrder = <String>[];
  final _paneFractions = <String, double>{};
  Map<String, double> toJson() => Map.of(_paneFractions);
  void restorePaneFractions(dynamic raw) {
    _paneFractions.clear();
    if (raw is Map) {
      for (final entry in raw.entries) {
        final value = entry.value;
        if (entry.key is String &&
            value is num &&
            value.isFinite &&
            value > 0 &&
            value <= 1) {
          _paneFractions[entry.key as String] = value.toDouble();
        }
      }
    }
  }

  final panelRanges = <String, ({double low, double high})>{};
  double spacing = 5, pan = 0;
  bool focusPrice = false;
  String? range;
  int? target;
  Rect? lock;
  ChartDrawing? contextDrawing;
  double? base;
  ScaleMode? mode;
  Map<String, dynamic> viewportJson() => {
    'spacing': spacing,
    'pan': pan,
    'focusPrice': focusPrice,
    'range': range,
    'target': target,
    'base': base,
    'mode': mode?.name,
    if (lock != null)
      'lock': [lock!.left, lock!.top, lock!.right, lock!.bottom],
    'panelRanges': {
      for (final e in panelRanges.entries) e.key: [e.value.low, e.value.high],
    },
  };

  void restoreViewport(dynamic raw) {
    if (raw is! Map) return;
    double? finite(dynamic v) => v is num && v.isFinite ? v.toDouble() : null;
    final savedSpacing = finite(raw['spacing']);
    if (savedSpacing != null && savedSpacing > 0)
      spacing = savedSpacing.clamp(.2, 100);
    pan = finite(raw['pan']) ?? 0;
    focusPrice = raw['focusPrice'] == true;
    range = raw['range'] is String ? raw['range'] : null;
    target = raw['target'] is int ? raw['target'] : null;
    base = finite(raw['base']);
    mode = ScaleMode.values.where((v) => v.name == raw['mode']).firstOrNull;
    lock = null;
    final bounds = raw['lock'];
    if (bounds is List &&
        bounds.length == 4 &&
        bounds.every((v) => finite(v) != null)) {
      final rect = Rect.fromLTRB(
        finite(bounds[0])!,
        finite(bounds[1])!,
        finite(bounds[2])!,
        finite(bounds[3])!,
      );
      if (rect.width > 0 && rect.height > 0) lock = rect;
    }
    panelRanges.clear();
    if (raw['panelRanges'] case final Map ranges) {
      for (final e in ranges.entries) {
        final values = e.value;
        if (e.key is String && values is List && values.length == 2) {
          final low = finite(values[0]), high = finite(values[1]);
          if (low != null && high != null && low < high)
            panelRanges[e.key] = (low: low, high: high);
        }
      }
    }
  }

  void fit(String value) {
    focusPrice = false;
    range = value;
    pan = 0;
    target = null;
  }

  void goTo(int time) {
    target = time;
    range = null;
    spacing = 6;
  }

  void reset() {
    range = null;
    target = null;
    pan = 0;
    spacing = 10;
    focusPrice = true;
    lock = null;
    contextDrawing = null;
    panelRanges.clear();
  }
}

// Logical coordinates count candle slots, including the empty ones at either edge.
class _TimeScale {
  _TimeScale(ChartView view, double width, this.bars, String frame)
    : dx = view.spacing {
    final unit = switch (frame[frame.length - 1]) {
      's' => 1,
      'h' => 3600,
      'D' => 86400,
      'W' => 604800,
      'M' => 2592000,
      _ => 60,
    };
    seconds =
        unit * max(1, int.tryParse(frame.substring(0, frame.length - 1)) ?? 1);
    final length = bars.length;
    final count = width / dx;
    final keep = min(count, min(2, length).toDouble());
    final margin = padding(width) / dx;
    if (view.target case final int target) {
      final i = _index(bars, target).clamp(0, length - 1);
      view.pan = length + margin - i - .5 - count / 2;
      view.target = null;
    }
    view.pan = view.pan.clamp(margin + keep - count, margin + length - keep);
    left = length + margin - view.pan - count;
    first = left.floor().clamp(0, length - 1);
    end = (left + count).ceil().clamp(first + 1, length);
  }

  static double padding(double width) => min(width * .12, 64.0);
  final List<Candle> bars;
  final double dx;
  late final double left;
  late final int first, end, seconds;
  double x(int i) => (i + .5 - left) * dx;
  int slot(double x) => (left + x / dx).floor();
  int index(double x) => slot(x).clamp(first, end - 1);

  int timestamp(int i) {
    final nearest = i.clamp(0, bars.length - 1);
    return bars[nearest].time + (i - nearest) * seconds;
  }

  int position(int stamp) {
    if (stamp < bars.first.time) {
      return ((stamp - bars.first.time) / seconds).round();
    }
    if (stamp > bars.last.time) {
      return bars.length - 1 + ((stamp - bars.last.time) / seconds).round();
    }
    return _index(bars, stamp);
  }
}

int _index(List<Candle> bars, int time) {
  var left = 0, right = bars.length;
  while (left < right) {
    final mid = (left + right) ~/ 2;
    if (bars[mid].time < time) {
      left = mid + 1;
    } else {
      right = mid;
    }
  }
  return left;
}

String candleCountdown(int seconds) {
  if (seconds <= 0) return '';
  String pad(int n) => n.toString().padLeft(2, '0');
  final days = seconds ~/ 86400;
  return [
    if (days > 0) '${days}d ',
    if (seconds >= 3600) '${pad(seconds ~/ 3600 % 24)}:',
    '${pad(seconds ~/ 60 % 60)}:${pad(seconds % 60)}',
  ].join();
}

class _CandleClock extends StatefulWidget {
  const _CandleClock(this.end, this.color);
  final int end;
  final Color color;
  @override
  State<_CandleClock> createState() => _CandleClockState();
}

class _CandleClockState extends State<_CandleClock> {
  late final Timer timer;
  int get remaining =>
      widget.end - DateTime.now().millisecondsSinceEpoch ~/ 1000;
  @override
  void initState() {
    super.initState();
    timer = Timer.periodic(const Duration(seconds: 1), (_) {
      setState(() {});
    });
  }

  @override
  void dispose() {
    timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = candleCountdown(remaining);
    if (text.isEmpty) return const SizedBox.shrink();
    return ColoredBox(
      color: widget.color,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 1),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            text,
            semanticsLabel: 'Candle closes in $text',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.w600,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ),
    );
  }
}

class PricePane extends StatefulWidget {
  const PricePane({
    super.key,
    required this.instrument,
    required this.frame,
    required this.bars,
    required this.series,
    required this.panels,
    required this.drawings,
    required this.style,
    required this.grid,
    required this.positions,
    this.pendingLimits = const [],
    this.onLimitCancel,
    this.onBracketChanged,
    this.onPositionClose,
    this.onPaneSizesChanged,
    this.candleEnd,
    this.isActive = true,
    this.volumeOpacity = 42,
    this.independentScales = const {},
    required this.view,
    required this.onOlder,
    required this.onAutoScaleChanged,
    this.onDrawing,
    this.onEdit,
    this.onMove,
    this.selectedDrawing,
    this.onDeselect,
    this.trendGuide,
    this.onContextMenu,
    this.onPriceActions,
    this.onTimeScaleMenu,
    this.timezone = 'UTC',
    this.choose,
    this.scaleMode = ScaleMode.regular,
    this.autoScale = true,
    this.monochrome = true,
    this.crosshair = false,
    this.magnet = false,
    this.drawingTool,
    this.drawingDefaults,
    this.snap45 = false,
    this.study,
    this.onQtAction,
    this.events = const [],
    this.onEventTap,
  });
  final bool isActive;
  final Instrument instrument;
  final int? candleEnd;
  final double volumeOpacity;
  final Map<String, String> independentScales;
  final String frame, style, timezone;
  final VoidCallback? onTimeScaleMenu;
  final List<Candle> bars;
  final Map<String, List<double?>> series, panels;
  final List<ChartDrawing> drawings;
  final List<Map<String, dynamic>> positions;
  final List<Map<String, dynamic>> pendingLimits;
  final ValueChanged<String>? onLimitCancel;
  final void Function(String positionId, String field, double price)?
  onBracketChanged;
  final ValueChanged<String>? onPositionClose;
  final VoidCallback? onPaneSizesChanged;
  final ChartView view;
  final VoidCallback onOlder;
  final ValueChanged<bool> onAutoScaleChanged;
  final ValueChanged<ChartDrawing>? onDrawing, onEdit;
  final ChartDrawing? selectedDrawing;
  final VoidCallback? onDeselect;
  final Widget Function(int step, VoidCallback? confirm)? trendGuide;
  final void Function(ChartDrawing original, ChartDrawing moved)? onMove;
  final void Function(int index, double price)? onContextMenu, onPriceActions;
  final ValueChanged<int>? choose;
  final ScaleMode scaleMode;
  final bool autoScale, crosshair, magnet, grid, monochrome;
  final QtStudy? study;
  final ValueChanged<QtAction>? onQtAction;
  final List<ChartEventMarker> events;
  final ValueChanged<ChartEventMarker>? onEventTap;
  final String? drawingTool;
  final DrawingDefaults? drawingDefaults;
  final bool snap45;
  @override
  State<PricePane> createState() => _PricePaneState();
}

class ChartEventMarker {
  const ChartEventMarker({
    required this.id,
    required this.time,
    required this.title,
    required this.currency,
    required this.impact,
    required this.timezone,
    this.actual,
    this.forecast,
    this.previous,
    this.comment,
  });

  final String id, title, currency, impact, timezone;
  final int time;
  final String? actual, forecast, previous;
  final String? comment;
}

typedef _PanelGroup = ({String name, Map<String, List<double?>> plots});

class _PricePaneState extends State<PricePane>
    with SingleTickerProviderStateMixin {
  final _labels = _ChartLabels();
  late final AnimationController _inertia = AnimationController.unbounded(
    vsync: this,
  );
  int? _redrawId;
  bool _panned = false;

  // Pointer events can arrive more often than display refresh. Apply their latest
  // state immediately, but schedule at most one widget rebuild per display frame.
  void _redraw(VoidCallback update) {
    update();
    if (_redrawId != null || !mounted) return;
    _redrawId = SchedulerBinding.instance.scheduleFrameCallback((_) {
      _redrawId = null;
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    if (_redrawId case final id?)
      SchedulerBinding.instance.cancelFrameCallbackWithId(id);
    _inertia.dispose();
    _labels.dispose();
    super.dispose();
  }

  void _fling(double velocity, double width) {
    if (!widget.isActive ||
        MediaQuery.maybeOf(context)?.disableAnimations == true ||
        velocity.abs() < 400)
      return;
    final origin = view.pan;
    final count = width / view.spacing;
    final margin = _TimeScale.padding(width) / view.spacing;
    final keep = min(count, min(2, widget.bars.length).toDouble());
    final minimum = margin + keep - count;
    final maximum = margin + widget.bars.length - keep;
    void advance() {
      if (!mounted || !widget.isActive) {
        _inertia.stop();
        return;
      }
      final next = origin + _inertia.value;
      _redraw(() => view.pan = next.clamp(minimum, maximum));
      if (next <= minimum || next >= maximum) {
        _inertia.stop();
        if (next >= maximum) widget.onOlder();
      }
    }

    _inertia.stop();
    _inertia.value = 0;
    _inertia.addListener(advance);
    _inertia
        .animateWith(
          FrictionSimulation(
            .0001,
            0,
            velocity.clamp(-3200.0, 3200.0) / view.spacing,
            // Keep stopping precision constant in pixels at every zoom level.
            tolerance: Tolerance(
              distance: .5 / view.spacing,
              velocity: 8 / view.spacing,
            ),
          ),
        )
        .whenCompleteOrCancel(() => _inertia.removeListener(advance));
  }

  String? activePane;
  String? axisPane;
  ({double low, double high})? initialPanelRange;
  double dividerOffset = 0;
  Offset? cross, down;
  final touches = <int, Offset>{};
  Offset focal = Offset.zero;
  double anchor = 0;
  Rect? initialBounds;
  bool menuCandidate = false;
  ChartDrawing? moving, preview;
  int handle = -1;
  List<ChartPoint> draft = [];
  ({
    String id,
    String field,
    double price,
    double y,
    double start,
    int pointer,
  })?
  bracket;
  (String, String)? selectedLevel;
  int tradePage = 0;
  ChartPoint? pendingAnchor;
  Offset? placementCursor;
  List<Offset>? placementOffsets;
  bool axis = false, timeAxis = false, painting = false;
  double initial = 5;
  ChartView get view => widget.view;
  @override
  void didUpdateWidget(PricePane old) {
    super.didUpdateWidget(old);
    if (!widget.isActive ||
        old.view != view ||
        old.drawingTool != widget.drawingTool ||
        old.instrument.key != widget.instrument.key ||
        old.frame != widget.frame)
      _inertia.stop();
    if (old.bars.lastOrNull?.time != widget.bars.lastOrNull?.time ||
        widget.onBracketChanged == null ||
        widget.choose != null ||
        old.instrument.key != widget.instrument.key ||
        old.frame != widget.frame) {
      bracket = null;
      selectedLevel = null;
    }
    if (old.drawingTool != widget.drawingTool ||
        (old.trendGuide == null) != (widget.trendGuide == null) ||
        old.instrument.key != widget.instrument.key ||
        old.frame != widget.frame ||
        old.crosshair != widget.crosshair ||
        (old.choose == null) != (widget.choose == null) ||
        old.view != view) {
      activePane = null;
      draft = [];
      pendingAnchor = null;
      placementCursor = null;
      placementOffsets = null;
      cross = null;
      menuCandidate = false;
      painting = false;
      moving = preview = null;
    }
    if (old.bars.isNotEmpty &&
        widget.bars.isNotEmpty &&
        old.bars.last.time != widget.bars.last.time) {
      if (view.pan > 0 && view.range == null && old.view == view) {
        view.pan += max(
          0,
          widget.bars.length - _index(widget.bars, old.bars.last.time) - 1,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final bars = widget.bars;
      if (bars.isEmpty) return const SizedBox.shrink();
      final w = max(1.0, c.maxWidth - (c.maxWidth < 210 ? 52 : 72)),
          h = max(20.0, c.maxHeight - 22);
      final right = w - _TimeScale.padding(w);
      if (view.range case final String range) {
        final last = DateTime.fromMillisecondsSinceEpoch(
          bars.last.time * 1000,
          isUtc: true,
        );
        final n = int.tryParse(range[0]) ?? 0;
        final since = switch (range) {
          'YTD' => DateTime.utc(last.year),
          'All' => DateTime.fromMillisecondsSinceEpoch(
            bars.first.time * 1000,
            isUtc: true,
          ),
          _ when range.endsWith('D') => last.subtract(Duration(days: n)),
          _ => DateTime.utc(
            last.year,
            last.month - (range.endsWith('Y') ? 12 * n : n),
            last.day,
            last.hour,
            last.minute,
          ),
        };
        view.spacing =
            right /
            max(
              1,
              bars.length - _index(bars, since.millisecondsSinceEpoch ~/ 1000),
            );
      }
      final time = _TimeScale(view, w, bars, widget.frame);
      final first = time.first, end = time.end;
      final groups = <String, _PanelGroup>{};
      for (final e in widget.panels.entries) {
        final name = e.value is PineSeries
            ? (e.value as PineSeries).title
            : e.key.startsWith('BB ')
            ? 'Bollinger Bands'
            : e.key.startsWith('MACD')
            ? 'MACD'
            : e.key.startsWith('Stochastic')
            ? 'Stochastic'
            : e.key;
        final group = groups['plot:$name'] ??= (name: name, plots: {});
        group.plots[e.key] = e.value;
      }
      final rows = widget.study?.rows.length ?? 0;
      final preferred = <String, double>{
        if (rows > 0)
          'qt': 38.0 + rows * (12 + 8 * widget.study!.display.plotSize),
        for (final id in groups.keys) id: max(44.0, h * .21),
      };
      final order = view._paneOrder, fractions = view._paneFractions;
      order.removeWhere((id) => !preferred.containsKey(id));
      view.panelRanges.removeWhere((id, _) => !preferred.containsKey(id));
      order.addAll(preferred.keys.where((id) => !order.contains(id)));
      if (!order.contains(activePane)) activePane = null;

      // Compress only the space above each minimum when rotating or adding plots.
      final minPrice = min(96.0, h * .5);
      final minPanel = min(44.0, (h - minPrice) / (order.length + .5));
      final extra = <String, double>{
        for (final id in order)
          id: max(0.0, (fractions[id] ?? preferred[id]! / h) * h - minPanel),
      };
      final requested = extra.values.fold(0.0, (a, b) => a + b);
      final limit = fractions.isEmpty ? h * .5 : h - minPrice;
      final available = max(0.0, limit - minPanel * order.length);
      final factor = requested > available ? available / requested : 1.0;
      final areas = <String, Rect>{};
      var bottom = h;
      for (final id in order.reversed) {
        final top = bottom - (minPanel + extra[id]! * factor);
        areas[id] = Rect.fromLTRB(0, top, w, bottom);
        bottom = top;
      }
      final height = bottom;
      var low = bars[first].low, high = bars[first].high;
      for (int i = first; i < end; i++) {
        low = min(low, bars[i].low);
        high = max(high, bars[i].high);
      }
      final mode = widget.scaleMode == ScaleMode.log && low <= 0
          ? ScaleMode.regular
          : widget.scaleMode;
      if (widget.autoScale || view.mode != mode) view.lock = null;
      view.mode = mode;
      if (view.lock == null) {
        view.base = bars[first].close == 0 ? 1 : bars[first].close;
      }
      final base = view.base!;
      for (final e in widget.series.entries) {
        if (view.focusPrice) break;
        if (e.key == 'Volume' || widget.independentScales.containsKey(e.key)) {
          continue;
        }
        for (int i = first; i < end; i++) {
          final v = e.value.elementAtOrNull(i);
          if (v == null || !v.isFinite || mode == ScaleMode.log && v <= 0) {
            continue;
          }
          low = min(low, v);
          high = max(high, v);
        }
      }
      for (final order in widget.pendingLimits) {
        final price = (order['price'] as num).toDouble();
        low = min(low, price);
        high = max(high, price);
      }
      for (final p in widget.positions) {
        for (final key in ['entryPrice', 'stopLossPrice', 'takeProfitPrice']) {
          final value = p[key];
          if (value is num && value.isFinite && value > 0) {
            low = min(low, value.toDouble());
            high = max(high, value.toDouble());
          }
        }
      }
      low = transformPrice(low, base, mode);
      high = transformPrice(high, base, mode);
      final span = max(high - low, max(high.abs() * .00001, 1e-9));
      final above = min(height * .38, max(48.0, height * .16));
      final below = min(height * .36, max(8.0, height * .09));
      final perPixel = span / (height - above - below);
      final bounds =
          view.lock ??
          Rect.fromLTRB(0, low - perPixel * below, w, high + perPixel * above);
      if (!widget.autoScale) view.lock = bounds;
      int index(Offset p) => time.index(p.dx);
      double raw(double y) =>
          inversePrice(bounds.bottom - y / height * bounds.height, base, mode);
      ChartPoint point(Offset p) {
        final b = bars[index(p)], price = raw(p.dy.clamp(0, height));
        final slot = time.slot(p.dx);
        return ChartPoint(
          time.timestamp(slot),
          widget.magnet && slot == index(p)
              ? [b.low, b.high, b.open, b.close].reduce(
                  (a, b) => (a - price).abs() < (b - price).abs() ? a : b,
                )
              : price,
        );
      }

      final tool = widget.drawingTool;
      final guided = tool != null && widget.trendGuide != null;
      Offset project(ChartPoint p) => Offset(
        time.x(time.position(p.time)),
        (bounds.bottom - transformPrice(p.price, base, mode)) /
            bounds.height *
            height,
      );
      ChartPoint anchorPoint(Offset p, {ChartPoint? pivot}) {
        if (!widget.snap45 || !supportsDrawing45(tool) || pivot == null) {
          return point(p);
        }
        final origin = project(pivot);
        final delta = p - origin;
        if (delta.distanceSquared == 0) return point(p);
        final angle = (delta.direction / (pi / 4)).round() * pi / 4;
        final end = origin + Offset.fromDirection(angle, delta.distance);
        final slot = time.slot(end.dx);
        // Quantizing time to bars must not break the screen-space angle.
        final dy = cos(angle).abs() < .001
            ? end.dy
            : origin.dy + (time.x(slot) - origin.dx) * tan(angle);
        final price = raw(dy);
        return price.isFinite
            ? ChartPoint(time.timestamp(slot), price)
            : point(p);
      }

      if (guided && pendingAnchor != null && draft.length == 1) {
        pendingAnchor = anchorPoint(
          project(pendingAnchor!),
          pivot: draft.single,
        );
      }
      final cursor = pendingAnchor;
      final guideCross = cursor == null
          ? null
          : Offset(
              time.x(time.position(cursor.time)),
              (bounds.bottom - transformPrice(cursor.price, base, mode)) /
                  bounds.height *
                  height,
            );
      final brush = tool == 'brush' || tool == 'highlighter';
      final selecting = widget.choose != null;
      ChartDrawing? placement;
      if (guided && (draft.isNotEmpty || cursor != null)) {
        final center =
            guideCross ??
            Offset(
              time.x(time.position(draft.last.time)),
              (bounds.bottom - transformPrice(draft.last.price, base, mode)) /
                  bounds.height *
                  height,
            );
        final provisional = <ChartPoint>[...draft, ?cursor];
        final required = drawingPointCount(tool);
        // Give the tool its real geometry on the first touch. Suggested anchors
        // remain provisional and never enter undo, storage or the committed draft.
        // Seed once per drawing, in screen space. Reversing suggestions at the
        // plot edges on every frame made the first Fib jump while positioning.
        // Circle radii and extension ratios amplify the anchor span, so keep
        // their initial footprint smaller than an ordinary two-point tool.
        placementOffsets ??= (() {
          final circle = tool == 'fib_circle';
          final dx = min(circle ? 28.0 : 72.0, w * (circle ? .09 : .22));
          final dy = min(circle ? 28.0 : 64.0, height * .14);
          final sx = center.dx < w / 2 ? 1.0 : -1.0;
          final sy = center.dy < height / 2 ? 1.0 : -1.0;
          final diagonal = widget.snap45 && supportsDrawing45(tool);
          final span = min(dx, dy);
          return [
            Offset.zero,
            for (var i = 1; i < required; i++)
              switch (tool) {
                'long_position' => Offset(sx * 56 * i, i == 1 ? 42 : -68),
                'short_position' => Offset(sx * 56 * i, i == 1 ? -42 : 68),
                _ => Offset(
                  sx * (diagonal ? span : dx) * i,
                  sy * (diagonal ? span : dy) * (i.isOdd ? 1 : -.7),
                ),
              },
          ];
        })();
        for (var i = provisional.length; i < required; i++) {
          final suggested =
              center + placementOffsets![i] - placementOffsets![draft.length];
          provisional.add(
            anchorPoint(
              Offset(
                suggested.dx.clamp(8.0, max(8.0, w - 8)),
                suggested.dy.clamp(8.0, max(8.0, height - 8)),
              ),
              pivot: i == 1 ? provisional.first : null,
            ),
          );
        }
        final previewDrawing = ChartDrawing(tool, provisional);
        placement = widget.drawingDefaults?.apply(previewDrawing) ?? previewDrawing;
      }
      final painter = _Plot(
        widget,
        time,
        Size(w, height),
        h,
        areas,
        bounds,
        base,
        mode,
        groups,
        guided ? guideCross : cross,
        draft,
        moving,
        preview,
        placement,
        _labels,
        widget.events,
      );
      void finish() {
        if (draft.isEmpty || tool == null) return;
        final factoryDrawing = ChartDrawing(tool, draft);
        final defaults = widget.drawingDefaults?.apply(factoryDrawing) ?? factoryDrawing;
        final d = guided && widget.snap45 && supportsDrawing45(tool)
            ? ChartDrawing(
                tool,
                draft,
                color: defaults.color,
                width: defaults.width,
                style: defaults.style,
                original: {...?defaults.original, 'snap45': true},
              )
            : defaults;
        _redraw(() {
          draft = [];
          pendingAnchor = null;
          placementCursor = null;
          placementOffsets = null;
        });
        widget.onDrawing?.call(d);
      }

      void positionAnchor(Offset p) {
        final cursor = Offset(p.dx.clamp(0.0, w), p.dy.clamp(0.0, height));
        final next = anchorPoint(
          cursor,
          pivot: draft.length == 1 ? draft.single : null,
        );
        if (next.price.isFinite) _redraw(() => pendingAnchor = next);
      }

      void confirmAnchor() {
        final next = pendingAnchor;
        if (next == null || draft.lastOrNull == next) return;
        // Promote exactly the visible suggestion. Clearing the pending anchor
        // here collapsed/reseeded the preview between placement stages.
        final following =
            placement != null && draft.length + 1 < placement.points.length
            ? placement.points[draft.length + 1]
            : null;
        _redraw(() {
          if (placement != null) {
            final origin = project(placement.points.first);
            placementOffsets = [
              for (final p in placement.points) project(p) - origin,
            ];
          }
          draft = [...draft, next];
          pendingAnchor = following;
          placementCursor = following == null
              ? null
              : Offset(painter.at(following.time), painter.y(following.price));
        });
        if (tool != null && draft.length == drawingPointCount(tool)) finish();
      }

      void focusPane(Offset p) {
        if (selecting || tool != null) return;
        final id = areas.entries
            .where((e) => e.value.contains(p))
            .firstOrNull
            ?.key;
        if (id != activePane) _redraw(() => activePane = id);
      }

      void inspect(Offset p) {
        final px = p.dx.clamp(0.0, w);
        final x = time.x(selecting ? index(p) : time.slot(px));
        _redraw(() => cross = Offset(x.clamp(0.0, w), p.dy.clamp(0.0, h)));
      }

      void dismissInspection() {
        if (cross != null || selectedLevel != null) {
          _redraw(() {
            cross = null;
            selectedLevel = null;
          });
        }
        if (widget.selectedDrawing != null) widget.onDeselect?.call();
      }

      void lockScale(Rect range) {
        final unlock = view.lock == null && widget.autoScale;
        view.lock = range;
        if (unlock) widget.onAutoScaleChanged(false);
      }

      final chart = ClipRect(
        child: Listener(
          onPointerDown: (e) {
            _inertia.stop();
            // Scale can end and restart as fingers join or leave a pinch.
            touches[e.pointer] = e.localPosition;
            focal =
                touches.values.reduce((a, b) => a + b) /
                touches.length.toDouble();
            if (touches.length > 1) {
              menuCandidate = false;
              down = null;
              _redraw(() {
                moving = preview = null;
                painting = false;
                if (brush) draft = [];
              });
              return;
            }
            down = e.localPosition;
            if (guided) {
              placementCursor =
                  guideCross ?? e.localPosition - const Offset(0, 64);
            }
            focusPane(down!);
            menuCandidate =
                !selecting &&
                tool == null &&
                (Offset.zero & painter.plot).contains(down!);
            if (selecting && down!.dx < w) inspect(down!);
          },
          onPointerMove: (e) {
            final previousPointer = touches[e.pointer] ?? e.localPosition;
            touches[e.pointer] = e.localPosition;
            if (tool != null && !brush && touches.length == 1) {
              final pointer = Offset(
                e.localPosition.dx.clamp(0.0, w),
                e.localPosition.dy.clamp(0.0, height),
              );
              if (guided) {
                placementCursor =
                    (placementCursor ?? pointer - const Offset(0, 64)) +
                    e.localPosition -
                    previousPointer;
                placementCursor = Offset(
                  placementCursor!.dx.clamp(0.0, w),
                  placementCursor!.dy.clamp(0.0, height),
                );
                positionAnchor(placementCursor!);
              } else {
                _redraw(() => cross = pointer);
              }
            }
            if (activePane != null && e.localPosition.dy < height) {
              _redraw(() => activePane = null);
            }
            if (down != null && (e.localPosition - down!).distance > 8) {
              menuCandidate = false;
            }
          },
          onPointerUp: (e) {
            touches.remove(e.pointer);
            if (touches.length == 1) focal = touches.values.single;
          },
          onPointerCancel: (e) => _redraw(() {
            touches.remove(e.pointer);
            menuCandidate = false;
            down = null;
            cross = null;
            moving = preview = null;
            painting = false;
            if (brush) draft = [];
          }),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            dragStartBehavior: DragStartBehavior.down,
            onDoubleTap:
                selecting ||
                    cross != null ||
                    widget.selectedDrawing != null ||
                    selectedLevel != null ||
                    (areas.isEmpty &&
                        (tool != null ||
                            widget.positions.isNotEmpty ||
                            widget.pendingLimits.isNotEmpty ||
                            widget.drawings.isNotEmpty ||
                            widget.crosshair))
                ? null
                : () {
                    final origin = down;
                    if (origin != null && origin.dx >= w && origin.dy < h) {
                      final id = areas.entries
                          .where(
                            (e) =>
                                origin.dy >= e.value.top &&
                                origin.dy <= e.value.bottom,
                          )
                          .firstOrNull
                          ?.key;
                      if (id != null) {
                        _redraw(() => view.panelRanges.remove(id));
                        return;
                      }
                    }
                    if (tool != null ||
                        selecting ||
                        widget.positions.isNotEmpty ||
                        widget.pendingLimits.isNotEmpty ||
                        widget.drawings.isNotEmpty ||
                        widget.crosshair)
                      return;
                    _redraw(() {
                      view.reset();
                      cross = null;
                    });
                    if (!widget.autoScale) widget.onAutoScaleChanged(true);
                  },
            onTapUp: (e) {
              final p = e.localPosition;
              if (!selecting && tool == null && widget.onEventTap != null) {
                final marker = widget.events.where((event) {
                  final x = painter.at(event.time);
                  return x >= 0 && x <= w && (p - Offset(x, 13)).distance <= 13;
                }).firstOrNull;
                if (marker != null) {
                  widget.onEventTap!(marker);
                  return;
                }
              }
              if (selectedLevel != null) {
                dismissInspection();
                return;
              }
              if (p.dx >= w || p.dy >= h) {
                if (selecting) _redraw(() => cross = null);
                if (!selecting && tool == null) dismissInspection();
                return;
              }
              if (p.dy >= height) {
                if (!selecting && tool == null) dismissInspection();
                return;
              }
              if (selecting) {
                widget.choose!(index(p));
                return;
              }
              if (tool != null) {
                if (brush) return;
                if (guided) {
                  if (pendingAnchor == null) {
                    positionAnchor(p - const Offset(0, 64));
                  } else {
                    confirmAnchor();
                  }
                  return;
                }
                final next = point(p);
                if (tool == 'path' &&
                    draft.length >= 2 &&
                    draft.last.time == next.time) {
                  finish();
                  return;
                }
                _redraw(() => draft = [...draft, next]);
                if (tool != 'path' && draft.length >= drawingPointCount(tool)) {
                  finish();
                }
                return;
              }
              if (widget.onEdit != null) {
                for (final d in widget.drawings.reversed) {
                  if (painter.hit(d, p)) {
                    if (cross != null) _redraw(() => cross = null);
                    widget.onEdit!(d);
                    return;
                  }
                }
              }
              dismissInspection();
            },
            onLongPressStart: brush || guided
                ? null
                : (e) {
                    final p = e.localPosition;
                    if (p.dy >= h && widget.onTimeScaleMenu != null) {
                      menuCandidate = false;
                      widget.onTimeScaleMenu!();
                      return;
                    }
                    if (p.dx < w && p.dy < h) inspect(p);
                  },
            onLongPressMoveUpdate: brush || guided
                ? null
                : (e) {
                    focusPane(e.localPosition);
                    inspect(e.localPosition);
                  },
            onLongPressEnd: brush || guided
                ? null
                : (e) {
                    if (selecting) _redraw(() => cross = null);
                    final p = e.localPosition;
                    if (menuCandidate &&
                        widget.onContextMenu != null &&
                        (Offset.zero & painter.plot).contains(p)) {
                      view.contextDrawing = widget.drawings.reversed
                          .where((d) => painter.hit(d, p))
                          .firstOrNull;
                      widget.onContextMenu!(index(p), raw(p.dy));
                    }
                    menuCandidate = false;
                  },
            onScaleStart: (e) {
              _inertia.stop();
              _panned = false;
              final origin = down ?? e.localFocalPoint;
              final single = down != null && e.pointerCount == 1;
              axis =
                  single &&
                  (tool == null || brush) &&
                  origin.dx >= w &&
                  !widget.positions.any(
                    (position) =>
                        ['entryPrice', 'stopLossPrice', 'takeProfitPrice'].any((
                          field,
                        ) {
                          final price = position[field];
                          return price is num &&
                              (painter.y(price) - origin.dy).abs() <= 13;
                        }),
                  );
              timeAxis =
                  single && (tool == null || brush) && !axis && origin.dy >= h;
              axisPane = axis && origin.dy < h
                  ? areas.entries
                        .where(
                          (e) =>
                              origin.dy >= e.value.top &&
                              origin.dy <= e.value.bottom,
                        )
                        .firstOrNull
                        ?.key
                  : null;
              if (axisPane case final id?) {
                initialPanelRange = painter.panelRange(id);
              }
              initial = view.spacing;
              anchor = view.pan + (right - focal.dx) / initial;
              initialBounds = view.lock ?? bounds;
              painting = single && brush && !axis && origin.dy < height;
              moving = preview = null;
              if (!axis &&
                  origin.dy < height &&
                  single &&
                  tool == null &&
                  !selecting &&
                  !widget.crosshair &&
                  cross == null &&
                  widget.onMove != null) {
                for (final d in widget.drawings.reversed) {
                  if (d.locked || !painter.hit(d, origin)) continue;
                  moving = d;
                  handle = d.points.length > 7
                      ? -1
                      : d.points.indexWhere(
                          (p) =>
                              (Offset(painter.at(p.time), painter.y(p.price)) -
                                      origin)
                                  .distance <=
                              14,
                        );
                  break;
                }
              }
              if (painting) draft = [point(origin)];
            },
            onScaleUpdate: (e) {
              final pos = e.localFocalPoint;
              // Guided placement applies raw pointer deltas above, preserving
              // the cursor's offset when a new finger drag begins elsewhere.
              if (guided && e.pointerCount == 1) return;
              if (moving case final original?) {
                final delta = pos - down!;
                final shift = time.slot(pos.dx) - time.slot(down!.dx);
                final points = <ChartPoint>[];
                for (final (i, p) in original.points.indexed) {
                  if (handle >= 0) {
                    final start = Offset(
                      painter.at(p.time),
                      painter.y(p.price),
                    );
                    if (i != handle) {
                      points.add(p);
                    } else if (supportsDrawing45(original.tool) &&
                        original.original?['snap45'] == true &&
                        original.points.length == 2) {
                      final other = original.points[1 - i];
                      final pivot = Offset(
                        painter.at(other.time),
                        painter.y(other.price),
                      );
                      final vector = start + delta - pivot;
                      final angle =
                          (vector.direction / (pi / 4)).round() * pi / 4;
                      final end =
                          pivot + Offset.fromDirection(angle, vector.distance);
                      final slot = time.slot(end.dx);
                      final dy = cos(angle).abs() < .001
                          ? end.dy
                          : pivot.dy + (time.x(slot) - pivot.dx) * tan(angle);
                      points.add(ChartPoint(time.timestamp(slot), raw(dy)));
                    } else {
                      points.add(point(start + delta));
                    }
                    continue;
                  }
                  final target = time.position(p.time) + shift;
                  final value = raw(painter.y(p.price) + delta.dy);
                  if (!value.isFinite) return;
                  points.add(ChartPoint(time.timestamp(target), value));
                }
                _redraw(() {
                  preview = original.withPoints(points);
                  cross = Offset(
                    pos.dx.clamp(0.0, w),
                    pos.dy.clamp(0.0, height),
                  );
                });
                return;
              }
              if (axis) {
                if (axisPane case final id?) {
                  final range = initialPanelRange;
                  if (range == null) return;
                  final area = _panelPlot(areas[id]!);
                  final extent = range.high - range.low;
                  final next =
                      (extent * exp((pos.dy - focal.dy) * 2 / area.height))
                          .clamp(extent * .001, extent * 1000);
                  final ratio = ((focal.dy - area.top) / area.height).clamp(
                    0.0,
                    1.0,
                  );
                  final high = range.high + ratio * (next - extent);
                  _redraw(
                    () => view.panelRanges[id] = (low: high - next, high: high),
                  );
                  return;
                }
                if (focal.dy >= height) return;
                final r = initialBounds!;
                final half =
                    (r.height * .5 * exp((pos.dy - focal.dy) * 2 / height))
                        .clamp(span * .001, span * 100);
                final top =
                    r.bottom - focal.dy / height * (r.height - 2 * half);
                _redraw(
                  () => lockScale(Rect.fromLTRB(0, top - 2 * half, w, top)),
                );
                return;
              }
              if (tool != null && !brush) {
                _redraw(
                  () => cross = Offset(
                    pos.dx.clamp(0.0, w),
                    pos.dy.clamp(0.0, height),
                  ),
                );
                return;
              }
              if (painting) {
                final next = point(pos);
                if (draft.last != next && draft.length < 4096) {
                  _redraw(() => draft.add(next));
                }
                return;
              }
              if (!timeAxis &&
                  e.pointerCount == 1 &&
                  (widget.crosshair || selecting || cross != null)) {
                focusPane(pos);
                inspect(pos);
                return;
              }
              _panned = e.pointerCount == 1 && !timeAxis;
              _redraw(() {
                cross = null;
                view.range = null;
                final scale = timeAxis
                    ? exp((focal.dx - pos.dx) * 2 / w)
                    : e.scale;
                view.spacing = (initial * scale).clamp(
                  min(initial, min(.5, w / bars.length)),
                  max(40.0, initial),
                );
                if (!timeAxis) {
                  view.pan = anchor - (right - pos.dx) / view.spacing;
                }
                final dy = pos.dy - focal.dy;
                if (e.pointerCount == 1 &&
                    focal.dy < height &&
                    (view.lock != null || dy.abs() > 6)) {
                  final r = initialBounds!;
                  lockScale(r.shift(Offset(0, dy * r.height / height)));
                }
              });
            },
            onScaleEnd: (e) {
              if (tool != null && !brush) {
                if (cross != null) _redraw(() => cross = null);
                return;
              }
              if (moving case final original?) {
                final moved = preview;
                _redraw(() {
                  moving = preview = null;
                  cross = null;
                });
                if (moved != null) widget.onMove?.call(original, moved);
                return;
              }
              if (painting) {
                painting = false;
                if (draft.length > 1) finish();
                return;
              }
              if (selecting) _redraw(() => cross = null);
              if (_panned &&
                  !axis &&
                  !timeAxis &&
                  !selecting &&
                  !widget.crosshair &&
                  cross == null) {
                _fling(e.velocity.pixelsPerSecond.dx, w);
              }
              if (!axis &&
                  !selecting &&
                  !widget.crosshair &&
                  e.pointerCount == 0 &&
                  _TimeScale(view, w, bars, widget.frame).first == 0) {
                widget.onOlder();
              }
            },
            child: Stack(
              alignment: Alignment.topLeft,
              fit: StackFit.expand,
              children: [
                RepaintBoundary(
                  child: CustomPaint(size: c.biggest, painter: painter),
                ),
                if (guided)
                  widget.trendGuide!(
                    draft.length * 2 + (cursor == null ? 1 : 2),
                    cursor == null ? null : confirmAnchor,
                  ),
              ],
            ),
          ),
        ),
      );
      final hideControls = areas.isEmpty || selecting || tool != null;
      final active = activePane;
      final indexOfActive = order.indexWhere((id) => id == active);
      void move(int direction) => _redraw(() {
        order.insert(indexOfActive + direction, order.removeAt(indexOfActive));
        cross = null;
      });

      Widget divider(int i, String id) {
        final area = areas[id]!;
        final above = i == 0 ? null : areas[order[i - 1]]!;
        final radius = min(8.0, minPanel / 4);
        return Positioned(
          key: ValueKey('pane-divider-$id'),
          left: 0,
          right: 0,
          top: area.top - radius,
          height: 2 * radius,
          child: MouseRegion(
            cursor: SystemMouseCursors.resizeUpDown,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              dragStartBehavior: DragStartBehavior.down,
              onVerticalDragStart: (e) {
                dividerOffset = e.globalPosition.dy - area.top;
                _redraw(() {
                  activePane = id;
                  cross = null;
                });
              },
              onVerticalDragUpdate: (e) {
                final lower = above == null ? minPrice : above.top + minPanel;
                final split = (e.globalPosition.dy - dividerOffset).clamp(
                  lower,
                  max(lower, area.bottom - minPanel),
                );
                _redraw(() {
                  for (final entry in areas.entries) {
                    fractions[entry.key] = entry.value.height / h;
                  }
                  if (above != null) {
                    fractions[order[i - 1]] = (split - above.top) / h;
                  }
                  fractions[id] = (area.bottom - split) / h;
                });
              },
              onVerticalDragEnd: (_) => widget.onPaneSizesChanged?.call(),
            ),
          ),
        );
      }

      Iterable<Widget> levels() sync* {
        final badges =
            <({double anchor, String id, String field, Widget child})>[];
        const digits = TextStyle(
          fontSize: 11,
          decoration: TextDecoration.none,
          fontWeight: FontWeight.w600,
          fontFeatures: [FontFeature.tabularFigures()],
        );
        Widget line(String id, String field, double price, Color color) =>
            Positioned(
              key: ValueKey((id, field)),
              top: painter.y(price) - 13,
              left: 0,
              width: c.maxWidth,
              height: 26,
              child: IgnorePointer(
                child: Stack(
                  alignment: Alignment.centerLeft,
                  children: [
                    CustomPaint(
                      size: Size(w, 26),
                      painter: _BracketLine(color),
                    ),
                    Positioned(
                      right: 0,
                      width: c.maxWidth - w,
                      child: Container(
                        color: color,
                        padding: const EdgeInsets.all(3),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            painter.price(price),
                            style: digits.copyWith(color: Colors.white),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
        for (final order in widget.pendingLimits) {
          if (selecting) break;
          final id = order['id'] as String;
          final price = (order['price'] as num).toDouble();
          final anchor = painter.y(price);
          if (anchor < 0 || anchor > height) continue;
          const grey = Color(0xff686e77);
          final side = order['side'] == 'long' ? 'Buy' : 'Sell';
          final progress = order['progress'];
          final quantity = order['quantity'] as num;
          final size = quantity == quantity.truncate()
              ? quantity.truncate()
              : quantity;
          yield line(id, 'limit', price, grey);
          badges.add((
            anchor: anchor,
            id: id,
            field: 'limit',
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: max(1, w - 8)),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Material(
                  color: grey,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 3,
                        ),
                        child: Text(
                          '$side Limit  $size @ ${painter.price(price)}${progress == null ? '' : ' · $progress'}',
                          style: digits.copyWith(color: Colors.white),
                        ),
                      ),
                      if (widget.onLimitCancel != null &&
                          progress != 'Cancelling')
                        InkWell(
                          key: ValueKey('cancel-limit-$id'),
                          onTap: () => widget.onLimitCancel!(id),
                          child: const SizedBox(
                            width: 30,
                            height: 26,
                            child: Icon(
                              Icons.close,
                              size: 16,
                              color: Colors.white,
                              semanticLabel: 'Cancel limit order',
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ));
        }
        for (final pos in widget.positions) {
          final long = pos['side'] == 'long', id = pos['id'] as String;
          final entry = (pos['entryPrice'] as num).toDouble(),
              qty = pos['quantity'] as num;
          final openedAt = DateTime.tryParse(
            pos['openedAt']?.toString() ?? '',
          )?.millisecondsSinceEpoch;
          if (openedAt != null &&
              openedAt ~/ 1000 >= bars.first.time &&
              openedAt ~/ 1000 < bars.last.time + time.seconds) {
            final barIndex = _index(
              bars,
              openedAt ~/ 1000,
            ).clamp(0, bars.length - 1);
            final markerX = time.x(barIndex);
            final markerY = painter.y(entry) + (long ? 18 : -18);
            if (markerX >= 0 &&
                markerX <= w &&
                markerY >= 0 &&
                markerY <= height) {
              yield Positioned(
                left: markerX - 9,
                top: markerY - 9,
                width: 18,
                height: 18,
                child: IgnorePointer(
                  child: Icon(
                    long ? Icons.arrow_upward : Icons.arrow_downward,
                    key: ValueKey('running-trade-$id'),
                    size: 18,
                    color: long
                        ? const Color(0xff00a889)
                        : const Color(0xffe04c5a),
                  ),
                ),
              );
            }
          }
          for (final (field, label) in [
            ('entryPrice', long ? 'Buy' : 'Sell'),
            ('stopLossPrice', 'SL'),
            ('takeProfitPrice', 'TP'),
          ]) {
            final level = pos[field];
            if (level is! num || !level.isFinite || level <= 0) continue;
            final draft = bracket;
            final price =
                draft != null && draft.id == id && draft.field == field
                ? draft.price
                : level.toDouble();
            final y = painter.y(price);
            if (y < 0 || y > height) continue;
            final isEntry = field == 'entryPrice';
            final pnl = roundedPnl(
              ((isEntry ? bars.last.close : price) - entry) *
                  qty *
                  (long ? 1 : -1),
            );
            final color = (isEntry ? !long : label == 'SL')
                ? const Color(0xffd63748)
                : const Color(0xff008874);
            final canEdit =
                !isEntry &&
                widget.onBracketChanged != null &&
                !selecting &&
                tool == null &&
                !widget.crosshair;
            final selected = canEdit && selectedLevel == (id, field);
            final chip = Container(
              padding: EdgeInsets.symmetric(
                horizontal: isEntry ? 4 : 6,
                vertical: isEntry ? 2 : 4,
              ),
              color: color,
              child: Text(label, style: digits.copyWith(color: Colors.white)),
            );
            final badge = Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (selected)
                  Icon(Icons.drag_indicator, color: color, size: 16),
                chip,
                if (isEntry && widget.onPositionClose != null)
                  Material(
                    color: color,
                    child: InkWell(
                      key: ValueKey('close-position-$id'),
                      onTap: () => widget.onPositionClose!(id),
                      child: const Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: 3,
                          vertical: 2,
                        ),
                        child: Icon(Icons.close, size: 14, color: Colors.white),
                      ),
                    ),
                  ),
                Container(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    border: Border.all(color: color),
                  ),
                  padding: EdgeInsets.symmetric(
                    horizontal: isEntry ? 3 : 5,
                    vertical: isEntry ? 1 : 3,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (isEntry) ...[
                        Text('$qty', style: digits.copyWith(color: color)),
                        const SizedBox(width: 4),
                      ],
                      Text(
                        '${pnl > 0 ? "+" : ""}${pnl.toStringAsFixed(2)}',
                        style: digits.copyWith(
                          color: pnl > 0
                              ? const Color(0xff008874)
                              : pnl < 0
                              ? const Color(0xffd63748)
                              : Colors.blueGrey,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            );
            yield line(id, field, price, color);
            badges.add((
              anchor: y,
              id: id,
              field: field,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: max(1, w - 8)),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: !canEdit
                      ? isEntry && widget.onPositionClose != null && !selecting
                            ? badge
                            : IgnorePointer(child: badge)
                      : Listener(
                          behavior: HitTestBehavior.opaque,
                          onPointerDown: (e) {
                            _redraw(() => selectedLevel = (id, field));
                            bracket ??= (
                              id: id,
                              field: field,
                              price: price,
                              y: y,
                              start: e.position.dy,
                              pointer: e.pointer,
                            );
                          },
                          onPointerMove: (e) {
                            final d = bracket;
                            if (d == null || d.pointer != e.pointer) {
                              return;
                            }
                            final next = double.parse(
                              painter.price(raw(d.y + e.position.dy - d.start)),
                            );
                            if (next.isFinite && next > 0) {
                              _redraw(
                                () => bracket = (
                                  id: id,
                                  field: field,
                                  price: next,
                                  y: d.y,
                                  start: d.start,
                                  pointer: d.pointer,
                                ),
                              );
                            }
                          },
                          onPointerCancel: (e) {
                            if (bracket?.pointer == e.pointer) {
                              _redraw(() => bracket = null);
                            }
                          },
                          onPointerUp: (e) {
                            final d = bracket;
                            if (d == null || d.pointer != e.pointer) {
                              return;
                            }
                            _redraw(() {
                              bracket = null;
                              if (d.price != level) selectedLevel = null;
                            });
                            final above = long == (field == 'takeProfitPrice');
                            if (d.price != level &&
                                (above
                                    ? d.price > bars.last.close
                                    : d.price < bars.last.close)) {
                              widget.onBracketChanged?.call(id, field, d.price);
                            }
                          },
                          child: SizedBox(height: 26, child: badge),
                        ),
                ),
              ),
            ));
          }
        }
        const spacing = 27.0;
        final rows = max(1, (height / spacing).floor());
        final capacity = badges.length <= rows ? rows : max(1, rows - 1);
        final pages = max(1, (badges.length / capacity).ceil());
        final page = tradePage % pages;
        final shown = badges.skip(page * capacity).take(capacity).toList()
          ..sort((first, second) => first.anchor.compareTo(second.anchor));
        final bottom = height - (pages > 1 && rows > 1 ? spacing : 0);
        var nextTop = 0.0;
        for (final (index, badge) in shown.indexed) {
          final limit = bottom - (shown.length - index) * spacing;
          final top = (badge.anchor - 13)
              .clamp(nextTop, max(nextTop, limit))
              .toDouble();
          nextTop = top + spacing;
          yield Positioned(
            key: ValueKey(('trade-badge', badge.id, badge.field)),
            top: top,
            right: c.maxWidth - w + 5,
            height: min(26.0, height),
            child: badge.child,
          );
        }
        if (pages > 1 && !selecting) {
          yield Positioned(
            top: max(0, height - spacing),
            right: rows > 1 ? c.maxWidth - w + 5 : 0,
            child: GestureDetector(
              key: const ValueKey('more-trade-levels'),
              onTap: () => _redraw(() {
                tradePage = (page + 1) % pages;
                selectedLevel = null;
                bracket = null;
              }),
              child: Container(
                padding: const EdgeInsets.all(5),
                color: Colors.blueGrey,
                child: Text(
                  '+${badges.length - shown.length} more',
                  style: const TextStyle(
                    fontSize: 11,
                    color: Colors.white,
                    decoration: TextDecoration.none,
                  ),
                ),
              ),
            ),
          );
        }
      }

      return Stack(
        alignment: Alignment.topLeft,
        fit: StackFit.expand,
        children: [
          chart,
          if (cross != null &&
              cross!.dy < height &&
              tool == null &&
              !selecting &&
              widget.onPriceActions != null)
            Positioned(
              left: max(0, w - 32),
              top: (cross!.dy - 18).clamp(0.0, max(0.0, height - 36)),
              width: 32,
              height: 36,
              child: Tooltip(
                message: 'Price actions',
                child: Material(
                  color: Colors.black,
                  borderRadius: BorderRadius.circular(3),
                  child: InkWell(
                    onTap: () =>
                        widget.onPriceActions!(index(cross!), raw(cross!.dy)),
                    child: const Icon(
                      Icons.add_circle_outline,
                      size: 24,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ),
          if (widget.candleEnd != null &&
              cross == null &&
              painter.y(bars.last.close) >= 0 &&
              painter.y(bars.last.close) <= height)
            Positioned(
              right: 0,
              width: c.maxWidth - w,
              top:
                  painter.y(bars.last.close) +
                  (painter.y(bars.last.close) + 28 > height ? -27 : 9),
              child: IgnorePointer(
                child: _CandleClock(
                  widget.candleEnd!,
                  widget.monochrome
                      ? Colors.black
                      : bars.last.close >= bars.last.open
                      ? const Color(0xff008874)
                      : const Color(0xffd63748),
                ),
              ),
            ),
          if (widget.positions.isNotEmpty || widget.pendingLimits.isNotEmpty)
            Positioned.fill(
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: Stack(children: [...levels()]),
              ),
            ),
          if (!hideControls &&
              active != null &&
              c.maxWidth >= 90 &&
              areas[active]!.height > _panelHeaderHeight)
            Positioned(
              key: ValueKey('pane-header-$active'),
              top: areas[active]!.top,
              left: 0,
              right: 0,
              height: _panelHeaderHeight,
              child: ColoredBox(
                color: Colors.white,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: SizedBox(
                      width: min(c.maxWidth - 8, active == 'qt' ? 420 : 240),
                      child: _PaneTitle(
                        title: groups[active]?.name ?? 'Daye Quarterly Theory',
                        qt: active == 'qt' && widget.onQtAction != null
                            ? QtPaneTitle(
                                widget.study!.display,
                                widget.onQtAction!,
                              )
                            : null,
                        up: indexOfActive > 0 ? () => move(-1) : null,
                        down: indexOfActive < order.length - 1
                            ? () => move(1)
                            : null,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          // Keep resize handles reachable above the selected pane's header.
          if (!hideControls)
            for (final (i, id) in order.indexed) divider(i, id),
        ],
      );
    },
  );
}

class _PaneTitle extends StatelessWidget {
  const _PaneTitle({required this.title, this.qt, this.up, this.down});
  final String title;
  final Widget? qt;
  final VoidCallback? up, down;

  @override
  Widget build(BuildContext context) {
    final label = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 5),
      child: Text(
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textDirection: TextDirection.ltr,
        style: const TextStyle(color: Colors.black, fontSize: 13),
      ),
    );
    if (qt == null && up == null && down == null) {
      return Align(
        alignment: Alignment.centerLeft,
        child: ColoredBox(color: Colors.white, child: label),
      );
    }
    return Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        side: const BorderSide(color: Color(0xff3367cc)),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Row(
        children: [
          Expanded(child: qt ?? label),
          for (final (action, icon, tooltip) in [
            (up, Icons.keyboard_arrow_up, 'Move pane up'),
            (down, Icons.keyboard_arrow_down, 'Move pane down'),
          ])
            if (action != null)
              SizedBox(
                width: 36,
                child: IconButton(
                  padding: EdgeInsets.zero,
                  tooltip: tooltip,
                  icon: Icon(icon, size: 20, color: Colors.black),
                  onPressed: action,
                ),
              ),
        ],
      ),
    );
  }
}

class _Plot extends CustomPainter {
  _Plot(
    this.pane,
    this.time,
    this.plot,
    this.h,
    this.areas,
    this.bounds,
    this.base,
    this.mode,
    this.groups,
    this.cross,
    this.draft,
    this.moving,
    this.preview,
    this.placement,
    this.labels,
    this.events,
  ) : panelRanges = Map.of(pane.view.panelRanges),
      draftSnapshot = List.of(draft),
      drawingSnapshot = List.of(pane.drawings),
      selectedDrawingSnapshot = pane.selectedDrawing,
      seriesSnapshot = Map.of(pane.series),
      panelsSnapshot = Map.of(pane.panels),
      scalesSnapshot = Map.of(pane.independentScales);

  final ChartDrawing? moving, preview, placement;
  final Map<String, ({double low, double high})> panelRanges;
  final List<ChartPoint> draftSnapshot;
  final List<ChartDrawing> drawingSnapshot;
  final ChartDrawing? selectedDrawingSnapshot;
  final Map<String, List<double?>> seriesSnapshot, panelsSnapshot;
  final Map<String, String> scalesSnapshot;
  final _ranges = <String, ({double low, double high})?>{};

  final _ChartLabels labels;
  final List<ChartEventMarker> events;
  final PricePane pane;
  final _TimeScale time;
  int get first => time.first;
  int get end => time.end;
  final Size plot;
  final double h, base;
  final Map<String, Rect> areas;
  final Rect bounds;
  final ScaleMode mode;
  final Map<String, _PanelGroup> groups;
  final Offset? cross;
  final List<ChartPoint> draft;
  ({double low, double high})? panelRange(String id) =>
      _ranges.putIfAbsent(id, () => _computePanelRange(id));

  ({double low, double high})? _computePanelRange(String id) {
    final locked = panelRanges[id];
    if (locked != null) return locked;
    if (id == 'qt') return (low: -pane.study!.rows.length.toDouble(), high: 0);
    final group = groups[id]!;
    double low = double.infinity, high = double.negativeInfinity;
    for (final data in group.plots.values) {
      for (int i = first; i < end; i++) {
        final v = data.elementAtOrNull(i);
        if (v != null && v.isFinite) {
          low = min(low, v);
          high = max(high, v);
        }
      }
      if (data is PineSeries &&
          const {
            'columns',
            'histogram',
            'area',
            'areabr',
          }.contains(data.style)) {
        low = min(low, data.histBase);
        high = max(high, data.histBase);
      }
    }
    if (!low.isFinite) {
      return null;
    }
    final native = group.plots.values.first is! PineSeries;
    if (native &&
        (group.name.startsWith('RSI') || group.name == 'Stochastic')) {
      low = 0;
      high = 100;
    }
    if (native && group.name == 'MACD') {
      low = min(0, low);
      high = max(0, high);
    }
    if (low == high) {
      low--;
      high++;
    }
    final padding = (high - low) * .08 / .84;
    return (low: low - padding, high: high + padding);
  }

  double get w => plot.width;
  double get height => plot.height;
  double get dx => time.dx;
  double x(int i) => time.x(first + i);
  double at(int stamp) => time.x(time.position(stamp));
  double y(num price) =>
      ((bounds.bottom - transformPrice(price.toDouble(), base, mode)) /
              bounds.height *
              height)
          .clamp(-1e7, 1e7);
  String price(num v) => v.toStringAsFixed(pane.instrument.decimals);
  String axis(double py) {
    final v = bounds.bottom - py / height * bounds.height;
    return mode == ScaleMode.percent
        ? '${v.toStringAsFixed(2)}%'
        : price(inversePrice(v, base, mode));
  }

  List<Path> paths(ChartDrawing d) => drawingPaths(d, pane.bars, at, y, plot);
  bool hit(ChartDrawing d, Offset p) {
    for (final anchor in d.points) {
      final a = Offset(at(anchor.time), y(anchor.price));
      if ((p - a).distance < 14) return true;
      if (d.text.isNotEmpty &&
          Rect.fromLTWH(a.dx, a.dy - 20, 120, 34).contains(p)) {
        return true;
      }
    }
    for (final path in paths(d)) {
      if (!path.getBounds().inflate(12).contains(p)) continue;
      for (final metric in path.computeMetrics()) {
        for (
          double s = 0;
          s <= metric.length;
          s += max(5, metric.length / 5000)
        ) {
          final sample = metric.getTangentForOffset(s);
          if (sample != null && (sample.position - p).distance < 11) {
            return true;
          }
        }
      }
    }
    return false;
  }

  static const green = Color(0xff089981),
      red = Color(0xffef4052),
      blue = Color(0xff2962ff),
      dark = Color(0xff131313),
      grid = Color(0xffeff0f2);
  static const colors = [
    blue,
    Color(0xff8241d1),
    Color(0xffed8911),
    green,
    red,
  ];
  @override
  void paint(Canvas canvas, Size size) {
    final bars = pane.bars;
    final ink = Paint();
    final tickFont = size.width < 240 ? 10.5 : 12.5;
    final up = pane.monochrome ? const Color(0xff636363) : green;
    final down = pane.monochrome ? Colors.black : red;
    void text(
      String label,
      double left,
      double top, {
      Color color = dark,
      double font = 11,
      double? width,
      bool center = false,
      bool bold = false,
      bool italic = false,
    }) {
      final t = labels.get(
        label,
        color,
        font,
        max(1, width ?? size.width - left),
        bold,
        italic,
      );
      t.paint(
        canvas,
        Offset(center ? left + (width! - t.width) / 2 : left, top),
      );
    }

    void line(
      double x1,
      double y1,
      double x2,
      double y2,
      Color color, [
      double stroke = 1,
    ]) => canvas.drawLine(
      Offset(x1, y1),
      Offset(x2, y2),
      ink
        ..style = PaintingStyle.stroke
        ..color = color
        ..strokeWidth = stroke,
    );
    void fill(Rect r, Color color) => canvas.drawRect(
      r,
      ink
        ..style = PaintingStyle.fill
        ..color = color,
    );
    canvas.drawColor(Colors.white, BlendMode.src);
    for (final event in events) {
      final x = at(event.time);
      if (x < 4 || x > w - 4) continue;
      final color = switch (event.impact) {
        'High' => const Color(0xffef5350),
        'Medium' => const Color(0xffffb74d),
        'Low' => const Color(0xffffd54f),
        _ => const Color(0xff90a4ae),
      };
      canvas.drawCircle(Offset(x, 13), 4, Paint()..color = color);
      canvas.drawCircle(
        Offset(x, 13),
        4,
        Paint()
          ..color = Colors.white.withValues(alpha: .72)
          ..style = PaintingStyle.stroke
          ..strokeWidth = .8,
      );
    }
    void axisText(
      String label,
      double top, {
      Color color = dark,
      bool bold = false,
    }) {
      final width = size.width - w;
      text(
        label,
        w,
        top,
        color: color,
        width: width,
        center: true,
        bold: bold,
        font: min(tickFont, (width - 5) / max(1, label.length * .58)),
      );
    }

    final rough = bounds.height * 46 / height;
    final unit = pow(10, (log(rough) / ln10).floor()).toDouble();
    final step = [1, 2, 2.5, 5, 10].firstWhere((v) => v * unit >= rough) * unit;
    final start = (bounds.top / step).ceil();
    for (int i = 0; i < height / 23 + 1; i++) {
      final value = (start + i) * step;
      final py = (bounds.bottom - value) / bounds.height * height;
      if (py < 9) break;
      if (py > height - 9) continue;
      if (pane.grid) line(0, py, w, py, grid);
      axisText(axis(py), py - 7, bold: (start + i) % 10 == 0);
    }
    line(w, 0, w, h, grid);
    line(0, h, w, h, grid);
    String date(int stamp, {bool full = false}) {
      final local = chartDate(stamp, pane.timezone);
      final iso = local.toIso8601String();
      if (time.seconds >= 86400) {
        return full
            ? '${chartWeekdayLabel(stamp, pane.timezone)} ${iso.substring(0, 10)}'
            : iso.substring(5, 10);
      }
      final clock = iso.substring(11, time.seconds < 60 ? 19 : 16);
      if (full) {
        return chartCrosshairLabel(
          stamp,
          pane.timezone,
          includeSeconds: time.seconds < 60,
        );
      }
      return clock == '00:00' ? iso.substring(8, 10) : clock;
    }

    final stride = max(1, (82 / dx).ceil());
    for (
      int i = (time.left / stride).ceil() * stride;
      i <= time.slot(w);
      i += stride
    ) {
      final px = time.x(i);
      if (pane.grid) line(px, 0, px, h, grid);
      if (px > 32 && px < w - 32) {
        final label = date(time.timestamp(i));
        text(
          label,
          px - 32,
          h + 3,
          width: 64,
          center: true,
          bold: label.length == 2,
          font: tickFont,
        );
      }
    }
    if (time.seconds < 86400) {
      for (int i = max(first + 1, 1); i < end; i++) {
        if (!chartDayBoundary(bars[i - 1].time, bars[i].time, pane.timezone)) {
          continue;
        }
        final px = x(i - first) - dx / 2;
        if (px <= 0 || px >= w) continue;
        line(px, 0, px, h, const Color(0xffcfd3d8));
      }
    }
    canvas.save();
    canvas.clipRect(Offset.zero & plot);
    if (pane.study case final study?) {
      paintQt(canvas, bars, first, end, x, y, height, cached: study);
    }
    final path = Path();
    final volume = pane.series['Volume'];
    final maxVol = volume == null || volume.length <= first
        ? 0.0
        : volume
              .getRange(first, min(end, volume.length))
              .whereType<double>()
              .fold<double>(0, max);
    for (int i = first; i < end; i++) {
      final b = bars[i],
          px = x(i - first),
          o = y(b.open),
          c = y(b.close),
          color = b.close >= b.open ? up : down;
      final half = max(.45, dx * .35);
      if (maxVol > 0) {
        fill(
          Rect.fromLTRB(
            px - half,
            height - height * .16 * (volume!.elementAtOrNull(i) ?? 0) / maxVol,
            px + half,
            height,
          ),
          color.withAlpha((pane.volumeOpacity * 2.55).round()),
        );
      }
      if (pane.style == 'Line' || pane.style == 'Area') {
        if (i == first) {
          path.moveTo(px, c);
        } else {
          path.lineTo(px, c);
        }
        continue;
      }
      line(px, y(b.high), px, y(b.low), color);
      if (pane.style == 'Bars') {
        line(px - half, o, px, o, color);
        line(px, c, px + half, c, color);
        continue;
      }
      final r = Rect.fromCenter(
        center: Offset(px, (o + c) / 2),
        width: half * 2,
        height: max(1, (o - c).abs()),
      );
      if (pane.style == 'Hollow candles' && b.close > b.open) {
        fill(r, Colors.white);
        canvas.drawRect(
          r,
          ink
            ..style = PaintingStyle.stroke
            ..color = color
            ..strokeWidth = 1,
        );
      } else {
        fill(r, color);
      }
    }
    canvas.drawPath(
      path,
      ink
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..color = blue,
    );
    if (pane.style == 'Area') {
      path
        ..lineTo(x(end - first - 1), height)
        ..lineTo(x(0), height)
        ..close();
      canvas.drawPath(
        path,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0x802962ff), Color(0x052962ff)],
          ).createShader(Offset.zero & plot),
      );
    }
    void series(
      List<double?> data,
      Color color,
      double Function(double) scale, {
      bool histogram = false,
    }) {
      final pine = data is PineSeries ? data : null;
      final style = pine?.style ?? (histogram ? 'histogram' : 'line');
      final stroke = pine?.lineWidth ?? 1.5;
      final area = style.startsWith('area');
      final stepped = style.startsWith('stepline');
      final marker = const {
        'char',
        'shape',
        'arrow',
        'cross',
        'circles',
      }.contains(style);
      final path = Path();
      Offset? previous;
      var tint = color;
      void flush() {
        canvas.drawPath(
          path,
          ink
            ..style = PaintingStyle.stroke
            ..color = tint
            ..strokeWidth = stroke,
        );
        path.reset();
      }

      for (int i = first; i < end; i++) {
        final v = data.elementAtOrNull(i);
        if (v == null || !v.isFinite) {
          if (pine == null || style.endsWith('br')) previous = null;
          continue;
        }
        final px = x(i - first), py = scale(v);
        final shade = pine?.colorAt(i) ?? color;
        if (style == 'histogram' || style == 'columns') {
          line(
            px,
            scale(pine?.histBase ?? 0),
            px,
            py,
            pine == null ? (v >= 0 ? green : red).withAlpha(140) : shade,
            style == 'columns' || pine == null ? dx * .75 : stroke,
          );
          continue;
        }
        if (marker) {
          final symbol = pine?.markerAt(i) ?? style;
          final name = symbol
              .replaceAll('_', '')
              .replaceFirst('shape', '')
              .toLowerCase();
          final offset = style == 'circles' || style == 'cross'
              ? 0.0
              : v == bars[i].high
              ? -8.0
              : v == bars[i].low
              ? 8.0
              : 0.0;
          if (style == 'char') {
            text(
              symbol,
              px - 10,
              py + offset - 7,
              width: 20,
              center: true,
              color: shade,
              font: 13,
            );
          } else {
            _marker(canvas, Offset(px, py + offset), name, shade, stroke);
          }
          continue;
        }
        if (tint != shade) {
          flush();
          tint = shade;
          if (previous != null) path.moveTo(previous.dx, previous.dy);
        }
        if (previous == null) {
          path.moveTo(px, py);
        } else {
          if (stepped) path.lineTo(px, previous.dy);
          if (area) {
            final zero = scale(pine!.histBase);
            canvas.drawPath(
              Path()
                ..moveTo(previous.dx, zero)
                ..lineTo(previous.dx, previous.dy)
                ..lineTo(px, py)
                ..lineTo(px, zero)
                ..close(),
              ink
                ..style = PaintingStyle.fill
                ..color = shade.withValues(alpha: shade.a * .25),
            );
          }
          path.lineTo(px, py);
        }
        previous = Offset(px, py);
      }
      flush();
    }

    for (final (j, e) in pane.series.entries.indexed) {
      if (e.key == 'Volume') continue;
      final group = pane.independentScales[e.key];
      if (group == null) {
        series(e.value, colors[j % colors.length], y);
        continue;
      }
      double lo = double.infinity, hi = double.negativeInfinity;
      for (final other in pane.series.entries) {
        if (pane.independentScales[other.key] != group) continue;
        for (int i = first; i < end; i++) {
          final v = other.value.elementAtOrNull(i);
          if (v != null && v.isFinite) {
            lo = min(lo, v);
            hi = max(hi, v);
          }
        }
      }
      if (!lo.isFinite) continue;
      if (group == 'macd') {
        lo = min(0, lo);
        hi = max(0, hi);
      }
      series(
        e.value,
        colors[j % colors.length],
        (v) => height * (hi == lo ? 0.5 : .93 - .36 * (v - lo) / (hi - lo)),
        histogram: e.key.contains('Histogram'),
      );
    }
    for (final original in [...pane.drawings, ?placement]) {
      final d = original == moving ? preview ?? original : original;
      if (d.points.isEmpty) continue;
      final a = d.points.first,
          px = at(a.time),
          py = y(a.price),
          color =
              d.original?['alert'] == true &&
                  d.original?['alertStatus'] == 'triggered'
              ? const Color(0xff8a9099)
              : Color(d.color);
      if (d.tool.endsWith('_position') && d.points.length >= 3) {
        final stop = d.points[1], target = d.points[2], right = at(target.time);
        fill(
          Rect.fromPoints(Offset(px, py), Offset(right, y(target.price))),
          green.withAlpha(48),
        );
        fill(
          Rect.fromPoints(Offset(px, py), Offset(right, y(stop.price))),
          red.withAlpha(48),
        );
        final risk = (stop.price - a.price).abs();
        if (risk > 0) {
          text(
            'R:R ${((target.price - a.price).abs() / risk).toStringAsFixed(2)}',
            px,
            py - 15,
          );
        }
        final reward = (target.price - a.price).abs();
        final barsCount = drawingBarCount(bars, a.time, target.time);
        final start = min(px, right);
        text(
          (d.tool == 'long_position' ? 'Long' : 'Short') +
              '  E ' +
              price(a.price) +
              '  SL ' +
              price(stop.price) +
              '  TP ' +
              price(target.price),
          start,
          py - 31,
          font: 10,
        );
        text(
          'Risk ' + price(risk) + '  Reward ' + price(reward),
          start,
          py - 18,
          font: 10,
        );
        text(
          (barsCount > 0 ? barsCount.toString() + ' bars  ' : '') +
              drawingDurationLabel(target.time - a.time) +
              '  ' +
              date(a.time, full: true) +
              ' → ' +
              date(target.time, full: true),
          start,
          py - 5,
          font: 9,
        );
      }
      final shapes = paths(d);
      final fib = d.tool.startsWith('fib');
      final configuredLevels = fib
          ? drawingActiveFibLevels(d)
          : <Map<String, dynamic>>[];
      final trendOffset = fib && d.original?['showTrendLine'] != false ? 1 : 0;
      if (d.original?['showFill'] == true) {
        final opacity =
            ((d.original?['fillOpacity'] as num?)?.toDouble() ?? .12).clamp(
              0.0,
              1.0,
            );
        if (fib && (d.tool == 'fib' || d.tool == 'fib_ext')) {
          for (var i = 1; i < configuredLevels.length; i++) {
            final previous = drawingFibPrice(
              d,
              configuredLevels[i - 1]['value'] as num,
            );
            final next = drawingFibPrice(
              d,
              configuredLevels[i]['value'] as num,
            );
            final shade = d.original?['fibOneColor'] != false
                ? color
                : Color(configuredLevels[i]['color'] as int);
            final extension = d.tool == 'fib_ext';
            final left = d.original?['extendLeft'] == true
                ? 0.0
                : extension
                ? at(d.points[2].time)
                : min(px, at(d.points[1].time));
            final right =
                d.original?['extendRight'] == true ||
                    (extension && d.original?['extendRight'] != false)
                ? w
                : max(px, at(d.points[1].time));
            fill(
              Rect.fromLTRB(
                left,
                min(y(previous), y(next)),
                right,
                max(y(previous), y(next)),
              ),
              shade.withValues(alpha: opacity),
            );
          }
        } else if (['rect', 'circle', 'triangle'].contains(d.tool) &&
            shapes.isNotEmpty) {
          canvas.drawPath(
            shapes.first,
            Paint()..color = color.withValues(alpha: opacity),
          );
        } else if (d.tool == 'fib_circle') {
          for (var i = trendOffset + 1; i < shapes.length; i++) {
            canvas.drawPath(
              Path.combine(PathOperation.xor, shapes[i - 1], shapes[i]),
              Paint()..color = color.withValues(alpha: opacity),
            );
          }
        }
      }
      for (final (shapeIndex, shape) in shapes.indexed) {
        final levelIndex = shapeIndex - trendOffset;
        final shade =
            fib &&
                d.original?['fibOneColor'] == false &&
                levelIndex >= 0 &&
                levelIndex < configuredLevels.length
            ? Color(configuredLevels[levelIndex]['color'] as int)
            : color;
        final brush = Paint()
          ..color = d.tool == 'highlighter' ? shade.withAlpha(85) : shade
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = d.tool == 'highlighter' ? d.width * 6 : d.width;
        if (d.style == 'solid') {
          canvas.drawPath(shape, brush);
        } else {
          final dash = d.style == 'dotted' ? 1.0 : 7.0;
          for (final metric in shape.computeMetrics()) {
            for (
              double offset = 0;
              offset < metric.length;
              offset += max(dash + 4, metric.length / 3000)
            ) {
              canvas.drawPath(
                metric.extractPath(offset, min(metric.length, offset + dash)),
                brush,
              );
            }
          }
        }
      }
      final showLevels = d.original?['showLevelLabels'] != false;
      final showPrices =
          ['fib', 'fib_ext'].contains(d.tool) &&
          d.original?['showPriceLabels'] != false;
      if (fib && d.points.length >= 2 && (showLevels || showPrices)) {
        for (final level in configuredLevels) {
          final ratio = level['value'] as num;
          final coefficient = d.original?['fibPercent'] == true
              ? (ratio * 100).toStringAsFixed(1) + '%'
              : ratio.toString();
          final value = drawingFibPrice(d, ratio);
          final caption = [
            if (showLevels) coefficient,
            if (showPrices) '(' + price(value) + ')',
          ].join(' ');
          final shade = d.original?['fibOneColor'] == false
              ? Color(level['color'] as int)
              : color;
          final left = min(px, at(d.points[1].time));
          final right = max(px, at(d.points[1].time));
          final align = d.original?['fibLabelAlign'] ?? 'left';
          final lx = align == 'right'
              ? max(0.0, right - 100)
              : align == 'center'
              ? (left + right) / 2 - 50
              : left;
          final ly = d.tool == 'fib' || d.tool == 'fib_ext'
              ? y(value) - 15
              : d.tool == 'fib_circle'
              ? py + (y(d.points[1].price) - py).abs() * ratio.abs() - 15
              : py + (y(d.points[1].price) - py) * ratio - 15;
          text(
            caption,
            lx,
            ly,
            color: shade,
            font: ((d.original?['fontSize'] as num?)?.toDouble() ?? 12).clamp(
              8,
              32,
            ),
            width: 150,
          );
        }
      }
      if (d.tool == 'cypher' && showLevels) {
        final ratios = cypherPatternRatios(d);
        for (final (anchorIndex, name, ratio) in ratios) {
          final point = d.points[anchorIndex];
          text(
            '$name ${ratio.toStringAsFixed(3)}',
            at(point.time) + 5,
            y(point.price) - 16,
            color: color,
            width: 112,
            font: 11,
          );
        }
      }
      if (d.text.isNotEmpty) {
        final appearance = drawingTextAppearance(d);
        if (d.tool == 'callout') {
          fill(Rect.fromLTWH(px, py - 19, 128, 20), color.withAlpha(40));
        }
        final other = d.points.length > 1 ? d.points[1] : a;
        final align = d.original?['textAlign'];
        final x = align == 'right'
            ? max(px, at(other.time)) - 150
            : align == 'center'
            ? (px + at(other.time)) / 2 - 75
            : px + 5;
        final vertical = d.original?['textVerticalAlign'];
        final textY = vertical == 'bottom'
            ? max(py, y(other.price)) + 2
            : vertical == 'middle'
            ? (py + y(other.price)) / 2 - 7
            : min(py, y(other.price)) - 16;
        text(
          d.text,
          x,
          textY,
          color: Color(appearance.color),
          bold: appearance.bold,
          italic: appearance.italic,
          width: 150,
          font: appearance.fontSize,
        );
      }
      if (['hline', 'hray'].contains(d.tool) &&
          d.original?['showPriceLabels'] != false) {
        text(price(a.price), w - 69, py - 15, color: color);
      }
      if (d.points.length >= 2) {
        final b = d.points[1];
        if (d.tool == 'trend_angle') {
          final degrees = atan2(py - y(b.price), at(b.time) - px) * 180 / pi;
          text(
            '${degrees.toStringAsFixed(1)}\u00b0',
            px,
            py - 18,
            color: color,
          );
        }
        if ([
          'measure',
          'price_range',
          'date_range',
          'info_line',
        ].contains(d.tool)) {
          final change = b.price - a.price;
          final seconds = (b.time - a.time).abs();
          final barsCount = drawingBarCount(bars, a.time, b.time);
          final percent = a.price == 0
              ? null
              : (100 * change / a.price).toStringAsFixed(2);
          final duration = drawingDurationLabel(seconds);
          final left = min(px, at(b.time));
          final top = min(py, y(b.price)) - 16;
          final summary = d.tool == 'date_range'
              ? drawingDurationLabel(seconds) +
                    (barsCount > 0 ? '  ' + barsCount.toString() + ' bars' : '')
              : (change >= 0 ? '+' : '') +
                    price(change) +
                    (percent == null ? '' : '  ' + percent + '%  ') +
                    duration +
                    (barsCount > 0
                        ? '  ' + barsCount.toString() + ' bars'
                        : '');
          text(summary, left, top, color: color, font: 10);
          text(
            price(a.price) + ' → ' + price(b.price),
            left,
            top + 13,
            color: color,
            font: 10,
          );
          text(
            date(a.time, full: true) + ' → ' + date(b.time, full: true),
            left,
            top + 26,
            color: color,
            font: 9,
          );
        }
        final letters = switch (d.tool) {
          'abcd' => 'ABCD',
          'xabcd' => 'XABCD',
          'elliott_wave' => '012345',
          'head_shoulders' => ' L H R ',
          _ => '',
        };
        for (int i = 0; i < min(letters.length, d.points.length); i++) {
          final point = d.points[i];
          text(
            letters[i],
            at(point.time) - 4,
            y(point.price) - 15,
            color: color,
          );
        }
      }
    }
    final guiding = pane.drawingTool != null && pane.trendGuide != null;
    for (final a in draft) {
      canvas.drawCircle(
        Offset(at(a.time), y(a.price)),
        5,
        ink
          ..style = PaintingStyle.fill
          ..color = blue,
      );
    }
    final selected = cross == null ? end - 1 : time.slot(cross!.dx);
    final level = y(bars.last.close);
    final tag = pane.monochrome
        ? Colors.black
        : bars.last.close >= bars.last.open
        ? green
        : red;
    for (double k = 0; k < w; k += 4) {
      line(k, level, k + 1, level, tag);
    }
    if (cross != null && pane.choose != null) {
      fill(
        Rect.fromLTWH(cross!.dx - dx / 2, 0, dx, height),
        blue.withAlpha(55),
      );
    }
    canvas.restore();
    void badge(double py, String label, Color color) {
      final top = (py - 10).clamp(0.0, h - 20);
      fill(Rect.fromLTWH(w, top, size.width - w, 20), color);
      axisText(label, top + 2.5, color: Colors.white);
    }

    if (level >= 0 &&
        level <= height &&
        (cross == null || (cross!.dy - level).abs() > 20)) {
      badge(level, axis(level), tag);
    }
    void panelTicks(double low, double high, double top, double bottom) {
      final rough = (high - low) * 40 / (bottom - top);
      final unit = pow(10, (log(rough) / ln10).floor()).toDouble();
      final step =
          [1, 2, 2.5, 5, 10].firstWhere((v) => v * unit >= rough) * unit;
      final first = (low / step).ceil();
      final digits = max(
        0,
        min(
          8,
          -(log(step) / ln10).floor() +
              ((step / unit - 2.5).abs() < .001 ? 1 : 0),
        ),
      );
      for (var i = 0; i < (bottom - top) / 20 + 1; i++) {
        final value = (first + i) * step;
        final y = bottom - (value - low) / (high - low) * (bottom - top);
        if (y < top + 9) break;
        if (y > bottom - 9) continue;
        axisText(value.toStringAsFixed(digits), y - 7);
      }
    }

    String? cursorLabel = cross != null && cross!.dy < height
        ? axis(cross!.dy)
        : null;
    for (final entry in areas.entries) {
      final frame = entry.value;
      final area = _panelPlot(frame);
      final ph = area.height, top = area.top, bottom = area.bottom;
      // Header and controls have their own strip; indicator geometry never
      // paints beneath them, even when a pane is not selected.
      fill(Rect.fromLTRB(0, frame.top, size.width, top), Colors.white);
      if (frame.height > _panelHeaderHeight) {
        text(
          groups[entry.key]?.name ?? 'Daye Quarterly Theory',
          9,
          frame.top + 8,
          width: max(1, w - 14),
          font: 13,
        );
      }
      line(0, frame.top, size.width, frame.top, const Color(0xffc2c5ca));
      line(
        w / 2 - 12,
        frame.top,
        w / 2 + 12,
        frame.top,
        const Color(0xff858b95),
        3,
      );
      line(0, top, size.width, top, const Color(0xffeff0f2));
      if (entry.key == 'qt') {
        final range = panelRange('qt')!;
        double scale(double v) =>
            bottom - ph * (v - range.low) / (range.high - range.low);
        canvas.save();
        canvas.clipRect(Rect.fromLTRB(0, top + 1, w, bottom - 1));
        paintQtRows(
          canvas,
          pane.study!,
          Rect.fromLTRB(
            0,
            scale(0),
            w,
            scale(-pane.study!.rows.length.toDouble()),
          ),
          (stamp) => at(stamp) - dx / 2,
        );
        canvas.restore();
        panelTicks(range.low, range.high, top, bottom);
        if (cross != null && cross!.dy >= top && cross!.dy <= bottom) {
          cursorLabel =
              (range.high - (cross!.dy - top) / ph * (range.high - range.low))
                  .toStringAsFixed(2);
        }
        continue;
      }
      final group = groups[entry.key]!;
      final range = panelRange(entry.key);
      if (range == null) {
        text('Waiting for bars', 6, top + 3);
        continue;
      }
      final low = range.low, high = range.high;
      double scale(double v) => bottom - ph * (v - low) / (high - low);
      canvas.save();
      canvas.clipRect(Rect.fromLTRB(0, top, w, bottom));
      for (final (i, e) in group.plots.entries.indexed) {
        series(
          e.value,
          colors[(i + 1) % colors.length],
          scale,
          histogram: e.key.contains('Histogram') || e.key == 'Volume',
        );
      }
      canvas.restore();
      panelTicks(low, high, top, bottom);
      if (cross != null && cross!.dy >= top && cross!.dy <= bottom) {
        final ratio = (bottom - cross!.dy) / ph;
        cursorLabel = (low + ratio * (high - low)).toStringAsFixed(2);
      } else if (selected >= 0 && selected < bars.length) {
        final v = group.plots.values.first.elementAtOrNull(selected);
        if (v != null) axisText(v.toStringAsFixed(2), top + 3);
      }
    }
    final active = pane.selectedDrawing;
    if (active != null && pane.drawings.contains(active) && cross == null) {
      final d = moving == active ? preview ?? active : active;
      final anchors = d.points.length <= 7
          ? d.points
          : [d.points.first, d.points.last];
      final prices = <double>{}, stamps = <int>{};
      for (final a in anchors) {
        final p = Offset(at(a.time), y(a.price));
        if (p.dx >= 0 && p.dx <= w && d.tool != 'hline') stamps.add(a.time);
        if (p.dy >= 0 && p.dy <= height && d.tool != 'vline') prices.add(p.dy);
        if (!(Offset.zero & plot).contains(p)) continue;
        canvas.drawCircle(p, 12, Paint()..color = blue);
        canvas.drawCircle(p, 9, Paint()..color = Colors.white);
      }
      final levels = prices.toList()..sort();
      if (levels.length > 1) {
        fill(
          Rect.fromLTRB(w, levels.first, size.width, levels.last),
          blue.withAlpha(60),
        );
      }
      // Pack nearby axis tags without moving the underlying anchor positions.
      var nextY = 10.0;
      for (final (i, py) in levels.indexed) {
        if (nextY > height - 10) break;
        final limit = max(nextY, height - (levels.length - i) * 20 + 10);
        final center = py.clamp(nextY, limit);
        badge(center, axis(py), blue);
        nextY = center + 20;
      }
      final sorted = stamps.toList()..sort();
      if (sorted.isNotEmpty) {
        final times = sorted.length == 1 ? sorted : [sorted.first, sorted.last];
        final width = min(144.0, size.width / times.length);
        var nextX = 0.0;
        for (final (i, stamp) in times.indexed) {
          final limit = max(nextX, size.width - (times.length - i) * width);
          final left = (at(stamp) - width / 2).clamp(nextX, limit);
          fill(Rect.fromLTWH(left, h, width, 22), blue);
          text(
            date(stamp, full: true),
            left,
            h + 3,
            color: Colors.white,
            font: min(12, width / 10.5),
            width: width,
            center: true,
          );
          nextX = left + width;
        }
      }
    }
    if (cross case final p?) {
      final color = guiding || pane.choose != null ? blue : dark;
      final tagColor = guiding ? Colors.black : color;
      for (double k = 0; k < max(w, h); k += guiding ? 11 : 7) {
        if (k < h) line(p.dx, k, p.dx, min(k + 4, h), color, .85);
        if (k < w) line(k, p.dy, min(k + 4, w), p.dy, color, .85);
      }
      if (guiding) canvas.drawCircle(p, 3.5, Paint()..color = blue);
      if (cursorLabel != null) badge(p.dy, cursorLabel, tagColor);
      final label = date(time.timestamp(selected), full: true);
      final width = min(size.width, label.length * 7.5 + 12);
      final left = (p.dx - width / 2).clamp(0.0, size.width - width);
      fill(Rect.fromLTWH(left, h, width, 22), tagColor);
      text(
        label,
        left,
        h + 3,
        color: Colors.white,
        font: 12,
        width: width,
        center: true,
      );
      if (!guiding && selected >= 0 && selected < bars.length && height >= 72) {
        final b = bars[selected];
        final labels = [
          'O ${price(b.open)}',
          'H ${price(b.high)}',
          'L ${price(b.low)}',
          'C ${price(b.close)}',
        ];
        final columns = w >= 340 || height < 90 ? 4 : 2;
        final cell = min(106.0, w / columns);
        fill(
          Rect.fromLTWH(0, 52, cell * columns, 72 / columns),
          const Color(0xedffffff),
        );
        for (final (i, label) in labels.indexed) {
          text(
            label,
            cell * (i % columns),
            53 + 18.0 * (i ~/ columns),
            width: cell,
            center: true,
            font: min(12, cell / (label.length * .62)),
          );
        }
      }
    }
  }

  void _marker(
    Canvas canvas,
    Offset p,
    String name,
    Color color,
    double stroke,
  ) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = stroke;
    final r = stroke + 2;
    if (name.contains('cross')) {
      final a = name.startsWith('x') ? Offset(r, r) : Offset(r, 0);
      final b = Offset(-a.dy, a.dx);
      canvas.drawLine(p - a, p + a, paint);
      canvas.drawLine(p - b, p + b, paint);
    } else if (name == 'square' || name == 'diamond') {
      canvas.save();
      canvas.translate(p.dx, p.dy);
      if (name == 'diamond') canvas.rotate(pi / 4);
      canvas.drawRect(Rect.fromCircle(center: Offset.zero, radius: r), paint);
      canvas.restore();
    } else if (name.endsWith('up') || name.endsWith('down')) {
      final dy = name.endsWith('up') ? r : -r;
      canvas.drawPath(
        Path()
          ..moveTo(p.dx, p.dy - dy)
          ..lineTo(p.dx - r, p.dy + dy)
          ..lineTo(p.dx + r, p.dy + dy)
          ..close(),
        paint,
      );
      if (name.contains('arrow')) {
        canvas.drawLine(p, p + Offset(0, dy * 2), paint);
      }
    } else {
      canvas.drawCircle(p, r * .7, paint);
    }
  }

  @override
  bool shouldRepaint(_Plot old) =>
      plot != old.plot ||
      h != old.h ||
      bounds != old.bounds ||
      base != old.base ||
      mode != old.mode ||
      time.left != old.time.left ||
      time.dx != old.time.dx ||
      cross != old.cross ||
      moving != old.moving ||
      preview != old.preview ||
      placement != old.placement ||
      !listEquals(events, old.events) ||
      !listEquals(draftSnapshot, old.draftSnapshot) ||
      !mapEquals(areas, old.areas) ||
      !mapEquals(panelRanges, old.panelRanges) ||
      pane.bars != old.pane.bars ||
      !mapEquals(seriesSnapshot, old.seriesSnapshot) ||
      !mapEquals(panelsSnapshot, old.panelsSnapshot) ||
      pane.study != old.pane.study ||
      !listEquals(drawingSnapshot, old.drawingSnapshot) ||
      selectedDrawingSnapshot != old.selectedDrawingSnapshot ||
      pane.style != old.pane.style ||
      pane.grid != old.pane.grid ||
      pane.monochrome != old.pane.monochrome ||
      pane.volumeOpacity != old.pane.volumeOpacity ||
      pane.timezone != old.pane.timezone ||
      pane.frame != old.pane.frame ||
      pane.instrument != old.pane.instrument ||
      pane.drawingTool != old.pane.drawingTool ||
      (pane.trendGuide == null) != (old.pane.trendGuide == null) ||
      (pane.choose == null) != (old.pane.choose == null) ||
      !mapEquals(scalesSnapshot, old.scalesSnapshot);
}

class _BracketLine extends CustomPainter {
  const _BracketLine(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()
      ..color = color
      ..strokeWidth = 1;
    final path = Path();
    for (double x = 0; x < size.width; x += 8) {
      path.moveTo(x, size.height / 2);
      path.lineTo(min(x + 5, size.width), size.height / 2);
    }
    canvas.drawPath(path, pen);
  }

  @override
  bool shouldRepaint(_BracketLine old) => old.color != color;
}

/// A small LRU keeps stable axis labels shaped across drag and crosshair frames.
/// Native paragraphs are explicitly disposed on eviction and when the chart exits.
class _ChartLabels {
  final _items =
      LinkedHashMap<(String, Color, double, double, bool, bool), TextPainter>();
  TextPainter get(
    String text,
    Color color,
    double font,
    double width,
    bool bold, [
    bool italic = false,
  ]) {
    final key = (text, color, font, width, bold, italic);
    final cached = _items.remove(key);
    if (cached != null) {
      _items[key] = cached;
      return cached;
    }
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontFamily: 'Roboto',
          fontSize: font,
          fontWeight: bold ? FontWeight.w600 : FontWeight.normal,
          fontStyle: italic ? FontStyle.italic : FontStyle.normal,
          color: color,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      maxLines: 1,
      ellipsis: '...',
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: width);
    _items[key] = painter;
    if (_items.length > 256) _items.remove(_items.keys.first)!.dispose();
    return painter;
  }

  void dispose() {
    for (final item in _items.values) {
      item.dispose();
    }
    _items.clear();
  }
}
