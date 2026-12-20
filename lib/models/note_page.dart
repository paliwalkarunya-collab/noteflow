import 'dart:ui' show Size;

import 'package:flutter/foundation.dart';

import 'note_layer.dart';
import 'page_image.dart';
import 'page_text_box.dart';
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
    this.templateSpacing,
    this.templateLineOpacity = 1.0,
    this.templateLineColorValue,
    this.showMarginLine = true,
    this.paperColorValue = kThemePaperColorSentinel,
    this.pdfDocumentId,
    this.pdfPageNumber,
    this.customWidth,
    this.customHeight,
    int rotationQuarterTurns = 0,
    List<NoteLayer> layers = const <NoteLayer>[],
    List<StudyTape> tapes = const <StudyTape>[],
    List<PageImage> images = const <PageImage>[],
    List<PageTextBox> textBoxes = const <PageTextBox>[],
    this.bookmarked = false,
    this.bookmarkLabel,
    this.indexedOcrText,
    this.indexedOcrSignature,
  }) : rotationQuarterTurns = ((rotationQuarterTurns % 4) + 4) % 4,
        layers = List<NoteLayer>.unmodifiable(layers),
        tapes = List<StudyTape>.unmodifiable(tapes),
        images = List<PageImage>.unmodifiable(images),
        textBoxes = List<PageTextBox>.unmodifiable(textBoxes);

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
    final rawImages = json['images'] as List<dynamic>?;
    final parsedImages = rawImages == null
        ? const <PageImage>[]
        : rawImages
            .map((dynamic e) => PageImage.fromJson(e as Map<String, dynamic>))
            .toList();
    final rawTextBoxes = json['textBoxes'] as List<dynamic>?;
    final parsedTextBoxes = rawTextBoxes == null
        ? const <PageTextBox>[]
        : rawTextBoxes
            .map((dynamic e) => PageTextBox.fromJson(e as Map<String, dynamic>))
            .toList();

    final rawIndexedText = json['indexedOcrText'] as String?;
    final rawIndexedSig = json['indexedOcrSignature'] as String?;

    return NotePage(
      id: id,
      index: (json['index'] as num).toInt(),
      canvasMode: _parseCanvasMode(json['canvasMode'] as String?),
      pageSize: _parsePageSize(json['pageSize'] as String?),
      template: _parsePaperTemplate(json['template'] as String?),
      templateSpacing: (json['templateSpacing'] as num?)?.toDouble(),
      templateLineOpacity:
          ((json['templateLineOpacity'] as num?)?.toDouble() ?? 1.0)
              .clamp(0.1, 1.0)
              .toDouble(),
      templateLineColorValue: (json['templateLineColorValue'] as num?)?.toInt(),
      showMarginLine: (json['showMarginLine'] as bool?) ?? true,
      paperColorValue:
          (json['paperColorValue'] as num?)?.toInt() ?? kThemePaperColorSentinel,
      pdfDocumentId: json['pdfDocumentId'] as String?,
      pdfPageNumber: (json['pdfPageNumber'] as num?)?.toInt(),
      customWidth: (json['customWidth'] as num?)?.toDouble(),
      customHeight: (json['customHeight'] as num?)?.toDouble(),
      rotationQuarterTurns:
          (json['rotationQuarterTurns'] as num?)?.toInt() ?? 0,
      layers: safeLayers,
      tapes: parsedTapes,
      images: parsedImages,
      textBoxes: parsedTextBoxes,
      bookmarked: (json['bookmarked'] as bool?) ?? false,
      bookmarkLabel: json['bookmarkLabel'] as String?,
      indexedOcrText:
          (rawIndexedText == null || rawIndexedText.isEmpty)
              ? null
              : rawIndexedText,
      indexedOcrSignature:
          (rawIndexedSig == null || rawIndexedSig.isEmpty)
              ? null
              : rawIndexedSig,
    );
  }

  static const double minTemplateSpacing = 12.0;
  static const double maxTemplateSpacing = 64.0;

  final String id;
  final int index;
  final CanvasMode canvasMode;
  final PageSize pageSize;
  final PaperTemplate template;
  final double? templateSpacing;
  final double templateLineOpacity;
  final int? templateLineColorValue;
  final bool showMarginLine;
  final int paperColorValue;
  final String? pdfDocumentId;
  final int? pdfPageNumber;
  final double? customWidth;
  final double? customHeight;
  final int rotationQuarterTurns;
  final List<NoteLayer> layers;
  final List<StudyTape> tapes;
  final List<PageImage> images;
  final List<PageTextBox> textBoxes;
  final bool bookmarked;
  final String? bookmarkLabel;
  final String? indexedOcrText;
  final String? indexedOcrSignature;

  double get effectiveTemplateSpacing {
    final fallback = template == PaperTemplate.lined ? 28.0 : 24.0;
    return (templateSpacing ?? fallback)
        .clamp(minTemplateSpacing, maxTemplateSpacing)
        .toDouble();
  }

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

  Size get displayLogicalSize {
    final base = effectiveLogicalSize;
    return rotationQuarterTurns.isOdd
        ? Size(base.height, base.width)
        : base;
  }

  NotePage copyWith({
    String? id,
    int? index,
    CanvasMode? canvasMode,
    PageSize? pageSize,
    PaperTemplate? template,
    double? templateSpacing,
    bool clearTemplateSpacing = false,
    double? templateLineOpacity,
    int? templateLineColorValue,
    bool clearTemplateLineColor = false,
    bool? showMarginLine,
    int? paperColorValue,
    String? pdfDocumentId,
    int? pdfPageNumber,
    bool clearPdf = false,
    double? customWidth,
    double? customHeight,
    bool clearCustomSize = false,
    int? rotationQuarterTurns,
    List<NoteLayer>? layers,
    List<StudyTape>? tapes,
    List<PageImage>? images,
    List<PageTextBox>? textBoxes,
    bool? bookmarked,
    String? bookmarkLabel,
    bool clearBookmarkLabel = false,
    String? indexedOcrText,
    bool clearIndexedOcrText = false,
    String? indexedOcrSignature,
    bool clearIndexedOcrSignature = false,
  }) {
    return NotePage(
      id: id ?? this.id,
      index: index ?? this.index,
      canvasMode: canvasMode ?? this.canvasMode,
      pageSize: pageSize ?? this.pageSize,
      template: template ?? this.template,
      templateSpacing: clearTemplateSpacing
          ? null
          : (templateSpacing ?? this.templateSpacing),
      templateLineOpacity: templateLineOpacity ?? this.templateLineOpacity,
      templateLineColorValue: clearTemplateLineColor
          ? null
          : (templateLineColorValue ?? this.templateLineColorValue),
      showMarginLine: showMarginLine ?? this.showMarginLine,
      paperColorValue: paperColorValue ?? this.paperColorValue,
      pdfDocumentId: clearPdf ? null : (pdfDocumentId ?? this.pdfDocumentId),
      pdfPageNumber: clearPdf ? null : (pdfPageNumber ?? this.pdfPageNumber),
      customWidth: clearCustomSize ? null : (customWidth ?? this.customWidth),
      customHeight: clearCustomSize ? null : (customHeight ?? this.customHeight),
      rotationQuarterTurns: rotationQuarterTurns ?? this.rotationQuarterTurns,
      layers: layers ?? this.layers,
      tapes: tapes ?? this.tapes,
      images: images ?? this.images,
      textBoxes: textBoxes ?? this.textBoxes,
      bookmarked: bookmarked ?? this.bookmarked,
      bookmarkLabel:
          clearBookmarkLabel ? null : (bookmarkLabel ?? this.bookmarkLabel),
      indexedOcrText:
          clearIndexedOcrText ? null : (indexedOcrText ?? this.indexedOcrText),
      indexedOcrSignature: clearIndexedOcrSignature
          ? null
          : (indexedOcrSignature ?? this.indexedOcrSignature),
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'index': index,
      'canvasMode': canvasMode.name,
      'pageSize': pageSize.name,
      'template': template.name,
      if (templateSpacing != null) 'templateSpacing': templateSpacing,
      if (templateLineOpacity != 1.0)
        'templateLineOpacity': templateLineOpacity,
      if (templateLineColorValue != null)
        'templateLineColorValue': templateLineColorValue,
      if (!showMarginLine) 'showMarginLine': showMarginLine,
      'paperColorValue': paperColorValue,
      if (pdfDocumentId != null) 'pdfDocumentId': pdfDocumentId,
      if (pdfPageNumber != null) 'pdfPageNumber': pdfPageNumber,
      if (customWidth != null) 'customWidth': customWidth,
      if (customHeight != null) 'customHeight': customHeight,
      if (rotationQuarterTurns != 0)
        'rotationQuarterTurns': rotationQuarterTurns,
      'layers': layers.map((NoteLayer l) => l.toJson()).toList(),
      'tapes': tapes.map((StudyTape t) => t.toJson()).toList(),
      if (images.isNotEmpty)
        'images': images.map((PageImage i) => i.toJson()).toList(),
      if (textBoxes.isNotEmpty)
        'textBoxes': textBoxes.map((PageTextBox t) => t.toJson()).toList(),
      'bookmarked': bookmarked,
      'bookmarkLabel': bookmarkLabel,
      if (indexedOcrText != null && indexedOcrText!.isNotEmpty)
        'indexedOcrText': indexedOcrText,
      if (indexedOcrSignature != null && indexedOcrSignature!.isNotEmpty)
        'indexedOcrSignature': indexedOcrSignature,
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
        other.templateSpacing == templateSpacing &&
        other.templateLineOpacity == templateLineOpacity &&
        other.templateLineColorValue == templateLineColorValue &&
        other.showMarginLine == showMarginLine &&
        other.paperColorValue == paperColorValue &&
        other.pdfDocumentId == pdfDocumentId &&
        other.pdfPageNumber == pdfPageNumber &&
        other.customWidth == customWidth &&
        other.customHeight == customHeight &&
        other.rotationQuarterTurns == rotationQuarterTurns &&
        listEquals(other.layers, layers) &&
        listEquals(other.tapes, tapes) &&
        listEquals(other.images, images) &&
        listEquals(other.textBoxes, textBoxes) &&
        other.bookmarked == bookmarked &&
        other.bookmarkLabel == bookmarkLabel &&
        other.indexedOcrText == indexedOcrText &&
        other.indexedOcrSignature == indexedOcrSignature;
  }

  @override
  int get hashCode => Object.hashAll(<Object?>[
        id,
        index,
        canvasMode,
        pageSize,
        template,
        templateSpacing,
        templateLineOpacity,
        templateLineColorValue,
        showMarginLine,
        paperColorValue,
        pdfDocumentId,
        pdfPageNumber,
        customWidth,
        customHeight,
        rotationQuarterTurns,
        Object.hashAll(layers),
        Object.hashAll(tapes),
        Object.hashAll(images),
        Object.hashAll(textBoxes),
        bookmarked,
        bookmarkLabel,
        indexedOcrText,
        indexedOcrSignature,
      ]);
}
