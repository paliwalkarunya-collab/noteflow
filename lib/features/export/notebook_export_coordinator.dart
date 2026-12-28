import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme_tokens.dart';
import '../../core/theme/paper_color_resolver.dart';
import '../../models/models.dart';
import '../../storage/audio_storage.dart';
import '../../storage/image_storage.dart';
import '../../storage/pdf_storage.dart';
import '../editor/export/pdf_export_service.dart';
import 'export_format_sheet.dart';
import 'html_export_service.dart';

/// Signature for injecting a custom format picker in tests if desired.
typedef ExportFormatSelector = Future<NotebookExportFormat?> Function(
  BuildContext context, {
  required Notebook notebook,
  List<int>? pageIndices,
});

/// Prompts the user to pick PDF or Interactive HTML export and exports
/// [notebook] (or the subset [pageIndices]).
///
/// Returns `true` when export completes, `false` when cancelled, and lets
/// [onError] handle exceptions (showing a SnackBar by default).
Future<bool> exportNotebookWithFormatPicker(
  BuildContext context, {
  required Notebook notebook,
  ImageStorage? imageStorage,
  PdfStorage? pdfStorage,
  AudioStorage? audioStorage,
  AppThemeTokens? themeTokens,
  Brightness? brightness,
  List<int>? pageIndices,
  String? titleOverride,
  ExportFormatSelector? formatSelector,
  Future<void> Function(Object error, StackTrace stackTrace)? onError,
}) async {
  final effectiveSelector = formatSelector ?? showExportFormatPicker;
  final chosen = await effectiveSelector(
    context,
    notebook: notebook,
    pageIndices: pageIndices,
  );
  if (chosen == null || !context.mounted) {
    return false;
  }

  final exportTarget = titleOverride == null
      ? notebook
      : notebook.copyWith(title: titleOverride);
  final effectiveBrightness = brightness ??
      (themeTokens != null
          ? brightnessForThemeTokens(themeTokens)
          : Theme.of(context).brightness);

  try {
    final String message;
    switch (chosen) {
      case NotebookExportFormat.pdf:
        final result = await exportNotebookAsPdf(
          exportTarget,
          imageStorage: imageStorage,
          pdfStorage: pdfStorage,
          brightness: effectiveBrightness,
          themeTokens: themeTokens,
          pageIndices: pageIndices,
        );
        message = result.savedPath != null
            ? 'Exported ${result.fileName} (${result.savedPath})'
            : 'Downloaded ${result.fileName}';
      case NotebookExportFormat.html:
        final result = await exportNotebookAsHtml(
          exportTarget,
          imageStorage: imageStorage,
          pdfStorage: pdfStorage,
          audioStorage: audioStorage,
          brightness: effectiveBrightness,
          themeTokens: themeTokens,
          pageIndices: pageIndices,
        );
        final baseMsg = result.savedPath != null
            ? 'Exported ${result.fileName} (${result.savedPath})'
            : 'Downloaded ${result.fileName}';
        message = result.missingAudioCount > 0
            ? '$baseMsg (${result.missingAudioCount} unavailable offline)'
            : baseMsg;
    }

    if (context.mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
    }
    return true;
  } catch (error, stackTrace) {
    if (onError != null) {
      await onError(error, stackTrace);
      return false;
    }
    if (context.mounted) {
      final label = chosen == NotebookExportFormat.pdf ? 'PDF' : 'HTML';
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text('Could not export $label: $error')),
        );
    }
    return false;
  }
}
