import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/economic_calendar.dart';

void main() {
  group('EconomicCalendarClient', () {
    const client = EconomicCalendarClient();

    test('builds a UTC day request for the no-key calendar endpoint', () {
      final uri = client.endpoint(DateTime.utc(2026, 12, 18), timezone: 'UTC');

      expect(uri.host, 'economic-calendar.tradingview.com');
      expect(uri.path, '/events');
      expect(uri.queryParameters['from'], '2026-12-18T00:00:00.000Z');
      expect(uri.queryParameters['to'], '2026-12-19T00:00:00.000Z');
    });

    test('converts a selected timezone to DST-aware UTC day boundaries', () {
      final uri = client.endpoint(
        DateTime.utc(2026, 12, 18),
        timezone: 'Asia/Kolkata',
      );

      expect(uri.queryParameters['from'], '2026-12-17T18:30:00.000Z');
      expect(uri.queryParameters['to'], '2026-12-18T18:30:00.000Z');
    });

    test('builds a multi-day request in device local time', () {
      final uri = client.endpointRange(
        DateTime.utc(2026, 12, 18),
        DateTime.utc(2026, 12, 19),
        timezone: 'Local',
      );

      expect(uri.queryParameters['from'], isNotNull);
      expect(uri.queryParameters['to'], isNotNull);
    });

    test('filters API events by the selected device-local calendar date', () {
      final body = jsonEncode({
        'status': 'ok',
        'result': [
          {
            'id': 'local-day',
            'title': 'Local day event',
            'country': 'IN',
            'currency': 'INR',
            'importance': 1,
            'date': '2026-12-17T20:30:00.000Z',
            'actual': null,
            'forecast': 2.7,
            'previous': 2.9,
            'unit': '%',
          },
          {
            'id': 'previous-local-day',
            'title': 'Previous local day event',
            'country': 'IN',
            'currency': 'INR',
            'importance': -1,
            'date': '2026-12-17T17:29:59.000Z',
          },
        ],
      });

      final events = client.parseResponse(
        body,
        DateTime.utc(2026, 12, 18),
        timezone: 'Asia/Kolkata',
      );

      expect(events, hasLength(1));
      expect(events.single.title, 'Local day event');
      expect(events.single.country, 'IN');
      expect(events.single.currency, 'INR');
      expect(events.single.impact, 'High');
      expect(events.single.forecast, '2.7%');
      expect(events.single.time, DateTime.utc(2026, 12, 17, 20, 30));
    });

    test('filters multi-day chart events by selected currencies', () {
      final body = jsonEncode({
        'status': 'ok',
        'result': [
          {
            'id': 'inr-event',
            'title': 'India event',
            'currency': 'INR',
            'importance': 1,
            'date': '2026-12-18T04:00:00Z',
          },
          {
            'id': 'eur-event',
            'title': 'Euro event',
            'currency': 'EUR',
            'importance': 0,
            'date': '2026-12-18T10:00:00Z',
          },
          {
            'id': 'gbp-event',
            'title': 'UK event',
            'currency': 'GBP',
            'importance': -1,
            'date': '2026-12-18T12:00:00Z',
          },
        ],
      });

      final events = client.parseEventsResponse(
        body,
        currencies: {'INR', 'EUR', 'USD'},
      );

      expect(events.map((event) => event.id), ['inr-event', 'eur-event']);
    });

    test('defaults to India, EUR and USD and validates saved selections', () {
      expect(validCalendarCurrencies(null), {'INR', 'EUR', 'USD'});
      expect(validCalendarCurrencies(['EUR', 'bad']), {'EUR'});
      expect(validCalendarCurrencies([]), {'INR', 'EUR', 'USD'});
    });

    test('rejects malformed response shapes', () {
      expect(
        () => client.parseResponse('{"status":"error"}', DateTime.utc(2026)),
        throwsFormatException,
      );
    });
  });

  group('CalendarEvent', () {
    test('normalizes importance and accepts numeric or nullable values', () {
      final event = CalendarEvent.fromJson({
        'id': 'event-1',
        'title': 'US CPI',
        'country': 'US',
        'currency': 'USD',
        'importance': 1,
        'date': '2026-12-18T13:30:00Z',
        'actual': null,
        'forecast': 2.7,
        'previous': 2.9,
        'unit': '%',
      });

      expect(event.id, 'event-1');
      expect(event.title, 'US CPI');
      expect(event.country, 'US');
      expect(event.currency, 'USD');
      expect(event.impact, 'High');
      expect(event.time, DateTime.utc(2026, 12, 18, 13, 30));
      expect(event.actual, isNull);
      expect(event.forecast, '2.7%');
      expect(event.previous, '2.9%');
    });
  });
}
