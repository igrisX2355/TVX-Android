import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvx_pro/display_scale.dart';
import 'package:tvx_pro/main.dart';
import 'package:tvx_pro/markets.dart';

void main() {
  testWidgets('restart with cloud auto-sync state still renders terminal', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(400, 800);
    addTearDown(t.view.reset);
    final markets = (await t.runAsync(loadMarkets))!;
    await t.pumpWidget(
      TvxApp(
        markets,
        initial: {
          'telegramPromptShown': true,
          'layout': 'Single',
          'active': 12,
          'panes': [
            {'key': 'Dukascopy:eurusd', 'drawings': []},
          ],
          'watch': ['Dukascopy:eurusd'],
          'watchlists': {
            'Watchlist': ['Dukascopy:eurusd'],
          },
          'scripts': {'My Script': 'plot(close)'},
          'records': {'tvx_cloud_auto_sync_v1': 'true'},
          'book': {'paper': [], 'sessions': []},
        },
        history: (_, _, {int? before}) async => const [],
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('Menu'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('terminal restores scale and exposes settings in the live Menu', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(400, 800);
    addTearDown(t.view.reset);
    final markets = (await t.runAsync(loadMarkets))!;
    await t.pumpWidget(
      TvxApp(
        markets,
        initial: {
          'telegramPromptShown': true,
          'records': {displayScaleRecordKey: '0.9'},
        },
        history: (_, _, {int? before}) async => const [],
      ),
    );
    await t.pumpAndSettle();
    expect(
      MediaQuery.sizeOf(t.element(find.byType(Scaffold).first)).width,
      closeTo(400 / .9, .001),
    );
    await t.tap(find.text('Menu'));
    await t.pumpAndSettle();
    await t.tap(find.text('Interface size'));
    await t.pumpAndSettle();
    expect(find.text('90%'), findsOneWidget);
    await t.tap(find.text('Default 100%'));
    await t.pumpAndSettle();
    expect(find.text('100%'), findsOneWidget);
    await t.tap(find.byTooltip('Close'));
    await t.pumpAndSettle();
    expect(
      MediaQuery.sizeOf(t.element(find.byType(Scaffold).first)).width,
      400,
    );
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Guest opens the account screen and Menu exposes cloud sync', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(400, 800);
    addTearDown(t.view.reset);
    final markets = (await t.runAsync(loadMarkets))!;
    await t.pumpWidget(
      TvxApp(
        markets,
        initial: {'telegramPromptShown': true, 'records': {}},
        history: (_, _, {int? before}) async => const [],
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('Menu'));
    await t.pumpAndSettle();
    expect(find.text('Account & cloud sync'), findsOneWidget);
    await t.tap(find.text('Guest'));
    await t.pumpAndSettle();
    expect(find.text('Your charts, your account'), findsOneWidget);
    expect(find.text('Sign in'), findsOneWidget);
    expect(find.text('Create account'), findsNothing);
    await t.pumpWidget(const SizedBox.shrink());
  });

  test(
    'workspace scale validation rejects non-finite values and clamps limits',
    () {
      expect(parseDisplayScale('0.9'), .9);
      expect(parseDisplayScale(null), 1);
      expect(parseDisplayScale('garbage'), 1);
      expect(parseDisplayScale('NaN'), 1);
      expect(parseDisplayScale(double.infinity), 1);
      expect(parseDisplayScale(.1), .75);
      expect(parseDisplayScale(4), 1.15);
      final controller = DisplayScaleController();
      controller.value = .8;
      expect(controller.value, .8);
      controller.value = double.nan;
      expect(controller.value, 1);
      controller.dispose();
    },
  );

  testWidgets(
    'scaled app preserves physical safe areas and touch coordinates',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(800, 600);
      t.view.padding = const FakeViewPadding(top: 24, bottom: 20);
      t.view.viewPadding = const FakeViewPadding(top: 24, bottom: 20);
      t.view.viewInsets = const FakeViewPadding(bottom: 160);
      addTearDown(t.view.reset);
      late MediaQueryData captured;
      late DisplayScaleController controller;
      var taps = 0;
      await t.pumpWidget(
        DisplayScaleHost(
          initialScale: .8,
          child: MaterialApp(
            builder: (context, child) => ScaledAppViewport(child: child!),
            home: Builder(
              builder: (context) {
                captured = MediaQuery.of(context);
                controller = DisplayScaleHost.controllerOf(context);
                return Scaffold(
                  body: SafeArea(
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: SizedBox(
                        width: 100,
                        height: 50,
                        child: TextButton(
                          key: const ValueKey('touch-target'),
                          onPressed: () => taps++,
                          child: const Text('Tap'),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(captured.size, const Size(1000, 750));
      expect(captured.devicePixelRatio, .8);
      expect(captured.padding.top, 30);
      expect(captured.viewPadding.bottom, 25);
      expect(captured.viewInsets.bottom, 200);
      expect(t.getTopLeft(find.byKey(const ValueKey('touch-target'))).dy, 24);
      await t.tapAt(const Offset(40, 44));
      await t.pump();
      expect(taps, 1);
      controller.value = 1;
      await t.pumpAndSettle();
      expect(captured.size, const Size(800, 600));
      expect(captured.devicePixelRatio, 1);
      expect(captured.viewInsets.bottom, 160);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('scale applies to pushed routes and settings persist on commit', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(400, 800);
    addTearDown(t.view.reset);
    final commits = <double>[];
    late BuildContext pageContext;
    await t.pumpWidget(
      DisplayScaleHost(
        child: MaterialApp(
          builder: (context, child) => ScaledAppViewport(child: child!),
          home: Builder(
            builder: (context) {
              pageContext = context;
              return const Scaffold(body: Text('Home'));
            },
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    showModalBottomSheet<void>(
      context: pageContext,
      isScrollControlled: true,
      builder: (context) => DisplayScaleSettings(onCommitted: commits.add),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('Compact 90%'));
    await t.pumpAndSettle();
    expect(commits, [.9]);
    expect(find.text('90%'), findsOneWidget);
    final settingsContext = t.element(find.byType(DisplayScaleSettings));
    expect(MediaQuery.sizeOf(settingsContext).width, closeTo(400 / .9, .001));
    final slider = t.widget<Slider>(
      find.byKey(const ValueKey('display-scale-slider')),
    );
    slider.onChanged!(.85);
    await t.pumpAndSettle();
    expect(commits, [.9]);
    slider.onChangeEnd!(.85);
    await t.pumpAndSettle();
    expect(commits, [.9, .85]);
    await t.tap(find.byTooltip('Close'));
    await t.pumpAndSettle();
    expect(find.text('Home'), findsOneWidget);
    expect(MediaQuery.sizeOf(pageContext).width, closeTo(400 / .85, .001));
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });
}
