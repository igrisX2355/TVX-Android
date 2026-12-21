part of 'main.dart';

extension _MarketScreens on _TerminalState {
  static const _ink = TerminalColors.ink;
  static const _tile = TerminalColors.panel;
  static const _rule = TerminalColors.line;
  static const _flag = RotatedBox(
    quarterTurns: 3,
    child: Icon(Icons.bookmark_rounded, size: 22, color: Color(0xffff5256)),
  );

  Widget marketScreen(bool explore) => ValueListenableBuilder<int>(
    valueListenable: _quoteUpdates,
    builder: (_, _, _) => _marketScreenContent(explore),
  );

  Widget _marketScreenContent(bool explore) {
    final items = explore ? cards : watch;
    final groups = <String, List<Instrument>>{};
    if (!explore) {
      for (final m in items) {
        (groups[m.category] ??= []).add(m);
      }
    }
    return RefreshIndicator(
      onRefresh: () async => Future.wait(items.map(quote)),
      child: CustomScrollView(
        key: PageStorageKey(explore ? 'explore' : 'watch-$listName'),
        physics: const AlwaysScrollableScrollPhysics(),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                children: [
                  if (explore)
                    const SizedBox(width: 48)
                  else
                    IconButton(
                      tooltip: 'Backtest dashboard',
                      onPressed: dashboard,
                      icon: const Icon(Icons.more_horiz, color: _ink),
                    ),
                  Expanded(child: Center(child: _brandPill())),
                  IconButton(
                    tooltip: 'Search',
                    onPressed: search,
                    icon: const Icon(Icons.search, size: 27, color: _ink),
                  ),
                ],
              ),
            ),
          ),
          if (explore)
            ..._exploreSlivers(items)
          else ...[
            PinnedHeaderSliver(child: _watchSelector()),
            for (final group in groups.entries)
              _watchGroup(group.key, group.value),
            SliverToBoxAdapter(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  child: TextButton.icon(
                    style: TextButton.styleFrom(
                      foregroundColor: Colors.white,
                      backgroundColor: _tile,
                      minimumSize: const Size(148, 32),
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: search,
                    icon: const Icon(Icons.add, size: 20),
                    label: const Text('Add Symbol'),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _brandPill() => const Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      CustomPaint(size: Size.square(24), painter: TerminalMark()),
      SizedBox(width: 8),
      Text(
        'TVX PRO',
        style: TextStyle(
          color: _ink,
          fontSize: 15,
          fontWeight: FontWeight.w700,
          letterSpacing: 1,
        ),
      ),
    ],
  );

  Future<void> _selectList() async {
    final name = await options('Watchlists', watchlists.keys.toList());
    if (!mounted || name == null || name == listName) return;
    change(() => listName = name);
    _refresh();
  }

  Future<void> _addList() async {
    final form = GlobalKey<FormState>();
    var name = '';
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) {
        void create() {
          if (form.currentState!.validate()) Navigator.pop(ctx, name);
        }

        return AlertDialog(
          title: const Text('Add list'),
          scrollable: true,
          content: Form(
            key: form,
            child: TextFormField(
              autofocus: true,
              maxLength: 48,
              decoration: const InputDecoration(labelText: 'List name'),
              onChanged: (v) => name = v.trim(),
              onFieldSubmitted: (_) => create(),
              validator: (_) {
                if (name.isEmpty) return 'Enter a list name';
                if (watchlists.keys.any(
                  (k) => k.toLowerCase() == name.toLowerCase(),
                )) {
                  return 'This list already exists';
                }
                return null;
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            TextButton(onPressed: create, child: const Text('Create')),
          ],
        );
      },
    );
    if (!mounted || result == null) return;
    change(() {
      watchlists[result] = <String>{};
      listName = result;
    });
  }

  Widget _watchSelector() {
    final style = TextButton.styleFrom(
      foregroundColor: _ink,
      backgroundColor: _tile,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      minimumSize: const Size(110, 36),
      textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
    );
    return Material(
      color: TerminalColors.background,
      child: SizedBox(
        height: 52,
        child: ListView(
          key: const PageStorageKey('list-selector'),
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 2),
          children: [
            IconButton(
              tooltip: 'Select list',
              onPressed: _selectList,
              icon: const Icon(Icons.menu, size: 21, color: _ink),
            ),
            const VerticalDivider(
              width: 5,
              indent: 17,
              endIndent: 17,
              color: _rule,
            ),
            const SizedBox(width: 28, child: Center(child: _flag)),
            Center(
              child: TextButton(
                style: style,
                onPressed: _selectList,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 156),
                  child: Text(
                    listName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 16),
            Center(
              child: TextButton.icon(
                style: style,
                onPressed: _addList,
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Add list'),
              ),
            ),
            const SizedBox(width: 8),
          ],
        ),
      ),
    );
  }

  Widget _watchGroup(String group, List<Instrument> markets) {
    final id = '$listName:$group';
    final collapsed = folded.contains(id);
    final keys = pinned;
    return SliverMainAxisGroup(
      key: ValueKey(id),
      slivers: [
        PinnedHeaderSliver(
          child: Material(
            color: TerminalColors.background,
            child: InkWell(
              onTap: () => change(() {
                if (!folded.remove(id)) folded.add(id);
              }),
              child: SizedBox(
                height: 40,
                child: Row(
                  children: [
                    const SizedBox(width: 4),
                    SizedBox(
                      width: 48,
                      child: Icon(
                        collapsed ? Icons.chevron_right : Icons.expand_more,
                        color: _ink,
                        size: 22,
                      ),
                    ),
                    Text(
                      group,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: _ink,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (!collapsed)
          SliverList.builder(
            itemCount: markets.length,
            itemBuilder: (_, i) {
              final m = markets[i];
              return Dismissible(
                key: ValueKey(m.key),
                direction: DismissDirection.endToStart,
                background: const ColoredBox(
                  color: Color(0xffc62835),
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: Padding(
                      padding: EdgeInsets.only(right: 20),
                      child: Icon(Icons.delete_outline),
                    ),
                  ),
                ),
                onDismissed: (_) => change(() => keys.remove(m.key)),
                child: Stack(
                  alignment: Alignment.centerLeft,
                  children: [
                    _quoteRow(m),
                    const Positioned(
                      left: -8,
                      child: IgnorePointer(child: _flag),
                    ),
                  ],
                ),
              );
            },
          ),
      ],
    );
  }

  Widget _quoteRow(Instrument m) => Column(
    children: [
      QuoteView(
        m,
        quotes[m.key] ?? const [],
        () => open(m),
        failed: failed.contains(m.key),
      ),
      const Divider(height: 1, thickness: 1, indent: 64, color: _rule),
    ],
  );

  List<Widget> _exploreSlivers(List<Instrument> items) {
    final indices = items.where((m) => m.category == 'Indices');
    return [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
        sliver: SliverGrid(
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisExtent: 54,
            mainAxisSpacing: 6,
            crossAxisSpacing: 6,
          ),
          delegate: SliverChildListDelegate([
            for (final (label, icon, action)
                in <(String, IconData, VoidCallback)>[
                  ('Watchlists', Icons.bookmarks_outlined, () => go(0)),
                  ('Charts', Icons.show_chart, () => go(1)),
                  ('Backtests', Icons.query_stats, dashboard),
                  (
                    'Economic calendar',
                    Icons.calendar_month_outlined,
                    () => _openFullEconomicCalendar(),
                  ),
                ])
              _menuCard(
                action,
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(icon, size: 18, color: _ink),
                    const SizedBox(width: 7),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: _ink,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ]),
        ),
      ),
      SliverToBoxAdapter(
        child: SizedBox(
          height: 48,
          child: ListView(
            key: const PageStorageKey('market-categories'),
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            children: [
              for (final name in {
                'Overview',
                'Stocks',
                'Crypto',
                ...categories,
              })
                Center(
                  child: TextButton(
                    style: TextButton.styleFrom(
                      foregroundColor: name == category
                          ? _ink
                          : const Color(0xff919191),
                      backgroundColor: name == category ? _tile : null,
                      minimumSize: const Size(0, 32),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    onPressed: () {
                      change(() => category = name);
                      _refresh();
                    },
                    child: Text(
                      name,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.only(top: 12),
          child: SizedBox(
            height: 252,
            child: GridView.builder(
              key: PageStorageKey('cards-$category'),
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisExtent: 140,
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
              ),
              itemCount: items.length,
              itemBuilder: (_, i) {
                final m = items[i];
                return QuoteView(
                  m,
                  quotes[m.key] ?? const [],
                  () => open(m),
                  card: true,
                  failed: failed.contains(m.key),
                );
              },
            ),
          ),
        ),
      ),
      if (category == 'Overview' && indices.isNotEmpty) ...[
        const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(16, 32, 16, 12),
            child: Text(
              'Major indices',
              style: TextStyle(
                fontSize: 20,
                color: _ink,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
        SliverList.list(children: indices.map(_quoteRow).toList()),
      ],
      SliverToBoxAdapter(
        child: Center(
          child: TextButton.icon(
            onPressed: search,
            icon: const Icon(Icons.search),
            label: const Text('Search symbols'),
          ),
        ),
      ),
    ];
  }

  void _openFullEconomicCalendar({
    DateTime? initialDate,
    String? highlightEventId,
  }) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => EconomicCalendarScreen(
          currencies: Set.of(_economicCalendarCurrencies),
          initialDate: initialDate,
          highlightEventId: highlightEventId,
          onCurrenciesChanged: (currencies) {
            if (!mounted) return;
            final selected = validCalendarCurrencies(currencies);
            change(() {
              _economicCalendarCurrencies = selected;
              records['tv_economic_calendar_currencies_v1'] =
                  (selected.toList()..sort()).join(',');
            });
            _loadEconomicCalendarEvents();
          },
        ),
      ),
    );
  }

  Widget _menuCard(VoidCallback action, Widget child) => Material(
    color: _tile,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(10),
      side: const BorderSide(color: _rule, width: .75),
    ),
    clipBehavior: Clip.antiAlias,
    child: InkWell(onTap: action, child: child),
  );

  Widget guestMenu() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            IconButton(
              onPressed: search,
              tooltip: 'Search',
              icon: const Icon(Icons.search, color: _ink),
            ),
            IconButton(
              onPressed: backupMenu,
              tooltip: 'Settings & local data',
              icon: const Icon(Icons.settings_outlined, color: _ink),
            ),
          ],
        ),
        const SizedBox(height: 8),
        _menuCard(
          () => _openExternalLink(_telegramChannelUrl),
          const ListTile(
            contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            leading: Icon(Icons.send_rounded, color: _ink),
            title: Text('TVX Telegram channel', style: TextStyle(color: _ink)),
            subtitle: Text(
              'Join for updates, releases and market news',
              style: TextStyle(color: Colors.white54),
            ),
            trailing: Icon(Icons.open_in_new, color: Colors.white54),
          ),
        ),
        const SizedBox(height: 8),
        _menuCard(
          displayScale,
          const ListTile(
            leading: Icon(Icons.format_size, color: _ink),
            title: Text('Interface size', style: TextStyle(color: _ink)),
            subtitle: Text(
              'Adjust chart and control size',
              style: TextStyle(color: Colors.white54),
            ),
            trailing: Icon(Icons.chevron_right, color: Colors.white54),
          ),
        ),
        const SizedBox(height: 8),
        _menuCard(
          cloudAccount,
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                const Row(
                  children: [
                    CircleAvatar(
                      radius: 24,
                      backgroundColor: Color(0xff243653),
                      child: Text(
                        'G',
                        style: TextStyle(fontSize: 24, color: Colors.white),
                      ),
                    ),
                    SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Guest',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: _ink,
                            ),
                          ),
                          Text(
                            'On this device',
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.white54,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(Icons.chevron_right, color: Colors.white38),
                  ],
                ),
                const SizedBox(height: 15),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    for (final (label, value) in [
                      ('Watchlists', watchlists.length),
                      ('Symbols', pinned.length),
                      (
                        'Categories',
                        watch.map((m) => m.category).toSet().length,
                      ),
                    ])
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '$value',
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                  color: _ink,
                                ),
                              ),
                              Text(
                                label,
                                style: const TextStyle(
                                  color: Colors.white54,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        _menuCard(
          cloudAccount,
          const ListTile(
            leading: Icon(Icons.cloud_outlined, color: _ink),
            title: Text('Account & cloud sync', style: TextStyle(color: _ink)),
            subtitle: Text(
              'Sign in, create an account, and sync charts',
              style: TextStyle(color: Colors.white54),
            ),
            trailing: Icon(Icons.chevron_right, color: Colors.white54),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          spacing: 8,
          children: [
            for (final (label, detail, icon, action)
                in <(String, String, IconData, VoidCallback)>[
                  (
                    'Backtests',
                    'Sessions and results',
                    Icons.query_stats,
                    dashboard,
                  ),
                  (
                    'Local data',
                    'Import and export',
                    Icons.storage_outlined,
                    backupMenu,
                  ),
                ])
              Expanded(
                child: _menuCard(
                  action,
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Icon(icon, color: _ink),
                            const Icon(
                              Icons.chevron_right,
                              color: Colors.white38,
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            label,
                            style: const TextStyle(fontSize: 16, color: _ink),
                          ),
                        ),
                        const SizedBox(height: 4),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            detail,
                            style: const TextStyle(fontSize: 11, color: _ink),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 24),
        _menuCard(
          () => go(1),
          Ink(
            decoration: const BoxDecoration(
              color: _tile,
              border: Border(left: BorderSide(color: accent, width: 2)),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Open chart',
                        style: const TextStyle(
                          color: _ink,
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        '${p.m.symbol}  /  ${p.frame}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: _ink),
                      ),
                    ],
                  ),
                ),
                Transform.rotate(
                  angle: -.24,
                  child: const CustomPaint(
                    size: Size.square(48),
                    painter: TerminalMark(),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 22),
        for (final (name, icon, action) in <(String, IconData, VoidCallback)>[
          ('Market providers', Icons.manage_search, search),
          ('Chart layout', Icons.grid_view_outlined, chooseLayout),
          (
            'About',
            Icons.info_outline,
            () => showAboutDialog(
              context: context,
              applicationName: 'TVX PRO',
              applicationIcon: const CustomPaint(
                size: Size.square(36),
                painter: TerminalMark(),
              ),
              children: const [
                Text(
                  'Market charts and manual backtesting. Your workspace is stored on this device.',
                ),
              ],
            ),
          ),
        ]) ...[
          ListTile(
            contentPadding: EdgeInsets.zero,
            minTileHeight: 48,
            leading: Icon(icon, color: _ink),
            title: Text(
              name,
              style: const TextStyle(fontSize: 16, color: _ink),
            ),
            trailing: const Icon(Icons.chevron_right, color: Colors.white54),
            onTap: action,
          ),
          const Divider(height: 1, thickness: 1, indent: 36, color: _rule),
        ],
        const SizedBox(height: 18),
        const Center(
          child: Text(
            'Manifested By Srijan 😍',
            style: TextStyle(color: Colors.white54, fontSize: 13),
          ),
        ),
      ],
    );
  }
}
