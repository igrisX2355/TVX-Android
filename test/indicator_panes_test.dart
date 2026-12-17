import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/chart.dart';
import 'package:tvx_pro/markets.dart';
import 'package:tvx_pro/qt.dart';

void main() {
  final bars = [for (var i = 0; i < 200; i++) Candle(i * 60, 8, 12, 7, 10, 1)];
  late ChartView view;
  late QtStudy study;
  final qt = find.byTooltip('Quarter pane settings');
  final rsi = find.text('RSI 14');
  final up = find.byTooltip('Move pane up');
  final down = find.byTooltip('Move pane down');
  Finder divider(String id) =>
      find.byKey(ValueKey('pane-divider-${id == 'qt' ? id : 'plot:$id'}'));
  setUp(() {
    view = ChartView();
    study = calculateQt(bars);
  });

  Future<void> mount(WidgetTester t, {bool macd = false}) async {
    await t.binding.setSurfaceSize(const Size(390, 522));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PricePane(
            instrument: const Instrument(
              'ABC',
              'Index',
              'test',
              '1',
              'Index',
              2,
            ),
            frame: '1m',
            bars: bars,
            series: const {},
            panels: {
              'RSI 14': List.filled(200, 50.0),
              if (macd) ...{
                'MACD': List.filled(200, 1.0),
                'MACD Signal': List.filled(200, 2.0),
              },
            },
            study: study,
            onQtAction: (action) =>
                fail('Unexpected QT row or study action: $action'),
            drawings: const [],
            style: 'Candles',
            grid: true,
            positions: const [],
            view: view,
            onOlder: () {},
            onAutoScaleChanged: (_) => fail('Divider changed the price scale'),
          ),
        ),
      ),
    );
  }

  testWidgets('indicator sidebar zooms its own range and double tap resets', (
    t,
  ) async {
    await mount(t);
    final before = view.lock;
    await t.dragFrom(const Offset(355, 465), const Offset(0, 24));
    await t.pumpAndSettle();
    expect(view.panelRanges['plot:RSI 14'], isNotNull);
    final range = view.panelRanges['plot:RSI 14']!;
    expect(range.high - range.low, greaterThan(100));
    expect(view.lock, before);
    expect(view.pan, 0);
    await t.tapAt(const Offset(355, 465));
    await t.pump(const Duration(milliseconds: 60));
    await t.tapAt(const Offset(355, 465));
    await t.pumpAndSettle();
    expect(view.panelRanges['plot:RSI 14'], isNull);
    expect(view.lock, before);
  });

  testWidgets('pane controls occupy a header above clipped indicator plots', (
    t,
  ) async {
    await mount(t);
    await t.tapAt(const Offset(90, 355));
    await t.pumpAndSettle();
    final header = t.getRect(find.byKey(const ValueKey('pane-header-qt')));
    final split = t.getCenter(divider('qt')).dy;
    final next = t.getCenter(divider('RSI 14')).dy;
    expect(header.top, split);
    expect(header.bottom, lessThan(next));
    expect(t.getRect(qt).bottom, lessThanOrEqualTo(header.bottom));
    final plot = find
        .descendant(
          of: find.byType(PricePane),
          matching: find.byType(CustomPaint),
        )
        .first;
    expect(
      plot,
      paints
        ..clipRect(rect: Rect.fromLTRB(0, 0, 318, split))
        ..clipRect() // Price overlays stop at the last candle.
        ..clipRect(rect: Rect.fromLTRB(0, next + 32, 318, 500))
        ..clipRect(rect: Rect.fromLTRB(0, header.bottom + 1, 318, next - 1)),
    );
    await t.binding.setSurfaceSize(const Size(110, 422));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.byKey(const ValueKey('pane-header-qt')), findsOneWidget);
  });

  testWidgets('compressed panes keep controls out of neighbouring plots', (
    t,
  ) async {
    await mount(t, macd: true);
    await t.binding.setSurfaceSize(const Size(390, 120));
    await t.pumpAndSettle();
    final top = t.getCenter(divider('qt')).dy;
    final bottom = t.getCenter(divider('RSI 14')).dy;
    expect(bottom - top, lessThan(32));
    await t.tapAt(Offset(90, (top + bottom) / 2));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('pane-header-qt')), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'only the touched pane shows controls and price pan dismisses them',
    (t) async {
      await mount(t);
      expect(qt, findsNothing);
      expect(rsi, findsNothing);
      await t.tapAt(const Offset(90, 355));
      await t.pumpAndSettle();
      expect(qt, findsOneWidget);
      expect(up, findsNothing);
      await t.tapAt(const Offset(90, 475));
      await t.pumpAndSettle();
      expect(qt, findsNothing);
      expect(rsi, findsOneWidget);
      expect(down, findsNothing);
      await t.tapAt(const Offset(100, 90));
      await t.pump(const Duration(milliseconds: 350));
      await t.dragFrom(const Offset(100, 90), const Offset(40, 0));
      await t.pumpAndSettle();
      expect(rsi, findsNothing);
      expect(view.pan, greaterThan(0));
    },
  );

  testWidgets('moving QT and RSI swaps painted areas without reversing rows', (
    t,
  ) async {
    await mount(t);
    final rows = study.rows.toList();
    await t.tapAt(const Offset(90, 355));
    await t.pumpAndSettle();
    final original = t.getCenter(qt).dy;
    await t.tap(down);
    await t.pumpAndSettle();
    expect(t.getCenter(qt).dy, greaterThan(original));
    expect(study.rows, orderedEquals(rows));
    final top = t.getCenter(divider('RSI 14')).dy;
    final split = t.getCenter(divider('qt')).dy;
    expect(top, lessThan(split));
    final plot = find
        .descendant(
          of: find.byType(PricePane),
          matching: find.byType(CustomPaint),
        )
        .first;
    expect(
      plot,
      paints
        ..clipRect(rect: Rect.fromLTRB(0, 0, 318, top))
        ..clipRect() // Price overlays.
        ..clipRect(rect: Rect.fromLTRB(0, split + 33, 318, 499))
        ..clipRect() // QT data stays clipped while independently scaled.
        ..clipRect(rect: Rect.fromLTRB(0, top + 32, 318, split)),
    );
    await t.tap(up);
    await t.pumpAndSettle();
    expect(t.getCenter(qt).dy, closeTo(original, .01));
    await t.tapAt(const Offset(90, 475));
    await t.pumpAndSettle();
    await t.tap(up);
    await t.pumpAndSettle();
    expect(t.getCenter(rsi).dy, lessThan(395));
  });

  testWidgets(
    'inspection follows the finger back to price without leaving controls',
    (t) async {
      await mount(t);
      final finger = await t.startGesture(const Offset(120, 455));
      await t.pump(const Duration(milliseconds: 600));
      expect(rsi, findsOneWidget);
      await finger.moveTo(const Offset(120, 335));
      await t.pump();
      expect(qt, findsOneWidget);
      expect(rsi, findsNothing);
      await finger.moveTo(const Offset(120, 100));
      await t.pump();
      expect(qt, findsNothing);
      await finger.up();
      expect(view.pan, 0);
    },
  );

  testWidgets('panning out of a lower pane dismisses controls on price', (
    t,
  ) async {
    await mount(t);
    await t.dragFrom(const Offset(120, 455), const Offset(55, -300));
    await t.pumpAndSettle();
    expect(rsi, findsNothing);
    expect(qt, findsNothing);
    expect(view.pan, greaterThan(0));
    expect(view.lock, isNull);
  });

  testWidgets('narrow middle pane keeps both moves and groups MACD plots', (
    t,
  ) async {
    await mount(t, macd: true);
    final first = t.getCenter(divider('qt')).dy;
    await t.tapAt(Offset(60, first + 34));
    await t.pumpAndSettle();
    await t.tap(down);
    await t.pumpAndSettle();
    await t.binding.setSurfaceSize(const Size(110, 422));
    await t.pumpAndSettle();
    expect(up, findsOneWidget);
    expect(down, findsOneWidget);
    expect(find.byTooltip('Quarter pane actions'), findsOneWidget);
    expect(divider('MACD'), findsOneWidget);
    expect(divider('MACD Signal'), findsNothing);
    await t.tap(down);
    await t.pumpAndSettle();
    expect(down, findsNothing);
    expect(
      t.getCenter(divider('qt')).dy,
      greaterThan(t.getCenter(divider('MACD')).dy),
    );
  });

  testWidgets(
    'divider drags resize only neighbours and respect landscape bounds',
    (t) async {
      await mount(t);
      double y(String id) => t.getCenter(divider(id)).dy;
      final price = y('qt'), split = y('RSI 14');
      await t.drag(divider('qt'), const Offset(0, -50));
      await t.pumpAndSettle();
      expect(y('qt'), closeTo(price - 50, .01));
      expect(y('RSI 14'), closeTo(split, .01));
      await t.drag(divider('RSI 14'), const Offset(0, 30));
      await t.pumpAndSettle();
      expect(y('RSI 14'), closeTo(split + 30, .01));
      expect(y('qt'), closeTo(price - 50, .01));
      await t.binding.setSurfaceSize(const Size(740, 222));
      await t.pumpAndSettle();
      await t.drag(divider('qt'), const Offset(0, -300));
      await t.pumpAndSettle();
      expect(y('qt'), greaterThanOrEqualTo(80));
      await t.drag(divider('RSI 14'), const Offset(0, 300));
      await t.pumpAndSettle();
      expect(200 - y('RSI 14'), greaterThanOrEqualTo(40));
      expect(y('RSI 14') - y('qt'), greaterThanOrEqualTo(40));
      expect(view.pan, 0);
      expect(view.lock, isNull);
    },
  );

  testWidgets('selected pane header preserves divider resize target', (
    t,
  ) async {
    await mount(t);
    await t.tapAt(const Offset(90, 355));
    await t.pumpAndSettle();
    expect(qt, findsOneWidget);
    final before = t.getCenter(divider('qt')).dy;
    await t.drag(divider('qt'), const Offset(0, -40));
    await t.pumpAndSettle();
    expect(t.getCenter(divider('qt')).dy, closeTo(before - 40, .01));
  });
}
