import 'dart:ui' as ui;

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';

import '../../../models/page_image.dart';

class ImageOcrUnsupportedException implements Exception {
  const ImageOcrUnsupportedException(this.message);

  final String message;

  @override
  String toString() => message;
}

abstract interface class ImageOcrService {
  Future<String> recognizeText(Uint8List imageBytes);
}

class MethodChannelImageOcrService implements ImageOcrService {
  const MethodChannelImageOcrService({
    this.channel = defaultChannel,
  });

  static const MethodChannel defaultChannel = MethodChannel(
    'com.noteflow/vision_ocr',
  );

  final MethodChannel channel;

  @override
  Future<String> recognizeText(Uint8List imageBytes) async {
    if (kIsWeb) {
      throw const ImageOcrUnsupportedException(
        'Offline Vision OCR runs natively on iPadOS. On Web, paste text directly using the [A] Text tool.',
      );
    }
    if (defaultTargetPlatform != TargetPlatform.iOS) {
      throw const ImageOcrUnsupportedException(
        'Apple Vision OCR is supported on iPadOS / iOS devices.',
      );
    }
    if (imageBytes.isEmpty) {
      return '';
    }
    try {
      final result = await channel.invokeMethod<String>(
        'recognizeText',
        imageBytes,
      );
      return (result ?? '').trim();
    } on MissingPluginException {
      throw const ImageOcrUnsupportedException(
        'Native Vision OCR channel is unavailable in this environment.',
      );
    } on PlatformException catch (e) {
      throw ImageOcrUnsupportedException(
        e.message ?? 'Vision OCR failed to process the image.',
      );
    }
  }
}

class MockImageOcrService implements ImageOcrService {
  MockImageOcrService({this.response = '', this.error});

  final String response;
  final Object? error;
  Uint8List? lastBytes;

  @override
  Future<String> recognizeText(Uint8List imageBytes) async {
    lastBytes = imageBytes;
    if (error != null) {
      throw error!;
    }
    return response;
  }
}

/// Renders the cropped sub-rectangle of [imageBytes] into PNG bytes for OCR
/// when [pageImage] has a non-full normalized crop. Returns [imageBytes]
/// unchanged when uncropped or if image decoding fails.
Future<Uint8List> prepareCroppedImageBytesForOcr(
  Uint8List imageBytes,
  PageImage pageImage,
) async {
  final isFull =
      pageImage.cropLeft <= 0.001 &&
      pageImage.cropTop <= 0.001 &&
      pageImage.cropRight >= 0.999 &&
      pageImage.cropBottom >= 0.999;
  if (isFull) {
    return imageBytes;
  }
  ui.Codec? codec;
  ui.Image? decoded;
  ui.Image? cropped;
  try {
    codec = await ui.instantiateImageCodec(imageBytes);
    final frame = await codec.getNextFrame();
    decoded = frame.image;
    final srcW = decoded.width.toDouble();
    final srcH = decoded.height.toDouble();
    final srcRect = ui.Rect.fromLTRB(
      pageImage.cropLeft * srcW,
      pageImage.cropTop * srcH,
      pageImage.cropRight * srcW,
      pageImage.cropBottom * srcH,
    );
    final dstW = srcRect.width.clamp(1.0, srcW);
    final dstH = srcRect.height.clamp(1.0, srcH);
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawImageRect(
      decoded,
      srcRect,
      ui.Rect.fromLTWH(0, 0, dstW, dstH),
      ui.Paint(),
    );
    final picture = recorder.endRecording();
    cropped = await picture.toImage(dstW.round(), dstH.round());
    picture.dispose();
    final byteData = await cropped.toByteData(format: ui.ImageByteFormat.png);
    return byteData?.buffer.asUint8List() ?? imageBytes;
  } catch (_) {
    return imageBytes;
  } finally {
    cropped?.dispose();
    decoded?.dispose();
    codec?.dispose();
  }
}
