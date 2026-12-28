import 'package:flutter/material.dart';
import 'browse.dart';
import 'feeds.dart';
import 'markets.dart';
import 'qt.dart';
import 'terminal_ui.dart';

typedef QtChanges = ({
  QtDisplay display,
  Set<String> disabled,
  Map<String, bool> comparisons,
  bool visible,
});

class QtSettings extends StatefulWidget {
  const QtSettings({
    super.key,
    required this.initial,
    required this.instrument,
    required this.frame,
    required this.catalog,
    required this.pinned,
  });
  final QtChanges initial;
  final Instrument instrument;
  final String frame;
  final List<Instrument> catalog;
  final Set<String> pinned;

  @override
  State<QtSettings> createState() => _QtSettingsState();
}

class _QtSettingsState extends State<QtSettings> {
  late QtDisplay d = QtDisplay.fromJson(widget.initial.display.toJson());
  late final disabled = {...widget.initial.disabled};
  late final comparisons = {...widget.initial.comparisons};
  late bool visible = widget.initial.visible;
  late final suggestions = qtPairs(widget.instrument.symbol);
  String? error;

  static const names = [
    'Yearly',
    'Monthly',
    'Weekly',
    'Daily',
    'Session (90 min)',
    'Micro (22.5 min)',
  ];

  Widget heading(String label) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 10),
    child: Text(
      label,
      style: const TextStyle(
        color: TerminalColors.muted,
        fontSize: 11,
        letterSpacing: .8,
        fontWeight: FontWeight.w600,
      ),
    ),
  );

  Widget toggle(String name, bool checked, ValueChanged<bool> onChange) =>
      CheckboxListTile(
        controlAffinity: ListTileControlAffinity.leading,
        contentPadding: EdgeInsets.zero,
        title: Text(name),
        value: checked,
        onChanged: (v) => setState(() => onChange(v!)),
      );

  Widget field(String name, Widget child) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(
      children: [
        Expanded(child: Text(name)),
        const SizedBox(width: 6),
        child,
      ],
    ),
  );

  Widget choice<T>(
    String name,
    T value,
    Map<T, String> options,
    ValueChanged<T> change,
  ) => field(
    name,
    Container(
      width: 136,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: TerminalColors.field,
        border: Border.all(color: TerminalColors.line),
        borderRadius: BorderRadius.circular(6),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          isExpanded: true,
          items: [
            for (final e in options.entries)
              DropdownMenuItem(value: e.key, child: Text(e.value)),
          ],
          onChanged: (v) => setState(() => change(v as T)),
        ),
      ),
    ),
  );

  Widget slider(
    String name,
    int value,
    int low,
    int high,
    ValueChanged<int> change,
  ) => Column(
    children: [
      field(name, Text('$value')),
      Slider(
        value: value.toDouble(),
        min: low.toDouble(),
        max: high.toDouble(),
        divisions: high - low,
        label: '$value',
        onChanged: (v) => setState(() => change(v.round())),
      ),
    ],
  );

  Widget swatch(String label, Color value, ValueChanged<Color> change) => field(
    label,
    IconButton(
      tooltip: 'Choose $label',
      icon: Container(
        width: 32,
        height: 32,
        decoration: BoxDecoration(
          border: Border.all(color: TerminalColors.line),
          borderRadius: BorderRadius.circular(5),
          color: value,
        ),
      ),
      onPressed: () async {
        final color = await showDialog<Color>(
          context: context,
          builder: (context) {
            final palette = {
              ...QtDisplay().colors,
              Colors.white,
              Colors.black,
              ...Colors.primaries.map((c) => c.shade400),
              ...Colors.primaries.map((c) => c.shade100),
            };
            return AlertDialog(
              title: Text(label),
              scrollable: true,
              content: Wrap(
                children: [
                  for (final c in palette)
                    IconButton(
                      tooltip:
                          '#${c.toARGB32().toRadixString(16).substring(2).toUpperCase()}',
                      onPressed: () => Navigator.pop(context, c),
                      icon: CircleAvatar(
                        backgroundColor: c,
                        radius: 16,
                        child: c == value
                            ? Icon(
                                Icons.check,
                                size: 18,
                                color: c.computeLuminance() > .18
                                    ? Colors.black
                                    : Colors.white,
                              )
                            : null,
                      ),
                    ),
                ],
              ),
            );
          },
        );
        if (mounted && color != null) setState(() => change(color));
      },
    ),
  );

  Future<void> addComparison() async {
    final m = await Navigator.push<Instrument>(
      context,
      MaterialPageRoute(
        builder: (_) => SymbolSearch(widget.catalog, widget.pinned, (_) {}),
      ),
    );
    if (m == null || !mounted) return;
    setState(() {
      if (m.key == widget.instrument.key ||
          !timeframesFor(m).contains(widget.frame)) {
        error = 'Select another instrument supporting ${widget.frame}';
      } else if (comparisons.containsKey(m.key)) {
        error = 'This instrument is already selected.';
      } else {
        error = null;
        comparisons[m.key] = suggestions.any(
          (s) => s.symbol == m.symbol && s.inverted,
        );
      }
    });
  }

  Widget page(String name, List<Widget> children) => ListView(
    key: PageStorageKey(name),
    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
    padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
    children: children,
  );

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 4,
    child: Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            ListTile(
              contentPadding: const EdgeInsets.only(left: 20, right: 6),
              title: const Text(
                'Pro QT KZ',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 20),
              ),
              subtitle: Text(
                '${widget.instrument.symbol} · ${widget.frame}',
                style: const TextStyle(
                  color: TerminalColors.muted,
                  fontSize: 12,
                ),
              ),
              trailing: IconButton(
                tooltip: 'Close indicator settings',
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.pop(context),
              ),
            ),
            const TabBar(
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              labelPadding: EdgeInsets.symmetric(horizontal: 14),
              tabs: [
                Tab(text: 'Inputs'),
                Tab(text: 'Style'),
                Tab(text: 'Visibility'),
                Tab(text: 'Comparison data'),
              ],
            ),
            Expanded(
              child: TabBarView(
                children: [
                  page('inputs', [
                    choice('Plot Type', d.longestAtTop, {
                      false: 'Bottom',
                      true: 'Top',
                    }, (v) => d.longestAtTop = v),
                    choice('Plot Size', d.plotSize, {
                      for (var i = 1; i <= 5; i++) i: '$i',
                    }, (v) => d.plotSize = v),
                    toggle(
                      'Historical Cycles?',
                      d.historical,
                      (v) => d.historical = v,
                    ),
                    heading('ADVANCED OPTIONS'),
                    toggle(
                      'Automatic Border Color?',
                      d.automaticBorder,
                      (v) => d.automaticBorder = v,
                    ),
                    swatch('Manual Border Color', d.border, (c) {
                      d.border = c;
                      d.automaticBorder = false;
                    }),
                    toggle('Show Labels?', d.labels, (v) => d.labels = v),
                    heading('QUARTER COLORS'),
                    for (int i = 0; i < 4; i++)
                      swatch(
                        'Quarter ${i + 1}',
                        d.colors[i],
                        (c) => d.colors[i] = c,
                      ),
                    heading('CYCLES'),
                    choice('Cycle display', d.manual, {
                      false: 'Auto',
                      true: 'Manual',
                    }, (v) => d.manual = v),
                    if (d.manual)
                      for (final cycle in QtCycle.values)
                        toggle(
                          names[cycle.index],
                          d.cycles.contains(cycle),
                          (v) =>
                              v ? d.cycles.add(cycle) : d.cycles.remove(cycle),
                        ),
                    if (d.historical)
                      slider(
                        'Historical boxes',
                        d.history,
                        30,
                        450,
                        (v) => d.history = v,
                      ),
                    slider(
                      'Future segments per cycle',
                      d.future,
                      0,
                      4,
                      (v) => d.future = v,
                    ),
                    heading('MODULES'),
                    for (final key in [
                      'Quarterly theory',
                      'Killzones',
                      'Pivots',
                      'Session opens',
                      'SMT divergence',
                      'Micro SMT',
                    ])
                      toggle(
                        key,
                        !disabled.contains(key),
                        (v) => v ? disabled.remove(key) : disabled.add(key),
                      ),
                  ]),
                  page('style', [
                    toggle('Show quarter plots', d.plots, (v) => d.plots = v),
                    toggle(
                      'Show price drawings and labels',
                      d.drawings,
                      (v) => d.drawings = v,
                    ),
                    slider(
                      'Border width',
                      d.borderWidth,
                      0,
                      3,
                      (v) => d.borderWidth = v,
                    ),
                    slider(
                      'Fill transparency (%)',
                      d.transparency,
                      0,
                      100,
                      (v) => d.transparency = v,
                    ),
                  ]),
                  page('visibility', [
                    toggle(
                      'Show indicator on chart',
                      visible,
                      (v) => visible = v,
                    ),
                    heading('VISIBLE TIMEFRAMES'),
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final f in timeframesFor(widget.instrument))
                          FilterChip(
                            label: Text(f),
                            selected: !d.hiddenFrames.contains(f),
                            onSelected: (v) => setState(() {
                              if (v) {
                                d.hiddenFrames.remove(f);
                              } else {
                                d.hiddenFrames.add(f);
                              }
                            }),
                          ),
                      ],
                    ),
                  ]),
                  page('comparisons', [
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('SMT comparisons'),
                      subtitle: Text(
                        suggestions.isEmpty
                            ? 'Select up to 3 instruments'
                            : 'Suggested: ${suggestions.map((s) => s.symbol).join(', ')}',
                      ),
                      trailing: IconButton(
                        tooltip: 'Add comparison',
                        icon: const Icon(Icons.add),
                        onPressed: comparisons.length < 3
                            ? addComparison
                            : null,
                      ),
                    ),
                    if (error != null)
                      Text(
                        error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    for (final key in comparisons.keys)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(marketLabel(key)),
                        subtitle: const Text('Invert correlation'),
                        leading: Checkbox(
                          value: comparisons[key],
                          onChanged: (v) =>
                              setState(() => comparisons[key] = v!),
                        ),
                        trailing: IconButton(
                          tooltip: 'Remove ${marketLabel(key)}',
                          icon: const Icon(Icons.remove_circle_outline),
                          onPressed: () => setState(() {
                            comparisons.remove(key);
                            error = null;
                          }),
                        ),
                      ),
                  ]),
                ],
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  TextButton(
                    onPressed: () => setState(() {
                      d = QtDisplay();
                      disabled.clear();
                      comparisons.clear();
                      visible = true;
                      error = null;
                    }),
                    child: const Text('Reset'),
                  ),
                  const Spacer(),
                  OutlinedButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () => Navigator.pop(context, (
                      display: d,
                      disabled: disabled,
                      comparisons: comparisons,
                      visible: visible,
                    )),
                    child: const Text('OK'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
