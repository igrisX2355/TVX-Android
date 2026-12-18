import 'package:flutter/material.dart';

/// Shared surfaces and motion for every route opened from the terminal.
abstract final class TerminalColors {
  static const background = Color(0xff0b0d11);
  static const panel = Color(0xff181b21);
  static const field = Color(0xff22262e);
  static const line = Color(0xff303640);
  static const ink = Color(0xffedf0f5);
  static const muted = Color(0xff959daa);
  static const blue = Color(0xff82aaff);
}

abstract final class TerminalMotion {
  static const fast = Duration(milliseconds: 120);
  static const standard = Duration(milliseconds: 200);
  static const exit = Duration(milliseconds: 160);
  static const Curve enterCurve = Curves.easeOutCubic;
  static const Curve exitCurve = Curves.easeInCubic;
  static Duration duration(BuildContext context, [Duration value = standard]) =>
      MediaQuery.disableAnimationsOf(context) ? Duration.zero : value;
  static AnimationStyle sheet(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context)
      ? AnimationStyle.noAnimation
      : const AnimationStyle(
          duration: standard,
          reverseDuration: exit,
          curve: enterCurve,
          reverseCurve: exitCurve,
        );
  static AnimationStyle popup(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context)
      ? AnimationStyle.noAnimation
      : const AnimationStyle(
          duration: Duration(milliseconds: 180),
          reverseDuration: Duration(milliseconds: 140),
          curve: enterCurve,
          reverseCurve: exitCurve,
        );
}

ThemeData terminalTheme() {
  const colors = ColorScheme.dark(
    primary: TerminalColors.blue,
    onPrimary: Color(0xff081a39),
    secondary: TerminalColors.blue,
    surface: TerminalColors.panel,
    onSurface: TerminalColors.ink,
    onSurfaceVariant: TerminalColors.muted,
    outline: TerminalColors.line,
    error: Color(0xffff7b86),
  );
  const outline = BorderSide(color: TerminalColors.line);
  const shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(10)),
  );
  final base = ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: colors,
    scaffoldBackgroundColor: TerminalColors.background,
    canvasColor: TerminalColors.background,
    dividerColor: TerminalColors.line,
    fontFamily: 'Roboto',
    // Avoid shader warm-up work on the first press of each terminal control.
    splashFactory: InkRipple.splashFactory,
  );
  return base.copyWith(
    textTheme: base.textTheme.copyWith(
      headlineSmall: base.textTheme.headlineSmall!.copyWith(
        fontSize: 24,
        fontWeight: FontWeight.w600,
        letterSpacing: -.5,
      ),
      titleLarge: base.textTheme.titleLarge!.copyWith(
        fontSize: 20,
        fontWeight: FontWeight.w600,
        letterSpacing: -.35,
      ),
      titleMedium: base.textTheme.titleMedium!.copyWith(
        fontSize: 15,
        fontWeight: FontWeight.w600,
      ),
      bodyLarge: base.textTheme.bodyLarge!.copyWith(fontSize: 15, height: 1.35),
      bodyMedium: base.textTheme.bodyMedium!.copyWith(
        fontSize: 13,
        height: 1.4,
      ),
      labelLarge: base.textTheme.labelLarge!.copyWith(
        fontSize: 13,
        fontWeight: FontWeight.w600,
      ),
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: TerminalColors.background,
      foregroundColor: TerminalColors.ink,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        color: TerminalColors.ink,
        fontSize: 20,
        fontWeight: FontWeight.w600,
        letterSpacing: -.35,
      ),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: TerminalColors.panel,
      surfaceTintColor: Colors.transparent,
      modalBackgroundColor: TerminalColors.panel,
      showDragHandle: true,
      dragHandleColor: TerminalColors.muted,
      dragHandleSize: Size(32, 3),
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
    ),
    dialogTheme: const DialogThemeData(
      backgroundColor: TerminalColors.panel,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(16)),
        side: outline,
      ),
      titleTextStyle: TextStyle(
        color: TerminalColors.ink,
        fontSize: 19,
        fontWeight: FontWeight.w600,
      ),
      contentTextStyle: TextStyle(
        color: TerminalColors.muted,
        fontSize: 14,
        height: 1.4,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: TerminalColors.field,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
      hintStyle: const TextStyle(color: TerminalColors.muted, fontSize: 14),
      labelStyle: const TextStyle(color: TerminalColors.muted, fontSize: 13),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: outline,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: outline,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: TerminalColors.blue, width: 1.25),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(44, 44),
        shape: shape,
        elevation: 0,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(44, 44),
        foregroundColor: TerminalColors.ink,
        side: outline,
        shape: shape,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(44, 44),
        shape: shape,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        minimumSize: const Size(44, 44),
        foregroundColor: TerminalColors.ink,
        disabledForegroundColor: const Color(0xff505764),
        shape: shape,
      ),
    ),
    listTileTheme: const ListTileThemeData(
      iconColor: TerminalColors.muted,
      textColor: TerminalColors.ink,
      contentPadding: EdgeInsets.symmetric(horizontal: 20, vertical: 2),
      minLeadingWidth: 24,
      horizontalTitleGap: 14,
      titleTextStyle: TextStyle(
        color: TerminalColors.ink,
        fontSize: 14,
        fontWeight: FontWeight.w500,
      ),
      subtitleTextStyle: TextStyle(
        color: TerminalColors.muted,
        fontSize: 12,
        height: 1.4,
      ),
    ),
    chipTheme: base.chipTheme.copyWith(
      backgroundColor: TerminalColors.field,
      selectedColor: const Color(0xff243653),
      side: const BorderSide(color: Colors.transparent),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      labelStyle: const TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w500,
        color: TerminalColors.ink,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
    ),
    tabBarTheme: const TabBarThemeData(
      labelColor: TerminalColors.ink,
      unselectedLabelColor: TerminalColors.muted,
      labelStyle: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      unselectedLabelStyle: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w500,
      ),
      indicatorColor: TerminalColors.ink,
      indicatorSize: TabBarIndicatorSize.tab,
      dividerColor: TerminalColors.line,
    ),
    dividerTheme: const DividerThemeData(
      color: TerminalColors.line,
      thickness: .75,
      space: 1,
    ),
    sliderTheme: base.sliderTheme.copyWith(
      trackHeight: 3,
      overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
    ),
    popupMenuTheme: const PopupMenuThemeData(
      color: TerminalColors.panel,
      surfaceTintColor: Colors.transparent,
      shape: shape,
      textStyle: TextStyle(fontSize: 14, color: TerminalColors.ink),
    ),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: TerminalColors.field,
      contentTextStyle: TextStyle(color: TerminalColors.ink, fontSize: 13),
      behavior: SnackBarBehavior.floating,
      shape: shape,
    ),
    tooltipTheme: const TooltipThemeData(
      waitDuration: Duration(milliseconds: 450),
    ),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: _TerminalPageTransition(),
        TargetPlatform.linux: _TerminalPageTransition(),
        TargetPlatform.windows: _TerminalPageTransition(),
      },
    ),
  );
}

class _TerminalPageTransition extends PageTransitionsBuilder {
  const _TerminalPageTransition();
  @override
  Duration get transitionDuration => TerminalMotion.standard;
  @override
  Duration get reverseTransitionDuration => TerminalMotion.exit;
  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return SlideTransition(
      position: animation.drive(
        Tween(
          begin: const Offset(.045, 0),
          end: Offset.zero,
        ).chain(CurveTween(curve: Curves.easeOutCubic)),
      ),
      child: RepaintBoundary(child: child),
    );
  }
}

/// Centralizes route motion and size limits without changing sheet results.
Future<T?> showTerminalSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool useSafeArea = true,
  bool isScrollControlled = true,
  bool? showDragHandle,
  bool enableDrag = true,
  bool isDismissible = true,
  Color? backgroundColor,
  Color? barrierColor,
  ShapeBorder? shape,
  AnimationStyle? sheetAnimationStyle,
}) => showModalBottomSheet<T>(
  context: context,
  useSafeArea: useSafeArea,
  isScrollControlled: isScrollControlled,
  showDragHandle: showDragHandle,
  enableDrag: enableDrag,
  isDismissible: isDismissible,
  backgroundColor: backgroundColor,
  barrierColor: barrierColor ?? const Color(0x66000000),
  shape: shape,
  constraints: BoxConstraints(
    maxWidth: 640,
    maxHeight: MediaQuery.sizeOf(context).height * .96,
  ),
  sheetAnimationStyle: sheetAnimationStyle ?? TerminalMotion.sheet(context),
  builder: (ctx) => RepaintBoundary(child: builder(ctx)),
);

class TerminalSectionHeading extends StatelessWidget {
  const TerminalSectionHeading(this.title, {super.key, this.trailing});
  final String title;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 20, 12, 10),
    child: Row(
      children: [
        Expanded(
          child: Text(title, style: Theme.of(context).textTheme.titleLarge),
        ),
        ?trailing,
      ],
    ),
  );
}
