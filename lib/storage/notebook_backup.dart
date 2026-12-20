import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:uuid/uuid.dart';

import '../models/models.dart';
import '../state/noteflow_controller.dart';
import 'notebook_backup_platform.dart';
import 'pdf_storage.dart';

const String kNotebookBackupFormat = 'noteflow-notebook-backup';
const int kNotebookBackupVersion = 1;
const String kNotebookBackupExtension = '.noteflow.json';

class NotebookBackupException implements Exception {
  const NotebookBackupException(this.message);

  final String message;

  @override
  String toString() => message;
}

class PickedBackupFile {
  const PickedBackupFile({
    required this.name,
    required this.bytes,
  });

  final String name;
  final Uint8List bytes;
}

class ParsedNotebookBackup {
  ParsedNotebookBackup({
    required this.version,
    required this.exportedAt,
    required this.notebook,
    Map<String, Uint8List> pdfBytes = const <String, Uint8List>{},
  }) : pdfBytes = Map<String, Uint8List>.unmodifiable(pdfBytes);

  final int version;
  final DateTime? exportedAt;
  final Notebook notebook;
  final Map<String, Uint8List> pdfBytes;
}

class NotebookBackupExportResult {
  const NotebookBackupExportResult({
    required this.fileName,
    required this.savedPath,
  });

  final String fileName;

  /// Destination file path on IO platforms, or `null` when triggered as a
  /// browser download on Web.
  final String? savedPath;
}

typedef BackupFileWriter = Future<String?> Function(
  String fileName,
  String jsonContent,
);
typedef BackupFilePicker = Future<PickedBackupFile?> Function();

/// Produces a cross-platform safe `.noteflow.json` filename from a notebook
/// title.
String sanitizeBackupFileName(String title) {
  final trimmed = title.trim();
  final slug = trimmed
      .replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '-')
      .replaceAll(RegExp(r'-+'), '-')
      .replaceAll(RegExp(r'^[-._]+|[-._]+$'), '')
      .toLowerCase();
  final base = slug.isEmpty ? 'notebook' : slug;
  return '$base$kNotebookBackupExtension';
}

/// Encodes a [Notebook] and any optional bundled PDF bytes into a versioned
/// `.noteflow.json` envelope string.
String encodeNotebookBackup(
  Notebook notebook, {
  Map<String, Uint8List> pdfBytes = const <String, Uint8List>{},
  DateTime? exportedAt,
}) {
  final encodedPdfs = <String, String>{};
  for (final entry in pdfBytes.entries) {
    if (entry.value.isNotEmpty) {
      encodedPdfs[entry.key] = base64Encode(entry.value);
    }
  }
  final envelope = <String, dynamic>{
    'format': kNotebookBackupFormat,
    'version': kNotebookBackupVersion,
    'exportedAt': (exportedAt ?? DateTime.now()).toUtc().toIso8601String(),
    'notebook': notebook.toJson(),
    if (encodedPdfs.isNotEmpty) 'pdfs': encodedPdfs,
  };
  return jsonEncode(envelope);
}

/// Strictly validates and decodes a `.noteflow.json` string.
/// Throws [NotebookBackupException] on corrupt, unsupported, or non-NoteFlow
/// payloads.
ParsedNotebookBackup decodeNotebookBackup(String rawJson) {
  final Object? decoded;
  try {
    decoded = jsonDecode(rawJson);
  } on FormatException {
    throw const NotebookBackupException(
      'This file is not valid JSON and cannot be imported.',
    );
  }

  if (decoded is! Map<String, dynamic>) {
    throw const NotebookBackupException(
      'Invalid backup format: expected a JSON object.',
    );
  }

  final format = decoded['format'];
  if (format != kNotebookBackupFormat) {
    throw const NotebookBackupException(
      'This file is not a NoteFlow notebook backup.',
    );
  }

  final version = decoded['version'];
  if (version is! int || version != kNotebookBackupVersion) {
    throw NotebookBackupException(
      'Unsupported backup version: $version.',
    );
  }

  DateTime? exportedAt;
  final rawExportedAt = decoded['exportedAt'];
  if (rawExportedAt != null) {
    if (rawExportedAt is! String) {
      throw const NotebookBackupException(
        'Invalid backup metadata: exportedAt must be an ISO-8601 string.',
      );
    }
    exportedAt = DateTime.tryParse(rawExportedAt);
    if (exportedAt == null) {
      throw const NotebookBackupException(
        'Invalid backup metadata: exportedAt is not a valid timestamp.',
      );
    }
  }

  final rawNotebook = decoded['notebook'];
  if (rawNotebook is! Map<String, dynamic>) {
    throw const NotebookBackupException(
      'Invalid backup format: missing notebook payload.',
    );
  }

  if (rawNotebook['id'] is! String ||
      (rawNotebook['id'] as String).trim().isEmpty ||
      rawNotebook['title'] is! String ||
      rawNotebook['coverColorValue'] is! num ||
      rawNotebook['createdAt'] is! String ||
      rawNotebook['updatedAt'] is! String) {
    throw const NotebookBackupException(
      'Invalid backup format: notebook is missing required fields.',
    );
  }

  final Notebook notebook;
  try {
    notebook = Notebook.fromJson(rawNotebook);
  } on Object catch (error) {
    throw NotebookBackupException(
      'Could not read notebook data from backup: $error',
    );
  }

  final pdfBytes = <String, Uint8List>{};
  final rawPdfs = decoded['pdfs'];
  if (rawPdfs != null) {
    if (rawPdfs is! Map<String, dynamic>) {
      throw const NotebookBackupException(
        'Invalid backup format: pdfs must be a map of document IDs to base64 strings.',
      );
    }
    for (final entry in rawPdfs.entries) {
      final rawValue = entry.value;
      if (rawValue is! String) {
        throw NotebookBackupException(
          'Invalid backup format: PDF "${entry.key}" is not base64 text.',
        );
      }
      try {
        pdfBytes[entry.key] = base64Decode(rawValue);
      } on FormatException {
        throw NotebookBackupException(
          'Invalid backup format: PDF "${entry.key}" contains corrupt base64 data.',
        );
      }
    }
  }

  return ParsedNotebookBackup(
    version: version,
    exportedAt: exportedAt,
    notebook: notebook,
    pdfBytes: pdfBytes,
  );
}

/// Resolves notebook, page, and PDF document ID collisions so importing a
/// backup never silently overwrites existing library data.
({Notebook notebook, Map<String, Uint8List> pdfBytes}) prepareNotebookForImport(
  ParsedNotebookBackup parsed, {
  required Set<String> existingNotebookIds,
  required Set<String> existingPageIds,
  required Set<String> existingPdfIds,
  Set<String>? existingFolderIds,
  Uuid? uuid,
}) {
  final generator = uuid ?? const Uuid();
  final source = parsed.notebook;

  final notebookId = existingNotebookIds.contains(source.id)
      ? generator.v4()
      : source.id;

  final pdfIdRemap = <String, String>{};
  final usedPdfIds = <String>{...existingPdfIds};

  String mapPdfId(String originalId) {
    final mapped = pdfIdRemap[originalId];
    if (mapped != null) {
      return mapped;
    }
    var nextId = originalId;
    while (usedPdfIds.contains(nextId)) {
      nextId = generator.v4();
    }
    usedPdfIds.add(nextId);
    pdfIdRemap[originalId] = nextId;
    return nextId;
  }

  final usedPageIds = <String>{...existingPageIds};
  final remappedPages = <NotePage>[];
  for (var i = 0; i < source.pages.length; i++) {
    final page = source.pages[i];
    var nextPageId = page.id;
    while (usedPageIds.contains(nextPageId)) {
      nextPageId = generator.v4();
    }
    usedPageIds.add(nextPageId);

    final nextPdfId = page.pdfDocumentId == null
        ? null
        : mapPdfId(page.pdfDocumentId!);

    remappedPages.add(
      page.copyWith(
        id: nextPageId,
        index: i,
        pdfDocumentId: nextPdfId,
      ),
    );
  }

  final remappedPdfBytes = <String, Uint8List>{};
  for (final entry in parsed.pdfBytes.entries) {
    final targetId = pdfIdRemap[entry.key] ?? mapPdfId(entry.key);
    remappedPdfBytes[targetId] = entry.value;
  }

  final clearFolder = existingFolderIds != null &&
      source.folderId != null &&
      !existingFolderIds.contains(source.folderId);

  final safeTitle = source.title.trim().isEmpty
      ? 'Imported Notebook'
      : source.title.trim();

  final importedNotebook = source.copyWith(
    id: notebookId,
    title: safeTitle,
    clearFolderId: clearFolder,
    pages: remappedPages,
  );

  return (notebook: importedNotebook, pdfBytes: remappedPdfBytes);
}

/// Collects any PDFs referenced by [notebook], encodes the backup envelope, and
/// saves/downloads it via the platform backup writer.
Future<NotebookBackupExportResult> exportNotebookBackup(
  Notebook notebook, {
  required PdfStorage pdfStorage,
  BackupFileWriter? fileWriter,
  DateTime? exportedAt,
}) async {
  final pdfIds = notebook.pages
      .map((NotePage page) => page.pdfDocumentId)
      .whereType<String>()
      .toSet();
  final bundledPdfs = <String, Uint8List>{};
  for (final pdfId in pdfIds) {
    final bytes = await pdfStorage.loadPdfBytes(pdfId);
    if (bytes != null && bytes.isNotEmpty) {
      bundledPdfs[pdfId] = bytes;
    }
  }

  final fileName = sanitizeBackupFileName(notebook.title);
  final jsonContent = encodeNotebookBackup(
    notebook,
    pdfBytes: bundledPdfs,
    exportedAt: exportedAt,
  );
  final writer = fileWriter ?? saveNotebookBackupFile;
  final savedPath = await writer(fileName, jsonContent);
  return NotebookBackupExportResult(
    fileName: fileName,
    savedPath: savedPath,
  );
}

/// Validates raw backup bytes, persists any bundled PDF bytes, and inserts the
/// notebook into [controller] without mutating state if validation fails.
Future<Notebook> importNotebookBackupFromBytes(
  Uint8List bytes, {
  required NoteflowController controller,
  PdfStorage? pdfStorage,
  Uuid? uuid,
}) async {
  if (bytes.isEmpty) {
    throw const NotebookBackupException('The selected backup file is empty.');
  }
  final String rawJson;
  try {
    rawJson = utf8.decode(bytes);
  } on FormatException {
    throw const NotebookBackupException(
      'The selected file is not valid UTF-8 text.',
    );
  }

  final parsed = decodeNotebookBackup(rawJson);

  final existingNotebookIds = <String>{
    for (final nb in controller.notebooks) nb.id,
  };
  final existingPageIds = <String>{
    for (final nb in controller.notebooks)
      for (final page in nb.pages) page.id,
  };
  final existingPdfIds = <String>{
    for (final nb in controller.notebooks)
      for (final page in nb.pages)
        if (page.pdfDocumentId != null) page.pdfDocumentId!,
  };
  final existingFolderIds = <String>{
    for (final folder in controller.folders) folder.id,
  };

  final prepared = prepareNotebookForImport(
    parsed,
    existingNotebookIds: existingNotebookIds,
    existingPageIds: existingPageIds,
    existingPdfIds: existingPdfIds,
    existingFolderIds: existingFolderIds,
    uuid: uuid,
  );

  final storage = pdfStorage ?? controller.pdfStorage;
  for (final entry in prepared.pdfBytes.entries) {
    await storage.savePdfBytes(entry.key, entry.value);
  }

  controller.importNotebook(prepared.notebook);
  return prepared.notebook;
}

Future<PickedBackupFile?> _defaultPickBackupFile() async {
  final picked = await FilePicker.pickFile(
    dialogTitle: 'Import NoteFlow Backup',
    type: FileType.custom,
    allowedExtensions: const <String>['json'],
  );
  if (picked == null) {
    return null;
  }
  final bytes = await picked.readAsBytes();
  return PickedBackupFile(name: picked.name, bytes: bytes);
}

/// Opens the platform file picker for a `.noteflow.json` backup and imports it
/// into [controller]. Returns `null` if the user cancels.
Future<Notebook?> pickAndImportNotebookBackup({
  required NoteflowController controller,
  BackupFilePicker? filePicker,
  Uuid? uuid,
}) async {
  final picker = filePicker ?? _defaultPickBackupFile;
  final picked = await picker();
  if (picked == null) {
    return null;
  }
  return importNotebookBackupFromBytes(
    picked.bytes,
    controller: controller,
    uuid: uuid,
  );
}
