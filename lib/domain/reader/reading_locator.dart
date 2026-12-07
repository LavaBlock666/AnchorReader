import 'package:material_ui/material_ui.dart';

import '../../features/reader/chapter_paginator.dart';
import 'first_line_indent.dart';
import 'hyphenator.dart';

/// Persisted reading position anchored to chapter, block, character offset,
/// and (optionally) intra-block pixel offset for scroll calibration.
class ReadingLocator {
  const ReadingLocator({
    required this.chapter,
    required this.block,
    this.offset = 0,
    this.pixel = 0,
    this.translation = false,
  });

  final int chapter;
  final int block;

  /// Character offset inside [block] (`0..text.length`).
  final int offset;

  /// Pixel offset inside [block] measured under the active scroll layout.
  final int pixel;
  final bool translation;

  ReadingLocator copyWith({
    int? chapter,
    int? block,
    int? offset,
    int? pixel,
    bool? translation,
  }) {
    return ReadingLocator(
      chapter: chapter ?? this.chapter,
      block: block ?? this.block,
      offset: offset ?? this.offset,
      pixel: pixel ?? this.pixel,
      translation: translation ?? this.translation,
    );
  }

  String encode() => 'arpos:3:$chapter:$block:$offset:$pixel';

  static ReadingLocator? parse(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    if (raw.startsWith('arpos:3:')) {
      final parts = raw.split(':');
      if (parts.length < 6) return null;
      final chapter = int.tryParse(parts[2]);
      final block = int.tryParse(parts[3]);
      final offset = int.tryParse(parts[4]);
      final pixel = int.tryParse(parts[5]);
      if (chapter == null || block == null) return null;
      return ReadingLocator(
        chapter: chapter,
        block: block,
        offset: (offset ?? 0).clamp(0, 1 << 30),
        pixel: (pixel ?? 0).clamp(0, 1 << 30),
      );
    }
    if (raw.startsWith('arpos:2:')) {
      final parts = raw.split(':');
      if (parts.length < 5) return null;
      final chapter = int.tryParse(parts[2]);
      final block = int.tryParse(parts[3]);
      final offset = int.tryParse(parts[4]);
      if (chapter == null || block == null) return null;
      return ReadingLocator(
        chapter: chapter,
        block: block,
        offset: (offset ?? 0).clamp(0, 1 << 30),
      );
    }
    if (raw.startsWith('arpos:1:')) {
      final parts = raw.split(':');
      if (parts.length != 8) return null;
      final chapter = int.tryParse(parts[3]);
      final block = int.tryParse(parts[4]);
      if (chapter == null || block == null) return null;
      return ReadingLocator(
        chapter: chapter,
        block: block,
        offset: (int.tryParse(parts[5]) ?? 0).clamp(0, 1 << 30),
        translation: parts[7] == '1',
      );
    }
    return null;
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ReadingLocator &&
        other.chapter == chapter &&
        other.block == block &&
        other.offset == offset &&
        other.pixel == pixel &&
        other.translation == translation;
  }

  @override
  int get hashCode => Object.hash(chapter, block, offset, pixel, translation);

  @override
  String toString() =>
      'ReadingLocator(chapter: $chapter, block: $block, offset: $offset, '
      'pixel: $pixel, translation: $translation)';
}

class ScrollIntraBlockOffset {
  const ScrollIntraBlockOffset({
    required this.offset,
    required this.pixel,
  });

  final int offset;
  final int pixel;
}

/// Resolves the local page index inside [pages] for [locator] using
/// `block + charOffset` rather than old page numbers.
int pageIndexForLocator(List<ChapterPage> pages, ReadingLocator locator) {
  if (pages.isEmpty) return 0;

  if (locator.translation) {
    for (var i = 0; i < pages.length; i++) {
      if (pages[i]
          .entries
          .any((e) => e.translation && e.index == locator.block)) {
        return i;
      }
    }
  }

  if (locator.offset <= 0) {
    for (var i = 0; i < pages.length; i++) {
      PagedEntry? first;
      for (final entry in pages[i].entries) {
        if (entry.translation) continue;
        first = entry;
        break;
      }
      if (first != null &&
          first.index == locator.block &&
          first.startOffset <= 0) {
        return i;
      }
    }
  }

  int? lastBlockPage;
  for (var i = 0; i < pages.length; i++) {
    for (final entry in pages[i].entries) {
      if (entry.translation || entry.index != locator.block) continue;
      lastBlockPage = i;
      if (entry.text.isEmpty) {
        if (locator.offset <= 0) return i;
        continue;
      }
      final end = entry.startOffset + entry.text.length;
      if (locator.offset >= entry.startOffset && locator.offset < end) {
        return i;
      }
    }
  }
  if (lastBlockPage != null) return lastBlockPage;

  for (var i = 0; i < pages.length; i++) {
    final hasLaterEntry =
        pages[i].entries.any((e) => !e.translation && e.index > locator.block);
    if (pages[i].firstBlock >= locator.block || hasLaterEntry) {
      return i;
    }
  }
  return pages.length - 1;
}

/// Maps how many pixels of a text block have scrolled past the top of the
/// scroll viewport to the first visible line's character offset in [text].
ScrollIntraBlockOffset measureScrollOffset({
  required String text,
  required TextStyle style,
  required double maxWidth,
  required double indentEm,
  required double scrolledPixelsInText,
  String? displayText,
  TextAlign textAlign = TextAlign.start,
}) {
  if (text.isEmpty || maxWidth <= 20 || scrolledPixelsInText <= 0.5) {
    return const ScrollIntraBlockOffset(offset: 0, pixel: 0);
  }
  final rendered = displayText ?? text;
  final indent = firstLineIndentText(indentEm);
  final painter = TextPainter(
    text: TextSpan(text: '$indent$rendered', style: style),
    textAlign: textAlign,
    textDirection: TextDirection.ltr,
    maxLines: null,
  )..layout(maxWidth: maxWidth);
  final metrics = painter.computeLineMetrics();
  if (metrics.isEmpty) {
    return ScrollIntraBlockOffset(
      offset: 0,
      pixel: scrolledPixelsInText.round().clamp(0, 1 << 30),
    );
  }

  var y = 0.0;
  var selectedTop = 0.0;
  var selectedHeight = metrics.first.height;
  var found = false;
  for (final metric in metrics) {
    if (y + metric.height > scrolledPixelsInText) {
      selectedTop = y;
      selectedHeight = metric.height;
      found = true;
      break;
    }
    y += metric.height;
  }
  if (!found) {
    final last = metrics.last;
    selectedTop = (y - last.height).clamp(0.0, y);
    selectedHeight = last.height;
  }

  final position = painter.getPositionForOffset(
    Offset(0, selectedTop + selectedHeight / 2),
  );
  final range = painter.getLineBoundary(position);
  final displayOffset = (range.start - indent.length).clamp(0, rendered.length);
  final charOffset = displayText == null
      ? displayOffset
      : displayOffsetToOriginal(displayText, displayOffset)
          .clamp(0, text.length);
  final clampedPixel = scrolledPixelsInText
      .round()
      .clamp(0, painter.height.ceil().clamp(0, 1 << 30));
  return ScrollIntraBlockOffset(offset: charOffset, pixel: clampedPixel);
}

/// Computes the vertical pixel top offset inside [text] for [charOffset] under
/// the current typography metrics.
double measurePixelForOffset({
  required String text,
  required TextStyle style,
  required double maxWidth,
  required double indentEm,
  required int charOffset,
  String? displayText,
  TextAlign textAlign = TextAlign.start,
}) {
  if (text.isEmpty || maxWidth <= 20 || charOffset <= 0) return 0;
  final rendered = displayText ?? text;
  final indent = firstLineIndentText(indentEm);
  final painter = TextPainter(
    text: TextSpan(text: '$indent$rendered', style: style),
    textAlign: textAlign,
    textDirection: TextDirection.ltr,
    maxLines: null,
  )..layout(maxWidth: maxWidth);
  final metrics = painter.computeLineMetrics();
  if (metrics.isEmpty) return 0;

  final displayCharOffset = displayText == null
      ? charOffset
      : originalOffsetToDisplay(
          displayText,
          charOffset,
          preferAfterSoftHyphen: true,
        );
  final target =
      (displayCharOffset + indent.length).clamp(0, indent.length + rendered.length);
  var y = 0.0;
  for (var i = 0; i < metrics.length; i++) {
    final metric = metrics[i];
    final position = painter.getPositionForOffset(
      Offset(0, y + metric.height / 2),
    );
    final range = painter.getLineBoundary(position);
    if (target < range.end || i == metrics.length - 1) {
      return y;
    }
    y += metric.height;
  }
  return 0;
}

/// Converts a positive pixel offset inside a scrolled list item into the
/// `alignment` value expected by `ScrollablePositionedList`.
double scrollAlignmentForPixel({
  required double blockPixelOffset,
  required double viewportHeight,
}) {
  if (viewportHeight <= 0 || blockPixelOffset <= 0) return 0;
  return -(blockPixelOffset / viewportHeight);
}
