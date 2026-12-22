import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:ui' show FrameTiming;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Opt-in local diagnostics; no samples are collected in normal app builds.
const traceAndroidFrames = bool.fromEnvironment('TVX_PROFILE_FRAMES');

class FrameTimingWindow {
  final _build = <int>[], _raster = <int>[];
  void add(int buildMicros, int rasterMicros) {
    _build.add(buildMicros);
    _raster.add(rasterMicros);
  }

  Map<String, int> takeReport(int frameBudgetMicros) {
    int percentile(List<int> values) {
      if (values.isEmpty) return 0;
      final sorted = [...values]..sort();
      return sorted[((sorted.length * .95).ceil() - 1).clamp(
        0,
        sorted.length - 1,
      )];
    }

    final report = <String, int>{
      'samples': _build.length,
      'frameBudgetUs': frameBudgetMicros,
      'buildP95Us': percentile(_build),
      'rasterP95Us': percentile(_raster),
      'slowBuildFrames': _build
          .where((value) => value > frameBudgetMicros)
          .length,
      'slowRasterFrames': _raster
          .where((value) => value > frameBudgetMicros)
          .length,
    };
    _build.clear();
    _raster.clear();
    return report;
  }
}

class FrameTimingTrace extends StatefulWidget {
  const FrameTimingTrace({
    super.key,
    required this.child,
    this.enabled = traceAndroidFrames,
  });
  final Widget child;
  final bool enabled;
  @override
  State<FrameTimingTrace> createState() => _FrameTimingTraceState();
}

class _FrameTimingTraceState extends State<FrameTimingTrace> {
  final window = FrameTimingWindow();
  Timer? timer;
  int budget = 16667;
  void capture(List<FrameTiming> frames) {
    for (final frame in frames) {
      window.add(
        frame.buildDuration.inMicroseconds,
        frame.rasterDuration.inMicroseconds,
      );
    }
  }

  void start() {
    SchedulerBinding.instance.addTimingsCallback(capture);
    timer = Timer.periodic(const Duration(seconds: 2), (_) {
      final report = window.takeReport(budget);
      if (report['samples']! > 0)
        developer.log(jsonEncode(report), name: 'TVX.frames');
    });
  }

  void stop() {
    SchedulerBinding.instance.removeTimingsCallback(capture);
    timer?.cancel();
    timer = null;
    window.takeReport(budget);
  }

  @override
  void initState() {
    super.initState();
    if (widget.enabled) start();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final rate = View.of(context).display.refreshRate;
    if (rate > 0) budget = (1000000 / rate).round();
  }

  @override
  void didUpdateWidget(FrameTimingTrace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled != widget.enabled) {
      if (widget.enabled)
        start();
      else
        stop();
    }
  }

  @override
  void dispose() {
    if (widget.enabled) stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
