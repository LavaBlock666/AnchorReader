import 'dart:collection';

import 'package:material_ui/material_ui.dart';

import 'hyphenator.dart';

final LinkedHashMap<String, String> _forcedHyphenCache =
    LinkedHashMap<String, String>();
const int _maxForcedHyphenCache = 1024;

bool _isWordOrSoftHyphenCode(int code) =>
    (code >= 0x41 && code <= 0x5A) ||
    (code >= 0x61 && code <= 0x7A) ||
    code == 0x00AD;

bool _exceedsWidth(String text, TextStyle style, double maxWidth) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
    maxLines: 1,
  );
  try {
    painter.layout();
    return painter.width > maxWidth - 0.5;
  } finally {
    painter.dispose();
  }
}

String _insertBetweenEveryChar(String text) {
  if (text.length < 2) return text;
  final buf = StringBuffer();
  for (var i = 0; i < text.length; i++) {
    if (i > 0) buf.write(softHyphen);
    buf.writeCharCode(text.codeUnitAt(i));
  }
  return buf.toString();
}

String _hyphenateOverflowingRun(
  String run,
  TextStyle style,
  double maxWidth,
  Hyphenator? hyphenator,
) {
  if (!_exceedsWidth(run, style, maxWidth)) return run;

  // Step 1: If auto-hyphenation wasn't already applied, try dictionary syllable
  // points first (including ALL-CAPS via lowercase lookup) so forced breaks
  // prefer natural boundaries when those pieces fit within maxWidth.
  if (!run.contains(softHyphen) && hyphenator != null) {
    final points = hyphenator.hyphenPoints(run.toLowerCase());
    if (points.isNotEmpty) {
      final pieces = <String>[];
      var cursor = 0;
      for (final pt in points) {
        if (pt > cursor && pt < run.length) {
          pieces.add(run.substring(cursor, pt));
          cursor = pt;
        }
      }
      pieces.add(run.substring(cursor));
      final out = StringBuffer();
      for (var i = 0; i < pieces.length; i++) {
        if (i > 0) out.write(softHyphen);
        final piece = pieces[i];
        out.write(
          _exceedsWidth(piece, style, maxWidth)
              ? _insertBetweenEveryChar(piece)
              : piece,
        );
      }
      return out.toString();
    }
  }

  // Step 2: If soft hyphens already exist (from automatic hyphenation), keep
  // valid syllable segments that fit and only subdivide pieces that still
  // overflow maxWidth.
  if (run.contains(softHyphen)) {
    final parts = run.split(softHyphen);
    final out = StringBuffer();
    for (var i = 0; i < parts.length; i++) {
      if (i > 0) out.write(softHyphen);
      final part = parts[i];
      if (part.length >= 2 && _exceedsWidth(part, style, maxWidth)) {
        out.write(_insertBetweenEveryChar(part));
      } else {
        out.write(part);
      }
    }
    return out.toString();
  }

  // Step 3: Last-resort mid-word forced break: allow Flutter to break at any
  // character boundary and render `-` right where the line overflows.
  return _insertBetweenEveryChar(run);
}

/// Inserts [softHyphen] (`\u00AD`) into words that exceed [maxWidth] under
/// [style], so even when automatic hyphenation is disabled any forced wrap
/// displays a trailing hyphen `-` instead of breaking silently mid-word.
///
/// Words that already fit within [maxWidth] are left untouched.
String insertForcedWordHyphens(
  String text, {
  required TextStyle style,
  required double maxWidth,
  Hyphenator? hyphenator,
}) {
  if (text.length < 2 || !maxWidth.isFinite || maxWidth <= 20) return text;
  final fontSize = style.fontSize ?? 18.0;
  final letterSpacing = (style.letterSpacing ?? 0.0).clamp(0.0, 20.0);
  // Conservative maximum char advance heuristic to skip TextPainter for short words.
  final minCandidateChars = (maxWidth / (fontSize * 1.15 + letterSpacing)).floor();

  final cacheKey = Object.hash(
    text,
    maxWidth.round(),
    fontSize,
    style.fontWeight,
    style.fontStyle,
    style.fontFamily,
    letterSpacing,
    hyphenator != null,
  ).toString();
  final cached = _forcedHyphenCache.remove(cacheKey);
  if (cached != null) {
    _forcedHyphenCache[cacheKey] = cached;
    return cached;
  }

  StringBuffer? out;
  var cursor = 0;
  final n = text.length;
  while (cursor < n) {
    final code = text.codeUnitAt(cursor);
    if (_isWordOrSoftHyphenCode(code)) {
      var end = cursor + 1;
      while (end < n && _isWordOrSoftHyphenCode(text.codeUnitAt(end))) {
        end++;
      }
      final run = text.substring(cursor, end);
      if (run.length >= 2 && run.length >= minCandidateChars) {
        final hyphenated = _hyphenateOverflowingRun(
          run,
          style,
          maxWidth,
          hyphenator,
        );
        if (hyphenated != run) {
          out ??= StringBuffer(text.substring(0, cursor));
          out.write(hyphenated);
          cursor = end;
          continue;
        }
      }
      out?.write(run);
      cursor = end;
    } else {
      out?.writeCharCode(code);
      cursor++;
    }
  }

  final result = out == null ? text : out.toString();
  _forcedHyphenCache[cacheKey] = result;
  if (_forcedHyphenCache.length > _maxForcedHyphenCache) {
    _forcedHyphenCache.remove(_forcedHyphenCache.keys.first);
  }
  return result;
}
