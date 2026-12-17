import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/chart_tools.dart';
import 'package:tvx_pro/markets.dart';

void main() {
  test(
    'new drawing defaults survive persistence without recolouring old tools',
    () {
      const points = [ChartPoint(60, 100), ChartPoint(120, 200)];
      for (final tool in ['fib', 'fib_ext', 'fib_circle', 'fib_fan']) {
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
    const drawing = ChartDrawing('ray', [
      ChartPoint(120, 42.5),
      ChartPoint(180, 48),
    ]);
    final restored = ChartDrawing.fromJson(drawing.toJson());
    expect(restored.tool, 'ray');
    expect(restored.points, [
      const ChartPoint(120, 42.5),
      const ChartPoint(180, 48),
    ]);
  });
}
