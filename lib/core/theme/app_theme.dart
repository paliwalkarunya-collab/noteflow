import 'package:material_ui/material_ui.dart';

import 'app_theme_tokens.dart';

class AppTheme {
  const AppTheme._();

  static ThemeData buildTheme(
    AppThemeMode mode, {
    bool oledTrueBlack = false,
  }) {
    final tokens = AppThemeTokens.fromMode(mode, oledTrueBlack: oledTrueBlack);
    final isDark = mode == AppThemeMode.oledDark;
    final brightness = isDark ? Brightness.dark : Brightness.light;
    final onAccent = isDark ? const Color(0xFF0A1420) : const Color(0xFFFFFFFF);
    final onDestructive = const Color(0xFFFFFFFF);

    final colorScheme = ColorScheme(
      brightness: brightness,
      primary: tokens.accent,
      onPrimary: onAccent,
      secondary: tokens.accent,
      onSecondary: onAccent,
      error: tokens.destructive,
      onError: onDestructive,
      surface: tokens.cardSurface,
      onSurface: tokens.primaryText,
      surfaceContainerHighest: tokens.sidebarSurface,
      onSurfaceVariant: tokens.secondaryText,
      outline: tokens.hairlineDivider,
      outlineVariant: tokens.hairlineDivider,
      shadow: tokens.shadowColor,
    );

    final baseTextTheme = isDark
        ? Typography.material2021().white
        : Typography.material2021().black;

    final textTheme = baseTextTheme.copyWith(
      headlineLarge: baseTextTheme.headlineLarge?.copyWith(
        color: tokens.primaryText,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.3,
      ),
      headlineMedium: baseTextTheme.headlineMedium?.copyWith(
        color: tokens.primaryText,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.3,
      ),
      headlineSmall: baseTextTheme.headlineSmall?.copyWith(
        color: tokens.primaryText,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.3,
      ),
      titleLarge: baseTextTheme.titleLarge?.copyWith(
        color: tokens.primaryText,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.3,
      ),
      titleMedium: baseTextTheme.titleMedium?.copyWith(
        color: tokens.primaryText,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.3,
      ),
      titleSmall: baseTextTheme.titleSmall?.copyWith(
        color: tokens.primaryText,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.3,
      ),
      bodyLarge: baseTextTheme.bodyLarge?.copyWith(color: tokens.primaryText),
      bodyMedium: baseTextTheme.bodyMedium?.copyWith(color: tokens.primaryText),
      bodySmall: baseTextTheme.bodySmall?.copyWith(color: tokens.secondaryText),
      labelLarge: baseTextTheme.labelLarge?.copyWith(
        color: tokens.primaryText,
        fontWeight: FontWeight.w500,
      ),
      labelMedium: baseTextTheme.labelMedium?.copyWith(
        color: tokens.secondaryText,
      ),
      labelSmall: baseTextTheme.labelSmall?.copyWith(color: tokens.mutedText),
    );

    final hitSize = Size(tokens.minHitTarget, tokens.minHitTarget);

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: tokens.canvasBackground,
      canvasColor: tokens.canvasBackground,
      cardColor: tokens.cardSurface,
      dividerColor: tokens.hairlineDivider,
      textTheme: textTheme,
      dividerTheme: DividerThemeData(
        thickness: tokens.hairlineWidth,
        space: tokens.hairlineWidth,
        color: tokens.hairlineDivider,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: tokens.sidebarSurface,
        foregroundColor: tokens.primaryText,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: textTheme.titleMedium,
      ),
      cardTheme: CardThemeData(
        color: tokens.cardSurface,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: tokens.hairlineDivider,
            width: tokens.hairlineWidth,
          ),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: tokens.modalSurface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: tokens.hairlineDivider,
            width: tokens.hairlineWidth,
          ),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: tokens.modalSurface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(
            color: tokens.hairlineDivider,
            width: tokens.hairlineWidth,
          ),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          minimumSize: hitSize,
          tapTargetSize: MaterialTapTargetSize.padded,
          foregroundColor: tokens.primaryText,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: hitSize,
          tapTargetSize: MaterialTapTargetSize.padded,
          foregroundColor: tokens.accent,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: hitSize,
          tapTargetSize: MaterialTapTargetSize.padded,
          backgroundColor: tokens.accent,
          foregroundColor: onAccent,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: hitSize,
          tapTargetSize: MaterialTapTargetSize.padded,
          foregroundColor: tokens.primaryText,
          side: BorderSide(
            color: tokens.hairlineDivider,
            width: tokens.hairlineWidth,
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: tokens.cardSurface,
        hintStyle: TextStyle(color: tokens.mutedText),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(
            color: tokens.hairlineDivider,
            width: tokens.hairlineWidth,
          ),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(
            color: tokens.hairlineDivider,
            width: tokens.hairlineWidth,
          ),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: tokens.accent, width: 1.5),
        ),
      ),
      extensions: <ThemeExtension<dynamic>>[tokens],
    );
  }
}
