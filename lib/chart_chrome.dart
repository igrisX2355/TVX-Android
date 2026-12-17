part of 'main.dart';

class _ToolGlyph extends CustomPainter {
  const _ToolGlyph(this.name, this.color);
  final String name;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.55
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    void line(double x, double y, double u, double v) =>
        canvas.drawLine(Offset(x, y), Offset(u, v), pen);
    switch (name) {
      case 'Drawing tools':
        canvas.drawPath(
          Path()
            ..moveTo(3, 17)
            ..lineTo(16, 4)
            ..quadraticBezierTo(18, 2, 20, 4)
            ..quadraticBezierTo(22, 6, 20, 8)
            ..lineTo(7, 21)
            ..lineTo(2, 22)
            ..close(),
          pen,
        );
        line(14, 6, 18, 10);
        line(14, 21, 22, 21);
      case 'Indicators':
        line(3, 21, 3, 15);
        line(9, 21, 9, 11);
        line(15, 21, 15, 15);
        line(21, 21, 21, 9);
        canvas.drawPath(
          Path()
            ..moveTo(2, 10)
            ..lineTo(9, 4)
            ..lineTo(15, 9)
            ..lineTo(22, 2),
          pen,
        );
      case 'Trade' || 'Backtest order':
        canvas.drawPath(
          Path()
            ..moveTo(2, 18)
            ..lineTo(9, 9)
            ..lineTo(14, 15)
            ..lineTo(22, 4),
          pen,
        );
        line(16, 4, 22, 4);
        line(22, 4, 22, 10);
      case 'Undo drawing' || 'Redo drawing':
        if (name == 'Redo drawing') {
          canvas.translate(24, 0);
          canvas.scale(-1, 1);
        }
        canvas.drawPath(
          Path()
            ..moveTo(9, 4)
            ..lineTo(3, 10)
            ..lineTo(9, 16)
            ..moveTo(3, 10)
            ..lineTo(13, 10)
            ..quadraticBezierTo(21, 10, 21, 19),
          pen,
        );
      case 'Magnet':
        canvas.drawPath(
          Path()
            ..moveTo(3, 20)
            ..lineTo(3, 11)
            ..arcToPoint(const Offset(21, 11), radius: const Radius.circular(9))
            ..lineTo(21, 20)
            ..lineTo(16, 20)
            ..lineTo(16, 11)
            ..arcToPoint(
              const Offset(8, 11),
              radius: const Radius.circular(4),
              clockwise: false,
            )
            ..lineTo(8, 20)
            ..close(),
          pen,
        );
        line(3, 15, 8, 15);
        line(16, 15, 21, 15);
      case 'Fullscreen':
        for (int i = 0; i < 4; i++) {
          canvas.drawPath(
            Path()
              ..moveTo(3, 9)
              ..lineTo(3, 3)
              ..lineTo(9, 3),
            pen,
          );
          canvas.translate(24, 0);
          canvas.rotate(pi / 2);
        }
      case 'More chart tools':
        pen.style = PaintingStyle.fill;
        for (final x in [4.0, 12.0, 20.0]) {
          canvas.drawCircle(Offset(x, 12), 1.65, pen);
        }
    }
  }

  @override
  bool shouldRepaint(_ToolGlyph old) => old.name != name || old.color != color;
}

class _NavIcon extends StatelessWidget {
  const _NavIcon(this.index, this.selected, {required this.size});
  final int index;
  final bool selected;
  final double size;

  @override
  Widget build(BuildContext context) {
    final color = selected ? Colors.white : const Color(0xffcecece);
    if (index == 1) {
      return Container(
        width: size - 2,
        height: size - 2,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: color, width: 1.6),
          color: selected ? color : null,
        ),
        child: Icon(
          Icons.show_chart,
          size: size * .74,
          color: selected ? Colors.black : color,
        ),
      );
    }
    return Icon(
      switch (index) {
        0 => selected ? Icons.bookmark : Icons.bookmark_outline,
        2 => selected ? Icons.explore : Icons.explore_outlined,
        _ => Icons.menu,
      },
      color: color,
      size: size,
    );
  }
}

extension _ChartChrome on _TerminalState {
  Widget _railIcon(String name, IconData icon) {
    if (!const {
          'Drawing tools',
          'Indicators',
          'Trade',
          'Backtest order',
          'Undo drawing',
          'Redo drawing',
          'More chart tools',
          'Magnet',
          'Fullscreen',
        }.contains(name) ||
        (name == 'Drawing tools' && p.selectedDrawing != null) ||
        (name == 'Fullscreen' && full)) {
      return Icon(icon);
    }
    return Builder(
      builder: (ctx) => CustomPaint(
        size: const Size.square(24),
        painter: _ToolGlyph(name, IconTheme.of(ctx).color ?? Colors.white),
      ),
    );
  }
}

Future<ByteData> chartPng(RenderRepaintBoundary boundary) async {
  final scale = min(3.0, 3200 / boundary.size.longestSide);
  final shot = await boundary.toImage(pixelRatio: scale);
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)
    ..drawImage(shot, Offset.zero, Paint())
    ..scale(scale);
  final mark = TextPainter(
    text: const TextSpan(
      text: 'TVX PRO',
      style: TextStyle(
        color: Color(0x4d101217),
        fontFamily: 'Roboto',
        fontSize: 15,
        fontWeight: FontWeight.w800,
        letterSpacing: 1.1,
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
  mark.paint(canvas, Offset(42, shot.height / scale - 47 - mark.height / 2));
  mark.dispose();
  final picture = recorder.endRecording();
  final image = picture.toImageSync(shot.width, shot.height);
  picture.dispose();
  shot.dispose();
  try {
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    if (png == null) throw StateError('PNG encoding failed');
    return png;
  } finally {
    image.dispose();
  }
}

extension _ChartLegend on _TerminalState {
  Widget _symbolRoller() {
    final markets = {
      for (final m in [...watch, p.m]) m.key: m,
    }.values.toList();
    return _SymbolWheel(
      markets: markets,
      selected: p.m.key,
      enabled: !choosing && !replay,
      onSearch: search,
      onChanged: (market) {
        if (market.key != p.m.key) open(market);
      },
    );
  }

  Widget _legend(_Pane item, List<Candle> bars) {
    final m = item.m;
    final price = bars.last.close;
    final prev = bars.length > 1 ? bars[bars.length - 2].close : bars.last.open;
    final delta = price - prev;
    final sign = delta > 0 ? '+' : '';
    final description =
        '${price.toStringAsFixed(m.decimals)}  $sign${delta.toStringAsFixed(m.decimals)}${prev == 0 ? '' : ' ($sign${(100 * delta / prev.abs()).toStringAsFixed(2)}%)'}';
    final studies = <String, String>{
      for (final d in indicatorCatalog)
        if (item.activeIndicators.contains(d.id))
          d.id: studyLabel(d, item.inputs),
      if (item.pine)
        'pine':
            [
              ...item.plots.values,
              ...item.panelPlots.values,
            ].whereType<PineSeries>().firstOrNull?.title ??
            'Pine Script',
    };
    const ink = Color(0xff131313);
    Widget chip(String label, String tip, VoidCallback action) => Tooltip(
      message: tip,
      child: GestureDetector(
        onTap: action,
        child: Container(
          height: 28,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          decoration: BoxDecoration(
            border: Border.all(color: const Color(0xffdedede)),
            color: Colors.white,
            borderRadius: BorderRadius.circular(4),
          ),
          child: Text(
            label,
            style: const TextStyle(
              color: ink,
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ),
    );
    return LayoutBuilder(
      builder: (context, box) {
        final compact = box.maxWidth < 300 || box.maxHeight < 175;
        final expanded =
            !compact && !item.crosshair && !item.drawing && !choosing;
        final maxRows = max(0, min(4, (box.maxHeight - 134) ~/ 30));
        return Stack(
          children: [
            Positioned(
              top: 4,
              left: 8,
              right: 5,
              child: Row(
                children: [
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: replay || choosing ? null : search,
                      child: Row(
                        children: [
                          badge(m, size: 18),
                          const SizedBox(width: 5),
                          Expanded(
                            child: Text(
                              compact
                                  ? '${m.symbol} ${_chartFrame(item)}'
                                  : '${m.name}  \u00b7  ${_chartFrame(item)}  \u00b7  ${item.offline ? 'CSV' : providerLabel(m.provider)}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: ink,
                                backgroundColor: Colors.white.withValues(
                                  alpha: .88,
                                ),
                                fontSize: compact ? 12 : 16,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (!compact && item == p) ...[
                    if (!replay && !choosing && !_capturing) ...[
                      chip('Backtest', 'Start backtest', selectReplay),
                      const SizedBox(width: 4),
                    ],
                    chip(
                      switch (item.scaleMode) {
                        ScaleMode.percent => '%',
                        ScaleMode.log => 'Log',
                        _ =>
                          m.category == 'Forex' && m.symbol.length == 6
                              ? m.symbol.substring(3)
                              : 'Price',
                      },
                      'Scale mode',
                      scaleMode,
                    ),
                  ],
                ],
              ),
            ),
            if (!compact)
              Positioned(
                top: 33,
                left: 8,
                right: 70,
                child: IgnorePointer(
                  child: Text(
                    description,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: ink,
                      backgroundColor: Color(0xe6ffffff),
                      fontSize: 13,
                    ),
                  ),
                ),
              ),
            if (expanded && studies.isNotEmpty && maxRows > 0)
              Positioned(
                top: 54,
                left: 8,
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: box.maxWidth * .55),
                  child: AnimatedSize(
                    alignment: Alignment.topLeft,
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 160),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (!item.collapsed)
                          for (final e in studies.entries.take(maxRows))
                            Container(
                              height: 29,
                              color: const Color(0xcfffffff),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Flexible(
                                    child: GestureDetector(
                                      onTap: e.key == 'pine'
                                          ? editor
                                          : e.key == 'pro-qt-kz'
                                          ? qtSettings
                                          : () => studySettings(item, e.key),
                                      child: Text(
                                        e.value,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 13,
                                          color: item.hidden.contains(e.key)
                                              ? Colors.black26
                                              : Colors.black87,
                                        ),
                                      ),
                                    ),
                                  ),
                                  if (e.key == 'pine')
                                    IconButton(
                                      tooltip: 'Pine inputs',
                                      padding: EdgeInsets.zero,
                                      constraints:
                                          const BoxConstraints.tightFor(
                                            width: 32,
                                            height: 29,
                                          ),
                                      icon: const Icon(Icons.tune, size: 17),
                                      onPressed: () => pineInputs(item),
                                    )
                                  else if (e.key != 'pro-qt-kz')
                                    IconButton(
                                      tooltip: '${e.value} settings',
                                      padding: EdgeInsets.zero,
                                      constraints:
                                          const BoxConstraints.tightFor(
                                            width: 32,
                                            height: 29,
                                          ),
                                      icon: const Icon(Icons.tune, size: 17),
                                      onPressed: () =>
                                          studySettings(item, e.key),
                                    ),
                                  IconButton(
                                    tooltip: item.hidden.contains(e.key)
                                        ? 'Show ${e.value}'
                                        : 'Hide ${e.value}',
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints.tightFor(
                                      width: 36,
                                      height: 29,
                                    ),
                                    onPressed: () => change(() {
                                      if (!item.hidden.remove(e.key)) {
                                        item.hidden.add(e.key);
                                      }
                                      _indicators(item);
                                    }),
                                    icon: Icon(
                                      item.hidden.contains(e.key)
                                          ? Icons.visibility_off_outlined
                                          : Icons.visibility_outlined,
                                      size: 19,
                                      color: ink,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Tooltip(
                              message: item.collapsed
                                  ? 'Show indicator names'
                                  : 'Hide indicator names',
                              child: GestureDetector(
                                onTap: () => change(
                                  () => item.collapsed = !item.collapsed,
                                ),
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(color: Colors.black12),
                                  ),
                                  width: 34,
                                  height: 28,
                                  child: Icon(
                                    item.collapsed
                                        ? Icons.expand_more
                                        : Icons.expand_less,
                                    color: ink,
                                  ),
                                ),
                              ),
                            ),
                            if (studies.length > maxRows && !item.collapsed)
                              chip(
                                '+${studies.length - maxRows}',
                                'All indicators',
                                indicators,
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            if (!compact && item == p)
              Positioned(
                right: 5,
                bottom: 29,
                child: chip(
                  item.autoScale ? 'A' : 'Auto',
                  'Auto scale',
                  () => change(() => item.autoScale = !item.autoScale),
                ),
              ),
            if (!compact && item.error == null)
              Positioned(
                left: 11,
                bottom: 35,
                child: IgnorePointer(
                  child: ColorFiltered(
                    colorFilter: const ColorFilter.mode(
                      Colors.black,
                      BlendMode.srcIn,
                    ),
                    child: const CustomPaint(
                      size: Size.square(24),
                      painter: TerminalMark(),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _SymbolWheel extends StatefulWidget {
  const _SymbolWheel({
    required this.markets,
    required this.selected,
    required this.enabled,
    required this.onSearch,
    required this.onChanged,
  });
  final List<Instrument> markets;
  final String selected;
  final bool enabled;
  final VoidCallback onSearch;
  final ValueChanged<Instrument> onChanged;
  @override
  State<_SymbolWheel> createState() => _SymbolWheelState();
}

class _SymbolWheelState extends State<_SymbolWheel> {
  bool _syncing = false;
  void _settled() {
    if (!mounted ||
        _syncing ||
        !widget.enabled ||
        !controller.hasClients ||
        widget.markets.isEmpty)
      return;
    final market =
        widget.markets[controller.selectedItem % widget.markets.length];
    if (market.key != widget.selected) widget.onChanged(market);
  }

  late final controller = FixedExtentScrollController(
    initialItem:
        widget.markets.length * 1000 +
        widget.markets.indexWhere((m) => m.key == widget.selected),
  );
  @override
  void didUpdateWidget(_SymbolWheel old) {
    super.didUpdateWidget(old);
    final keys = widget.markets.map((m) => m.key).join('|');
    final oldKeys = old.markets.map((m) => m.key).join('|');
    if (keys != oldKeys || old.selected != widget.selected) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !controller.hasClients) return;
        final index = widget.markets.indexWhere(
          (m) => m.key == widget.selected,
        );
        if (index < 0 ||
            controller.selectedItem % widget.markets.length == index)
          return;
        final target =
            controller.selectedItem -
            controller.selectedItem % widget.markets.length +
            index;
        if (MediaQuery.disableAnimationsOf(context) || keys != oldKeys) {
          controller.jumpToItem(target);
        } else {
          _syncing = true;
          controller
              .animateToItem(
                target,
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
              )
              .whenComplete(() => _syncing = false);
        }
      });
    }
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Tooltip(
    message: 'Change symbol',
    child: GestureDetector(
      onTap: widget.enabled ? widget.onSearch : null,
      child: SizedBox(
        width: 68,
        height: 52,
        child: NotificationListener<ScrollEndNotification>(
          onNotification: (_) {
            scheduleMicrotask(_settled);
            return false;
          },
          child: ListWheelScrollView.useDelegate(
            controller: controller,
            itemExtent: 30,
            diameterRatio: 1.7,
            perspective: .003,
            overAndUnderCenterOpacity: .25,
            useMagnifier: true,
            magnification: 1.1,
            physics: widget.enabled && widget.markets.length > 1
                ? const FixedExtentScrollPhysics()
                : const NeverScrollableScrollPhysics(),
            childDelegate: ListWheelChildLoopingListDelegate(
              children: [
                for (final market in widget.markets)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 9),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          market.symbol,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// A small transform on the control itself avoids animating the chart behind it.
class _ToolPress extends StatefulWidget {
  const _ToolPress({required this.child});
  final Widget child;
  @override
  State<_ToolPress> createState() => _ToolPressState();
}

class _ToolPressState extends State<_ToolPress> {
  bool pressed = false;
  void update(bool value) {
    if (pressed != value) setState(() => pressed = value);
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (_) => update(true),
    onPointerUp: (_) => update(false),
    onPointerCancel: (_) => update(false),
    child: AnimatedScale(
      scale: pressed ? .97 : 1,
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 100),
      curve: Curves.easeOutCubic,
      child: widget.child,
    ),
  );
}
