import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme_tokens.dart';

/// Luminance/hue-preserving color inversion matrix (`Invert` composed with
/// W3C `hue-rotate(180deg)`). White pages become true black (`#000000`),
/// black text becomes crisp white (`#FFFFFF`), and colored diagrams/highlights
/// preserve their original hue family for comfortable OLED Dark reading.
const List<double> smartPdfInvertMatrix = <double>[
  0.574, -1.430, -0.144, 0.0, 255.0,
  -0.426, -0.430, -0.144, 0.0, 255.0,
  -0.426, -1.430, 0.856, 0.0, 255.0,
  0.0, 0.0, 0.0, 1.0, 0.0,
];

/// Returns `true` only when the user enabled Smart PDF Dark Mode AND the
/// workspace theme is currently [AppThemeMode.oledDark].
bool shouldApplySmartPdfDarkMode({
  required bool smartPdfDarkMode,
  required AppThemeMode themeMode,
}) {
  return smartPdfDarkMode && themeMode == AppThemeMode.oledDark;
}

/// Builds the [ColorFilter] applied strictly to the PDF backing layer, or
/// `null` when inversion is disabled.
ColorFilter? buildSmartPdfColorFilter(bool enabled) {
  if (!enabled) {
    return null;
  }
  return const ColorFilter.matrix(smartPdfInvertMatrix);
}
