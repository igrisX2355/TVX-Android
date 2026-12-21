import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/chart.dart';
import 'package:tvx_pro/dukascopy.dart';
import 'package:tvx_pro/main.dart';
import 'package:tvx_pro/markets.dart';
import 'package:tvx_pro/trading.dart';

void main() {
  testWidgets(
    'rewinding during forward fetch retains canonical execution candles',
    (t) async {
      final markets = (await t.runAsync(loadMarkets))!;
      final market = markets.firstWhere((m) => m.key == 'Dukascopy:eurusd');
      // Resolve the provider's asset-backed availability before the UI starts
      // its request in widget fake time. Only the cache lookup is gated below.
      await t.runAsync(() => dukascopyEarliest(market, '1m'));
      final day = DateTime.utc(2025, 2, 11).millisecondsSinceEpoch ~/ 1000;
      final bars = [
        for (var i = 0; i < 3; i++) Candle(day + i * 60, 100, 102, 99, 101, 2),
      ];
      final book = TradingBook();
      final id = book.startReplay(market, '1m', bars.first);
      book.seekReplay(market, '1m', bars, 1, 3);
      book.captureReplaySession(
        id,
        chartState: {'key': market.key, 'frame': '1m', 'timezone': 'UTC'},
        nativeDrawings: [],
        replayData: {
          'bars': [
            for (final b in bars)
              [b.time, b.open, b.high, b.low, b.close, b.volume],
          ],
          'cursor': 3,
          'offline': false,
          'closedOnly': true,
        },
      );
      final savedBook = book.toJson();
      book.dispose();
      final session = savedBook['sessions'].single as Map<String, dynamic>;
      String ledger() => jsonEncode({
        for (final key in [
          'replayTime',
          'replayBar',
          'balance',
          'equity',
          'trades',
          'openPositions',
          'equityCurve',
        ])
          key: session[key],
      });
      final canonical = ledger();
      final temp = (await t.runAsync(
        () => Directory.systemTemp.createTemp('forward-race-'),
      ))!;
      addTearDown(() => temp.delete(recursive: true));
      // One complete cached day supplies 300 forward candles, avoiding network.
      await t.runAsync(() async {
        final file = File(
          temp.path +
              '/dukascopy/candles/minute/' +
              market.code! +
              '/BID/2025/2/11.gz',
        );
        await file.create(recursive: true);
        await file.writeAsBytes(
          gzip.encode(
            utf8.encode(
              jsonEncode({
                'rows': [
                  for (var i = 3; i < 303; i++)
                    [(day + i * 60) * 1000, 100, 102, 99, 101, 2],
                ],
              }),
            ),
          ),
        );
      });
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      final requestedPath = Completer<void>(),
          releasePath = Completer<String>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) {
            if (!requestedPath.isCompleted) requestedPath.complete();
            return releasePath.future;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
        if (!releasePath.isCompleted) releasePath.complete(temp.path);
      });
      await t.pumpWidget(
        TvxApp(
          markets,
          initial: {
          'telegramPromptShown': true,
            'book': savedBook,
            'layout': 'Single',
            'active': 0,
            'records': <String, String>{},
            'panes': [
              {'key': market.key, 'frame': '1m'},
            ],
          },
        ),
      );
      await t.pumpAndSettle();
      PricePane pane() => t.widget<PricePane>(find.byType(PricePane));
      expect(pane().bars.last.time, bars.last.time);
      await t.tap(find.byTooltip('Next bar'));
      // Asset/platform completions can cross the widget fake-time boundary.
      for (var i = 0; i < 100 && !requestedPath.isCompleted; i++) {
        await t.pump();
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
      }
      expect(
        requestedPath.isCompleted,
        true,
        reason:
            'Forward fetch must reach the cache gate; messages: ' +
            t
                .widgetList<Text>(find.byType(Text))
                .map((w) => w.data ?? '')
                .join(' | '),
      );
      expect(
        t
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        isNull,
      );
      await t.tap(find.byTooltip('Previous bar'));
      await t.pump();
      expect(pane().bars.last.time, bars[1].time);
      releasePath.complete(temp.path);
      // Disk completion requires real event-loop turns under widget fake time.
      var finished = false;
      for (var i = 0; i < 100; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await t.pump();
        if (t
                .widget<LinearProgressIndicator>(
                  find.byType(LinearProgressIndicator),
                )
                .value !=
            null) {
          finished = true;
          break;
        }
      }
      expect(
        finished,
        true,
        reason: 'The gated cached forward page must finish',
      );
      expect(pane().bars.last.time, bars[1].time);
      expect(ledger(), canonical);
      // Returning from review must still find the exact saved execution candle.
      await t.tap(find.byTooltip('Next bar'));
      await t.pumpAndSettle();
      expect(pane().bars.last.time, bars.last.time);
      expect(session['replayTime'], bars.last.time);
      expect(ledger(), canonical);
      expect(find.text('Saved candle unavailable.'), findsNothing);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );
}
