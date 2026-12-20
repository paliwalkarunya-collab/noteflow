import 'package:flutter/foundation.dart';

import '../core/theme/app_theme_tokens.dart';
import 'brush_preset.dart';

enum ToolbarDockEdge { top, bottom, left, right, floating }

enum ApplePencilGestureAction {
  toggleEraser,
  switchLastTool,
  toggleColorPalette,
  undo,
  none,
}

ApplePencilGestureAction parseApplePencilGestureAction(
  String? raw, {
  required ApplePencilGestureAction fallback,
}) {
  if (raw == null || raw.isEmpty) {
    return fallback;
  }
  try {
    return ApplePencilGestureAction.values.byName(raw);
  } on ArgumentError {
    return fallback;
  }
}

ToolbarDockEdge _parseToolbarDockEdge(String? raw) {
  if (raw == null || raw.isEmpty) {
    return ToolbarDockEdge.left;
  }
  try {
    return ToolbarDockEdge.values.byName(raw);
  } on ArgumentError {
    return ToolbarDockEdge.left;
  }
}

@immutable
class AppSettings {
  AppSettings({
    this.themeMode = AppThemeMode.lightPaper,
    this.oledTrueBlack = false,
    this.toolbarDockEdge = ToolbarDockEdge.left,
    this.floatingToolbarX,
    this.floatingToolbarY,
    this.applePencilOnly = false,
    this.pencilDoubleTapAction = ApplePencilGestureAction.toggleEraser,
    this.pencilSqueezeAction = ApplePencilGestureAction.toggleColorPalette,
    this.smartPdfDarkMode = false,
    List<int> customPaletteColors = defaultPaletteColors,
    List<BrushPreset> brushPresets = BrushPreset.defaultPresets,
    List<String> openNotebookIds = const <String>[],
  })  : customPaletteColors = List<int>.unmodifiable(
          customPaletteColors.isEmpty
              ? defaultPaletteColors
              : customPaletteColors,
        ),
        brushPresets = List<BrushPreset>.unmodifiable(brushPresets),
        openNotebookIds = List<String>.unmodifiable(openNotebookIds);

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    final rawColors = json['customPaletteColors'] as List<dynamic>?;
    final parsedColors = rawColors == null || rawColors.isEmpty
        ? defaultPaletteColors
        : rawColors.map((dynamic e) => (e as num).toInt()).toList();
    final rawPresets = json['brushPresets'] as List<dynamic>?;
    final parsedPresets = rawPresets == null || rawPresets.isEmpty
        ? BrushPreset.defaultPresets
        : rawPresets
            .map(
              (dynamic e) => BrushPreset.fromJson(e as Map<String, dynamic>),
            )
            .toList();
    final rawOpenTabs = json['openNotebookIds'] as List<dynamic>?;
    final parsedOpenTabs = rawOpenTabs == null
        ? const <String>[]
        : rawOpenTabs.whereType<String>().toList();
    return AppSettings(
      themeMode: parseAppThemeMode(json['themeMode'] as String?),
      oledTrueBlack: json['oledTrueBlack'] as bool? ?? false,
      toolbarDockEdge: _parseToolbarDockEdge(json['toolbarDockEdge'] as String?),
      floatingToolbarX: (json['floatingToolbarX'] as num?)?.toDouble(),
      floatingToolbarY: (json['floatingToolbarY'] as num?)?.toDouble(),
      applePencilOnly: json['applePencilOnly'] as bool? ?? false,
      pencilDoubleTapAction: parseApplePencilGestureAction(
        json['pencilDoubleTapAction'] as String?,
        fallback: ApplePencilGestureAction.toggleEraser,
      ),
      pencilSqueezeAction: parseApplePencilGestureAction(
        json['pencilSqueezeAction'] as String?,
        fallback: ApplePencilGestureAction.toggleColorPalette,
      ),
      smartPdfDarkMode: json['smartPdfDarkMode'] as bool? ?? false,
      customPaletteColors: parsedColors,
      brushPresets: parsedPresets,
      openNotebookIds: parsedOpenTabs,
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
  final double? floatingToolbarX;
  final double? floatingToolbarY;
  final bool applePencilOnly;
  final ApplePencilGestureAction pencilDoubleTapAction;
  final ApplePencilGestureAction pencilSqueezeAction;
  final bool smartPdfDarkMode;
  final List<int> customPaletteColors;
  final List<BrushPreset> brushPresets;
  final List<String> openNotebookIds;

  AppSettings copyWith({
    AppThemeMode? themeMode,
    bool? oledTrueBlack,
    ToolbarDockEdge? toolbarDockEdge,
    double? floatingToolbarX,
    double? floatingToolbarY,
    bool clearFloatingToolbarPosition = false,
    bool? applePencilOnly,
    ApplePencilGestureAction? pencilDoubleTapAction,
    ApplePencilGestureAction? pencilSqueezeAction,
    bool? smartPdfDarkMode,
    List<int>? customPaletteColors,
    List<BrushPreset>? brushPresets,
    List<String>? openNotebookIds,
  }) {
    return AppSettings(
      themeMode: themeMode ?? this.themeMode,
      oledTrueBlack: oledTrueBlack ?? this.oledTrueBlack,
      toolbarDockEdge: toolbarDockEdge ?? this.toolbarDockEdge,
      floatingToolbarX: clearFloatingToolbarPosition
          ? null
          : (floatingToolbarX ?? this.floatingToolbarX),
      floatingToolbarY: clearFloatingToolbarPosition
          ? null
          : (floatingToolbarY ?? this.floatingToolbarY),
      applePencilOnly: applePencilOnly ?? this.applePencilOnly,
      pencilDoubleTapAction:
          pencilDoubleTapAction ?? this.pencilDoubleTapAction,
      pencilSqueezeAction: pencilSqueezeAction ?? this.pencilSqueezeAction,
      smartPdfDarkMode: smartPdfDarkMode ?? this.smartPdfDarkMode,
      customPaletteColors: customPaletteColors ?? this.customPaletteColors,
      brushPresets: brushPresets ?? this.brushPresets,
      openNotebookIds: openNotebookIds ?? this.openNotebookIds,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'themeMode': themeMode.name,
      'oledTrueBlack': oledTrueBlack,
      'toolbarDockEdge': toolbarDockEdge.name,
      if (floatingToolbarX != null) 'floatingToolbarX': floatingToolbarX,
      if (floatingToolbarY != null) 'floatingToolbarY': floatingToolbarY,
      'applePencilOnly': applePencilOnly,
      'pencilDoubleTapAction': pencilDoubleTapAction.name,
      'pencilSqueezeAction': pencilSqueezeAction.name,
      'smartPdfDarkMode': smartPdfDarkMode,
      'customPaletteColors': customPaletteColors,
      'brushPresets':
          brushPresets.map((BrushPreset p) => p.toJson()).toList(),
      if (openNotebookIds.isNotEmpty) 'openNotebookIds': openNotebookIds,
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
        other.floatingToolbarX == floatingToolbarX &&
        other.floatingToolbarY == floatingToolbarY &&
        other.applePencilOnly == applePencilOnly &&
        other.pencilDoubleTapAction == pencilDoubleTapAction &&
        other.pencilSqueezeAction == pencilSqueezeAction &&
        other.smartPdfDarkMode == smartPdfDarkMode &&
        listEquals(other.customPaletteColors, customPaletteColors) &&
        listEquals(other.brushPresets, brushPresets) &&
        listEquals(other.openNotebookIds, openNotebookIds);
  }

  @override
  int get hashCode => Object.hash(
        themeMode,
        oledTrueBlack,
        toolbarDockEdge,
        floatingToolbarX,
        floatingToolbarY,
        applePencilOnly,
        pencilDoubleTapAction,
        pencilSqueezeAction,
        smartPdfDarkMode,
        Object.hashAll(customPaletteColors),
        Object.hashAll(brushPresets),
        Object.hashAll(openNotebookIds),
      );
}
