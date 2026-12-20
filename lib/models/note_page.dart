import 'dart:ui' show Size;

import 'package:flutter/foundation.dart';

import 'note_layer.dart';
import 'study_tape.dart';

enum CanvasMode { fixedPage, infiniteCanvas }

enum PageSize {
  a4,
  b5,
  letter,
  custom;

  Size get logicalSize {
    switch (this) {
      case PageSize.a4:
        return const Size(595, 842);
      case PageSize.b5:
        return const Size(499, 709);
      case PageSize.letter:
        return const Size(612, 792);
      case PageSize.custom:
        return const Size(768, 1024);
    }
  }
}

enum PaperTemplate { blank, dotted, grid, lined }

const int kThemePaperColorSentinel = 0;

CanvasMode _parseCanvasMode(String? raw) {
  if (raw == null || raw.isEmpty) {
    return CanvasMode.fixedPage;
  }
  try {
    return CanvasMode.values.byName(raw);
  } on ArgumentError {
    return CanvasMode.fixedPage;
  }
}

PageSize _parsePageSize(String? raw) {
  if (raw == null || raw.isEmpty) {
    return PageSize.a4;
  }
  try {
    return PageSize.values.byName(raw);
  } on ArgumentError {
    return PageSize.a4;
  }
}

PaperTemplate _parsePaperTemplate(String? raw) {
  if (raw == null || raw.isEmpty) {
    return PaperTemplate.dotted;
  }
  try {
    return PaperTemplate.values.byName(raw);
  } on ArgumentError {
    return PaperTemplate.dotted;
  }
}

@immutable
class NotePage {
  NotePage({
    required this.id,
    required this.index,
    this.canvasMode = CanvasMode.fixedPage,
    this.pageSize = PageSize.a4,
    this.template = PaperTemplate.dotted,
    this.paperColorValue = kThemePaperColorSentinel,
    this.pdfDocumentId,
    this.pdfPageNumber,
    this.customWidth,
    this.customHeight,
    List<NoteLayer> layers = const <NoteLayer>[],
    List<StudyTape> tapes = const <StudyTape>[],
    this.bookmarked = false,
    this.bookmarkLabel,
  })  : layers = List<NoteLayer>.unmodifiable(layers),
        tapes = List<StudyTape>.unmodifiable(tapes);

  factory NotePage.fromJson(Map<String, dynamic> json) {
    final id = json['id'] as String;
    final rawLayers = json['layers'] as List<dynamic>?;
    final parsedLayers = rawLayers == null
        ? <NoteLayer>[]
        : rawLayers
            .map((dynamic e) => NoteLayer.fromJson(e as Map<String, dynamic>))
            .toList();
    final safeLayers = parsedLayers.isNotEmpty
        ? parsedLayers
        : <NoteLayer>[NoteLayer(id: '$id-layer-1', name: 'Layer 1')];
    final rawTapes = json['tapes'] as List<dynamic>?;
    final parsedTapes = rawTapes == null
        ? const <StudyTape>[]
        : rawTapes
            .map((dynamic e) => StudyTape.fromJson(e as Map<String, dynamic>))
            .toList();

    return NotePage(
      id: id,
      index: (json['index'] as num).toInt(),
      canvasMode: _parseCanvasMode(json['canvasMode'] as String?),
      pageSize: _parsePageSize(json['pageSize'] as String?),
      template: _parsePaperTemplate(json['template'] as String?),
      paperColorValue:
          (json['paperColorValue'] as num?)?.toInt() ?? kThemePaperColorSentinel,
      pdfDocumentId: json['pdfDocumentId'] as String?,
      pdfPageNumber: (json['pdfPageNumber'] as num?)?.toInt(),
      customWidth: (json['customWidth'] as num?)?.toDouble(),
      customHeight: (json['customHeight'] as num?)?.toDouble(),
      layers: safeLayers,
      tapes: parsedTapes,
      bookmarked: (json['bookmarked'] as bool?) ?? false,
      bookmarkLabel: json['bookmarkLabel'] as String?,
    );
  }

  final String id;
  final int index;
  final CanvasMode canvasMode;
  final PageSize pageSize;
  final PaperTemplate template;
  final int paperColorValue;
  final String? pdfDocumentId;
  final int? pdfPageNumber;
  final double? customWidth;
  final double? customHeight;
  final List<NoteLayer> layers;
  final List<StudyTape> tapes;
  final bool bookmarked;
  final String? bookmarkLabel;

  bool get isPdfPage => pdfDocumentId != null && pdfPageNumber != null;

  Size get effectiveLogicalSize {
    if (pageSize == PageSize.custom &&
        customWidth != null &&
        customHeight != null &&
        customWidth! > 0 &&
        customHeight! > 0) {
      return Size(customWidth!, customHeight!);
    }
    return pageSize.logicalSize;
  }

  NotePage copyWith({
    String? id,
    int? index,
    CanvasMode? canvasMode,
    PageSize? pageSize,
    PaperTemplate? template,
    int? paperColorValue,
    String? pdfDocumentId,
    int? pdfPageNumber,
    bool clearPdf = false,
    double? customWidth,
    double? customHeight,
    bool clearCustomSize = false,
    List<NoteLayer>? layers,
    List<StudyTape>? tapes,
    bool? bookmarked,
    String? bookmarkLabel,
    bool clearBookmarkLabel = false,
  }) {
    return NotePage(
      id: id ?? this.id,
      index: index ?? this.index,
      canvasMode: canvasMode ?? this.canvasMode,
      pageSize: pageSize ?? this.pageSize,
      template: template ?? this.template,
      paperColorValue: paperColorValue ?? this.paperColorValue,
      pdfDocumentId: clearPdf ? null : (pdfDocumentId ?? this.pdfDocumentId),
      pdfPageNumber: clearPdf ? null : (pdfPageNumber ?? this.pdfPageNumber),
      customWidth: clearCustomSize ? null : (customWidth ?? this.customWidth),
      customHeight: clearCustomSize ? null : (customHeight ?? this.customHeight),
      layers: layers ?? this.layers,
      tapes: tapes ?? this.tapes,
      bookmarked: bookmarked ?? this.bookmarked,
      bookmarkLabel:
          clearBookmarkLabel ? null : (bookmarkLabel ?? this.bookmarkLabel),
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'index': index,
      'canvasMode': canvasMode.name,
      'pageSize': pageSize.name,
      'template': template.name,
      'paperColorValue': paperColorValue,
      if (pdfDocumentId != null) 'pdfDocumentId': pdfDocumentId,
      if (pdfPageNumber != null) 'pdfPageNumber': pdfPageNumber,
      if (customWidth != null) 'customWidth': customWidth,
      if (customHeight != null) 'customHeight': customHeight,
      'layers': layers.map((NoteLayer l) => l.toJson()).toList(),
      'tapes': tapes.map((StudyTape t) => t.toJson()).toList(),
      'bookmarked': bookmarked,
      'bookmarkLabel': bookmarkLabel,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is NotePage &&
        other.id == id &&
        other.index == index &&
        other.canvasMode == canvasMode &&
        other.pageSize == pageSize &&
        other.template == template &&
        other.paperColorValue == paperColorValue &&
        other.pdfDocumentId == pdfDocumentId &&
        other.pdfPageNumber == pdfPageNumber &&
        other.customWidth == customWidth &&
        other.customHeight == customHeight &&
        listEquals(other.layers, layers) &&
        listEquals(other.tapes, tapes) &&
        other.bookmarked == bookmarked &&
        other.bookmarkLabel == bookmarkLabel;
  }

  @override
  int get hashCode => Object.hash(
        id,
        index,
        canvasMode,
        pageSize,
        template,
        paperColorValue,
        pdfDocumentId,
        pdfPageNumber,
        customWidth,
        customHeight,
        Object.hashAll(layers),
        Object.hashAll(tapes),
        bookmarked,
        bookmarkLabel,
      );
}
