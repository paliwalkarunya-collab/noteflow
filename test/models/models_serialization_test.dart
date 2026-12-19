import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noteflow/core/theme/app_theme.dart';
import 'package:noteflow/core/theme/app_theme_tokens.dart';
import 'package:noteflow/models/models.dart';

T _roundTrip<T>(
  T value,
  Map<String, dynamic> Function(T) toJson,
  T Function(Map<String, dynamic>) fromJson,
) {
  final encoded = jsonEncode(toJson(value));
  final decoded = jsonDecode(encoded) as Map<String, dynamic>;
  return fromJson(decoded);
}

void main() {
  group('Domain models JSON round-trip and immutability', () {
    test('StrokePoint round-trips and decodes integer JSON numbers to double',
        () {
      const point = StrokePoint(
        x: 120.5,
        y: 340.25,
        pressure: 0.82,
        tilt: 0.15,
        timestampMs: 1734638000123,
      );

      final restored = _roundTrip(
        point,
        (StrokePoint p) => p.toJson(),
        StrokePoint.fromJson,
      );
      expect(restored, equals(point));
      expect(restored.hashCode, equals(point.hashCode));

      final intJson = jsonDecode(
        '{"x":0,"y":1,"pressure":1,"tilt":0,"timestampMs":42}',
      ) as Map<String, dynamic>;
      final fromInts = StrokePoint.fromJson(intJson);
      expect(fromInts.x, isA<double>());
      expect(fromInts.y, isA<double>());
      expect(fromInts.pressure, isA<double>());
      expect(fromInts.tilt, isA<double>());
      expect(fromInts.x, 0.0);
      expect(fromInts.y, 1.0);
      expect(fromInts.pressure, 1.0);
      expect(fromInts.tilt, 0.0);
      expect(fromInts.timestampMs, 42);

      final copied = point.copyWith(x: 99.0, pressure: 0.4);
      expect(copied.x, 99.0);
      expect(copied.y, point.y);
      expect(copied.pressure, 0.4);
    });

    test('Stroke round-trips for pen, highlighter, and eraser', () {
      const points = <StrokePoint>[
        StrokePoint(x: 10, y: 20, pressure: 0.5, tilt: 0.0, timestampMs: 1),
        StrokePoint(x: 35.5, y: 48.25, pressure: 0.9, tilt: 0.2, timestampMs: 16),
      ];

      for (final tool in StrokeToolType.values) {
        final stroke = Stroke(
          id: 'stroke-${tool.name}',
          toolType: tool,
          colorValue: 0xFF2F5D8C,
          baseWidth: tool == StrokeToolType.highlighter ? 14.0 : 3.5,
          opacity: tool == StrokeToolType.highlighter ? 0.35 : 1.0,
          points: points,
        );

        final restored = _roundTrip(
          stroke,
          (Stroke s) => s.toJson(),
          Stroke.fromJson,
        );
        expect(restored, equals(stroke));
        expect(restored.hashCode, equals(stroke.hashCode));
        expect(
          () => restored.points.add(points.first),
          throwsUnsupportedError,
        );
      }

      final intEncodedStroke = Stroke.fromJson(
        jsonDecode(
          '{"id":"s-int","toolType":"pen","colorValue":4278190080,"baseWidth":3,"opacity":1,"points":[{"x":1,"y":2,"timestampMs":5}]}',
        ) as Map<String, dynamic>,
      );
      expect(intEncodedStroke.baseWidth, 3.0);
      expect(intEncodedStroke.opacity, 1.0);
      expect(intEncodedStroke.points.single.pressure, 0.5);
    });

    test('NoteLayer round-trips with strokes and unmodifiable list', () {
      final layer = NoteLayer(
        id: 'layer-1',
        name: 'Annotations',
        visible: false,
        locked: true,
        opacity: 0.75,
        strokes: <Stroke>[
          Stroke(
            id: 's1',
            toolType: StrokeToolType.pen,
            colorValue: 0xFF1C1C1E,
            baseWidth: 2.5,
            points: const <StrokePoint>[
              StrokePoint(x: 0, y: 0, timestampMs: 10),
              StrokePoint(x: 12, y: 18, timestampMs: 22),
            ],
          ),
        ],
      );

      final restored = _roundTrip(
        layer,
        (NoteLayer l) => l.toJson(),
        NoteLayer.fromJson,
      );
      expect(restored, equals(layer));
      expect(restored.hashCode, equals(layer.hashCode));
      expect(() => restored.strokes.clear(), throwsUnsupportedError);

      final unlocked = restored.copyWith(locked: false, visible: true);
      expect(unlocked.locked, isFalse);
      expect(unlocked.visible, isTrue);
      expect(unlocked.name, 'Annotations');
    });

    test(
        'NotePage round-trips across CanvasMode, PageSize, PaperTemplate, and paperColorValue',
        () {
      const expectedSizes = <PageSize, Size>{
        PageSize.a4: Size(595, 842),
        PageSize.b5: Size(499, 709),
        PageSize.letter: Size(612, 792),
        PageSize.custom: Size(768, 1024),
      };
      for (final entry in expectedSizes.entries) {
        expect(entry.key.logicalSize, entry.value);
      }

      var index = 0;
      for (final mode in CanvasMode.values) {
        for (final size in PageSize.values) {
          for (final template in PaperTemplate.values) {
            final paperColor =
                index.isEven ? kThemePaperColorSentinel : 0xFFFBF7EE;
            final page = NotePage(
              id: 'page-$index',
              index: index,
              canvasMode: mode,
              pageSize: size,
              template: template,
              paperColorValue: paperColor,
              layers: <NoteLayer>[
                NoteLayer(id: 'l-$index', name: 'Layer 1'),
              ],
            );

            final restored = _roundTrip(
              page,
              (NotePage p) => p.toJson(),
              NotePage.fromJson,
            );
            expect(restored, equals(page));
            expect(restored.hashCode, equals(page.hashCode));
            expect(restored.paperColorValue, paperColor);
            expect(() => restored.layers.clear(), throwsUnsupportedError);
            index++;
          }
        }
      }
    });

    test('Notebook round-trips with tags, folderId null/non-null, and copyWith',
        () {
      final createdAt = DateTime.utc(2026, 12, 19, 10, 30, 0);
      final updatedAt = DateTime.utc(2026, 12, 19, 14, 45, 30);

      final withFolder = Notebook(
        id: 'nb-1',
        title: 'Calculus II',
        folderId: 'folder-stem',
        tags: const <String>['#math/calculus', 'science/physics'],
        pinned: true,
        coverColorValue: 0xFF2F5D8C,
        createdAt: createdAt,
        updatedAt: updatedAt,
        pages: <NotePage>[
          NotePage(
            id: 'nb-1-page-1',
            index: 0,
            canvasMode: CanvasMode.infiniteCanvas,
            template: PaperTemplate.grid,
            layers: <NoteLayer>[
              NoteLayer(id: 'nb-1-layer-1', name: 'Layer 1'),
            ],
          ),
        ],
      );

      final restoredWithFolder = _roundTrip(
        withFolder,
        (Notebook n) => n.toJson(),
        Notebook.fromJson,
      );
      expect(restoredWithFolder, equals(withFolder));
      expect(restoredWithFolder.hashCode, equals(withFolder.hashCode));
      expect(restoredWithFolder.folderId, 'folder-stem');
      expect(
        restoredWithFolder.tags,
        equals(const <String>['#math/calculus', '#science/physics']),
      );
      expect(() => restoredWithFolder.tags.clear(), throwsUnsupportedError);
      expect(() => restoredWithFolder.pages.clear(), throwsUnsupportedError);

      final clearedFolder = withFolder.copyWith(clearFolderId: true);
      expect(clearedFolder.folderId, isNull);
      expect(clearedFolder.title, withFolder.title);

      final restoredWithoutFolder = _roundTrip(
        clearedFolder,
        (Notebook n) => n.toJson(),
        Notebook.fromJson,
      );
      expect(restoredWithoutFolder, equals(clearedFolder));
      expect(restoredWithoutFolder.folderId, isNull);
    });

    test('NoteFolder round-trips with parentId null/non-null and copyWith', () {
      const child = NoteFolder(
        id: 'folder-child',
        name: 'Linear Algebra',
        parentId: 'folder-root',
        colorValue: 0xFF2E7D5B,
        iconName: 'functions',
      );

      final restoredChild = _roundTrip(
        child,
        (NoteFolder f) => f.toJson(),
        NoteFolder.fromJson,
      );
      expect(restoredChild, equals(child));
      expect(restoredChild.hashCode, equals(child.hashCode));

      final detached = child.copyWith(clearParentId: true);
      expect(detached.parentId, isNull);
      expect(detached.name, child.name);

      final restoredDetached = _roundTrip(
        detached,
        (NoteFolder f) => f.toJson(),
        NoteFolder.fromJson,
      );
      expect(restoredDetached, equals(detached));
      expect(restoredDetached.parentId, isNull);
    });

    test('AppSettings round-trips across themes, oledTrueBlack, dock edges, and palette',
        () {
      for (final mode in AppThemeMode.values) {
        for (final edge in ToolbarDockEdge.values) {
          for (final trueBlack in <bool>[false, true]) {
            final settings = AppSettings(
              themeMode: mode,
              oledTrueBlack: trueBlack,
              toolbarDockEdge: edge,
              customPaletteColors: const <int>[
                0xFF1C1C1E,
                0xFF2F5D8C,
                0xFFC93B32,
              ],
            );

            final restored = _roundTrip(
              settings,
              (AppSettings s) => s.toJson(),
              AppSettings.fromJson,
            );
            expect(restored, equals(settings));
            expect(restored.hashCode, equals(settings.hashCode));
            expect(
              () => restored.customPaletteColors.add(0xFF000000),
              throwsUnsupportedError,
            );
          }
        }
      }

      final emptyPalette = AppSettings.fromJson(const <String, dynamic>{
        'themeMode': 'warmSepia',
        'oledTrueBlack': false,
        'toolbarDockEdge': 'left',
        'customPaletteColors': <int>[],
      });
      expect(emptyPalette.customPaletteColors, AppSettings.defaultPaletteColors);
    });
  });

  group('Model invariants and tag normalization', () {
    test('NotePage.fromJson synthesizes >= 1 default layer when missing or empty',
        () {
      final fromMissing = NotePage.fromJson(const <String, dynamic>{
        'id': 'p-missing',
        'index': 0,
      });
      expect(fromMissing.layers, isNotEmpty);
      expect(fromMissing.layers.first.id, 'p-missing-layer-1');
      expect(fromMissing.layers.first.name, 'Layer 1');

      final fromEmpty = NotePage.fromJson(const <String, dynamic>{
        'id': 'p-empty',
        'index': 2,
        'layers': <dynamic>[],
      });
      expect(fromEmpty.layers, isNotEmpty);
      expect(fromEmpty.layers.first.id, 'p-empty-layer-1');
      expect(fromEmpty.layers.first.name, 'Layer 1');
    });

    test(
        'Notebook.fromJson synthesizes >= 1 default page with >= 1 default layer when missing or empty',
        () {
      for (final rawPages in <Object?>[null, const <dynamic>[]]) {
        final json = <String, dynamic>{
          'id': 'nb-synth',
          'title': 'Synthesized',
          'coverColorValue': 0xFF2F5D8C,
          'createdAt': '2026-12-19T12:00:00.000Z',
          'updatedAt': '2026-12-19T12:00:00.000Z',
          'pages': ?rawPages,
        };
        final nb = Notebook.fromJson(json);
        expect(nb.pages.length, greaterThanOrEqualTo(1));
        expect(nb.pages.first.id, 'nb-synth-page-1');
        expect(nb.pages.first.index, 0);
        expect(nb.pages.first.layers.length, greaterThanOrEqualTo(1));
        expect(nb.pages.first.layers.first.id, 'nb-synth-page-1-layer-1');
        expect(nb.pages.first.layers.first.name, 'Layer 1');
      }
    });

    test('Notebook.normalizeTag normalizes, validates, and filters empty tags',
        () {
      expect(Notebook.normalizeTag('  math/calculus  '), '#math/calculus');
      expect(Notebook.normalizeTag('#math/calculus'), '#math/calculus');
      expect(Notebook.normalizeTag('###math//calculus/'), '#math/calculus');
      expect(Notebook.normalizeTag('  #  '), '');
      expect(Notebook.normalizeTag('###'), '');
      expect(Notebook.normalizeTag('///'), '');
      expect(Notebook.normalizeTag(''), '');
      expect(Notebook.normalizeTag('   '), '');

      final nb = Notebook(
        id: 'nb-tags',
        title: 'Tagged',
        tags: const <String>[
          '  ',
          '#',
          '###',
          ' math/calculus ',
          '#math/calculus',
          'design/ipad',
        ],
        coverColorValue: 0xFF2F5D8C,
        createdAt: DateTime.utc(2026, 12, 19),
        updatedAt: DateTime.utc(2026, 12, 19),
      );
      expect(nb.tags, equals(const <String>['#math/calculus', '#design/ipad']));
    });
  });

  group('Theme tokens and AppTheme.buildTheme sanity', () {
    const materialDefaultPurple = 0xFF6750A4;

    void expectNoMaterialPurple(ThemeData theme, AppThemeTokens tokens) {
      final schemeColors = <Color>[
        theme.colorScheme.primary,
        theme.colorScheme.secondary,
        theme.colorScheme.surface,
        theme.colorScheme.error,
        theme.colorScheme.primaryContainer,
        theme.colorScheme.secondaryContainer,
        tokens.accent,
        tokens.canvasBackground,
        tokens.paperSurface,
        tokens.cardSurface,
      ];
      for (final color in schemeColors) {
        expect(color.toARGB32(), isNot(materialDefaultPurple));
      }
    }

    test('builds all workspace themes with >= 44.0 hit targets and zero Material purple',
        () {
      final cases = <({
        AppThemeMode mode,
        bool oledTrueBlack,
        Brightness brightness,
        int expectedCanvasBg,
        int expectedPaper,
        int expectedCard,
      })>[
        (
          mode: AppThemeMode.lightPaper,
          oledTrueBlack: false,
          brightness: Brightness.light,
          expectedCanvasBg: 0xFFF2F2F7,
          expectedPaper: 0xFFFFFFFF,
          expectedCard: 0xFFFFFFFF,
        ),
        (
          mode: AppThemeMode.warmSepia,
          oledTrueBlack: false,
          brightness: Brightness.light,
          expectedCanvasBg: 0xFFEDE6D8,
          expectedPaper: 0xFFFBF7EE,
          expectedCard: 0xFFFAF5EB,
        ),
        (
          mode: AppThemeMode.oledDark,
          oledTrueBlack: false,
          brightness: Brightness.dark,
          expectedCanvasBg: 0xFF111113,
          expectedPaper: 0xFF1C1C1E,
          expectedCard: 0xFF1C1C1E,
        ),
        (
          mode: AppThemeMode.oledDark,
          oledTrueBlack: true,
          brightness: Brightness.dark,
          expectedCanvasBg: 0xFF000000,
          expectedPaper: 0xFF000000,
          expectedCard: 0xFF1C1C1E,
        ),
      ];

      for (final c in cases) {
        final theme = AppTheme.buildTheme(
          c.mode,
          oledTrueBlack: c.oledTrueBlack,
        );
        final tokens = theme.extension<AppThemeTokens>();
        expect(tokens, isNotNull);
        tokens!;

        expect(theme.brightness, c.brightness);
        expect(theme.colorScheme.brightness, c.brightness);
        expect(tokens.mode, c.mode);
        expect(tokens.oledTrueBlack, c.oledTrueBlack);
        expect(tokens.minHitTarget, greaterThanOrEqualTo(44.0));
        expect(tokens.hairlineWidth, 1.0);
        expect(theme.dividerTheme.thickness, 1.0);
        expect(theme.textTheme.titleMedium?.letterSpacing, -0.3);

        expect(tokens.canvasBackground.toARGB32(), c.expectedCanvasBg);
        expect(tokens.paperSurface.toARGB32(), c.expectedPaper);
        expect(tokens.cardSurface.toARGB32(), c.expectedCard);
        expect(theme.scaffoldBackgroundColor.toARGB32(), c.expectedCanvasBg);
        expect(theme.colorScheme.surface.toARGB32(), c.expectedCard);

        expect(
          theme.iconButtonTheme.style?.minimumSize?.resolve(<WidgetState>{}),
          const Size(44, 44),
        );
        expect(
          theme.textButtonTheme.style?.minimumSize?.resolve(<WidgetState>{}),
          const Size(44, 44),
        );

        expectNoMaterialPurple(theme, tokens);
      }

      final oledTrueBlackTokens = AppThemeTokens.fromMode(
        AppThemeMode.oledDark,
        oledTrueBlack: true,
      );
      expect(oledTrueBlackTokens.sidebarSurface.toARGB32(), 0xFF000000);
      expect(oledTrueBlackTokens.modalSurface.toARGB32(), 0xFF1C1C1E);
    });

    test('parseAppThemeMode and AppThemeTokens copyWith/lerp behave cleanly',
        () {
      expect(parseAppThemeMode('warmSepia'), AppThemeMode.warmSepia);
      expect(parseAppThemeMode('oledDark'), AppThemeMode.oledDark);
      expect(parseAppThemeMode('unknown_mode'), AppThemeMode.lightPaper);
      expect(parseAppThemeMode(null), AppThemeMode.lightPaper);

      final lerped = AppThemeTokens.lightPaper.lerp(
        AppThemeTokens.oledDarkTrueBlack,
        0.5,
      );
      expect(lerped.mode, AppThemeMode.oledDark);
      expect(lerped.oledTrueBlack, isTrue);

      final copied = AppThemeTokens.lightPaper.copyWith(minHitTarget: 48.0);
      expect(copied.minHitTarget, 48.0);
      expect(copied.accent, AppThemeTokens.lightPaper.accent);
    });
  });
}
