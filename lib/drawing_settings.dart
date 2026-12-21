import 'package:flutter/material.dart';
import 'chart_tools.dart';
import 'markets.dart';
import 'terminal_ui.dart';

class DrawingSettings extends StatefulWidget {
  const DrawingSettings({
    super.key,
    required this.drawing,
    required this.frames,
    required this.bars,
  });
  final ChartDrawing drawing;
  final List<String> frames;
  final List<Candle> bars;
  @override
  State<DrawingSettings> createState() => _DrawingSettingsState();
}

class _DrawingSettingsState extends State<DrawingSettings> {
  late final drawing = widget.drawing;
  late final metadata = <String, dynamic>{...?drawing.original};
  late int color = drawing.color;
  late double width = drawing.width;
  late String pattern = drawing.style;
  late bool locked = drawing.locked;
  late final label = TextEditingController(text: drawing.text);
  late final prices = [
    for (final point in drawing.points)
      TextEditingController(text: point.price.toString()),
  ];
  late final times = [
    for (final point in drawing.points)
      TextEditingController(text: point.time.toString()),
  ];
  late final levels = drawingFibSettings(drawing);
  late final levelValues = [
    for (final level in levels)
      TextEditingController(text: level['value'].toString()),
  ];
  late Set<String> visibleFrames = metadata['visibleTimeframes'] is List
      ? (metadata['visibleTimeframes'] as List).whereType<String>().toSet()
      : widget.frames.toSet();
  final rangeFields = <String, List<TextEditingController>>{};
  late final ranges = <String, Map<String, dynamic>>{
    if (metadata['visibilityRanges'] case final Map saved)
      for (final entry in saved.entries)
        if (entry.key is String && entry.value is Map)
          entry.key as String: Map<String, dynamic>.from(entry.value as Map),
  };
  int tab = 0;
  String? error;
  bool get fibonacci => drawing.tool.startsWith('fib');

  @override
  void dispose() {
    label.dispose();
    for (final controller in [
      ...prices,
      ...times,
      ...levelValues,
      ...rangeFields.values.expand((fields) => fields),
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  void submit() {
    for (final entry in rangeFields.entries) {
      if (!ranges.containsKey(entry.key)) continue;
      final low = int.tryParse(entry.value[0].text);
      final high = int.tryParse(entry.value[1].text);
      if (low == null ||
          high == null ||
          low < 1 ||
          high < low ||
          high > 100000) {
        setState(() {
          error =
              'Use a minimum and maximum interval from 1 to 100000, in ascending order.';
          tab = 3;
        });
        return;
      }
      ranges[entry.key]!.addAll({'min': low, 'max': high});
    }
    if (ranges.isNotEmpty)
      metadata['visibilityRanges'] = ranges;
    else
      metadata.remove('visibilityRanges');
    final points = <ChartPoint>[];
    for (var i = 0; i < prices.length; i++) {
      final price = double.tryParse(prices[i].text);
      final time = int.tryParse(times[i].text);
      if (price == null ||
          !price.isFinite ||
          time == null ||
          time.abs() > 8640000000000) {
        setState(() {
          error = 'Enter a valid price and UTC timestamp for each point.';
          tab = 2;
        });
        return;
      }
      points.add(ChartPoint(time, price));
    }
    if (fibonacci) {
      for (var i = 0; i < levels.length; i++) {
        final value = double.tryParse(levelValues[i].text);
        if (value == null || !value.isFinite || value.abs() > 10000) {
          setState(() {
            error = 'Use finite Fibonacci levels from -10000 to 10000.';
            tab = 0;
          });
          return;
        }
        levels[i]['value'] = value;
      }
      metadata['fibLevelStyles'] = levels;
      metadata['fibLevels'] = [
        for (final level in levels)
          if (level['enabled'] == true) level['value'],
      ];
    }
    metadata['visibleTimeframes'] = visibleFrames.toList();
    if (['fib', 'fib_ext'].contains(drawing.tool)) {
      final candidate = ChartDrawing(drawing.tool, points, original: metadata);
      if (levels.any(
        (level) => !drawingFibPrice(candidate, level['value'] as num).isFinite,
      )) {
        setState(() {
          error = 'These Fibonacci levels exceed the supported price range.';
          tab = 0;
        });
        return;
      }
    }
    Navigator.pop(
      context,
      ChartDrawing(
        drawing.tool,
        points,
        text: label.text,
        color: color,
        width: width,
        style: pattern,
        locked: locked,
        sessionId: drawing.sessionId,
        original: metadata,
      ),
    );
  }

  Widget section(String title, {String? subtitle}) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            color: TerminalColors.ink,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
        if (subtitle != null) ...[
          const SizedBox(height: 4),
          Text(
            subtitle,
            style: const TextStyle(
              color: TerminalColors.muted,
              fontSize: 12,
              height: 1.4,
            ),
          ),
        ],
      ],
    ),
  );

  Widget toggle(String text, String key, {bool initial = true}) =>
      CheckboxListTile(
        dense: true,
        visualDensity: VisualDensity.compact,
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        title: Text(text, style: const TextStyle(fontSize: 13)),
        value: metadata[key] as bool? ?? initial,
        onChanged: locked
            ? null
            : (value) => setState(() => metadata[key] = value),
      );

  Widget choice(
    String title,
    String key,
    List<String> values,
    String initial,
  ) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 7),
    child: Row(
      children: [
        Expanded(child: Text(title)),
        const SizedBox(width: 12),
        SizedBox(
          width: 142,
          child: DropdownButtonFormField<String>(
            initialValue: values.contains(metadata[key])
                ? metadata[key] as String
                : initial,
            isExpanded: true,
            decoration: const InputDecoration(
              contentPadding: EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 10,
              ),
            ),
            items: [
              for (final value in values)
                DropdownMenuItem(value: value, child: Text(value)),
            ],
            onChanged: locked
                ? null
                : (value) => setState(() => metadata[key] = value),
          ),
        ),
      ],
    ),
  );

  Widget colorButton(
    int value,
    ValueChanged<int> changed,
    String tooltip, {
    bool stroke = false,
  }) => PopupMenuButton<int>(
    popUpAnimationStyle: TerminalMotion.popup(context),
    enabled: !locked,
    tooltip: tooltip,
    onSelected: changed,
    itemBuilder: (_) => [
      for (final shade in const [
        0xff131722,
        0xff2962ff,
        0xff089981,
        0xfff23645,
        0xffff9800,
        0xff7c3aed,
        0xffec4899,
        0xff787b86,
      ])
        PopupMenuItem(
          value: shade,
          child: Row(
            children: [
              Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  color: Color(shade),
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: TerminalColors.line),
                ),
              ),
              const SizedBox(width: 12),
              Text('#${(shade & 0xffffff).toRadixString(16).padLeft(6, '0')}'),
            ],
          ),
        ),
    ],
    child: Container(
      width: stroke ? 76 : 44,
      height: 44,
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: TerminalColors.field,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: TerminalColors.line),
      ),
      child: Row(
        children: [
          Container(
            width: 22,
            height: 22,
            decoration: BoxDecoration(
              color: Color(value),
              borderRadius: BorderRadius.circular(3),
              border: Border.all(color: Colors.white24),
            ),
          ),
          if (stroke) ...[
            const SizedBox(width: 7),
            Expanded(
              child: CustomPaint(
                size: const Size(20, 22),
                painter: _DrawingStrokeSample(Color(value), width, pattern),
              ),
            ),
          ],
        ],
      ),
    ),
  );

  Widget opacityControl() => Row(
    children: [
      const Expanded(child: Text('Background opacity')),
      SizedBox(
        width: 150,
        child: Slider(
          value: ((metadata['fillOpacity'] as num?)?.toDouble() ?? .12).clamp(
            0,
            1,
          ),
          label:
              '${(((metadata['fillOpacity'] as num?)?.toDouble() ?? .12) * 100).round()}%',
          onChanged: locked
              ? null
              : (value) => setState(() => metadata['fillOpacity'] = value),
        ),
      ),
    ],
  );

  List<Widget> styleControls() => [
    section('Stroke'),
    if (supportsDrawing45(drawing.tool))
      toggle('Snap endpoints to 45 degrees', 'snap45', initial: false),
    Row(
      children: [
        const Expanded(child: Text('Line color')),
        colorButton(
          color,
          (value) => setState(() => color = value),
          'Drawing line color',
        ),
        const SizedBox(width: 8),
        SizedBox(
          width: 120,
          child: DropdownButtonFormField<String>(
            initialValue: pattern,
            isExpanded: true,
            decoration: const InputDecoration(
              contentPadding: EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 10,
              ),
            ),
            items: [
              for (final value in ['solid', 'dashed', 'dotted'])
                DropdownMenuItem(value: value, child: Text(value)),
            ],
            onChanged: locked
                ? null
                : (value) => setState(() => pattern = value!),
          ),
        ),
      ],
    ),
    const SizedBox(height: 8),
    Row(
      children: [
        const Text('Line width'),
        Expanded(
          child: Slider(
            value: width.clamp(1, 6),
            min: 1,
            max: 6,
            divisions: 10,
            label: '${width.toStringAsFixed(1)} px',
            onChanged: locked ? null : (value) => setState(() => width = value),
          ),
        ),
        SizedBox(
          width: 38,
          child: Text(
            '${width.toStringAsFixed(1)} px',
            style: const TextStyle(fontSize: 12, color: TerminalColors.muted),
          ),
        ),
      ],
    ),
    if (fibonacci) ...[
      toggle('Trend line', 'showTrendLine'),
      if (['fib', 'fib_ext'].contains(drawing.tool)) ...[
        toggle('Extend left', 'extendLeft', initial: false),
        toggle(
          'Extend right',
          'extendRight',
          initial: drawing.tool == 'fib_ext',
        ),
      ],
      section(
        'Fibonacci levels',
        subtitle:
            'Edit ratios and colors. Disabled levels stay in this drawing.',
      ),
      Padding(
        padding: const EdgeInsets.only(left: 44, right: 44, bottom: 4),
        child: Row(
          children: [
            const Expanded(
              child: Text(
                'RATIO',
                style: TextStyle(
                  fontSize: 10,
                  letterSpacing: .8,
                  color: TerminalColors.muted,
                ),
              ),
            ),
            const Text(
              'COLOR / STROKE',
              style: TextStyle(
                fontSize: 10,
                letterSpacing: .8,
                color: TerminalColors.muted,
              ),
            ),
          ],
        ),
      ),
      for (var i = 0; i < levels.length; i++)
        Padding(
          padding: const EdgeInsets.only(bottom: 7),
          child: Row(
            children: [
              SizedBox(
                width: 40,
                height: 44,
                child: Checkbox(
                  value: levels[i]['enabled'] == true,
                  onChanged: locked
                      ? null
                      : (value) => setState(() => levels[i]['enabled'] = value),
                ),
              ),
              Expanded(
                child: TextField(
                  controller: levelValues[i],
                  enabled: !locked,
                  key: ValueKey('fib-level-$i'),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                    signed: true,
                  ),
                  textInputAction: TextInputAction.next,
                  style: TextStyle(
                    color: levels[i]['enabled'] == true
                        ? TerminalColors.ink
                        : TerminalColors.muted,
                  ),
                  decoration: const InputDecoration(
                    hintText: 'Ratio',
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 12,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              colorButton(
                levels[i]['color'] as int,
                (value) => setState(() => levels[i]['color'] = value),
                'Level color $i',
                stroke: true,
              ),
              SizedBox(
                width: 40,
                height: 44,
                child: IconButton(
                  tooltip: 'Remove level $i',
                  onPressed: locked
                      ? null
                      : () => setState(() {
                          levels.removeAt(i);
                          final removed = levelValues.removeAt(i);
                          WidgetsBinding.instance.addPostFrameCallback(
                            (_) => removed.dispose(),
                          );
                        }),
                  icon: const Icon(
                    Icons.close,
                    size: 17,
                    color: TerminalColors.muted,
                  ),
                ),
              ),
            ],
          ),
        ),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: locked || levels.length >= 64
              ? null
              : () => setState(() {
                  levels.add({'value': 1.0, 'enabled': true, 'color': color});
                  levelValues.add(TextEditingController(text: '1'));
                }),
          icon: const Icon(Icons.add, size: 18),
          label: const Text('Add Fibonacci level'),
        ),
      ),
      section('Fill and labels'),
      toggle('Use one color', 'fibOneColor'),
      toggle('Background', 'showFill', initial: false),
      opacityControl(),
      if (['fib', 'fib_ext'].contains(drawing.tool)) ...[
        toggle('Reverse', 'reverseFib', initial: false),
        toggle('Prices', 'showPriceLabels'),
      ],
      toggle('Levels', 'showLevelLabels'),
      toggle('Coefficients as percents', 'fibPercent', initial: false),
      choice('Labels', 'fibLabelAlign', ['left', 'center', 'right'], 'left'),
      if (['fib', 'fib_ext'].contains(drawing.tool))
        toggle('Fib levels based on log scale', 'fibLog', initial: false),
    ],
    if (!fibonacci) ...[
      if (drawing.tool == 'cypher') ...[
        section('Pattern ratios'),
        toggle('Show measured ratios', 'showLevelLabels'),
      ],
      if (['hline', 'hray'].contains(drawing.tool))
        toggle('Price label', 'showPriceLabels'),
      if (drawing.tool == 'trendline') ...[
        toggle('Extend left', 'extendLeft', initial: false),
        toggle('Extend right', 'extendRight', initial: false),
      ],
      if (drawing.tool == 'channel') toggle('Midline', 'showMidline'),
      if (['rect', 'circle', 'triangle'].contains(drawing.tool)) ...[
        section('Fill'),
        toggle('Background', 'showFill', initial: false),
        opacityControl(),
      ],
    ],
  ];

  List<Widget> textControls() => [
    const SizedBox(height: 24),
    Row(
      children: [
        colorButton(
          metadata['textColor'] as int? ?? drawing.color,
          (value) => setState(() => metadata['textColor'] = value),
          'Text color',
        ),
        const SizedBox(width: 8),
        Expanded(
          child: DropdownButtonFormField<int>(
            initialValue: ((metadata['fontSize'] as num?)?.toInt() ?? 12).clamp(
              8,
              32,
            ),
            decoration: const InputDecoration(labelText: 'Font size'),
            items: [
              for (var i = 8; i <= 32; i++)
                DropdownMenuItem(value: i, child: Text('$i')),
            ],
            onChanged: locked
                ? null
                : (value) => setState(() => metadata['fontSize'] = value),
          ),
        ),
        const SizedBox(width: 8),
        _formatToggle('Bold', Icons.format_bold, 'textBold'),
        const SizedBox(width: 8),
        _formatToggle('Italic', Icons.format_italic, 'textItalic'),
      ],
    ),
    const SizedBox(height: 18),
    TextField(
      key: const ValueKey('drawing-text'),
      controller: label,
      enabled: !locked,
      maxLength: 500,
      minLines: 5,
      maxLines: 5,
      decoration: const InputDecoration(hintText: 'Add text'),
    ),
    const SizedBox(height: 12),
    choice('Text alignment', 'textAlign', ['left', 'center', 'right'], 'left'),
    choice('Vertical alignment', 'textVerticalAlign', [
      'top',
      'middle',
      'bottom',
    ], 'top'),
  ];

  Widget _formatToggle(String label, IconData icon, String key) {
    final selected = metadata[key] == true;
    return Tooltip(
      message: label,
      child: InkWell(
        onTap: locked ? null : () => setState(() => metadata[key] = !selected),
        borderRadius: BorderRadius.circular(7),
        child: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: selected
                ? TerminalColors.blue.withValues(alpha: .18)
                : TerminalColors.field,
            border: Border.all(
              color: selected ? TerminalColors.blue : TerminalColors.line,
            ),
            borderRadius: BorderRadius.circular(7),
          ),
          child: Icon(
            icon,
            size: 19,
            color: selected ? TerminalColors.ink : TerminalColors.muted,
          ),
        ),
      ),
    );
  }

  List<Widget> coordinateControls() => [
    section(
      'Anchor coordinates',
      subtitle:
          'Prices and UTC timestamps determine the exact anchor positions.',
    ),
    for (var i = 0; i < prices.length; i++)
      Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Row(
          children: [
            SizedBox(
              width: 40,
              child: Text(
                '#${i + 1}',
                style: const TextStyle(color: Color(0xffbdbdbd)),
              ),
            ),
            Expanded(
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: prices[i],
                      enabled: !locked,
                      key: ValueKey('drawing-price-$i'),
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                        signed: true,
                      ),
                      decoration: const InputDecoration(labelText: 'Price'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: times[i],
                      enabled: !locked,
                      key: ValueKey('drawing-time-$i'),
                      keyboardType: const TextInputType.numberWithOptions(
                        signed: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'UTC seconds',
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
  ];

  Widget intervalRange(String name, List<String> frames) {
    final maximum = drawingIntervalGroups.values
        .firstWhere((item) => item.$1 == name, orElse: () => (name, 100000))
        .$2;
    final fields = rangeFields.putIfAbsent(
      name,
      () => [
        TextEditingController(text: (ranges[name]?['min'] ?? 1).toString()),
        TextEditingController(
          text: (ranges[name]?['max'] ?? maximum).toString(),
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(name),
              value: frames.any(visibleFrames.contains),
              onChanged: locked
                  ? null
                  : (value) => setState(() {
                      if (value == true)
                        visibleFrames.addAll(frames);
                      else
                        visibleFrames.removeAll(frames);
                      ranges[name] = {
                        ...?ranges[name],
                        'enabled': value == true,
                      };
                    }),
            ),
          ),
          SizedBox(
            width: (MediaQuery.sizeOf(context).width * .3).clamp(100, 136),
            child: Column(
              children: [
                for (var i = 0; i < 2; i++)
                  Padding(
                    padding: EdgeInsets.only(top: i == 0 ? 0 : 8),
                    child: TextField(
                      key: ValueKey(
                        'visibility-$name-' + (i == 0 ? 'min' : 'max'),
                      ),
                      controller: fields[i],
                      enabled: !locked,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: i == 0 ? 'From' : 'To',
                      ),
                      onChanged: (_) => ranges.putIfAbsent(
                        name,
                        () => {'enabled': frames.any(visibleFrames.contains)},
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> visibilityControls() {
    String group(String frame) => switch (frame[frame.length - 1]) {
      's' => 'Seconds',
      'm' => 'Minutes',
      'h' => 'Hours',
      'D' => 'Days',
      'W' => 'Weeks',
      'M' => 'Months',
      _ => 'Other intervals',
    };
    final groups = <String, List<String>>{};
    for (final frame in widget.frames) {
      groups.putIfAbsent(group(frame), () => []).add(frame);
    }
    return [
      const SizedBox(height: 16),
      CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        title: const Text('All intervals'),
        value: widget.frames.every(visibleFrames.contains),
        onChanged: locked
            ? null
            : (value) => setState(() {
                visibleFrames = value! ? widget.frames.toSet() : {};
                ranges.clear();
                for (final entry in rangeFields.entries) {
                  entry.value[0].text = '1';
                  entry.value[1].text = drawingIntervalGroups.values
                      .firstWhere(
                        (item) => item.$1 == entry.key,
                        orElse: () => (entry.key, 100000),
                      )
                      .$2
                      .toString();
                }
              }),
      ),
      const Divider(),
      for (final entry in groups.entries) intervalRange(entry.key, entry.value),
      const Divider(),
      ExpansionTile(
        title: const Text('Specific intervals'),
        tilePadding: EdgeInsets.zero,
        childrenPadding: const EdgeInsets.only(bottom: 16),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final frame in widget.frames)
                FilterChip(
                  label: Text(frame),
                  selected: visibleFrames.contains(frame),
                  onSelected: locked
                      ? null
                      : (value) => setState(() {
                          if (value) {
                            visibleFrames.add(frame);
                          } else {
                            visibleFrames.remove(frame);
                          }
                        }),
                ),
            ],
          ),
        ],
      ),
    ];
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: terminalTheme().copyWith(
      scaffoldBackgroundColor: Colors.black,
      colorScheme: terminalTheme().colorScheme.copyWith(
        primary: const Color(0xffeeeeee),
        onPrimary: Colors.black,
        surface: Colors.black,
        onSurface: const Color(0xffbdbdbd),
        onSurfaceVariant: const Color(0xff858585),
        outline: const Color(0xff444444),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? const Color(0xffeeeeee)
              : Colors.transparent,
        ),
        checkColor: const WidgetStatePropertyAll(Colors.black),
        side: const BorderSide(color: Color(0xffbdbdbd), width: 1.2),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(3)),
      ),
      inputDecorationTheme: terminalTheme().inputDecorationTheme.copyWith(
        filled: false,
        border: const OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(7)),
          borderSide: BorderSide(color: Color(0xff444444)),
        ),
        enabledBorder: const OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(7)),
          borderSide: BorderSide(color: Color(0xff444444)),
        ),
        focusedBorder: const OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(7)),
          borderSide: BorderSide(color: Color(0xffeeeeee)),
        ),
      ),
    ),
    child: Material(
      color: Colors.black,
      child: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, bounds) {
            final screen = MediaQuery.sizeOf(context).height;
            final inset = MediaQuery.viewInsetsOf(context).bottom;
            final available = bounds.maxHeight.isFinite
                ? bounds.maxHeight
                : screen;
            final height = (available - inset).clamp(0.0, screen);
            return Padding(
              padding: EdgeInsets.only(bottom: inset),
              child: SizedBox(
                height: height,
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 8, 6, 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  drawingToolCatalog
                                      .firstWhere(
                                        (tool) => tool.id == drawing.tool,
                                      )
                                      .name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: locked ? 'Unlock' : 'Lock',
                            onPressed: () => setState(() => locked = !locked),
                            icon: Icon(
                              locked
                                  ? Icons.lock_outline
                                  : Icons.lock_open_outlined,
                              size: 20,
                            ),
                          ),
                          IconButton(
                            tooltip: 'Close drawing settings',
                            onPressed: () => Navigator.pop(context),
                            icon: const Icon(Icons.close, size: 21),
                          ),
                        ],
                      ),
                    ),
                    Row(
                      children: [
                        for (final (i, title) in [
                          'Style',
                          'Text',
                          'Coordinates',
                          'Visibility',
                        ].indexed)
                          Expanded(
                            child: Semantics(
                              selected: tab == i,
                              button: true,
                              child: InkWell(
                                onTap: () {
                                  FocusScope.of(context).unfocus();
                                  setState(() {
                                    tab = i;
                                    error = null;
                                  });
                                },
                                child: Container(
                                  height: 44,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    border: Border(
                                      bottom: BorderSide(
                                        color: tab == i
                                            ? TerminalColors.ink
                                            : TerminalColors.line,
                                        width: tab == i ? 2 : 1,
                                      ),
                                    ),
                                  ),
                                  child: Text(
                                    title,
                                    style: TextStyle(
                                      color: tab == i
                                          ? TerminalColors.ink
                                          : TerminalColors.muted,
                                      fontSize: 13,
                                      fontWeight: tab == i
                                          ? FontWeight.w600
                                          : FontWeight.w400,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    if (error != null)
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 9,
                        ),
                        color: const Color(0x1fff7b86),
                        child: Text(
                          error!,
                          style: const TextStyle(
                            color: Color(0xffff7b86),
                            fontSize: 12,
                          ),
                        ),
                      ),
                    Expanded(
                      child: ListView(
                        key: PageStorageKey('drawing-settings-$tab'),
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                        children: switch (tab) {
                          0 => styleControls(),
                          1 => textControls(),
                          2 => coordinateControls(),
                          _ => visibilityControls(),
                        },
                      ),
                    ),
                    const Divider(height: 1),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 8, 20, 8),
                      child: Row(
                        children: [
                          PopupMenuButton<String>(
                            tooltip: 'More drawing actions',
                            enabled: !locked,
                            onSelected: (value) {
                              if (value == 'delete')
                                Navigator.pop(context, 'delete');
                            },
                            itemBuilder: (_) => const [
                              PopupMenuItem(
                                value: 'delete',
                                child: Text('Delete drawing'),
                              ),
                            ],
                            child: const SizedBox(
                              width: 44,
                              height: 44,
                              child: Icon(Icons.more_horiz, size: 21),
                            ),
                          ),
                          const Spacer(),
                          OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xffeeeeee),
                              side: const BorderSide(color: Color(0xffbdbdbd)),
                            ),
                            onPressed: () => Navigator.pop(context),
                            child: const Text('Cancel'),
                          ),
                          const SizedBox(width: 8),
                          FilledButton(
                            style: FilledButton.styleFrom(
                              backgroundColor: const Color(0xffeeeeee),
                              foregroundColor: Colors.black,
                            ),
                            onPressed: submit,
                            child: const Text('Ok'),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    ),
  );
}

class _DrawingStrokeSample extends CustomPainter {
  const _DrawingStrokeSample(this.color, this.width, this.pattern);
  final Color color;
  final double width;
  final String pattern;
  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()
      ..color = color
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round;
    final y = size.height / 2;
    if (pattern == 'solid') {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), pen);
      return;
    }
    final dash = pattern == 'dotted' ? 1.0 : 5.0;
    for (var x = 0.0; x < size.width; x += dash + 4) {
      canvas.drawLine(
        Offset(x, y),
        Offset((x + dash).clamp(0, size.width), y),
        pen,
      );
    }
  }

  @override
  bool shouldRepaint(_DrawingStrokeSample old) =>
      color != old.color || width != old.width || pattern != old.pattern;
}
