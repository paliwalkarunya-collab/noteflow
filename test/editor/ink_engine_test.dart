import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noteflow/features/editor/ink/brush_engine.dart';
import 'package:noteflow/features/editor/ink/eraser_engine.dart';
import 'package:noteflow/features/editor/ink/lasso_engine.dart';
import 'package:noteflow/features/editor/ink/layer_picture_cache.dart';
import 'package:noteflow/features/editor/ink/shape_recognizer.dart';
import 'package:noteflow/features/editor/editor_controller.dart';
import 'package:noteflow/features/editor/export/pdf_export_service.dart';
import 'package:noteflow/features/export/html_export_service.dart';
import 'package:noteflow/models/models.dart';
import 'package:noteflow/state/noteflow_controller.dart';
import 'package:noteflow/storage/in_memory_storage_backend.dart';
import 'package:noteflow/storage/notebook_repository.dart';

Future<({NoteflowController nf, EditorController editor})> _createEditor({
  Duration holdToShapeDelay = const Duration(milliseconds: 450),
}) async {
  final repo = LocalNotebookRepository(backend: InMemoryStorageBackend());
  final nf = NoteflowController(repository: repo);
  await nf.initialize();
  final editor = EditorController(
    noteflowController: nf,
    notebookId: nf.notebooks.first.id,
    holdToShapeDelay: holdToShapeDelay,
  );
  return (nf: nf, editor: editor);
}

class _CountingNoteflowController extends NoteflowController {
  _CountingNoteflowController({required super.repository});

  int updateNotebookCalls = 0;

  @override
  void updateNotebook(Notebook updated) {
    updateNotebookCalls++;
    super.updateNotebook(updated);
  }
}

void main() {
  group('Brush engine: smoothing, Catmull-Rom, and ribbon tessellation', () {
    test('smoothStrokePoints anchors endpoints and reduces jitter', () {
      final noisy = <StrokePoint>[
        const StrokePoint(x: 0, y: 0, timestampMs: 0),
        const StrokePoint(x: 10, y: 12, timestampMs: 10),
        const StrokePoint(x: 20, y: -12, timestampMs: 20),
        const StrokePoint(x: 30, y: 12, timestampMs: 30),
        const StrokePoint(x: 40, y: -12, timestampMs: 40),
        const StrokePoint(x: 50, y: 0, timestampMs: 50),
      ];

      final raw = smoothStrokePoints(noisy, smoothing: 0.0);
      final smoothed = smoothStrokePoints(noisy, smoothing: 0.8);

      expect(smoothed.first, noisy.first);
      expect(smoothed.last, noisy.last);
      final rawPeakY = raw.map((StrokePoint p) => p.y.abs()).reduce(math.max);
      final smoothPeakY =
          smoothed.map((StrokePoint p) => p.y.abs()).reduce(math.max);
      expect(smoothPeakY, lessThan(rawPeakY));
    });

    test('resampleCatmullRom smoothly subdivides and interpolates attributes', () {
      final raw = <StrokePoint>[
        const StrokePoint(x: 0, y: 0, pressure: 0.2, tilt: 0.0, timestampMs: 0),
        const StrokePoint(x: 20, y: 30, pressure: 0.6, tilt: 0.4, timestampMs: 20),
        const StrokePoint(x: 60, y: 10, pressure: 1.0, tilt: 0.8, timestampMs: 60),
      ];
      final resampled = resampleCatmullRom(raw, targetSpacing: 4.0);
      expect(resampled.length, greaterThan(raw.length));
      expect(resampled.first.x, 0.0);
      expect(resampled.last.x, 60.0);
      for (final p in resampled) {
        expect(p.x.isFinite, isTrue);
        expect(p.y.isFinite, isTrue);
        expect(p.pressure, inInclusiveRange(0.05, 1.0));
      }
    });

    test(
        'fountain ribbon varies width by pressure/tilt/velocity and tapers tips',
        () {
      final strokePts = <StrokePoint>[
        const StrokePoint(x: 0, y: 50, pressure: 0.2, tilt: 0.1, timestampMs: 0),
        const StrokePoint(x: 20, y: 50, pressure: 0.8, tilt: 0.3, timestampMs: 20),
        const StrokePoint(x: 50, y: 50, pressure: 1.0, tilt: 1.0, timestampMs: 80),
        const StrokePoint(x: 90, y: 50, pressure: 0.9, tilt: 0.8, timestampMs: 140),
        const StrokePoint(x: 130, y: 50, pressure: 0.3, tilt: 0.2, timestampMs: 160),
      ];

      final fountain = buildRibbonPolygon(
        strokePts,
        baseWidth: 6.0,
        brushProfile: BrushProfile.fountain,
        pressureCurve: 0.85,
        velocityTaper: 0.65,
        tiltShading: 0.55,
      );
      expect(fountain, isNotNull);
      final fWidths = fountain!.halfWidths;
      final midWidth = fWidths[fWidths.length ~/ 2];
      expect(midWidth, greaterThan(fWidths.first * 1.8));
      expect(midWidth, greaterThan(fWidths.last * 1.5));

      // Highlighter stays uniform width across the entire stroke.
      final hl = buildRibbonPolygon(
        strokePts,
        baseWidth: 16.0,
        brushProfile: BrushProfile.highlighter,
      );
      expect(hl, isNotNull);
      expect(hl!.halfWidths.every((double w) => (w - 8.0).abs() < 1e-6), isTrue);

      // Ballpoint responds subtly to pressure (much narrower variance than fountain).
      final bp = buildRibbonPolygon(
        strokePts,
        baseWidth: 6.0,
        brushProfile: BrushProfile.ballpoint,
        pressureCurve: 1.4,
        velocityTaper: 0.08,
      );
      expect(bp, isNotNull);
      final bpRatio = bp!.halfWidths.reduce(math.max) /
          bp.halfWidths.reduce(math.min);
      final fRatio = fWidths.reduce(math.max) / fWidths.reduce(math.min);
      expect(bpRatio, lessThan(fRatio));
    });

    test('sharp hairpin turn produces zero NaN/Inf and no extreme miter spike', () {
      final hairpin = <StrokePoint>[
        const StrokePoint(x: 0, y: 0, pressure: 0.8, timestampMs: 0),
        const StrokePoint(x: 100, y: 0, pressure: 0.8, timestampMs: 20),
        const StrokePoint(x: 102, y: 2, pressure: 0.8, timestampMs: 25),
        const StrokePoint(x: 2, y: 4, pressure: 0.8, timestampMs: 45),
      ];
      final ribbon = buildRibbonPolygon(
        hairpin,
        baseWidth: 10.0,
        brushProfile: BrushProfile.custom,
        pressureCurve: 1.0,
        velocityTaper: 0.2,
        tiltShading: 0.1,
      );
      expect(ribbon, isNotNull);
      for (final pt in ribbon!.outlinePoints) {
        expect(pt.dx.isFinite, isTrue);
        expect(pt.dy.isFinite, isTrue);
        // No vertex shoots wildly past bbox + reasonable cap/bevel margin.
        expect(pt.dx, inInclusiveRange(-30.0, 130.0));
        expect(pt.dy, inInclusiveRange(-30.0, 35.0));
      }
      final path = buildRibbonPath(ribbon);
      expect(path.getBounds().width, greaterThan(90.0));
    });

    test('exact 180-degree hairpin wraps outer bevel forward past apex', () {
      final exactReversal = <StrokePoint>[
        const StrokePoint(x: 0, y: 50, pressure: 0.8, timestampMs: 0),
        const StrokePoint(x: 100, y: 50, pressure: 0.8, timestampMs: 20),
        const StrokePoint(x: 0, y: 50, pressure: 0.8, timestampMs: 40),
      ];
      final ribbon = buildRibbonPolygon(
        exactReversal,
        baseWidth: 12.0,
        brushProfile: BrushProfile.custom,
      );
      expect(ribbon, isNotNull);
      final maxX = ribbon!.outlinePoints.map((Offset o) => o.dx).reduce(math.max);
      expect(maxX, greaterThan(104.0));
    });

    test('highlighter chisel stroke produces clean 4-corner parallelogram without notches',
        () {
      final hl = <StrokePoint>[
        const StrokePoint(x: 0, y: 50, timestampMs: 0),
        const StrokePoint(x: 100, y: 50, timestampMs: 20),
      ];
      final ribbon = buildRibbonPolygon(
        hl,
        baseWidth: 20.0,
        brushProfile: BrushProfile.highlighter,
      );
      expect(ribbon, isNotNull);
      expect(ribbon!.outlinePoints, hasLength(4));
      expect(ribbon.outlinePoints[0].dx, closeTo(3.5, 0.01));
      expect(ribbon.outlinePoints[1].dx, closeTo(103.5, 0.01));
      expect(ribbon.outlinePoints[2].dx, closeTo(96.5, 0.01));
      expect(ribbon.outlinePoints[3].dx, closeTo(-3.5, 0.01));
    });

    test('zero-phase smoothing keeps symmetric arc peak centered with no lag', () {
      final arc = <StrokePoint>[
        for (var i = 0; i <= 20; i++)
          StrokePoint(
            x: i * 10.0,
            y: math.sin((math.pi * i) / 20.0) * 100.0,
            timestampMs: i * 10,
          ),
      ];
      final smoothed = smoothStrokePoints(arc, smoothing: 1.0);
      var peakIdx = 0;
      var peakY = -1.0;
      for (var i = 0; i < smoothed.length; i++) {
        if (smoothed[i].y > peakY) {
          peakY = smoothed[i].y;
          peakIdx = i;
        }
      }
      expect(smoothed[peakIdx].x, closeTo(100.0, 5.0));
    });

    test('centripetal Catmull-Rom avoids wild overshoot on uneven point spacing', () {
      final uneven = <StrokePoint>[
        const StrokePoint(x: 0, y: 0, timestampMs: 0),
        const StrokePoint(x: 100, y: 0, timestampMs: 20),
        const StrokePoint(x: 102, y: 2, timestampMs: 25),
        const StrokePoint(x: 202, y: 2, timestampMs: 45),
      ];
      final resampled = resampleCatmullRom(uneven, targetSpacing: 8.0);
      for (final p in resampled) {
        expect(p.x, inInclusiveRange(-1.0, 203.0));
        expect(p.y, inInclusiveRange(-5.0, 7.0));
      }
    });

    test('duplicate timestampMs does not spike velocity or collapse fountain width', () {
      final pts = <StrokePoint>[
        const StrokePoint(x: 0, y: 50, pressure: 0.8, timestampMs: 10),
        const StrokePoint(x: 30, y: 50, pressure: 0.8, timestampMs: 10),
        const StrokePoint(x: 60, y: 50, pressure: 0.8, timestampMs: 10),
        const StrokePoint(x: 90, y: 50, pressure: 0.8, timestampMs: 10),
      ];
      final widths = computeRibbonHalfWidths(
        pts,
        baseWidth: 8.0,
        brushProfile: BrushProfile.fountain,
        pressureCurve: 1.0,
        velocityTaper: 0.8,
        tiltShading: 0.0,
      );
      expect(widths[1], greaterThan(2.5));
    });
  });

  group('Backwards-compatible Phase 1 JSON serialization', () {
    test('Stroke.fromJson supplies clean defaults for Phase 1 saved JSON', () {
      final legacyPen = Stroke.fromJson(
        jsonDecode(
          '{"id":"legacy-1","toolType":"pen","colorValue":4278190080,"baseWidth":3,"opacity":1,"points":[{"x":1,"y":2,"timestampMs":5}]}',
        ) as Map<String, dynamic>,
      );
      expect(legacyPen.brushProfile, BrushProfile.ballpoint);
      expect(legacyPen.smoothing, 0.0);
      expect(legacyPen.pressureCurve, 1.0);
      expect(legacyPen.velocityTaper, 0.0);
      expect(legacyPen.tiltShading, 0.0);
      expect(legacyPen.strokePattern, StrokePattern.solid);
      expect(legacyPen.shapeKind, isNull);

      final legacyHl = Stroke.fromJson(
        jsonDecode(
          '{"id":"legacy-hl","toolType":"highlighter","colorValue":4294967040,"baseWidth":14,"opacity":0.35,"points":[{"x":0,"y":0,"timestampMs":1}]}',
        ) as Map<String, dynamic>,
      );
      expect(legacyHl.brushProfile, BrushProfile.highlighter);

      // Full Phase 2 Stroke round-trips identically.
      final richStroke = Stroke(
        id: 'rich-1',
        toolType: StrokeToolType.pen,
        colorValue: 0xFF2F5D8C,
        baseWidth: 4.5,
        opacity: 1.0,
        brushProfile: BrushProfile.custom,
        smoothing: 0.65,
        pressureCurve: 1.6,
        velocityTaper: 0.4,
        tiltShading: 0.7,
        strokePattern: StrokePattern.dashed,
        shapeKind: SnappedShapeKind.arrow,
        points: const <StrokePoint>[
          StrokePoint(x: 10, y: 10, pressure: 0.5, tilt: 0.3, timestampMs: 1),
          StrokePoint(x: 120, y: 60, pressure: 0.9, tilt: 0.4, timestampMs: 50),
        ],
      );
      final decoded = Stroke.fromJson(
        jsonDecode(jsonEncode(richStroke.toJson())) as Map<String, dynamic>,
      );
      expect(decoded, equals(richStroke));
      expect(decoded.hashCode, equals(richStroke.hashCode));
    });

    test('AppSettings.fromJson defaults applePencilOnly to false and round-trips true',
        () {
      final legacy = AppSettings.fromJson(
        jsonDecode(
          '{"themeMode":"lightPaper","oledTrueBlack":false,"toolbarDockEdge":"top","customPaletteColors":[4278190080]}',
        ) as Map<String, dynamic>,
      );
      expect(legacy.applePencilOnly, isFalse);

      final updated = legacy.copyWith(applePencilOnly: true);
      final decoded = AppSettings.fromJson(
        jsonDecode(jsonEncode(updated.toJson())) as Map<String, dynamic>,
      );
      expect(decoded.applePencilOnly, isTrue);
      expect(decoded, equals(updated));
    });
  });

  group('LayerPictureCache baking & invalidation', () {
    test('caches unchanged layer, invalidates on stroke/opacity/darkPaper changes',
        () {
      final cache = LayerPictureCache();
      addTearDown(cache.dispose);

      final stroke = Stroke(
        id: 's1',
        toolType: StrokeToolType.pen,
        colorValue: 0xFF1C1C1E,
        baseWidth: 3.0,
        points: const <StrokePoint>[
          StrokePoint(x: 10, y: 10, timestampMs: 1),
          StrokePoint(x: 80, y: 40, timestampMs: 20),
        ],
      );
      final layer1 = NoteLayer(
        id: 'l1',
        name: 'Layer 1',
        strokes: <Stroke>[stroke],
      );
      const size = Size(400, 400);

      cache.pictureForLayer(layer1, size, isDarkPaper: false);
      expect(cache.cacheMisses, 1);
      expect(cache.cacheHits, 0);

      // Same layer instance -> hit.
      cache.pictureForLayer(layer1, size, isDarkPaper: false);
      expect(cache.cacheHits, 1);
      expect(cache.cacheMisses, 1);

      // Identical content copy -> hit.
      final layer1Copy = layer1.copyWith();
      cache.pictureForLayer(layer1Copy, size, isDarkPaper: false);
      expect(cache.cacheHits, 2);

      // Dark paper switch -> miss & re-bake.
      cache.pictureForLayer(layer1, size, isDarkPaper: true);
      expect(cache.cacheMisses, 2);

      // Opacity change -> miss & re-bake.
      cache.pictureForLayer(layer1.copyWith(opacity: 0.5), size, isDarkPaper: true);
      expect(cache.cacheMisses, 3);

      // Retain prunes removed layer IDs cleanly.
      cache.retainLayerIds(const <String>{});
      expect(cache.entryCount, 0);
      expect(cache.strokeGeometryEntryCount, 0);
    });

    test(
        'reuses cached stroke geometry across redraws for unchanged strokes, misses for modified/new strokes, bypasses shapes/baked strokes, and evicts LRU',
        () {
      final cache = LayerPictureCache(maxStrokeGeometryEntries: 2);
      addTearDown(cache.dispose);
      const size = Size(400, 400);

      final s1 = Stroke(
        id: 'g1',
        toolType: StrokeToolType.pen,
        colorValue: 0xFF1C1C1E,
        baseWidth: 3.0,
        smoothing: 0.4,
        points: const <StrokePoint>[
          StrokePoint(x: 10, y: 10, timestampMs: 0),
          StrokePoint(x: 50, y: 40, timestampMs: 12),
          StrokePoint(x: 90, y: 20, timestampMs: 24),
        ],
      );
      final s2 = Stroke(
        id: 'g2',
        toolType: StrokeToolType.pen,
        colorValue: 0xFF2F5D8C,
        baseWidth: 4.0,
        smoothing: 0.3,
        points: const <StrokePoint>[
          StrokePoint(x: 20, y: 100, timestampMs: 0),
          StrokePoint(x: 100, y: 100, timestampMs: 16),
        ],
      );
      final baked = Stroke(
        id: 'gb',
        toolType: StrokeToolType.highlighter,
        colorValue: 0xFFFFEB3B,
        baseWidth: 14.0,
        opacity: 0.35,
        points: const <StrokePoint>[
          StrokePoint(x: 0, y: 180, timestampMs: 0, width: 14.0),
          StrokePoint(x: 80, y: 180, timestampMs: 16, width: 14.0),
        ],
      );
      final shape = Stroke(
        id: 'gs',
        toolType: StrokeToolType.pen,
        colorValue: 0xFF1C1C1E,
        baseWidth: 3.0,
        shapeKind: SnappedShapeKind.line,
        points: const <StrokePoint>[
          StrokePoint(x: 10, y: 220, timestampMs: 0),
          StrokePoint(x: 90, y: 220, timestampMs: 16),
        ],
      );

      // Initial render: s1 and s2 miss once and are cached; baked & shape bypass.
      cache.pictureForLayer(
        NoteLayer(id: 'l-geo', name: 'Ink', strokes: <Stroke>[s1, s2, baked, shape]),
        size,
        isDarkPaper: false,
      );
      expect(cache.strokeGeometryMisses, 2);
      expect(cache.strokeGeometryHits, 0);
      expect(cache.strokeGeometryEntryCount, 2);

      // Layer redraw triggered by isDarkPaper toggle reuses BOTH s1 and s2.
      cache.pictureForLayer(
        NoteLayer(id: 'l-geo', name: 'Ink', strokes: <Stroke>[s1, s2, baked, shape]),
        size,
        isDarkPaper: true,
      );
      expect(cache.strokeGeometryMisses, 2);
      expect(cache.strokeGeometryHits, 2);

      // Modifying s2 (new Stroke instance) keeps s1 cached (hit), misses s2.
      final s2Modified = s2.copyWith(baseWidth: 6.0);
      cache.pictureForLayer(
        NoteLayer(id: 'l-geo', name: 'Ink', strokes: <Stroke>[s1, s2Modified]),
        size,
        isDarkPaper: true,
      );
      expect(cache.strokeGeometryHits, 3);
      expect(cache.strokeGeometryMisses, 3);
      // LRU cap of 2 evicts s2 (oldest) and keeps s1 (MRU) + s2Modified.
      expect(cache.strokeGeometryEvictedCount, 1);
      expect(cache.strokeGeometryEntryCount, 2);

      // Adding a brand-new stroke s3 keeps s1 hit (wait: s1 was touched before s2Modified),
      // misses s3, and evicts oldest entry so cache stays strictly bounded at 2.
      final s3 = Stroke(
        id: 'g3',
        toolType: StrokeToolType.pen,
        colorValue: 0xFF1C1C1E,
        baseWidth: 3.0,
        points: const <StrokePoint>[
          StrokePoint(x: 10, y: 260, timestampMs: 0),
          StrokePoint(x: 80, y: 260, timestampMs: 16),
        ],
      );
      cache.pictureForLayer(
        NoteLayer(id: 'l-geo', name: 'Ink', strokes: <Stroke>[s1, s2Modified, s3]),
        size,
        isDarkPaper: true,
      );
      expect(cache.strokeGeometryHits, 5);
      expect(cache.strokeGeometryMisses, 4);
      expect(cache.strokeGeometryEvictedCount, 2);
      expect(cache.strokeGeometryEntryCount, 2);

      // clear() releases both pictures and stroke geometry entries.
      cache.clear();
      expect(cache.entryCount, 0);
      expect(cache.strokeGeometryEntryCount, 0);
    });
  });

  group('Hold-to-Shape geometry classification & live snap commit', () {
    test('classifies line, arrow, rectangle, ellipse, and triangle accurately', () {
      // 1. Line (nearly horizontal -> snapped flat).
      final linePts = <StrokePoint>[
        for (var i = 0; i <= 10; i++)
          StrokePoint(
            x: 20.0 + i * 18.0,
            y: 100.0 + (i.isEven ? 1.5 : -1.5),
            timestampMs: i * 16,
          ),
      ];
      final line = classifyAndSnapShape(linePts);
      expect(line?.kind, SnappedShapeKind.line);
      expect(line!.points.first.y, closeTo(line.points.last.y, 0.5));

      // 2. Arrow (straight shaft + sharp pullback hook).
      final arrowPts = <StrokePoint>[
        for (var i = 0; i <= 8; i++)
          StrokePoint(x: 10.0 + i * 20.0, y: 100.0, timestampMs: i * 15),
        const StrokePoint(x: 145.0, y: 80.0, timestampMs: 160),
      ];
      final arrow = classifyAndSnapShape(arrowPts);
      expect(arrow?.kind, SnappedShapeKind.arrow);
      expect(arrow!.points.first.x, closeTo(10.0, 0.5));
      expect(arrow.points.last.x, closeTo(170.0, 0.5));

      // 3. Rectangle (closed 4-corner path).
      final rectPts = <StrokePoint>[
        const StrokePoint(x: 40, y: 40, timestampMs: 0),
        const StrokePoint(x: 120, y: 42, timestampMs: 20),
        const StrokePoint(x: 200, y: 40, timestampMs: 40),
        const StrokePoint(x: 202, y: 90, timestampMs: 60),
        const StrokePoint(x: 200, y: 140, timestampMs: 80),
        const StrokePoint(x: 120, y: 138, timestampMs: 100),
        const StrokePoint(x: 40, y: 140, timestampMs: 120),
        const StrokePoint(x: 42, y: 90, timestampMs: 140),
        const StrokePoint(x: 41, y: 42, timestampMs: 160),
      ];
      final rect = classifyAndSnapShape(rectPts);
      expect(rect?.kind, SnappedShapeKind.rectangle);

      // 4. Ellipse / Circle.
      final circlePts = <StrokePoint>[
        for (var i = 0; i <= 32; i++)
          StrokePoint(
            x: 150.0 + math.cos((2 * math.pi * i) / 32) * 60.0,
            y: 150.0 + math.sin((2 * math.pi * i) / 32) * 58.0,
            timestampMs: i * 10,
          ),
      ];
      final ellipse = classifyAndSnapShape(circlePts);
      expect(ellipse?.kind, SnappedShapeKind.ellipse);

      // 5. Triangle.
      final triPts = <StrokePoint>[
        const StrokePoint(x: 100, y: 20, timestampMs: 0),
        const StrokePoint(x: 140, y: 90, timestampMs: 30),
        const StrokePoint(x: 180, y: 160, timestampMs: 60),
        const StrokePoint(x: 100, y: 160, timestampMs: 90),
        const StrokePoint(x: 20, y: 160, timestampMs: 120),
        const StrokePoint(x: 60, y: 90, timestampMs: 150),
        const StrokePoint(x: 102, y: 22, timestampMs: 180),
      ];
      final triangle = classifyAndSnapShape(triPts);
      expect(triangle?.kind, SnappedShapeKind.triangle);

      // 6. Two-wing arrow (shaft 100px + two 22px wings).
      final twoWingArrow = <StrokePoint>[
        const StrokePoint(x: 0, y: 100, timestampMs: 0),
        const StrokePoint(x: 50, y: 100, timestampMs: 15),
        const StrokePoint(x: 100, y: 100, timestampMs: 30),
        const StrokePoint(x: 82, y: 84, timestampMs: 50),
        const StrokePoint(x: 100, y: 100, timestampMs: 70),
        const StrokePoint(x: 82, y: 116, timestampMs: 90),
      ];
      expect(classifyAndSnapShape(twoWingArrow)?.kind, SnappedShapeKind.arrow);

      // 7. Slightly wobbly 5-vertex hand-drawn rectangle stays rectangle (not ellipse).
      final wobblyRect = <StrokePoint>[
        const StrokePoint(x: 40, y: 40, timestampMs: 0),
        const StrokePoint(x: 110, y: 38, timestampMs: 15),
        const StrokePoint(x: 200, y: 40, timestampMs: 30),
        const StrokePoint(x: 204, y: 90, timestampMs: 45),
        const StrokePoint(x: 200, y: 140, timestampMs: 60),
        const StrokePoint(x: 120, y: 143, timestampMs: 75),
        const StrokePoint(x: 40, y: 140, timestampMs: 90),
        const StrokePoint(x: 37, y: 90, timestampMs: 105),
        const StrokePoint(x: 52, y: 50, timestampMs: 120),
        const StrokePoint(x: 42, y: 42, timestampMs: 135),
      ];
      expect(classifyAndSnapShape(wobblyRect)?.kind, SnappedShapeKind.rectangle);
    });

    test('updateSnappedShapeForDrag preserves closed shapes and arrows without jump/collapse',
        () {
      // Closed rectangle ending near top-left must NOT collapse on a 1px drag.
      final rectPts = <StrokePoint>[
        const StrokePoint(x: 40, y: 40, timestampMs: 0),
        const StrokePoint(x: 200, y: 40, timestampMs: 20),
        const StrokePoint(x: 200, y: 140, timestampMs: 40),
        const StrokePoint(x: 40, y: 140, timestampMs: 60),
        const StrokePoint(x: 41, y: 42, timestampMs: 80),
      ];
      final snappedRect = classifyAndSnapShape(rectPts)!;
      final nudgedRect = updateSnappedShapeForDrag(
        snappedRect,
        const Offset(42, 43),
      );
      final xs = nudgedRect.points.map((StrokePoint p) => p.x);
      final ys = nudgedRect.points.map((StrokePoint p) => p.y);
      expect(xs.reduce(math.max) - xs.reduce(math.min), greaterThan(140.0));
      expect(ys.reduce(math.max) - ys.reduce(math.min), greaterThan(85.0));

      // Arrow ending at pullback hook must NOT jump tip back to hook on 1px drag.
      final arrowPts = <StrokePoint>[
        const StrokePoint(x: 10, y: 100, timestampMs: 0),
        const StrokePoint(x: 90, y: 100, timestampMs: 15),
        const StrokePoint(x: 170, y: 100, timestampMs: 30),
        const StrokePoint(x: 145, y: 80, timestampMs: 50),
      ];
      final snappedArrow = classifyAndSnapShape(arrowPts)!;
      final nudgedArrow = updateSnappedShapeForDrag(
        snappedArrow,
        const Offset(146, 80),
      );
      expect(nudgedArrow.points.last.x, closeTo(171.0, 0.5));
      expect(nudgedArrow.points.last.y, closeTo(100.0, 0.5));

      // Right triangle keeps its right-angle shape after 1px drag.
      final rightTri = <StrokePoint>[
        const StrokePoint(x: 20, y: 20, timestampMs: 0),
        const StrokePoint(x: 20, y: 140, timestampMs: 20),
        const StrokePoint(x: 160, y: 140, timestampMs: 40),
        const StrokePoint(x: 21, y: 22, timestampMs: 60),
      ];
      final snappedTri = classifyAndSnapShape(rightTri)!;
      final nudgedTri = updateSnappedShapeForDrag(snappedTri, const Offset(22, 23));
      expect(nudgedTri.kind, SnappedShapeKind.triangle);
      final triXs = nudgedTri.points.map((StrokePoint p) => p.x).toList();
      // Right triangle has two vertices at x ≈ 20 (vertical leg).
      expect(triXs.where((double x) => x < 30.0).length, greaterThanOrEqualTo(2));
    });

    test('hold timer snaps live, allows endpoint adjustment, and commits 1 undoable stroke',
        () async {
      final ctx = await _createEditor(
        holdToShapeDelay: const Duration(milliseconds: 25),
      );
      addTearDown(ctx.nf.dispose);
      addTearDown(ctx.editor.dispose);

      ctx.editor.startStroke(
        const Offset(20, 100),
        const PointerDownEvent(position: Offset(20, 100)),
      );
      ctx.editor.updateStroke(
        const Offset(180, 102),
        const PointerMoveEvent(position: Offset(180, 102)),
      );
      // Hold still for > holdToShapeDelay.
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(ctx.editor.activeStrokeShapeKind, SnappedShapeKind.line);

      // Adjust endpoint while still holding.
      ctx.editor.updateStroke(
        const Offset(240, 160),
        const PointerMoveEvent(position: Offset(240, 160)),
      );
      expect(ctx.editor.activeStrokePoints.last.x, closeTo(240.0, 0.5));
      expect(ctx.editor.activeStrokePoints.last.y, closeTo(160.0, 0.5));

      ctx.editor.endStroke();
      final committed = ctx.editor.activeLayer!.strokes.single;
      expect(committed.shapeKind, SnappedShapeKind.line);
      expect(committed.points.last.x, closeTo(240.0, 0.5));

      // Single undo removes the snapped shape.
      ctx.editor.undo();
      expect(ctx.editor.activeLayer!.strokes, isEmpty);
    });
  });

  group('Dual Eraser Engine: precision split, highlighter-only, batched undo', () {
    test('splitStrokeByCircle trims middle, trims end, and clears shapeKind', () {
      var idSeq = 0;
      String nextId() => 'sub-${++idSeq}';

      final line = Stroke(
        id: 'line-1',
        toolType: StrokeToolType.pen,
        colorValue: 0xFF1C1C1E,
        baseWidth: 3.0,
        points: const <StrokePoint>[
          StrokePoint(x: 0, y: 50, pressure: 0.5, timestampMs: 0),
          StrokePoint(x: 200, y: 50, pressure: 0.5, timestampMs: 100),
        ],
      );
      final drawnHalfWidth = extractStrokeSegments(line).first.width * 0.5;
      final expectedGap = 20.0 + drawnHalfWidth;

      final middleSplit = splitStrokeByCircle(
        line,
        const Offset(100, 50),
        20.0,
        nextId,
      );
      expect(middleSplit, isNotNull);
      expect(middleSplit!, hasLength(2));
      expect(middleSplit[0].points.last.x, closeTo(100.0 - expectedGap, 0.2));
      expect(middleSplit[1].points.first.x, closeTo(100.0 + expectedGap, 0.2));
      expect(middleSplit.every((Stroke s) => s.hasBakedWidths), isTrue);

      // Missed circle returns null (untouched).
      expect(
        splitStrokeByCircle(line, const Offset(100, 120), 10.0, nextId),
        isNull,
      );

      // Covering entire stroke returns empty list.
      expect(
        splitStrokeByCircle(line, const Offset(100, 50), 150.0, nextId),
        isEmpty,
      );

      // Splitting a snapped shape converts it to polyline sub-strokes with shapeKind null.
      final snappedLine = line.copyWith(shapeKind: SnappedShapeKind.line);
      final shapeSplit = splitStrokeByCircle(
        snappedLine,
        const Offset(100, 50),
        15.0,
        nextId,
      );
      expect(shapeSplit, hasLength(2));
      expect(shapeSplit!.every((Stroke s) => s.shapeKind == null), isTrue);
      expect(
        shapeSplit[0].points.last.x,
        closeTo(100.0 - (15.0 + snappedLine.baseWidth * 0.5), 0.01),
      );
      expect(
        shapeSplit[1].points.first.x,
        closeTo(100.0 + (15.0 + snappedLine.baseWidth * 0.5), 0.01),
      );

      // Grazing segment heading strictly outward from the effective cut boundary is preserved.
      final grazing = Stroke(
        id: 'graze-1',
        toolType: StrokeToolType.pen,
        colorValue: 0xFF1C1C1E,
        baseWidth: 3.0,
        points: const <StrokePoint>[
          StrokePoint(x: 80, y: 50, timestampMs: 0),
          StrokePoint(x: 0, y: 50, timestampMs: 40),
        ],
      );
      final grazeHalf = extractStrokeSegments(grazing).first.width * 0.5;
      expect(
        splitStrokeByCircle(
          grazing,
          const Offset(100, 50),
          20.0 - grazeHalf,
          nextId,
        ),
        isNull,
      );

      // Zero radius leaves stroke untouched.
      expect(
        splitStrokeByCircle(line, const Offset(100, 50), 0.0, nextId),
        isNull,
      );
    });

    test(
        'precision capsule eraser clears 14pt highlighter, curved ballpoint, fast 30px swipe, and shapes with zero ink inside capsule',
        () async {
      var idSeq = 0;
      String nextId() => 'prec-${++idSeq}';

      void assertNoInkInsideCapsule(
        List<Stroke> pieces,
        Offset capStart,
        Offset capEnd,
        double eraserRadius,
      ) {
        for (final piece in pieces) {
          expect(piece.hasBakedWidths, isTrue);
          expect(piece.smoothing, 0.0);
          expect(piece.velocityTaper, 0.0);
          expect(piece.shapeKind, isNull);
          final segs = extractStrokeSegments(piece);
          for (final seg in segs) {
            final a = Offset(seg.a.x, seg.a.y);
            final b = Offset(seg.b.x, seg.b.y);
            final effectiveRadius = eraserRadius + seg.width * 0.5;
            final dist = segmentToSegmentDistance(a, b, capStart, capEnd);
            expect(
              dist,
              greaterThanOrEqualTo(effectiveRadius - 1e-3),
              reason:
                  'Segment $a->$b (w=${seg.width}) intrudes inside capsule $capStart->$capEnd (dist=$dist < $effectiveRadius)',
            );
          }
        }
      }

      // 1. 14 pt highlighter stroke.
      final highlighter = Stroke(
        id: 'hl-14',
        toolType: StrokeToolType.highlighter,
        colorValue: 0xFFFFEB3B,
        baseWidth: 14.0,
        opacity: 0.35,
        brushProfile: BrushProfile.highlighter,
        smoothing: 0.55,
        points: const <StrokePoint>[
          StrokePoint(x: 0, y: 100, timestampMs: 0),
          StrokePoint(x: 80, y: 100, timestampMs: 16),
          StrokePoint(x: 160, y: 100, timestampMs: 32),
          StrokePoint(x: 240, y: 100, timestampMs: 48),
        ],
      );
      const hlRadius = 6.0;
      final hlSplit = splitStrokeByCapsule(
        highlighter,
        const Offset(120, 85),
        const Offset(120, 115),
        hlRadius,
        nextId,
      );
      expect(hlSplit, isNotNull);
      expect(hlSplit!, hasLength(2));
      // Effective cut distance = 6 + 14/2 = 13 px from x=120.
      expect(hlSplit[0].points.last.x, closeTo(107.0, 0.1));
      expect(hlSplit[1].points.first.x, closeTo(133.0, 0.1));
      for (final p in hlSplit.expand((Stroke s) => s.points)) {
        expect(p.width, closeTo(14.0, 1e-6));
      }
      assertNoInkInsideCapsule(
        hlSplit,
        const Offset(120, 85),
        const Offset(120, 115),
        hlRadius,
      );

      // 2. Curved ballpoint stroke cut against IncrementalStrokeBuilder geometry.
      final curved = Stroke(
        id: 'curve-bp',
        toolType: StrokeToolType.pen,
        colorValue: 0xFF1C1C1E,
        baseWidth: 4.0,
        brushProfile: BrushProfile.ballpoint,
        smoothing: 0.6,
        pressureCurve: 1.2,
        velocityTaper: 0.25,
        points: <StrokePoint>[
          for (var i = 0; i <= 16; i++)
            StrokePoint(
              x: i * 15.0,
              y: 100.0 + math.sin(i * 0.45) * 45.0,
              pressure: 0.3 + 0.6 * (i / 16.0),
              timestampMs: i * 12,
            ),
        ],
      );
      const curveStart = Offset(95, 70);
      const curveEnd = Offset(125, 130);
      const curveRadius = 5.0;
      final curveSplit = splitStrokeByCapsule(
        curved,
        curveStart,
        curveEnd,
        curveRadius,
        nextId,
      );
      expect(curveSplit, isNotNull);
      expect(curveSplit!.length, greaterThanOrEqualTo(2));
      assertNoInkInsideCapsule(curveSplit, curveStart, curveEnd, curveRadius);
      // Verify exact baked geometry survives untouched (no re-smoothing/taper).
      final originalSegs = extractStrokeSegments(curved);
      final piece0Segs = extractStrokeSegments(curveSplit.first);
      expect(piece0Segs.first.a.x, closeTo(originalSegs.first.a.x, 1e-6));
      expect(piece0Segs.first.a.y, closeTo(originalSegs.first.a.y, 1e-6));
      expect(piece0Segs.first.width, closeTo(originalSegs.first.width, 1e-6));

      // 3. Fast swipe with 30 px between pointer events via EditorController.
      final ctx = await _createEditor();
      addTearDown(ctx.nf.dispose);
      addTearDown(ctx.editor.dispose);
      final editor = ctx.editor;
      editor.setActiveTool(StrokeToolType.pen);
      editor.setStrokeWidth(6.0);
      editor.startStroke(
        const Offset(0, 50),
        const PointerDownEvent(position: Offset(0, 50)),
      );
      editor.updateStroke(
        const Offset(200, 50),
        const PointerMoveEvent(position: Offset(200, 50)),
      );
      editor.endStroke();

      editor.setActiveTool(StrokeToolType.eraser);
      editor.setEraserMode(EraserMode.precision);
      editor.setEraserRadius(5.0);
      // Pointer down at (100, 35) and jump 30 px directly to (100, 65).
      editor.startStroke(
        const Offset(100, 35),
        const PointerDownEvent(position: Offset(100, 35)),
      );
      editor.updateStroke(
        const Offset(100, 65),
        const PointerMoveEvent(position: Offset(100, 65)),
      );
      editor.endStroke();
      final fastResult = editor.activeLayer!.strokes;
      expect(fastResult, hasLength(2));
      assertNoInkInsideCapsule(
        fastResult,
        const Offset(100, 35),
        const Offset(100, 65),
        5.0,
      );

      // 4. Closed rectangle: erasing top edge yields 1 continuous open stroke.
      final rect = Stroke(
        id: 'rect-1',
        toolType: StrokeToolType.pen,
        colorValue: 0xFF1C1C1E,
        baseWidth: 4.0,
        shapeKind: SnappedShapeKind.rectangle,
        points: const <StrokePoint>[
          StrokePoint(x: 20, y: 20, timestampMs: 0),
          StrokePoint(x: 120, y: 20, timestampMs: 10),
          StrokePoint(x: 120, y: 120, timestampMs: 20),
          StrokePoint(x: 20, y: 120, timestampMs: 30),
        ],
      );
      final rectSplit = splitStrokeByCapsule(
        rect,
        const Offset(70, 10),
        const Offset(70, 30),
        6.0,
        nextId,
      );
      expect(rectSplit, isNotNull);
      expect(rectSplit!, hasLength(1));
      assertNoInkInsideCapsule(
        rectSplit,
        const Offset(70, 10),
        const Offset(70, 30),
        6.0,
      );

      // 5. Ellipse split cleanly.
      final ellipse = Stroke(
        id: 'ell-1',
        toolType: StrokeToolType.pen,
        colorValue: 0xFF1C1C1E,
        baseWidth: 3.0,
        shapeKind: SnappedShapeKind.ellipse,
        points: const <StrokePoint>[
          StrokePoint(x: 20, y: 20, timestampMs: 0),
          StrokePoint(x: 120, y: 100, timestampMs: 10),
        ],
      );
      final ellSplit = splitStrokeByCapsule(
        ellipse,
        const Offset(70, 5),
        const Offset(70, 35),
        5.0,
        nextId,
      );
      expect(ellSplit, isNotNull);
      expect(ellSplit!, hasLength(1));
      assertNoInkInsideCapsule(
        ellSplit,
        const Offset(70, 5),
        const Offset(70, 35),
        5.0,
      );

      // 6. .noteflow.json backward compatibility + HTML & PDF export consistency.
      final bakedJson = jsonDecode(jsonEncode(hlSplit.first.toJson())) as Map<String, dynamic>;
      final reloadedBaked = Stroke.fromJson(bakedJson);
      expect(reloadedBaked, equals(hlSplit.first));
      expect(reloadedBaked.hasBakedWidths, isTrue);

      final legacyJson = highlighter.toJson();
      expect((legacyJson['points'] as List<dynamic>).first.containsKey('width'), isFalse);

      final exportNb = Notebook(
        id: 'nb-export-split',
        title: 'Split Export',
        coverColorValue: 0xFF2F5D8C,
        createdAt: DateTime.utc(2026, 12, 31),
        updatedAt: DateTime.utc(2026, 12, 31),
        pages: <NotePage>[
          NotePage(
            id: 'p-split',
            index: 0,
            layers: <NoteLayer>[
              NoteLayer(
                id: 'l-split',
                name: 'Ink',
                strokes: <Stroke>[...hlSplit, ...curveSplit],
              ),
            ],
          ),
        ],
      );
      final html = await buildNotebookHtmlString(exportNb);
      expect(html, contains('stroke-width="14"'));
      expect(html, contains('stroke-linecap="round"'));
      final pdfBytes = await buildNotebookPdfBytes(exportNb);
      expect(pdfBytes.length, greaterThan(100));
      expect(String.fromCharCodes(pdfBytes.take(5)), '%PDF-');
    });

    test('splitStrokeByCircle preserves arrowhead wing segments when trimming arrow shaft', () {
      var idSeq = 0;
      String nextId() => 'arrow-sub-${++idSeq}';

      final arrow = Stroke(
        id: 'arrow-1',
        toolType: StrokeToolType.pen,
        colorValue: 0xFF1C1C1E,
        baseWidth: 3.0,
        shapeKind: SnappedShapeKind.arrow,
        points: const <StrokePoint>[
          StrokePoint(x: 0, y: 100, pressure: 0.6, timestampMs: 0),
          StrokePoint(x: 200, y: 100, pressure: 0.6, timestampMs: 120),
        ],
      );

      // Missing the arrow entirely keeps it untouched (null).
      expect(
        splitStrokeByCircle(arrow, const Offset(100, 200), 10.0, nextId),
        isNull,
      );

      // Trimming the middle of the shaft yields 2 shaft segments + 2 intact arrowhead wings = 4 sub-strokes.
      final split = splitStrokeByCircle(
        arrow,
        const Offset(100, 100),
        15.0,
        nextId,
      );
      expect(split, isNotNull);
      expect(split!, hasLength(4));
      expect(split.every((Stroke s) => s.shapeKind == null), isTrue);

      // Confirm both arrowhead wings survive starting from tip (200, 100) with symmetric +/- y wings.
      final tipWings = split.where(
        (Stroke s) =>
            (s.points.first.x - 200.0).abs() < 0.5 &&
            (s.points.first.y - 100.0).abs() < 0.5 &&
            (s.points.last.y - 100.0).abs() > 3.0,
      );
      expect(tipWings, hasLength(2));
      expect(tipWings.any((Stroke s) => s.points.last.y > 100.0), isTrue);
      expect(tipWings.any((Stroke s) => s.points.last.y < 100.0), isTrue);

      // Trimming only the tail preserves the full untouched shaft end and both wings.
      final tailTrim = splitStrokeByCircle(
        arrow,
        const Offset(10, 100),
        18.0,
        nextId,
      );
      expect(tailTrim, isNotNull);
      expect(tailTrim!, hasLength(3));
    });

    test('toggleLayerLock, toggleLayerVisibility, and deleteLayer mid-erase-drag roll back cleanly',
        () async {
      final ctx = await _createEditor();
      addTearDown(ctx.nf.dispose);
      addTearDown(ctx.editor.dispose);
      final editor = ctx.editor;

      final l1 = editor.activeLayerId!;
      editor.startStroke(
        const Offset(20, 50),
        const PointerDownEvent(position: Offset(20, 50)),
      );
      editor.updateStroke(
        const Offset(180, 50),
        const PointerMoveEvent(position: Offset(180, 50)),
      );
      editor.endStroke();
      expect(editor.findLayerOnCurrentPage(l1)!.strokes, hasLength(1));

      // Lock mid-erase-drag rolls back erase and preserves lock after endStroke().
      editor.setActiveTool(StrokeToolType.eraser);
      editor.startStroke(
        const Offset(100, 50),
        const PointerDownEvent(position: Offset(100, 50)),
      );
      expect(editor.findLayerOnCurrentPage(l1)!.strokes, isEmpty);
      editor.toggleLayerLock(l1);
      editor.endStroke();
      expect(editor.findLayerOnCurrentPage(l1)!.locked, isTrue);
      expect(editor.findLayerOnCurrentPage(l1)!.strokes, hasLength(1));

      // Unlock and test visibility toggle mid-erase-drag.
      editor.toggleLayerLock(l1);
      editor.startStroke(
        const Offset(100, 50),
        const PointerDownEvent(position: Offset(100, 50)),
      );
      editor.toggleLayerVisibility(l1);
      editor.endStroke();
      expect(editor.findLayerOnCurrentPage(l1)!.visible, isFalse);
      expect(editor.findLayerOnCurrentPage(l1)!.strokes, hasLength(1));

      // Restore visibility, add Layer 2, and delete Layer 1 mid-erase-drag.
      editor.toggleLayerVisibility(l1);
      editor.addLayer(name: 'Layer 2');
      editor.selectActiveLayer(l1);
      editor.startStroke(
        const Offset(100, 50),
        const PointerDownEvent(position: Offset(100, 50)),
      );
      expect(editor.deleteLayer(l1), isTrue);
      editor.endStroke();
      expect(editor.findLayerOnCurrentPage(l1), isNull);
    });

    test(
        'continuous eraser drag batches multiple removals into ONE undo command and respects highlighterOnly',
        () async {
      final ctx = await _createEditor();
      addTearDown(ctx.nf.dispose);
      addTearDown(ctx.editor.dispose);
      final editor = ctx.editor;

      // Draw 2 pen strokes and 1 highlighter stroke.
      void drawLine(StrokeToolType tool, double y) {
        editor.setActiveTool(tool);
        editor.startStroke(
          Offset(20, y),
          PointerDownEvent(position: Offset(20, y)),
        );
        editor.updateStroke(
          Offset(180, y),
          PointerMoveEvent(position: Offset(180, y)),
        );
        editor.endStroke();
      }

      drawLine(StrokeToolType.pen, 40);
      drawLine(StrokeToolType.highlighter, 80);
      drawLine(StrokeToolType.pen, 120);
      expect(editor.activeLayer!.strokes, hasLength(3));

      // Highlighter-only drag over all three strokes erases ONLY the highlighter.
      editor.setActiveTool(StrokeToolType.eraser);
      editor.setEraserMode(EraserMode.stroke);
      editor.setEraserHighlighterOnly(true);
      editor.startStroke(
        const Offset(100, 20),
        const PointerDownEvent(position: Offset(100, 20)),
      );
      editor.updateStroke(
        const Offset(100, 80),
        const PointerMoveEvent(position: Offset(100, 80)),
      );
      editor.updateStroke(
        const Offset(100, 140),
        const PointerMoveEvent(position: Offset(100, 140)),
      );
      editor.endStroke();
      expect(editor.activeLayer!.strokes, hasLength(2));
      expect(
        editor.activeLayer!.strokes
            .every((Stroke s) => s.toolType == StrokeToolType.pen),
        isTrue,
      );

      // Single undo restores the highlighter stroke.
      editor.undo();
      expect(editor.activeLayer!.strokes, hasLength(3));

      // Turn off highlighterOnly and erase BOTH pen strokes in ONE continuous drag -> ONE undo!
      editor.setEraserHighlighterOnly(false);
      editor.startStroke(
        const Offset(100, 40),
        const PointerDownEvent(position: Offset(100, 40)),
      );
      editor.updateStroke(
        const Offset(100, 80),
        const PointerMoveEvent(position: Offset(100, 80)),
      );
      editor.updateStroke(
        const Offset(100, 120),
        const PointerMoveEvent(position: Offset(100, 120)),
      );
      editor.endStroke();
      expect(editor.activeLayer!.strokes, isEmpty);

      editor.undo();
      expect(editor.activeLayer!.strokes, hasLength(3));

      // Cancel mid-drag rolls back uncommitted erases.
      editor.startStroke(
        const Offset(100, 40),
        const PointerDownEvent(position: Offset(100, 40)),
      );
      expect(editor.activeLayer!.strokes, hasLength(2));
      editor.cancelStroke();
      expect(editor.activeLayer!.strokes, hasLength(3));
    });

    test(
        'active erase drag keeps page local, calls updateNotebook once on pointer up, undoes in one step, and rolls back cleanly on cancel',
        () async {
      final repo = LocalNotebookRepository(backend: InMemoryStorageBackend());
      final nf = _CountingNoteflowController(repository: repo);
      await nf.initialize();
      addTearDown(nf.dispose);

      // Seed 2 pages to verify only the active page's committed listenable repaints.
      final p0 = NotePage(
        id: 'erase-p0',
        index: 0,
        layers: <NoteLayer>[NoteLayer(id: 'l0', name: 'Layer 1')],
      );
      final p1 = NotePage(
        id: 'erase-p1',
        index: 1,
        layers: <NoteLayer>[NoteLayer(id: 'l1', name: 'Layer 1')],
      );
      final nb = nf.notebooks.first;
      nf.updateNotebook(nb.copyWith(pages: <NotePage>[p0, p1]));

      final editor = EditorController(
        noteflowController: nf,
        notebookId: nb.id,
      );
      addTearDown(editor.dispose);

      // Draw 3 horizontal strokes (including 1 far away that bounds culling skips).
      void drawLine(double y) {
        editor.setActiveTool(StrokeToolType.pen);
        editor.startStroke(
          Offset(20, y),
          PointerDownEvent(position: Offset(20, y)),
        );
        editor.updateStroke(
          Offset(180, y),
          PointerMoveEvent(position: Offset(180, y)),
        );
        editor.endStroke();
      }

      drawLine(40);
      drawLine(80);
      drawLine(420);
      final farStroke = editor.activeLayer!.strokes[2];

      var p0Ticks = 0;
      var p1Ticks = 0;
      var editorNotifications = 0;
      editor.committedPageListenable('erase-p0').addListener(() => p0Ticks++);
      editor.committedPageListenable('erase-p1').addListener(() => p1Ticks++);
      editor.addListener(() => editorNotifications++);

      final updatesBeforeDrag = nf.updateNotebookCalls;
      editor.setActiveTool(StrokeToolType.eraser);
      editor.setEraserMode(EraserMode.precision);
      editor.setEraserRadius(6.0);
      editorNotifications = 0;
      p0Ticks = 0;
      p1Ticks = 0;

      // Active drag crossing both y=40 and y=80 across multiple moves.
      editor.startStroke(
        const Offset(100, 20),
        const PointerDownEvent(position: Offset(100, 20)),
      );
      editor.updateStroke(
        const Offset(100, 50),
        const PointerMoveEvent(position: Offset(100, 50)),
      );
      editor.updateStroke(
        const Offset(100, 95),
        const PointerMoveEvent(position: Offset(100, 95)),
      );

      // During the drag: 0 updateNotebook calls, 0 sibling page repaints,
      // active page reflects live split pieces locally, far stroke untouched by identity.
      expect(nf.updateNotebookCalls, updatesBeforeDrag);
      expect(p0Ticks, greaterThanOrEqualTo(2));
      expect(p1Ticks, 0);
      expect(editorNotifications, 0);
      expect(editor.activeLayer!.strokes, hasLength(5));
      expect(identical(editor.activeLayer!.strokes.last, farStroke), isTrue);
      // Underlying NoteflowController notebook still has the original 3 strokes.
      expect(
        nf.findNotebook(nb.id)!.pages[0].layers.first.strokes,
        hasLength(3),
      );

      // Pointer up commits ONCE via updateNotebook.
      editor.endStroke();
      expect(nf.updateNotebookCalls, updatesBeforeDrag + 1);
      expect(
        nf.findNotebook(nb.id)!.pages[0].layers.first.strokes,
        hasLength(5),
      );

      // Single undo reverts the entire drag in one step.
      editor.undo();
      expect(
        nf.findNotebook(nb.id)!.pages[0].layers.first.strokes,
        hasLength(3),
      );

      // Pointer cancel rolls back cleanly with ZERO updateNotebook calls.
      final updatesBeforeCancel = nf.updateNotebookCalls;
      p0Ticks = 0;
      editor.startStroke(
        const Offset(100, 20),
        const PointerDownEvent(position: Offset(100, 20)),
      );
      editor.updateStroke(
        const Offset(100, 95),
        const PointerMoveEvent(position: Offset(100, 95)),
      );
      expect(editor.activeLayer!.strokes, hasLength(5));
      editor.cancelStroke();
      expect(nf.updateNotebookCalls, updatesBeforeCancel);
      expect(editor.activeLayer!.strokes, hasLength(3));
      expect(
        nf.findNotebook(nb.id)!.pages[0].layers.first.strokes,
        hasLength(3),
      );
      expect(p0Ticks, 2);

      // Verify computeStrokePaddedBounds & boundsTouchCapsule directly.
      final farBounds = computeStrokePaddedBounds(farStroke);
      expect(
        boundsTouchCapsule(
          farBounds,
          const Offset(100, 20),
          const Offset(100, 95),
          6.0,
        ),
        isFalse,
      );
      expect(
        boundsTouchCapsule(
          farBounds,
          const Offset(100, 415),
          const Offset(100, 425),
          6.0,
        ),
        isTrue,
      );
    });

    test(
        'renameLayer/addLayer/reorderLayer mid-erase-drag roll back cleanly, page drift keeps active layer on drag page, tape-tap drag stays batched, and patterned/dot bounds match renderer',
        () async {
      final repo = LocalNotebookRepository(backend: InMemoryStorageBackend());
      final nf = _CountingNoteflowController(repository: repo);
      await nf.initialize();
      addTearDown(nf.dispose);

      final p0 = NotePage(
        id: 'reg-p0',
        index: 0,
        layers: <NoteLayer>[NoteLayer(id: 'reg-l0', name: 'Layer 1')],
      );
      final p1 = NotePage(
        id: 'reg-p1',
        index: 1,
        layers: <NoteLayer>[NoteLayer(id: 'reg-l1', name: 'Layer 1')],
      );
      final nb = nf.notebooks.first;
      nf.updateNotebook(nb.copyWith(pages: <NotePage>[p0, p1]));

      final editor = EditorController(
        noteflowController: nf,
        notebookId: nb.id,
      );
      addTearDown(editor.dispose);

      // Draw a stroke on p0/reg-l0 and add a second layer so reorderLayer is exercisable.
      editor.startStroke(
        const Offset(20, 50),
        const PointerDownEvent(position: Offset(20, 50)),
      );
      editor.updateStroke(
        const Offset(180, 50),
        const PointerMoveEvent(position: Offset(180, 50)),
      );
      editor.endStroke();
      editor.addLayer(name: 'Layer 2');
      editor.selectActiveLayer('reg-l0');
      expect(editor.findLayerOnCurrentPage('reg-l0')!.strokes, hasLength(1));

      // 1. renameLayer, addLayer, reorderLayer mid-erase-drag roll back uncommitted erase.
      editor.setActiveTool(StrokeToolType.eraser);
      editor.startStroke(
        const Offset(100, 50),
        const PointerDownEvent(position: Offset(100, 50)),
      );
      expect(editor.findLayerOnCurrentPage('reg-l0')!.strokes, isEmpty);
      editor.renameLayer('reg-l0', 'Renamed');
      expect(
        nf.findNotebook(nb.id)!.pages[0].layers.first.strokes,
        hasLength(1),
      );

      editor.startStroke(
        const Offset(100, 50),
        const PointerDownEvent(position: Offset(100, 50)),
      );
      editor.reorderLayer(0, 2);
      expect(
        nf
            .findNotebook(nb.id)!
            .pages[0]
            .layers
            .firstWhere((NoteLayer l) => l.id == 'reg-l0')
            .strokes,
        hasLength(1),
      );

      editor.startStroke(
        const Offset(100, 50),
        const PointerDownEvent(position: Offset(100, 50)),
      );
      editor.addLayer(name: 'Layer 3');
      expect(
        nf
            .findNotebook(nb.id)!
            .pages[0]
            .layers
            .firstWhere((NoteLayer l) => l.id == 'reg-l0')
            .strokes,
        hasLength(1),
      );

      // 2. Active erase drag + scroll page drift still resolves _activeLayerId on drag page.
      editor.selectActiveLayer('reg-l0');
      editor.startStroke(
        const Offset(100, 20),
        const PointerDownEvent(position: Offset(100, 20)),
      );
      editor.setCurrentPageIndexFromScroll(1);
      editor.updateStroke(
        const Offset(100, 80),
        const PointerMoveEvent(position: Offset(100, 80)),
      );
      editor.endStroke();
      expect(
        nf
            .findNotebook(nb.id)!
            .pages[0]
            .layers
            .firstWhere((NoteLayer l) => l.id == 'reg-l0')
            .strokes,
        isEmpty,
      );

      // 3. Tapping a StudyTape with eraser then dragging must NOT bypass drag batching.
      editor.setCurrentPageIndexFromScroll(0);
      editor.selectActiveLayer('reg-l0');
      editor.setActiveTool(StrokeToolType.pen);
      editor.startStroke(
        const Offset(20, 120),
        const PointerDownEvent(position: Offset(20, 120)),
      );
      editor.updateStroke(
        const Offset(180, 120),
        const PointerMoveEvent(position: Offset(180, 120)),
      );
      editor.endStroke();
      editor.addTape(
        const StudyTape(
          id: 'tape-reg',
          x: 20,
          y: 20,
          width: 60,
          height: 30,
          colorValue: 0xFFFFEB3B,
        ),
      );
      editor.setActiveTool(StrokeToolType.eraser);
      final updatesBeforeTape = nf.updateNotebookCalls;
      editor.startStroke(
        const Offset(40, 35),
        const PointerDownEvent(position: Offset(40, 35)),
      );
      expect(nf.updateNotebookCalls, updatesBeforeTape + 1); // Tape deleted.
      editor.updateStroke(
        const Offset(100, 120),
        const PointerMoveEvent(position: Offset(100, 120)),
      );
      expect(nf.updateNotebookCalls, updatesBeforeTape + 1); // No unbatched stroke erase!
      expect(
        nf
            .findNotebook(nb.id)!
            .pages[0]
            .layers
            .firstWhere((NoteLayer l) => l.id == 'reg-l0')
            .strokes,
        hasLength(1),
      );

      // 4. Patterned dashed fountain stroke bounds cover 1.35 * baseWidth, and 1-pt baked dot pads >= 0.5.
      final dashedFountain = Stroke(
        id: 'dash-fountain',
        toolType: StrokeToolType.pen,
        brushProfile: BrushProfile.fountain,
        strokePattern: StrokePattern.dashed,
        colorValue: 0xFF1C1C1E,
        baseWidth: 10.0,
        tiltShading: 1.0,
        points: const <StrokePoint>[
          StrokePoint(x: 0, y: 100, pressure: 1.0, tilt: 1.2, timestampMs: 0),
          StrokePoint(x: 80, y: 100, pressure: 1.0, tilt: 1.2, timestampMs: 80),
          StrokePoint(x: 160, y: 100, pressure: 1.0, tilt: 1.2, timestampMs: 160),
        ],
      );
      final dashBounds = computeStrokePaddedBounds(dashedFountain);
      expect(dashBounds.top, closeTo(100.0 - 13.5, 1e-6));
      final dashSegs = extractStrokeSegments(dashedFountain);
      expect(dashSegs, isNotEmpty);
      final expectedHalfWidths = computeRibbonHalfWidths(
        IncrementalStrokeBuilder.fromPoints(
          dashedFountain.points,
          baseWidth: dashedFountain.baseWidth,
          brushProfile: dashedFountain.brushProfile,
          isHighlighter: false,
          smoothing: dashedFountain.smoothing,
          pressureCurve: dashedFountain.pressureCurve,
          velocityTaper: dashedFountain.velocityTaper,
          tiltShading: dashedFountain.tiltShading,
          strokePattern: dashedFountain.strokePattern,
        ).patternedPoints,
        baseWidth: dashedFountain.baseWidth,
        brushProfile: dashedFountain.brushProfile,
        pressureCurve: dashedFountain.pressureCurve,
        velocityTaper: dashedFountain.velocityTaper,
        tiltShading: dashedFountain.tiltShading,
      );
      expect(
        dashSegs.first.width,
        closeTo(expectedHalfWidths[0] + expectedHalfWidths[1], 1e-6),
      );

      final tinyDot = Stroke(
        id: 'tiny-baked-dot',
        toolType: StrokeToolType.pen,
        colorValue: 0xFF1C1C1E,
        baseWidth: 0.5,
        points: const <StrokePoint>[
          StrokePoint(x: 50, y: 50, timestampMs: 0, width: 0.5),
        ],
      );
      final dotBounds = computeStrokePaddedBounds(tinyDot);
      expect(dotBounds.left, closeTo(49.5, 1e-6));
      expect(
        boundsTouchCapsule(dotBounds, const Offset(54.4, 50), const Offset(54.4, 50), 4.0),
        isTrue,
      );
    });
  });

  group('Lasso Selection & Transform Tool', () {
    test('pointInPolygon, segmentsIntersect, and resizeBoundsFromHandle edge cases', () {
      const square = <Offset>[
        Offset(0, 0),
        Offset(100, 0),
        Offset(100, 100),
        Offset(0, 100),
      ];
      expect(pointInPolygon(const Offset(50, 50), square), isTrue);
      expect(pointInPolygon(const Offset(150, 50), square), isFalse);
      expect(
        segmentsIntersect(
          const Offset(0, 0),
          const Offset(100, 100),
          const Offset(0, 100),
          const Offset(100, 0),
        ),
        isTrue,
      );
      expect(
        segmentsIntersect(
          const Offset(0, 0),
          const Offset(10, 0),
          const Offset(20, 0),
          const Offset(30, 0),
        ),
        isFalse,
      );
      // Resizing topLeft past bottomRight clamps cleanly to minSize.
      final clamped = resizeBoundsFromHandle(
        const Rect.fromLTRB(10, 10, 50, 50),
        LassoHandle.topLeft,
        const Offset(100, 100),
      );
      expect(clamped.width, greaterThanOrEqualTo(20.0));
      expect(clamped.height, greaterThanOrEqualTo(20.0));
    });

    test('hit-test respects active layer vs all visible unlocked layers', () async {
      final ctx = await _createEditor();
      addTearDown(ctx.nf.dispose);
      addTearDown(ctx.editor.dispose);
      final editor = ctx.editor;

      // Layer 1 stroke at (50..100, 50)
      editor.startStroke(
        const Offset(50, 50),
        const PointerDownEvent(position: Offset(50, 50)),
      );
      editor.updateStroke(
        const Offset(100, 50),
        const PointerMoveEvent(position: Offset(100, 50)),
      );
      editor.endStroke();
      final layer1Id = editor.activeLayerId!;

      // Layer 2 stroke at (50..100, 70)
      editor.addLayer(name: 'Layer 2');
      final layer2Id = editor.activeLayerId!;
      editor.startStroke(
        const Offset(50, 70),
        const PointerDownEvent(position: Offset(50, 70)),
      );
      editor.updateStroke(
        const Offset(100, 70),
        const PointerMoveEvent(position: Offset(100, 70)),
      );
      editor.endStroke();

      // Layer 3 (locked) stroke at (50..100, 60)
      editor.addLayer(name: 'Locked');
      final lockedId = editor.activeLayerId!;
      editor.startStroke(
        const Offset(50, 60),
        const PointerDownEvent(position: Offset(50, 60)),
      );
      editor.updateStroke(
        const Offset(100, 60),
        const PointerMoveEvent(position: Offset(100, 60)),
      );
      editor.endStroke();
      editor.toggleLayerLock(lockedId);

      // Default lasso scope = active unlocked layer (layer2).
      editor.selectActiveLayer(layer2Id);
      editor.selectLassoTool();
      const boxLoop = <Offset>[
        Offset(20, 20),
        Offset(150, 20),
        Offset(150, 120),
        Offset(20, 120),
      ];
      editor.selectByLassoPolygon(boxLoop);
      expect(editor.lassoSelection, isNotNull);
      expect(editor.lassoSelection!.strokeIds, hasLength(1));

      // All visible unlocked layers selects layer1 + layer2, skipping locked layer3.
      editor.setLassoAllLayers(true);
      editor.selectByLassoPolygon(boxLoop);
      expect(editor.lassoSelection!.strokeIds, hasLength(2));
      expect(editor.findLayerOnCurrentPage(layer1Id)!.strokes, hasLength(1));
    });

    test(
        'move, scale, recolor, duplicate, move-to-layer, and delete each undo/redo in 1 step',
        () async {
      final ctx = await _createEditor();
      addTearDown(ctx.nf.dispose);
      addTearDown(ctx.editor.dispose);
      final editor = ctx.editor;

      final layer1Id = editor.activeLayerId!;
      editor.addLayer(name: 'Layer 2');
      final layer2Id = editor.activeLayerId!;
      editor.selectActiveLayer(layer1Id);

      editor.startStroke(
        const Offset(40, 40),
        const PointerDownEvent(position: Offset(40, 40)),
      );
      editor.updateStroke(
        const Offset(120, 80),
        const PointerMoveEvent(position: Offset(120, 80)),
      );
      editor.endStroke();

      final initialStroke = editor.findLayerOnCurrentPage(layer1Id)!.strokes.single;
      editor.selectLassoTool();
      // Intersecting diagonal lasso loop selects the stroke.
      editor.selectByLassoPolygon(const <Offset>[
        Offset(60, 10),
        Offset(90, 10),
        Offset(90, 120),
        Offset(60, 120),
      ]);
      expect(editor.lassoSelection!.strokeIds, contains(initialStroke.id));

      // 1. Move.
      final initialLoopFirstX = editor.lassoSelection!.loopPoints.first.dx;
      expect(editor.moveSelectionBy(const Offset(30, 20)), isTrue);
      expect(
        editor.findLayerOnCurrentPage(layer1Id)!.strokes.single.points.first.x,
        closeTo(70.0, 0.1),
      );
      expect(
        editor.lassoSelection!.loopPoints.first.dx,
        closeTo(initialLoopFirstX + 30.0, 0.5),
      );
      editor.undo();
      expect(
        editor.findLayerOnCurrentPage(layer1Id)!.strokes.single.points.first.x,
        closeTo(40.0, 0.1),
      );
      // Dashed lasso loop reconciles back to undone stroke position.
      expect(
        editor.lassoSelection!.loopPoints.first.dx,
        closeTo(initialLoopFirstX, 0.5),
      );

      // Re-select after undo and test Scale.
      editor.redo();
      final beforeScale = editor.lassoSelection!.bounds;
      expect(
        editor.scaleSelectionToBounds(
          Rect.fromLTWH(
            beforeScale.left,
            beforeScale.top,
            beforeScale.width * 2.0,
            beforeScale.height * 2.0,
          ),
        ),
        isTrue,
      );
      expect(
        editor.findLayerOnCurrentPage(layer1Id)!.strokes.single.baseWidth,
        greaterThan(initialStroke.baseWidth),
      );
      editor.undo();
      expect(
        editor.findLayerOnCurrentPage(layer1Id)!.strokes.single.baseWidth,
        closeTo(initialStroke.baseWidth, 0.01),
      );

      // 3. Recolor.
      expect(editor.recolorSelection(0xFFC93B32), isTrue);
      expect(
        editor.findLayerOnCurrentPage(layer1Id)!.strokes.single.colorValue,
        0xFFC93B32,
      );
      editor.undo();
      expect(
        editor.findLayerOnCurrentPage(layer1Id)!.strokes.single.colorValue,
        initialStroke.colorValue,
      );

      // 4. Duplicate.
      expect(editor.duplicateSelection(), isTrue);
      expect(editor.findLayerOnCurrentPage(layer1Id)!.strokes, hasLength(2));
      editor.undo();
      expect(editor.findLayerOnCurrentPage(layer1Id)!.strokes, hasLength(1));

      // 5. Move to Layer.
      editor.selectByLassoPolygon(const <Offset>[
        Offset(50, 20),
        Offset(170, 20),
        Offset(170, 140),
        Offset(50, 140),
      ]);
      expect(editor.moveSelectionToLayer(layer2Id), isTrue);
      expect(editor.findLayerOnCurrentPage(layer1Id)!.strokes, isEmpty);
      expect(editor.findLayerOnCurrentPage(layer2Id)!.strokes, hasLength(1));
      editor.undo();
      expect(editor.findLayerOnCurrentPage(layer1Id)!.strokes, hasLength(1));
      expect(editor.findLayerOnCurrentPage(layer2Id)!.strokes, isEmpty);

      // 6. Delete.
      editor.selectByLassoPolygon(const <Offset>[
        Offset(50, 20),
        Offset(170, 20),
        Offset(170, 140),
        Offset(50, 140),
      ]);
      expect(editor.deleteSelection(), isTrue);
      expect(editor.findLayerOnCurrentPage(layer1Id)!.strokes, isEmpty);
      editor.undo();
      expect(editor.findLayerOnCurrentPage(layer1Id)!.strokes, hasLength(1));
    });
  });
}
