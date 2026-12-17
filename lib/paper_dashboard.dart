import 'dart:convert';
import 'terminal_ui.dart';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'markets.dart';
import 'storage.dart';
import 'trading.dart';

const _background = TerminalColors.background;
const _surface = TerminalColors.panel;
const _line = TerminalColors.line;
const _blue = TerminalColors.blue;
const _gain = Color(0xff26c6ab);
const _loss = Color(0xffff626b);
const _ink = TerminalColors.ink;
const _muted = TerminalColors.muted;
const _caption = TextStyle(color: _muted, fontSize: 12);
const _heading = TextStyle(
  color: _ink,
  fontSize: 16,
  fontWeight: FontWeight.w600,
);
const _digits = TextStyle(
  fontFeatures: [FontFeature.tabularFigures()],
  fontWeight: FontWeight.w600,
  color: _ink,
);

Color _sign(num value) => value > 0
    ? _gain
    : value < 0
    ? _loss
    : _ink;

String _money(num value, {bool signed = false}) {
  final text = value
      .abs()
      .toStringAsFixed(2)
      .replaceAllMapped(RegExp(r'\d(?=(\d{3})+\.)'), (m) => '${m[0]},');
  final prefix = text == '0.00'
      ? ''
      : value < 0
      ? '-'
      : signed
      ? '+'
      : '';
  return '$prefix$text';
}

String _price(num value) =>
    value.toStringAsFixed(8).replaceFirst(RegExp(r'\.?0+$'), '');

String _time(num seconds) => DateTime.fromMillisecondsSinceEpoch(
  (seconds * 1000).round(),
  isUtc: true,
).toIso8601String().substring(0, 19).replaceFirst('T', ' ');

String _accountLabel(RowData row) {
  final source = row['marketSource'];
  final pair = source?['pair'];
  final sourceLabel = source?['label'];
  final provider = providerLabel('${row['dataProvider'] ?? ''}');
  return '${sourceLabel ?? provider} / ${row['timeframe']}'
      '${pair != null && pair != row['symbol'] ? ' / $pair' : ''}';
}

String _reason(RowData trade) => switch (trade['exitReason']) {
  'stop_loss' => 'Stop loss',
  'take_profit' => 'Take profit',
  'manual' => 'Manual',
  _ => trade['exitReason'] ?? 'Closed',
};

num _gross(RowData position, num mark) =>
    (mark - position['entryPrice']) *
    position['quantity'] *
    (position['side'] == 'short' ? -1 : 1);

class PaperDashboard extends StatefulWidget {
  const PaperDashboard({
    super.key,
    required this.book,
    required this.onTrade,
    required this.onOpenChart,
  });
  final TradingBook book;
  final VoidCallback onTrade;
  final void Function(RowData account) onOpenChart;

  @override
  State<PaperDashboard> createState() => _PaperDashboardState();
}

class _PaperDashboardState extends State<PaperDashboard> {
  String? _id;

  Future<void> _select(BuildContext context, RowData selected) async {
    final accounts = widget.book.paper.toList();
    final id = await showTerminalSheet<String>(
      context: context,
      showDragHandle: true,
      backgroundColor: _surface,
      builder: (ctx) => SafeArea(
        child: ListView.builder(
          shrinkWrap: true,
          itemCount: accounts.length + 1,
          itemBuilder: (_, index) {
            if (index == 0) {
              return const ListTile(
                title: Text('Paper accounts', style: _heading),
                subtitle: Text(
                  'Each market and timeframe has its own balance.',
                  style: _caption,
                ),
              );
            }
            final row = accounts[index - 1];
            return ListTile(
              selected: row == selected,
              selectedColor: Colors.white,
              selectedTileColor: _blue.withValues(alpha: .18),
              leading: Icon(
                row == selected ? Icons.check_circle : Icons.circle_outlined,
                color: row == selected ? _blue : _muted,
                size: 20,
              ),
              title: Text(row['symbol'], style: _digits),
              subtitle: Text(_accountLabel(row), style: _caption),
              trailing: Text(_money(row['equity']), style: _digits),
              onTap: () => Navigator.pop(ctx, row['id']),
            );
          },
        ),
      ),
    );
    if (id != null && mounted) setState(() => _id = id);
  }

  Future<void> _export(BuildContext context, RowData account) async {
    var includeNotes = false;
    final save = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        backgroundColor: _surface,
        title: const Text('Export account CSV'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${account['symbol']} / ${_accountLabel(account)}',
              style: _digits,
            ),
            const SizedBox(height: 8),
            const Text(
              'Includes all trades, open positions, equity and summaries. History filters do not apply.',
            ),
            StatefulBuilder(
              builder: (_, update) => CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Include notes'),
                value: includeNotes,
                onChanged: (v) => update(() => includeNotes = v!),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Save CSV'),
          ),
        ],
      ),
    );
    if (save != true || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final csv = serializeManualSessionCsv(
        account,
        includeNotes: includeNotes,
      );
      final saved = await saveDocument(
        'paper-${DateTime.now().millisecondsSinceEpoch}.csv',
        utf8.encode('\uFEFF$csv'),
      );
      if (!saved) return;
    } catch (error) {
      if (context.mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text('CSV export failed: $error')),
        );
      }
      return;
    }
    if (context.mounted) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Account CSV saved')),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: Theme.of(
      context,
    ).copyWith(scaffoldBackgroundColor: _background, dividerColor: _line),
    child: ListenableBuilder(
      listenable: widget.book,
      builder: (context, _) {
        final accounts = widget.book.paper;
        final account =
            accounts.where((a) => a['id'] == _id).firstOrNull ??
            accounts.firstOrNull;
        return Scaffold(
          appBar: AppBar(
            backgroundColor: _background,
            surfaceTintColor: Colors.transparent,
            titleSpacing: 0,
            centerTitle: false,
            title: const FittedBox(
              fit: BoxFit.scaleDown,
              child: Text('Paper trading', style: _heading),
            ),
            actions: [
              if (account != null)
                IconButton(
                  tooltip: 'Export CSV',
                  icon: const Icon(Icons.file_download_outlined, size: 21),
                  onPressed: () => _export(context, account),
                ),
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: Tooltip(
                  message: 'Trade on current chart',
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(6),
                      ),
                    ),
                    onPressed: () {
                      Navigator.pop(context);
                      widget.onTrade();
                    },
                    child: const Text('Trade'),
                  ),
                ),
              ),
            ],
          ),
          body: SafeArea(
            top: false,
            child: account == null
                ? const Center(
                    child: SingleChildScrollView(
                      padding: EdgeInsets.all(28),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.account_balance_wallet_outlined,
                            color: _blue,
                            size: 44,
                          ),
                          SizedBox(height: 18),
                          Text('No paper accounts yet', style: _heading),
                          SizedBox(height: 8),
                          Text(
                            'Use Trade to place a simulated order on your current chart. Each symbol, provider and timeframe has a separate balance.',
                            textAlign: TextAlign.center,
                            style: _caption,
                          ),
                        ],
                      ),
                    ),
                  )
                : Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1200),
                      child: Column(
                        children: [
                          Material(
                            color: _surface,
                            child: Row(
                              children: [
                                Expanded(
                                  child: Tooltip(
                                    message: 'Switch account',
                                    child: InkWell(
                                      onTap: () => _select(context, account),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 16,
                                          vertical: 9,
                                        ),
                                        child: Row(
                                          children: [
                                            const Icon(
                                              Icons
                                                  .account_balance_wallet_outlined,
                                              size: 21,
                                              color: _muted,
                                            ),
                                            const SizedBox(width: 12),
                                            Flexible(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    account['symbol'],
                                                    style: _heading,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                                  Text(
                                                    _accountLabel(account),
                                                    style: _caption,
                                                    maxLines: 2,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                                ],
                                              ),
                                            ),
                                            const Icon(
                                              Icons.keyboard_arrow_down,
                                              color: _muted,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Open chart',
                                  icon: const Icon(
                                    Icons.candlestick_chart_outlined,
                                  ),
                                  onPressed: () {
                                    Navigator.pop(context);
                                    widget.onOpenChart(account);
                                  },
                                ),
                                const SizedBox(width: 4),
                              ],
                            ),
                          ),
                          Expanded(
                            child: _Ledger(
                              key: ValueKey(account['id']),
                              account: account,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
          ),
        );
      },
    ),
  );
}

class _Ledger extends StatefulWidget {
  const _Ledger({super.key, required this.account});
  final RowData account;

  @override
  State<_Ledger> createState() => _LedgerState();
}

class _LedgerState extends State<_Ledger> {
  String _filter = 'All';
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _details(RowData t) {
    final fields = {
      'Side': '${t['side']}'.toUpperCase(),
      'Quantity': _price(t['quantity']),
      'Entry price': _price(t['entryPrice']),
      'Exit price': _price(t['exitPrice']),
      'Opened (UTC)': _time(t['entryTime']),
      'Closed (UTC)': _time(t['exitTime']),
      'Duration': Duration(
        seconds: t['durationSeconds'],
      ).toString().split('.').first,
      'Reason': _reason(t),
      'Gross P&L': _money(t['grossPnl'], signed: true),
      'Commission': _money(t['commission'] ?? 0),
      'Net P&L': _money(t['netPnl'], signed: true),
    };
    showTerminalSheet<void>(
      context: context,
      backgroundColor: _surface,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${widget.account['symbol']} / Trade details',
                      style: _heading,
                    ),
                  ),
                  const CloseButton(),
                ],
              ),
              for (final field in fields.entries)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(
                    children: [
                      Expanded(child: Text(field.key, style: _caption)),
                      Flexible(
                        flex: 2,
                        child: Text(
                          field.value,
                          textAlign: TextAlign.end,
                          style: _digits,
                        ),
                      ),
                    ],
                  ),
                ),
              const Divider(height: 28, color: _line),
              const Text('Note', style: _caption),
              const SizedBox(height: 6),
              SelectableText(t['note'] ?? 'No note'),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.account;
    final positions = (a['openPositions'] as List).cast<RowData>();
    final trades = (a['trades'] as List).cast<RowData>();
    final query = _search.text.trim().toLowerCase();
    final visible = trades.reversed.where((t) {
      if (_filter == 'Wins' && t['netPnl'] <= 0 ||
          _filter == 'Losses' && t['netPnl'] >= 0) {
        return false;
      }
      return query.isEmpty ||
          '${t['side']} ${_reason(t)} ${t['note'] ?? ''} ${_time(t['exitTime'])}'
              .toLowerCase()
              .contains(query);
    }).toList();
    return CustomScrollView(
      key: const ValueKey('paper-ledger'),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.all(12),
          sliver: SliverList.list(
            children: [
              _Summary(a, positions, trades),
              _title('Open positions', positions.length),
              if (positions.isEmpty) const _Empty('No open positions'),
              for (final p in positions) _position(p, a['lastMarketPrice']),
              _title('Trade history', trades.length),
              if (trades.isEmpty)
                const _Empty('Closed trades will appear here.')
              else ...[
                TextField(
                  controller: _search,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: 'Search side, reason, date or note',
                    hintStyle: _caption,
                    isDense: true,
                    filled: true,
                    fillColor: _surface,
                    prefixIcon: const Icon(Icons.search, size: 20),
                    suffixIcon: query.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Clear search',
                            icon: const Icon(Icons.close),
                            onPressed: () => setState(_search.clear),
                          ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(7),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final name in ['All', 'Wins', 'Losses'])
                      ChoiceChip(
                        label: Text(name),
                        showCheckmark: false,
                        selectedColor: _blue,
                        backgroundColor: _surface,
                        side: BorderSide.none,
                        selected: _filter == name,
                        onSelected: (_) => setState(() => _filter = name),
                      ),
                  ],
                ),
                if (visible.isEmpty) const _Empty('No matching trades'),
              ],
            ],
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
          sliver: SliverList.builder(
            itemCount: visible.length,
            itemBuilder: (_, i) {
              final t = visible[i];
              return Material(
                color: _surface,
                child: InkWell(
                  onTap: () => _details(t),
                  child: Container(
                    decoration: const BoxDecoration(
                      border: Border(bottom: BorderSide(color: _line)),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 11,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(child: _side(t)),
                            if (t['note'] != null)
                              const Padding(
                                padding: EdgeInsets.only(right: 8),
                                child: Icon(
                                  Icons.notes,
                                  size: 16,
                                  color: _muted,
                                ),
                              ),
                            Flexible(child: _amount(t['netPnl'])),
                            const Icon(
                              Icons.chevron_right,
                              color: _muted,
                              size: 18,
                            ),
                          ],
                        ),
                        const SizedBox(height: 5),
                        Wrap(
                          spacing: 10,
                          children: [
                            Text(_reason(t), style: _caption),
                            Text(
                              '${_time(t['exitTime'])} UTC',
                              style: _caption,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _title(String title, int count) => Padding(
    padding: const EdgeInsets.fromLTRB(2, 18, 2, 10),
    child: Row(
      children: [
        Flexible(child: Text(title, style: _heading)),
        const SizedBox(width: 8),
        Text('$count', style: _caption),
      ],
    ),
  );

  Widget _side(RowData p) => Text(
    '${p['side'].toString().toUpperCase()}  ${_price(p['quantity'])}',
    style: _digits.copyWith(color: p['side'] == 'long' ? _gain : _loss),
  );

  Widget _amount(num value) => FittedBox(
    fit: BoxFit.scaleDown,
    child: Text(
      _money(value, signed: true),
      style: _digits.copyWith(color: _sign(value)),
    ),
  );

  Widget _position(RowData p, num mark) => Container(
    margin: const EdgeInsets.only(bottom: 4),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: _surface,
      borderRadius: BorderRadius.circular(8),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: _side(p)),
            Flexible(child: _amount(_gross(p, mark))),
          ],
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 14,
          runSpacing: 5,
          children: [
            Text('Entry ${_price(p['entryPrice'])}', style: _caption),
            Text('Mark ${_price(mark)}', style: _caption),
            Text(
              p['stopLossPrice'] == null
                  ? 'No stop'
                  : 'SL ${_price(p['stopLossPrice'])}',
              style: _caption.copyWith(color: _loss),
            ),
            Text(
              p['takeProfitPrice'] == null
                  ? 'No target'
                  : 'TP ${_price(p['takeProfitPrice'])}',
              style: _caption.copyWith(
                color: p['takeProfitPrice'] == null ? _muted : _gain,
              ),
            ),
          ],
        ),
        if (p['note'] != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(p['note'], style: _caption),
          ),
      ],
    ),
  );
}

class _Empty extends StatelessWidget {
  const _Empty(this.message);
  final String message;
  @override
  Widget build(BuildContext context) => Container(
    alignment: Alignment.center,
    padding: const EdgeInsets.all(18),
    color: _surface,
    child: Text(message, style: _caption),
  );
}

class _Summary extends StatefulWidget {
  const _Summary(this.account, this.positions, this.trades);
  final RowData account;
  final List<RowData> positions, trades;
  @override
  State<_Summary> createState() => _SummaryState();
}

class _SummaryState extends State<_Summary> {
  int? cursor;
  @override
  Widget build(BuildContext context) {
    final a = widget.account,
        positions = widget.positions,
        trades = widget.trades;
    final curve = (a['equityCurve'] as List).cast<RowData>();
    final equity = a['equity'] as num, mark = a['lastMarketPrice'] as num;
    final realised = (a['balance'] as num) - a['initialBalance'];
    final open = positions.fold<num>(0, (sum, p) => sum + _gross(p, mark));
    final exposure = positions.fold<num>(
      0,
      (sum, p) => sum + p['quantity'] * mark,
    );
    final paid = trades.fold<num>(0, (sum, t) => sum + (t['commission'] ?? 0));
    final wins = trades.where((t) => t['netPnl'] > 0).length;
    final positive = trades.fold<num>(
      0,
      (sum, t) => sum + math.max<num>(0, t['netPnl']),
    );
    final negative = positive - realised;
    final net = equity - a['initialBalance'];
    final peak = curve.fold<num>(
      a['initialBalance'],
      (v, row) => math.max<num>(v, row['equity']),
    );
    final metrics = [
      ('Balance', _money(a['balance']), _ink),
      ('Closed net', _money(realised, signed: true), _sign(realised)),
      ('Open gross', _money(open, signed: true), _sign(open)),
      ('Max drawdown', _money(a['maxDrawdown']), _ink),
      (
        'Win rate',
        trades.isEmpty
            ? '--'
            : '${(wins * 100 / trades.length).toStringAsFixed(1)}%',
        _ink,
      ),
      (
        'Profit factor',
        negative > .000001
            ? (positive / negative).toStringAsFixed(2)
            : positive > 0
            ? '--'
            : '--',
        _ink,
      ),
      ('Closed fees', _money(paid), _ink),
      ('Open fees', _money(a['balance'] + open - equity), _ink),
      ('Exposure', _money(exposure), _ink),
    ];
    final index = cursor == null
        ? curve.length - 1
        : cursor!.clamp(0, math.max(0, curve.length - 1)).toInt();
    return Container(
      decoration: BoxDecoration(
        color: _surface,
        border: Border.all(color: _line),
        borderRadius: BorderRadius.circular(12),
      ),
      padding: const EdgeInsets.all(14),
      child: LayoutBuilder(
        builder: (_, c) {
          final columns = c.maxWidth >= 900
              ? 9
              : c.maxWidth >= 560
              ? 5
              : c.maxWidth < 280
              ? 2
              : 3;
          void select(double dx) => setState(
            () => cursor = ((curve.length - 1) * (dx / c.maxWidth).clamp(0, 1))
                .round(),
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Account equity', style: _caption),
              Row(
                children: [
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        _money(equity),
                        style: _digits.copyWith(fontSize: 25),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        'Net ${_money(net, signed: true)}',
                        style: _digits.copyWith(color: _sign(net)),
                      ),
                    ),
                  ),
                ],
              ),
              if (curve.isNotEmpty) ...[
                GestureDetector(
                  key: const ValueKey('paper-equity-plot'),
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (d) => select(d.localPosition.dx),
                  onHorizontalDragUpdate: (d) => select(d.localPosition.dx),
                  onTapUp: (e) => select(e.localPosition.dx),
                  child: RepaintBoundary(
                    child: CustomPaint(
                      size: Size(c.maxWidth, 80),
                      painter: _Curve(
                        [
                          for (final point in curve)
                            (point['equity'] as num).toDouble(),
                        ],
                        index,
                        net >= 0 ? _gain : _loss,
                      ),
                    ),
                  ),
                ),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    '${_time(curve[index]['time'])} UTC   ${_money(curve[index]['equity'])}',
                    style: _caption,
                  ),
                ),
              ],
              Text(
                'Drawdown from saved peak  ${_money(peak - equity)}',
                style: _caption,
              ),
              const Divider(height: 22, color: _line),
              Wrap(
                runSpacing: 12,
                children: [
                  for (final (label, value, color) in metrics)
                    SizedBox(
                      width: c.maxWidth / columns,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(label, style: _caption),
                          ),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              value,
                              style: _digits.copyWith(color: color),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Curve extends CustomPainter {
  _Curve(this.points, this.index, this.color);
  final List<double> points;
  final int index;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final lo = points.reduce(math.min), hi = points.reduce(math.max);
    Offset at(int i) => Offset(
      points.length == 1 ? size.width : size.width * i / (points.length - 1),
      hi == lo
          ? size.height / 2
          : 10 + (size.height - 20) * (hi - points[i]) / (hi - lo),
    );
    final line = Path()..moveTo(0, at(0).dy);
    for (var i = 0; i < points.length; i++) {
      line.lineTo(at(i).dx, at(i).dy);
    }
    canvas.drawPath(
      Path.from(line)
        ..lineTo(size.width, size.height)
        ..lineTo(0, size.height)
        ..close(),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color.withValues(alpha: .3), color.withValues(alpha: 0)],
        ).createShader(Offset.zero & size),
    );
    canvas.drawPath(
      line,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = color,
    );
    final pt = at(index);
    canvas.drawLine(
      Offset(pt.dx, 0),
      Offset(pt.dx, size.height),
      Paint()..color = Colors.white30,
    );
    canvas.drawCircle(pt, 4, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_Curve oldDelegate) => true;
}
