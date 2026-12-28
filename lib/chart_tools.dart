import 'dart:convert';
import 'dart:math' as math;

import 'markets.dart';

enum ScaleMode { regular, percent, log }

enum IndicatorPane { overlay, separate }

/// Converts source OHLC candles to Heikin Ashi candles while preserving time
/// and volume alignment with the source series.
List<Candle> heikinAshiBars(Iterable<Candle> source) {
  final result = <Candle>[];
  double? previousOpen;
  double? previousClose;
  for (final bar in source) {
    final close = (bar.open + bar.high + bar.low + bar.close) / 4;
    final open = previousOpen == null || previousClose == null
        ? (bar.open + bar.close) / 2
        : (previousOpen + previousClose) / 2;
    final high = math.max(bar.high, math.max(open, close));
    final low = math.min(bar.low, math.min(open, close));
    result.add(Candle(bar.time, open, high, low, close, bar.volume));
    previousOpen = open;
    previousClose = close;
  }
  return result;
}

class DrawingToolDefinition {
  const DrawingToolDefinition(this.id, this.name, this.group);
  final String id, name, group;
}

const drawingToolCatalog = <DrawingToolDefinition>[
  DrawingToolDefinition('crosshair', 'Crosshair', 'Tools'),
  DrawingToolDefinition('arrow', 'Arrow', 'Tools'),
  DrawingToolDefinition('path', 'Polyline Path', 'Tools'),
  DrawingToolDefinition('trendline', 'Trendline', 'Trend tools'),
  DrawingToolDefinition('ray', 'Ray', 'Trend tools'),
  DrawingToolDefinition('info_line', 'Info Line', 'Trend tools'),
  DrawingToolDefinition('extended', 'Extended Line', 'Trend tools'),
  DrawingToolDefinition('trend_angle', 'Trend Angle', 'Trend tools'),
  DrawingToolDefinition('hline', 'Horizontal Line', 'Trend tools'),
  DrawingToolDefinition('hray', 'Horizontal Ray', 'Trend tools'),
  DrawingToolDefinition('vline', 'Vertical Line', 'Trend tools'),
  DrawingToolDefinition('crossline', 'Crossline', 'Trend tools'),
  DrawingToolDefinition('channel', 'Parallel Channel', 'Trend tools'),
  DrawingToolDefinition('regression', 'Regression Trend', 'Trend tools'),
  DrawingToolDefinition('flat_top_bottom', 'Flat Top/Bottom', 'Trend tools'),
  DrawingToolDefinition('disjoint_channel', 'Disjoint Channel', 'Trend tools'),
  DrawingToolDefinition('pitchfork', 'Pitchfork', 'Trend tools'),
  DrawingToolDefinition('schiff_pitchfork', 'Schiff Pitchfork', 'Trend tools'),
  DrawingToolDefinition(
    'modified_schiff_pitchfork',
    'Modified Schiff Pitchfork',
    'Trend tools',
  ),
  DrawingToolDefinition('inside_pitchfork', 'Inside Pitchfork', 'Trend tools'),
  DrawingToolDefinition('fib', 'Fib Retracement', 'Gann and Fibonacci'),
  DrawingToolDefinition(
    'fib_ext',
    'Trend-Based Fib Extension',
    'Gann and Fibonacci',
  ),
  DrawingToolDefinition(
    'fib_fan',
    'Fib Speed Resistance Fan',
    'Gann and Fibonacci',
  ),
  DrawingToolDefinition('fib_channel', 'Fib Channel', 'Gann and Fibonacci'),
  DrawingToolDefinition('fib_time_zone', 'Fib Time Zone', 'Gann and Fibonacci'),
  DrawingToolDefinition('fib_circle', 'Fib Circle', 'Gann and Fibonacci'),
  DrawingToolDefinition('gann_box', 'Gann Box', 'Gann and Fibonacci'),
  DrawingToolDefinition('gann_fan', 'Gann Fan', 'Gann and Fibonacci'),
  DrawingToolDefinition('gann_square', 'Gann Square', 'Gann and Fibonacci'),
  DrawingToolDefinition('abcd', 'ABCD Pattern', 'Patterns'),
  DrawingToolDefinition('xabcd', 'XABCD Pattern', 'Patterns'),
  DrawingToolDefinition('cypher', 'Cypher Pattern', 'Patterns'),
  DrawingToolDefinition('triangle_pattern', 'Triangle Pattern', 'Patterns'),
  DrawingToolDefinition('three_drives', 'Three Drives', 'Patterns'),
  DrawingToolDefinition('head_shoulders', 'Head & Shoulders', 'Patterns'),
  DrawingToolDefinition('elliott_wave', 'Elliott Impulse Wave', 'Patterns'),
  DrawingToolDefinition('long_position', 'Long Position', 'Forecasting'),
  DrawingToolDefinition('short_position', 'Short Position', 'Forecasting'),
  DrawingToolDefinition('forecast', 'Forecast', 'Forecasting'),
  DrawingToolDefinition('bars_pattern', 'Bars Pattern', 'Forecasting'),
  DrawingToolDefinition('ghost_feed', 'Ghost Feed', 'Forecasting'),
  DrawingToolDefinition('projection', 'Projection', 'Forecasting'),
  DrawingToolDefinition('sector', 'Sector', 'Forecasting'),
  DrawingToolDefinition('anchored_vp', 'Fixed-Range Volume Profile', 'Volume'),
  DrawingToolDefinition('anchored_vwap', 'Anchored VWAP', 'Volume'),
  DrawingToolDefinition('price_range', 'Price Range', 'Measurement'),
  DrawingToolDefinition('date_range', 'Date Range', 'Measurement'),
  DrawingToolDefinition('measure', 'Measure', 'Measurement'),
  DrawingToolDefinition('rect', 'Rectangle', 'Shapes'),
  DrawingToolDefinition('circle', 'Circle', 'Shapes'),
  DrawingToolDefinition('triangle', 'Triangle', 'Shapes'),
  DrawingToolDefinition('brush', 'Brush', 'Brushes'),
  DrawingToolDefinition('highlighter', 'Highlighter', 'Brushes'),
  DrawingToolDefinition('text', 'Text Note', 'Annotations'),
  DrawingToolDefinition('callout', 'Callout Bubble', 'Annotations'),
];

class IndicatorDefinition {
  const IndicatorDefinition(this.id, this.name, this.category, this.pane);
  final String id, name, category;
  final IndicatorPane pane;
}

const indicatorCatalog = <IndicatorDefinition>[
  IndicatorDefinition(
    'pro-qt-kz',
    'Pro QT KZ',
    'Bundled Pine',
    IndicatorPane.overlay,
  ),
  IndicatorDefinition('volume', 'Volume', 'Volume', IndicatorPane.overlay),
  IndicatorDefinition(
    'supertrend',
    'Supertrend',
    'Volatility',
    IndicatorPane.overlay,
  ),
  IndicatorDefinition('adx14', 'ADX 14', 'Oscillators', IndicatorPane.separate),
  IndicatorDefinition('obv', 'OBV', 'Volume', IndicatorPane.separate),
  IndicatorDefinition(
    'sma20',
    'SMA 20',
    'Moving Averages',
    IndicatorPane.overlay,
  ),
  IndicatorDefinition(
    'ema20',
    'EMA 20',
    'Moving Averages',
    IndicatorPane.overlay,
  ),
  IndicatorDefinition(
    'bb20',
    'Bollinger Bands 20',
    'Volatility',
    IndicatorPane.overlay,
  ),
  IndicatorDefinition(
    'vwap',
    'Volume Weighted Average Price',
    'Volume',
    IndicatorPane.overlay,
  ),
  IndicatorDefinition('rsi14', 'RSI 14', 'Oscillators', IndicatorPane.separate),
  IndicatorDefinition(
    'macd',
    'MACD 12 26 9',
    'Oscillators',
    IndicatorPane.separate,
  ),
  IndicatorDefinition('atr14', 'ATR 14', 'Volatility', IndicatorPane.separate),
  IndicatorDefinition(
    'stoch14',
    'Stochastic 14 3',
    'Oscillators',
    IndicatorPane.separate,
  ),
];

double transformPrice(double price, double reference, ScaleMode mode) =>
    switch (mode) {
      ScaleMode.regular => price,
      ScaleMode.percent => (price / reference - 1) * 100,
      ScaleMode.log => math.log(price),
    };

double inversePrice(double value, double reference, ScaleMode mode) =>
    switch (mode) {
      ScaleMode.regular => value,
      ScaleMode.percent => reference * (1 + value / 100),
      ScaleMode.log => math.exp(value),
    };

class IndicatorValues {
  const IndicatorValues(this.overlays, this.panels);
  final Map<String, List<double?>> overlays, panels;
}

class ChartPoint {
  const ChartPoint(this.time, this.price);
  final int time;
  final double price;

  Map<String, Object> toJson() => {'time': time, 'price': price};

  factory ChartPoint.fromJson(Map<String, dynamic> json) => ChartPoint(
    (json['time'] as num).toInt(),
    (json['price'] as num).toDouble(),
  );

  @override
  bool operator ==(Object other) =>
      other is ChartPoint && other.time == time && other.price == price;

  @override
  int get hashCode => Object.hash(time, price);
}

// Windows accepts a closed tool list. Preserve the anchors and identify the
// Android variant in the optional title when exporting a simpler drawing.
const _windowsFallback = {
  'info_line': 'trendline',
  'trend_angle': 'trendline',
  'flat_top_bottom': 'path',
  'disjoint_channel': 'path',
};

String _drawingTool(Map<String, dynamic> json) {
  final tool = json['tool'] as String;
  final style = json['pitchforkStyle'];
  if (tool == 'pitchfork' &&
      const {'schiff', 'modified_schiff', 'inside'}.contains(style)) {
    return '${style}_pitchfork';
  }
  for (final entry in _windowsFallback.entries) {
    if (tool == entry.value && json['title'] == 'TVX: ${entry.key}') {
      return entry.key;
    }
  }
  return tool;
}

bool supportsDrawing45(String? tool) =>
    const {'trendline', 'fib', 'fib_circle'}.contains(tool);

// Defaults follow the public TradingView Advanced Charts drawing overrides.
// Saved drawings retain explicit colours and metadata; defaults affect new tools.
int defaultDrawingColor(String tool) => switch (tool) {
  'fib' ||
  'fib_ext' ||
  'fib_channel' ||
  'fib_time_zone' ||
  'fib_circle' ||
  'gann_fan' ||
  'gann_square' ||
  'forecast' ||
  'long_position' ||
  'short_position' => 0xff808080,
  'brush' => 0xff00bcd4,
  'highlighter' => 0xfff23645,
  'circle' => 0xffff9800,
  'triangle' ||
  'abcd' ||
  'xabcd' ||
  'cypher' ||
  'triangle_pattern' ||
  'three_drives' ||
  'head_shoulders' => 0xff089981,
  'bars_pattern' || 'ghost_feed' || 'projection' || 'sector' => 0xff2962ff,
  'elliott_wave' => 0xff3d85c6,
  'pitchfork' ||
  'schiff_pitchfork' ||
  'modified_schiff_pitchfork' ||
  'inside_pitchfork' ||
  'regression' => 0xfff23645,
  'anchored_vwap' => 0xff1e88e5,
  _ => 0xff2962ff,
};

Map<String, dynamic>? defaultDrawingMetadata(String tool) => switch (tool) {
  'fib' => _fibDefaults,
  'fib_ext' => _fibExtensionDefaults,
  'fib_channel' => _fibChannelDefaults,
  'fib_time_zone' => _fibTimeZoneDefaults,
  'fib_circle' => _fibCircleDefaults,
  'fib_fan' => _fibFanDefaults,
  'gann_fan' => _gannFanDefaults,
  'gann_square' => _gannSquareDefaults,
  'cypher' => _cypherDefaults,
  'triangle_pattern' => _trianglePatternDefaults,
  'three_drives' => _threeDrivesDefaults,
  'forecast' => _forecastDefaults,
  'bars_pattern' => _barsPatternDefaults,
  'ghost_feed' => _ghostFeedDefaults,
  'projection' => _projectionDefaults,
  'sector' => _sectorDefaults,
  _ => null,
};

const _fibDefaults = <String, dynamic>{
  'fibOneColor': false,
  'fibLevelStyles': <Map<String, dynamic>>[
    {'value': 0.0, 'enabled': true, 'color': 0xff808080},
    {'value': 0.236, 'enabled': true, 'color': 0xfff23645},
    {'value': 0.382, 'enabled': true, 'color': 0xffff9800},
    {'value': 0.5, 'enabled': true, 'color': 0xff4caf50},
    {'value': 0.618, 'enabled': true, 'color': 0xff089981},
    {'value': 0.786, 'enabled': true, 'color': 0xff00bcd4},
    {'value': 1.0, 'enabled': true, 'color': 0xff808080},
  ],
};

const _fibExtensionDefaults = <String, dynamic>{
  'fibOneColor': false,
  'fibLevelStyles': <Map<String, dynamic>>[
    {'value': 0.0, 'enabled': true, 'color': 0xff808080},
    {'value': .236, 'enabled': true, 'color': 0xfff23645},
    {'value': .382, 'enabled': true, 'color': 0xffff9800},
    {'value': .5, 'enabled': true, 'color': 0xff4caf50},
    {'value': .618, 'enabled': true, 'color': 0xff089981},
    {'value': .786, 'enabled': true, 'color': 0xff00bcd4},
    {'value': 1.0, 'enabled': true, 'color': 0xff808080},
    {'value': 1.272, 'enabled': true, 'color': 0xffff9800},
    {'value': 1.618, 'enabled': true, 'color': 0xff2962ff},
    {'value': 2.618, 'enabled': true, 'color': 0xfff23645},
  ],
};

const _fibCircleDefaults = <String, dynamic>{
  'fibOneColor': false,
  'fibLevelStyles': <Map<String, dynamic>>[
    {'value': 0.236, 'enabled': true, 'color': 0xfff23645},
    {'value': 0.382, 'enabled': true, 'color': 0xffff9800},
    {'value': 0.5, 'enabled': true, 'color': 0xff089981},
    {'value': 0.618, 'enabled': true, 'color': 0xff4caf50},
    {'value': 0.786, 'enabled': true, 'color': 0xff00bcd4},
    {'value': 1.0, 'enabled': true, 'color': 0xff808080},
  ],
};

const _fibFanDefaults = <String, dynamic>{
  'fibOneColor': false,
  'fibLevelStyles': <Map<String, dynamic>>[
    {'value': 0.0, 'enabled': true, 'color': 0xff808080},
    {'value': 0.25, 'enabled': true, 'color': 0xffff9800},
    {'value': 0.382, 'enabled': true, 'color': 0xff00bcd4},
    {'value': 0.5, 'enabled': true, 'color': 0xff4caf50},
    {'value': 0.618, 'enabled': true, 'color': 0xff089981},
    {'value': 0.75, 'enabled': true, 'color': 0xff2962ff},
    {'value': 1.0, 'enabled': true, 'color': 0xff808080},
  ],
};

const _fibChannelDefaults = <String, dynamic>{
  'showLevelLabels': false,
  'fibOneColor': false,
  'fibLevelStyles': <Map<String, dynamic>>[
    {'value': 0.0, 'enabled': true, 'color': 0xff808080},
    {'value': .236, 'enabled': true, 'color': 0xfff23645},
    {'value': .382, 'enabled': true, 'color': 0xffff9800},
    {'value': .5, 'enabled': true, 'color': 0xff4caf50},
    {'value': .618, 'enabled': true, 'color': 0xff089981},
    {'value': .786, 'enabled': true, 'color': 0xff00bcd4},
    {'value': 1.0, 'enabled': true, 'color': 0xff808080},
    {'value': 1.618, 'enabled': true, 'color': 0xff2962ff},
  ],
};

const _fibTimeZoneDefaults = <String, dynamic>{
  'showTrendLine': false,
  'showLevelLabels': false,
  'fibOneColor': false,
  'fibLevelStyles': <Map<String, dynamic>>[
    {'value': 0.0, 'enabled': true, 'color': 0xff808080},
    {'value': 1.0, 'enabled': true, 'color': 0xfff23645},
    {'value': 2.0, 'enabled': true, 'color': 0xffff9800},
    {'value': 3.0, 'enabled': true, 'color': 0xff4caf50},
    {'value': 5.0, 'enabled': true, 'color': 0xff089981},
    {'value': 8.0, 'enabled': true, 'color': 0xff00bcd4},
    {'value': 13.0, 'enabled': true, 'color': 0xff2962ff},
  ],
};

const _gannFanDefaults = <String, dynamic>{
  'fibOneColor': false,
  'fibLevelStyles': <Map<String, dynamic>>[
    {'value': .125, 'enabled': true, 'color': 0xfff23645},
    {'value': .25, 'enabled': true, 'color': 0xffff9800},
    {'value': .3333333333, 'enabled': true, 'color': 0xff4caf50},
    {'value': .5, 'enabled': true, 'color': 0xff089981},
    {'value': 1.0, 'enabled': true, 'color': 0xff808080},
    {'value': 2.0, 'enabled': true, 'color': 0xff00bcd4},
    {'value': 3.0, 'enabled': true, 'color': 0xff2962ff},
    {'value': 4.0, 'enabled': true, 'color': 0xfff23645},
    {'value': 8.0, 'enabled': true, 'color': 0xffff9800},
  ],
};

const _gannSquareDefaults = <String, dynamic>{'showTrendLine': false};

const _cypherDefaults = <String, dynamic>{
  'showFill': false,
  'fillOpacity': .12,
  'showLevelLabels': true,
};

const _trianglePatternDefaults = <String, dynamic>{
  'showFill': false,
  'fillOpacity': .12,
  'showLevelLabels': false,
};

const _threeDrivesDefaults = <String, dynamic>{
  'showFill': false,
  'fillOpacity': .12,
  'showLevelLabels': false,
};

const _forecastDefaults = <String, dynamic>{
  'showFill': false,
  'fillOpacity': .12,
  'showPriceLabels': false,
};

const _barsPatternDefaults = <String, dynamic>{
  'showFill': false,
  'fillOpacity': .12,
};

const _ghostFeedDefaults = <String, dynamic>{
  'showFill': false,
  'fillOpacity': .12,
};

const _projectionDefaults = <String, dynamic>{
  'showFill': false,
  'fillOpacity': .12,
};

const _sectorDefaults = <String, dynamic>{
  'showFill': false,
  'fillOpacity': .12,
};

const drawingDefaultsKey = 'tv_ultra_drawing_defaults_v1';

class DrawingDefaults {
  DrawingDefaults(String? raw) {
    if (raw == null) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        record.addAll(decoded);
        final saved = record['tools'];
        if (saved is Map<String, dynamic>) tools.addAll(saved);
      }
    } on FormatException {
      return;
    }
  }

  final record = <String, dynamic>{};
  final tools = <String, dynamic>{};
  static const keys = {
    'lineOpacity', 'borderWidth', 'borderOpacity', 'borderStyle', 'showBorder',
    'borderColor', 'stopColor', 'targetColor', 'fillColor', 'compactStats',
    'alwaysShowStats', 'showStats', 'arrowStart', 'arrowEnd',
    'snap45', 'showFill', 'fillOpacity', 'showLevelLabels', 'showPriceLabels',
    'showMidline', 'showTrendLine', 'extendLeft', 'extendRight', 'fibOneColor',
    'fibLevelStyles', 'fibLevels', 'reverseFib', 'fibPercent', 'fibLabelAlign',
    'fibLog', 'textColor', 'fontSize', 'textBold', 'textItalic', 'textAlign',
    'textVerticalAlign', 'visibilityRanges', 'visibleTimeframes', 'visible',
  };

  String save(ChartDrawing drawing) {
    tools[drawing.tool] = {
      'color': drawing.color, 'width': drawing.width, 'style': drawing.style,
      for (final entry in (drawing.original ?? const <String,dynamic>{}).entries)
        if (keys.contains(entry.key)) entry.key: _copyDrawingMetadataValue(entry.value),
    };
    return encode();
  }

  String reset(String tool) {
    tools.remove(tool);
    return encode();
  }

  String encode() => jsonEncode({...record, 'tools': tools});

  ChartDrawing apply(ChartDrawing drawing) {
    final saved = tools[drawing.tool];
    if (saved is! Map || saved['color'] is! int || saved['width'] is! num ||
        !(saved['width'] as num).isFinite ||
        !const {'solid','dashed','dotted'}.contains(saved['style'])) return drawing;
    return ChartDrawing(drawing.tool, drawing.points, text: drawing.text,
      color: saved['color'], width: (saved['width'] as num).toDouble().clamp(1, 6),
      style: saved['style'], locked: drawing.locked, sessionId: drawing.sessionId,
      original: {
        ...?drawing.original,
        for (final key in keys)
          if (saved.containsKey(key)) key: _copyDrawingMetadataValue(saved[key]),
      },
    );
  }
}

class ChartDrawing {
  const ChartDrawing(
    this.tool,
    this.points, {
    this.text = '',
    int? color,
    this.width = 1.5,
    this.style = 'solid',
    this.locked = false,
    this.sessionId,
    Map<String, dynamic>? original,
  }) : _color = color,
       _original = original;
  final String? sessionId;
  final Map<String, dynamic>? _original;
  Map<String, dynamic>? get original =>
      _original ?? defaultDrawingMetadata(tool);
  ChartDrawing withPoints(List<ChartPoint> next) => ChartDrawing(
    tool,
    next,
    text: text,
    color: color,
    width: width,
    style: style,
    locked: locked,
    sessionId: sessionId,
    original: original,
  );
  ChartDrawing ownedBy(String? id, {Map<String, dynamic>? metadata}) =>
      ChartDrawing(
        tool,
        points,
        text: text,
        color: color,
        width: width,
        style: style,
        locked: locked,
        sessionId: id,
        original: metadata,
      );
  Map<String, dynamic> windows(String id, String symbol, String frame) => {
    ...?original,
    ...toJson(),
    if ((tool == 'long_position' || tool == 'short_position') &&
        points.length >= 3)
      'points': [
        points[0],
        points[2],
        points[1],
      ].map((point) => point.toJson()).toList(),
    if (tool.endsWith('_pitchfork')) ...{
      'tool': 'pitchfork',
      'pitchforkStyle': tool.substring(0, tool.length - '_pitchfork'.length),
    },
    if (_windowsFallback[tool] case final fallback?) ...{
      'tool': fallback,
      'title': original?['title'] ?? 'TVX: $tool',
      if (tool == 'info_line') 'showStats': true,
    },
    'id': original?['id'] ?? id,
    'symbol': symbol,
    'timeframe': original?['timeframe'] ?? frame,
    'color': '#${(color & 0xffffff).toRadixString(16).padLeft(6, '0')}',
    if (original?['textColor'] case final int textColor)
      'textColor': '#${(textColor & 0xffffff).toRadixString(16).padLeft(6, '0')}',
    'lineWidth': width,
    'lineStyle': style,
    'visible': original?['visible'] ?? true,
    if (sessionId != null) 'backtestSessionId': sessionId,
  }..remove('visibilityRanges');
  final int? _color;
  int get color => _color ?? defaultDrawingColor(tool);
  final double width;
  final String style;
  final bool locked;
  final String tool;
  final List<ChartPoint> points;
  final String text;

  Map<String, Object> toJson() => {
    'tool': tool,
    if (sessionId != null) 'backtestSessionId': sessionId!,
    'points': points.map((point) => point.toJson()).toList(),
    'text': text,
    'color': color,
    'width': width,
    'style': style,
    'locked': locked,
    if (original case final metadata?)
      for (final entry in metadata.entries)
        if (entry.value != null &&
            !const {
              'tool',
              'backtestSessionId',
              'points',
              'text',
              'color',
              'width',
              'style',
              'lineWidth',
              'lineStyle',
              'locked',
            }.contains(entry.key))
          entry.key: entry.value as Object,
  };

  factory ChartDrawing.fromJson(Map<String, dynamic> json) => ChartDrawing(
    _drawingTool(json),
    [
      for (final point in json['points'] as List)
        ChartPoint.fromJson(Map<String, dynamic>.from(point as Map)),
    ],
    text: json['text'] as String? ?? '',
    sessionId: json['backtestSessionId'],
    original: json,
    color: json['color'] is int
        ? json['color']
        : int.tryParse(
                (json['color'] ?? '').toString().replaceFirst('#', 'ff'),
                radix: 16,
              ) ??
              0xff2962ff,
    width:
        (json['width'] as num?)?.toDouble().clamp(1, 6) ??
        (json['lineWidth'] as num?)?.toDouble().clamp(1, 6) ??
        1.5,
    style: const {'solid', 'dashed', 'dotted'}.contains(json['style'])
        ? json['style'] as String
        : const {'solid', 'dashed', 'dotted'}.contains(json['lineStyle'])
        ? json['lineStyle'] as String
        : 'solid',
    locked: json['locked'] == true,
  );

  factory ChartDrawing.fromWindowsJson(Map<String, dynamic> json) {
    if (json['textColor'] is String) json = {...json, 'textColor': _templateColor(json['textColor'])};
    final drawing = ChartDrawing.fromJson(json);
    if ((drawing.tool != 'long_position' && drawing.tool != 'short_position') ||
        drawing.points.length < 3) {
      return drawing;
    }
    final points = drawing.points;
    // Older mobile replay records stored stop first under the same schema.
    final direction = drawing.tool == 'long_position' ? 1 : -1;
    if (drawing.sessionId != null &&
        json['id'].toString().startsWith('mobile-${drawing.sessionId}-') &&
        (points[1].price - points[0].price) * direction < 0 &&
        (points[2].price - points[0].price) * direction > 0) {
      return drawing;
    }
    return drawing.withPoints([
      points[0],
      points[2],
      points[1],
      ...points.skip(3),
    ]);
  }
}

/// A reusable style and metadata preset for an existing drawing.
/// Templates do not contain geometry; applying one keeps the selected
/// drawing's points, text, session ownership, and tool.
class DrawingTemplate {
  const DrawingTemplate({
    required this.id,
    required this.name,
    required this.tool,
    required this.color,
    required this.width,
    required this.style,
    this.metadata = const {},
  });

  final String id;
  final String name;
  final String tool;
  final int color;
  final double width;
  final String style;
  final Map<String, dynamic> metadata;

  factory DrawingTemplate.fromDrawing(String name, ChartDrawing drawing) =>
      DrawingTemplate(
        id: 'template-${DateTime.now().microsecondsSinceEpoch}',
        name: name,
        tool: drawing.tool,
        color: drawing.color,
        width: drawing.width,
        style: drawing.style,
        metadata: _templateMetadata(drawing.original),
      );

  factory DrawingTemplate.fromJson(Map<String, dynamic> json) {
    final name = (json['name'] as String? ?? '').trim();
    final tool = (json['tool'] as String? ?? '').trim();
    if (name.isEmpty || tool.isEmpty) {
      throw const FormatException('Invalid drawing template name or tool');
    }
    final rawMetadata = json['metadata'];
    return DrawingTemplate(
      id: (json['id'] as String? ?? '').trim().isEmpty
          ? 'template-${DateTime.now().microsecondsSinceEpoch}'
          : (json['id'] as String).trim(),
      name: name,
      tool: tool,
      color: _templateColor(json['color']),
      width: ((json['width'] as num?)?.toDouble() ?? 1.5).clamp(1, 6),
      style: const {'solid', 'dashed', 'dotted'}.contains(json['style'])
          ? json['style'] as String
          : 'solid',
      metadata: rawMetadata is Map
          ? _copyDrawingMetadata(Map<String, dynamic>.from(rawMetadata))
          : const {},
    );
  }

  Map<String, Object> toJson() => {
    'id': id,
    'name': name,
    'tool': tool,
    'color': color,
    'width': width,
    'style': style,
    if (metadata.isNotEmpty) 'metadata': _copyDrawingMetadata(metadata),
  };

  ChartDrawing applyTo(ChartDrawing drawing) => ChartDrawing(
    drawing.tool,
    drawing.points,
    text: drawing.text,
    color: color,
    width: width,
    style: style,
    locked: drawing.locked,
    sessionId: drawing.sessionId,
    original: {
      ..._drawingMetadataForTemplate(drawing),
      ..._copyDrawingMetadata(metadata),
      'color': color,
      'width': width,
      'style': style,
      'lineWidth': width,
      'lineStyle': style,
      'templateId': id,
    },
  );
}

Map<String, dynamic> _drawingMetadataForTemplate(ChartDrawing drawing) {
  final defaults = _copyDrawingMetadata(defaultDrawingMetadata(drawing.tool));
  final existing = _copyDrawingMetadata(drawing.original);
  const settingKeys = {
    'snap45',
    'showFill',
    'fillOpacity',
    'showLevelLabels',
    'showPriceLabels',
    'showMidline',
    'showTrendLine',
    'extendLeft',
    'extendRight',
    'fibOneColor',
    'fibLevelStyles',
    'fibLevels',
    'reverseFib',
    'fibPercent',
    'fibLabelAlign',
    'fibLog',
    'textColor',
    'fontSize',
    'textBold',
    'textItalic',
    'visibilityRanges',
  };
  return {
    for (final entry in existing.entries)
      if (!settingKeys.contains(entry.key)) entry.key: entry.value,
    ...defaults,
  };
}

int _templateColor(dynamic value) {
  if (value is int) return value;
  final text = value?.toString().replaceFirst('#', 'ff') ?? '';
  return int.tryParse(text, radix: 16) ?? 0xff2962ff;
}

Map<String, dynamic> _copyDrawingMetadata(Map<String, dynamic>? value) {
  if (value == null) return <String, dynamic>{};
  return {
    for (final entry in value.entries)
      entry.key: _copyDrawingMetadataValue(entry.value),
  };
}

dynamic _copyDrawingMetadataValue(dynamic value) => switch (value) {
  Map() => {
    for (final entry in value.entries)
      entry.key.toString(): _copyDrawingMetadataValue(entry.value),
  },
  List() => [for (final item in value) _copyDrawingMetadataValue(item)],
  _ => value,
};

Map<String, dynamic> _templateMetadata(Map<String, dynamic>? value) {
  if (value == null) return <String, dynamic>{};
  const reserved = {
    'tool',
    'points',
    'text',
    'color',
    'lineWidth',
    'lineStyle',
    'locked',
    'backtestSessionId',
    'id',
    'alertId',
    'visible',
    'visibleTimeframes',
    'visibilityRanges',
    'textAlign',
    'textVerticalAlign',
    'timeframe',
    'symbol',
    'templateId',
  };
  return _copyDrawingMetadata({
    for (final entry in value.entries)
      if (!reserved.contains(entry.key)) entry.key: entry.value,
  });
}

List<Map<String, dynamic>> drawingFibSettings(ChartDrawing drawing) {
  final configured = drawing.original?['fibLevelStyles'];
  if (configured is List) {
    return [
      for (final row in configured.take(64))
        if (row is Map && row['value'] is num && (row['value'] as num).isFinite)
          {
            'value': (row['value'] as num).toDouble(),
            'enabled': row['enabled'] != false,
            'color': row['color'] is int ? row['color'] : drawing.color,
          },
    ];
  }
  final legacy = drawing.original?['fibLevels'];
  final values = legacy is List
      ? legacy.whereType<num>().where((v) => v.isFinite).take(64)
      : [
          0.0,
          .236,
          .382,
          .5,
          .618,
          .786,
          1.0,
          if (drawing.tool == 'fib_ext') ...[1.272, 1.618, 2.618],
        ];
  return [
    for (final value in values)
      {'value': value.toDouble(), 'enabled': true, 'color': drawing.color},
  ];
}

List<Map<String, dynamic>> drawingActiveFibLevels(ChartDrawing drawing) =>
    drawingFibSettings(drawing)
        .where(
          (level) =>
              level['enabled'] == true &&
              (!['fib', 'fib_ext'].contains(drawing.tool) ||
                  drawingFibPrice(drawing, level['value'] as num).isFinite),
        )
        .toList();

/// Validated presentation metadata shared by settings, persistence and painting.
({int color, double fontSize, bool bold, bool italic}) drawingTextAppearance(
  ChartDrawing d,
) {
  final rawColor = d.original?['textColor'];
  final rawSize = d.original?['fontSize'];
  return (
    color: rawColor is int && rawColor >= 0 && rawColor <= 0xffffffff
        ? rawColor
        : d.color,
    fontSize: rawSize is num && rawSize.isFinite
        ? rawSize.toDouble().clamp(8, 32)
        : 12,
    bold: d.original?['textBold'] == true,
    italic: d.original?['textItalic'] == true,
  );
}

const drawingIntervalGroups = <String, (String, int)>{
  's': ('Seconds', 59),
  'm': ('Minutes', 59),
  'h': ('Hours', 24),
  'D': ('Days', 366),
  'W': ('Weeks', 52),
  'M': ('Months', 12),
};

bool drawingVisibleOnFrame(ChartDrawing drawing, String frame) {
  if (drawing.original?['visible'] == false) return false;
  final intervals = drawing.original?['visibleTimeframes'];
  if (intervals is List && !intervals.contains(frame)) return false;
  if (frame.isEmpty) return true;
  final definition = drawingIntervalGroups[frame.substring(frame.length - 1)];
  final ranges = drawing.original?['visibilityRanges'];
  if (definition == null || ranges is! Map) return true;
  final range = ranges[definition.$1];
  if (range is! Map) return true;
  if (range['enabled'] == false) return false;
  final amount = int.tryParse(frame.substring(0, frame.length - 1));
  final low = range['min'], high = range['max'];
    if (amount == null || low is! int || high is! int || low < 1 || high < low) {
    return true;
    }
  return amount >= low && amount <= high;
}

double drawingFibPrice(ChartDrawing drawing, num ratio) {
  final reverse = drawing.original?['reverseFib'] == true;
  final from = drawing.points[reverse ? 1 : 0].price;
  final to = drawing.points[reverse ? 0 : 1].price;
  final extension = drawing.tool == 'fib_ext' && drawing.points.length >= 3;
  final start = extension ? drawing.points[2].price : to;
  if (drawing.original?['fibLog'] == true && from > 0 && to > 0 && start > 0) {
    return math.exp(
      math.log(start) +
          (math.log(to) - math.log(from)) * (extension ? 1 : -1) * ratio,
    );
  }
  return start + (to - from) * (extension ? 1 : -1) * ratio;
}

typedef StudyInputs = Map<String, Map<String, num>>;
const studyDefaults = <String, Map<String, num>>{
  'volume': {'opacity': 42},
  'adx14': {'period': 14},
  'sma20': {'period': 20},
  'ema20': {'period': 20},
  'bb20': {'period': 20, 'stdDev': 2},
  'supertrend': {'period': 10, 'multiplier': 3},
  'rsi14': {'period': 14},
  'macd': {'fast': 12, 'slow': 26, 'signal': 9},
  'atr14': {'period': 14},
  'stoch14': {'period': 14, 'smooth': 3},
};
bool validStudyValue(String key, num value) =>
    value.isFinite &&
    (key == 'opacity'
        ? value >= 0 && value <= 100
        : value > 0 &&
              value <= 10000 &&
              (key == 'stdDev' || key == 'multiplier' || value % 1 == 0));
StudyInputs readStudyInputs(dynamic raw) {
  final out = <String, Map<String, num>>{};
  if (raw is Map) {
    for (final e in studyDefaults.entries) {
      final values = raw[e.key];
      if (values is! Map) continue;
      for (final k in e.value.keys) {
        final v = values[k];
        if (v is num && validStudyValue(k, v)) (out[e.key] ??= {})[k] = v;
      }
    }
  }
  return out;
}

String studyLabel(IndicatorDefinition d, StudyInputs inputs) {
  final values = inputs[d.id];
  if (values == null) return d.name;
  final defaults = studyDefaults[d.id]!;
  final suffix = [
    for (final key in defaults.keys)
      if (key != 'opacity') values[key] ?? defaults[key],
  ].join(' ');
  return suffix.isEmpty
      ? d.name
      : '${d.name.replaceFirst(RegExp(r'( [0-9]+)+$'), '')} $suffix';
}

IndicatorValues calculateIndicators(
  List<Candle> bars,
  Set<String> selected, {
  StudyInputs inputs = const {},
}) {
  num value(String id, String field) =>
      inputs[id]?[field] ?? studyDefaults[id]![field]!;
  int period(String id) => value(id, 'period').toInt();
  for (int i = 0; i < bars.length; i++) {
    final b = bars[i];
    if ((i > 0 && b.time <= bars[i - 1].time) ||
        [b.open, b.high, b.low, b.close, b.volume].any((v) => !v.isFinite) ||
        b.low > math.min(b.open, b.close) ||
        b.high < math.max(b.open, b.close) ||
        b.volume < 0) {
      throw const FormatException(
        'Check for invalid or unordered indicator bars.',
      );
    }
  }

  final close = bars.map((b) => b.close).toList(growable: false);
  final overlays = <String, List<double?>>{};
  final panels = <String, List<double?>>{};
  if (selected.contains('volume')) {
    overlays['Volume'] = [for (final b in bars) b.volume];
  }
  if (selected.contains('obv')) {
    double current = 0;
    panels['OBV'] = [
      for (int i = 0; i < bars.length; i++)
        i == 0
            ? 0.0
            : current += (close[i] - close[i - 1]).sign * bars[i].volume,
    ];
  }
  if (selected.contains('adx14')) {
    final length = period('adx14');
    final dx = List<double?>.filled(bars.length, null);
    double plus = 0, minus = 0;
    if (bars.length > length * 2) {
      for (int i = 1; i < bars.length; i++) {
        final up = bars[i].high - bars[i - 1].high,
            down = bars[i - 1].low - bars[i].low;
        if (i > length) {
          plus -= plus / length;
          minus -= minus / length;
        }
        if (up > down && up > 0) plus += up;
        if (down > up && down > 0) minus += down;
        if (i >= length) {
          dx[i] = plus + minus == 0
              ? 0
              : 100 * (plus - minus).abs() / (plus + minus);
        }
      }
    }
    panels['ADX $length'] = _rma(dx, length);
  }

  if (selected.contains('sma20')) {
    final n = period('sma20');
    overlays['SMA $n'] = _sma(close, n);
  }
  if (selected.contains('ema20')) {
    final n = period('ema20');
    overlays['EMA $n'] = _ema(close, n);
  }
  if (selected.contains('bb20')) {
    final n = period('bb20'), factor = value('bb20', 'stdDev');
    final middle = List<double?>.filled(close.length, null);
    final upper = <double?>[], lower = <double?>[];
    for (int i = 0; i < close.length; i++) {
      if (i < n - 1) {
        upper.add(null);
        lower.add(null);
        continue;
      }
      final mean = close.getRange(i - n + 1, i + 1).reduce((a, b) => a + b) / n;
      middle[i] = mean;
      final variance =
          close
              .getRange(i - n + 1, i + 1)
              .fold<double>(
                0,
                (sum, value) => sum + math.pow(value - mean, 2),
              ) /
          n;
      final deviation = math.sqrt(variance);
      upper.add(mean + factor * deviation);
      lower.add(mean - factor * deviation);
    }
    overlays
      ..['BB Middle'] = middle
      ..['BB Upper'] = upper
      ..['BB Lower'] = lower;
  }
  if (selected.contains('vwap')) {
    double volume = 0, total = 0;
    overlays['VWAP'] = bars.map((b) {
      final weight = math.max(1.0, b.volume);
      volume += weight;
      total += (b.high + b.low + b.close) / 3 * weight;
      return total / volume;
    }).toList();
  }
  if (selected.contains('rsi14')) {
    final gains = <double?>[null], losses = <double?>[null];
    for (int i = 1; i < close.length; i++) {
      final change = close[i] - close[i - 1];
      gains.add(math.max(0, change));
      losses.add(math.max(0, -change));
    }
    final n = period('rsi14');
    final averageGain = _rma(gains, n), averageLoss = _rma(losses, n);
    panels['RSI $n'] = [
      for (int i = 0; i < close.length; i++)
        averageGain[i] == null || averageLoss[i] == null
            ? null
            : averageLoss[i] == 0
            ? (averageGain[i] == 0 ? 50 : 100)
            : 100 - 100 / (1 + averageGain[i]! / averageLoss[i]!),
    ];
  }
  if (selected.contains('macd')) {
    final fast = _ema(close, value('macd', 'fast').toInt()),
        slow = _ema(close, value('macd', 'slow').toInt());
    final macd = <double?>[
      for (int i = 0; i < close.length; i++)
        fast[i] == null || slow[i] == null ? null : fast[i]! - slow[i]!,
    ];
    final signal = _emaNullable(macd, value('macd', 'signal').toInt());
    panels
      ..['MACD'] = macd
      ..['MACD Signal'] = signal
      ..['MACD Histogram'] = [
        for (int i = 0; i < close.length; i++)
          macd[i] == null || signal[i] == null ? null : macd[i]! - signal[i]!,
      ];
  }
  if (selected.contains('atr14') || selected.contains('supertrend')) {
    final trueRange = <double?>[];
    for (int i = 0; i < bars.length; i++) {
      final b = bars[i];
      trueRange.add(
        i == 0
            ? null
            : math.max(
                b.high - b.low,
                math.max(
                  (b.high - bars[i - 1].close).abs(),
                  (b.low - bars[i - 1].close).abs(),
                ),
              ),
      );
    }
    if (selected.contains('atr14')) {
      final n = period('atr14');
      panels['ATR $n'] = _rma(trueRange, n);
    }
    if (selected.contains('supertrend')) {
      final n = period('supertrend');
      final atr = _rma(trueRange, n),
          line = List<double?>.filled(bars.length, null);
      double upper = 0, lower = 0;
      bool up = true;
      for (int i = n; i < bars.length; i++) {
        final mid = (bars[i].high + bars[i].low) / 2,
            radius = atr[i]! * value('supertrend', 'multiplier');
        if (i == n || close[i - 1] > upper || mid + radius < upper) {
          upper = mid + radius;
        }
        if (i == n || close[i - 1] < lower || mid - radius > lower) {
          lower = mid - radius;
        }
        if (i == n) {
          up = close[i] >= mid;
        } else if (up && close[i] < lower) {
          up = false;
        } else if (!up && close[i] > upper) {
          up = true;
        }
        line[i] = up ? lower : upper;
      }
      overlays['Supertrend'] = line;
    }
  }
  if (selected.contains('stoch14')) {
    final n = period('stoch14'), smoothing = value('stoch14', 'smooth').toInt();
    final k = <double?>[];
    for (int i = 0; i < bars.length; i++) {
      if (i < n - 1) {
        k.add(null);
        continue;
      }
      final low = bars
          .getRange(i - n + 1, i + 1)
          .map((b) => b.low)
          .reduce(math.min);
      final high = bars
          .getRange(i - n + 1, i + 1)
          .map((b) => b.high)
          .reduce(math.max);
      k.add(high == low ? 50 : 100 * (close[i] - low) / (high - low));
    }
    final smooth = _smaNullable(k, smoothing);
    panels
      ..['Stochastic %K'] = smooth
      ..['Stochastic %D'] = _smaNullable(smooth, smoothing);
  }
  return IndicatorValues(overlays, panels);
}

List<double?> _sma(List<double> values, int length) => _smaNullable(
  values.map<double?>((value) => value).toList(growable: false),
  length,
);

List<double?> _smaNullable(List<double?> values, int length) {
  final result = List<double?>.filled(values.length, null);
  double sum = 0;
  int count = 0;
  for (int i = 0; i < values.length; i++) {
    final value = values[i];
    if (value != null) {
      sum += value;
      count++;
    }
    if (i >= length) {
      final old = values[i - length];
      if (old != null) {
        sum -= old;
        count--;
      }
    }
    if (i >= length - 1 && count == length) result[i] = sum / length;
  }
  return result;
}

List<double?> _ema(List<double> values, int length) => _emaNullable(
  values.map<double?>((value) => value).toList(growable: false),
  length,
);

List<double?> _emaNullable(List<double?> values, int length) {
  final result = List<double?>.filled(values.length, null);
  final seed = <double>[];
  final alpha = 2 / (length + 1);
  double? previous;
  for (int i = 0; i < values.length; i++) {
    final value = values[i];
    if (value == null) continue;
    if (previous == null) {
      seed.add(value);
      if (seed.length == length) {
        previous = seed.reduce((a, b) => a + b) / length;
        result[i] = previous;
      }
    } else {
      previous = alpha * value + (1 - alpha) * previous;
      result[i] = previous;
    }
  }
  return result;
}

List<double?> _rma(List<double?> values, int length) {
  final result = List<double?>.filled(values.length, null);
  final seed = <double>[];
  double? previous;
  for (int i = 0; i < values.length; i++) {
    final value = values[i];
    if (value == null) continue;
    if (previous == null) {
      seed.add(value);
      if (seed.length == length) {
        previous = seed.reduce((a, b) => a + b) / length;
        result[i] = previous;
      }
    } else {
      previous = (previous * (length - 1) + value) / length;
      result[i] = previous;
    }
  }
  return result;
}
