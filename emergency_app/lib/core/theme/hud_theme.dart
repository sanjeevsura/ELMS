import 'package:flutter/material.dart';

/// Shared ELMS design tokens:
/// - Default Day theme: Warm ivory (#F7F8F2), Porcelain (#FFFFFF), Pale sage (#E8EFE6)
/// - Subdued Low-Light theme: Deep warm charcoal-olive (#1D2420 / #26302B) — NO black or dark blue.
class ElmsPalette {
  const ElmsPalette({
    required this.isDark,
    required this.background,
    required this.surface,
    required this.surfaceSubtle,
    required this.softMint,
    required this.border,
    required this.textPrimary,
    required this.textSecondary,
    required this.emerald,
    required this.teal,
    required this.deepGreen,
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
  final Color emerald;
  final Color teal;
  final Color deepGreen;
  final Color amber;
  final Color amberContainer;
  final Color orange;
  final Color orangeContainer;
  final Color red;
  final Color redContainer;

  static const ElmsPalette day = ElmsPalette(
    isDark: false,
    background: Color(0xFFF7F8F2),
    surface: Color(0xFFFFFFFF),
    surfaceSubtle: Color(0xFFE8EFE6),
    softMint: Color(0xFFE1F3EB),
    border: Color(0xFFD0DBD1),
    textPrimary: Color(0xFF34443E),
    textSecondary: Color(0xFF52635B),
    emerald: Color(0xFF087F5B),
    teal: Color(0xFF087E83),
    deepGreen: Color(0xFF174A3B),
    amber: Color(0xFF9C6906),
    amberContainer: Color(0xFFFEF4DC),
    orange: Color(0xFFC45A16),
    orangeContainer: Color(0xFFFDECE1),
    red: Color(0xFFC83240),
    redContainer: Color(0xFFFCE5E7),
  );

  static const ElmsPalette lowLight = ElmsPalette(
    isDark: true,
    background: Color(0xFF1D2420),
    surface: Color(0xFF26302B),
    surfaceSubtle: Color(0xFF313E37),
    softMint: Color(0xFF1D3E33),
    border: Color(0xFF42544A),
    textPrimary: Color(0xFFF2F4EC),
    textSecondary: Color(0xFFB8C5BD),
    emerald: Color(0xFF2DD4A4),
    teal: Color(0xFF2DD4BF),
    deepGreen: Color(0xFFA7F3D0),
    amber: Color(0xFFFBBF24),
    amberContainer: Color(0xFF3B2F12),
    orange: Color(0xFFFB923C),
    orangeContainer: Color(0xFF3F2514),
    red: Color(0xFFF87171),
    redContainer: Color(0xFF451E23),
  );

  static ElmsPalette of(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark ? lowLight : day;
  }
}

class ElmsMotion {
  static const Duration micro = Duration(milliseconds: 120);
  static const Duration fast = Duration(milliseconds: 200);
  static const Duration standard = Duration(milliseconds: 300);
  static const Duration major = Duration(milliseconds: 500);

  static Duration effective(
    BuildContext context,
    Duration desired, {
    bool forceReduced = false,
  }) {
    if (forceReduced || MediaQuery.maybeDisableAnimationsOf(context) == true) {
      return Duration.zero;
    }
    return desired;
  }
}

/// Legacy compatibility alias mapped cleanly onto the approved Day / Low-Light palette.
class HudColors {
  static const Color background = Color(0xFFF7F8F2);
  static const Color surface = Color(0xFFFFFFFF);
  static const Color surfaceElevated = Color(0xFFE8EFE6);
  static const Color border = Color(0xFFD0DBD1);

  static const Color crimson = Color(0xFFC83240);
  static const Color crimsonContainer = Color(0xFFFCE5E7);
  static const Color cyan = Color(0xFF087E83);
  static const Color cyanContainer = Color(0xFFE0F2F2);
  static const Color emerald = Color(0xFF087F5B);
  static const Color emeraldContainer = Color(0xFFE1F3EB);
  static const Color amber = Color(0xFF9C6906);
  static const Color amberContainer = Color(0xFFFEF4DC);
  static const Color orange = Color(0xFFC45A16);
  static const Color orangeContainer = Color(0xFFFDECE1);

  static const Color slate = Color(0xFF52635B);
  static const Color textPrimary = Color(0xFF34443E);
  static const Color textSecondary = Color(0xFF52635B);
}

class HudTextStyles {
  static const TextStyle monoLg = TextStyle(
    fontSize: 22,
    fontWeight: FontWeight.w800,
    letterSpacing: -0.3,
    color: HudColors.textPrimary,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  static const TextStyle monoMd = TextStyle(
    fontSize: 13.5,
    fontWeight: FontWeight.w700,
    letterSpacing: 0.1,
    color: HudColors.textPrimary,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  static const TextStyle monoSm = TextStyle(
    fontSize: 11.5,
    fontWeight: FontWeight.w600,
    letterSpacing: 0.1,
    color: HudColors.textSecondary,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  static const TextStyle labelSm = TextStyle(
    fontSize: 10.5,
    fontWeight: FontWeight.w700,
    letterSpacing: 0.8,
    color: HudColors.textSecondary,
  );
}

ThemeData buildEmergencyHudTheme({bool lowLight = false}) {
  final p = lowLight ? ElmsPalette.lowLight : ElmsPalette.day;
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
