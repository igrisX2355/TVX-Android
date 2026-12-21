part of 'main.dart';

const _drawingCard = surface;
const _drawingInk = TerminalColors.ink;
const _drawingMuted = muted;
const _favoritesGroup = 'Favorites';
const _forecastMeasurementGroup = 'Forecast & Measurement';

const _pickerGroups = <String>[
  'Tools',
  'Trend tools',
  'Gann and Fibonacci',
  'Patterns',
  _forecastMeasurementGroup,
  'Volume',
  'Shapes',
  'Brushes',
  'Annotations',
];

class _DrawingPicker extends StatefulWidget {
  const _DrawingPicker(
    this.pane,
    this.change, {
    required this.starred,
    required this.onToggleFavorite,
    this.initialGroup,
  });

  final _Pane pane;
  final ValueChanged<VoidCallback> change;
  final Set<String> starred;
  final ValueChanged<String> onToggleFavorite;
  final String? initialGroup;

  @override
  State<_DrawingPicker> createState() => _DrawingPickerState();
}

class _DrawingPickerState extends State<_DrawingPicker> {
  final search = TextEditingController();
  late Set<String> starred;
  String group = 'Trend tools';
  @override
  void initState() {
    super.initState();
    starred = Set.of(widget.starred);
    final initialGroup = widget.initialGroup;
    if (initialGroup == _favoritesGroup && starred.isNotEmpty) {
      group = _favoritesGroup;
    } else if (initialGroup == 'Forecasting' ||
        initialGroup == 'Measurement' ||
        initialGroup == _forecastMeasurementGroup) {
      group = _forecastMeasurementGroup;
    } else if (initialGroup != null && _pickerGroups.contains(initialGroup)) {
      group = initialGroup;
    }
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.pane;
    final query = search.text.trim().toLowerCase();
    final tools = drawingToolCatalog.where((tool) {
      if (query.isEmpty) {
        if (group == _favoritesGroup) {
          return starred.contains(tool.id);
        }
        if (group == _forecastMeasurementGroup) {
          return tool.group == 'Forecasting' || tool.group == 'Measurement';
        }
        return tool.group == group ||
            group == 'Tools' && tool.group == 'Measurement';
      }
      return tool.name.toLowerCase().contains(query) ||
          tool.group.toLowerCase().contains(query) ||
          _forecastMeasurementGroup.toLowerCase().contains(query) &&
              (tool.group == 'Forecasting' || tool.group == 'Measurement') ||
          (tool.id == 'pitchfork' && 'andrews pitchfork'.contains(query));
    }).toList();
    final height =
        72.0 + max(0, MediaQuery.textScalerOf(context).scale(12) - 12) * 2.5;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            Container(
              width: 32,
              height: 3,
              margin: const EdgeInsets.only(top: 12, bottom: 7),
              decoration: BoxDecoration(
                color: TerminalColors.muted,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 8, 4),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Drawings',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w600,
                        color: _drawingInk,
                        letterSpacing: -.3,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(context, 'objects'),
                    child: Text('Objects (${p.drawings.length})'),
                  ),
                  IconButton(
                    tooltip: 'Close drawing tools',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close, size: 21),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                controller: search,
                onChanged: (_) => setState(() {}),
                textInputAction: TextInputAction.search,
                style: const TextStyle(fontSize: 14, color: _drawingInk),
                decoration: InputDecoration(
                  hintText: 'Search drawing tools',
                  prefixIcon: const Icon(
                    Icons.search,
                    size: 21,
                    color: _drawingMuted,
                  ),
                  prefixIconConstraints: const BoxConstraints.tightFor(
                    width: 44,
                    height: 44,
                  ),
                  suffixIcon: search.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Clear search',
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: () => setState(search.clear),
                        ),
                ),
              ),
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(4, 8, 4, 10),
              child: Row(
                children: [
                  if (starred.isNotEmpty)
                    Builder(
                      builder: (tab) {
                        final selected =
                            query.isEmpty && group == _favoritesGroup;
                        return Semantics(
                          selected: selected,
                          child: TextButton(
                            style: TextButton.styleFrom(
                              minimumSize: const Size(0, 34),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              foregroundColor: selected
                                  ? _drawingInk
                                  : _drawingMuted,
                              backgroundColor: selected ? _drawingCard : null,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(7),
                              ),
                            ),
                            onPressed: () {
                              FocusScope.of(context).unfocus();
                              setState(() {
                                group = _favoritesGroup;
                                search.clear();
                              });
                              Scrollable.ensureVisible(
                                tab,
                                alignment: .5,
                                duration: TerminalMotion.duration(
                                  context,
                                  TerminalMotion.exit,
                                ),
                              );
                            },
                            child: const Text(
                              _favoritesGroup,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  for (final name in _pickerGroups)
                    Builder(
                      builder: (tab) {
                        final selected = query.isEmpty && group == name;
                        return Semantics(
                          selected: selected,
                          child: TextButton(
                            style: TextButton.styleFrom(
                              minimumSize: const Size(0, 34),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              foregroundColor: selected
                                  ? _drawingInk
                                  : _drawingMuted,
                              backgroundColor: selected ? _drawingCard : null,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(7),
                              ),
                            ),
                            onPressed: () {
                              FocusScope.of(context).unfocus();
                              setState(() {
                                group = name;
                                search.clear();
                              });
                              Scrollable.ensureVisible(
                                tab,
                                alignment: .5,
                                duration: TerminalMotion.duration(
                                  context,
                                  TerminalMotion.exit,
                                ),
                              );
                            },
                            child: Text(
                              name,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: tools.isEmpty
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.search_off_outlined,
                              color: _drawingMuted,
                              size: 30,
                            ),
                            SizedBox(height: 12),
                            Text(
                              'No drawings found',
                              style: TextStyle(color: _drawingMuted),
                            ),
                          ],
                        ),
                      ),
                    )
                  : CustomScrollView(
                      key: PageStorageKey(
                        'drawing-tools-${query.isEmpty ? group : 'search'}',
                      ),
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      slivers: [
                        if (query.isEmpty && group == 'Tools')
                          SliverPadding(
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                            sliver: SliverToBoxAdapter(
                              child: Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                children: [
                                  for (final (label, value, action)
                                      in <(String, bool, VoidCallback)>[
                                        (
                                          'Magnet',
                                          p.magnet,
                                          () => p.magnet = !p.magnet,
                                        ),
                                        (
                                          'Keep drawing',
                                          p.keepDrawing,
                                          () => p.keepDrawing = !p.keepDrawing,
                                        ),
                                        (
                                          'Lock all',
                                          p.locked,
                                          () => p.locked = !p.locked,
                                        ),
                                        (
                                          'Hide all',
                                          p.hideDrawings,
                                          () =>
                                              p.hideDrawings = !p.hideDrawings,
                                        ),
                                      ])
                                    FilterChip(
                                      label: Text(label),
                                      selected: value,
                                      onSelected: (_) {
                                        widget.change(() {
                                          action();
                                          if (p.locked || p.hideDrawings) {
                                            p.drawing = false;
                                          }
                                        });
                                        setState(() {});
                                      },
                                    ),
                                ],
                              ),
                            ),
                          ),
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                          sliver: SliverLayoutBuilder(
                            builder: (context, constraints) {
                              final columns = constraints.crossAxisExtent >= 560
                                  ? 5
                                  : constraints.crossAxisExtent >= 420
                                  ? 4
                                  : 3;
                              return SliverGrid(
                                gridDelegate:
                                    SliverGridDelegateWithFixedCrossAxisCount(
                                      crossAxisCount: columns,
                                      mainAxisExtent: height,
                                      mainAxisSpacing: 8,
                                      crossAxisSpacing: 8,
                                    ),
                                delegate: SliverChildBuilderDelegate((
                                  context,
                                  i,
                                ) {
                                  final tool = tools[i];
                                  return _DrawingTile(
                                    tool,
                                    tool.id == 'crosshair'
                                        ? p.crosshair
                                        : p.drawing && p.drawingTool == tool.id,
                                    starred.contains(tool.id),
                                    () {
                                      setState(() {
                                        if (!starred.add(tool.id)) {
                                          starred.remove(tool.id);
                                        }
                                        if (group == _favoritesGroup &&
                                            starred.isEmpty) {
                                          group = 'Trend tools';
                                        }
                                      });
                                      widget.onToggleFavorite(tool.id);
                                    },
                                  );
                                }, childCount: tools.length),
                              );
                            },
                          ),
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DrawingTile extends StatelessWidget {
  const _DrawingTile(
    this.tool,
    this.selected,
    this.starred,
    this.onToggleFavorite,
  );
  final DrawingToolDefinition tool;
  final bool selected;
  final bool starred;
  final VoidCallback onToggleFavorite;

  @override
  Widget build(BuildContext context) {
    final ink = selected ? accent : _drawingInk;
    return Semantics(
      selected: selected,
      button: true,
      child: _ToolPress(
        child: Material(
          color: selected ? accent.withValues(alpha: .12) : _drawingCard,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(color: selected ? accent : TerminalColors.line),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            children: [
              InkWell(
                onTap: () => Navigator.pop(context, tool.id),
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _DrawingGlyph(tool.id, ink),
                      const SizedBox(height: 5),
                      Flexible(
                        child: LayoutBuilder(
                          builder: (_, bounds) => FittedBox(
                            fit: BoxFit.scaleDown,
                            child: SizedBox(
                              width: bounds.maxWidth,
                              child: Text(
                                tool.name,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 12,
                                  height: 1.2,
                                  color: ink,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Positioned(
                top: 0,
                right: 0,
                child: IconButton(
                  tooltip: starred
                      ? 'Remove ${tool.name} from favorites'
                      : 'Add ${tool.name} to favorites',
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints.tightFor(
                    width: 34,
                    height: 34,
                  ),
                  padding: EdgeInsets.zero,
                  onPressed: onToggleFavorite,
                  icon: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 130),
                    transitionBuilder: (child, animation) => FadeTransition(
                      opacity: animation,
                      child: ScaleTransition(scale: animation, child: child),
                    ),
                    child: Icon(
                      starred ? Icons.star_rounded : Icons.star_border_rounded,
                      key: ValueKey(starred),
                      color: starred ? accent : _drawingMuted,
                      size: 17,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DrawingGlyph extends StatelessWidget {
  const _DrawingGlyph(this.id, this.ink);
  final String id;
  final Color ink;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: const Size.square(28),
    painter: _DrawingGlyphPainter(id, ink),
  );
}

class _DrawingGlyphPainter extends CustomPainter {
  const _DrawingGlyphPainter(this.id, this.ink);
  final String id;
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()
      ..color = ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.65
      ..strokeJoin = StrokeJoin.round;
    final fill = Paint()..color = _drawingCard;
    void line(double x, double y, double u, double v) =>
        canvas.drawLine(Offset(x, y), Offset(u, v), pen);
    void node(double x, double y) {
      final center = Offset(x, y);
      canvas.drawCircle(center, 2.1, fill);
      canvas.drawCircle(center, 2.1, pen);
    }

    void segment(double x, double y, double u, double v) {
      line(x, y, u, v);
      node(x, y);
      node(u, v);
    }

    void box(double x, double y, double w, double h, [double radius = 0]) =>
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x, y, w, h),
            Radius.circular(radius),
          ),
          pen,
        );
    void stroke(List<Offset> path) =>
        canvas.drawPath(Path()..addPolygon(path, false), pen);

    switch (id) {
      case 'trendline':
        segment(4, 24, 24, 4);
      case 'ray':
        line(5, 23, 26, 2);
        node(5, 23);
        node(14, 14);
      case 'info_line':
        segment(5, 22, 22, 5);
        box(16, 17, 9, 7, 2);
      case 'extended':
        line(2, 26, 26, 2);
        node(10, 18);
        node(19, 9);
      case 'trend_angle':
        line(4, 24, 26, 24);
        canvas.drawArc(
          const Rect.fromLTRB(-7, 13, 15, 35),
          -pi / 4,
          pi / 4,
          false,
          pen,
        );
        segment(4, 24, 24, 4);
      case 'hline':
      case 'vline':
      case 'crossline':
        if (id != 'vline') line(2, 14, 26, 14);
        if (id != 'hline') line(14, 2, 14, 26);
        node(14, 14);
      case 'hray':
        line(5, 14, 27, 14);
        node(5, 14);
      case 'channel':
        segment(5, 20, 20, 5);
        line(11, 27, 27, 11);
        node(19, 19);
      case 'regression':
        stroke(const [
          Offset(5, 11),
          Offset(23, 2),
          Offset(23, 17),
          Offset(5, 26),
          Offset(5, 11),
        ]);
        segment(5, 18.5, 23, 9.5);
      case 'flat_top_bottom':
        segment(4, 14, 24, 4);
        segment(4, 24, 24, 24);
      case 'disjoint_channel':
        segment(4, 10, 24, 3);
        segment(4, 18, 24, 25);
      case 'pitchfork':
        line(4, 11, 14, 1);
        line(4, 24, 21, 7);
        line(17, 24, 27, 14);
        segment(4, 11, 17, 24);
        node(4, 24);
      case 'schiff_pitchfork':
      case 'modified_schiff_pitchfork':
        final modified = id == 'modified_schiff_pitchfork';
        final left = modified ? 7.0 : 6.0;
        line(left, 11, left + 9, 2);
        line(modified ? 6 : 8, modified ? 23 : 21, 21, 8);
        line(18, 23, 27, 14);
        segment(3, 23, 18, 23);
        segment(left, 11, 18, 23);
      case 'inside_pitchfork':
        line(7, 24, 15.5, 1);
        line(17, 19, 21, 6);
        line(23, 24, 27, 10);
        segment(4, 24, 23, 24);
        segment(11, 15, 23, 24);
      case 'crosshair':
        canvas.drawCircle(const Offset(14, 14), 8, pen);
        for (final start in [1.0, 19.0]) {
          line(start, 14, start + 8, 14);
          line(14, start, 14, start + 8);
        }
      case 'arrow':
        line(4, 24, 24, 4);
        stroke(const [Offset(12, 4), Offset(24, 4), Offset(24, 16)]);
      case 'fib':
      case 'fib_ext':
        for (final y in [4.0, 9.0, 13.0, 16.0, 22.0]) {
          line(id == 'fib' ? 3 : 13, y, 26, y);
        }
        segment(3, 24, id == 'fib' ? 24 : 10, 4);
        if (id == 'fib_ext') segment(10, 4, 14, 16);
      case 'fib_fan':
        for (final y in [2.0, 10.0, 15.0, 20.0, 24.0]) {
          line(3, 24, 26, y);
        }
        node(3, 24);
      case 'fib_channel':
        line(3, 20, 25, 7);
        line(3, 25, 25, 12);
        line(3, 15, 25, 2);
        node(3, 20);
      case 'fib_time_zone':
        for (final x in [4.0, 10.0, 16.0, 22.0]) line(x, 3, x, 25);
        node(4, 14);
      case 'gann_fan':
        for (final y in [3.0, 8.0, 14.0, 20.0, 25.0]) line(4, 24, 25, y);
        node(4, 24);
      case 'circle':
      case 'fib_circle':
        canvas.drawCircle(const Offset(14, 14), 11, pen);
        if (id == 'fib_circle') {
          canvas.drawCircle(const Offset(14, 14), 7, pen);
          canvas.drawCircle(const Offset(14, 14), 3, pen);
        }
      case 'gann_box':
      case 'gann_square':
      case 'rect':
        box(3, 4, 22, 20);
        if (id == 'gann_box' || id == 'gann_square') {
          line(3, 4, 25, 24);
          line(3, 24, 25, 4);
          line(14, 4, 14, 24);
          line(3, 14, 25, 14);
        }
        node(3, 4);
        node(25, 24);
      case 'triangle':
        stroke(const [
          Offset(3, 23),
          Offset(14, 4),
          Offset(25, 23),
          Offset(3, 23),
        ]);
        node(3, 23);
        node(14, 4);
        node(25, 23);
      case 'triangle_pattern':
        segment(3, 5, 25, 19);
        segment(3, 23, 25, 9);
      case 'cypher':
        stroke(const [
          Offset(2, 19),
          Offset(8, 5),
          Offset(14, 21),
          Offset(20, 8),
          Offset(26, 24),
        ]);
        for (final point in const [
          Offset(2, 19),
          Offset(8, 5),
          Offset(14, 21),
          Offset(20, 8),
          Offset(26, 24),
        ]) {
          node(point.dx, point.dy);
        }
      case 'three_drives':
        stroke(const [
          Offset(2, 22),
          Offset(7, 6),
          Offset(11, 20),
          Offset(16, 4),
          Offset(20, 18),
          Offset(25, 3),
          Offset(27, 23),
        ]);
        for (final point in const [
          Offset(2, 22),
          Offset(7, 6),
          Offset(11, 20),
          Offset(16, 4),
          Offset(20, 18),
          Offset(25, 3),
          Offset(27, 23),
        ]) {
          node(point.dx, point.dy);
        }
      case 'forecast':
        segment(4, 21, 24, 7);
        line(4, 21, 24, 21);
      case 'bars_pattern':
        box(3, 7, 9, 15);
        box(16, 7, 9, 15);
        line(12, 14, 16, 14);
        line(14, 12, 16, 14);
        line(14, 16, 16, 14);
      case 'ghost_feed':
        stroke(const [
          Offset(3, 22),
          Offset(9, 8),
          Offset(15, 18),
          Offset(21, 5),
          Offset(26, 12),
        ]);
        pen.color = ink.withValues(alpha: .45);
        line(15, 18, 26, 25);
      case 'projection':
        box(3, 8, 10, 12);
        box(15, 4, 10, 12);
        line(13, 8, 15, 4);
        line(13, 20, 15, 16);
      case 'sector':
        canvas.drawArc(
          const Rect.fromLTRB(4, 4, 26, 26),
          -pi / 2,
          pi * .72,
          false,
          pen,
        );
        line(15, 15, 15, 4);
        line(15, 15, 25, 11);
        node(15, 15);
      case 'long_position':
      case 'short_position':
        box(3, 3, 22, 22);
        final up = id == 'long_position';
        final y = up ? 18.0 : 10.0;
        line(3, y, 25, y);
        line(14, y, 14, 28 - y);
        line(10, 14, 14, 28 - y);
        line(18, 14, 14, 28 - y);
      case 'anchored_vp':
        line(4, 2, 4, 26);
        for (final (i, x) in [12.0, 21.0, 16.0, 26.0, 20.0, 10.0].indexed) {
          final y = 4.0 + 4 * i;
          line(4, y, x, y);
        }
      case 'anchored_vwap':
        canvas.drawPath(
          Path()
            ..moveTo(4, 23)
            ..cubicTo(6, -6, 16, 28, 25, 3),
          pen,
        );
        node(4, 23);
      case 'date_range':
      case 'price_range':
        if (id == 'price_range') {
          canvas.translate(28, 0);
          canvas.rotate(pi / 2);
        }
        line(3, 4, 3, 24);
        line(25, 4, 25, 24);
        line(3, 14, 25, 14);
        for (final y in [10.0, 18.0]) {
          line(3, 14, 7, y);
          line(25, 14, 21, y);
        }
      case 'measure':
        canvas.translate(14, 14);
        canvas.rotate(-pi / 4);
        box(-13, -5, 26, 10);
        for (var i = -2; i <= 2; i++) {
          line(i * 4.0, -5, i * 4.0, i.isEven ? 0 : -2);
        }
      case 'text':
        line(5, 4, 23, 4);
        line(14, 4, 14, 24);
        line(10, 24, 18, 24);
      case 'callout':
        stroke(const [
          Offset(3, 3),
          Offset(25, 3),
          Offset(25, 18),
          Offset(13, 18),
          Offset(6, 25),
          Offset(6, 18),
          Offset(3, 18),
          Offset(3, 3),
        ]);
        line(7, 8, 21, 8);
        line(7, 13, 16, 13);
      case 'brush':
      case 'highlighter':
        if (id == 'highlighter') pen.strokeWidth = 5;
        canvas.drawPath(
          Path()
            ..moveTo(3, 23)
            ..cubicTo(18, -22, 5, 44, 25, 5),
          pen,
        );
      default:
        final vertices = switch (id) {
          'abcd' => const [
            Offset(3, 23),
            Offset(10, 9),
            Offset(16, 17),
            Offset(25, 4),
          ],
          'xabcd' => const [
            Offset(3, 22),
            Offset(8, 5),
            Offset(14, 19),
            Offset(20, 9),
            Offset(25, 24),
          ],
          'head_shoulders' => const [
            Offset(1, 22),
            Offset(5, 10),
            Offset(10, 17),
            Offset(14, 3),
            Offset(18, 17),
            Offset(23, 10),
            Offset(27, 22),
          ],
          'elliott_wave' => const [
            Offset(1, 25),
            Offset(6, 15),
            Offset(10, 21),
            Offset(16, 6),
            Offset(20, 12),
            Offset(26, 2),
          ],
          _ => const [Offset(4, 21), Offset(12, 6), Offset(24, 17)],
        };
        stroke(vertices);
        if (id == 'path') {
          for (final v in vertices) {
            node(v.dx, v.dy);
          }
        }
    }
  }

  @override
  bool shouldRepaint(_DrawingGlyphPainter oldDelegate) =>
      id != oldDelegate.id || ink != oldDelegate.ink;
}
