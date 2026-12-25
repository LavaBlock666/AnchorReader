import 'dart:math' as math;

/// Computed display size for an inline EPUB image block.
class ReaderImageSize {
  const ReaderImageSize({
    required this.width,
    required this.height,
    required this.stretchedToWidth,
  });

  final double width;
  final double height;
  final bool stretchedToWidth;
}

/// Computes image dimensions matching P1.16 (F1):
/// - Images stretch proportionally to [maxWidth] unless doing so would upscale
///   their intrinsic width by more than [maxUpscaleFactor] (default 2.0).
/// - Oversized heights (or widths when unstretched) scale down proportionally
///   so the image always fits within [maxWidth] x [maxHeight].
ReaderImageSize computeReaderImageSize({
  required int intrinsicWidth,
  required int intrinsicHeight,
  required double maxWidth,
  required double maxHeight,
  double maxUpscaleFactor = 2.0,
}) {
  if (maxWidth <= 0 || maxHeight <= 0) {
    return const ReaderImageSize(
      width: 0,
      height: 0,
      stretchedToWidth: false,
    );
  }
  if (intrinsicWidth <= 0 || intrinsicHeight <= 0) {
    return ReaderImageSize(
      width: maxWidth,
      height: math.min(220.0, maxHeight),
      stretchedToWidth: true,
    );
  }

  final w = intrinsicWidth.toDouble();
  final h = intrinsicHeight.toDouble();
  final widthScale = maxWidth / w;

  if (widthScale > maxUpscaleFactor) {
    var targetW = w;
    var targetH = h;
    if (targetW > maxWidth || targetH > maxHeight) {
      final fit = math.min(maxWidth / targetW, maxHeight / targetH);
      targetW *= fit;
      targetH *= fit;
    }
    return ReaderImageSize(
      width: targetW,
      height: targetH,
      stretchedToWidth: false,
    );
  }

  var targetW = maxWidth;
  var targetH = h * widthScale;
  if (targetH > maxHeight) {
    final fit = maxHeight / targetH;
    targetW *= fit;
    targetH *= fit;
  }
  return ReaderImageSize(
    width: targetW,
    height: targetH,
    stretchedToWidth: true,
  );
}
