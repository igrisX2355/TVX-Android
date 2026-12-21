import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/chart.dart';
import 'package:tvx_pro/main.dart';
import 'package:tvx_pro/markets.dart';
import 'package:tvx_pro/pine.dart';
import 'package:tvx_pro/storage.dart';
import 'package:tvx_pro/trading.dart';

class _MemoryWorkspace extends Workspace {
  _MemoryWorkspace() : super(File('unused-test-workspace'));
  Map<String, dynamic> saved = {};
  @override
  Future<void> write(Map<String, dynamic> data) async {
    saved = jsonDecode(jsonEncode(data)) as Map<String, dynamic>;
  }
}

void main() {
  final bars = [
    for (var i = 0; i < 200; i++) Candle(i * 60, 100, 101, 99, 100, 1),
  ];
  late _MemoryWorkspace store;
  late List<Instrument> markets;
  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f.first);
    await t.tap(f.first);
    await t.pumpAndSettle();
  }

  PricePane pane(WidgetTester t) => t.widget<PricePane>(find.byType(PricePane));
  Future<void> mount(WidgetTester t, {Map<String, dynamic>? initial}) async {
    markets = (await t.runAsync(loadMarkets))!;
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(440, 900);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final baseInitial = {
      'telegramPromptShown': true,
      'watch': ['Dukascopy:xauusd'],
      'active': 0,
      'layout': 'Single',
      'records': {},
      'panes': [
        {
          'key': 'Dukascopy:xauusd',
          'frame': '1m',
          'source': defaultPine,
          'pine': false,
          'indicators': ['rsi14'],
        },
      ],
    };
    await t.pumpWidget(
      TvxApp(
        markets,
        store: store,
        initial: initial ?? baseInitial,
        history: (m, f, {int? before}) async => bars,
      ),
    );
    await t.pumpAndSettle();
    await tap(t, find.text('XAUUSD'));
  }

  setUp(() {
    store = _MemoryWorkspace();
  });

  testWidgets(
    'resized indicator heights and starred items menu survive reload',
    (t) async {
      await mount(t);
      final divider = find.byKey(const ValueKey('pane-divider-plot:RSI 14'));
      expect(divider, findsOneWidget);
      await t.drag(divider, const Offset(0, -50));
      await t.pumpAndSettle();
      final fractions = pane(t).view.toJson();
      expect(fractions['plot:RSI 14'], greaterThan(.21));
      expect(store.saved['panes'][0]['paneSizes'], fractions);
      await tap(t, find.byTooltip('Timeframe'));
      await tap(t, find.byTooltip('Add 5m to favorites'));
      Navigator.pop(t.element(find.text('Timeframe').last));
      await t.pumpAndSettle();
      await tap(t, find.byTooltip('Chart type'));
      await tap(t, find.byTooltip('Star Line'));
      Navigator.pop(t.element(find.text('Chart type').last));
      await t.pumpAndSettle();
      final saved = jsonDecode(jsonEncode(store.saved)) as Map<String, dynamic>;
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
      await mount(t, initial: saved);
      expect(pane(t).view.toJson(), fractions);
      expect(find.byKey(const ValueKey('starred-items-menu')), findsOneWidget);
      expect(find.byKey(const ValueKey('starred-timeframe-5m')), findsNothing);
      expect(find.byKey(const ValueKey('starred-style-Line')), findsNothing);
      await tap(t, find.byKey(const ValueKey('starred-items-menu')));
      expect(find.text('TIMEFRAMES'), findsOneWidget);
      expect(find.text('CHART TYPES'), findsOneWidget);
      await tap(t, find.text('Line').last);
      expect(pane(t).style, 'Line');
      await tap(t, find.byKey(const ValueKey('starred-items-menu')));
      await tap(t, find.text('5m').last);
      expect(pane(t).frame, '5m');
      expect(pane(t).view.toJson(), fractions);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'chart close removes the running trade immediately and hide preserves execution',
    (t) async {
      await mount(t);
      final market = pane(t).instrument;
      final book = TradingBook();
      addTearDown(book.dispose);
      book.place(
        market,
        '1m',
        bars.last,
        replay: false,
        side: 'long',
        quantity: 1,
      );
      final snapshot =
          jsonDecode(jsonEncode(store.saved)) as Map<String, dynamic>;
      snapshot['book'] = book.toJson();
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
      await mount(t, initial: snapshot);
      final id = pane(t).positions.single['id'] as String;
      expect(find.byKey(ValueKey('running-trade-$id')), findsOneWidget);
      await tap(t, find.byTooltip('Analysis Hub'));
      await t.scrollUntilVisible(
        find.text('Hide trades on chart'),
        150,
        scrollable: find.byType(Scrollable).last,
      );
      await tap(t, find.text('Hide trades on chart'));
      expect(pane(t).positions, isEmpty);
      expect(find.byKey(ValueKey('running-trade-$id')), findsNothing);
      expect(store.saved['book']['paper'][0]['openPositions'], hasLength(1));
      await tap(t, find.byTooltip('Analysis Hub'));
      await t.scrollUntilVisible(
        find.text('Show trades on chart'),
        150,
        scrollable: find.byType(Scrollable).last,
      );
      await tap(t, find.text('Show trades on chart'));
      expect(pane(t).positions, hasLength(1));
      await tap(t, find.byKey(ValueKey('close-position-$id')));
      expect(pane(t).positions, isEmpty);
      expect(find.byKey(ValueKey('running-trade-$id')), findsNothing);
      expect(store.saved['book']['paper'][0]['openPositions'], isEmpty);
      expect(store.saved['book']['paper'][0]['trades'], hasLength(1));
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'measurement tools remain available in Tools and Forecast & Measurement categories',
    (t) async {
      await mount(t);
      await tap(t, find.byTooltip('Drawing tools'));
      await tap(t, find.text('Tools'));
      expect(find.text('Measure'), findsOneWidget);
      expect(find.text('Price Range'), findsOneWidget);
      expect(find.text('Date Range'), findsOneWidget);
      await tap(t, find.text('Forecast & Measurement'));
      expect(find.text('Measure'), findsOneWidget);
      expect(find.text('Price Range'), findsOneWidget);
      expect(find.text('Date Range'), findsOneWidget);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('chart type picker enables Heikin Ashi rendering mode', (
    t,
  ) async {
    await mount(t);
    await tap(t, find.byTooltip('Chart type'));
    expect(find.text('Heikin Ashi'), findsOneWidget);
    await tap(t, find.text('Heikin Ashi'));
    expect(pane(t).style, 'Heikin Ashi');
    await t.pumpWidget(const SizedBox.shrink());
  });
}
