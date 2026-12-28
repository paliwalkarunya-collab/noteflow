import 'dart:ui' show Brightness, Color;

import '../../models/note_page.dart';
import 'app_theme_tokens.dart';

/// Returns `true` when [color] has low luminance and needs light-contrast
/// template lines or screen highlighter blending.
bool isDarkPaperColor(Color color) => color.computeLuminance() < 0.35;

/// Derives the Flutter [Brightness] corresponding to [tokens].
Brightness brightnessForThemeTokens(AppThemeTokens? tokens) {
  return tokens?.mode == AppThemeMode.oledDark
      ? Brightness.dark
      : Brightness.light;
}

/// Resolves the effective [AppThemeTokens] from [themeTokens] and [brightness].
AppThemeTokens resolveEffectiveThemeTokens({
  AppThemeTokens? themeTokens,
  Brightness? brightness,
}) {
  if (themeTokens != null &&
      (brightness == null ||
          brightnessForThemeTokens(themeTokens) == brightness)) {
    return themeTokens;
  }
  final effectiveBrightness =
      brightness ?? brightnessForThemeTokens(themeTokens);
  return effectiveBrightness == Brightness.dark
      ? AppThemeTokens.oledDarkSoft
      : AppThemeTokens.lightPaper;
}

/// Resolves the exact background color for [page].
///
/// Pages with an explicit ARGB color (`paperColorValue != 0`) return that exact
/// color verbatim without luminance heuristics or black/white overrides. Legacy
/// pages (`paperColorValue == 0`) resolve to the active editor theme's paper
/// surface matching [themeTokens] or [brightness].
Color resolvePagePaperColor(
  NotePage page,
  Brightness brightness, {
  AppThemeTokens? themeTokens,
}) {
  if (page.paperColorValue != kThemePaperColorSentinel) {
    return Color(page.paperColorValue);
  }
  return resolveEffectiveThemeTokens(
    themeTokens: themeTokens,
    brightness: brightness,
  ).paperSurface;
}

/// Resolves the template dot/grid/line color against [resolvedPaperColor].
Color resolveTemplateLineColor(
  Color resolvedPaperColor, {
  NotePage? page,
  AppThemeTokens? themeTokens,
}) {
  if (page?.templateLineColorValue != null) {
    return Color(page!.templateLineColorValue!);
  }
  if (themeTokens != null &&
      themeTokens.paperSurface.toARGB32() == resolvedPaperColor.toARGB32()) {
    return themeTokens.templateLineColor;
  }
  return isDarkPaperColor(resolvedPaperColor)
      ? const Color(0xFF3A3A3E)
      : const Color(0xFFD0D5DD);
}

/// Returns whether highlighter strokes on [page] should use dark-paper
/// (`screen`) rather than light-paper (`multiply`) blend mode.
bool isDarkPaperInkContext(
  NotePage page, {
  required Color resolvedPaperColor,
  AppThemeTokens? themeTokens,
  bool smartPdfDarkMode = false,
}) {
  if (page.isPdfPage) {
    return themeTokens != null &&
        smartPdfDarkMode &&
        themeTokens.mode == AppThemeMode.oledDark;
  }
  return isDarkPaperColor(resolvedPaperColor);
}
