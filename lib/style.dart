import 'package:flutter/material.dart';

const ink = Color(0xff29223f);
const cream = Color(0xfffff9ef);
const lilac = Color(0xffc8baff);
const mint = Color(0xffa6ebd0);
const peach = Color(0xffffb097);
const yellow = Color(0xffffdc72);
const pink = Color(0xffff98c0);
const sky = Color(0xff91cdff);
const colors = [pink, yellow, sky, lilac, mint, peach];

TextStyle title(double size, {Color? color}) => TextStyle(
  fontFamily: 'Fredoka',
  fontFamilyFallback: const ['Bricolage'],
  fontVariations: const [FontVariation('wght', 590)],
  fontSize: size,
  height: 1.13,
  color: color,
);
TextStyle body(double size, {Color? color}) => TextStyle(
  fontFamily: 'Bricolage',
  fontVariations: const [FontVariation('wght', 590)],
  fontSize: size,
  height: 1.3,
  color: color,
);

ThemeData calicoTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final bg = dark ? const Color(0xff191724) : cream;
  final fg = dark ? cream : ink;
  final scheme =
      ColorScheme.fromSeed(
        seedColor: const Color(0xff7954cf),
        brightness: brightness,
      ).copyWith(
        surface: bg,
        onSurface: fg,
        primary: dark ? lilac : ink,
        onPrimary: dark ? ink : cream,
        secondaryContainer: lilac,
        onSecondaryContainer: ink,
      );
  return ThemeData(
    fontFamily: 'Bricolage',
    colorScheme: scheme,
    scaffoldBackgroundColor: bg,
    appBarTheme: AppBarTheme(
      backgroundColor: bg,
      foregroundColor: fg,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: title(26, color: fg),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: dark ? const Color(0xff2b283b) : Colors.white,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(18)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 50),
        textStyle: body(16),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: bg,
      indicatorColor: lilac,
      labelTextStyle: WidgetStatePropertyAll(body(12, color: fg)),
    ),
  );
}

class Panel extends StatelessWidget {
  const Panel({super.key, required this.child, this.color, this.padding = 16});
  final Widget child;
  final Color? color;
  final double padding;
  @override
  Widget build(BuildContext context) => Material(
    color:
        color ??
        (Theme.of(context).brightness == Brightness.dark
            ? const Color(0xff2a263b)
            : Colors.white),
    borderRadius: BorderRadius.circular(24),
    clipBehavior: Clip.antiAlias,
    child: Padding(padding: EdgeInsets.all(padding), child: child),
  );
}

class Sheet extends StatelessWidget {
  const Sheet(this.children, {super.key});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        22,
        12,
        22,
        24 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: children,
      ),
    ),
  );
}

void notice(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

Future<T?> sheet<T>(BuildContext context, Widget content) =>
    showModalBottomSheet<T>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => content,
    );
