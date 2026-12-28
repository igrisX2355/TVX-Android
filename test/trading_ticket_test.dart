import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/markets.dart';
import 'package:tvx_pro/trading.dart';

const gold = Instrument('XAUUSD', 'Gold', 'Dukascopy', 'XAUUSD', 'Metal', 2);
const first = Candle(60, 100, 110, 90, 100, 7);
const second = Candle(120, 100, 106, 95, 105, 8);

void main() {
  test('TVX presentation keeps internal keys and other providers intact', () {
    expect(gold.key, 'Dukascopy:XAUUSD');
    expect(gold.indicatorSymbol, 'TVX:XAUUSD');
    expect(marketLabel('Dukascopy:xagusd'), 'TVX:XAGUSD');
    expect(marketLabel('Binance:BTCUSDT'), 'Binance:BTCUSDT');
  });
  late TradingBook book;
  late Candle? latest;
  late ValueNotifier<int> updates;
  setUp(() {
    book = TradingBook();
    latest = first;
    updates = ValueNotifier(0);
    addTearDown(updates.dispose);
  });

  Finder field(String label) => find.widgetWithText(TextField, label);

  for (final replay in [false, true]) {
    test(
      'same-bar fills keep separate IDs, sides and notes (replay: $replay)',
      () {
        if (replay) book.startReplay(gold, '1m', first);
        for (final (index, side) in ['long', 'long', 'short'].indexed) {
          book.place(
            gold,
            '1m',
            first,
            replay: replay,
            side: side,
            quantity: 2,
            note: 'fill $index',
            attachBrackets: false,
          );
        }
        final positions = book.positions(gold, '1m', replay);
        expect(positions.map((row) => row['id']).toSet(), hasLength(3));
        expect(positions.map((row) => row['note']), [
          'fill 0',
          'fill 1',
          'fill 2',
        ]);
        book.close(
          gold,
          '1m',
          first,
          replay: replay,
          positionId: positions[1]['id'],
          quantity: 1,
        );
        expect(
          book.positions(gold, '1m', replay).map((row) => row['quantity']),
          [2, 1, 2],
        );
        final account = (replay ? book.sessions : book.paper).single;
        expect(account['trades'].single['positionId'], positions[1]['id']);
        expect(
          serializeManualSessionCsv(account).toLowerCase(),
          isNot(contains('dukascopy')),
        );
      },
    );
  }

  Future<void> open(
    WidgetTester t, {
    bool replay = false,
    VoidCallback? dashboard,
  }) async {
    await t.pumpWidget(const MaterialApp(home: Scaffold()));
    if (replay) book.startReplay(gold, '1m', first);
    book.order(
      t.element(find.byType(Scaffold)),
      gold,
      '1m',
      first,
      replay: replay,
      current: () => latest,
      updates: updates,
      onDashboard: dashboard,
    );
    await t.pumpAndSettle();
  }

  Future<void> slide(WidgetTester t, String label, double value) async {
    final slider = find.byKey(ValueKey(label));
    await t.ensureVisible(slider);
    t.widget<Slider>(slider).onChanged!(value);
    await t.pumpAndSettle();
  }

  testWidgets('new paper tickets use thirty-pip instrument defaults', (
    t,
  ) async {
    await open(t);
    await t.tap(find.text('Buy'));
    await t.pumpAndSettle();
    final position = book.positions(gold, '1m', false).single;
    expect(position['stopLossPrice'], 97);
    expect(position['takeProfitPrice'], 103);
  });

  test(
    'pending fills do not net and an older pane cannot rewind the ledger',
    () {
      book.place(
        gold,
        '1m',
        first,
        replay: false,
        side: 'short',
        quantity: 1,
        attachBrackets: false,
      );
      for (final quantity in [1.0, 2.0]) {
        book.schedule(
          gold,
          '1m',
          first,
          replay: false,
          kind: 'stop',
          side: 'long',
          price: 103,
          quantity: quantity,
        );
      }
      book.mark(gold, '1m', second, replay: false);
      expect(book.paperQuote(gold, '1m', first).close, second.close);
      expect(book.positions(gold, '1m', false).map((row) => row['side']), [
        'short',
        'long',
        'long',
      ]);
      expect(book.paper.single['trades'], isEmpty);
    },
  );

  test('pending alerts can move and cancel with the linked chart level', () {
    final id = book.schedule(
      gold,
      '1m',
      first,
      replay: false,
      kind: 'alert',
      price: 105,
    );
    expect(book.priceActions(gold, '1m', false).single['price'], 105);

    book.amendAlert(gold, '1m', false, id, second, 95);
    final moved = book.priceActions(gold, '1m', false).single;
    expect(moved['price'], 95);
    expect(moved['above'], isFalse);
    expect(moved['entryBar'], isNotNull);

    book.cancelAction(gold, '1m', false, id);
    expect(moved['status'], 'cancelled');
  });

  testWidgets('size and separate distances drive both previews and the sale', (
    t,
  ) async {
    await open(t);
    expect(find.byType(Slider), findsNWidgets(3));
    await slide(t, 'Order size', 40);
    await slide(t, 'Stop distance', 3);
    await slide(t, 'Target distance', 8);
    expect(t.widget<TextField>(field('Quantity')).controller!.text, '40');
    expect(find.textContaining('SL 97'), findsOneWidget);
    expect(find.textContaining('SL 103'), findsOneWidget);
    expect(find.textContaining('TP 108'), findsOneWidget);
    expect(find.textContaining('TP 92'), findsOneWidget);
    expect(find.textContaining('Risk 120.00'), findsNWidgets(2));
    expect(find.textContaining('4000.00'), findsOneWidget);
    expect(find.text('2.00'), findsOneWidget);
    await t.tap(find.text('Sell'));
    await t.pumpAndSettle();
    final p = book.positions(gold, '1m', false).single;
    expect(p['quantity'], 40);
    expect(p['side'], 'short');
    expect(p['stopLossPrice'], 103);
    expect(p['takeProfitPrice'], 92);
  });

  testWidgets('paper resumes with the new close, edits and relative stop', (
    t,
  ) async {
    await open(t);
    expect(find.text('XAUUSD'), findsOneWidget);
    expect(find.textContaining('TVX'), findsOneWidget);
    expect(find.textContaining('1m'), findsOneWidget);
    await t.enterText(field('Quantity'), '3.5');
    await t.enterText(field('Note'), 'breakout');
    await t.enterText(field('Take profit'), '115');
    await slide(t, 'Stop distance', 4);
    latest = null;
    updates.value++;
    await t.pumpAndSettle();
    expect(find.textContaining('paused'), findsOneWidget);
    await t.tap(find.text('Buy'));
    await t.pumpAndSettle();
    expect(book.paper, isEmpty);
    latest = second;
    updates.value++;
    await t.pumpAndSettle();
    expect(find.text('105.00'), findsOneWidget);
    expect(find.textContaining('SL 100.8'), findsOneWidget);
    expect(find.textContaining('TP 115'), findsOneWidget);
    expect(find.textContaining('367.50'), findsOneWidget);
    await t.tap(find.text('Buy'));
    await t.pumpAndSettle();
    final p = book.positions(gold, '1m', false).single;
    expect(p['entryPrice'], 105);
    expect(p['quantity'], 3.5);
    expect(p['note'], 'breakout');
    expect(p['stopLossPrice'], closeTo(100.8, 1e-9));
    expect(p['takeProfitPrice'], 115);
  });

  testWidgets('a live quote update before tap is used immediately', (t) async {
    await open(t);
    latest = second;
    updates.value++;
    await t.pumpAndSettle();
    expect(find.text('105.00'), findsOneWidget);
    latest = const Candle(120, 100, 108, 95, 105, 8);
    updates.value++;
    await t.tap(find.text('Buy'));
    await t.pumpAndSettle();
    expect(book.positions(gold, '1m', false).single['entryPrice'], 105);
  });

  testWidgets('a missing live quote still blocks paper orders', (t) async {
    await open(t);
    latest = null;
    await t.tap(find.text('Sell'));
    await t.pumpAndSettle();
    expect(book.paper, isEmpty);
    expect(find.textContaining('No valid chart quote'), findsOneWidget);
  });

  testWidgets('backtest remains pinned even with a live notifier', (t) async {
    await open(t, replay: true);
    latest = second;
    updates.value++;
    await t.pumpAndSettle();
    expect(find.textContaining('SL 70'), findsOneWidget);
    await t.tap(find.text('Sell'));
    await t.pumpAndSettle();
    expect(find.textContaining('Replay bar changed'), findsOneWidget);
    expect(book.positions(gold, '1m', true), isEmpty);
    latest = first;
    await slide(t, 'Target distance', 6);
    await t.tap(find.text('Sell'));
    await t.pumpAndSettle();
    final p = book.positions(gold, '1m', true).single;
    expect(p['quantity'], 1);
    expect(p['stopLossPrice'], 130);
    expect(p['takeProfitPrice'], 94);
  });

  testWidgets('dashboard opens after the ticket pops without a trade', (
    t,
  ) async {
    var calls = 0;
    await open(
      t,
      dashboard: () {
        expect(Navigator.canPop(t.element(find.byType(Scaffold))), isFalse);
        calls++;
      },
    );
    await t.tap(find.byTooltip('Dashboard'));
    await t.pumpAndSettle();
    expect(calls, 1);
    expect(find.text('Buy'), findsNothing);
    expect(book.paper, isEmpty);
  });

  testWidgets('small screen with keyboard can amend just one leg and close', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 540);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetViewInsets);
    book.place(gold, '1m', first, replay: false, side: 'long', quantity: 2);
    await open(t);
    t.view.viewInsets = const FakeViewPadding(bottom: 270);
    await t.pumpAndSettle();
    await slide(t, 'Target distance', 7);
    await t.ensureVisible(find.text('Amend'));
    await t.tap(find.text('Amend'));
    await t.pumpAndSettle();
    final p = book.positions(gold, '1m', false).single;
    expect(p['stopLossPrice'], 97);
    expect(p['takeProfitPrice'], 107);
    await open(t);
    await t.ensureVisible(find.text('Close'));
    await t.tap(find.text('Close'));
    await t.pumpAndSettle();
    expect(book.positions(gold, '1m', false), isEmpty);
    expect(book.paper.single['trades'].single['quantity'], 2);
  });
}
