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
    void update(ChartDrawing? next, {bool remember = false}) {
      if (!mounted ||
          pane != p ||
          pane.selectedDrawing != d ||
          pane.locked ||
          d.locked) {
        return;
      }
      change(() {
        if (remember && next != null) _rememberStyle(next);
        pane.replaceDrawings([
          for (final current in pane.drawings)
            if (current != d) current else if (next != null) next,
        ]);
        pane.selectedDrawing = next;
      });
    }

    void style({int? color, double? width, String? pattern, bool? snap}) {
      final metadata = {...?d.original};
      if (color != null && d.tool.startsWith('fib')) {
        metadata['fibOneColor'] = true;
      }
      update(
        ChartDrawing(
          d.tool,
          d.points,
          text: d.text,
          color: color ?? d.color,
          width: width ?? d.width,
          style: pattern ?? d.style,
          sessionId: d.sessionId,
          original: snap == null && color == null
              ? d.original
              : {
                  ...metadata,
                  'id':
                      metadata['id'] ??
                      'draw-${DateTime.now().microsecondsSinceEpoch}',
                  if (snap != null) 'snap45': snap,
                },
        ),
        remember: true,
      );
    }

    void applyTemplate(DrawingTemplate template) {
      final current = pane.selectedDrawing;
      if (!mounted ||
          pane != p ||
          current == null ||
          pane.locked ||
          current.locked ||
          !pane.drawings.contains(current)) {
        return;
      }
      final next = template.applyTo(current);
      change(() {
        _rememberStyle(next);
        pane.replaceDrawings([
          for (final drawing in pane.drawings)
            if (drawing != current) drawing else next,
        ]);
        pane.selectedDrawing = next;
      });
    }

    Future<void> saveTemplate() async {
      var draftName = '';
      final name = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Save drawing template'),
          content: TextFormField(
            autofocus: true,
            maxLength: 64,
            decoration: const InputDecoration(labelText: 'Template name'),
            onChanged: (value) => draftName = value,
            onFieldSubmitted: (value) => Navigator.pop(ctx, value.trim()),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, draftName.trim()),
              child: const Text('Save'),
            ),
          ],
        ),
      );
      if (!mounted || name == null || name.trim().isEmpty) return;
      final template = DrawingTemplate.fromDrawing(name.trim(), d);
      change(() {
        final index = drawingTemplates.indexWhere(
          (item) =>
              item.tool == template.tool &&
              item.name.toLowerCase() == template.name.toLowerCase(),
        );
        if (index >= 0) {
          drawingTemplates[index] = template;
        } else {
          drawingTemplates.add(template);
        }
        _persistDrawingTemplates();
      });
      message('Saved drawing template “${template.name}”');
    }

    Future<void> deleteTemplate() async {
      final saved = drawingTemplates
          .where((item) => item.tool == d.tool)
          .toList(growable: false);
      if (saved.isEmpty) return;
      final selected = await showTerminalSheet<DrawingTemplate>(
        context: context,
        builder: (ctx) => ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('Delete saved template')),
            for (final item in saved)
              ListTile(
                key: ValueKey('drawing-template-delete-${item.id}'),
                leading: const Icon(Icons.delete_outline),
                title: Text(item.name),
                subtitle: Text(item.tool),
                onTap: () => Navigator.pop(ctx, item),
              ),
          ],
        ),
      );
      if (!mounted || selected == null) return;
      change(() {
        drawingTemplates.removeWhere((item) => item.id == selected.id);
        _persistDrawingTemplates();
      });
      message('Deleted drawing template “${selected.name}”');
    }

    Future<void> renameTemplate() async {
      final saved = drawingTemplates
          .where((item) => item.tool == d.tool)
          .toList(growable: false);
      if (saved.isEmpty) return;
      final selected = await showTerminalSheet<DrawingTemplate>(
        context: context,
        builder: (ctx) => ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('Rename saved template')),
            for (final item in saved)
              ListTile(
                key: ValueKey('drawing-template-rename-${item.id}'),
                leading: const Icon(Icons.drive_file_rename_outline),
                title: Text(item.name),
                subtitle: Text(item.tool),
                onTap: () => Navigator.pop(ctx, item),
              ),
          ],
        ),
      );
      if (!mounted || selected == null) return;
      await _renameDrawingTemplate(selected);
    }

    Future<void> settings() async {
      final index = pane.drawings.indexOf(d);
      final count = pane.drawings.length;
      await editDrawing(pane, d);
      if (mounted &&
          pane == p &&
          index >= 0 &&
          pane.drawings.length == count &&
          pane._selection == d) {
        change(() => pane.selectedDrawing = pane.drawings[index]);
      }
    }

    Future<void> templates() async {
      final saved = drawingTemplates
          .where((item) => item.tool == d.tool)
          .toList(growable: false);
      final actions = <_Action>[
        ('Save current as template', Icons.save_outlined, saveTemplate),
        ('Reset tool defaults', Icons.restore, () {
          change(() => records[drawingDefaultsKey] = _toolDefaults.reset(d.tool));
          message('Factory settings restored for new drawings');
        }),
        (
          'Import templates',
          Icons.file_upload_outlined,
          _importDrawingTemplates,
        ),
        (
          'Export templates',
          Icons.file_download_outlined,
          _exportDrawingTemplates,
        ),
        for (final template in saved)
          (
            template.name,
            Icons.bookmark_outline,
            () => applyTemplate(template),
          ),
        if (saved.isNotEmpty)
          (
            'Rename saved template',
            Icons.drive_file_rename_outline,
            renameTemplate,
          ),
        if (saved.isNotEmpty)
          ('Delete saved template', Icons.delete_outline, deleteTemplate),
      ];
      final selected = await showTerminalSheet<int>(
        context: context,
        sheetAnimationStyle: _sheetMotion,
        showDragHandle: false,
        builder: (ctx) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 8, 8),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Drawing templates',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: TerminalColors.ink,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close templates',
                    onPressed: () => Navigator.pop(ctx),
                    icon: const Icon(Icons.close, size: 20),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: min(MediaQuery.sizeOf(ctx).height * .72, 420),
              ),
              child: ListView.builder(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(vertical: 4),
                itemCount: actions.length,
                itemBuilder: (_, i) {
                  final action = actions[i];
                  final destructive = action.$2 == Icons.delete_outline;
                  return ListTile(
                    dense: true,
                    visualDensity: VisualDensity.compact,
                    minTileHeight: 40,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                    leading: Icon(
                      action.$2,
                      size: 20,
                      color: destructive
                          ? Theme.of(ctx).colorScheme.error
                          : null,
                    ),
                    title: Text(action.$1),
                    onTap: () => Navigator.pop(ctx, i),
                  );
                },
              ),
            ),
          ],
        ),
      );
      if (mounted && selected != null) actions[selected].$3?.call();
    }

    void replace({bool? locked, String? text, Map<String, dynamic>? metadata}) {
      update(
        ChartDrawing(
          d.tool,
          d.points,
          text: text ?? d.text,
          color: d.color,
          width: d.width,
          style: d.style,
          locked: locked ?? d.locked,
          sessionId: d.sessionId,
          original: metadata ?? d.original,
        ),
      );
    }

    Future<void> editText() async {
      var updatedText = d.text;
      final text = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Drawing text'),
          content: TextFormField(
            initialValue: d.text,
            autofocus: true,
            maxLength: 500,
            maxLines: 3,
            decoration: const InputDecoration(labelText: 'Text'),
            onChanged: (value) => updatedText = value,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, updatedText),
              child: const Text('Save'),
            ),
          ],
        ),
      );
      if (text != null) replace(text: text);
    }

    Future<void> visibility() => _actionSheet('Visibility on intervals', [
      (
        'All intervals',
        Icons.done_all,
        () => replace(
          metadata: {
            ...?d.original,
            'visible': true,
            'visibleTimeframes': null,
          },
        ),
      ),
      (
        'Current interval only',
        Icons.schedule,
        () => replace(
          metadata: {
            ...?d.original,
            'visible': true,
            'visibleTimeframes': [pane.frame],
          },
        ),
      ),
      ('Choose intervals in settings...', Icons.tune, settings),
    ]);

    Future<void> overflow() async {
      final drawingActions = _drawingActions(pane, d);
      final orderActions = drawingActions.sublist(2, 4);
      final removeAction = drawingActions.last;
      void lock() => replace(locked: true);
      void hide() {
        replace(metadata: {...?d.original, 'visible': false});
        if (mounted && pane == p) {
          change(() => pane.selectedDrawing = null);
        }
      }

      final entries = <(String, IconData, VoidCallback?, bool)>[
        (
          'Template',
          Icons.dashboard_customize_outlined,
          d.locked ? null : templates,
          true,
        ),
        (
          'Visual order',
          Icons.layers_outlined,
          () {
            _actionSheet('Visual order', orderActions);
          },
          true,
        ),
        (
          'Visibility on intervals',
          Icons.visibility_outlined,
          d.locked ? null : visibility,
          true,
        ),
        ('Object tree...', Icons.account_tree_outlined, objectTree, false),
        ('Clone', Icons.copy_all, drawingActions[1].$3, false),
        ('Lock', Icons.lock_outline, d.locked ? null : lock, false),
        ('Hide', Icons.visibility_off_outlined, d.locked ? null : hide, false),
        ('Remove', Icons.delete_outline, removeAction.$3, false),
        ('Settings...', Icons.tune, settings, false),
        if (drawingActions[4].$3 != null)
          ('Reverse direction', Icons.swap_horiz, drawingActions[4].$3, false),
        ('Deselect', Icons.close, exitTool, false),
      ];
      await showTerminalSheet<void>(
        context: context,
        sheetAnimationStyle: _sheetMotion,
        showDragHandle: false,
        backgroundColor: TerminalColors.panel,
        builder: (ctx) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.symmetric(vertical: 8),
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 10, 20, 8),
                child: Text(
                  'Drawing actions',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: TerminalColors.ink,
                  ),
                ),
              ),
              for (var i = 0; i < entries.length; i++) ...[
                if (i == 0 || i == 4 || i == 8)
                  const Divider(height: 1, color: TerminalColors.line),
                ListTile(
                  minTileHeight: 48,
                  leading: Icon(entries[i].$2, size: 21),
                  title: Text(entries[i].$1),
                  trailing: entries[i].$4
                      ? const Icon(Icons.chevron_right, size: 20)
                      : null,
                  enabled: entries[i].$3 != null,
                  onTap: entries[i].$3 == null
                      ? null
                      : () {
                          Navigator.pop(ctx);
                          entries[i].$3!.call();
                        },
                ),
              ],
            ],
          ),
        ),
      );
    }

    final snap = d.original?['snap45'] == true;
    return _FloatingDrawingBar(
      key: ObjectKey(pane),
      actions: [
        if (!d.locked) ...[
          (
            'Drawing templates',
            const Icon(Icons.dashboard_customize_outlined),
            templates,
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
          ('Text', const Icon(Icons.text_fields_outlined), editText),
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
            () => _drawingActions(pane, d).last.$3?.call(),
          ),
        ] else
          ('Unlock drawing', const Icon(Icons.lock_outline), settings),
        ('More drawing actions', const Icon(Icons.more_horiz), overflow),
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
      const height = 48.0;
      final width = min(
        max(0.0, box.maxWidth - 16),
        25.0 + widget.actions.length * 40.0,
      );
      // Keep every action visible on normal phones; narrower viewports scroll.
      final actionWidth = widget.actions.isEmpty
          ? 40.0
          : ((width - 25) / widget.actions.length).clamp(38.0, 40.0);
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
                color: const Color(0xff101010),
                elevation: 3,
                shadowColor: const Color(0x66000000),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                  side: const BorderSide(color: Color(0xff303030)),
                ),
                clipBehavior: Clip.antiAlias,
                child: IconTheme(
                  data: const IconThemeData(size: 20, color: Color(0xffbdbdbd)),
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
                            width: 24,
                            height: height,
                            child: Icon(
                              Icons.drag_indicator,
                              color: Color(0xff858585),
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
                                        width: actionWidth,
                                        height: height,
                                        child: Center(
                                          child: DefaultTextStyle.merge(
                                            style: const TextStyle(
                                              color: Color(0xffbdbdbd),
                                              fontSize: 13,
                                            ),
                                            child: FittedBox(
                                              fit: BoxFit.scaleDown,
                                              child: child,
                                            ),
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
