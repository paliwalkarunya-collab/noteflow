import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../../../models/models.dart';
import 'brush_engine.dart';

class _CachedLayerPicture {
  _CachedLayerPicture({
    required this.picture,
    required this.layer,
    required this.size,
    required this.isDarkPaper,
    required this.scopeId,
  });

  final ui.Picture picture;
  final NoteLayer layer;
  final ui.Size size;
  final bool isDarkPaper;
  final String scopeId;

  bool matches(NoteLayer candidate, ui.Size targetSize, bool darkPaper) {
    if (size != targetSize ||
        isDarkPaper != darkPaper ||
        layer.visible != candidate.visible ||
        layer.opacity != candidate.opacity) {
      return false;
    }
    if (identical(layer, candidate) || identical(layer.strokes, candidate.strokes)) {
      return true;
    }
    final a = layer.strokes;
    final b = candidate.strokes;
    if (a.length != b.length) {
      return false;
    }
    for (var i = 0; i < a.length; i++) {
      if (!identical(a[i], b[i]) && a[i] != b[i]) {
        return false;
      }
    }
    return true;
  }
}

/// Bounded LRU cache of baked [ui.Picture] recordings per committed [NoteLayer]
/// plus a bounded identity-keyed [IncrementalStrokeBuilder] geometry cache so
/// editing a single stroke never recomputes smoothing/geometry for untouched
/// strokes.
class LayerPictureCache {
  LayerPictureCache({
    this.maxEntries = 8,
    this.maxStrokeGeometryEntries = 2048,
  })  : assert(maxEntries >= 1),
        assert(maxStrokeGeometryEntries >= 1);

  final int maxEntries;
  final int maxStrokeGeometryEntries;
  final Map<String, _CachedLayerPicture> _entries =
      <String, _CachedLayerPicture>{};
  final Map<Stroke, IncrementalStrokeBuilder> _strokeGeometryCache =
      Map<Stroke, IncrementalStrokeBuilder>.identity();

  int cacheHits = 0;
  int cacheMisses = 0;
  int evictedCount = 0;
  int strokeGeometryHits = 0;
  int strokeGeometryMisses = 0;
  int strokeGeometryEvictedCount = 0;

  @visibleForTesting
  int disposedPicturesCount = 0;

  int get entryCount => _entries.length;
  int get strokeGeometryEntryCount => _strokeGeometryCache.length;

  static String _cacheKey(String layerId, String scopeId) {
    if (scopeId.isEmpty) {
      return layerId;
    }
    return '$scopeId\u0000$layerId';
  }

  /// Returns a scoped view backed by this same bounded LRU cache so pages or
  /// notebooks that reuse layer IDs (e.g. `l-1`) never collide or thrash.
  LayerPictureCache scoped(String scopeId) {
    if (scopeId.isEmpty) {
      return this;
    }
    return _ScopedLayerPictureCache(this, scopeId);
  }

  void _disposePicture(ui.Picture picture) {
    picture.dispose();
    disposedPicturesCount++;
  }

  void _evictOverflow() {
    while (_entries.length > maxEntries) {
      final oldestKey = _entries.keys.first;
      final removed = _entries.remove(oldestKey);
      if (removed != null) {
        _disposePicture(removed.picture);
        evictedCount++;
      }
    }
  }

  void _evictStrokeGeometryOverflow() {
    while (_strokeGeometryCache.length > maxStrokeGeometryEntries) {
      final oldestKey = _strokeGeometryCache.keys.first;
      _strokeGeometryCache.remove(oldestKey);
      strokeGeometryEvictedCount++;
    }
  }

  void _pruneUnreferencedStrokeGeometry() {
    if (_strokeGeometryCache.isEmpty) {
      return;
    }
    final liveStrokes = Set<Stroke>.identity();
    for (final entry in _entries.values) {
      liveStrokes.addAll(entry.layer.strokes);
    }
    _strokeGeometryCache.removeWhere(
      (Stroke stroke, _) => !liveStrokes.contains(stroke),
    );
  }

  /// Draws [stroke] reusing cached [IncrementalStrokeBuilder] geometry keyed
  /// by immutable [Stroke] object identity. Snapped shapes and precision-baked
  /// strokes bypass the builder cache and render directly.
  void drawStrokeCached(
    ui.Canvas canvas,
    Stroke stroke, {
    required bool isDarkPaper,
    double layerOpacity = 1.0,
    ui.Rect? bounds,
  }) {
    final existing = _strokeGeometryCache[stroke];
    if (existing != null) {
      strokeGeometryHits++;
      _strokeGeometryCache.remove(stroke);
      _strokeGeometryCache[stroke] = existing;
      paintBuiltStroke(
        canvas,
        existing,
        colorValue: stroke.colorValue,
        opacity: stroke.opacity,
        layerOpacity: layerOpacity,
        bounds: bounds,
        isDarkPaper: isDarkPaper,
      );
      return;
    }

    final built = buildStrokeBuilderForCaching(stroke);
    if (built == null) {
      drawStroke(
        canvas,
        stroke,
        layerOpacity: layerOpacity,
        bounds: bounds,
        isDarkPaper: isDarkPaper,
      );
      return;
    }

    strokeGeometryMisses++;
    _strokeGeometryCache[stroke] = built;
    _evictStrokeGeometryOverflow();
    paintBuiltStroke(
      canvas,
      built,
      colorValue: stroke.colorValue,
      opacity: stroke.opacity,
      layerOpacity: layerOpacity,
      bounds: bounds,
      isDarkPaper: isDarkPaper,
    );
  }

  ui.Picture pictureForLayer(
    NoteLayer layer,
    ui.Size size, {
    required bool isDarkPaper,
  }) {
    return _pictureForLayerScoped(
      layer,
      size,
      isDarkPaper: isDarkPaper,
      scopeId: '',
    );
  }

  ui.Picture _pictureForLayerScoped(
    NoteLayer layer,
    ui.Size size, {
    required bool isDarkPaper,
    required String scopeId,
  }) {
    final key = _cacheKey(layer.id, scopeId);
    final existing = _entries[key];
    if (existing != null && existing.matches(layer, size, isDarkPaper)) {
      cacheHits++;
      // Move hit entry to MRU position (Dart Map preserves insertion order).
      _entries.remove(key);
      _entries[key] = existing;
      return existing.picture;
    }

    cacheMisses++;
    final overwritten = _entries.remove(key);
    if (overwritten != null) {
      _disposePicture(overwritten.picture);
    }

    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder, ui.Offset.zero & size);

    final needsSaveLayer = layer.opacity < 1.0;
    if (needsSaveLayer) {
      canvas.saveLayer(
        ui.Offset.zero & size,
        ui.Paint()
          ..color = const ui.Color(0xFFFFFFFF).withValues(alpha: layer.opacity),
      );
    }

    for (final stroke in layer.strokes) {
      drawStrokeCached(canvas, stroke, isDarkPaper: isDarkPaper);
    }

    if (needsSaveLayer) {
      canvas.restore();
    }

    final picture = recorder.endRecording();
    _entries[key] = _CachedLayerPicture(
      picture: picture,
      layer: layer,
      size: size,
      isDarkPaper: isDarkPaper,
      scopeId: scopeId,
    );
    _evictOverflow();
    return picture;
  }

  void retainLayerIds(Set<String> validLayerIds) {
    final staleKeys = <String>[
      for (final entry in _entries.entries)
        if (!validLayerIds.contains(entry.value.layer.id)) entry.key,
    ];
    for (final key in staleKeys) {
      final removed = _entries.remove(key);
      if (removed != null) {
        _disposePicture(removed.picture);
      }
    }
    if (staleKeys.isNotEmpty) {
      _pruneUnreferencedStrokeGeometry();
    }
  }

  void retainScopeIds(Set<String> validScopeIds) {
    final staleKeys = <String>[
      for (final entry in _entries.entries)
        if (entry.value.scopeId.isNotEmpty &&
            !validScopeIds.contains(entry.value.scopeId))
          entry.key,
    ];
    for (final key in staleKeys) {
      final removed = _entries.remove(key);
      if (removed != null) {
        _disposePicture(removed.picture);
      }
    }
    if (staleKeys.isNotEmpty) {
      _pruneUnreferencedStrokeGeometry();
    }
  }

  void clear() {
    for (final entry in _entries.values) {
      _disposePicture(entry.picture);
    }
    _entries.clear();
    _strokeGeometryCache.clear();
  }

  void dispose() {
    clear();
  }
}

class _ScopedLayerPictureCache implements LayerPictureCache {
  _ScopedLayerPictureCache(this._parent, this.scopeId);

  final LayerPictureCache _parent;
  final String scopeId;

  @override
  int get maxEntries => _parent.maxEntries;

  @override
  int get maxStrokeGeometryEntries => _parent.maxStrokeGeometryEntries;

  @override
  int get cacheHits => _parent.cacheHits;

  @override
  set cacheHits(int value) => _parent.cacheHits = value;

  @override
  int get cacheMisses => _parent.cacheMisses;

  @override
  set cacheMisses(int value) => _parent.cacheMisses = value;

  @override
  int get evictedCount => _parent.evictedCount;

  @override
  set evictedCount(int value) => _parent.evictedCount = value;

  @override
  int get strokeGeometryHits => _parent.strokeGeometryHits;

  @override
  set strokeGeometryHits(int value) => _parent.strokeGeometryHits = value;

  @override
  int get strokeGeometryMisses => _parent.strokeGeometryMisses;

  @override
  set strokeGeometryMisses(int value) => _parent.strokeGeometryMisses = value;

  @override
  int get strokeGeometryEvictedCount => _parent.strokeGeometryEvictedCount;

  @override
  set strokeGeometryEvictedCount(int value) =>
      _parent.strokeGeometryEvictedCount = value;

  @override
  int get disposedPicturesCount => _parent.disposedPicturesCount;

  @override
  set disposedPicturesCount(int value) =>
      _parent.disposedPicturesCount = value;

  @override
  int get entryCount => _parent.entryCount;

  @override
  int get strokeGeometryEntryCount => _parent.strokeGeometryEntryCount;

  @override
  LayerPictureCache scoped(String scopeId) => _parent.scoped(scopeId);

  @override
  void drawStrokeCached(
    ui.Canvas canvas,
    Stroke stroke, {
    required bool isDarkPaper,
    double layerOpacity = 1.0,
    ui.Rect? bounds,
  }) {
    _parent.drawStrokeCached(
      canvas,
      stroke,
      isDarkPaper: isDarkPaper,
      layerOpacity: layerOpacity,
      bounds: bounds,
    );
  }

  @override
  ui.Picture pictureForLayer(
    NoteLayer layer,
    ui.Size size, {
    required bool isDarkPaper,
  }) {
    return _parent._pictureForLayerScoped(
      layer,
      size,
      isDarkPaper: isDarkPaper,
      scopeId: scopeId,
    );
  }

  @override
  void retainLayerIds(Set<String> validLayerIds) =>
      _parent.retainLayerIds(validLayerIds);

  @override
  void retainScopeIds(Set<String> validScopeIds) =>
      _parent.retainScopeIds(validScopeIds);

  @override
  void clear() => _parent.clear();

  @override
  void dispose() => _parent.dispose();

  @override
  void _disposePicture(ui.Picture picture) => _parent._disposePicture(picture);

  @override
  void _evictOverflow() => _parent._evictOverflow();

  @override
  void _evictStrokeGeometryOverflow() =>
      _parent._evictStrokeGeometryOverflow();

  @override
  void _pruneUnreferencedStrokeGeometry() =>
      _parent._pruneUnreferencedStrokeGeometry();

  @override
  ui.Picture _pictureForLayerScoped(
    NoteLayer layer,
    ui.Size size, {
    required bool isDarkPaper,
    required String scopeId,
  }) {
    return _parent._pictureForLayerScoped(
      layer,
      size,
      isDarkPaper: isDarkPaper,
      scopeId: scopeId,
    );
  }

  @override
  Map<String, _CachedLayerPicture> get _entries => _parent._entries;

  @override
  Map<Stroke, IncrementalStrokeBuilder> get _strokeGeometryCache =>
      _parent._strokeGeometryCache;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is _ScopedLayerPictureCache &&
        identical(_parent, other._parent) &&
        scopeId == other.scopeId;
  }

  @override
  int get hashCode => Object.hash(identityHashCode(_parent), scopeId);
}
