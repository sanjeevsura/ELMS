import 'package:flutter/material.dart';

/// ELMS COMMAND — Dynamic Emergency Operations HUD color & typography tokens.
class HudColors {
  static const Color background = Color(0xFFF5F2EC);
  static const Color surface = Color(0xFFFFFCF7);
  static const Color surfaceElevated = Color(0xFFEAE6DE);
  static const Color border = Color(0xFFC8CEC7);

  static const Color crimson = Color(0xFFA91F32);
  static const Color crimsonContainer = Color(0xFFFBE5E6);
  static const Color cyan = Color(0xFF125E59);
  static const Color cyanContainer = Color(0xFFDAEDE8);
  static const Color emerald = Color(0xFF176347);
  static const Color emeraldContainer = Color(0xFFDDEDE1);
  static const Color amber = Color(0xFF89500B);
  static const Color amberContainer = Color(0xFFF7E8CB);

  static const Color slate = Color(0xFF4D5B55);
  static const Color textPrimary = Color(0xFF263631);
  static const Color textSecondary = Color(0xFF4D5B55);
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
    brightness: Brightness.light,
    scaffoldBackgroundColor: HudColors.background,
    colorScheme: const ColorScheme.light(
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
