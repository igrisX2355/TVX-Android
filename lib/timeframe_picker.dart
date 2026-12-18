import 'package:flutter/material.dart';

import 'terminal_ui.dart';

class TimeframePicker extends StatefulWidget {
  const TimeframePicker({
    super.key,
    required this.choices,
    required this.current,
    required this.starred,
    required this.onToggleStar,
  });

  final List<String> choices;
  final String current;
  final Set<String> starred;
  final ValueChanged<String> onToggleStar;

  @override
  State<TimeframePicker> createState() => _TimeframePickerState();
}

enum _FrameGroup { seconds, minutes, hours, days }

extension on _FrameGroup {
  String get label => switch (this) {
    _FrameGroup.seconds => 'Seconds',
    _FrameGroup.minutes => 'Minutes',
    _FrameGroup.hours => 'Hours',
    _FrameGroup.days => 'Days+',
  };
}

_FrameGroup _groupOf(String frame) {
  final trimmed = frame.trim();
  if (trimmed.endsWith('M')) return _FrameGroup.days;
  final unit = trimmed.isEmpty
      ? ''
      : trimmed.substring(trimmed.length - 1).toLowerCase();
  return switch (unit) {
    's' => _FrameGroup.seconds,
    'm' => _FrameGroup.minutes,
    'h' => _FrameGroup.hours,
    _ => _FrameGroup.days,
  };
}

class _TimeframePickerState extends State<TimeframePicker> {
  late _FrameGroup _selectedGroup;
  late Set<String> _starred;

  @override
  void initState() {
    super.initState();
    _selectedGroup = _groupOf(widget.current);
    _starred = Set.of(widget.starred);
    if (!widget.choices.any((frame) => _groupOf(frame) == _selectedGroup)) {
      _selectedGroup = _FrameGroup.values.firstWhere(
        (group) => widget.choices.any((frame) => _groupOf(frame) == group),
        orElse: () => _FrameGroup.minutes,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final groups = _FrameGroup.values
        .where(
          (group) => widget.choices.any((frame) => _groupOf(frame) == group),
        )
        .toList(growable: false);
    final frames = widget.choices
        .where((frame) => _groupOf(frame) == _selectedGroup)
        .toList(growable: false);
    final favorites = widget.choices.where(_starred.contains).toList();
    return SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final maxHeight = MediaQuery.sizeOf(context).height * .72;
          final columns = (constraints.maxWidth / 128).floor().clamp(2, 4);
          return SizedBox(
            height: maxHeight.clamp(0.0, constraints.maxHeight).toDouble(),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Timeframe',
                          style: TextStyle(
                            color: TerminalColors.ink,
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close timeframe picker',
                        onPressed: () => Navigator.maybePop(context),
                        icon: const Icon(
                          Icons.close,
                          color: TerminalColors.muted,
                        ),
                      ),
                    ],
                  ),
                  if (favorites.isNotEmpty) ...[
                    const Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'FAVORITES',
                        style: TextStyle(
                          color: TerminalColors.muted,
                          fontSize: 10,
                          letterSpacing: .8,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 38,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: favorites.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 7),
                        itemBuilder: (_, index) =>
                            _choiceChip(favorites[index], compact: true),
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final group in groups) ...[
                          if (group != groups.first) const SizedBox(width: 8),
                          _groupChip(group),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: AnimatedSwitcher(
                      duration: TerminalMotion.duration(
                        context,
                        TerminalMotion.fast,
                      ),
                      switchInCurve: TerminalMotion.enterCurve,
                      switchOutCurve: TerminalMotion.exitCurve,
                      child: GridView.builder(
                        key: ValueKey(_selectedGroup),
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: columns,
                          mainAxisSpacing: 8,
                          crossAxisSpacing: 8,
                          childAspectRatio: 2.15,
                        ),
                        itemCount: frames.length,
                        itemBuilder: (_, index) => _choiceChip(frames[index]),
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
  }

  Widget _groupChip(_FrameGroup group) {
    final selected = group == _selectedGroup;
    return Semantics(
      button: true,
      selected: selected,
      label: '${group.label} timeframes',
      child: Material(
        color: selected
            ? TerminalColors.blue.withValues(alpha: .16)
            : TerminalColors.field,
        shape: StadiumBorder(
          side: BorderSide(
            color: selected ? TerminalColors.blue : TerminalColors.line,
          ),
        ),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: () => setState(() => _selectedGroup = group),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Text(
              group.label,
              style: TextStyle(
                color: selected ? TerminalColors.blue : TerminalColors.muted,
                fontSize: 12,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _choiceChip(String frame, {bool compact = false}) {
    final selected = frame == widget.current;
    final starred = _starred.contains(frame);
    return Semantics(
      button: true,
      selected: selected,
      label: '$frame timeframe${selected ? ', current' : ''}',
      child: Material(
        color: selected
            ? TerminalColors.blue.withValues(alpha: .16)
            : TerminalColors.field,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(
            color: selected ? TerminalColors.blue : TerminalColors.line,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => Navigator.pop(context, frame),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 6),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (selected) ...[
                  const Icon(Icons.check, size: 15, color: TerminalColors.blue),
                  const SizedBox(width: 4),
                ],
                Text(
                  frame,
                  style: TextStyle(
                    color: selected ? TerminalColors.blue : TerminalColors.ink,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    fontSize: 13,
                  ),
                ),
                if (!compact)
                  SizedBox(
                    width: 38,
                    height: 38,
                    child: IconButton(
                      tooltip: starred
                          ? 'Remove $frame from favorites'
                          : 'Add $frame to favorites',
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      onPressed: () {
                        setState(() {
                          if (!_starred.add(frame)) _starred.remove(frame);
                        });
                        widget.onToggleStar(frame);
                      },
                      icon: Icon(
                        starred
                            ? Icons.star_rounded
                            : Icons.star_border_rounded,
                        size: 16,
                        color: starred
                            ? TerminalColors.blue
                            : TerminalColors.muted,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
