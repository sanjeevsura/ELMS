import 'package:flutter/material.dart';

class DriverHudColors {
  static const Color background = Color(0xFF090D16);
  static const Color surface = Color(0xFF111827);
  static const Color surfaceElevated = Color(0xFF1A2234);
  static const Color indigo = Color(0xFF6366F1);
  static const Color emerald = Color(0xFF10B981);
  static const Color amber = Color(0xFFF59E0B);
  static const Color crimson = Color(0xFFEF4444);
  static const Color slate = Color(0xFF64748B);
  static const Color textPrimary = Color(0xFFF8FAFC);
  static const Color textSecondary = Color(0xFF94A3B8);
  static const Color border = Color(0xFF334155);
}

ThemeData buildDriverHudTheme() {
  return ThemeData(
    brightness: Brightness.dark,
    scaffoldBackgroundColor: DriverHudColors.background,
    colorScheme: const ColorScheme.dark(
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
