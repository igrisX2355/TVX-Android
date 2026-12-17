import 'dart:math';

import 'package:flutter/material.dart';

import 'markets.dart';
import 'terminal_ui.dart';

const surface = Color(0xff22262e),
    panel = Color(0xff181b21),
    accent = Color(0xff82aaff),
    muted = Color(0xff959daa),
    positive = Color(0xff37d6a0),
    negative = Color(0xffff677c);

class TerminalMark extends CustomPainter {
  const TerminalMark();
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 36, size.height / 36);
    final ink = Paint();
    canvas.drawPath(
      Path()
        ..moveTo(1, 5)
        ..lineTo(11, 5)
        ..lineTo(34, 31)
        ..lineTo(24, 31)
        ..close(),
      ink..color = Colors.white,
    );
    canvas.drawPath(
      Path()
        ..moveTo(1, 31)
        ..lineTo(11, 31)
        ..lineTo(16, 25)
        ..lineTo(11, 19)
        ..close()
        ..moveTo(20, 11)
        ..lineTo(25, 5)
        ..lineTo(35, 5)
        ..lineTo(25, 17)
        ..close(),
      ink..color = accent,
    );
  }

  @override
  bool shouldRepaint(TerminalMark old) => false;
}

class MarketBreadth extends StatelessWidget {
  const MarketBreadth(this.histories, {super.key});
  final Iterable<List<Candle>> histories;
  @override
  Widget build(BuildContext context) {
    var up = 0, down = 0, flat = 0;
    for (final bars in histories) {
      if (bars.length < 2) continue;
      final delta = bars.last.close - bars[bars.length - 2].close;
      if (delta > 0) {
        up++;
      } else if (delta < 0) {
        down++;
      } else {
        flat++;
      }
    }
    final total = up + down + flat;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 4, 18, 15),
      child: Column(
        children: [
          Row(
            children: [
              const Text(
                'DAY CHANGE',
                style: TextStyle(
                  color: muted,
                  letterSpacing: 1.2,
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (total == 0)
                        const Text(
                          'No quotes yet',
                          style: TextStyle(color: muted, fontSize: 12),
                        )
                      else ...[
                        Text(
                          '$up up',
                          style: const TextStyle(
                            color: positive,
                            fontWeight: FontWeight.w600,
                            fontSize: 12,
                          ),
                        ),
                        Text(
                          '  $flat flat  ',
                          style: const TextStyle(color: muted, fontSize: 12),
                        ),
                        Text(
                          '$down down',
                          style: const TextStyle(
                            color: negative,
                            fontWeight: FontWeight.w600,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: SizedBox(
              height: 4,
              child: LayoutBuilder(
                builder: (_, c) => Row(
                  children: [
                    for (final (n, color) in [
                      (up, positive),
                      (total == 0 ? 1 : flat, surface),
                      (down, negative),
                    ])
                      AnimatedContainer(
                        duration: TerminalMotion.duration(
                          context,
                          TerminalMotion.fast,
                        ),
                        curve: Curves.easeOutCubic,
                        width: c.maxWidth * n / max(1, total),
                        color: color,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

Widget badge(Instrument m, {double size = 36}) {
  final pair = m.symbol.replaceAll('/', '');
  if (m.category == 'Forex' && RegExp(r'^[A-Z]{6}$').hasMatch(pair)) {
    Widget currency(String code) {
      final country = const {
        'EUR': 'EU',
        'USD': 'US',
        'JPY': 'JP',
        'GBP': 'GB',
        'CHF': 'CH',
        'AUD': 'AU',
        'NZD': 'NZ',
        'CAD': 'CA',
        'INR': 'IN',
        'CNY': 'CN',
        'HKD': 'HK',
        'SGD': 'SG',
        'MXN': 'MX',
        'ZAR': 'ZA',
        'TRY': 'TR',
        'SEK': 'SE',
        'NOK': 'NO',
        'DKK': 'DK',
        'PLN': 'PL',
        'BRL': 'BR',
      }[code];
      return Container(
        width: size * .71,
        height: size * .71,
        decoration: const BoxDecoration(
          shape: BoxShape.circle,
          color: TerminalColors.background,
        ),
        padding: EdgeInsets.all(size * .035),
        child: ClipOval(
          child: ColoredBox(
            color: const Color(0xff41495a),
            child: OverflowBox(
              maxWidth: size * 2,
              maxHeight: size,
              child: Text(
                country == null
                    ? code
                    : String.fromCharCodes(
                        country.codeUnits.map((c) => c - 65 + 0x1f1e6),
                      ),
                textScaler: TextScaler.noScaling,
                maxLines: 1,
                overflow: TextOverflow.visible,
                softWrap: false,
                style: TextStyle(
                  fontSize: size * (country == null ? .23 : .84),
                  height: 1,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        ),
      );
    }

    return SizedBox.square(
      dimension: size,
      child: Stack(
        children: [
          Align(
            alignment: Alignment.topRight,
            child: currency(pair.substring(3)),
          ),
          Align(
            alignment: Alignment.bottomLeft,
            child: currency(pair.substring(0, 3)),
          ),
        ],
      ),
    );
  }
  final (label, color) = switch (m.symbol) {
    'SPX500' || '^GSPC' => ('500', const Color(0xffc11532)),
    'US30' || '^DJI' => ('30', const Color(0xff179fca)),
    'NAS100' || '^NDX' => ('100', const Color(0xff008eb5)),
    'NIFTY' || '^NSEI' => ('50', const Color(0xff202366)),
    'BTCUSDT' || 'BTCUSD' || 'BTC-USD' => ('BTC', const Color(0xfff7931a)),
    'ETHUSDT' || 'ETHUSD' => ('\u039e', const Color(0xff627eea)),
    'NVDA' => ('NV', const Color(0xff629617)),
    'XAUUSD' || 'GC=F' => ('Au', const Color(0xffd79b00)),
    'USOIL' || 'LIGHT' || 'CL=F' => ('Oil', const Color(0xff181b20)),
    _ => (m.symbol.characters.take(2).toString(), const Color(0xff41495a)),
  };
  return Container(
    width: size,
    height: size,
    alignment: Alignment.center,
    decoration: BoxDecoration(shape: BoxShape.circle, color: color),
    child: switch (label) {
      'BTC' => Transform.rotate(
        angle: .22,
        child: Icon(
          Icons.currency_bitcoin,
          size: size * .74,
          color: Colors.white,
        ),
      ),
      'Oil' => Icon(Icons.water_drop, size: size * .65, color: Colors.white),
      'Au' => CustomPaint(size: Size.square(size), painter: const _Bullion()),
      _ => FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          label,
          textScaler: TextScaler.noScaling,
          style: TextStyle(
            fontSize: size * (label.length == 1 ? .61 : .45),
            letterSpacing: -.5,
            color: Colors.white,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    },
  );
}

class _Bullion extends CustomPainter {
  const _Bullion();
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 36);
    final path = Path();
    for (final (x, y) in [(18.0, 10.0), (11.0, 18.0), (25.0, 18.0)]) {
      path
        ..moveTo(x - 3, y)
        ..lineTo(x + 3, y)
        ..lineTo(x + 6.5, y + 6)
        ..lineTo(x - 6.5, y + 6)
        ..close();
    }
    canvas.drawPath(path, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(_Bullion oldDelegate) => false;
}

Widget filters(
  List<String> values,
  String active,
  ValueChanged<String> select, {
  String Function(String)? labelBuilder,
}) => SizedBox(
  height: 47,
  child: ListView.separated(
    scrollDirection: Axis.horizontal,
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
    itemCount: values.length,
    separatorBuilder: (_, _) => const SizedBox(width: 5),
    itemBuilder: (_, i) {
      final v = values[i];
      final label = labelBuilder?.call(v) ?? v;
      return TextButton(
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          backgroundColor: v == active ? const Color(0xff243653) : panel,
          foregroundColor: v == active ? TerminalColors.ink : muted,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
        onPressed: () => select(v),
        child: Text(
          label,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
      );
    },
  ),
);

class SymbolSearch extends StatefulWidget {
  const SymbolSearch(
    this.catalog,
    this.pinned,
    this.toggle, {
    super.key,
    this.onCreate,
  });
  final List<Instrument> catalog;
  final Set<String> pinned;
  final ValueChanged<Instrument> toggle;
  final ValueChanged<Instrument>? onCreate;
  @override
  State<SymbolSearch> createState() => _SearchState();
}

class _SearchState extends State<SymbolSearch> {
  String query = '', category = 'All', provider = 'All feeds';

  Future<void> _custom() async {
    FocusScope.of(context).unfocus();
    final result = await Navigator.push<(Instrument, bool)>(
      context,
      MaterialPageRoute(
        builder: (_) => _CustomSymbol(widget, query, provider, category),
      ),
    );
    if (!mounted || result == null) return;
    final (market, pin) = result;
    if (!widget.catalog.any((m) => m.key == market.key)) {
      widget.onCreate!(market);
    }
    if (pin && !widget.pinned.contains(market.key)) widget.toggle(market);
    Navigator.pop(context, market);
  }

  @override
  Widget build(BuildContext context) {
    final results = searchMarkets(widget.catalog, query)
        .where(
          (m) =>
              (category == 'All' || category == m.category) &&
              (provider == 'All feeds' || provider == m.provider),
        )
        .toList();
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        actions: const [SizedBox(width: 14)],
        title: TextField(
          autofocus: true,
          autocorrect: false,
          textInputAction: TextInputAction.search,
          style: const TextStyle(fontSize: 16),
          decoration: const InputDecoration(
            isDense: true,
            filled: true,
            fillColor: surface,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.all(Radius.circular(12)),
              borderSide: BorderSide.none,
            ),
            hintText: 'Search symbols or names',
          ),
          onChanged: (v) => setState(() => query = v),
        ),
      ),
      body: CustomScrollView(
        key: ValueKey('$category$provider'),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          if (widget.onCreate != null)
            SliverToBoxAdapter(
              child: ListTile(
                textColor: accent,
                iconColor: accent,
                leading: const Icon(Icons.add_circle_outline_rounded),
                title: const Text(
                  'Custom symbol',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: _custom,
              ),
            ),
          SliverToBoxAdapter(
            child: filters(
              ['All', ...categories],
              category,
              (v) => setState(() => category = v),
            ),
          ),
          SliverToBoxAdapter(
            child: filters(
              ['All feeds', ...providers],
              provider,
              (v) => setState(() => provider = v),
              labelBuilder: (v) => v == 'All feeds' ? v : providerLabel(v),
            ),
          ),
          if (results.isEmpty)
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Center(
                  child: Text(
                    'No matching instruments',
                    style: TextStyle(color: muted),
                  ),
                ),
              ),
            )
          else
            SliverList.builder(
              itemCount: results.length,
              itemBuilder: (context, i) {
                final m = results[i];
                return ListTile(
                  leading: badge(m),
                  title: Row(
                    children: [
                      Expanded(
                        child: Text(
                          m.symbol,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Text(
                        providerLabel(m.provider),
                        style: const TextStyle(fontSize: 13),
                      ),
                    ],
                  ),
                  subtitle: Text(
                    '${m.name}  /  ${m.id}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () => Navigator.pop(context, m),
                  trailing: IconButton(
                    tooltip: widget.pinned.contains(m.key)
                        ? 'Remove symbol'
                        : 'Add symbol',
                    onPressed: () => setState(() => widget.toggle(m)),
                    icon: Icon(
                      widget.pinned.contains(m.key) ? Icons.check : Icons.add,
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

class _CustomSymbol extends StatefulWidget {
  const _CustomSymbol(this.search, this.query, this.provider, this.category);
  final SymbolSearch search;
  final String query, provider, category;

  @override
  State<_CustomSymbol> createState() => _CustomSymbolState();
}

class _CustomSymbolState extends State<_CustomSymbol> {
  final _form = GlobalKey<FormState>();
  late String provider = 'Binance';
  late String ticker = widget.query.trim().toUpperCase();
  late String category = categories.contains(widget.category)
      ? widget.category
      : provider == 'Binance'
      ? 'Crypto'
      : 'Stocks';
  String display = '', name = '';
  int decimals = 2;
  bool pin = false;

  void _open(Instrument? existing) {
    if (existing == null) {
      final errors = _form.currentState!.validateGranularly();
      if (errors.isNotEmpty) {
        Scrollable.ensureVisible(errors.first.context, alignment: .2);
        return;
      }
    }
    final symbol = display.isEmpty ? ticker : display;
    final market =
        existing ??
        Instrument(
          symbol,
          name.isEmpty ? symbol : name,
          provider,
          ticker,
          category,
          decimals,
        );
    Navigator.pop(context, (market, pin));
  }

  @override
  Widget build(BuildContext context) {
    final binance = provider == 'Binance';
    final existing = widget.search.catalog
        .where((m) => m.key == '$provider:$ticker')
        .firstOrNull;
    final pinned = widget.search.pinned.contains('$provider:$ticker');
    const gap = SizedBox(height: 16);
    return Scaffold(
      backgroundColor: TerminalColors.background,
      appBar: AppBar(title: const Text('Custom symbol')),
      body: SafeArea(
        child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          child: Form(
            key: _form,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Add a Binance spot pair'),
                gap,
                TextFormField(
                  initialValue: ticker,
                  autofocus: ticker.isEmpty,
                  autocorrect: false,
                  enableSuggestions: false,
                  textCapitalization: TextCapitalization.characters,
                  textInputAction: TextInputAction.next,
                  decoration: InputDecoration(
                    labelText: 'Binance spot pair',
                    helperText: 'ETHBTC, XRPUSDT, 1INCHUSDT',
                    helperMaxLines: 2,
                    errorMaxLines: 3,
                  ),
                  onChanged: (value) =>
                      setState(() => ticker = value.trim().toUpperCase()),
                  autovalidateMode: AutovalidateMode.onUserInteraction,
                  validator: (_) => Instrument.validTicker(provider, ticker)
                      ? null
                      : binance
                      ? 'Enter a spot pair without separators, e.g. ETHBTC.'
                      : 'Enter a Binance spot pair, e.g. ETHUSDT.',
                ),
                gap,
                if (existing != null) ...[
                  const Text(
                    'Already in symbol search',
                    style: TextStyle(color: accent),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: badge(existing),
                    title: Text(existing.symbol),
                    subtitle: Text(existing.name),
                  ),
                ] else ...[
                  TextFormField(
                    initialValue: display,
                    autocorrect: false,
                    textCapitalization: TextCapitalization.characters,
                    textInputAction: TextInputAction.next,
                    decoration: InputDecoration(
                      labelText: 'Display symbol (optional)',
                      hintText: ticker,
                      errorMaxLines: 2,
                    ),
                    onChanged: (v) => display = v.trim().toUpperCase(),
                    validator: (_) =>
                        display.isEmpty || Instrument.validSymbol(display)
                        ? null
                        : 'Use a short symbol, e.g. VIX or ETH/BTC.',
                  ),
                  gap,
                  TextFormField(
                    initialValue: name,
                    decoration: const InputDecoration(
                      labelText: 'Name (optional)',
                      errorMaxLines: 2,
                    ),
                    onChanged: (v) => name = v.trim(),
                    validator: (_) => name.isEmpty || Instrument.validName(name)
                        ? null
                        : 'Use one line of up to 100 characters.',
                  ),
                  gap,
                  Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: DropdownButtonFormField<String>(
                          key: ValueKey(provider),
                          initialValue: category,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Category',
                          ),
                          items: [
                            for (final c in categories)
                              DropdownMenuItem(
                                value: c,
                                child: Text(c, overflow: TextOverflow.ellipsis),
                              ),
                          ],
                          onChanged: (v) => setState(() => category = v!),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        flex: 2,
                        child: DropdownButtonFormField<int>(
                          initialValue: decimals,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Decimals',
                          ),
                          items: [
                            for (var i = 0; i <= Instrument.maxDecimals; i++)
                              DropdownMenuItem(value: i, child: Text('$i')),
                          ],
                          onChanged: (v) => setState(() => decimals = v!),
                        ),
                      ),
                    ],
                  ),
                ],
                gap,
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: Text(pinned ? 'In watchlist' : 'Add to watchlist'),
                  value: pinned || pin,
                  onChanged: pinned ? null : (v) => setState(() => pin = v),
                ),
                gap,
                FilledButton(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                  ),
                  onPressed: () => _open(existing),
                  child: Text(
                    existing == null
                        ? 'Create and open'
                        : 'Open existing symbol',
                  ),
                ),
                gap,
                const Text(
                  'Quotes depend on provider availability. TVX symbols come from the market catalog.',
                  style: TextStyle(color: muted, fontSize: 13),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class QuoteView extends StatelessWidget {
  const QuoteView(
    this.m,
    this.bars,
    this.open, {
    super.key,
    this.card = false,
    this.failed = false,
  });
  final Instrument m;
  final List<Candle> bars;
  final VoidCallback open;
  final bool card, failed;

  String _price(double value) {
    final parts = value.toStringAsFixed(m.decimals).split('.');
    parts[0] = parts[0].replaceAllMapped(
      RegExp(r'\d(?=(\d{3})+$)'),
      (m) => '${m[0]},',
    );
    return parts.join('.');
  }

  @override
  Widget build(BuildContext context) {
    final last = bars.lastOrNull?.close;
    final prev = bars.length >= 2 ? bars[bars.length - 2].close : null;
    final delta = prev == null || prev == 0 ? null : last! - prev;
    final color = failed || delta == null || delta == 0
        ? muted
        : delta > 0
        ? const Color(0xff26a69a)
        : const Color(0xffef535e);
    final sign = delta != null && delta > 0 ? '+' : '';
    const ink = TerminalColors.ink;
    final price = Text(
      last == null ? (failed ? 'Unavailable' : 'Loading') : _price(last),
      style: TextStyle(
        color: ink,
        height: 1.2,
        fontFeatures: const [FontFeature.tabularFigures()],
        fontSize: card || last == null ? 14 : 16,
        fontWeight: FontWeight.w600,
      ),
    );
    final move = Text(
      failed
          ? 'Refresh failed'
          : delta == null
          ? providerLabel(m.provider)
          : '$sign${_price(delta)}  $sign${(delta / prev! * 100).toStringAsFixed(2)}%',
      style: TextStyle(
        color: color,
        height: 1.2,
        fontSize: card ? 13 : 14,
        fontWeight: card ? FontWeight.w600 : FontWeight.w400,
      ),
    );
    if (!card) {
      return InkWell(
        onTap: open,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: LayoutBuilder(
            builder: (_, c) => Row(
              children: [
                badge(m),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        m.symbol,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 16,
                          height: 1.2,
                          color: ink,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        m.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14,
                          height: 1.2,
                          color: TerminalColors.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: c.maxWidth * .49),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      FittedBox(fit: BoxFit.scaleDown, child: price),
                      const SizedBox(height: 3),
                      FittedBox(fit: BoxFit.scaleDown, child: move),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return InkWell(
      onTap: open,
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: TerminalColors.panel,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: TerminalColors.line),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(7, 7, 7, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      badge(m, size: 20),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          m.category == 'Indices' ? m.name : m.symbol,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: ink,
                            fontSize: 14,
                            height: 1.2,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  FittedBox(fit: BoxFit.scaleDown, child: price),
                  const SizedBox(height: 3),
                  FittedBox(fit: BoxFit.scaleDown, child: move),
                ],
              ),
            ),
            Expanded(
              child: RepaintBoundary(
                child: CustomPaint(
                  size: Size.infinite,
                  painter: _Spark(bars, color),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Spark extends CustomPainter {
  _Spark(this.bars, this.color);
  final List<Candle> bars;
  final Color color;
  @override
  void paint(Canvas c, Size s) {
    final a = bars.skip(max(0, bars.length - 32)).map((e) => e.close).toList();
    if (a.length < 2 || s.height < 15) return;
    final low = a.reduce(min), span = a.reduce(max) - low;
    final path = Path();
    late Offset p;
    for (final (i, value) in a.indexed) {
      p = Offset(
        (s.width - 8) * i / (a.length - 1),
        span == 0
            ? s.height / 2
            : 5 + (s.height - 14) * (1 - (value - low) / span),
      );
      if (i == 0) {
        path.moveTo(p.dx, p.dy);
      } else {
        path.lineTo(p.dx, p.dy);
      }
    }
    c.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    c.drawCircle(p, 3, Paint()..color = color);
    path
      ..lineTo(p.dx, s.height)
      ..lineTo(0, s.height)
      ..close();
    c.drawPath(
      path,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color.withValues(alpha: .38), color.withValues(alpha: 0)],
        ).createShader(Offset.zero & s),
    );
  }

  @override
  bool shouldRepaint(_Spark old) => bars != old.bars || color != old.color;
}
