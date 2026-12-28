import 'dart:math';
import 'package:flutter/material.dart';
import 'markets.dart';
import 'terminal_ui.dart';

enum QtCycle { yearly, monthly, weekly, daily, session, micro }

enum QtAction { settings, hide, remove, labels, reverse }

class QtDisplay {
  bool manual = false, historical = true, labels = false, longestAtTop = false;
  bool automaticBorder = true, drawings = true, plots = true;
  int plotSize = 2,
      borderWidth = 1,
      transparency = 15,
      history = 420,
      future = 1;
  Color border = Colors.black;
  final colors = <Color>[
    const Color(0xffd3d5d9),
    const Color(0xffffb5ba),
    const Color(0xffc2e2ca),
    const Color(0xffaec2f7),
  ];
  Set<QtCycle> cycles = {QtCycle.daily, QtCycle.session, QtCycle.micro};
  Set<String> hiddenFrames = {};

  QtDisplay();
  QtDisplay.fromJson(Object? value) {
    if (value is! Map) return;
    int bounded(String key, int fallback, int low, int high) =>
        value[key] is int ? (value[key] as int).clamp(low, high) : fallback;
    manual = value['manual'] == true;
    historical = value['historical'] != false;
    labels = value['labels'] == true;
    longestAtTop = value['longestAtTop'] == true;
    automaticBorder = value['automaticBorder'] != false;
    drawings = value['drawings'] != false;
    plots = value['plots'] != false;
    plotSize = bounded('plotSize', plotSize, 1, 5);
    borderWidth = bounded('borderWidth', borderWidth, 0, 3);
    transparency = bounded('transparency', transparency, 0, 100);
    history = bounded('history', history, 30, 450);
    future = bounded('future', future, 0, 4);
    if (value['border'] case final int argb) border = Color(argb);
    if (value['colors'] case final List palette) {
      for (final (i, c) in palette.take(4).indexed) {
        if (c is int) colors[i] = Color(c);
      }
    }
    if (value['cycles'] case final List names) {
      cycles = {
        for (final c in QtCycle.values)
          if (names.contains(c.name)) c,
      };
    }
    if (value['hiddenFrames'] case final List frames) {
      hiddenFrames = frames.whereType<String>().toSet();
    }
  }

  Map<String, dynamic> toJson() => {
    'manual': manual,
    'historical': historical,
    'labels': labels,
    'longestAtTop': longestAtTop,
    'automaticBorder': automaticBorder,
    'drawings': drawings,
    'plots': plots,
    'plotSize': plotSize,
    'borderWidth': borderWidth,
    'transparency': transparency,
    'history': history,
    'future': future,
    'border': border.toARGB32(),
    'colors': [for (final c in colors) c.toARGB32()],
    'cycles': [for (final c in cycles) c.name],
    'hiddenFrames': hiddenFrames.toList(),
  };

  // The chart pane is white. Resolve transparency once so shared edges or
  // repeated wall-clock intervals cannot accumulate darker, mixed tints.
  Color quarterFill(int quarter) => Color.alphaBlend(
    colors[(quarter - 1).clamp(0, 3)].withValues(alpha: 1 - transparency / 100),
    Colors.white,
  );

  Set<QtCycle> selected(int seconds) => manual
      ? cycles
      : {
          if (seconds >= 604800) QtCycle.yearly,
          if (seconds >= 14400 && seconds < 604800) QtCycle.monthly,
          if (seconds >= 3600 && seconds < 14400) QtCycle.weekly,
          if (seconds <= 1800) QtCycle.daily,
          if (seconds <= 900) QtCycle.session,
          if (seconds <= 420) QtCycle.micro,
        };
}

class QtOptions {
  const QtOptions({
    this.display,
    this.gmtOffset,
    this.enableDQT = true,
    this.enableSMT = true,
    this.enableLuxKZ = true,
    this.showPivots = true,
    this.showMicro = true,
    this.showOpens = true,
  });
  final int? gmtOffset;
  final QtDisplay? display;
  final bool enableDQT,
      enableSMT,
      enableLuxKZ,
      showPivots,
      showMicro,
      showOpens;
}

class _Zone {
  _Zone(this.name, this.day, this.start, Candle b)
    : last = start,
      highAt = start,
      lowAt = start,
      highEnd = start,
      lowEnd = start,
      high = b.high,
      low = b.low;
  final String name;
  final int day, start;
  int last, highAt, lowAt, highEnd, lowEnd;
  double high, low;
  bool highBroken = false, lowBroken = false;
  void add(int i, Candle b) {
    last = i;
    if (b.high > high) {
      high = b.high;
      highAt = i;
    }
    if (b.low < low) {
      low = b.low;
      lowAt = i;
    }
  }
}

typedef _Quarter = ({
  QtCycle cycle,
  int number,
  int start,
  int until,
  int index,
  bool forecast,
});
typedef _Signal = ({int from, int to, bool bullish, List<String> symbols});

class QtStudy {
  QtStudy(this.display);
  final QtDisplay display;
  final rows = <QtCycle>[];
  bool pivots = true;
  final zones = <_Zone>[],
      previous = <_Zone>[],
      quarters = <_Quarter>[],
      signals = <_Signal>[];
  final opens = <String, int>{};
}

List<({String symbol, String provider, bool inverted})> qtPairs(String symbol) {
  final symbols = switch (symbol) {
    'NAS100' || 'NQ=F' => ['ES=F', 'YM=F', 'RTY=F'],
    'SPX500' || 'ES=F' => ['NQ=F', 'YM=F', 'RTY=F'],
    'US30' || 'YM=F' => ['ES=F', 'NQ=F', 'RTY=F'],
    'XAUUSD' => ['XAGUSD', 'DXY'],
    'XAGUSD' => ['XAUUSD', 'DXY'],
    'EURUSD' => ['GBPUSD', 'DXY'],
    'GBPUSD' => ['EURUSD', 'DXY'],
    'BTCUSD' || 'BTC-USD' => ['ETH-USD', 'SOL-USD'],
    'ETHUSD' || 'ETH-USD' => ['BTC-USD', 'SOL-USD'],
    _ => <String>[],
  };
  return [
    for (final s in symbols)
      (
        symbol: s,
        provider: s.endsWith('USD') && !s.contains('-') ? 'auto' : 'Dukascopy',
        inverted: s == 'DXY',
      ),
  ];
}

// New York wall clock. US DST since 2007 starts and ends at different UTC hours.
int _offset(DateTime t) {
  final year = t.year;
  DateTime sunday(int m, int day, int hour) => DateTime.utc(
    year,
    m,
    day + (7 - DateTime.utc(year, m, day).weekday) % 7,
    hour,
  );
  final start = year >= 2007 ? sunday(3, 8, 7) : sunday(4, 1, 7);
  final end = year >= 2007 ? sunday(11, 1, 6) : sunday(10, 25, 6);
  return !t.isBefore(start) && t.isBefore(end) ? -4 : -5;
}

int _utc(DateTime local, int? fixed) {
  final hours = fixed ?? _offset(local.add(const Duration(hours: 4)));
  return local.millisecondsSinceEpoch ~/ 1000 - hours * 3600;
}

DateTime _monday(int year, int month) =>
    DateTime.utc(year, month, 1 + (8 - DateTime.utc(year, month).weekday) % 7);

(int, DateTime, DateTime)? _bounds(
  QtCycle cycle,
  DateTime local,
  DateTime midnight,
) {
  switch (cycle) {
    case QtCycle.yearly:
      final q = (local.month - 1) ~/ 3;
      return (
        q + 1,
        DateTime.utc(local.year, 1 + q * 3),
        DateTime.utc(local.year, 4 + q * 3),
      );
    case QtCycle.monthly:
      var first = _monday(local.year, local.month);
      if (first.isAfter(local)) first = _monday(local.year, local.month - 1);
      final q = min(3, local.difference(first).inDays ~/ 7);
      return (
        q + 1,
        first.add(Duration(days: 7 * q)),
        q == 3
            ? _monday(first.year, first.month + 1)
            : first.add(Duration(days: 7 * (q + 1))),
      );
    case QtCycle.weekly:
      if (local.weekday > 4) return null;
      return (local.weekday, midnight, midnight.add(const Duration(days: 1)));
    case QtCycle.daily:
    case QtCycle.session:
    case QtCycle.micro:
      final period = cycle == QtCycle.daily
          ? 21600
          : cycle == QtCycle.session
          ? 5400
          : 1350;
      final slot = local.difference(midnight).inSeconds ~/ period;
      return (
        (slot + (cycle == QtCycle.daily ? 1 : 0)) % 4 + 1,
        midnight.add(Duration(seconds: slot * period)),
        midnight.add(Duration(seconds: (slot + 1) * period)),
      );
  }
}

QtStudy calculateQt(
  List<Candle> bars, {
  int? timeframeSeconds,
  QtOptions options = const QtOptions(),
  Map<String, List<Candle>> comparisons = const {},
  Set<String> inverted = const {},
}) {
  final display = options.display ?? QtDisplay();
  final result = QtStudy(display)..pivots = options.showPivots;
  if (bars.isEmpty) return result;
  // Sparse history may start with a gap between sessions.
  int? inferred;
  if (timeframeSeconds == null) {
    for (int i = 1; i < bars.length; i++) {
      final delta = bars[i].time - bars[i - 1].time;
      if (delta > 0 && (inferred == null || delta < inferred)) inferred = delta;
    }
  }
  final seconds = timeframeSeconds ?? inferred ?? 60;
  if (options.enableDQT && display.plots) {
    final selected = display.selected(seconds);
    result.rows.addAll(QtCycle.values.where(selected.contains));
    if (!display.longestAtTop) {
      result.rows.sort((a, b) => b.index.compareTo(a.index));
    }
  }
  final current = <String, _Zone>{};
  final next = <QtCycle, DateTime>{};
  final latest = <QtCycle, _Quarter>{};
  _Zone? prior;
  for (final (i, b) in bars.indexed) {
    final timestamp = DateTime.fromMillisecondsSinceEpoch(
      b.time * 1000,
      isUtc: true,
    );
    final local = timestamp.add(
      Duration(hours: options.gmtOffset ?? _offset(timestamp)),
    );
    final midnight = DateTime.utc(local.year, local.month, local.day);
    final day = midnight.millisecondsSinceEpoch ~/ 86400000;
    final minute = local.hour * 60 + local.minute;
    if (display.drawings && options.enableLuxKZ && seconds <= 1800) {
      if (prior?.day != day) {
        if (prior != null) result.previous.add(prior);
        prior = _Zone('PD', day, i, b);
      } else {
        prior!.add(i, b);
      }
      final name = switch (minute) {
        >= 1200 => 'ASIA',
        >= 120 && < 300 => 'LNDN',
        >= 570 && < 660 => 'NYAM',
        >= 810 && < 960 => 'NYPM',
        _ => '',
      };
      if (name.isNotEmpty) {
        if (current[name]?.day != day) {
          final z = _Zone(name, day, i, b);
          current[name] = z;
          result.zones.add(z);
          final same = result.zones.where((zone) => zone.name == name);
          if (same.length > 3) result.zones.remove(same.first);
        } else {
          current[name]!.add(i, b);
        }
      }
      for (final z in current.values) {
        if (!z.highBroken) {
          z.highEnd = i;
          if (b.high > z.high) z.highBroken = true;
        }
        if (!z.lowBroken) {
          z.lowEnd = i;
          if (b.low < z.low) z.lowBroken = true;
        }
      }
      if (options.showOpens) {
        for (final (time, key) in [
          (570, 'NY Open'),
          (720, 'Midday'),
          (960, 'Close'),
        ]) {
          if (minute == time) result.opens[key] = i;
        }
      }
    }
    for (final cycle in QtCycle.values) {
      if (!result.rows.contains(cycle)) continue;
      final bounds = _bounds(cycle, local, midnight);
      if (bounds == null) continue;
      final (number, start, until) = bounds;
      if (next[cycle] == until) continue;
      next[cycle] = until;
      final q = (
        cycle: cycle,
        number: number,
        start: _utc(start, options.gmtOffset),
        until: _utc(until, options.gmtOffset),
        index: i,
        forecast: false,
      );
      latest[cycle] = q;
      if (display.historical) result.quarters.add(q);
    }
  }
  if (!display.historical) result.quarters.addAll(latest.values);
  if (result.quarters.length > display.history) {
    result.quarters.removeRange(0, result.quarters.length - display.history);
  }
  for (final e in next.entries) {
    var probe = e.value;
    for (var i = 0; i < display.future; i++) {
      if (e.key == QtCycle.weekly && probe.weekday > 4) {
        probe = probe.add(Duration(days: 8 - probe.weekday));
      }
      final (number, start, until) = _bounds(
        e.key,
        probe,
        DateTime.utc(probe.year, probe.month, probe.day),
      )!;
      result.quarters.add((
        cycle: e.key,
        number: number,
        start: _utc(start, options.gmtOffset),
        until: _utc(until, options.gmtOffset),
        index: bars.length,
        forecast: true,
      ));
      probe = until;
    }
  }
  if (display.drawings && options.enableSMT && comparisons.isNotEmpty) {
    final values = {
      for (final e in comparisons.entries)
        e.key: {
          for (final b in e.value)
            if (b.time <= bars.last.time) b.time: b,
        },
    };
    for (final bullish in [true, false]) {
      double extreme(Candle b, bool inverse) =>
          (bullish != inverse) ? -b.low : b.high;
      for (final radius in [5, if (options.showMicro) 2]) {
        int? prev;
        for (int i = radius; i < bars.length - radius; i++) {
          final v = extreme(bars[i], false);
          if (bars
              .getRange(i - radius, i + radius + 1)
              .any((b) => b != bars[i] && extreme(b, false) >= v)) {
            continue;
          }
          final from = prev;
          prev = i;
          if (from == null ||
              bars.skip(i + 1).any((b) => extreme(b, false) > v)) {
            continue;
          }
          final names = <String>[];
          for (final e in values.entries) {
            final a = e.value[bars[from].time], b = e.value[bars[i].time];
            if (a == null || b == null) continue;
            final inv = inverted.contains(e.key);
            if ((v > extreme(bars[from], false)) !=
                (extreme(b, inv) > extreme(a, inv))) {
              names.add(marketLabel(e.key));
            }
          }
          if (names.isNotEmpty &&
              !result.signals.any(
                (s) => s.from == from && s.to == i && s.bullish == bullish,
              )) {
            result.signals.add((
              from: from,
              to: i,
              bullish: bullish,
              symbols: names,
            ));
          }
        }
      }
    }
  }
  return result;
}

void paintQt(
  Canvas canvas,
  List<Candle> bars,
  int first,
  int end,
  double Function(int) x,
  double Function(num) y,
  double height, {
  int? timeframeSeconds,
  QtOptions options = const QtOptions(),
  Map<String, List<Candle>> comparisons = const {},
  Set<String> inverted = const {},
  QtStudy? cached,
}) {
  if (first >= end) return;
  final study =
      cached ??
      calculateQt(
        bars,
        timeframeSeconds: timeframeSeconds,
        options: options,
        comparisons: comparisons,
        inverted: inverted,
      );
  const colors = [
    Color(0xff435ad4),
    Color(0xff9d45c7),
    Color(0xff008877),
    Color(0xffcf5c27),
  ];
  void label(String s, Offset p, Color c) {
    final t = TextPainter(
      text: TextSpan(
        text: s,
        style: TextStyle(color: c, fontFamily: 'Roboto', fontSize: 10),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    t.paint(canvas, p);
    t.dispose();
  }

  final half = (x(1) - x(0)) / 2;
  canvas.save();
  canvas.clipRect(
    Rect.fromLTRB(x(0) - half, 0, x(end - first - 1) + half, height),
  );
  for (final z in study.zones) {
    if (z.start >= end || max(z.highEnd, z.lowEnd) < first) continue;
    final c = colors[['ASIA', 'LNDN', 'NYAM', 'NYPM'].indexOf(z.name)];
    final rect = Rect.fromLTRB(
      x(z.start - first) - half,
      y(z.high),
      x(z.last - first) + half,
      y(z.low),
    );
    canvas.drawRect(rect, Paint()..color = c.withAlpha(28));
    label(z.name, rect.topLeft - const Offset(0, 12), c);
    if (study.pivots) {
      for (final (start, last, price) in [
        (z.highAt, z.highEnd, z.high),
        (z.lowAt, z.lowEnd, z.low),
      ]) {
        canvas.drawLine(
          Offset(x(start - first), y(price)),
          Offset(x(last - first), y(price)),
          Paint()..color = c,
        );
      }
    }
  }
  for (final e in study.opens.entries) {
    if (e.value >= first && e.value < end) {
      label(
        e.key,
        Offset(x(e.value - first), y(bars[e.value].open)),
        colors.first,
      );
    }
  }
  for (final s in study.signals) {
    if (s.to < first || s.from >= end) continue;
    Offset at(int i) =>
        Offset(x(i - first), y(s.bullish ? bars[i].low : bars[i].high));
    final color = s.bullish ? colors[2] : colors[3];
    canvas.drawLine(
      at(s.from),
      at(s.to),
      Paint()
        ..color = color
        ..strokeWidth = 2,
    );
    label('SMT ${s.symbols.join(' ')}', at(s.to), color);
  }
  canvas.restore();
}

void paintQtRows(
  Canvas canvas,
  QtStudy study,
  Rect area,
  double Function(int) edge,
) {
  if (area.isEmpty || study.rows.isEmpty) return;
  final d = study.display;
  final rowHeight = area.height / study.rows.length;
  final border = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = d.borderWidth.toDouble()
    ..color = d.automaticBorder ? Colors.black : d.border;
  final fill = Paint()..isAntiAlias = false;
  canvas.save();
  canvas.clipRect(area);
  for (final q in study.quarters) {
    final left = edge(q.start), right = edge(q.until);
    if (left >= area.right || right <= area.left || right <= left) continue;
    final y = area.top + study.rows.indexOf(q.cycle) * rowHeight;
    final r = Rect.fromLTRB(
      max(area.left - 4, left),
      y,
      min(area.right + 4, right),
      y + rowHeight,
    );
    final color = d.quarterFill(q.number);
    canvas.drawRect(r, fill..color = color);
    if (d.borderWidth > 0 && right - left > d.borderWidth) {
      canvas.drawRect(r, border);
    }
    if (d.labels && rowHeight >= 14 && r.width >= 22) {
      final text = TextPainter(
        text: TextSpan(
          text: 'Q${q.number}',
          style: TextStyle(
            fontSize: 11,
            color:
                Color.alphaBlend(color, Colors.white).computeLuminance() > .18
                ? Colors.black
                : Colors.white,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      text.paint(canvas, r.center - Offset(text.width / 2, text.height / 2));
      text.dispose();
    }
  }
  canvas.restore();
}

class QtPaneTitle extends StatelessWidget {
  const QtPaneTitle(this.display, this.onAction, {super.key});
  final QtDisplay display;
  final ValueChanged<QtAction> onAction;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final compact = box.maxWidth < 250;
      final actions = [
        (QtAction.hide, Icons.visibility_outlined, 'Hide Pro QT KZ'),
        (QtAction.settings, Icons.settings_outlined, 'Quarter pane settings'),
        (QtAction.remove, Icons.delete_outline, 'Remove Pro QT KZ'),
      ];
      return Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: () => onAction(QtAction.settings),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 5),
                child: Text(
                  'Daye Quarterly Theory',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.black, fontSize: 13),
                ),
              ),
            ),
          ),
          if (!compact)
            Text(
              display.longestAtTop ? 'Top' : 'Bottom',
              style: const TextStyle(color: Colors.black, fontSize: 12),
            ),
          for (final (action, icon, tooltip) in actions)
            if (!compact || (action == QtAction.settings && box.maxWidth >= 90))
              SizedBox(
                width: 36,
                child: IconButton(
                  padding: EdgeInsets.zero,
                  icon: Icon(icon, color: Colors.black, size: 19),
                  tooltip: tooltip,
                  onPressed: () => onAction(action),
                ),
              ),
          SizedBox(
            width: min(36.0, box.maxWidth),
            child: PopupMenuButton<QtAction>(
              popUpAnimationStyle: TerminalMotion.popup(context),
              tooltip: 'Quarter pane actions',
              padding: EdgeInsets.zero,
              icon: const Icon(Icons.more_horiz, color: Colors.black, size: 20),
              onSelected: onAction,
              itemBuilder: (_) => [
                if (compact)
                  for (final (action, _, tooltip) in actions)
                    if (action != QtAction.settings || box.maxWidth < 90)
                      PopupMenuItem(value: action, child: Text(tooltip)),
                CheckedPopupMenuItem(
                  value: QtAction.labels,
                  checked: display.labels,
                  child: const Text('Show labels'),
                ),
                const PopupMenuItem(
                  value: QtAction.reverse,
                  child: Text('Reverse quarter rows'),
                ),
              ],
            ),
          ),
        ],
      );
    },
  );
}
