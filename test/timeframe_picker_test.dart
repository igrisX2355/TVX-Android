import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/timeframe_picker.dart';

void main() {
  testWidgets('month timeframe belongs to Days+', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TimeframePicker(
            choices: const ['1m', '1M'],
            current: '1M',
            starred: const {},
            onToggleStar: (_) {},
          ),
        ),
      ),
    );
    expect(find.text('Days+'), findsOneWidget);
    expect(find.text('1M'), findsOneWidget);
  });

  testWidgets('star toggles update favorites in the open picker', (
    tester,
  ) async {
    final stars = <String>{};
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TimeframePicker(
            choices: const ['1m', '5m'],
            current: '1m',
            starred: stars,
            onToggleStar: (value) {
              if (!stars.add(value)) stars.remove(value);
            },
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('Add 5m to favorites'));
    await tester.pumpAndSettle();
    expect(find.text('FAVORITES'), findsOneWidget);
    expect(find.text('5m'), findsWidgets);
  });

  testWidgets(
    'picker fits narrow screens with larger text and returns selection',
    (tester) async {
      tester.view.physicalSize = const Size(320, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      String? result;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  result = await showModalBottomSheet<String>(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => MediaQuery(
                      data: const MediaQueryData(
                        size: Size(320, 720),
                        textScaler: TextScaler.linear(1.4),
                      ),
                      child: TimeframePicker(
                        choices: const ['1s', '1m', '5m', '1h', '1D', '1M'],
                        current: '1m',
                        starred: const {},
                        onToggleStar: (_) {},
                      ),
                    ),
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('Hours'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Hours'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('1h'));
      await tester.pumpAndSettle();
      expect(result, '1h');
    },
  );
}
