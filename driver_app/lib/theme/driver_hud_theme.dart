import 'package:flutter/material.dart';

class DriverHudColors {
  static const Color background = Color(0xFFF5F2EC);
  static const Color surface = Color(0xFFFFFCF7);
  static const Color surfaceElevated = Color(0xFFEAE6DE);
  static const Color indigo = Color(0xFF125E59);
  static const Color emerald = Color(0xFF176347);
  static const Color amber = Color(0xFF89500B);
  static const Color crimson = Color(0xFFA91F32);
  static const Color slate = Color(0xFF5D625F);
  static const Color textPrimary = Color(0xFF263631);
  static const Color textSecondary = Color(0xFF4D5B55);
  static const Color border = Color(0xFFC8CEC7);
}

ThemeData buildDriverHudTheme() {
  return ThemeData(
    brightness: Brightness.light,
    scaffoldBackgroundColor: DriverHudColors.background,
    colorScheme: const ColorScheme.light(
      primary: DriverHudColors.indigo,
      secondary: DriverHudColors.emerald,
      surface: DriverHudColors.surface,
      error: DriverHudColors.crimson,
    ),
    fontFamily: 'Roboto',
    dividerColor: DriverHudColors.border,
    useMaterial3: true,
  );
}
