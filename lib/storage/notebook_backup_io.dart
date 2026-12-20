import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Writes a `.noteflow.json` backup file under
/// `<documents>/noteflow/exports/<safeFileName>` and returns the saved path.
Future<String?> saveNotebookBackupFile(
  String fileName,
  String jsonContent, {
  Future<Directory> Function()? directoryProvider,
}) async {
  final resolver = directoryProvider ?? getApplicationDocumentsDirectory;
  final baseDir = await resolver();
  final exportsDir = Directory(
    '${baseDir.path}${Platform.pathSeparator}noteflow${Platform.pathSeparator}exports',
  );
  if (!await exportsDir.exists()) {
    await exportsDir.create(recursive: true);
  }
  final safeName = fileName.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
  final finalName = safeName.isEmpty ? 'notebook.noteflow.json' : safeName;
  final file = File('${exportsDir.path}${Platform.pathSeparator}$finalName');
  final tempFile = File('${file.path}.tmp');
  await tempFile.writeAsString(jsonContent, encoding: utf8, flush: true);
  if (Platform.isWindows && await file.exists()) {
    await file.delete();
  }
  await tempFile.rename(file.path);
  return file.path;
}
