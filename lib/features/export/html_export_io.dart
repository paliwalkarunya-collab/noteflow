import 'dart:io';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

const MethodChannel _nativeShareChannel = MethodChannel(
  'com.noteflow/native_share',
);

Future<String?> saveAndShareHtmlBytes(Uint8List bytes, String fileName) async {
  final docsDir = await getApplicationDocumentsDirectory();
  final exportDir = Directory('${docsDir.path}${Platform.pathSeparator}Exports');
  if (!await exportDir.exists()) {
    await exportDir.create(recursive: true);
  }
  final safeName = fileName.replaceAll(RegExp(r'[^A-Za-z0-9._ -]'), '_');
  final outPath = '${exportDir.path}${Platform.pathSeparator}$safeName';
  final file = File(outPath);
  await file.writeAsBytes(bytes, flush: true);

  if (defaultTargetPlatform == TargetPlatform.iOS) {
    try {
      await _nativeShareChannel.invokeMethod<bool>(
        'shareFile',
        <String, dynamic>{
          'path': outPath,
          'mimeType': 'text/html',
        },
      );
    } on MissingPluginException {
      // Safe fallback when native channel isn't mounted (e.g. unit tests).
    }
  }
  return outPath;
}
