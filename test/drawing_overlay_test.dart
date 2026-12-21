import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/chart.dart';
import 'package:tvx_pro/chart_tools.dart';
import 'package:tvx_pro/main.dart';
import 'package:tvx_pro/markets.dart';

void main() {
  final bars = [
    for (var i = 0; i < 200; i++) Candle(i * 300, 100, 108, 92, 104, 10),
  ];
  final chart = find.byType(PricePane);
  final toolbar = find.byKey(const ValueKey('drawing-toolbar'));
  PricePane pane(WidgetTester t) => t.widget<PricePane>(chart);
  Future<void> tap(WidgetTester t, Finder f) async {
    await t.tap(f.first);
    await t.pumpAndSettle();
  }

  Future<void> start(
    WidgetTester t, {
    String tool = 'Trendline',
    Map<String, String> records = const {},
  }) async {
    await t.binding.setSurfaceSize(const Size(360, 740));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final markets = (await t.runAsync(loadMarkets))!;
    await t.pumpWidget(
      TvxApp(
        markets,
        initial: {'telegramPromptShown': true, 'records': records},
        history: (m, f, {int? before}) async => bars,
      ),
    );
    await t.pumpAndSettle();
    await tap(t, find.text('SPX500'));
    await tap(t, find.byTooltip('Drawing tools'));
    if (tool != 'Trendline') {
      await t.enterText(find.byType(TextField), tool);
      await t.pumpAndSettle();
    }
    await tap(t, find.text(tool).last);
  }

  testWidgets(
    'four steps confirm cursor positions and keep the drawing selected',
    (t) async {
      await start(t);
      expect(pane(t).snap45, isFalse);
      await tap(t, find.byTooltip('Snap drawing to 45 degrees'));
      expect(pane(t).snap45, isTrue);
      await tap(t, find.byTooltip('Snap drawing to 45 degrees'));
      expect(pane(t).snap45, isFalse);
      final origin = t.getTopLeft(chart);
      final first = origin + const Offset(75, 180);
      final second = origin + const Offset(220, 330);
      expect(find.text('1 of 4'), findsOneWidget);
      await t.tapAt(first);
      await t.pumpAndSettle();
      expect(find.text('Tap to set first point'), findsOneWidget);
      await tap(t, chart);
      expect(find.text('4 of 4'), findsOneWidget);
      await t.dragFrom(second - const Offset(50, 0), const Offset(50, 0));
      await t.pumpAndSettle();
      expect(find.text('Tap to finish up'), findsOneWidget);
      expect(pane(t).drawings, isEmpty);
      await tap(t, chart);
      final line = pane(t).drawings.single;
      expect(
        (line.points.last.time - line.points.first.time) / 300,
        closeTo(
          (((t.getSize(chart).width - 72) * .22).clamp(0, 72) + 50) /
              pane(t).view.spacing,
          1,
        ),
      );
      expect(line.points.first.price, greaterThan(line.points.last.price));
      expect(toolbar, findsOneWidget);
      for (final tip in [
        'Drawing tools',
        'Magnet',
        'Keep drawing',
        'Object tree',
        'Fullscreen',
      ]) {
        expect(find.byTooltip(tip).hitTestable(), findsOneWidget, reason: tip);
      }
      final before = t.getTopLeft(toolbar);
      await t.drag(find.byTooltip('Move drawing toolbar'), const Offset(0, 85));
      await t.pumpAndSettle();
      expect(t.getTopLeft(toolbar).dy, greaterThan(before.dy));
      expect(pane(t).drawings.single, same(line));
      await tap(t, find.byTooltip('Line width'));
      await tap(t, find.text('4px'));
      expect(pane(t).drawings.single.width, 4);
      expect(pane(t).drawings.single.points, line.points);
      await t.tapAt(origin + const Offset(40, 410));
      await t.pumpAndSettle();
      expect(toolbar, findsNothing);
      expect(find.byTooltip('Change symbol'), findsOneWidget);
      // Select the committed geometry, whose next anchor now preserves the
      // suggested span instead of jumping beneath the second touch.
      final lineCenter = origin + const Offset(135, 145);
      await t.tapAt(lineCenter);
      await t.pumpAndSettle();
      expect(toolbar, findsOneWidget);
      await tap(t, find.byTooltip('Delete drawing'));
      expect(pane(t).drawings, isEmpty);
      expect(toolbar, findsNothing);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('cancelling the final preview discards both anchors', (t) async {
    await start(t);
    await tap(t, chart);
    await tap(t, chart);
    // The suggested second point is ready immediately after first confirmation.
    expect(find.text('4 of 4'), findsOneWidget);
    await tap(t, find.byTooltip('Cancel drawing'));
    expect(pane(t).drawingTool, isNull);
    expect(pane(t).drawings, isEmpty);
    expect(toolbar, findsNothing);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'compact toolbar edits text and overflow preserves drawing history',
    (t) async {
      await start(t);
      await tap(t, chart);
      await tap(t, chart);
      await tap(t, chart);
      final original = pane(t).drawings.single;
      for (final label in [
        'Drawing templates',
        'Line color',
        'Text',
        'Line width',
        'Line style',
        'Snap endpoints to 45 degrees',
        'Delete drawing',
        'More drawing actions',
      ]) {
        expect(
          find.byTooltip(label).hitTestable(),
          findsOneWidget,
          reason: label,
        );
      }
      await tap(t, find.byTooltip('Drawing templates'));
      expect(find.text('Thin blue'), findsNothing);
      expect(find.text('Red trend'), findsNothing);
      expect(find.text('Dashed gray'), findsNothing);
      await tap(t, find.text('Save current as template'));
      final templateField = t.widget<TextFormField>(find.byType(TextFormField));
      expect(templateField.initialValue, isEmpty);
      await tap(t, find.text('Cancel'));
      await tap(t, find.byTooltip('Text'));
      await t.enterText(find.byType(TextField), 'A trendline note');
      await tap(t, find.text('Save'));
      expect(pane(t).drawings.single.text, 'A trendline note');
      expect(pane(t).drawings.single.points, original.points);
      await tap(t, find.byTooltip('More drawing actions'));
      for (final label in [
        'Template',
        'Visual order',
        'Visibility on intervals',
        'Object tree...',
        'Clone',
        'Lock',
        'Hide',
        'Remove',
        'Settings...',
      ]) {
        expect(find.text(label), findsOneWidget);
      }
      expect(find.textContaining('Add alert'), findsNothing);
      await tap(t, find.text('Clone'));
      expect(pane(t).drawings, hasLength(2));
      await tap(t, find.byTooltip('More drawing actions'));
      await tap(t, find.text('Visual order'));
      await tap(t, find.text('Bring to front'));
      expect(pane(t).drawings.last.text, 'A trendline note');
      expect(pane(t).drawings.last.points, original.points);
      await tap(t, find.byTooltip('More drawing actions'));
      await tap(t, find.text('Visibility on intervals'));
      await tap(t, find.text('Current interval only'));
      expect(pane(t).drawings.last.original?['visibleTimeframes'], [
        pane(t).frame,
      ]);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('saved templates can be switched sequentially', (t) async {
    await start(t);
    await tap(t, chart);
    await tap(t, chart);
    await tap(t, chart);

    Future<void> saveNamedTemplate(String name) async {
      await tap(t, find.byTooltip('Drawing templates'));
      await tap(t, find.text('Save current as template'));
      await t.enterText(find.byType(TextFormField), name);
      await tap(t, find.text('Save'));
      await t.pumpAndSettle();
    }

    await saveNamedTemplate('Blue thin');
    await tap(t, find.byTooltip('Line color'));
    await tap(t, find.text('Red'));
    await tap(t, find.byTooltip('Line width'));
    await tap(t, find.text('4px'));
    await tap(t, find.byTooltip('Line style'));
    await tap(t, find.text('dashed'));
    await saveNamedTemplate('Red thick');

    await tap(t, find.byTooltip('Drawing templates'));
    await tap(t, find.text('Blue thin'));
    expect(pane(t).drawings.single.color, 0xff2962ff);
    expect(pane(t).drawings.single.width, 1.5);
    expect(pane(t).drawings.single.style, 'solid');

    await tap(t, find.byTooltip('Drawing templates'));
    await tap(t, find.text('Red thick'));
    expect(pane(t).drawings.single.color, 0xffad2936);
    expect(pane(t).drawings.single.width, 4);
    expect(pane(t).drawings.single.style, 'dashed');
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('saved templates restore from records and apply', (t) async {
    final restored = DrawingTemplate(
      id: 'template-restored',
      name: 'Restored style',
      tool: 'trendline',
      color: 0xff089981,
      width: 2,
      style: 'dotted',
    );
    await start(
      t,
      records: {
        'tv_ultra_drawing_templates_v1': jsonEncode([restored.toJson()]),
      },
    );
    await tap(t, chart);
    await tap(t, chart);
    await tap(t, chart);
    await tap(t, find.byTooltip('Drawing templates'));
    expect(find.text('Restored style'), findsOneWidget);
    await tap(t, find.text('Restored style'));
    expect(pane(t).drawings.single.color, 0xff089981);
    expect(pane(t).drawings.single.width, 2);
    expect(pane(t).drawings.single.style, 'dotted');
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('line color enables one-color rendering for Fibonacci tools', (
    t,
  ) async {
    await start(t, tool: 'Fib Retracement');
    await tap(t, chart);
    await tap(t, chart);
    await tap(t, chart);
    await tap(t, find.byTooltip('Line color'));
    await tap(t, find.text('Red'));
    expect(pane(t).drawings.single.color, 0xffad2936);
    expect(pane(t).drawings.single.original?['fibOneColor'], isTrue);
    await t.pumpWidget(const SizedBox.shrink());
  });

  for (final tool in ['Fib Retracement', 'Fib Circle']) {
    testWidgets('$tool exposes guide and selected drawing 45 degree controls', (
      t,
    ) async {
      await start(t, tool: tool);
      final snapGuide = find.byTooltip('Snap drawing to 45 degrees');
      expect(snapGuide.hitTestable(), findsOneWidget);
      await tap(t, snapGuide);
      expect(pane(t).snap45, isTrue);
      await t.tapAt(t.getTopLeft(chart) + const Offset(90, 230));
      await t.pumpAndSettle();
      await tap(t, chart);
      await tap(t, chart);
      expect(pane(t).drawings.single.original?['snap45'], isTrue);
      final snapSelected = find.byTooltip('Snap endpoints to 45 degrees');
      await t.ensureVisible(snapSelected);
      await tap(t, snapSelected);
      expect(pane(t).drawings.single.original?['snap45'], isFalse);
      expect(pane(t).drawings.single.original?['fibOneColor'], isFalse);
      await t.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets(
    'standalone PricePane retains immediate horizontal and two-tap trend placement',
    (t) async {
      final drawings = <ChartDrawing>[];
      for (final tool in ['hline', 'trendline']) {
        await t.pumpWidget(
          PricePane(
            instrument: const Instrument(
              'TEST',
              'Test',
              'test',
              '1',
              'Index',
              2,
            ),
            frame: '5m',
            bars: bars,
            series: const {},
            panels: const {},
            drawings: const [],
            style: 'Candles',
            grid: false,
            positions: const [],
            view: ChartView(),
            onOlder: () {},
            onAutoScaleChanged: (_) {},
            drawingTool: tool,
            onDrawing: drawings.add,
          ),
        );
        await t.tapAt(const Offset(100, 150));
        await t.pump();
        expect(drawings.single.tool, 'hline');
      }
      await t.tapAt(const Offset(200, 250));
      await t.pump();
      expect(drawings.last.tool, 'trendline');
      expect(drawings.last.points, hasLength(2));
    },
  );
}
