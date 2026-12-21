import 'dart:io';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/main.dart';
import 'package:tvx_pro/markets.dart';
import 'package:tvx_pro/chart.dart';

void main() {
  testWidgets('phone renders', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final markets = await t.runAsync(() async {
      final configFile = File('.dart_tool/package_config.json').absolute;
      final config = jsonDecode(await configFile.readAsString()) as Map;
      final flutter = (config['packages'] as List).cast<Map>().firstWhere(
        (p) => p['name'] == 'flutter',
      );
      final package = configFile.uri.resolve('${flutter['rootUri']}/');
      final root = package
          .resolve('../../bin/cache/artifacts/material_fonts/')
          .toFilePath();
      for (final (name, file) in [
        ('Roboto', 'Roboto-Regular.ttf'),
        ('MaterialIcons', 'MaterialIcons-Regular.otf'),
      ]) {
        final font = FontLoader(name)
          ..addFont(
            File(
              '$root/$file',
            ).readAsBytes().then((v) => ByteData.sublistView(v)),
          );
        await font.load();
      }
      return loadMarkets();
    });
    await t.pumpWidget(
      TvxApp(
        markets!,
        initial: {'telegramPromptShown': true},
        history: (m, f, {int? before}) async {
          final r = Random(42);
          var v = 5200.0;
          return List.generate(130, (i) {
            final a = v;
            v += r.nextDouble() * 16 - 7;
            return Candle(
              1765500000 + 300 * i,
              a,
              max(a, v) + r.nextDouble() * 4,
              min(a, v) - r.nextDouble() * 3,
              v,
              10,
            );
          });
        },
      ),
    );
    await t.pumpAndSettle();
    Future<void> capture(String name) => expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('../docs/ui-review/renders/$name.png'),
    );
    Future<void> tap(Finder f) async {
      await t.tap(f.first);
      await t.pumpAndSettle();
    }

    await capture('watch');
    await tap(find.byTooltip('Search'));
    await capture('symbol-search');
    await t.pageBack();
    await t.pumpAndSettle();
    await tap(find.text('Menu'));
    await capture('menu');
    await tap(find.text('Explore'));
    await capture('explore');
    await tap(find.text('SPX500'));
    await capture('chart');
    await tap(find.byTooltip('Analysis Hub'));
    await capture('analysis-hub');
    await t.tapAt(const Offset(8, 8));
    await t.pumpAndSettle();
    await tap(find.byTooltip('Drawing tools'));
    await capture('tools');
    await tap(find.text('Trendline'));
    final chart = find.byType(PricePane);
    await t.tapAt(const Offset(68, 255));
    await t.pumpAndSettle();
    await capture('guide-start');
    await tap(chart);
    await t.dragFrom(const Offset(270, 425), const Offset(100, 90));
    await t.pumpAndSettle();
    await capture('guide-end');
    await tap(chart);
    await capture('drawing');
    await tap(find.byTooltip('Drawing settings'));
    await tap(find.text('Settings & coordinates'));
    await capture('drawing-settings');
    await tap(find.text('Cancel'));
    await tap(find.byTooltip('Delete drawing'));
    for (final (label, name) in [
      ('Fib Retracement', 'fib'),
      ('Fib Circle', 'fib-circle'),
    ]) {
      await tap(find.byTooltip('Drawing tools'));
      await t.enterText(find.byType(TextField), label);
      await t.pumpAndSettle();
      await tap(find.text(label).last);
      final origin = t.getTopLeft(chart);
      await t.tapAt(origin + const Offset(80, 190));
      await t.pumpAndSettle();
      expect(t.widget<PricePane>(chart).drawings, isEmpty);
      await capture('$name-first-preview');
      await tap(chart);
      await t.dragFrom(origin + const Offset(235, 380), const Offset(80, 100));
      await t.pumpAndSettle();
      await capture('$name-second-preview');
      await tap(chart);
      expect(t.widget<PricePane>(chart).drawings, hasLength(1));
      await capture('$name-selected');
      await tap(find.byTooltip('Drawing settings'));
      await tap(find.text('Settings & coordinates'));
      await capture('$name-settings');
      if (name == 'fib') {
        await tap(find.text('Coordinates'));
        await capture('fib-coordinates');
        await tap(find.text('Visibility'));
        await capture('fib-visibility');
      }
      await tap(find.text('Cancel'));
      await tap(find.byTooltip('Delete drawing'));
    }
    await tap(find.byTooltip('Indicators'));
    await capture('indicators');
    await tap(find.text('Pro QT KZ'));
    await tap(find.byTooltip('Pro QT KZ settings'));
    await capture('qt-settings');
    await tap(find.text('Cancel'));
    await t.tapAt(const Offset(12, 12));
    await t.pumpAndSettle();
    await capture('qt');
    t.view.physicalSize = const Size(844, 390);
    await t.pumpAndSettle();
    await capture('landscape');
    t.view.physicalSize = const Size(390, 844);
    await t.pumpAndSettle();
    await tap(find.byTooltip('Trade'));
    await capture('ticket');
    await tap(find.byTooltip('Close order ticket'));
    await t.pumpWidget(const SizedBox.shrink());
  });
}
