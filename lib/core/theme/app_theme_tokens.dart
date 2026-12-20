import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';

enum AppThemeMode { lightPaper, warmSepia, oledDark }

AppThemeMode parseAppThemeMode(String? raw) {
  if (raw == null || raw.isEmpty) {
    return AppThemeMode.lightPaper;
  }
  try {
    return AppThemeMode.values.byName(raw);
  } on ArgumentError {
    return AppThemeMode.lightPaper;
  }
}

@immutable
class AppThemeTokens extends ThemeExtension<AppThemeTokens> {
  const AppThemeTokens({
    required this.mode,
    required this.oledTrueBlack,
    required this.canvasBackground,
    required this.paperSurface,
    required this.sidebarSurface,
    required this.cardSurface,
    required this.floatingToolbarSurface,
    required this.modalSurface,
    required this.primaryText,
    required this.secondaryText,
    required this.mutedText,
    required this.hairlineDivider,
    required this.accent,
    required this.accentSoft,
    required this.destructive,
    required this.templateLineColor,
    required this.shadowColor,
    this.minHitTarget = 44.0,
    this.hairlineWidth = 1.0,
  });

  factory AppThemeTokens.fromMode(
    AppThemeMode mode, {
    bool oledTrueBlack = false,
  }) {
    switch (mode) {
      case AppThemeMode.lightPaper:
        return lightPaper;
      case AppThemeMode.warmSepia:
        return warmSepia;
      case AppThemeMode.oledDark:
        return oledTrueBlack ? oledDarkTrueBlack : oledDarkSoft;
    }
  }

  static const AppThemeTokens lightPaper = AppThemeTokens(
    mode: AppThemeMode.lightPaper,
    oledTrueBlack: false,
    canvasBackground: Color(0xFFF2F2F7),
    paperSurface: Color(0xFFFFFFFF),
    sidebarSurface: Color(0xFFF7F7FA),
    cardSurface: Color(0xFFFFFFFF),
    floatingToolbarSurface: Color(0xFFFCFCFE),
    modalSurface: Color(0xFFFFFFFF),
    primaryText: Color(0xFF1C1C1E),
    secondaryText: Color(0xFF48484A),
    mutedText: Color(0xFF8E8E93),
    hairlineDivider: Color(0xFFE5E5EA),
    accent: Color(0xFF2F5D8C),
    accentSoft: Color(0x1F2F5D8C),
    destructive: Color(0xFFC93B32),
    templateLineColor: Color(0xFFD1D5DB),
    shadowColor: Color(0x14000000),
  );

  static const AppThemeTokens warmSepia = AppThemeTokens(
    mode: AppThemeMode.warmSepia,
    oledTrueBlack: false,
    canvasBackground: Color(0xFFEDE6D8),
    paperSurface: Color(0xFFFBF7EE),
    sidebarSurface: Color(0xFFF3ECE0),
    cardSurface: Color(0xFFFAF5EB),
    floatingToolbarSurface: Color(0xFFFAF5EB),
    modalSurface: Color(0xFFFBF7EE),
    primaryText: Color(0xFF2C241B),
    secondaryText: Color(0xFF5A4D3E),
    mutedText: Color(0xFF8C7D6B),
    hairlineDivider: Color(0xFFDFD5C3),
    accent: Color(0xFF8A5A36),
    accentSoft: Color(0x1F8A5A36),
    destructive: Color(0xFFB83B2E),
    templateLineColor: Color(0xFFD9CEBC),
    shadowColor: Color(0x142C241B),
  );

  static const AppThemeTokens oledDarkSoft = AppThemeTokens(
    mode: AppThemeMode.oledDark,
    oledTrueBlack: false,
    canvasBackground: Color(0xFF111113),
    paperSurface: Color(0xFF1C1C1E),
    sidebarSurface: Color(0xFF161618),
    cardSurface: Color(0xFF1C1C1E),
    floatingToolbarSurface: Color(0xFF242426),
    modalSurface: Color(0xFF1C1C1E),
    primaryText: Color(0xFFF2F2F7),
    secondaryText: Color(0xFFAEAEB2),
    mutedText: Color(0xFF8E8E93),
    hairlineDivider: Color(0xFF2C2C2E),
    accent: Color(0xFF6B9AD0),
    accentSoft: Color(0x296B9AD0),
    destructive: Color(0xFFFF5A52),
    templateLineColor: Color(0xFF2F2F35),
    shadowColor: Color(0x40000000),
  );

  static const AppThemeTokens oledDarkTrueBlack = AppThemeTokens(
    mode: AppThemeMode.oledDark,
    oledTrueBlack: true,
    canvasBackground: Color(0xFF000000),
    paperSurface: Color(0xFF000000),
    sidebarSurface: Color(0xFF000000),
    cardSurface: Color(0xFF1C1C1E),
    floatingToolbarSurface: Color(0xFF141416),
    modalSurface: Color(0xFF1C1C1E),
    primaryText: Color(0xFFF2F2F7),
    secondaryText: Color(0xFFAEAEB2),
    mutedText: Color(0xFF8E8E93),
    hairlineDivider: Color(0xFF2C2C2E),
    accent: Color(0xFF6B9AD0),
    accentSoft: Color(0x296B9AD0),
    destructive: Color(0xFFFF5A52),
    templateLineColor: Color(0xFF242428),
    shadowColor: Color(0x66000000),
  );

  final AppThemeMode mode;
  final bool oledTrueBlack;
  final Color canvasBackground;
  final Color paperSurface;
  final Color sidebarSurface;
  final Color cardSurface;
  final Color floatingToolbarSurface;
  final Color modalSurface;
  final Color primaryText;
  final Color secondaryText;
  final Color mutedText;
  final Color hairlineDivider;
  final Color accent;
  final Color accentSoft;
  final Color destructive;
  final Color templateLineColor;
  final Color shadowColor;
  final double minHitTarget;
  final double hairlineWidth;

  @override
  AppThemeTokens copyWith({
    AppThemeMode? mode,
    bool? oledTrueBlack,
    Color? canvasBackground,
    Color? paperSurface,
    Color? sidebarSurface,
    Color? cardSurface,
    Color? floatingToolbarSurface,
    Color? modalSurface,
    Color? primaryText,
    Color? secondaryText,
    Color? mutedText,
    Color? hairlineDivider,
    Color? accent,
    Color? accentSoft,
    Color? destructive,
    Color? templateLineColor,
    Color? shadowColor,
    double? minHitTarget,
    double? hairlineWidth,
  }) {
    return AppThemeTokens(
      mode: mode ?? this.mode,
      oledTrueBlack: oledTrueBlack ?? this.oledTrueBlack,
      canvasBackground: canvasBackground ?? this.canvasBackground,
      paperSurface: paperSurface ?? this.paperSurface,
      sidebarSurface: sidebarSurface ?? this.sidebarSurface,
      cardSurface: cardSurface ?? this.cardSurface,
      floatingToolbarSurface:
          floatingToolbarSurface ?? this.floatingToolbarSurface,
      modalSurface: modalSurface ?? this.modalSurface,
      primaryText: primaryText ?? this.primaryText,
      secondaryText: secondaryText ?? this.secondaryText,
      mutedText: mutedText ?? this.mutedText,
      hairlineDivider: hairlineDivider ?? this.hairlineDivider,
      accent: accent ?? this.accent,
      accentSoft: accentSoft ?? this.accentSoft,
      destructive: destructive ?? this.destructive,
      templateLineColor: templateLineColor ?? this.templateLineColor,
      shadowColor: shadowColor ?? this.shadowColor,
      minHitTarget: minHitTarget ?? this.minHitTarget,
      hairlineWidth: hairlineWidth ?? this.hairlineWidth,
    );
  }

  @override
  AppThemeTokens lerp(ThemeExtension<AppThemeTokens>? other, double t) {
    if (other is! AppThemeTokens) {
      return this;
    }
    return AppThemeTokens(
      mode: t < 0.5 ? mode : other.mode,
      oledTrueBlack: t < 0.5 ? oledTrueBlack : other.oledTrueBlack,
      canvasBackground: Color.lerp(
        canvasBackground,
        other.canvasBackground,
        t,
      )!,
      paperSurface: Color.lerp(paperSurface, other.paperSurface, t)!,
      sidebarSurface: Color.lerp(sidebarSurface, other.sidebarSurface, t)!,
      cardSurface: Color.lerp(cardSurface, other.cardSurface, t)!,
      floatingToolbarSurface: Color.lerp(
        floatingToolbarSurface,
        other.floatingToolbarSurface,
        t,
      )!,
      modalSurface: Color.lerp(modalSurface, other.modalSurface, t)!,
      primaryText: Color.lerp(primaryText, other.primaryText, t)!,
      secondaryText: Color.lerp(secondaryText, other.secondaryText, t)!,
      mutedText: Color.lerp(mutedText, other.mutedText, t)!,
      hairlineDivider: Color.lerp(hairlineDivider, other.hairlineDivider, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentSoft: Color.lerp(accentSoft, other.accentSoft, t)!,
      destructive: Color.lerp(destructive, other.destructive, t)!,
      templateLineColor: Color.lerp(
        templateLineColor,
        other.templateLineColor,
        t,
      )!,
      shadowColor: Color.lerp(shadowColor, other.shadowColor, t)!,
      minHitTarget:
          lerpDouble(minHitTarget, other.minHitTarget, t) ?? minHitTarget,
      hairlineWidth:
          lerpDouble(hairlineWidth, other.hairlineWidth, t) ?? hairlineWidth,
    );
  }
}

extension AppThemeBuildContext on BuildContext {
  AppThemeTokens get tokens => Theme.of(this).extension<AppThemeTokens>()!;
}
