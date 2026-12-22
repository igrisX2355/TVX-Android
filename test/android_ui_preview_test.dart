import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/chart_tools.dart';
import 'package:tvx_pro/drawing_settings.dart';

void main() {
  testWidgets('drawing settings render four reviewable Android screens', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(440, 960);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    const root = ValueKey('drawing-preview');
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RepaintBoundary(
            key: root,
            child: DrawingSettings(
              drawing: ChartDrawing(
                'trendline',
                const [ChartPoint(60, 46902.88), ChartPoint(120, 46895.61)],
                color: 0xffad2936,
                text: 'Trendline note',
                original: {
                  'textColor': 0xff2962ff,
                  'textBold': true,
                  'textItalic': true,
                  'fontSize': 14,
                },
              ),
              frames: const [
                '1m',
                '5m',
                '15m',
                '30m',
                '1h',
                '4h',
                '1D',
                '1W',
                '1M',
              ],
              bars: const [],
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    for (final title in ['Style', 'Text', 'Coordinates', 'Visibility']) {
      await t.tap(find.text(title).first);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text('Cancel').hitTestable(), findsOneWidget);
      expect(find.text('Ok').hitTestable(), findsOneWidget);
      final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(root));
      await t.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 1.5);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        final file = File(
          'design/tradingview-parity-preview/implemented/' +
              title.toLowerCase() +
              '.png',
        );
        await file.parent.create(recursive: true);
        await file.writeAsBytes(bytes!.buffer.asUint8List());
      });
    }
    await t.pumpWidget(const SizedBox.shrink());
  });
}
