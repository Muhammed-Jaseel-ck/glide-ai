import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import 'ocr_result.dart';

Future<({int width, int height})?> _decodeImageDimensions(
  Uint8List imageBytes,
) async {
  if (imageBytes.isEmpty) return null;
  ui.Codec? codec;
  ui.FrameInfo? frame;
  try {
    codec = await ui.instantiateImageCodec(imageBytes);
    frame = await codec.getNextFrame();
    return (width: frame.image.width, height: frame.image.height);
  } catch (_) {
    return null;
  } finally {
    frame?.image.dispose();
    codec?.dispose();
  }
}

String? _detectFramingHint(
  List<TextBlock> blocks,
  int imageWidth,
  int imageHeight,
) {
  if (blocks.isEmpty || imageWidth <= 0 || imageHeight <= 0) {
    return null;
  }

  final double marginX = imageWidth * 0.03;
  final double marginY = imageHeight * 0.03;

  var nearLeft = false;
  var nearRight = false;
  var nearTop = false;
  var nearBottom = false;

  for (final TextBlock block in blocks) {
    final rect = block.boundingBox;
    if (rect.left <= marginX) nearLeft = true;
    if (rect.right >= imageWidth - marginX) nearRight = true;
    if (rect.top <= marginY) nearTop = true;
    if (rect.bottom >= imageHeight - marginY) nearBottom = true;
  }

  final List<String> edges = <String>[
    if (nearLeft) 'left',
    if (nearRight) 'right',
    if (nearTop) 'top',
    if (nearBottom) 'bottom',
  ];

  if (edges.isEmpty) return null;
  if (edges.length > 1) {
    return 'Text looks close to the edges. Pull the camera back slightly for a cleaner read next time.';
  }

  switch (edges.first) {
    case 'right':
      return 'Text looks close to the right edge. Shift slightly right for a cleaner read next time.';
    case 'left':
      return 'Text looks close to the left edge. Shift slightly left for a cleaner read next time.';
    case 'top':
      return 'Text looks close to the top edge. Tilt slightly up for a cleaner read next time.';
    case 'bottom':
      return 'Text looks close to the bottom edge. Tilt slightly down for a cleaner read next time.';
    default:
      return null;
  }
}

/// Runs on-device ML Kit text recognition on mobile platforms with `dart:io`.
Future<OcrResult?> recognizeTextOffline(
  String? imagePath,
  Uint8List imageBytes,
) async {
  if (imagePath == null || imagePath.isEmpty) {
    return null;
  }

  final textRecognizer = TextRecognizer(script: TextRecognitionScript.latin);
  try {
    final inputImage = InputImage.fromFilePath(imagePath);
    final RecognizedText recognized = await textRecognizer.processImage(inputImage);
    final String extracted = recognized.text.trim();
    if (extracted.isEmpty) {
      return const OcrResult(text: '');
    }

    final dimensions = await _decodeImageDimensions(imageBytes);
    final String? framingHint = dimensions == null
        ? null
        : _detectFramingHint(
            recognized.blocks,
            dimensions.width,
            dimensions.height,
          );

    return OcrResult(text: extracted, framingHint: framingHint);
  } finally {
    await textRecognizer.close();
  }
}
