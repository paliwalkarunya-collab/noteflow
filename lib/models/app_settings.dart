import 'package:flutter/foundation.dart';

import '../core/theme/app_theme_tokens.dart';
import 'brush_preset.dart';

enum ToolbarDockEdge { top, bottom, left, right, floating }

enum DriveSyncMode { appsScriptBridge, oauthBearer }

DriveSyncMode parseDriveSyncMode(String? raw) {
  if (raw == null || raw.isEmpty) {
    return DriveSyncMode.appsScriptBridge;
  }
  try {
    return DriveSyncMode.values.byName(raw);
  } on ArgumentError {
    return DriveSyncMode.appsScriptBridge;
  }
}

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

class ToolbarToolIds {
  const ToolbarToolIds._();

  static const String hand = 'hand';
  static const String pen = 'pen';
  static const String highlighter = 'highlighter';
  static const String eraser = 'eraser';
  static const String lasso = 'lasso';
  static const String tape = 'tape';
  static const String text = 'text';
  static const String elements = 'elements';
  static const String image = 'image';
  static const String scan = 'scan';
  static const String pageAudio = 'pageAudio';

  static const List<String> defaultOrder = <String>[
    hand,
    pen,
    highlighter,
    eraser,
    lasso,
    tape,
    text,
    elements,
    image,
    scan,
    pageAudio,
  ];

  static final Set<String> _known = defaultOrder.toSet();

  static List<String> normalizeOrder(Iterable<String>? raw) {
    if (raw == null) {
      return defaultOrder;
    }
    final seen = <String>{};
    final result = <String>[];
    for (final id in raw) {
      if (_known.contains(id) && seen.add(id)) {
        result.add(id);
      }
    }
    for (final id in defaultOrder) {
      if (seen.add(id)) {
        result.add(id);
      }
    }
    return List<String>.unmodifiable(result);
  }

  static List<String> normalizeHidden(
    Iterable<String>? raw, {
    required List<String> order,
  }) {
    if (raw == null) {
      return const <String>[];
    }
    final seen = <String>{};
    final result = <String>[];
    for (final id in raw) {
      if (_known.contains(id) && seen.add(id)) {
        result.add(id);
      }
    }
    if (result.length >= order.length && order.isNotEmpty) {
      result.remove(pen);
      if (result.length >= order.length) {
        result.removeLast();
      }
    }
    return List<String>.unmodifiable(result);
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
    List<String>? toolbarToolOrder,
    List<String> hiddenToolbarTools = const <String>[],
    this.driveSyncEnabled = false,
    this.driveSyncMode = DriveSyncMode.appsScriptBridge,
    this.driveOAuthToken,
    this.driveFolderId,
    this.driveAppsScriptUrl,
    this.driveAppsScriptSecret,
    this.driveLastSyncAt,
    this.driveIncludeJsonBackup = false,
  })  : customPaletteColors = List<int>.unmodifiable(
          customPaletteColors.isEmpty
              ? defaultPaletteColors
              : customPaletteColors,
        ),
        brushPresets = List<BrushPreset>.unmodifiable(brushPresets),
        openNotebookIds = List<String>.unmodifiable(openNotebookIds),
        toolbarToolOrder = ToolbarToolIds.normalizeOrder(toolbarToolOrder),
        hiddenToolbarTools = ToolbarToolIds.normalizeHidden(
          hiddenToolbarTools,
          order: ToolbarToolIds.normalizeOrder(toolbarToolOrder),
        );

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
    final rawToolOrder = json['toolbarToolOrder'] as List<dynamic>?;
    final parsedToolOrder = rawToolOrder?.whereType<String>().toList();
    final rawHiddenTools = json['hiddenToolbarTools'] as List<dynamic>?;
    final parsedHiddenTools = rawHiddenTools == null
        ? const <String>[]
        : rawHiddenTools.whereType<String>().toList();
    final rawLastSync = json['driveLastSyncAt'] as String?;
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
      toolbarToolOrder: parsedToolOrder,
      hiddenToolbarTools: parsedHiddenTools,
      driveSyncEnabled: json['driveSyncEnabled'] as bool? ?? false,
      driveSyncMode: parseDriveSyncMode(json['driveSyncMode'] as String?),
      driveOAuthToken: json['driveOAuthToken'] as String?,
      driveFolderId: json['driveFolderId'] as String?,
      driveAppsScriptUrl: json['driveAppsScriptUrl'] as String?,
      driveAppsScriptSecret: json['driveAppsScriptSecret'] as String?,
      driveLastSyncAt:
          rawLastSync == null ? null : DateTime.tryParse(rawLastSync),
      driveIncludeJsonBackup: json['driveIncludeJsonBackup'] as bool? ?? false,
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
  final List<String> toolbarToolOrder;
  final List<String> hiddenToolbarTools;
  final bool driveSyncEnabled;
  final DriveSyncMode driveSyncMode;
  final String? driveOAuthToken;
  final String? driveFolderId;
  final String? driveAppsScriptUrl;
  final String? driveAppsScriptSecret;
  final DateTime? driveLastSyncAt;
  final bool driveIncludeJsonBackup;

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
    List<String>? toolbarToolOrder,
    List<String>? hiddenToolbarTools,
    bool? driveSyncEnabled,
    DriveSyncMode? driveSyncMode,
    String? driveOAuthToken,
    bool clearDriveOAuthToken = false,
    String? driveFolderId,
    bool clearDriveFolderId = false,
    String? driveAppsScriptUrl,
    bool clearDriveAppsScriptUrl = false,
    String? driveAppsScriptSecret,
    bool clearDriveAppsScriptSecret = false,
    DateTime? driveLastSyncAt,
    bool? driveIncludeJsonBackup,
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
      toolbarToolOrder: toolbarToolOrder ?? this.toolbarToolOrder,
      hiddenToolbarTools: hiddenToolbarTools ?? this.hiddenToolbarTools,
      driveSyncEnabled: driveSyncEnabled ?? this.driveSyncEnabled,
      driveSyncMode: driveSyncMode ?? this.driveSyncMode,
      driveOAuthToken: clearDriveOAuthToken
          ? null
          : (driveOAuthToken ?? this.driveOAuthToken),
      driveFolderId:
          clearDriveFolderId ? null : (driveFolderId ?? this.driveFolderId),
      driveAppsScriptUrl: clearDriveAppsScriptUrl
          ? null
          : (driveAppsScriptUrl ?? this.driveAppsScriptUrl),
      driveAppsScriptSecret: clearDriveAppsScriptSecret
          ? null
          : (driveAppsScriptSecret ?? this.driveAppsScriptSecret),
      driveLastSyncAt: driveLastSyncAt ?? this.driveLastSyncAt,
      driveIncludeJsonBackup:
          driveIncludeJsonBackup ?? this.driveIncludeJsonBackup,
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
      if (!listEquals(toolbarToolOrder, ToolbarToolIds.defaultOrder))
        'toolbarToolOrder': toolbarToolOrder,
      if (hiddenToolbarTools.isNotEmpty)
        'hiddenToolbarTools': hiddenToolbarTools,
      if (driveSyncEnabled) 'driveSyncEnabled': driveSyncEnabled,
      if (driveSyncMode != DriveSyncMode.appsScriptBridge)
        'driveSyncMode': driveSyncMode.name,
      if (driveOAuthToken != null) 'driveOAuthToken': driveOAuthToken,
      if (driveFolderId != null) 'driveFolderId': driveFolderId,
      if (driveAppsScriptUrl != null) 'driveAppsScriptUrl': driveAppsScriptUrl,
      if (driveAppsScriptSecret != null)
        'driveAppsScriptSecret': driveAppsScriptSecret,
      if (driveLastSyncAt != null)
        'driveLastSyncAt': driveLastSyncAt!.toIso8601String(),
      if (driveIncludeJsonBackup)
        'driveIncludeJsonBackup': driveIncludeJsonBackup,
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
        listEquals(other.openNotebookIds, openNotebookIds) &&
        listEquals(other.toolbarToolOrder, toolbarToolOrder) &&
        listEquals(other.hiddenToolbarTools, hiddenToolbarTools) &&
        other.driveSyncEnabled == driveSyncEnabled &&
        other.driveSyncMode == driveSyncMode &&
        other.driveOAuthToken == driveOAuthToken &&
        other.driveFolderId == driveFolderId &&
        other.driveAppsScriptUrl == driveAppsScriptUrl &&
        other.driveAppsScriptSecret == driveAppsScriptSecret &&
        other.driveLastSyncAt == driveLastSyncAt &&
        other.driveIncludeJsonBackup == driveIncludeJsonBackup;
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
        Object.hashAll(toolbarToolOrder),
        Object.hashAll(hiddenToolbarTools),
        Object.hash(
          driveSyncEnabled,
          driveSyncMode,
          driveOAuthToken,
          driveFolderId,
          driveAppsScriptUrl,
          driveAppsScriptSecret,
          driveLastSyncAt,
          driveIncludeJsonBackup,
        ),
      );
}
