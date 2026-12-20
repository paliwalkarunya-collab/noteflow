import 'package:flutter/foundation.dart';

import '../core/theme/app_theme_tokens.dart';

enum ToolbarDockEdge { top, bottom, left, right }

ToolbarDockEdge _parseToolbarDockEdge(String? raw) {
  if (raw == null || raw.isEmpty) {
    return ToolbarDockEdge.top;
  }
  try {
    return ToolbarDockEdge.values.byName(raw);
  } on ArgumentError {
    return ToolbarDockEdge.top;
  }
}

@immutable
class AppSettings {
  AppSettings({
    this.themeMode = AppThemeMode.lightPaper,
    this.oledTrueBlack = false,
    this.toolbarDockEdge = ToolbarDockEdge.top,
    this.applePencilOnly = false,
    this.smartPdfDarkMode = false,
    List<int> customPaletteColors = defaultPaletteColors,
  }) : customPaletteColors = List<int>.unmodifiable(
          customPaletteColors.isEmpty
              ? defaultPaletteColors
              : customPaletteColors,
        );

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    final rawColors = json['customPaletteColors'] as List<dynamic>?;
    final parsedColors = rawColors == null || rawColors.isEmpty
        ? defaultPaletteColors
        : rawColors.map((dynamic e) => (e as num).toInt()).toList();
    return AppSettings(
      themeMode: parseAppThemeMode(json['themeMode'] as String?),
      oledTrueBlack: json['oledTrueBlack'] as bool? ?? false,
      toolbarDockEdge: _parseToolbarDockEdge(json['toolbarDockEdge'] as String?),
      applePencilOnly: json['applePencilOnly'] as bool? ?? false,
      smartPdfDarkMode: json['smartPdfDarkMode'] as bool? ?? false,
      customPaletteColors: parsedColors,
    );
  }

  static const List<int> defaultPaletteColors = <int>[
    0xFF1C1C1E,
    0xFF2F5D8C,
    0xFFC93B32,
    0xFF2E7D5B,
    0xFFD97706,
    0xFF6B4C9A,
  ];

  final AppThemeMode themeMode;
  final bool oledTrueBlack;
  final ToolbarDockEdge toolbarDockEdge;
  final bool applePencilOnly;
  final bool smartPdfDarkMode;
  final List<int> customPaletteColors;

  AppSettings copyWith({
    AppThemeMode? themeMode,
    bool? oledTrueBlack,
    ToolbarDockEdge? toolbarDockEdge,
    bool? applePencilOnly,
    bool? smartPdfDarkMode,
    List<int>? customPaletteColors,
  }) {
    return AppSettings(
      themeMode: themeMode ?? this.themeMode,
      oledTrueBlack: oledTrueBlack ?? this.oledTrueBlack,
      toolbarDockEdge: toolbarDockEdge ?? this.toolbarDockEdge,
      applePencilOnly: applePencilOnly ?? this.applePencilOnly,
      smartPdfDarkMode: smartPdfDarkMode ?? this.smartPdfDarkMode,
      customPaletteColors: customPaletteColors ?? this.customPaletteColors,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'themeMode': themeMode.name,
      'oledTrueBlack': oledTrueBlack,
      'toolbarDockEdge': toolbarDockEdge.name,
      'applePencilOnly': applePencilOnly,
      'smartPdfDarkMode': smartPdfDarkMode,
      'customPaletteColors': customPaletteColors,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is AppSettings &&
        other.themeMode == themeMode &&
        other.oledTrueBlack == oledTrueBlack &&
        other.toolbarDockEdge == toolbarDockEdge &&
        other.applePencilOnly == applePencilOnly &&
        other.smartPdfDarkMode == smartPdfDarkMode &&
        listEquals(other.customPaletteColors, customPaletteColors);
  }

  @override
  int get hashCode => Object.hash(
        themeMode,
        oledTrueBlack,
        toolbarDockEdge,
        applePencilOnly,
        smartPdfDarkMode,
        Object.hashAll(customPaletteColors),
      );
}
