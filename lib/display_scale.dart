import 'dart:ui' show DisplayFeature;

import 'package:flutter/material.dart';

const displayScaleRecordKey = 'tvx_display_scale_v1';
const minimumDisplayScale = .75;
const maximumDisplayScale = 1.15;

/// Accepts a workspace record without allowing a corrupt value to break layout.
double parseDisplayScale(Object? value) {
  final scale = value is num
      ? value.toDouble()
      : value is String
      ? double.tryParse(value)
      : null;
  if (scale == null || !scale.isFinite) return 1;
  return scale.clamp(minimumDisplayScale, maximumDisplayScale);
}

class DisplayScaleController extends ValueNotifier<double> {
  DisplayScaleController([double initialScale = 1])
    : super(parseDisplayScale(initialScale));

  @override
  set value(double scale) => super.value = parseDisplayScale(scale);
}

/// Lives above MaterialApp so sheets, dialogs and routes share the same scale.
class DisplayScaleHost extends StatefulWidget {
  const DisplayScaleHost({
    super.key,
    this.initialScale = 1,
    required this.child,
  });

  final double initialScale;
  final Widget child;

  static DisplayScaleController controllerOf(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<_DisplayScaleScope>();
    assert(scope != null, 'DisplayScaleHost is required above MaterialApp.');
    return scope!.notifier!;
  }

  @override
  State<DisplayScaleHost> createState() => _DisplayScaleHostState();
}

class _DisplayScaleHostState extends State<DisplayScaleHost> {
  late final controller = DisplayScaleController(widget.initialScale);

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _DisplayScaleScope(notifier: controller, child: widget.child);
}

class _DisplayScaleScope extends InheritedNotifier<DisplayScaleController> {
  const _DisplayScaleScope({required super.notifier, required super.child});
}

/// Use as MaterialApp.builder around its Navigator, rather than scaling a page.
/// This changes the app viewport only; it never changes Android system density.
class ScaledAppViewport extends StatelessWidget {
  const ScaledAppViewport({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final controller = DisplayScaleHost.controllerOf(context);
    return ValueListenableBuilder<double>(
      valueListenable: controller,
      child: child,
      builder: (context, scale, navigator) {
        if (scale == 1) return navigator!;
        final media = MediaQuery.of(context);
        return LayoutBuilder(
          builder: (context, constraints) {
            final viewport = Size(
              constraints.hasBoundedWidth
                  ? constraints.maxWidth
                  : media.size.width,
              constraints.hasBoundedHeight
                  ? constraints.maxHeight
                  : media.size.height,
            );
            final logical = viewport / scale;
            final scaledMedia = media.copyWith(
              size: logical,
              devicePixelRatio: media.devicePixelRatio * scale,
              padding: media.padding / scale,
              viewPadding: media.viewPadding / scale,
              viewInsets: media.viewInsets / scale,
              systemGestureInsets: media.systemGestureInsets / scale,
              displayFeatures: [
                for (final feature in media.displayFeatures)
                  DisplayFeature(
                    bounds: Rect.fromLTRB(
                      feature.bounds.left / scale,
                      feature.bounds.top / scale,
                      feature.bounds.right / scale,
                      feature.bounds.bottom / scale,
                    ),
                    type: feature.type,
                    state: feature.state,
                  ),
              ],
            );
            return SizedBox(
              width: viewport.width,
              height: viewport.height,
              child: ClipRect(
                child: OverflowBox(
                  alignment: Alignment.topLeft,
                  minWidth: logical.width,
                  maxWidth: logical.width,
                  minHeight: logical.height,
                  maxHeight: logical.height,
                  child: Transform.scale(
                    scale: scale,
                    alignment: Alignment.topLeft,
                    child: MediaQuery(data: scaledMedia, child: navigator!),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

/// Persist [onCommitted] using the terminal workspace after a gesture finishes.
/// Repeated slider updates only resize the viewport and never write the ledger.
class DisplayScaleSettings extends StatelessWidget {
  const DisplayScaleSettings({super.key, required this.onCommitted});
  final ValueChanged<double> onCommitted;

  @override
  Widget build(BuildContext context) {
    final controller = DisplayScaleHost.controllerOf(context);
    void commit(double scale) {
      controller.value = scale;
      onCommitted(controller.value);
    }

    return ValueListenableBuilder<double>(
      valueListenable: controller,
      builder: (context, scale, _) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Interface size',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              const Text('Smaller controls leave more room for your chart.'),
              const SizedBox(height: 16),
              Text(
                '${(scale * 100).round()}%',
                key: const ValueKey('display-scale-value'),
                style: const TextStyle(fontSize: 24),
              ),
              Slider(
                key: const ValueKey('display-scale-slider'),
                value: scale,
                min: minimumDisplayScale,
                max: maximumDisplayScale,
                divisions: 40,
                label: '${(scale * 100).round()}%',
                onChanged: (next) => controller.value = next,
                onChangeEnd: commit,
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final preset in const [
                    (.9, 'Compact 90%'),
                    (1.0, 'Default 100%'),
                    (1.1, 'Large 110%'),
                  ])
                    ChoiceChip(
                      label: Text(preset.$2),
                      selected: (scale - preset.$1).abs() < .001,
                      onSelected: (_) => commit(preset.$1),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
