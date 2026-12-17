import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/dukascopy.dart';
import 'package:tvx_pro/markets.dart';

const market = Instrument(
  'EURUSD',
  'Euro',
  'Dukascopy',
  'eurusd',
  'Forex',
  5,
  code: 'EUR-USD',
);
int stamp(int year, [int month = 1, int day = 1]) =>
    DateTime.utc(year, month, day).millisecondsSinceEpoch ~/ 1000;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory temp;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('duka-pages');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => temp.path);
  });
  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await temp.delete(recursive: true);
  });
  Future<void> archive(String kind, String suffix, List<List<num>> rows) async {
    final file = File(
      temp.path +
          '/dukascopy/candles/' +
          kind +
          '/EUR-USD/BID/' +
          suffix +
          '.gz',
    );
    await file.create(recursive: true);
    await file.writeAsBytes(
      gzip.encode(utf8.encode(jsonEncode({'rows': rows}))),
    );
  }

  List<num> row(int seconds) => [seconds * 1000, 10, 12, 9, 11, 1];
  Future<T> offline<T>(Future<T> Function() action) =>
      HttpOverrides.runZoned(action, createHttpClient: (_) => _NoNetwork());

  test('availability uses separate intraday and daily starts', () async {
    expect(await dukascopyEarliest(market, '1D'), stamp(1973, 3, 1));
    expect(
      await dukascopyEarliest(market, '1m'),
      stamp(2003, 5, 4) + 19 * 3600,
    );
  });

  test(
    'forward 5m pages keep earliest candles and full first bucket',
    () async {
      final day = stamp(2025, 2, 11);
      for (var d = 0; d < 3; d++) {
        await archive('minute', '2025/2/' + (11 + d).toString(), [
          for (var m = 0; m < 1440; m++) row(day + d * 86400 + m * 60),
        ]);
      }
      final first = await offline(
        () => dukascopyForwardPage(market, '5m', after: day),
      );
      expect(first.bars, hasLength(300));
      expect(first.bars.first.time, day + 300);
      expect(first.bars.every((b) => b.volume == 5), isTrue);
      expect(first.nextAfter, day + 300 * 300);
      final second = await offline(
        () => dukascopyForwardPage(market, '5m', after: first.nextAfter),
      );
      expect(second.bars.first.time, first.bars.last.time + 300);
      expect(second.bars.every((b) => b.volume == 5), isTrue);
    },
  );

  test('forward weekly buckets merge both sides of a year boundary', () async {
    for (var year = 2018; year <= 2025; year++) {
      await archive('day', '$year', [
        for (var t = stamp(year); t < stamp(year + 1); t += 86400) row(t),
      ]);
    }
    final page = await offline(
      () => dukascopyForwardPage(market, '1W', after: stamp(2018, 12, 24)),
    );
    expect(page.bars, hasLength(300));
    expect(page.bars.first.time, stamp(2018, 12, 31));
    expect(page.bars.every((b) => b.volume == 7), isTrue);
    for (var i = 1; i < page.bars.length; i++) {
      expect(page.bars[i].time - page.bars[i - 1].time, 604800);
    }
  });

  test('empty forward scans carry progress through market closures', () async {
    final after = stamp(2025, 2, 1);
    for (var d = 1; d <= 8; d++) {
      await archive('minute', '2025/2/$d', []);
    }
    final page = await offline(
      () => dukascopyForwardPage(market, '1m', after: after),
    );
    expect(page.bars, isEmpty);
    expect(page.exhausted, isFalse);
    expect(page.nextAfter, stamp(2025, 2, 9) - 1);
  });

  test(
    'backward weekly pages do not publish an incomplete oldest week',
    () async {
      for (var year = 2019; year <= 2025; year++) {
        await archive('day', '$year', [
          for (var t = stamp(year); t < stamp(year + 1); t += 86400) row(t),
        ]);
      }
      final page = await offline(
        () => dukascopyHistoryPage(market, '1W', before: stamp(2026)),
      );
      expect(page.bars, hasLength(300));
      // The most recent week is intentionally partial (normal chart contract),
      // but no truncated week may leak from the oldest scanned archive.
      expect(
        page.bars.take(page.bars.length - 1).every((b) => b.volume == 7),
        isTrue,
      );
      expect(page.bars.first.time, greaterThan(stamp(2020)));
    },
  );

  test('empty backward scans advance without falsely ending history', () async {
    final before = stamp(2025, 2, 11);
    for (var d = 3; d <= 10; d++) {
      await archive('minute', '2025/2/$d', []);
    }
    final page = await offline(
      () => dukascopyHistoryPage(market, '1m', before: before),
    );
    expect(page.bars, isEmpty);
    expect(page.exhausted, isFalse);
    expect(page.nextBefore, stamp(2025, 2, 3));
    final oldest = await offline(
      () => dukascopyHistoryPage(market, '1m', before: stamp(2003, 5, 4)),
    );
    expect(oldest.bars, isEmpty);
    expect(oldest.exhausted, isTrue);
  });
}

class _NoNetwork implements HttpClient {
  @override
  Duration? connectionTimeout;
  @override
  Future<HttpClientRequest> getUrl(Uri url) =>
      throw StateError('Unexpected uncached archive: $url');
  @override
  void close({bool force = false}) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
