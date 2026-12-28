import 'package:flutter/material.dart';

/// ELMS COMMAND — Dynamic Emergency Operations HUD color & typography tokens.
class HudColors {
  static const Color background = Color(0xFF090D16);
  static const Color surface = Color(0xFF111827);
  static const Color surfaceElevated = Color(0xFF172235);
  static const Color border = Color(0xFF26334D);

  static const Color crimson = Color(0xFFFF3548);
  static const Color crimsonContainer = Color(0xFF3B0D16);
  static const Color cyan = Color(0xFF20D9FF);
  static const Color cyanContainer = Color(0xFF0B2E3B);
  static const Color emerald = Color(0xFF00D6A0);
  static const Color emeraldContainer = Color(0xFF093329);
  static const Color amber = Color(0xFFFFB020);
  static const Color amberContainer = Color(0xFF382608);

  static const Color slate = Color(0xFF8492A8);
  static const Color textPrimary = Color(0xFFF2F5FA);
  static const Color textSecondary = Color(0xFF8492A8);
}

class HudTextStyles {
  static const TextStyle monoLg = TextStyle(
    fontFamily: 'monospace',
    fontSize: 22,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.3,
    color: HudColors.textPrimary,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  static const TextStyle monoMd = TextStyle(
    fontFamily: 'monospace',
    fontSize: 13,
    fontWeight: FontWeight.w700,
    letterSpacing: 0.2,
    color: HudColors.textPrimary,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  static const TextStyle monoSm = TextStyle(
    fontFamily: 'monospace',
    fontSize: 11,
    fontWeight: FontWeight.w600,
    letterSpacing: 0.3,
    color: HudColors.textSecondary,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  static const TextStyle labelSm = TextStyle(
    fontSize: 10,
    fontWeight: FontWeight.w700,
    letterSpacing: 0.9,
    color: HudColors.textSecondary,
  );
}

ThemeData buildEmergencyHudTheme() {
  return ThemeData(
    brightness: Brightness.dark,
    scaffoldBackgroundColor: HudColors.background,
    colorScheme: const ColorScheme.dark(
      primary: HudColors.crimson,
      secondary: HudColors.cyan,
      tertiary: HudColors.emerald,
      surface: HudColors.surface,
      error: HudColors.crimson,
    ),
    dividerColor: HudColors.border,
    useMaterial3: true,
  );
}
