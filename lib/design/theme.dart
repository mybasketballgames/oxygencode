import 'package:flutter/material.dart';

import 'tokens.dart';

/// 构建 OxygenCode 主题(DeepSeek 风格:干净画布、无阴影、发丝级分割线)。
ThemeData buildOxyTheme(Brightness brightness) {
  final isDark = brightness == Brightness.dark;
  final p = isDark ? OxyPalette.dark : OxyPalette.light;

  final scheme = ColorScheme(
    brightness: brightness,
    primary: OxyColors.brand,
    onPrimary: Colors.white,
    secondary: p.surface3,
    onSecondary: p.textPrimary,
    surface: p.canvas,
    onSurface: p.textPrimary,
    surfaceContainerHighest: p.surface1,
    onSurfaceVariant: p.textSecondary,
    error: OxyColors.danger,
    onError: Colors.white,
  );

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: p.canvas,
    splashFactory: InkSparkle.splashFactory,
    appBarTheme: AppBarTheme(
      backgroundColor: p.canvas,
      foregroundColor: p.textPrimary,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: true,
      titleTextStyle: TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w600,
        color: p.textPrimary,
      ),
      iconTheme: IconThemeData(color: p.textPrimary),
    ),
    dividerTheme: DividerThemeData(color: p.divider, thickness: 1, space: 1),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: p.surface1,
      hintStyle: TextStyle(color: p.textTertiary, fontSize: 16),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(26),
        borderSide: BorderSide.none,
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
    ),
    textTheme: TextTheme(
      headlineSmall: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: p.textPrimary),
      titleMedium: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: p.textPrimary),
      bodyLarge: TextStyle(fontSize: 16, height: 1.5, color: p.textPrimary),
      bodyMedium: TextStyle(fontSize: 14, height: 1.5, color: p.textPrimary),
      bodySmall: TextStyle(fontSize: 13, height: 1.45, color: p.textSecondary),
      labelSmall: TextStyle(fontSize: 11, height: 1.3, color: p.textTertiary),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: p.surface3,
      contentTextStyle: TextStyle(color: p.textPrimary, fontSize: 14),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected) ? Colors.white : p.textTertiary,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected) ? OxyColors.brand : p.surface2,
      ),
    ),
  );
}
