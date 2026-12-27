import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Color;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../../core/theme/app_theme_tokens.dart';
import '../../../models/models.dart';
import '../../../storage/image_storage.dart';
import 'pdf_export_platform.dart' as platform;

class PdfExportResult {
  const PdfExportResult({
    required this.fileName,
    required this.byteLength,
    this.savedPath,
  });

  final String fileName;
  final int byteLength;
  final String? savedPath;
}

String buildPdfExportFileName(String title) {
  final sanitized = title
      .trim()
      .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]+'), '_')
      .replaceAll(RegExp(r'\s+'), ' ');
  final base = sanitized.isEmpty ? 'NoteFlow_Notebook' : sanitized;
  return base.toLowerCase().endsWith('.pdf') ? base : '$base.pdf';
}

Future<Uint8List> buildNotebookPdfBytes(
  Notebook notebook, {
  ImageStorage? imageStorage,
  AppThemeTokens? themeTokens,
  List<int>? pageIndices,
}) async {
  final doc = pw.Document(
    title: notebook.title,
    creator: 'NoteFlow',
  );

  final pagesToExport = <NotePage>[
    if (pageIndices == null)
      ...notebook.pages
    else
      for (final idx in pageIndices)
        if (idx >= 0 && idx < notebook.pages.length) notebook.pages[idx],
  ];

  // Preload referenced image bytes once across all pages.
  final imageCache = <String, pw.MemoryImage>{};
  if (imageStorage != null) {
    final refs = <String>{
      for (final page in pagesToExport)
        for (final img in page.images) img.imageRefId,
    };
    for (final refId in refs) {
      try {
        final bytes = await imageStorage.loadImageBytes(refId);
        if (bytes != null && bytes.isNotEmpty) {
          imageCache[refId] = pw.MemoryImage(bytes);
        }
      } catch (_) {
        // Ignore unreadable/corrupt image blobs so PDF export stays resilient.
      }
    }
  }

  for (final page in pagesToExport) {
    final baseSize = page.effectiveLogicalSize;
    final outSize = page.displayLogicalSize;
    final quarterTurns = page.rotationQuarterTurns % 4;

    final resolvedPaperColor = _resolvePaperColor(page, themeTokens);
    final resolvedLineColor = _resolveTemplateLineColor(
      page,
      resolvedPaperColor: resolvedPaperColor,
      themeTokens: themeTokens,
    );

    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat(
          outSize.width,
          outSize.height,
          marginAll: 0,
        ),
        build: (pw.Context ctx) {
          final builtContent = pw.SizedBox(
            width: baseSize.width,
            height: baseSize.height,
            child: pw.Stack(
              children: <pw.Widget>[
                pw.Positioned.fill(
                  child: pw.CustomPaint(
                    size: PdfPoint(baseSize.width, baseSize.height),
                    painter: (PdfGraphics canvas, PdfPoint size) {
                      _paintPageBackgroundAndTemplate(
                        canvas,
                        size,
                        page: page,
                        paperColor: resolvedPaperColor,
                        lineColor: resolvedLineColor,
                      );
                      _paintStrokes(canvas, size, page);
                      _paintStudyTapes(canvas, size, page);
                    },
                  ),
                ),
                for (final img in page.images)
                  if (imageCache.containsKey(img.imageRefId))
                    pw.Positioned(
                      left: img.x,
                      top: img.y,
                      child: pw.CustomPaint(
                        size: PdfPoint(img.width, img.height),
                        painter: (PdfGraphics canvas, PdfPoint size) {
                          final resolved = imageCache[img.imageRefId]!.resolve(
                            ctx,
                            size,
                          );
                          _paintCroppedImage(
                            canvas,
                            size,
                            resolved,
                            img,
                          );
                        },
                      ),
                    ),
                for (final box in page.textBoxes)
                  pw.Positioned(
                    left: box.x,
                    top: box.y,
                    child: pw.SizedBox(
                      width: box.width,
                      child: pw.Text(
                        box.text,
                        style: pw.TextStyle(
                          fontSize: box.fontSize,
                          color: _toPdfColor(box.colorValue),
                          fontWeight: box.bold
                              ? pw.FontWeight.bold
                              : pw.FontWeight.normal,
                          fontStyle: box.italic
                              ? pw.FontStyle.italic
                              : pw.FontStyle.normal,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          );
          return quarterTurns == 0
              ? builtContent
              : pw.Center(
                  child: pw.Transform.rotateBox(
                    angle: -quarterTurns * math.pi / 2.0,
                    child: builtContent,
                  ),
                );
        },
      ),
    );
  }

  return doc.save();
}

@visibleForTesting
Future<String?> Function(Uint8List bytes, String fileName)? debugPdfSaveHandler;

Future<PdfExportResult> exportNotebookAsPdf(
  Notebook notebook, {
  ImageStorage? imageStorage,
  AppThemeTokens? themeTokens,
  List<int>? pageIndices,
}) async {
  final bytes = await buildNotebookPdfBytes(
    notebook,
    imageStorage: imageStorage,
    themeTokens: themeTokens,
    pageIndices: pageIndices,
  );
  final fileName = buildPdfExportFileName(notebook.title);
  final savedPath =
      await (debugPdfSaveHandler ?? platform.saveAndSharePdfBytes)(
    bytes,
    fileName,
  );
  return PdfExportResult(
    fileName: fileName,
    byteLength: bytes.length,
    savedPath: savedPath,
  );
}

Color _resolvePaperColor(NotePage page, AppThemeTokens? tokens) {
  if (page.paperColorValue != kThemePaperColorSentinel) {
    return Color(page.paperColorValue);
  }
  return tokens?.paperSurface ?? const Color(0xFFFFFFFF);
}

Color _resolveTemplateLineColor(
  NotePage page, {
  required Color resolvedPaperColor,
  AppThemeTokens? themeTokens,
}) {
  if (page.templateLineColorValue != null) {
    return Color(page.templateLineColorValue!);
  }
  final isDarkPaper = resolvedPaperColor.computeLuminance() < 0.35;
  if (page.paperColorValue == kThemePaperColorSentinel &&
      themeTokens != null) {
    return themeTokens.templateLineColor;
  }
  return isDarkPaper ? const Color(0xFF3A3A3E) : const Color(0xFFD0D5DD);
}

PdfColor _toPdfColor(int argb, {double? alphaOverride}) {
  final a = alphaOverride ?? (((argb >> 24) & 0xFF) / 255.0);
  final r = ((argb >> 16) & 0xFF) / 255.0;
  final g = ((argb >> 8) & 0xFF) / 255.0;
  final b = (argb & 0xFF) / 255.0;
  return PdfColor(r, g, b, a.clamp(0.0, 1.0));
}

PdfColor _colorToPdf(Color color, {double? alphaMultiplier}) {
  final a = alphaMultiplier == null
      ? color.a
      : (color.a * alphaMultiplier).clamp(0.0, 1.0);
  return PdfColor(color.r, color.g, color.b, a);
}

void _paintPageBackgroundAndTemplate(
  PdfGraphics canvas,
  PdfPoint size, {
  required NotePage page,
  required Color paperColor,
  required Color lineColor,
}) {
  canvas
    ..setFillColor(_colorToPdf(paperColor))
    ..drawRect(0, 0, size.x, size.y)
    ..fillPath();

  if (page.template == PaperTemplate.blank) {
    return;
  }

  final step = page.effectiveTemplateSpacing;
  final opacity = page.templateLineOpacity.clamp(0.1, 1.0).toDouble();
  final effectiveLinePdfColor = _colorToPdf(
    lineColor,
    alphaMultiplier: opacity,
  );

  switch (page.template) {
    case PaperTemplate.blank:
      return;
    case PaperTemplate.dotted:
      canvas.setFillColor(effectiveLinePdfColor);
      for (double y = step; y < size.y; y += step) {
        final pdfY = size.y - y;
        for (double x = step; x < size.x; x += step) {
          canvas
            ..drawEllipse(x, pdfY, 1.0, 1.0)
            ..fillPath();
        }
      }
    case PaperTemplate.grid:
      canvas
        ..setStrokeColor(effectiveLinePdfColor)
        ..setLineWidth(0.75);
      for (double x = step; x < size.x; x += step) {
        canvas
          ..moveTo(x, 0)
          ..lineTo(x, size.y);
      }
      for (double y = step; y < size.y; y += step) {
        final pdfY = size.y - y;
        canvas
          ..moveTo(0, pdfY)
          ..lineTo(size.x, pdfY);
      }
      canvas.strokePath();
    case PaperTemplate.lined:
      canvas
        ..setStrokeColor(effectiveLinePdfColor)
        ..setLineWidth(0.8);
      for (double y = step; y < size.y; y += step) {
        final pdfY = size.y - y;
        canvas
          ..moveTo(0, pdfY)
          ..lineTo(size.x, pdfY);
      }
      canvas.strokePath();
      if (page.showMarginLine && size.x > 64) {
        canvas
          ..setStrokeColor(PdfColor(0.84, 0.36, 0.36, opacity))
          ..setLineWidth(1.0)
          ..moveTo(56.0, 0)
          ..lineTo(56.0, size.y)
          ..strokePath();
      }
  }
}

void _paintStrokes(PdfGraphics canvas, PdfPoint size, NotePage page) {
  for (final layer in page.layers) {
    if (!layer.visible) {
      continue;
    }
    for (final stroke in layer.strokes) {
      if (stroke.toolType == StrokeToolType.eraser || stroke.points.isEmpty) {
        continue;
      }
      final baseAlpha = stroke.toolType == StrokeToolType.highlighter
          ? (stroke.opacity * 0.45).clamp(0.12, 0.65)
          : stroke.opacity.clamp(0.1, 1.0);
      canvas
        ..setStrokeColor(_toPdfColor(stroke.colorValue, alphaOverride: baseAlpha))
        ..setFillColor(_toPdfColor(stroke.colorValue, alphaOverride: baseAlpha))
        ..setLineCap(PdfLineCap.round)
        ..setLineJoin(PdfLineJoin.round)
        ..setLineWidth(stroke.baseWidth.clamp(0.6, 36.0));

      final pts = stroke.points;
      if (pts.length == 1) {
        final p = pts.first;
        final radius = (stroke.baseWidth * 0.5).clamp(0.5, 18.0);
        canvas
          ..drawEllipse(p.x, size.y - p.y, radius, radius)
          ..fillPath();
        continue;
      }

      canvas.moveTo(pts.first.x, size.y - pts.first.y);
      for (var i = 1; i < pts.length; i++) {
        final pt = pts[i];
        canvas.lineTo(pt.x, size.y - pt.y);
      }
      canvas.strokePath();
    }
  }
}

void _paintStudyTapes(PdfGraphics canvas, PdfPoint size, NotePage page) {
  for (final tape in page.tapes) {
    if (tape.revealed) {
      continue;
    }
    final pdfBottom = size.y - (tape.y + tape.height);
    canvas
      ..setFillColor(_toPdfColor(tape.colorValue, alphaOverride: 0.94))
      ..drawRect(tape.x, pdfBottom, tape.width, tape.height)
      ..fillPath()
      ..setStrokeColor(const PdfColor(0, 0, 0, 0.2))
      ..setLineWidth(0.75)
      ..drawRect(tape.x, pdfBottom, tape.width, tape.height)
      ..strokePath();
  }
}

void _paintCroppedImage(
  PdfGraphics canvas,
  PdfPoint size,
  PdfImage image,
  PageImage spec,
) {
  final spanX = (spec.cropRight - spec.cropLeft).clamp(
    PageImage.minCropSpan,
    1.0,
  );
  final spanY = (spec.cropBottom - spec.cropTop).clamp(
    PageImage.minCropSpan,
    1.0,
  );
  final totalW = size.x / spanX;
  final totalH = size.y / spanY;
  final offsetX = -spec.cropLeft * totalW;
  final offsetY = -(1.0 - spec.cropBottom) * totalH;

  canvas.saveContext();
  canvas
    ..drawRect(0, 0, size.x, size.y)
    ..clipPath()
    ..drawImage(image, offsetX, offsetY, totalW, totalH);
  canvas.restoreContext();
}
