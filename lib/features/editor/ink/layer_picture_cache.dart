import 'dart:ui' as ui;

import '../../../models/models.dart';
import 'brush_engine.dart';

class _CachedLayerPicture {
  _CachedLayerPicture({
    required this.picture,
    required this.layer,
    required this.size,
    required this.isDarkPaper,
  });

  final ui.Picture picture;
  final NoteLayer layer;
  final ui.Size size;
  final bool isDarkPaper;

  bool matches(NoteLayer candidate, ui.Size targetSize, bool darkPaper) {
    if (size != targetSize ||
        isDarkPaper != darkPaper ||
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

/// Caches baked [ui.Picture] recordings per committed [NoteLayer] so dense
/// pages stay at 120fps while drawing live strokes.
class LayerPictureCache {
  final Map<String, _CachedLayerPicture> _entries =
      <String, _CachedLayerPicture>{};

  int cacheHits = 0;
  int cacheMisses = 0;

  int get entryCount => _entries.length;

  ui.Picture pictureForLayer(
    NoteLayer layer,
    ui.Size size, {
    required bool isDarkPaper,
  }) {
    final existing = _entries[layer.id];
    if (existing != null && existing.matches(layer, size, isDarkPaper)) {
      cacheHits++;
      return existing.picture;
    }

    cacheMisses++;
    existing?.picture.dispose();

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
      drawStroke(canvas, stroke, isDarkPaper: isDarkPaper);
    }

    if (needsSaveLayer) {
      canvas.restore();
    }

    final picture = recorder.endRecording();
    _entries[layer.id] = _CachedLayerPicture(
      picture: picture,
      layer: layer,
      size: size,
      isDarkPaper: isDarkPaper,
    );
    return picture;
  }

  void retainLayerIds(Set<String> validLayerIds) {
    final staleIds = _entries.keys
        .where((String id) => !validLayerIds.contains(id))
        .toList();
    for (final id in staleIds) {
      _entries.remove(id)?.picture.dispose();
    }
  }

  void clear() {
    for (final entry in _entries.values) {
      entry.picture.dispose();
    }
    _entries.clear();
  }

  void dispose() {
    clear();
  }
}
