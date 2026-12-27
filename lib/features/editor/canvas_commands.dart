import 'package:flutter/foundation.dart' show listEquals;

import '../../models/models.dart';

abstract interface class CanvasCommand {
  String get label;

  NotePage execute(NotePage page);

  NotePage undo(NotePage page);
}

class AddStrokeCommand implements CanvasCommand {
  const AddStrokeCommand({
    required this.layerId,
    required this.stroke,
  });

  final String layerId;
  final Stroke stroke;

  @override
  String get label => 'Add stroke';

  @override
  NotePage execute(NotePage page) {
    var changed = false;
    final updatedLayers = page.layers.map((NoteLayer layer) {
      if (layer.id != layerId || layer.locked) {
        return layer;
      }
      if (layer.strokes.any((Stroke s) => s.id == stroke.id)) {
        return layer;
      }
      changed = true;
      return layer.copyWith(
        strokes: <Stroke>[...layer.strokes, stroke],
      );
    }).toList();

    if (!changed) {
      return page;
    }
    return page.copyWith(layers: updatedLayers);
  }

  @override
  NotePage undo(NotePage page) {
    var changed = false;
    final updatedLayers = page.layers.map((NoteLayer layer) {
      if (layer.id != layerId) {
        return layer;
      }
      final filtered =
          layer.strokes.where((Stroke s) => s.id != stroke.id).toList();
      if (filtered.length == layer.strokes.length) {
        return layer;
      }
      changed = true;
      return layer.copyWith(strokes: filtered);
    }).toList();

    if (!changed) {
      return page;
    }
    return page.copyWith(layers: updatedLayers);
  }
}

class EraseStrokeCommand implements CanvasCommand {
  const EraseStrokeCommand({
    required this.layerId,
    required this.erasedStroke,
    required this.originalIndex,
  });

  final String layerId;
  final Stroke erasedStroke;
  final int originalIndex;

  @override
  String get label => 'Erase stroke';

  @override
  NotePage execute(NotePage page) {
    var changed = false;
    final updatedLayers = page.layers.map((NoteLayer layer) {
      if (layer.id != layerId || layer.locked) {
        return layer;
      }
      final filtered = layer.strokes
          .where((Stroke s) => s.id != erasedStroke.id)
          .toList();
      if (filtered.length == layer.strokes.length) {
        return layer;
      }
      changed = true;
      return layer.copyWith(strokes: filtered);
    }).toList();

    if (!changed) {
      return page;
    }
    return page.copyWith(layers: updatedLayers);
  }

  @override
  NotePage undo(NotePage page) {
    var changed = false;
    final updatedLayers = page.layers.map((NoteLayer layer) {
      if (layer.id != layerId) {
        return layer;
      }
      if (layer.strokes.any((Stroke s) => s.id == erasedStroke.id)) {
        return layer;
      }
      changed = true;
      final restored = List<Stroke>.from(layer.strokes);
      final clampedIndex = originalIndex.clamp(0, restored.length);
      restored.insert(clampedIndex, erasedStroke);
      return layer.copyWith(strokes: restored);
    }).toList();

    if (!changed) {
      return page;
    }
    return page.copyWith(layers: updatedLayers);
  }
}

class LayerChangeCommand implements CanvasCommand {
  LayerChangeCommand({
    required List<NoteLayer> previousLayers,
    required List<NoteLayer> nextLayers,
    this.label = 'Layer change',
  })  : previousLayers = List<NoteLayer>.unmodifiable(previousLayers),
        nextLayers = List<NoteLayer>.unmodifiable(nextLayers);

  final List<NoteLayer> previousLayers;
  final List<NoteLayer> nextLayers;

  @override
  final String label;

  @override
  NotePage execute(NotePage page) {
    if (nextLayers.isEmpty) {
      return page;
    }
    return page.copyWith(layers: nextLayers);
  }

  @override
  NotePage undo(NotePage page) {
    if (previousLayers.isEmpty) {
      return page;
    }
    return page.copyWith(layers: previousLayers);
  }
}

class TapeChangeCommand implements CanvasCommand {
  TapeChangeCommand({
    required List<StudyTape> previousTapes,
    required List<StudyTape> nextTapes,
    this.label = 'Tape change',
  })  : previousTapes = List<StudyTape>.unmodifiable(previousTapes),
        nextTapes = List<StudyTape>.unmodifiable(nextTapes);

  final List<StudyTape> previousTapes;
  final List<StudyTape> nextTapes;

  @override
  final String label;

  @override
  NotePage execute(NotePage page) {
    if (listEquals(page.tapes, nextTapes)) {
      return page;
    }
    return page.copyWith(tapes: nextTapes);
  }

  @override
  NotePage undo(NotePage page) {
    if (listEquals(page.tapes, previousTapes)) {
      return page;
    }
    return page.copyWith(tapes: previousTapes);
  }
}

class ImageChangeCommand implements CanvasCommand {
  ImageChangeCommand({
    required List<PageImage> previousImages,
    required List<PageImage> nextImages,
    this.label = 'Image change',
  })  : previousImages = List<PageImage>.unmodifiable(previousImages),
        nextImages = List<PageImage>.unmodifiable(nextImages);

  final List<PageImage> previousImages;
  final List<PageImage> nextImages;

  @override
  final String label;

  @override
  NotePage execute(NotePage page) {
    if (listEquals(page.images, nextImages)) {
      return page;
    }
    return page.copyWith(images: nextImages);
  }

  @override
  NotePage undo(NotePage page) {
    if (listEquals(page.images, previousImages)) {
      return page;
    }
    return page.copyWith(images: previousImages);
  }
}

class TextBoxChangeCommand implements CanvasCommand {
  TextBoxChangeCommand({
    required List<PageTextBox> previousTextBoxes,
    required List<PageTextBox> nextTextBoxes,
    this.label = 'Text box change',
  })  : previousTextBoxes = List<PageTextBox>.unmodifiable(previousTextBoxes),
        nextTextBoxes = List<PageTextBox>.unmodifiable(nextTextBoxes);

  final List<PageTextBox> previousTextBoxes;
  final List<PageTextBox> nextTextBoxes;

  @override
  final String label;

  @override
  NotePage execute(NotePage page) {
    if (listEquals(page.textBoxes, nextTextBoxes)) {
      return page;
    }
    return page.copyWith(textBoxes: nextTextBoxes);
  }

  @override
  NotePage undo(NotePage page) {
    if (listEquals(page.textBoxes, previousTextBoxes)) {
      return page;
    }
    return page.copyWith(textBoxes: previousTextBoxes);
  }
}

class StampElementCommand implements CanvasCommand {
  StampElementCommand({
    required this.layerId,
    required List<Stroke> addedStrokes,
    List<PageTextBox> addedTextBoxes = const <PageTextBox>[],
    this.label = 'Stamp element',
  })  : addedStrokes = List<Stroke>.unmodifiable(addedStrokes),
        addedTextBoxes = List<PageTextBox>.unmodifiable(addedTextBoxes);

  final String layerId;
  final List<Stroke> addedStrokes;
  final List<PageTextBox> addedTextBoxes;

  @override
  final String label;

  @override
  NotePage execute(NotePage page) {
    if (addedStrokes.isEmpty && addedTextBoxes.isEmpty) {
      return page;
    }
    var changed = false;
    var nextLayers = page.layers;
    if (addedStrokes.isNotEmpty) {
      nextLayers = page.layers.map((NoteLayer layer) {
        if (layer.id != layerId || layer.locked) {
          return layer;
        }
        final existingIds = layer.strokes.map((Stroke s) => s.id).toSet();
        final toAdd = addedStrokes
            .where((Stroke s) => !existingIds.contains(s.id))
            .toList();
        if (toAdd.isEmpty) {
          return layer;
        }
        changed = true;
        return layer.copyWith(strokes: <Stroke>[...layer.strokes, ...toAdd]);
      }).toList();
    }

    var nextBoxes = page.textBoxes;
    if (addedTextBoxes.isNotEmpty) {
      final existingIds = page.textBoxes.map((PageTextBox b) => b.id).toSet();
      final toAdd = addedTextBoxes
          .where((PageTextBox b) => !existingIds.contains(b.id))
          .toList();
      if (toAdd.isNotEmpty) {
        changed = true;
        nextBoxes = <PageTextBox>[...page.textBoxes, ...toAdd];
      }
    }

    if (!changed) {
      return page;
    }
    return page.copyWith(layers: nextLayers, textBoxes: nextBoxes);
  }

  @override
  NotePage undo(NotePage page) {
    var changed = false;
    var nextLayers = page.layers;
    if (addedStrokes.isNotEmpty) {
      final removeIds = addedStrokes.map((Stroke s) => s.id).toSet();
      nextLayers = page.layers.map((NoteLayer layer) {
        if (layer.id != layerId) {
          return layer;
        }
        final filtered = layer.strokes
            .where((Stroke s) => !removeIds.contains(s.id))
            .toList();
        if (filtered.length == layer.strokes.length) {
          return layer;
        }
        changed = true;
        return layer.copyWith(strokes: filtered);
      }).toList();
    }

    var nextBoxes = page.textBoxes;
    if (addedTextBoxes.isNotEmpty) {
      final removeBoxIds = addedTextBoxes.map((PageTextBox b) => b.id).toSet();
      final filtered = page.textBoxes
          .where((PageTextBox b) => !removeBoxIds.contains(b.id))
          .toList();
      if (filtered.length != page.textBoxes.length) {
        changed = true;
        nextBoxes = filtered;
      }
    }

    if (!changed) {
      return page;
    }
    return page.copyWith(layers: nextLayers, textBoxes: nextBoxes);
  }
}

class LassoSelectionChangeCommand implements CanvasCommand {
  LassoSelectionChangeCommand({
    required List<NoteLayer> previousLayers,
    required List<NoteLayer> nextLayers,
    required List<PageTextBox> previousTextBoxes,
    required List<PageTextBox> nextTextBoxes,
    this.label = 'Edit selection',
    this.coalesceKey,
  })  : previousLayers = List<NoteLayer>.unmodifiable(previousLayers),
        nextLayers = List<NoteLayer>.unmodifiable(nextLayers),
        previousTextBoxes = List<PageTextBox>.unmodifiable(previousTextBoxes),
        nextTextBoxes = List<PageTextBox>.unmodifiable(nextTextBoxes);

  final List<NoteLayer> previousLayers;
  final List<NoteLayer> nextLayers;
  final List<PageTextBox> previousTextBoxes;
  final List<PageTextBox> nextTextBoxes;
  final String? coalesceKey;

  @override
  final String label;

  @override
  NotePage execute(NotePage page) {
    final resolvedLayers = nextLayers.isEmpty ? page.layers : nextLayers;
    if (listEquals(page.layers, resolvedLayers) &&
        listEquals(page.textBoxes, nextTextBoxes)) {
      return page;
    }
    return page.copyWith(
      layers: resolvedLayers,
      textBoxes: nextTextBoxes,
    );
  }

  @override
  NotePage undo(NotePage page) {
    final resolvedLayers = previousLayers.isEmpty ? page.layers : previousLayers;
    if (listEquals(page.layers, resolvedLayers) &&
        listEquals(page.textBoxes, previousTextBoxes)) {
      return page;
    }
    return page.copyWith(
      layers: resolvedLayers,
      textBoxes: previousTextBoxes,
    );
  }
}

class EditorCommandHistory {
  final List<CanvasCommand> _undoStack = <CanvasCommand>[];
  final List<CanvasCommand> _redoStack = <CanvasCommand>[];

  bool get canUndo => _undoStack.isNotEmpty;
  bool get canRedo => _redoStack.isNotEmpty;

  NotePage apply(NotePage page, CanvasCommand command) {
    final nextPage = command.execute(page);
    if (identical(nextPage, page)) {
      return page;
    }
    if (command is LassoSelectionChangeCommand &&
        command.coalesceKey != null &&
        _undoStack.isNotEmpty) {
      final previous = _undoStack.last;
      if (previous is LassoSelectionChangeCommand &&
          previous.coalesceKey == command.coalesceKey) {
        _undoStack[_undoStack.length - 1] = LassoSelectionChangeCommand(
          previousLayers: previous.previousLayers,
          nextLayers: command.nextLayers,
          previousTextBoxes: previous.previousTextBoxes,
          nextTextBoxes: command.nextTextBoxes,
          label: command.label,
          coalesceKey: command.coalesceKey,
        );
        _redoStack.clear();
        return nextPage;
      }
    }
    _undoStack.add(command);
    _redoStack.clear();
    return nextPage;
  }

  NotePage undo(NotePage page) {
    if (_undoStack.isEmpty) {
      return page;
    }
    final command = _undoStack.removeLast();
    _redoStack.add(command);
    return command.undo(page);
  }

  NotePage redo(NotePage page) {
    if (_redoStack.isEmpty) {
      return page;
    }
    final command = _redoStack.removeLast();
    _undoStack.add(command);
    return command.execute(page);
  }

  void clear() {
    _undoStack.clear();
    _redoStack.clear();
  }
}
