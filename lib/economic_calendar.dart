import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import 'chart_time.dart';
import 'terminal_ui.dart';

const calendarCurrencies = <String, String>{
  'INR': 'India',
  'EUR': 'Eurozone',
  'USD': 'United States',
  'GBP': 'United Kingdom',
  'JPY': 'Japan',
  'AUD': 'Australia',
  'CAD': 'Canada',
  'CHF': 'Switzerland',
  'NZD': 'New Zealand',
  'CNY': 'China',
};
const defaultCalendarCurrencies = {'INR', 'EUR', 'USD'};

Set<String> validCalendarCurrencies(Object? value) {
  if (value is! Iterable) return Set.of(defaultCalendarCurrencies);
  final valid = value
      .whereType<String>()
      .where(calendarCurrencies.containsKey)
      .toSet();
  return valid.isEmpty ? Set.of(defaultCalendarCurrencies) : valid;
}

class CalendarEvent {
  const CalendarEvent({
    required this.id,
    required this.title,
    required this.country,
    required this.currency,
    required this.impact,
    required this.time,
    this.actual,
    this.forecast,
    this.previous,
    this.link,
    this.comment,
  });

  final String id, title, country, currency, impact;
  final DateTime time;
  final String? actual, forecast, previous, link, comment;

  factory CalendarEvent.fromJson(Map<String, dynamic> json) {
    final rawTime = json['date'];
    final numericTime = rawTime is num
        ? rawTime
        : num.tryParse(rawTime?.toString() ?? '');
    final time = numericTime != null
        ? DateTime.fromMillisecondsSinceEpoch(
            (numericTime.abs() < 100000000000
                    ? numericTime * 1000
                    : numericTime)
                .round(),
            isUtc: true,
          )
        : DateTime.parse(rawTime.toString()).toUtc();
    String? field(String key) {
      final value = json[key];
      if (value == null || value.toString().trim().isEmpty) return null;
      return value.toString();
    }

    final name = field('title') ?? 'Economic event';
    final category = field('category') ?? '';
    return CalendarEvent(
      id: field('id') ?? time.millisecondsSinceEpoch.toString() + name,
      title: name,
      country: (field('country') ?? '').toUpperCase(),
      currency: (field('currency') ?? '').toUpperCase(),
      impact: _impact(json['importance'], category, name),
      time: time,
      actual: _numberField(json['actual'], field('unit')),
      forecast: _numberField(json['forecast'], field('unit')),
      previous: _numberField(json['previous'], field('unit')),
      link: field('source_url'),
      comment: field('comment'),
    );
  }

  static String _impact(Object? raw, String category, String title) {
    final value = raw is num
        ? raw.toInt()
        : int.tryParse(raw?.toString() ?? '');
    if (value == 1) return 'High';
    if (value == 0) return 'Medium';
    if (value == -1) {
      final lowered = title.toLowerCase();
      if (category.toLowerCase() == 'gov' ||
          lowered.contains('holiday') ||
          lowered.contains('day')) {
        return 'Other';
      }
      return 'Low';
    }
    return 'Other';
  }

  static String? _numberField(Object? value, String? unit) {
    if (value == null || value.toString().trim().isEmpty) return null;
    final text = value.toString();
    if (unit == null || unit.isEmpty || text.endsWith(unit)) return text;
    return '$text$unit';
  }
}

class EconomicCalendarClient {
  const EconomicCalendarClient();

  static const _endpointHost = 'economic-calendar.tradingview.com';

  List<CalendarEvent> filterForDate(
    Iterable<CalendarEvent> events,
    DateTime date, {
    String timezone = 'UTC',
  }) {
    final zone = validChartTimezone(timezone);
    return events.where((event) {
      final localTime = chartDate(
        event.time.millisecondsSinceEpoch ~/ 1000,
        zone,
      );
      return localTime.year == date.year &&
          localTime.month == date.month &&
          localTime.day == date.day;
    }).toList()..sort((a, b) => a.time.compareTo(b.time));
  }

  Uri endpoint(DateTime date, {String timezone = 'Local'}) => endpointRange(
    date,
    DateTime.utc(date.year, date.month, date.day + 1),
    timezone: timezone,
  );

  Uri endpointRange(
    DateTime startDate,
    DateTime endDate, {
    String timezone = 'Local',
  }) {
    final zone = validChartTimezone(timezone);
    final from = chartMidnight(
      startDate.year,
      startDate.month,
      startDate.day,
      zone,
    );
    final to = chartMidnight(endDate.year, endDate.month, endDate.day, zone);
    final fromUtc = DateTime.fromMillisecondsSinceEpoch(
      from * 1000,
      isUtc: true,
    );
    final toUtc = DateTime.fromMillisecondsSinceEpoch(to * 1000, isUtc: true);
    return Uri.https(_endpointHost, '/events', {
      'from': fromUtc.toIso8601String(),
      'to': toUtc.toIso8601String(),
    });
  }

  List<CalendarEvent> parseEventsResponse(
    String body, {
    Set<String>? currencies,
  }) {
    if (body.length > 4 * 1024 * 1024) {
      throw const FormatException('Calendar response is too large.');
    }
    final decoded = jsonDecode(body);
    final rows = decoded is Map && decoded['status'] == 'ok'
        ? decoded['result']
        : null;
    if (rows is! List) {
      throw const FormatException(
        'Calendar response is missing event results.',
      );
    }
    final events = <CalendarEvent>[];
    for (final row in rows) {
      if (row is! Map) continue;
      try {
        events.add(CalendarEvent.fromJson(Map<String, dynamic>.from(row)));
      } on FormatException {
        // Keep valid events if one upstream row is malformed.
      }
    }
    final allowed = currencies;
    return events
        .where(
          (event) =>
              allowed == null ||
              allowed.contains(event.currency) ||
              event.currency.isEmpty,
        )
        .toList()
      ..sort((a, b) => a.time.compareTo(b.time));
  }

  List<CalendarEvent> parseResponse(
    String body,
    DateTime date, {
    String timezone = 'Local',
    Set<String>? currencies,
  }) => filterForDate(
    parseEventsResponse(body, currencies: currencies),
    date,
    timezone: timezone,
  );

  Future<List<CalendarEvent>> fetch(
    DateTime date, {
    String timezone = 'Local',
    Set<String>? currencies,
  }) async {
    final zone = validChartTimezone(timezone);
    final body = await _fetchBody(endpoint(date, timezone: zone));
    return parseResponse(body, date, timezone: zone, currencies: currencies);
  }

  Future<List<CalendarEvent>> fetchRange(
    DateTime startDate,
    DateTime endDate, {
    String timezone = 'Local',
    required Set<String> currencies,
  }) async {
    if (!endDate.isAfter(startDate)) return const [];
    final body = await _fetchBody(
      endpointRange(startDate, endDate, timezone: timezone),
    );
    return parseEventsResponse(body, currencies: currencies);
  }

  Future<String> _fetchBody(Uri uri) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 12));
      request.headers
        ..set(HttpHeaders.acceptHeader, 'application/json, text/plain, */*')
        ..set(HttpHeaders.userAgentHeader, 'Mozilla/5.0 TVX/1.0')
        ..set('Origin', 'https://www.tradingview.com')
        ..set(HttpHeaders.refererHeader, 'https://www.tradingview.com/');
      final response = await request.close().timeout(
        const Duration(seconds: 15),
      );
      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 15));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException(
          'Calendar service returned HTTP ' +
              response.statusCode.toString() +
              '.',
        );
      }
      return body;
    } on TimeoutException {
      throw const HttpException(
        'Calendar request timed out. Check the server and try again.',
      );
    } finally {
      client.close(force: true);
    }
  }
}

class EconomicCalendarPanel extends StatefulWidget {
  const EconomicCalendarPanel({
    super.key,
    required this.currencies,
    required this.onCurrenciesChanged,
    this.timezone = 'Local',
    this.initialDate,
    this.highlightEventId,
    this.onOpenCalendar,
    this.showAllInitially = false,
  });

  final Set<String> currencies;
  final ValueChanged<Set<String>> onCurrenciesChanged;
  final String timezone;
  final DateTime? initialDate;
  final String? highlightEventId;
  final VoidCallback? onOpenCalendar;
  final bool showAllInitially;

  @override
  State<EconomicCalendarPanel> createState() => _EconomicCalendarPanelState();
}

class EconomicCalendarScreen extends StatelessWidget {
  const EconomicCalendarScreen({
    super.key,
    required this.currencies,
    required this.onCurrenciesChanged,
    this.initialDate,
    this.highlightEventId,
  });

  final Set<String> currencies;
  final ValueChanged<Set<String>> onCurrenciesChanged;
  final DateTime? initialDate;
  final String? highlightEventId;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: TerminalColors.background,
    appBar: AppBar(title: const Text('Economic calendar')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          EconomicCalendarPanel(
            currencies: currencies,
            onCurrenciesChanged: onCurrenciesChanged,
            initialDate: initialDate,
            highlightEventId: highlightEventId,
            showAllInitially: true,
          ),
        ],
      ),
    ),
  );
}

class _EconomicCalendarPanelState extends State<EconomicCalendarPanel> {
  late DateTime _day;
  late String _timezone;
  late Set<String> _currencies;
  List<CalendarEvent> _events = const [];
  String? _error;
  bool _loading = false, _expanded = false;
  String _impactFilter = 'All';
  int _generation = 0;
  static const _client = EconomicCalendarClient();

  DateTime _todayIn(String zone) {
    final local = chartDate(
      DateTime.now().millisecondsSinceEpoch ~/ 1000,
      zone,
    );
    return DateTime.utc(local.year, local.month, local.day);
  }

  @override
  void initState() {
    super.initState();
    _timezone = validChartTimezone(widget.timezone);
    _currencies = validCalendarCurrencies(widget.currencies);
    final initial = widget.initialDate;
    _day = initial == null
        ? _todayIn(_timezone)
        : DateTime.utc(initial.year, initial.month, initial.day);
    _expanded = widget.showAllInitially;
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant EconomicCalendarPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final timezone = validChartTimezone(widget.timezone);
    final currencies = validCalendarCurrencies(widget.currencies);
    if (oldWidget.timezone != widget.timezone ||
        !_sameCurrencies(currencies, _currencies)) {
      _timezone = timezone;
      _currencies = currencies;
      _load();
    }
  }

  bool _sameCurrencies(Set<String> a, Set<String> b) =>
      a.length == b.length && a.containsAll(b);

  Future<void> _load() async {
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _error = null;
      _events = const [];
    });
    try {
      final rows = await _client.fetch(
        _day,
        timezone: _timezone,
        currencies: _currencies,
      );
      if (!mounted || generation != _generation) return;
      setState(() {
        _events = rows;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _loading = false;
        _error = error.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _selectDate() async {
    final today = _todayIn(_timezone);
    final selected = await showDatePicker(
      context: context,
      initialDate: DateTime.utc(_day.year, _day.month, _day.day),
      firstDate: today,
      lastDate: DateTime.utc(today.year + 2, today.month, today.day),
    );
    if (selected == null || !mounted) return;
    setState(
      () => _day = DateTime.utc(selected.year, selected.month, selected.day),
    );
    await _load();
  }

  void _changeDay(int offset) {
    final today = _todayIn(_timezone);
    final next = DateTime.utc(_day.year, _day.month, _day.day + offset);
    if (next.isBefore(today)) return;
    setState(() => _day = next);
    _load();
  }

  void _toggleCurrency(String currency) {
    final next = Set<String>.of(_currencies);
    if (!next.add(currency)) next.remove(currency);
    if (next.isEmpty) return;
    setState(() => _currencies = next);
    widget.onCurrenciesChanged(next);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    const ink = TerminalColors.ink;
    const muted = TerminalColors.muted;
    const line = TerminalColors.line;
    final visible = _events
        .where(
          (event) => _impactFilter == 'All' || event.impact == _impactFilter,
        )
        .toList();
    final shown = _expanded ? visible : visible.take(4).toList();
    final highlighted = _events
        .where((event) => event.id == widget.highlightEventId)
        .firstOrNull;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 22, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.calendar_month_rounded,
                color: TerminalColors.blue,
                size: 21,
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Economic calendar',
                  style: TextStyle(
                    color: ink,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (widget.onOpenCalendar != null)
                TextButton.icon(
                  onPressed: widget.onOpenCalendar,
                  icon: const Icon(Icons.open_in_full, size: 16),
                  label: const Text('Open'),
                ),
              IconButton(
                tooltip: 'Refresh calendar',
                onPressed: _loading ? null : _load,
                icon: Icon(
                  Icons.refresh,
                  color: _loading ? muted : ink,
                  size: 20,
                ),
              ),
            ],
          ),
          Row(
            children: [
              IconButton(
                tooltip: 'Previous day',
                onPressed: () {
                  _changeDay(-1);
                },
                icon: const Icon(Icons.chevron_left, color: ink),
              ),
              Expanded(
                child: TextButton.icon(
                  onPressed: _selectDate,
                  icon: const Icon(Icons.event, size: 16),
                  label: Text(
                    _dateLabel(_day),
                    style: const TextStyle(
                      color: ink,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Next day',
                onPressed: () {
                  _changeDay(1);
                },
                icon: const Icon(Icons.chevron_right, color: ink),
              ),
              PopupMenuButton<String>(
                popUpAnimationStyle: TerminalMotion.popup(context),
                initialValue: _impactFilter,
                tooltip: 'Filter by impact',
                onSelected: (value) => setState(() => _impactFilter = value),
                itemBuilder: (_) => [
                  'All',
                  'High',
                  'Medium',
                  'Low',
                ].map((v) => PopupMenuItem(value: v, child: Text(v))).toList(),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _impactFilter,
                        style: const TextStyle(color: muted, fontSize: 12),
                      ),
                      const Icon(Icons.filter_list, color: muted, size: 18),
                    ],
                  ),
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(left: 8, right: 8, bottom: 6),
            child: Row(
              children: [
                const Icon(Icons.public, size: 16, color: muted),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Device local time · ${chartTimezoneLabel(_timezone, at: DateTime.now())}',
                    style: const TextStyle(color: muted, fontSize: 10),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
            child: Wrap(
              spacing: 7,
              runSpacing: 4,
              children: [
                for (final entry in calendarCurrencies.entries)
                  FilterChip(
                    label: Text('${entry.key} · ${entry.value}'),
                    selected: _currencies.contains(entry.key),
                    onSelected: _loading
                        ? null
                        : (_) => _toggleCurrency(entry.key),
                    visualDensity: VisualDensity.compact,
                    showCheckmark: false,
                    labelStyle: TextStyle(
                      color: _currencies.contains(entry.key) ? ink : muted,
                      fontSize: 11,
                    ),
                    side: BorderSide(
                      color: _currencies.contains(entry.key)
                          ? TerminalColors.blue
                          : line,
                    ),
                    backgroundColor: TerminalColors.field,
                    selectedColor: TerminalColors.blue.withValues(alpha: .16),
                  ),
              ],
            ),
          ),
          if (highlighted != null) _highlightedEventCard(highlighted),
          if (_loading) const LinearProgressIndicator(minHeight: 2),
          if (_error != null)
            _emptyState('Calendar unavailable', _error!, action: _load)
          else if (!_loading && visible.isEmpty)
            _emptyState(
              'No scheduled events',
              'No releases are listed for this date.',
            )
          else ...[
            for (final event in shown) _eventTile(event),
            if (visible.length > 4)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => setState(() => _expanded = !_expanded),
                  child: Text(
                    _expanded
                        ? 'Show less'
                        : 'Show all ' + visible.length.toString() + ' events',
                  ),
                ),
              ),
          ],
          const Divider(height: 18, color: line),
        ],
      ),
    );
  }

  Widget _emptyState(
    String title,
    String description, {
    VoidCallback? action,
  }) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 12, 12, 14),
    child: Row(
      children: [
        const Icon(Icons.info_outline, color: TerminalColors.muted, size: 20),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  color: TerminalColors.ink,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                description,
                style: const TextStyle(
                  color: TerminalColors.muted,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
        if (action != null)
          TextButton(onPressed: action, child: const Text('Retry')),
      ],
    ),
  );

  Widget _highlightedEventCard(CalendarEvent event) {
    final color = switch (event.impact) {
      'High' => const Color(0xffff5d69),
      'Medium' => const Color(0xffffb74d),
      'Low' => const Color(0xffffdf62),
      _ => TerminalColors.muted,
    };
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(8, 0, 8, 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: TerminalColors.panel,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: .65)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  event.title,
                  style: const TextStyle(
                    color: TerminalColors.ink,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              _impactBadge(event.impact, color),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            '${event.currency} · ${_dateLabel(_day)} · ${_timeLabel(event.time)} · ${chartTimezoneLabel(_timezone)}',
            style: const TextStyle(color: TerminalColors.muted, fontSize: 11),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 16,
            runSpacing: 6,
            children: [
              for (final row in [
                ('Actual', event.actual),
                ('Forecast', event.forecast),
                ('Previous', event.previous),
              ])
                Text(
                  '${row.$1}: ${row.$2 ?? '—'}',
                  style: const TextStyle(
                    color: TerminalColors.ink,
                    fontSize: 11,
                  ),
                ),
            ],
          ),
          if (event.comment?.isNotEmpty == true) ...[
            const SizedBox(height: 8),
            Text(
              event.comment!,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: TerminalColors.muted, fontSize: 11),
            ),
          ],
        ],
      ),
    );
  }

  Widget _eventTile(CalendarEvent event) {
    final color = switch (event.impact) {
      'High' => const Color(0xffff5d69),
      'Medium' => const Color(0xffffb74d),
      'Low' => const Color(0xffffdf62),
      _ => TerminalColors.muted,
    };
    return InkWell(
      onTap: () => showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Row(
            children: [
              Expanded(child: Text(event.title)),
              _impactBadge(event.impact, color),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                (event.currency.isEmpty ? 'Global' : event.currency) +
                    '  ·  ' +
                    _timeLabel(event.time) +
                    ' ' +
                    _timezone,
              ),
              const SizedBox(height: 16),
              for (final row in [
                ('Actual', event.actual),
                ('Forecast', event.forecast),
                ('Previous', event.previous),
              ])
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Expanded(child: Text(row.$1)),
                      Text(
                        row.$2 ?? '—',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
              if (event.comment != null && event.comment!.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  event.comment!,
                  maxLines: 6,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: TerminalColors.muted,
                    fontSize: 12,
                    height: 1.35,
                  ),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(
          children: [
            SizedBox(
              width: 48,
              child: Text(
                _timeLabel(event.time),
                style: const TextStyle(
                  color: TerminalColors.muted,
                  fontSize: 11,
                  fontFeatures: [],
                ),
              ),
            ),
            Container(
              width: 3,
              height: 32,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(width: 9),
            SizedBox(
              width: 42,
              child: Text(
                event.currency.isEmpty ? '—' : event.currency,
                style: const TextStyle(
                  color: TerminalColors.ink,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            Expanded(
              child: Text(
                event.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: TerminalColors.ink, fontSize: 12),
              ),
            ),
            const SizedBox(width: 6),
            _impactBadge(event.impact, color),
          ],
        ),
      ),
    );
  }

  Widget _impactBadge(String value, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .12),
      borderRadius: BorderRadius.circular(6),
    ),
    child: Text(
      value.toUpperCase(),
      style: TextStyle(
        color: color,
        fontSize: 9,
        fontWeight: FontWeight.w700,
        letterSpacing: .3,
      ),
    ),
  );

  String _dateLabel(DateTime value) =>
      const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][value.weekday -
          1] +
      ', ' +
      const [
        'Jan',
        'Feb',
        'Mar',
        'Apr',
        'May',
        'Jun',
        'Jul',
        'Aug',
        'Sep',
        'Oct',
        'Nov',
        'Dec',
      ][value.month - 1] +
      ' ' +
      value.day.toString();
  String _timeLabel(DateTime value) {
    final local = chartDate(value.millisecondsSinceEpoch ~/ 1000, _timezone);
    return local.hour.toString().padLeft(2, '0') +
        ':' +
        local.minute.toString().padLeft(2, '0');
  }
}
