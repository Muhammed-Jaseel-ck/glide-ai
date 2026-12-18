class OcrResult {
  const OcrResult({
    required this.text,
    this.framingHint,
  });

  final String text;
  final String? framingHint;
}
