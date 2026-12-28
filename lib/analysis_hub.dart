part of 'main.dart';

extension _MobileHub on _TerminalState {
  Future<void> showAnalysisHub() async {
    if (play?.isActive == true) change(() => play?.cancel());
    final live = !replay && !choosing;
    const charcoal = TerminalColors.panel;
    const ink = TerminalColors.ink;
    const divider = Divider(height: 1, color: TerminalColors.line);
    final selected = await showTerminalSheet<VoidCallback>(
      context: context,
      useSafeArea: true,
      sheetAnimationStyle: _sheetMotion,
      isScrollControlled: true,
      enableDrag: false,
      showDragHandle: false,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black54,
      builder: (ctx) {
        final scaler = MediaQuery.textScalerOf(ctx);
        final extra = max(0.0, scaler.scale(12) - 12);
        void pick(VoidCallback action) => Navigator.pop(ctx, action);

        Widget grid(
          List<_Action> actions, {
          int columns = 2,
          bool outlined = false,
          bool featured = false,
        }) {
          final radius = BorderRadius.circular(10);
          Widget tile(_Action action) {
            final (label, icon, run) = action;
            final color = run == null ? const Color(0xff59616d) : ink;
            return _ToolPress(
              child: Material(
                color: outlined ? charcoal : TerminalColors.field,
                shape: RoundedRectangleBorder(
                  borderRadius: radius,
                  side: outlined
                      ? const BorderSide(color: TerminalColors.line)
                      : BorderSide.none,
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: run == null ? null : () => pick(run),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        icon,
                        size: outlined ? 21 : 22,
                        color: featured && run != null
                            ? TerminalColors.blue
                            : color,
                      ),
                      SizedBox(height: outlined ? 4 : 8),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Text(
                          label,
                          maxLines: outlined ? 1 : 2,
                          textAlign: TextAlign.center,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: color,
                            fontSize: 12,
                            height: 1.08,
                            fontWeight: FontWeight.w500,
                            letterSpacing: .05,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }

          return SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            sliver: SliverGrid(
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                mainAxisExtent: outlined ? 64 + extra * 1.2 : 80 + extra * 2.3,
                crossAxisSpacing: 8,
                mainAxisSpacing: outlined ? 12 : 8,
              ),
              delegate: SliverChildListDelegate([
                for (final action in actions)
                  if (featured)
                    DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(color: TerminalColors.line),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(.5),
                        child: tile(action),
                      ),
                    )
                  else
                    tile(action),
              ]),
            ),
          );
        }

        Widget section(String title) => SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 22, 16, 10),
            child: Semantics(
              header: true,
              child: Text(
                title,
                style: const TextStyle(
                  color: TerminalColors.muted,
                  fontWeight: FontWeight.w600,
                  fontSize: 11,
                  letterSpacing: 1,
                ),
              ),
            ),
          ),
        );

        return DraggableScrollableSheet(
          expand: false,
          initialChildSize:
              MediaQuery.orientationOf(ctx) == Orientation.landscape
              ? .96
              : .78,
          minChildSize: .32,
          builder: (ctx, scroll) => Material(
            color: charcoal,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
            clipBehavior: Clip.antiAlias,
            child: CustomScrollView(
              controller: scroll,
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              slivers: [
                SliverAppBar(
                  primary: false,
                  pinned: true,
                  automaticallyImplyLeading: false,
                  toolbarHeight: 88 + max(0.0, scaler.scale(20) - 20) * 1.3,
                  backgroundColor: charcoal,
                  surfaceTintColor: Colors.transparent,
                  scrolledUnderElevation: 0,
                  actions: [
                    IconButton(
                      tooltip: 'Close Analysis hub',
                      onPressed: () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close, size: 20),
                    ),
                  ],
                  titleSpacing: 16,
                  centerTitle: false,
                  title: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 32,
                          height: 4,
                          decoration: BoxDecoration(
                            color: TerminalColors.muted,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Analysis Hub',
                              style: TextStyle(
                                color: ink,
                                fontSize: 20,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0,
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: TerminalColors.field,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 6,
                                  height: 6,
                                  decoration: BoxDecoration(
                                    color: live
                                        ? const Color(0xff32b49a)
                                        : TerminalColors.muted,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  live
                                      ? 'Live'
                                      : replay
                                      ? 'Backtest'
                                      : 'Setup',
                                  style: const TextStyle(
                                    color: TerminalColors.muted,
                                    fontSize: 11,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${p.m.symbol} · TVX · ${_chartFrame(p)}',
                        style: const TextStyle(
                          color: TerminalColors.muted,
                          fontSize: 12,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                    ],
                  ),
                ),
                const SliverToBoxAdapter(child: SizedBox(height: 12)),
                grid(
                  [
                    (
                      'Layout setup',
                      Icons.crop_square,
                      live ? chooseLayout : null,
                    ),
                    (
                      'Manage layouts',
                      Icons.display_settings_outlined,
                      live ? () => _pickLayout(manage: true) : null,
                    ),
                    ('Chart settings', Icons.settings_outlined, chartSettings),
                    (
                      'New',
                      Icons.add_chart_outlined,
                      live ? () => _saveLayout(fresh: true) : null,
                    ),
                    (
                      'Save',
                      Icons.cloud_upload_outlined,
                      live ? _saveLayout : null,
                    ),
                    ('Open', Icons.folder_open, live ? _pickLayout : null),
                  ],
                  columns: 3,
                  outlined: true,
                ),
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: 18),
                    child: divider,
                  ),
                ),
                grid([
                  (
                    replay ? 'Backtest order' : 'Paper trade',
                    Icons.multiline_chart_rounded,
                    choosing ? null : order,
                  ),
                  (
                    'Paper dashboard',
                    Icons.account_balance_wallet_outlined,
                    paperDashboard,
                  ),
                  ('Backtest dashboard', Icons.bar_chart, dashboard),
                ], featured: true),
                section('TOOLS'),
                grid([
                  ('Indicators', Icons.query_stats, indicators),
                  (
                    p.hideTrades
                        ? 'Show trades on chart'
                        : 'Hide trades on chart',
                    p.hideTrades
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    () => change(() => p.hideTrades = !p.hideTrades),
                  ),
                  (
                    'Measurement tools',
                    Icons.straighten,
                    () => draw(group: 'Measurement'),
                  ),
                  (
                    'Orders and alerts',
                    Icons.receipt_long_outlined,
                    () => _managePriceActions(p),
                  ),
                  (
                    'Compare (SMT)',
                    Icons.add_circle_outline,
                    p.offline ? null : _compareSmt,
                  ),
                  (
                    'Drawing tools',
                    Icons.draw_outlined,
                    choosing ? null : draw,
                  ),
                  (
                    'Start backtest',
                    Icons.fast_rewind_outlined,
                    live ? selectReplay : null,
                  ),
                ]),
                const SliverToBoxAdapter(child: SizedBox(height: 8)),
                grid([
                  (
                    'Indicator templates',
                    Icons.grid_view_outlined,
                    _indicatorTemplates,
                  ),
                  ('Chart type', Icons.candlestick_chart_outlined, chartType),
                  ('Object Tree', Icons.layers_outlined, objectTree),
                ], columns: 3),
                section('INFO'),
                grid([
                  (
                    'Symbol details',
                    Icons.info_outline,
                    () => _hubInfo(technicals: false),
                  ),
                  ('Technicals', Icons.speed, () => _hubInfo(technicals: true)),
                ]),
                section('CHART'),
                grid([
                  ('Add Symbol', Icons.manage_search, live ? search : null),
                  ('Timeframe', Icons.schedule, live ? frames : null),
                  ('Price scale', Icons.straighten, scaleMode),
                  ('Crosshair', Icons.gps_fixed, toggleCrosshair),
                  ('Date range', Icons.date_range_outlined, dateRange),
                  (
                    'Go to date',
                    Icons.calendar_today_outlined,
                    p.bars.isEmpty ? null : goToDate,
                  ),
                  (
                    'Reset chart view',
                    Icons.settings_backup_restore,
                    resetChart,
                  ),
                  (
                    full ? 'Exit fullscreen' : 'Fullscreen',
                    full ? Icons.fullscreen_exit : Icons.fullscreen,
                    () => change(() => full = !full),
                  ),
                ]),
                section('MORE'),
                grid([
                  ('Pine Editor', Icons.code, editor),
                  ('Local data', Icons.storage, backupMenu),
                ]),
                if (live && p.m.provider == 'Dukascopy') ...[
                  const SliverToBoxAdapter(child: SizedBox(height: 8)),
                  grid([
                    (
                      'Backtest from CSV',
                      Icons.file_open_outlined,
                      () => importCandles(active),
                    ),
                  ], columns: 1),
                ],
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.only(top: 20),
                    child: divider,
                  ),
                ),
                SliverSafeArea(
                  top: false,
                  sliver: SliverToBoxAdapter(
                    child: Center(
                      child: TextButton.icon(
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.all(28),
                        ),
                        onPressed: () => pick(_hubHelp),
                        icon: const Icon(Icons.help_outline),
                        label: const Text(
                          'Help Center',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (mounted) selected?.call();
  }

  Future<String?> _layoutName(String title, {String? rename, String? hint}) {
    var value = rename ?? '';
    final form = GlobalKey<FormState>();
    return showDialog<String>(
      context: context,
      builder: (ctx) {
        void submit() {
          if (form.currentState!.validate()) Navigator.pop(ctx, value.trim());
        }

        return AlertDialog(
          scrollable: true,
          title: Text(title),
          content: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (hint != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: Text(hint),
                  ),
                TextFormField(
                  initialValue: rename,
                  autofocus: true,
                  maxLength: 64,
                  decoration: const InputDecoration(labelText: 'Layout name'),
                  onChanged: (text) => value = text,
                  onFieldSubmitted: (_) => submit(),
                  validator: (text) {
                    final name = text!.trim();
                    if (name.isEmpty) return 'Enter a name';
                    if (rename != null &&
                        name != rename &&
                        savedLayouts.containsKey(name)) {
                      return 'Name already in use';
                    }
                    return null;
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: submit,
              child: Text(rename == null ? 'Save' : 'Rename'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _saveLayout({bool fresh = false, String? replace}) async {
    if (replay || choosing) return;
    final name =
        replace ??
        await _layoutName(
          fresh ? 'New layout' : 'Save layout',
          hint: fresh
              ? 'Start a clean single chart for ${p.m.symbol} / ${p.frame}. Unsaved chart changes will be lost.'
              : null,
        );
    if (!mounted || name == null || replay || choosing) return;
    if (savedLayouts.containsKey(name)) {
      final confirm = await options('Replace saved layout "$name"?', [
        'Replace',
        'Cancel',
      ]);
      if (!mounted || confirm != 'Replace' || replay || choosing) return;
    }
    final next = fresh
        ? [
            _Pane(p.m)..frame = p.frame,
            for (final pane in panes.skip(1)) _Pane(pane.m)..frame = pane.frame,
          ]
        : panes;
    // Pane JSON still references mutable comparison maps and drawing metadata.
    final snapshot =
        jsonDecode(
              jsonEncode({
                'layout': fresh ? 'Single' : layout,
                'active': fresh ? 0 : active,
                'panes': [for (final pane in next) pane.json()],
              }),
            )
            as RowData;
    change(() {
      savedLayouts[name] = snapshot;
      if (fresh) {
        panes.setAll(0, next);
        layout = 'Single';
        active = 0;
      }
    });
    if (fresh) _refresh();
    message('Saved layout "$name"');
  }

  Future<void> _pickLayout({bool manage = false}) async {
    if (replay || choosing) return;
    if (savedLayouts.isEmpty) {
      await _actionSheet('No saved layouts', [
        ('Save current layout', Icons.save_outlined, _saveLayout),
        (
          'New layout',
          Icons.add_chart_outlined,
          () => _saveLayout(fresh: true),
        ),
      ]);
      return;
    }
    final name = await options(
      manage ? 'Manage layouts' : 'Open layout',
      savedLayouts.keys.toList()..sort(),
    );
    if (!mounted || name == null || replay || choosing) return;
    final data = savedLayouts[name];
    if (data == null) return;
    if (manage) {
      final action = await options(name, [
        'Open',
        'Save current layout here',
        'Rename',
        'Delete',
      ]);
      if (!mounted || action == null || replay || choosing) return;
      if (action == 'Save current layout here') {
        return _saveLayout(replace: name);
      }
      if (action == 'Rename') {
        final next = await _layoutName('Rename layout', rename: name);
        if (!mounted || next == null || next == name || replay || choosing) {
          return;
        }
        change(() {
          savedLayouts.remove(name);
          savedLayouts[next] = data;
        });
        return;
      }
      if (action == 'Delete') {
        final confirm = await options('Delete layout "$name"?', [
          'Delete',
          'Cancel',
        ]);
        if (mounted && confirm == 'Delete' && !replay && !choosing) {
          change(() => savedLayouts.remove(name));
        }
        return;
      }
    }
    final confirm = await options(
      'Open "$name"? Unsaved chart changes will be lost. Pine sources open inactive.',
      ['Open', 'Cancel'],
    );
    if (!mounted || confirm != 'Open' || replay || choosing) return;
    final nextLayout = data['layout'],
        index = data['active'],
        rows = data['panes'];
    final next = <_Pane>[];
    try {
      final size = _TerminalState.layouts[nextLayout];
      if (size == null ||
          index is! int ||
          index < 0 ||
          index >= size ||
          rows is! List ||
          rows.length < size || rows.length > 4) {
        throw const FormatException('Invalid chart layout');
      }
      for (final v in rows) {
        final pane = _nativePane(v, catalog);
        _restoreCloudAlertDrawings(pane.m, target: pane);
        next.add(pane);
      }
    } catch (error) {
      message('Could not open "$name". $error');
      return;
    }
    change(() {
      panes..clear()..addAll(next);
      layout = nextLayout;
      active = index;
    });
    _refresh();
  }

  Future<void> _compareSmt() async {
    final pane = p;
    final previous = {...pane.comparisons};
    final wasDisabled = pane.disabledQt.contains('SMT divergence');
    await qtSettings();
    if (!mounted ||
        p != pane ||
        pane.comparisons.isEmpty ||
        pane.disabledQt.contains('SMT divergence')) {
      return;
    }
    if (!wasDisabled &&
        !pane.comparisons.entries.any((e) => previous[e.key] != e.value)) {
      return;
    }
    final enabled = pane.activeIndicators.contains('pro-qt-kz');
    if (enabled && !pane.hidden.contains('pro-qt-kz')) return;
    change(() {
      pane.activeIndicators.add('pro-qt-kz');
      pane.hidden.remove('pro-qt-kz');
      _indicators(pane);
    });
    if (!enabled) _loadComparisons(pane);
  }

  Future<void> _indicatorTemplates() async {
    const templates = {
      'Trend / EMA 20 + ADX 14': {'ema20', 'adx14'},
      'Momentum / RSI 14 + MACD': {'rsi14', 'macd'},
      'Volatility / Bollinger Bands + ATR 14': {'bb20', 'atr14'},
    };
    final name = await options(
      'Add indicators to chart',
      templates.keys.toList(),
    );
    if (!mounted || name == null) return;
    change(() {
      p.activeIndicators.addAll(templates[name]!);
      p.hidden.removeAll(templates[name]!);
      _indicators(p);
    });
  }

  Future<void> _hubInfo({required bool technicals}) async {
    final m = p.m, bars = visible(p), frame = p.frame;
    final last = bars.lastOrNull;
    final rows = <String, String>{};
    if (technicals) {
      final values = calculateIndicators(bars, {
        'sma20',
        'ema20',
        'rsi14',
        'macd',
        'atr14',
        'adx14',
        'stoch14',
      });
      for (final entry in {...values.overlays, ...values.panels}.entries) {
        final value = entry.value.lastOrNull;
        if (value == null || !value.isFinite) continue;
        final oscillator =
            entry.key.startsWith('Stochastic') ||
            entry.key == 'RSI 14' ||
            entry.key == 'ADX 14';
        rows[entry.key] = value.toStringAsFixed(
          oscillator ? 2 : max(2, m.decimals),
        );
      }
    } else {
      rows.addAll({
        'Name': m.name,
        'Market': m.category,
        'Provider': providerLabel(m.provider),
        'Ticker': m.id,
        'Decimals': '${m.decimals}',
        if (last != null) ...{
          'Open': last.open.toStringAsFixed(m.decimals),
          'High': last.high.toStringAsFixed(m.decimals),
          'Low': last.low.toStringAsFixed(m.decimals),
          'Close': last.close.toStringAsFixed(m.decimals),
          'Volume': '${last.volume}',
        },
      });
    }
    await showTerminalSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: Text(
                technicals ? 'Technicals' : 'Symbol details',
                style: Theme.of(ctx).textTheme.titleLarge,
              ),
              subtitle: Text(
                [
                  '${m.symbol} / $frame',
                  if (replay) 'Backtest',
                  if (last != null)
                    '${DateTime.fromMillisecondsSinceEpoch(last.time * 1000, isUtc: true).toString().substring(0, 19)} UTC',
                ].join('  /  '),
              ),
            ),
            const Divider(),
            for (final row in rows.entries)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        row.key,
                        style: const TextStyle(color: muted),
                      ),
                    ),
                    Expanded(child: Text(row.value, textAlign: TextAlign.end)),
                  ],
                ),
              ),
            if (last == null || technicals && bars.length < 34)
              ListTile(
                title: Text(
                  last == null
                      ? 'No candles loaded for this chart.'
                      : '${bars.length} candles available. Load at least 34 for all readings.',
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _hubHelp() => _actionSheet(
    'Help Center',
    [
      (
        'Layout setup',
        Icons.grid_view,
        replay || choosing ? null : chooseLayout,
      ),
      ('Drawing tools', Icons.draw_outlined, choosing ? null : draw),
      ('Backtest dashboard', Icons.bar_chart, dashboard),
    ],
    subtitle:
        'Select a pane before changing its symbol or interval. Save stores all panes on this device.\n\n'
        'Use Object Tree to edit drawings. Indicator templates add studies to the selected pane. Compare uses Pro QT KZ for SMT divergence.\n\n'
        'Tap Backtest and select a starting candle. Step forward or press play. Exit the backtest to change layouts.',
  );
}
