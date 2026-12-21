import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/chart_tools.dart';
import 'package:tvx_pro/markets.dart';

void main() {
  test(
    'drawing caption styles validate metadata and survive serialization',
    () {
      final drawing = ChartDrawing(
        'trendline',
        const [ChartPoint(60, 1), ChartPoint(120, 2)],
        original: {
          'textColor': 0xfff23645,
          'fontSize': 14,
          'textBold': true,
          'textItalic': true,
        },
      );
      final restored = ChartDrawing.fromJson(drawing.toJson());
      expect(drawingTextAppearance(restored), (
        color: 0xfff23645,
        fontSize: 14.0,
        bold: true,
        italic: true,
      ));
      final invalid = ChartDrawing(
        'text',
        const [ChartPoint(60, 1)],
        color: 0xff112233,
        original: {'textColor': 'bad', 'fontSize': double.nan},
      );
      expect(drawingTextAppearance(invalid), (
        color: 0xff112233,
        fontSize: 12.0,
        bold: false,
        italic: false,
      ));
    },
  );
  test(
    'interval ranges filter numeric units and preserve legacy selections',
    () {
      ChartDrawing drawing(Map<String, dynamic> metadata) => ChartDrawing(
        'trendline',
        const [ChartPoint(60, 1), ChartPoint(120, 2)],
        original: metadata,
      );
      final d = drawing({
        'visibilityRanges': {
          'Minutes': {'enabled': true, 'min': 5, 'max': 30},
          'Hours': {'enabled': false, 'min': 1, 'max': 24},
        },
      });
      expect(drawingVisibleOnFrame(d, '1m'), false);
      expect(drawingVisibleOnFrame(d, '5m'), true);
      expect(drawingVisibleOnFrame(d, '30m'), true);
      expect(drawingVisibleOnFrame(d, '45m'), false);
      expect(drawingVisibleOnFrame(d, '1h'), false);
      expect(drawingVisibleOnFrame(d, '1M'), true);
      expect(
        drawingVisibleOnFrame(
          drawing({
            'visibleTimeframes': ['1m'],
          }),
          '5m',
        ),
        false,
      );
      expect(drawingVisibleOnFrame(drawing({'visible': false}), '1m'), false);
    },
  );

  test('Heikin Ashi preserves time and volume while smoothing OHLC', () {
    final bars = heikinAshiBars([
      const Candle(60, 10, 14, 8, 12, 3),
      const Candle(120, 12, 16, 10, 14, 5),
    ]);

    expect(bars.length, 2);
    expect(bars[0].time, 60);
    expect(bars[0].open, 11);
    expect(bars[0].high, 14);
    expect(bars[0].low, 8);
    expect(bars[0].close, 11);
    expect(bars[0].volume, 3);
    expect(bars[1].time, 120);
    expect(bars[1].open, 11);
    expect(bars[1].high, 16);
    expect(bars[1].low, 10);
    expect(bars[1].close, 13);
    expect(bars[1].volume, 5);
  });

  test(
    'new drawing defaults survive persistence without recolouring old tools',
    () {
      const points = [ChartPoint(60, 100), ChartPoint(120, 200)];
      for (final tool in [
        'fib',
        'fib_ext',
        'fib_channel',
        'fib_time_zone',
        'fib_circle',
        'fib_fan',
        'gann_fan',
      ]) {
        final fresh = ChartDrawing(tool, points);
        expect(fresh.original!['fibOneColor'], false);
        expect(
          drawingFibSettings(fresh).map((v) => v['color']).toSet().length,
          greaterThan(3),
        );
        final restored = ChartDrawing.fromJson(fresh.toJson());
        expect(drawingFibSettings(restored), drawingFibSettings(fresh));
        expect(restored.color, fresh.color);
        final old = ChartDrawing.fromJson({
          'tool': tool,
          'points': points.map((v) => v.toJson()).toList(),
          'color': 0xff112233,
        });
        expect(old.color, 0xff112233);
        expect(old.original!['fibOneColor'], isNull);
        expect(
          drawingFibSettings(old).every((v) => v['color'] == 0xff112233),
          true,
        );
      }
      expect(const ChartDrawing('brush', points).color, 0xff00bcd4);
      expect(const ChartDrawing('circle', points).color, 0xffff9800);
      expect(const ChartDrawing('triangle', points).color, 0xff089981);
      for (final tool in ['cypher', 'triangle_pattern', 'three_drives']) {
        final drawing = ChartDrawing(tool, points);
        expect(drawing.color, 0xff089981, reason: tool);
        expect(drawing.original, isNotNull, reason: tool);
        expect(drawing.original!['showFill'], false, reason: tool);
      }
      for (final tool in [
        'forecast',
        'bars_pattern',
        'ghost_feed',
        'projection',
        'sector',
      ]) {
        final drawing = ChartDrawing(tool, points);
        expect(drawing.original, isNotNull, reason: tool);
        expect(drawing.original!['showFill'], false, reason: tool);
      }
      expect(const ChartDrawing('trendline', points).color, 0xff2962ff);
      expect(
        const ChartDrawing('circle', points, color: 0xff123456).color,
        0xff123456,
      );
      expect(
        drawingFibSettings(const ChartDrawing('fib', points))[2]['color'],
        0xffff9800,
      );
      expect(
        drawingFibSettings(
          const ChartDrawing('fib_circle', points),
        )[2]['color'],
        0xff089981,
      );
    },
  );

  test(
    'Windows target precedes stop and native saved points stay unchanged',
    () {
      for (final long in [true, false]) {
        final native = ChartDrawing(long ? 'long_position' : 'short_position', [
          const ChartPoint(60, 100),
          ChartPoint(120, long ? 95 : 105),
          ChartPoint(120, long ? 110 : 90),
        ]);
        final exported = native.windows('id', 'EURUSD', '1m');
        expect(exported['points'][1]['price'], long ? 110 : 90);
        expect(ChartDrawing.fromWindowsJson(exported).points, native.points);
        expect(ChartDrawing.fromJson(native.toJson()).points, native.points);
        final legacy = {...exported, ...native.toJson(), 'id': 'mobile-test-1'};
        expect(ChartDrawing.fromJson(legacy).points, native.points);
      }
    },
  );
  test('percent and logarithmic scales preserve price relationships', () {
    expect(transformPrice(110, 100, ScaleMode.percent), closeTo(10, 1e-12));
    expect(inversePrice(10, 100, ScaleMode.percent), closeTo(110, 1e-12));
    expect(transformPrice(100, 100, ScaleMode.log), closeTo(4.605170, 1e-6));
    expect(
      inversePrice(transformPrice(125, 100, ScaleMode.log), 100, ScaleMode.log),
      closeTo(125, 1e-10),
    );
    expect(transformPrice(12, 100, ScaleMode.regular), 12);
  });

  test('native indicators return aligned overlays and oscillator panels', () {
    final bars = [
      for (int i = 1; i <= 60; i++)
        Candle(i * 60, i.toDouble(), i + 1, i - 1, i.toDouble(), 10),
    ];
    final result = calculateIndicators(bars, {
      'sma20',
      'ema20',
      'bb20',
      'rsi14',
      'macd',
      'atr14',
      'vwap',
    });

    expect(result.overlays['SMA 20']![18], isNull);
    expect(result.overlays['SMA 20']![19], 10.5);
    expect(result.overlays['SMA 20']![20], 11.5);
    expect(result.overlays['EMA 20']![19], 10.5);
    expect(result.overlays['EMA 20']![20], closeTo(11.5, 1e-12));
    expect(result.overlays['BB Upper']![19], closeTo(22.0325626, .001));
    expect(result.panels['RSI 14']![13], isNull);
    expect(result.panels['RSI 14']![14], 100);
    expect(result.panels['ATR 14']![13], isNull);
    expect(result.panels['ATR 14']![14], 2);
    expect(result.panels['MACD']![25], isNotNull);
    expect(result.overlays['VWAP']![59], 30.5);
    expect(
      result.overlays.values.every((line) => line.length == bars.length),
      isTrue,
    );
    expect(
      result.panels.values.every((line) => line.length == bars.length),
      isTrue,
    );
  });

  test('new catalog entries select aligned series even without bars', () {
    final panes = {for (final item in indicatorCatalog) item.id: item.pane};
    expect(panes['volume'], IndicatorPane.overlay);
    expect(panes['supertrend'], IndicatorPane.overlay);
    expect(panes['adx14'], IndicatorPane.separate);
    expect(panes['obv'], IndicatorPane.separate);
    final result = calculateIndicators([], panes.keys.toSet());
    expect(result.overlays['Volume'], isEmpty);
    expect(result.overlays['Supertrend'], isEmpty);
    expect(result.panels['ADX 14'], isEmpty);
    expect(result.panels['OBV'], isEmpty);
  });

  test('Volume stays raw and OBV signs volume by consecutive closes', () {
    final result = calculateIndicators(
      const [
        Candle(1, 10, 10, 10, 10, 100),
        Candle(2, 13, 13, 12, 12, 4),
        Candle(3, 11, 12, 11, 12, 7),
        Candle(4, 8, 9, 8, 9, 6),
        Candle(5, 10, 10, 10, 10, 0),
      ],
      {'volume', 'obv'},
    );
    expect(result.overlays['Volume'], [100, 4, 7, 6, 0]);
    expect(result.panels['OBV'], [0, 4, 4, -2, -2]);
  });

  test('VWAP gives zero and fractional volume a minimum weight of one', () {
    final result = calculateIndicators(
      const [
        Candle(1, 9, 12, 9, 9, 0),
        Candle(2, 12, 12, 12, 12, .5),
        Candle(3, 17, 17, 17, 17, 2),
      ],
      {'vwap'},
    );
    expect(result.overlays['VWAP'], [10, 11, 14]);
  });

  test('flat markets have neutral RSI and Stochastic and zero ADX', () {
    final bars = [for (var i = 1; i <= 29; i++) Candle(i, 5, 5, 5, 5, 0)];
    final panels = calculateIndicators(bars, {
      'rsi14',
      'stoch14',
      'adx14',
    }).panels;
    expect(panels['RSI 14']!.skip(14), everyElement(50));
    expect(panels['Stochastic %K']![15], 50);
    expect(panels['Stochastic %D']![17], 50);
    expect(panels['ADX 14']!.skip(27), [0, 0]);
  });

  // Windows reference values for a series with price gaps and unequal wicks.
  final bars = List.generate(35, (i) {
    final close = 100.0 + i * 7 % 13;
    return Candle(i + 1, close, close + 1 + i % 3, close - 1, close, 10);
  });

  test('ATR seeds from 14 changes and Wilder smooths the next gap', () {
    final atr = calculateIndicators(bars, {'atr14'}).panels['ATR 14']!;
    expect(atr.take(14), everyElement(isNull));
    expect(atr[14], closeTo(8.071428571428571, 1e-12));
    expect(atr[15], closeTo(7.994897959183674, 1e-12));
  });

  test('Stochastic smooths raw K and then smooths K again for D', () {
    final panels = calculateIndicators(bars, {'stoch14'}).panels;
    final k = panels['Stochastic %K']!, d = panels['Stochastic %D']!;
    expect(k.take(15), everyElement(isNull));
    expect(k[15], closeTo(22.916666666666668, 1e-12));
    expect(d.take(17), everyElement(isNull));
    expect(d[17], closeTo(30.555555555555557, 1e-12));
    expect(d.last, closeTo(49.206349206349195, 1e-12));
  });

  test('ADX waits for 29 bars and backfills the first Wilder average', () {
    final short = calculateIndicators(bars.take(28).toList(), {'adx14'});
    expect(short.panels['ADX 14'], List<double?>.filled(28, null));
    final adx = calculateIndicators(bars, {'adx14'}).panels['ADX 14']!;
    expect(adx.take(27), everyElement(isNull));
    expect(adx[27], closeTo(5.409419415667905, 1e-12));
    expect(adx[28], closeTo(5.453724422181045, 1e-12));
    expect(adx.last, closeTo(4.742600799878828, 1e-12));
  });

  test('Supertrend trails the active band and flips in both directions', () {
    final closes = <double>[
      ...List.filled(11, 100.0),
      102,
      100,
      94,
      92,
      105,
      104,
    ];
    final candles = List.generate(closes.length, (i) {
      final c = closes[i];
      return Candle(i + 1, c, c + 1, c - 1, c, 1);
    });
    final result = calculateIndicators(candles, {'supertrend'});
    final line = result.overlays['Supertrend']!;
    expect(line.take(10), everyElement(isNull));
    expect(line.skip(10), [
      94,
      closeTo(95.7, 1e-12),
      closeTo(95.7, 1e-12),
      closeTo(102.013, 1e-12),
      closeTo(100.1117, 1e-12),
      closeTo(93.49947, 1e-12),
      closeTo(93.49947, 1e-12),
    ]);
  });

  test('Bollinger mean and deviation use only the current window', () {
    final result = calculateIndicators(
      [
        const Candle(1, 1e16, 1e16, 1e16, 1e16, 1),
        for (var i = 2; i <= 21; i++) Candle(i, 1, 1, 1, 1, 1),
      ],
      {'bb20'},
    );
    expect(result.overlays['BB Middle']!.last, 1);
    expect(result.overlays['BB Upper']!.last, 1);
    expect(result.overlays['BB Lower']!.last, 1);
  });

  test('indicator calculations reject unordered and non-finite bars', () {
    expect(
      () => calculateIndicators(
        [const Candle(120, 1, 2, 0, 1, 1), const Candle(60, 1, 2, 0, 1, 1)],
        {'sma20'},
      ),
      throwsFormatException,
    );
    expect(
      () => calculateIndicators(
        [const Candle(60, 1, double.infinity, 0, 1, 1)],
        {'sma20'},
      ),
      throwsFormatException,
    );
  });

  test('drawings survive workspace serialization with tool and anchors', () {
    const drawing = ChartDrawing(
      'ray',
      [ChartPoint(120, 42.5), ChartPoint(180, 48)],
      width: 4,
      style: 'dotted',
    );
    final restored = ChartDrawing.fromJson(drawing.toJson());
    expect(restored.tool, 'ray');
    expect(restored.points, [
      const ChartPoint(120, 42.5),
      const ChartPoint(180, 48),
    ]);
    expect(restored.width, 4);
    expect(restored.style, 'dotted');
    // Windows records use lineWidth/lineStyle; keep accepting that schema.
    final windows = ChartDrawing.fromJson({
      'tool': 'ray',
      'points': drawing.points.map((v) => v.toJson()).toList(),
      'color': drawing.color,
      'width': 2,
      'style': 'dashed',
    });
    expect(windows.width, 2);
    expect(windows.style, 'dashed');

    // Exports can retain old Windows fields while carrying newer native
    // fields for a drawing that has since been restyled.
    final restyledExport = ChartDrawing.fromJson({
      ...windows.toJson(),
      ...drawing.toJson(),
    });
    expect(restyledExport.width, 4);
    expect(restyledExport.style, 'dotted');
  });

  test('drawing templates persist style metadata without geometry', () {
    const points = [ChartPoint(60, 100), ChartPoint(120, 200)];
    final drawing = ChartDrawing(
      'trendline',
      points,
      text: 'keep this note',
      color: 0xff123456,
      width: 3,
      style: 'dashed',
      original: {
        'id': 'draw-1',
        'tool': 'trendline',
        'points': [
          {'time': 60, 'price': 100},
        ],
        'lineWidth': 3,
        'lineStyle': 'dashed',
        'snap45': true,
        'showPriceLabels': false,
      },
    );
    final template = DrawingTemplate.fromDrawing('My line', drawing);
    final restored = DrawingTemplate.fromJson(template.toJson());
    final applied = restored.applyTo(
      ChartDrawing('trendline', points, text: 'keep this note'),
    );

    expect(restored.name, 'My line');
    expect(restored.tool, 'trendline');
    expect(restored.metadata, {'snap45': true, 'showPriceLabels': false});
    expect(applied.points, points);
    expect(applied.text, 'keep this note');
    expect(applied.width, 3);
    expect(applied.style, 'dashed');
    expect(applied.original?['snap45'], isTrue);
    expect(applied.original?['showPriceLabels'], isFalse);
    expect(applied.original?['color'], 0xff123456);
    expect(applied.original?['width'], 3);
    expect(applied.original?['style'], 'dashed');
    expect(applied.original?['lineWidth'], 3);
    expect(applied.original?['lineStyle'], 'dashed');
    expect(applied.original?['templateId'], restored.id);
  });

  test('drawing templates switch styles sequentially on one drawing', () {
    const points = [ChartPoint(60, 100), ChartPoint(120, 200)];
    const drawing = ChartDrawing('trendline', points, text: 'keep');
    final thinBlue = DrawingTemplate.fromDrawing(
      'Thin blue',
      const ChartDrawing(
        'trendline',
        points,
        color: 0xff2962ff,
        width: 1,
        style: 'solid',
      ),
    );
    final thickRed = DrawingTemplate.fromDrawing(
      'Thick red',
      const ChartDrawing(
        'trendline',
        points,
        color: 0xffad2936,
        width: 4,
        style: 'dashed',
      ),
    );

    final first = thinBlue.applyTo(drawing);
    final second = thickRed.applyTo(first);
    expect(first.color, 0xff2962ff);
    expect(first.width, 1);
    expect(first.style, 'solid');
    expect(second.color, 0xffad2936);
    expect(second.width, 4);
    expect(second.style, 'dashed');
    expect(second.points, points);
    expect(second.text, 'keep');
  });

  test('drawing templates reset omitted tool settings to defaults', () {
    const points = [ChartPoint(60, 100), ChartPoint(120, 200)];
    final defaultRectangle = DrawingTemplate.fromDrawing(
      'Outline',
      const ChartDrawing('rect', points),
    );
    final filledRectangle = ChartDrawing(
      'rect',
      points,
      original: {'showFill': true, 'fillOpacity': .8, 'customTarget': 'keep'},
    );

    final applied = defaultRectangle.applyTo(filledRectangle);
    expect(applied.original?['showFill'], isNull);
    expect(applied.original?['fillOpacity'], isNull);
    expect(applied.original?['customTarget'], 'keep');
    expect(applied.points, points);
    expect(applied.tool, 'rect');
  });

  test('non-trendline template applies style without replacing geometry', () {
    const sourcePoints = [ChartPoint(60, 100)];
    const targetPoints = [ChartPoint(180, 125)];
    final template = DrawingTemplate.fromDrawing(
      'Red horizontal',
      const ChartDrawing(
        'hline',
        sourcePoints,
        color: 0xffad2936,
        width: 4,
        style: 'dotted',
      ),
    );

    final applied = template.applyTo(const ChartDrawing('hline', targetPoints));
    expect(applied.color, 0xffad2936);
    expect(applied.width, 4);
    expect(applied.style, 'dotted');
    expect(applied.points, targetPoints);
  });

  test('templates do not capture visibility or clear template identity data', () {
    final template = DrawingTemplate.fromDrawing(
      'Every interval',
      const ChartDrawing(
        'trendline',
        [ChartPoint(60, 100), ChartPoint(120, 200)],
        original: {
          'visibilityRanges': {
            'Minutes': {'enabled': true, 'min': 1, 'max': 5},
          },
          'visibleTimeframes': ['5m'],
          'showPriceLabels': false,
        },
      ),
    );
    expect(template.metadata.containsKey('visibilityRanges'), isFalse);
    expect(template.metadata.containsKey('visibleTimeframes'), isFalse);
    expect(template.metadata['showPriceLabels'], isFalse);

    final applied = template.applyTo(
      const ChartDrawing(
        'trendline',
        [ChartPoint(180, 125), ChartPoint(240, 225)],
        original: {
          'visibilityRanges': {
            'Minutes': {'enabled': true, 'min': 1, 'max': 5},
          },
        },
      ),
    );
    expect(applied.original?.containsKey('visibilityRanges'), isFalse);
    expect(applied.original?['showPriceLabels'], isFalse);
  });

  test('drawing templates reject blank names and tools', () {
    expect(
      () => DrawingTemplate.fromJson({
        'id': 'empty-name',
        'name': ' ',
        'tool': 'trendline',
      }),
      throwsFormatException,
    );
    expect(
      () => DrawingTemplate.fromJson({
        'id': 'empty-tool',
        'name': 'Template',
        'tool': ' ',
      }),
      throwsFormatException,
    );
  });
}
