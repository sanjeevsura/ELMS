import 'package:flutter/material.dart';

/// Shared ELMS DRIVE design tokens:
/// Warm ivory/porcelain/pale-sage day theme + subdued sage/charcoal low-light theme.
/// Strictly zero pure black (#000000) or dark-blue backgrounds.
class DriverHudColors {
  static const Color background = Color(0xFFF7F8F2);
  static const Color surface = Color(0xFFFFFFFF);
  static const Color surfaceElevated = Color(0xFFE8EFE6);
  static const Color softMint = Color(0xFFE1F3EB);
  static const Color indigo = Color(0xFF087E83); // Primary interaction teal
  static const Color emerald = Color(0xFF087F5B);
  static const Color amber = Color(0xFF9C6906);
  static const Color amberContainer = Color(0xFFFEF4DC);
  static const Color orange = Color(0xFFC45A16);
  static const Color orangeContainer = Color(0xFFFDECE1);
  static const Color crimson = Color(0xFFC83240);
  static const Color softCoral = Color(0xFFFCE5E7);
  static const Color slate = Color(0xFF52635B);
  static const Color textPrimary = Color(0xFF34443E);
  static const Color textSecondary = Color(0xFF52635B);
  static const Color border = Color(0xFFD0DBD1);
}

class DriverPalette {
  const DriverPalette({
    required this.isDark,
    required this.background,
    required this.surface,
    required this.surfaceSubtle,
    required this.softMint,
    required this.border,
    required this.textPrimary,
    required this.textSecondary,
    required this.teal,
    required this.emerald,
    required this.amber,
    required this.amberContainer,
    required this.orange,
    required this.orangeContainer,
    required this.red,
    required this.redContainer,
  });

  final bool isDark;
  final Color background;
  final Color surface;
  final Color surfaceSubtle;
  final Color softMint;
  final Color border;
  final Color textPrimary;
  final Color textSecondary;
  final Color teal;
  final Color emerald;
  final Color amber;
  final Color amberContainer;
  final Color orange;
  final Color orangeContainer;
  final Color red;
  final Color redContainer;

  static const DriverPalette day = DriverPalette(
    isDark: false,
    background: DriverHudColors.background,
    surface: DriverHudColors.surface,
    surfaceSubtle: DriverHudColors.surfaceElevated,
    softMint: DriverHudColors.softMint,
    border: DriverHudColors.border,
    textPrimary: DriverHudColors.textPrimary,
    textSecondary: DriverHudColors.textSecondary,
    teal: DriverHudColors.indigo,
    emerald: DriverHudColors.emerald,
    amber: DriverHudColors.amber,
    amberContainer: DriverHudColors.amberContainer,
    orange: DriverHudColors.orange,
    orangeContainer: DriverHudColors.orangeContainer,
    red: DriverHudColors.crimson,
    redContainer: DriverHudColors.softCoral,
  );

  static const DriverPalette lowLight = DriverPalette(
    isDark: true,
    background: Color(0xFF1D2420),
    surface: Color(0xFF26302B),
    surfaceSubtle: Color(0xFF313E37),
    softMint: Color(0xFF1D3E33),
    border: Color(0xFF42544A),
    textPrimary: Color(0xFFF2F4EC),
    textSecondary: Color(0xFFB8C5BD),
    teal: Color(0xFF2DD4BF),
    emerald: Color(0xFF2DD4A4),
    amber: Color(0xFFFBBF24),
    amberContainer: Color(0xFF3B2F12),
    orange: Color(0xFFFB923C),
    orangeContainer: Color(0xFF3F2514),
    red: Color(0xFFF87171),
    redContainer: Color(0xFF451E23),
  );

  static DriverPalette of(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark ? lowLight : day;
  }
}

ThemeData buildDriverHudTheme({bool lowLight = false}) {
  final p = lowLight ? DriverPalette.lowLight : DriverPalette.day;
  return ThemeData(
    brightness: lowLight ? Brightness.dark : Brightness.light,
    scaffoldBackgroundColor: p.background,
    colorScheme: ColorScheme(
      brightness: lowLight ? Brightness.dark : Brightness.light,
      primary: p.teal,
      onPrimary: Colors.white,
      secondary: p.emerald,
      onSecondary: Colors.white,
      error: p.red,
      onError: Colors.white,
      surface: p.surface,
      onSurface: p.textPrimary,
    ),
    cardColor: p.surface,
    dividerColor: p.border,
    useMaterial3: true,
  );
}
