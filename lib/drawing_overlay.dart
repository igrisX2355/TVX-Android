part of 'main.dart';

class _DrawingGuide extends StatelessWidget {
  const _DrawingGuide(
    this.tool,
    this.step,
    this.confirm,
    this.cancel, {
    required this.snap45,
    required this.onSnap45,
  });
  final String tool;
  final int step;
  int get steps => drawingPointCount(tool) * 2;
  String get point {
    final index = (step - 1) ~/ 2;
    if (tool == 'long_position' || tool == 'short_position') {
      return const ['entry', 'stop', 'target'][index];
    }
    return switch (index) {
      0 => 'first point',
      1 => 'second point',
      _ => 'point ${index + 1}',
    };
  }

  final VoidCallback? confirm;
  final VoidCallback cancel;
  final bool snap45;
  final ValueChanged<bool> onSnap45;

  @override
  Widget build(BuildContext context) => Positioned(
    left: 8,
    right: 8,
    top: 8,
    child: RepaintBoundary(
      child: Material(
        color: TerminalColors.panel,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(9),
          side: const BorderSide(color: TerminalColors.line),
        ),
        child: Row(
          children: [
            const SizedBox(width: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              decoration: BoxDecoration(
                color: TerminalColors.field,
                borderRadius: BorderRadius.circular(5),
              ),
              child: Text(
                '$step of $steps',
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: TerminalColors.blue,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
            Expanded(
              child: InkWell(
                onTap: confirm,
                child: SizedBox(
                  height: 44,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Text(
                        step == steps
                            ? 'Tap to finish up'
                            : step.isOdd
                            ? 'Position $point'
                            : 'Tap to set $point',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: TerminalColors.ink,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (supportsDrawing45(tool))
              IconButton(
                tooltip: 'Snap drawing to 45 degrees',
                constraints: const BoxConstraints.tightFor(
                  width: 48,
                  height: 44,
                ),
                onPressed: () => onSnap45(!snap45),
                style: IconButton.styleFrom(
                  foregroundColor: snap45
                      ? TerminalColors.blue
                      : TerminalColors.muted,
                  backgroundColor: snap45
                      ? const Color(0xff243653)
                      : Colors.transparent,
                ),
                icon: const Text(
                  '∠45°',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                ),
              ),
            IconButton(
              tooltip: 'Cancel drawing',
              constraints: const BoxConstraints.tightFor(width: 44, height: 44),
              onPressed: cancel,
              icon: const Icon(
                Icons.close,
                size: 20,
                color: TerminalColors.muted,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

extension _DrawingOverlay on _TerminalState {
  Widget _drawingOverlay(_Pane pane, ChartDrawing d) {
    void update(ChartDrawing? next) {
      if (!mounted || pane != p || pane.selectedDrawing != d || d.locked) {
        return;
      }
      change(() {
        pane.replaceDrawings([
          for (final current in pane.drawings)
            if (current != d) current else if (next != null) next,
        ]);
        pane.selectedDrawing = next;
      });
    }

    void style({int? color, double? width, String? pattern, bool? snap}) {
      update(
        ChartDrawing(
          d.tool,
          d.points,
          text: d.text,
          color: color ?? d.color,
          width: width ?? d.width,
          style: pattern ?? d.style,
          sessionId: d.sessionId,
          original: snap == null
              ? d.original
              : {
                  ...?d.original,
                  'id':
                      d.original?['id'] ??
                      'draw-${DateTime.now().microsecondsSinceEpoch}',
                  'snap45': snap,
                },
        ),
      );
    }

    Future<void> settings() async {
      final index = pane.drawings.indexOf(d);
      final count = pane.drawings.length;
      await editDrawing(pane, d);
      if (mounted &&
          pane == p &&
          index >= 0 &&
          pane.drawings.length == count &&
          pane.drawings[index].points != d.points &&
          pane._selection == d) {
        change(() => pane.selectedDrawing = pane.drawings[index]);
      }
    }

    final snap = d.original?['snap45'] == true;
    return _FloatingDrawingBar(
      key: ObjectKey(pane),
      actions: [
        if (!d.locked) ...[
          (
            'Drawing templates',
            const Icon(Icons.dashboard_customize_outlined),
            () => _actionSheet('Drawing templates', [
              (
                'Thin blue',
                Icons.horizontal_rule,
                () => style(color: 0xff2962ff, width: 1, pattern: 'solid'),
              ),
              (
                'Red trend',
                Icons.horizontal_rule,
                () => style(color: 0xffad2936, width: 2, pattern: 'solid'),
              ),
              (
                'Dashed gray',
                Icons.more_horiz,
                () => style(color: 0xff646464, width: 2, pattern: 'dashed'),
              ),
            ]),
          ),
          (
            'Line color',
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.edit_outlined),
                Container(width: 22, height: 4, color: Color(d.color)),
              ],
            ),
            () => _actionSheet('Line color', [
              for (final (name, color) in const [
                ('Red', 0xffad2936),
                ('Blue', 0xff2962ff),
                ('Green', 0xff089981),
                ('Black', 0xff131722),
                ('Orange', 0xffff9800),
                ('Purple', 0xff7c3aed),
              ])
                (name, Icons.palette_outlined, () => style(color: color)),
            ]),
          ),
          (
            'Line width',
            Text('${d.width.toStringAsFixed(d.width % 1 == 0 ? 0 : 1)}px'),
            () => _actionSheet('Line width', [
              for (var i = 1; i <= 6; i++)
                (
                  '${i}px',
                  Icons.horizontal_rule,
                  () => style(width: i.toDouble()),
                ),
            ]),
          ),
          (
            'Line style',
            Icon(d.style == 'solid' ? Icons.horizontal_rule : Icons.more_horiz),
            () => _actionSheet('Line style', [
              for (final s in ['solid', 'dashed', 'dotted'])
                (s, Icons.line_style, () => style(pattern: s)),
            ]),
          ),
          if (supportsDrawing45(d.tool))
            (
              'Snap endpoints to 45 degrees',
              Icon(
                Icons.architecture,
                color: snap ? Colors.lightBlueAccent : null,
              ),
              () => style(snap: !snap),
            ),
          (
            'Delete drawing',
            const Icon(Icons.delete_outline),
            () => update(null),
          ),
        ] else
          ('Unlock drawing', const Icon(Icons.lock_outline), settings),
        (
          'Drawing settings',
          const Icon(Icons.more_horiz),
          () => _actionSheet('Drawing settings', [
            ('Settings & coordinates', Icons.tune, settings),
            ..._drawingActions(pane, d).skip(1),
            ('Deselect', Icons.close, exitTool),
          ]),
        ),
      ],
    );
  }
}

class _FloatingDrawingBar extends StatefulWidget {
  const _FloatingDrawingBar({super.key, required this.actions});
  final List<(String, Widget, VoidCallback)> actions;
  @override
  State<_FloatingDrawingBar> createState() => _FloatingDrawingBarState();
}

class _FloatingDrawingBarState extends State<_FloatingDrawingBar> {
  Offset? position;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      const height = 44.0;
      final width = min(
        max(0.0, box.maxWidth - 16),
        28.0 + widget.actions.length * 42.0,
      );
      final maxX = max(0.0, box.maxWidth - width - 8);
      final maxY = max(0.0, box.maxHeight - height - 8);
      final start = position ?? Offset(maxX, 54);
      final left = start.dx.clamp(min(8.0, maxX), maxX).toDouble();
      final top = start.dy.clamp(min(8.0, maxY), maxY).toDouble();
      return Stack(
        children: [
          Positioned(
            left: left,
            top: top,
            width: width,
            height: height,
            child: RepaintBoundary(
              child: Material(
                key: const ValueKey('drawing-toolbar'),
                color: TerminalColors.panel,
                elevation: 3,
                shadowColor: const Color(0x66000000),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                  side: const BorderSide(color: TerminalColors.line),
                ),
                clipBehavior: Clip.antiAlias,
                child: IconTheme(
                  data: const IconThemeData(
                    size: 20,
                    color: TerminalColors.ink,
                  ),
                  child: Row(
                    children: [
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onPanUpdate: (e) => setState(() {
                          final next =
                              (position ?? Offset(left, top)) + e.delta;
                          position = Offset(
                            next.dx.clamp(min(8.0, maxX), maxX),
                            next.dy.clamp(min(8.0, maxY), maxY),
                          );
                        }),
                        child: const Tooltip(
                          message: 'Move drawing toolbar',
                          child: SizedBox(
                            width: 28,
                            height: height,
                            child: Icon(
                              Icons.drag_indicator,
                              color: TerminalColors.muted,
                              size: 19,
                            ),
                          ),
                        ),
                      ),
                      const VerticalDivider(
                        width: 1,
                        indent: 10,
                        endIndent: 10,
                      ),
                      Expanded(
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              for (final (label, child, action)
                                  in widget.actions)
                                Tooltip(
                                  message: label,
                                  child: Semantics(
                                    button: true,
                                    label: label,
                                    child: InkWell(
                                      onTap: action,
                                      child: SizedBox(
                                        width: 42,
                                        height: height,
                                        child: Center(
                                          child: FittedBox(
                                            fit: BoxFit.scaleDown,
                                            child: child,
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
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    },
  );
}
