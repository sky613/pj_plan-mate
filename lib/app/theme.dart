import 'package:material_ui/material_ui.dart';

const ink = Color(0xff26332c);
const sage = Color(0xff7d9d87);
const paper = Color(0xfff8f7f2);

ThemeData planMateTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme = ColorScheme.fromSeed(seedColor: sage, brightness: brightness)
      .copyWith(
        primary: dark ? const Color(0xffb1cdb8) : const Color(0xff3d6950),
        surface: dark ? const Color(0xff222a25) : Colors.white,
        onSurface: dark ? const Color(0xffe7eee8) : ink,
        secondaryContainer: dark
            ? const Color(0xff34453a)
            : const Color(0xffe8efe6),
      );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: dark ? const Color(0xff181d19) : paper,
    inputDecorationTheme: const InputDecorationTheme(
      border: OutlineInputBorder(),
    ),
    cardTheme: const CardThemeData(
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(22)),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 48),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      ),
    ),
  );
}
