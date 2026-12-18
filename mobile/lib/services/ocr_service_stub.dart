import 'dart:typed_data';

import 'ocr_result.dart';

/// Web/non-IO stub: returns null so the caller falls back to `/vision`.
Future<OcrResult?> recognizeTextOffline(
  String? imagePath,
  Uint8List imageBytes,
) async {
  return null;
}
