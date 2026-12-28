part of 'main.dart';

typedef _Action = (String, IconData, VoidCallback?);

extension _ChartActions on _TerminalState {
  Future<void> _actionSheet(
    String title,
    List<_Action> actions, {
    String? subtitle,
  }) async {
    play?.cancel();
    final selected = await showTerminalSheet<int>(
      context: context,
      sheetAnimationStyle: _sheetMotion,
      showDragHandle: false,
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 8, 12),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: Theme.of(ctx).textTheme.titleMedium),
                      if (subtitle != null)
                        Text(
                          subtitle,
                          style: const TextStyle(
                            color: TerminalColors.muted,
                            fontSize: 12,
                          ),
                        ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Close actions',
                  onPressed: () => Navigator.pop(ctx),
                  icon: const Icon(Icons.close, size: 20),
                ),
              ],
            ),
          ),
          const Divider(),
          Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(vertical: 8),
              itemCount: actions.length,
              itemBuilder: (_, i) {
                final action = actions[i];
                final destructive =
                    action.$2 == Icons.delete_outline ||
                    action.$2 == Icons.delete;
                return ListTile(
                  enabled: action.$3 != null,
                  minTileHeight: 48,
                  leading: Icon(
                    action.$2,
                    size: 21,
                    color: destructive ? Theme.of(ctx).colorScheme.error : null,
                  ),
                  title: Text(action.$1),
                  onTap: action.$3 == null ? null : () => Navigator.pop(ctx, i),
                );
              },
            ),
          ),
        ],
      ),
    );
    if (mounted && selected != null) actions[selected].$3?.call();
  }

  List<_Action> _priceActions(_Pane pane, Candle bar, double price) {
    final symbol = pane.m.symbol,
        level = price.toStringAsFixed(pane.m.decimals);
    final latest = visible(pane).last.close;
    final buy = price < latest ? 'limit' : 'stop';
    final sell = price > latest ? 'limit' : 'stop';
    final enabled =
        !book.reviewing &&
        (pane.error == null || !replay && pane.bars.isNotEmpty) &&
        (!pane.offline || replay) &&
        price > 0;
    return [
      (
        'Buy 1 $symbol @ $level $buy',
        Icons.keyboard_double_arrow_up,
        enabled ? () => _priceOrder(pane, price, 'long', buy) : null,
      ),
      (
        'Sell 1 $symbol @ $level $sell',
        Icons.keyboard_double_arrow_down,
        enabled ? () => _priceOrder(pane, price, 'short', sell) : null,
      ),
      (
        'Add order on $symbol at $level…',
        Icons.add_chart,
        enabled ? () => _priceOrder(pane, price, 'long', buy) : null,
      ),
      (
        'Add one-time alert on $symbol at $level',
        Icons.add_alert_outlined,
        enabled
            ? () async {
                try {
                  final generation = cloudClient.sessionGeneration;
                  final reset = cloudClient.resetGeneration;
                  final id = book.schedule(
                    pane.m,
                    pane.frame,
                    visible(pane).last,
                    replay: replay,
                    kind: 'alert',
                    price: price,
                  );
                  Map<String, dynamic>? cloudAlert;
                  if (!replay &&
                      cloudClient.signedIn &&
                      pane.m.provider == 'Dukascopy') {
                    try {
                      cloudAlert = await cloudClient.createAlert(
                        instrument: pane.m.key,
                        position: price >= visible(pane).last.close
                            ? 'above'
                            : 'below',
                        price: price,
                        symbol: pane.m.symbol,
                        note: 'Chart alert ${pane.m.symbol} ${pane.frame}',
                      );
                    } catch (error) {
                      message(
                        'Local alert added; cloud registration failed: $error',
                      );
                    }
                  }
                  if (!mounted || generation != cloudClient.sessionGeneration ||
                      reset != cloudClient.resetGeneration || !panes.contains(pane)) {
                    return;
                  }
                  if (cloudAlert?['id'] is String) {
                    book.linkCloudAlert(id, cloudAlert!['id'] as String);
                  }
                  change(() {
                    pane.hideDrawings = false;
                    pane.replaceDrawings([
                      ...pane.drawings,
                      ChartDrawing(
                        'hline',
                        [ChartPoint(bar.time, price)],
                        style: 'dotted',
                        original: {
                          'alert': true,
                          'alertId': id,
                          if (cloudAlert?['id'] is String)
                            'cloudAlertId': cloudAlert!['id'],
                        },
                      ),
                    ]);
                  });
                } catch (e) {
                  message('$e');
                }
              }
            : null,
      ),
      (
        'Copy price',
        Icons.content_copy,
        () async {
          await Clipboard.setData(ClipboardData(text: level));
          message('Copied $level');
        },
      ),
      (
        'Draw horizontal line at $level',
        Icons.horizontal_rule,
        pane.locked
            ? null
            : () {
                pane.hideDrawings = false;
                commitDrawing(
                  pane,
                  ChartDrawing('hline', [ChartPoint(bar.time, price)]),
                  allowContext: true,
                );
              },
      ),
      (
        'Orders and alerts',
        Icons.receipt_long_outlined,
        () => _managePriceActions(pane),
      ),
    ];
  }

  Future<void> priceMenu(_Pane pane, Candle bar, double price) async {
    if (pane != p || choosing || !price.isFinite) return;
    await _actionSheet(
      '${pane.m.symbol}  ${price.toStringAsFixed(pane.m.decimals)}',
      _priceActions(pane, bar, price),
      subtitle: replay
          ? 'Backtest orders'
          : 'Paper orders · alerts monitored while app is active',
    );
  }

  Future<void> _priceOrder(
    _Pane pane,
    double selected,
    String side,
    String kind,
  ) async {
    final size = TextEditingController(text: '1');
    final price = TextEditingController(
      text: selected.toStringAsFixed(pane.m.decimals),
    );
    final form = GlobalKey<FormState>();
    final wasReplay = replay, session = book.activeReplayId;
    final quote = _tradeQuote(pane, limitRequest: true);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          scrollable: true,
          title: Text(
            '${wasReplay ? 'Backtest' : 'Paper'} order · ${pane.m.symbol}',
          ),
          content: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: side,
                  items: const [
                    DropdownMenuItem(value: 'long', child: Text('Buy')),
                    DropdownMenuItem(value: 'short', child: Text('Sell')),
                  ],
                  onChanged: (value) => update(() => side = value!),
                ),
                if (!wasReplay)
                  DropdownButtonFormField<String>(
                    initialValue: kind,
                    items: const [
                      DropdownMenuItem(value: 'limit', child: Text('Limit')),
                      DropdownMenuItem(value: 'stop', child: Text('Stop')),
                    ],
                    onChanged: (value) => update(() => kind = value!),
                  ),
                TextFormField(
                  controller: size,
                  decoration: const InputDecoration(labelText: 'Quantity'),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  validator: (text) {
                    final n = double.tryParse(text ?? '');
                    return n != null && n.isFinite && n > 0
                        ? null
                        : 'Enter a positive quantity';
                  },
                ),
                TextFormField(
                  controller: price,
                  decoration: const InputDecoration(labelText: 'Order price'),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  validator: (text) {
                    final n = double.tryParse(text ?? '');
                    return n != null && n.isFinite && n > 0
                        ? null
                        : 'Enter a positive price';
                  },
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    wasReplay
                        ? 'Limit or stop is determined from the current bid.'
                        : kind == 'limit'
                        ? 'Fills at the limit price when reached. Placing takes trading control on this device.'
                        : 'Stops may fill beyond the stop price.',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                if (form.currentState!.validate()) Navigator.pop(ctx, true);
              },
              child: const Text('Place order'),
            ),
          ],
        ),
      ),
    );
    final quantity = double.tryParse(size.text),
        level = double.tryParse(price.text);
    // The closing route still owns its fields during the reverse transition.
    Future<void>.delayed(const Duration(milliseconds: 400), () {
      size.dispose();
      price.dispose();
    });
    if (confirmed != true ||
        !mounted ||
        pane != p ||
        replay != wasReplay ||
        session != book.activeReplayId ||
        level == null ||
        quantity == null) {
      return;
    }
    try {
      final current = quote();
      if (current == null) {
        throw StateError('No valid chart quote. Reopen the order.');
      }
      if (replay) {
        kind = (side == 'long') == (level < current.close) ? 'limit' : 'stop';
      } else {
        final sync = _paperSync;
        if (kind == 'limit') {
          final request = paperLimitRequest(
            pane.m,
            pane.frame,
            current,
            side: side,
            price: level,
            quantity: quantity,
          );
          if (sync != null) {
            await sync.placeLimit(pane.m, request);
          } else {
            book.applyPaperLimit(pane.m, request, const []);
            _refreshTrades();
          }
          return;
        }
        book.requirePaperAccess();
        book.mark(pane.m, pane.frame, current, replay: false);
      }
      book.schedule(
        pane.m,
        pane.frame,
        current,
        replay: replay,
        kind: kind,
        side: side,
        price: level,
        quantity: quantity,
      );
      message(
        '${replay ? 'Backtest' : 'Paper'} $kind order added at ${level.toStringAsFixed(pane.m.decimals)}',
      );
      _refresh();
    } catch (e) {
      message(tradeError(e));
    }
  }

  List<RowData> _paperLimits(_Pane pane) => replay || pane.offline
      ? const []
      : _paperSync?.limits(pane.m, pane.frame) ??
            book
                .priceActions(pane.m, pane.frame, false)
                .where(
                  (action) =>
                      action['kind'] == 'limit' &&
                      action['status'] == 'pending',
                )
                .toList();

  Future<void> _cancelLimit(_Pane pane, String id) async {
    if (replay ||
        pane.offline ||
        !_paperLimits(pane).any((row) => row['id'] == id)) {
      return;
    }
    await _cancelPaperLimit(pane.m, pane.frame, id);
  }

  Future<void> _cancelPaperLimit(Instrument market, String frame, String id) async {
    try {
      final sync = _paperSync;
      if (sync != null) {
        await sync.cancelLimit(market, frame, id);
      } else {
        book.cancelAction(market, frame, false, id);
        _refreshTrades();
      }
    } catch (error) {
      if (mounted) message(tradeError(error));
    }
  }

  Future<void> _managePriceActions(_Pane pane) async {
    final limits = _paperLimits(pane);
    final actions = [
      for (final action in book.priceActions(pane.m, pane.frame, replay))
        if (!limits.any((limit) => limit['id'] == action['id'])) action,
      ...limits,
    ];
    if (actions.isEmpty) {
      message('No orders or alerts on this chart.');
      return;
    }
    await _actionSheet('Orders and alerts · ${pane.m.symbol}', [
      for (final action in actions.reversed)
        (
          '${action['kind']} @ ${action['price']} · ${action['progress'] ?? action['status']}${action['status'] == 'pending' && action['cancel'] != true ? ' · Cancel' : ''}',
          action['kind'] == 'alert'
              ? Icons.notifications_outlined
              : Icons.receipt_long_outlined,
          action['status'] == 'pending' &&
                  action['cancel'] != true &&
                  !book.reviewing
              ? () {
                  if (!replay && action['kind'] == 'limit') {
                    unawaited(_cancelLimit(pane, action['id']));
                    return;
                  }
                  if (!replay &&
                      action['kind'] != 'alert' &&
                      !book.canExecutePaper) {
                    message('Paper trading is read only.');
                    return;
                  }
                  book.cancelAction(pane.m, pane.frame, replay, action['id']);
                  final drawing = pane.drawings
                      .where((d) => d.original?['alertId'] == action['id'])
                      .firstOrNull;
                  final cloudId = drawing?.original?['cloudAlertId'];
                  if (cloudId is String && cloudClient.signedIn) {
                    unawaited(
                      cloudClient.deleteAlert(cloudId).catchError((
                        Object error,
                      ) {
                        message(
                          'Local alert cancelled; cloud cancellation failed: $error',
                        );
                      }),
                    );
                  }
                  change(
                    () => pane.replaceDrawings([
                      for (final d in pane.drawings)
                        if (d.original?['alertId'] != action['id']) d,
                    ]),
                  );
                  message('Cancelled');
                }
              : null,
        ),
    ]);
  }

  Future<void> chartMenu(
    _Pane pane,
    Candle bar,
    double price,
    ChartDrawing? hit,
  ) async {
    if (pane != p || choosing || !price.isFinite) return;
    final latest = visible(pane).last.close.toStringAsFixed(pane.m.decimals);
    final level = price.toStringAsFixed(pane.m.decimals);
    final time = DateTime.fromMillisecondsSinceEpoch(
      bar.time * 1000,
      isUtc: true,
    );
    Future<void> copy(String value) async {
      await Clipboard.setData(ClipboardData(text: value));
      message('Copied $value');
    }

    HapticFeedback.selectionClick();
    await _actionSheet('${pane.m.symbol}  $level', [
      ..._priceActions(pane, bar, price),
      ('Copy current price', Icons.copy_outlined, () => copy(latest)),
      ('Copy price at cursor', Icons.content_copy, () => copy(level)),
      if (hit != null) ..._drawingActions(pane, hit),
      (
        'Start backtest here',
        Icons.replay,
        replay || pane.error != null
            ? null
            : () {
                // Older bars may have arrived while the menu was open.
                final index = pane.bars.indexWhere((b) => b.time == bar.time);
                if (index >= 0 && pane == p && !replay) startReplay(index);
              },
      ),
      (
        'Add horizontal line',
        Icons.horizontal_rule,
        pane.locked
            ? null
            : () {
                pane.hideDrawings = false;
                commitDrawing(
                  pane,
                  ChartDrawing('hline', [ChartPoint(bar.time, price)]),
                  allowContext: true,
                );
              },
      ),
      if (hit == null)
        (
          'Remove selected drawing',
          Icons.delete_outline,
          pane.locked || pane.drawings.isEmpty
              ? null
              : () => objectTree(remove: true),
        ),
      (
        'Clear drawings',
        Icons.delete_sweep_outlined,
        pane.locked || !pane.drawings.any((d) => !d.locked)
            ? null
            : () => change(
                () => pane.replaceDrawings(
                  pane.drawings.where((d) => d.locked).toList(),
                ),
              ),
      ),
      (
        pane.hideDrawings ? 'Show drawings' : 'Hide drawings',
        Icons.visibility_outlined,
        () => change(() => pane.hideDrawings = !pane.hideDrawings),
      ),
      ('Reset chart view', Icons.settings_backup_restore, resetChart),
      ('Object tree', Icons.layers_outlined, objectTree),
      ('Chart settings', Icons.settings_outlined, chartSettings),
      ('Indicators', Icons.functions, indicators),
      ('Pine Editor', Icons.code, editor),
    ], subtitle: '${time.toString().substring(0, 19)} UTC   /   Last $latest');
  }

  void resetChart() => change(() {
    p.view.reset();
    p.autoScale = true;
    p.crosshair = false;
  });

  List<_Action> _drawingActions(_Pane pane, ChartDrawing d) {
    final editable = !pane.locked && !d.locked;
    final alertId = d.original?['alertId'];
    bool cancelLinkedAlert() {
      if (alertId is! String) return true;
      try {
        book.cancelAction(pane.m, pane.frame, replay, alertId);
        return true;
      } catch (e) {
        message('$e');
        return false;
      }
    }

    void update(void Function(List<ChartDrawing> next, int index) edit) {
      final index = pane.drawings.indexOf(d);
      if (index < 0 || !editable) return;
      final next = [...pane.drawings];
      edit(next, index);
      change(() => pane.replaceDrawings(next));
    }

    return [
      (
        'Settings & coordinates',
        Icons.tune,
        pane.locked ? null : () => editDrawing(pane, d),
      ),
      (
        'Clone drawing',
        Icons.copy_all,
        !editable || alertId is String
            ? null
            : () {
                final bars = visible(pane);
                final step = bars.length < 2
                    ? 1
                    : bars.last.time - bars[bars.length - 2].time;
                final clone = d
                    .withPoints([
                      for (final a in d.points)
                        ChartPoint(a.time + 2 * step, a.price * 1.004),
                    ])
                    .ownedBy(
                      replay ? book.activeReplayId : null,
                      metadata: {
                        ...?d.original,
                        'id': 'draw-${DateTime.now().microsecondsSinceEpoch}',
                      },
                    );
                update((next, i) => next.add(clone));
              },
      ),
      (
        'Bring to front',
        Icons.flip_to_front,
        !editable
            ? null
            : () => update((next, i) => next.add(next.removeAt(i))),
      ),
      (
        'Send to back',
        Icons.flip_to_back,
        !editable
            ? null
            : () => update((next, i) => next.insert(0, next.removeAt(i))),
      ),
      (
        'Reverse direction',
        Icons.swap_horiz,
        !editable || d.points.length < 2
            ? null
            : () => update((next, i) {
                if (d.tool == 'fib' || d.tool == 'fib_ext') {
                  next[i] = d.ownedBy(
                    d.sessionId,
                    metadata: {
                      ...?d.original,
                      'reverseFib': d.original?['reverseFib'] != true,
                    },
                  );
                } else {
                  next[i] = d.withPoints(d.points.reversed.toList());
                }
              }),
      ),
      (
        'Remove selected drawing',
        Icons.delete_outline,
        !editable
            ? null
            : () {
                if (!cancelLinkedAlert()) return;
                update((next, i) => next.removeAt(i));
              },
      ),
    ];
  }

  Future<void> objectTree({bool remove = false}) async {
    final pane = p;
    final entries = <_Action>[];
    for (final d in pane.drawings.reversed) {
      final name =
          drawingToolCatalog.where((t) => t.id == d.tool).firstOrNull?.name ??
          d.tool;
      final label =
          '$name  /  ${d.points.first.price.toStringAsFixed(pane.m.decimals)}';
      final actions = _drawingActions(pane, d);
      entries.add((
        label,
        d.locked ? Icons.lock_outline : _drawingIcon(d.tool),
        remove ? actions.last.$3 : () => _actionSheet(label, actions),
      ));
    }
    if (!remove) {
      for (final study in indicatorCatalog.where(
        (s) => pane.activeIndicators.contains(s.id),
      )) {
        entries.add((
          'Remove ${study.name}',
          Icons.functions,
          () => change(() {
            pane.activeIndicators.remove(study.id);
            _indicators(pane);
          }),
        ));
      }
      if (pane.pine) entries.add(('Edit Pine indicator', Icons.code, editor));
    }
    await _actionSheet(
      remove ? 'Select drawing to remove' : 'Object tree',
      entries,
      subtitle: entries.isEmpty
          ? 'No drawings or indicators on this chart'
          : pane.m.symbol,
    );
  }

  Future<void> chartSettings() => _actionSheet('Chart settings', [
    ('Timezone / ${p.timezone}', Icons.schedule, chartTimezone),
    ('Chart type / ${p.style}', Icons.candlestick_chart_outlined, chartType),
    (
      p.monochrome ? 'Use color candles' : 'Use monochrome candles',
      Icons.palette_outlined,
      () => change(() => p.monochrome = !p.monochrome),
    ),
    ('Scale / ${p.scaleMode.name}', Icons.straighten, scaleMode),
    (
      p.autoScale ? 'Turn off auto scale' : 'Auto scale',
      Icons.height,
      () => change(() => p.autoScale = !p.autoScale),
    ),
    (
      p.grid ? 'Hide grid' : 'Show grid',
      Icons.grid_4x4,
      () => change(() => p.grid = !p.grid),
    ),
    (
      p.crosshair ? 'Turn off crosshair' : 'Crosshair',
      Icons.gps_fixed,
      toggleCrosshair,
    ),
    ('Date range', Icons.date_range_outlined, dateRange),
    ('Go to date', Icons.calendar_today_outlined, goToDate),
    ('Reset chart view', Icons.settings_backup_restore, resetChart),
  ]);

  Future<void> chartTimezone() async {
    final pane = p;
    final zones = chartTimezones;
    var query = '';
    final selected = await showTerminalSheet<String>(
      context: context,
      sheetAnimationStyle: _sheetMotion,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) {
          final filtered = zones
              .where(
                (zone) =>
                    chartTimezoneLabel(zone).toLowerCase().contains(query),
              )
              .toList();
          return SizedBox(
            height: MediaQuery.sizeOf(ctx).height * .72,
            child: Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.viewInsetsOf(ctx).bottom,
              ),
              child: Column(
                children: [
                  const ListTile(title: Text('Chart timezone')),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: TextField(
                      decoration: const InputDecoration(
                        hintText: 'Search timezone',
                        prefixIcon: Icon(Icons.search),
                      ),
                      onChanged: (value) =>
                          update(() => query = value.toLowerCase().trim()),
                    ),
                  ),
                  Expanded(
                    child: ListView.builder(
                      itemCount: filtered.length,
                      itemBuilder: (_, i) => ListTile(
                        title: Text(chartTimezoneLabel(filtered[i])),
                        trailing: filtered[i] == pane.timezone
                            ? const Icon(Icons.check, color: accent)
                            : null,
                        onTap: () => Navigator.pop(ctx, filtered[i]),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (mounted && selected != null && panes.contains(pane)) {
      change(() => pane.timezone = selected);
    }
  }

  Future<void> dateRange() async {
    final value = await options('Date range', [
      '1D',
      '5D',
      '1M',
      '3M',
      '6M',
      'YTD',
      '1Y',
      '5Y',
      'All',
    ]);
    if (mounted && value != null) change(() => p.view.fit(value));
  }
}
