part of 'main.dart';

extension _StudySettings on _TerminalState {
  Future<bool> studySettings(_Pane item, String id) async {
    final study = indicatorCatalog.firstWhere((d) => d.id == id);
    final defaults = studyDefaults[id] ?? const <String, num>{};
    final inputs = <String, num>{...defaults, ...?item.inputs[id]};
    final form = GlobalKey<FormState>();
    var visible = !item.hidden.contains(id);
    var moved = item.moved.contains(id);
    final action = await showTerminalSheet<String>(
      context: context,
      showDragHandle: false,
      builder: (sheet) => StatefulBuilder(
        builder: (ctx, update) {
          final main = (study.pane == IndicatorPane.overlay) != moved;
          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(ctx).bottom,
            ),
            child: SafeArea(
              top: false,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(ctx).height * .84,
                ),
                child: Form(
                  key: form,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 10, 8, 10),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    studyLabel(study, item.inputs),
                                    style: Theme.of(ctx).textTheme.titleLarge,
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    'Indicator settings',
                                    style: Theme.of(ctx).textTheme.bodySmall
                                        ?.copyWith(color: TerminalColors.muted),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              tooltip: 'Close indicator settings',
                              onPressed: () => Navigator.pop(ctx),
                              icon: const Icon(Icons.close, size: 20),
                            ),
                          ],
                        ),
                      ),
                      const Divider(),
                      Flexible(
                        child: SingleChildScrollView(
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.onDrag,
                          padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (defaults.isNotEmpty) ...[
                                const Text(
                                  'INPUTS',
                                  style: TextStyle(
                                    color: TerminalColors.muted,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    letterSpacing: .8,
                                  ),
                                ),
                                const SizedBox(height: 14),
                              ],
                              for (final key in defaults.keys)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 14),
                                  child: TextFormField(
                                    initialValue: inputs[key].toString(),
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                          decimal: true,
                                        ),
                                    textInputAction: TextInputAction.next,
                                    decoration: InputDecoration(
                                      labelText: switch (key) {
                                        'opacity' => 'Opacity (%)',
                                        'stdDev' => 'Standard deviations',
                                        _ =>
                                          key[0].toUpperCase() +
                                              key.substring(1),
                                      },
                                    ),
                                    validator: (s) {
                                      final value = num.tryParse(s ?? '');
                                      if (value == null ||
                                          !validStudyValue(key, value)) {
                                        return key == 'opacity'
                                            ? 'Use 0 to 100'
                                            : key == 'stdDev' ||
                                                  key == 'multiplier'
                                            ? 'Use a positive number up to 10000'
                                            : 'Use a whole number from 1 to 10000';
                                      }
                                      inputs[key] = value;
                                      return null;
                                    },
                                  ),
                                ),
                              const Text(
                                'DISPLAY',
                                style: TextStyle(
                                  color: TerminalColors.muted,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: .8,
                                ),
                              ),
                              SwitchListTile(
                                contentPadding: EdgeInsets.zero,
                                title: const Text('Visible'),
                                subtitle: const Text(
                                  'Show this indicator on the chart',
                                ),
                                value: visible,
                                onChanged: (v) => update(() => visible = v),
                              ),
                              const SizedBox(height: 10),
                              SegmentedButton<bool>(
                                segments: const [
                                  ButtonSegment(
                                    value: true,
                                    label: Text('Main pane'),
                                  ),
                                  ButtonSegment(
                                    value: false,
                                    label: Text('Separate pane'),
                                  ),
                                ],
                                selected: {main},
                                onSelectionChanged: (v) => update(
                                  () => moved =
                                      (study.pane == IndicatorPane.overlay) !=
                                      v.first,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const Divider(),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 8, 16, 10),
                        child: Row(
                          children: [
                            IconButton(
                              tooltip: 'Remove indicator',
                              onPressed: () => Navigator.pop(ctx, 'remove'),
                              icon: const Icon(
                                Icons.delete_outline,
                                size: 20,
                                color: Color(0xffff7b86),
                              ),
                            ),
                            TextButton(
                              onPressed: () => Navigator.pop(ctx, 'reset'),
                              child: const Text('Reset'),
                            ),
                            const Spacer(),
                            OutlinedButton(
                              onPressed: () => Navigator.pop(ctx),
                              child: const Text('Cancel'),
                            ),
                            const SizedBox(width: 8),
                            FilledButton(
                              onPressed: () {
                                if (form.currentState!.validate())
                                  Navigator.pop(ctx, 'apply');
                              },
                              child: const Text('Apply'),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
    if (action == null || !mounted || !panes.contains(item)) return false;
    change(() {
      if (action == 'remove') item.activeIndicators.remove(id);
      if (action == 'apply' && inputs.isNotEmpty) {
        item.inputs[id] = inputs;
      } else {
        item.inputs.remove(id);
      }
      if (action == 'apply' && !visible) {
        item.hidden.add(id);
      } else {
        item.hidden.remove(id);
      }
      if (action == 'apply' && moved) {
        item.moved.add(id);
      } else {
        item.moved.remove(id);
      }
      _indicators(item);
    });
    return action == 'remove';
  }
}
