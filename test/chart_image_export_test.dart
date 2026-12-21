import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/main.dart';
import 'package:tvx_pro/markets.dart';
import 'package:tvx_pro/storage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('tvx/media');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('Pictures bridge sends image and accepts completed URI', () async {
    final bytes = Uint8List.fromList([137, 80, 78, 71]);
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'saveChartImage');
      expect(call.arguments['name'], 'TVX-test.png');
      expect(call.arguments['bytes'], bytes);
      return 'content://media/external/images/media/1';
    });
    expect(
      await saveChartToPictures('TVX-test.png', bytes),
      startsWith('content://'),
    );
  });

  test('Pictures failure or missing URI cannot report success', () async {
    messenger.setMockMethodCallHandler(channel, (_) async => null);
    await expectLater(
      saveChartToPictures('x.png', Uint8List(1)),
      throwsStateError,
    );
    messenger.setMockMethodCallHandler(channel, (_) async {
      throw PlatformException(code: 'permission_denied');
    });
    await expectLater(
      saveChartToPictures('x.png', Uint8List(1)),
      throwsA(isA<PlatformException>()),
    );
    await expectLater(
      saveChartToPictures('x.png', Uint8List(0)),
      throwsArgumentError,
    );
  });

  testWidgets('capture excludes Backtest and restores live chart control', (
    t,
  ) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final saved = Completer<String>();
    Uint8List? image;
    messenger.setMockMethodCallHandler(channel, (call) async {
      image = call.arguments['bytes'] as Uint8List;
      return saved.future;
    });
    final markets = (await t.runAsync(loadMarkets))!;
    await t.pumpWidget(
      TvxApp(
        markets,
        initial: {'telegramPromptShown': true},
      history: (m, f, {int? before}) async => [
          for (var i = 0; i < 100; i++)
            Candle(1765500000 + 300 * i, 100, 102, 99, 101, 2),
        ],
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('SPX500').first);
    await t.pumpAndSettle();
    expect(find.text('Backtest'), findsOneWidget);
    await t.tap(find.byTooltip('More chart tools'));
    await t.pumpAndSettle();
    final screenshot = find.text('Chart screenshot');
    await t.scrollUntilVisible(
      screenshot,
      180,
      scrollable: find.byType(Scrollable).last,
    );
    await t.tap(screenshot);
    await t.pumpAndSettle();
    expect(find.text('Backtest'), findsNothing);
    await t.runAsync(() async {
      for (var i = 0; image == null && i < 100; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    expect(image, isNotNull);
    expect(image!.sublist(0, 8), [137, 80, 78, 71, 13, 10, 26, 10]);
    saved.complete('content://media/external/images/media/1');
    await t.pumpAndSettle();
    expect(find.text('Backtest'), findsOneWidget);
    expect(find.text('Chart image saved to Pictures'), findsOneWidget);
    await t.pumpWidget(const SizedBox.shrink());
  });
}
