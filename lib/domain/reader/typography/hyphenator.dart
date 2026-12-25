import 'dart:collection';

import 'package:flutter/services.dart';

/// Unicode soft hyphen (U+00AD). Used as a candidate breakpoint before
/// [materializeVisibleHyphens] locks actual line breaks as [syntheticHyphenMarker].
const String softHyphen = '\u00AD';
const int _softHyphenCodeUnit = 0x00AD;

/// Visible ASCII hyphen + zero-width space break inserted at actual mid-word
/// line breaks so Android/Skia always renders a visible `-` while preserving
/// clean unhyphenated text during offset mapping and copying.
const String syntheticHyphenMarker = '-\u200B';
const int _hyphenCodeUnit = 0x002D;
const int _zwspCodeUnit = 0x200B;

int _syntheticMarkerLengthAt(String text, int index) {
  if (index < 0 || index >= text.length) return 0;
  final code = text.codeUnitAt(index);
  if (code == _softHyphenCodeUnit || code == _zwspCodeUnit) return 1;
  if (code == _hyphenCodeUnit &&
      index + 1 < text.length &&
      text.codeUnitAt(index + 1) == _zwspCodeUnit) {
    return 2;
  }
  return 0;
}

/// Pure-Dart Liang/TeX hyphenation engine compatible with Hunspell/LibreOffice
/// `.dic` pattern files (e.g. `hyph_en_US.dic`).
class Hyphenator {
  Hyphenator._(
    this._root, {
    required this.leftMin,
    required this.rightMin,
  });

  static const String defaultAssetPath = 'assets/hyphen/hyph_en_US.dic';

  final _TrieNode _root;
  final int leftMin;
  final int rightMin;

  final LinkedHashMap<String, String> _paragraphCache =
      LinkedHashMap<String, String>();
  static const int _maxCacheEntries = 1024;

  static Hyphenator? _shared;
  static Future<Hyphenator>? _loading;

  /// Returns the already-loaded shared English hyphenator, if available.
  static Hyphenator? get shared => _shared;

  /// Loads and caches the bundled `hyph_en_US.dic` hyphenator once.
  static Future<Hyphenator> loadBundled({AssetBundle? bundle}) {
    final existing = _shared;
    if (existing != null) return Future<Hyphenator>.value(existing);
    final inflight = _loading;
    if (inflight != null) return inflight;
    final loader = (bundle ?? rootBundle)
        .loadString(defaultAssetPath)
        .then((raw) {
          final instance = Hyphenator.parse(raw);
          _shared = instance;
          return instance;
        })
        .whenComplete(() => _loading = null);
    _loading = loader;
    return loader;
  }

  /// Parses a TeX/Hunspell `.dic` pattern file.
  factory Hyphenator.parse(String content) {
    final root = _TrieNode();
    var leftMin = 2;
    var rightMin = 3;
    var firstLine = true;

    for (final rawLine in content.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      if (firstLine) {
        firstLine = false;
        // First line in Hunspell .dic is the encoding declaration (e.g. UTF-8).
        if (line.toUpperCase() == 'UTF-8' ||
            line.toUpperCase().startsWith('ISO8859')) {
          continue;
        }
      }
      if (line.startsWith('%') || line.startsWith('#')) continue;
      if (line.startsWith('LEFTHYPHENMIN')) {
        leftMin = _parseDirectiveInt(line, leftMin);
        continue;
      }
      if (line.startsWith('RIGHTHYPHENMIN')) {
        rightMin = _parseDirectiveInt(line, rightMin);
        continue;
      }
      if (line.startsWith('COMPOUND') || line.startsWith('NEXTLEVEL')) {
        continue;
      }
      final pattern = line.contains('/') ? line.split('/').first : line;
      if (pattern.isEmpty) continue;
      _insertPattern(root, pattern);
    }

    return Hyphenator._(
      root,
      leftMin: leftMin.clamp(1, 10),
      rightMin: rightMin.clamp(1, 10),
    );
  }

  static int _parseDirectiveInt(String line, int fallback) {
    final parts = line.split(RegExp(r'\s+'));
    if (parts.length < 2) return fallback;
    return int.tryParse(parts[1]) ?? fallback;
  }

  static void _insertPattern(_TrieNode root, String pattern) {
    final letters = <int>[];
    final values = <int>[0];

    for (var i = 0; i < pattern.length; i++) {
      final code = pattern.codeUnitAt(i);
      if (code >= 0x30 && code <= 0x39) {
        values[values.length - 1] = code - 0x30;
      } else {
        letters.add(code);
        values.add(0);
      }
    }
    if (letters.isEmpty) return;

    var node = root;
    for (final code in letters) {
      node = node.children.putIfAbsent(code, _TrieNode.new);
    }
    node.values = Uint8List.fromList(values);
  }

  /// Returns valid hyphenation break indices inside [word] (`1..word.length-1`).
  List<int> hyphenPoints(String word) {
    if (word.length < leftMin + rightMin) return const <int>[];
    if (!_isEligibleAsciiWord(word)) return const <int>[];

    final lower = word.toLowerCase();
    final padded = '.$lower.';
    final len = padded.length;
    final levels = Uint8List(len + 1);

    for (var start = 0; start < len; start++) {
      var node = _root;
      for (var pos = start; pos < len; pos++) {
        final next = node.children[padded.codeUnitAt(pos)];
        if (next == null) break;
        node = next;
        final values = node.values;
        if (values != null) {
          for (var k = 0; k < values.length; k++) {
            final idx = start + k;
            if (values[k] > levels[idx]) {
              levels[idx] = values[k];
            }
          }
        }
      }
    }

    final breaks = <int>[];
    final maxBreak = word.length - rightMin;
    for (var i = leftMin; i <= maxBreak; i++) {
      // `padded` has a leading '.', so word index `i` maps to `levels[i + 1]`.
      if (levels[i + 1].isOdd) {
        breaks.add(i);
      }
    }
    return breaks;
  }

  /// Inserts soft hyphens (`\u00AD`) into one English word.
  String hyphenateWord(String word) {
    final breaks = hyphenPoints(word);
    if (breaks.isEmpty) return word;
    final buffer = StringBuffer();
    var cursor = 0;
    for (final point in breaks) {
      buffer.write(word.substring(cursor, point));
      buffer.write(softHyphen);
      cursor = point;
    }
    buffer.write(word.substring(cursor));
    return buffer.toString();
  }

  /// Inserts soft hyphens into all eligible English words in [text].
  /// Results are cached by exact input string.
  String hyphenateText(String text) {
    if (text.length < leftMin + rightMin) return text;
    final cached = _paragraphCache.remove(text);
    if (cached != null) {
      _paragraphCache[text] = cached;
      return cached;
    }

    final buffer = StringBuffer();
    var cursor = 0;
    final n = text.length;
    while (cursor < n) {
      final code = text.codeUnitAt(cursor);
      if (_isAsciiLetter(code)) {
        var end = cursor + 1;
        while (end < n && _isAsciiLetter(text.codeUnitAt(end))) {
          end++;
        }
        final word = text.substring(cursor, end);
        buffer.write(hyphenateWord(word));
        cursor = end;
      } else {
        buffer.writeCharCode(code);
        cursor++;
      }
    }
    final result = buffer.toString();
    _paragraphCache[text] = result;
    if (_paragraphCache.length > _maxCacheEntries) {
      _paragraphCache.remove(_paragraphCache.keys.first);
    }
    return result;
  }

  static bool _isAsciiLetter(int code) =>
      (code >= 0x41 && code <= 0x5A) || (code >= 0x61 && code <= 0x7A);

  static bool _isEligibleAsciiWord(String word) {
    var hasLower = false;
    for (var i = 0; i < word.length; i++) {
      final code = word.codeUnitAt(i);
      if (code >= 0x61 && code <= 0x7A) {
        hasLower = true;
      } else if (code < 0x41 || code > 0x5A) {
        return false;
      }
    }
    // Skip ALL-CAPS acronyms (e.g. NASA, HTML).
    return hasLower;
  }
}

class _TrieNode {
  final Map<int, _TrieNode> children = <int, _TrieNode>{};
  Uint8List? values;
}

/// Maps an offset in [displayText] (which may contain `\u00AD` soft hyphens
/// or [syntheticHyphenMarker]s) back to the corresponding character offset in the
/// original text.
int displayOffsetToOriginal(String displayText, int displayOffset) {
  final clamped = displayOffset.clamp(0, displayText.length);
  var orig = 0;
  var i = 0;
  while (i < clamped) {
    final skip = _syntheticMarkerLengthAt(displayText, i);
    if (skip > 0) {
      i += skip;
    } else {
      orig++;
      i++;
    }
  }
  return orig;
}

/// Maps an offset in the original text to the corresponding index in
/// [displayText] (which may contain `\u00AD` or [syntheticHyphenMarker]s).
///
/// For range starts, pass [preferAfterSoftHyphen] = `true` so the offset lands
/// on the target character rather than a preceding hyphenation marker.
int originalOffsetToDisplay(
  String displayText,
  int originalOffset, {
  bool preferAfterSoftHyphen = false,
}) {
  var i = 0;
  if (originalOffset <= 0) {
    if (!preferAfterSoftHyphen) return 0;
    while (i < displayText.length) {
      final skip = _syntheticMarkerLengthAt(displayText, i);
      if (skip == 0) break;
      i += skip;
    }
    return i;
  }
  var seen = 0;
  while (i < displayText.length) {
    final skip = _syntheticMarkerLengthAt(displayText, i);
    if (skip > 0) {
      i += skip;
      continue;
    }
    seen++;
    i++;
    if (seen == originalOffset) {
      if (preferAfterSoftHyphen) {
        while (i < displayText.length) {
          final tailSkip = _syntheticMarkerLengthAt(displayText, i);
          if (tailSkip == 0) break;
          i += tailSkip;
        }
      }
      return i;
    }
  }
  return displayText.length;
}

/// True if [displayText] contains a synthetic hyphenation break immediately
/// after [originalOffset] characters of the original text.
bool hasSyntheticHyphenAtOriginalOffset(String displayText, int originalOffset) {
  if (originalOffset <= 0) return false;
  final before = originalOffsetToDisplay(
    displayText,
    originalOffset,
    preferAfterSoftHyphen: false,
  );
  final after = originalOffsetToDisplay(
    displayText,
    originalOffset,
    preferAfterSoftHyphen: true,
  );
  return after > before;
}

/// Extracts the display substring of [displayText] corresponding to the
/// original character range `[origStart, origEnd)`, without dangling soft
/// hyphens at either boundary.
String sliceDisplayByOriginalRange(
  String displayText,
  int origStart,
  int origEnd,
) {
  if (origEnd <= origStart) return '';
  final dStart = originalOffsetToDisplay(
    displayText,
    origStart,
    preferAfterSoftHyphen: true,
  );
  final dEnd = originalOffsetToDisplay(
    displayText,
    origEnd,
    preferAfterSoftHyphen: false,
  );
  if (dEnd <= dStart) return '';
  return displayText.substring(dStart, dEnd);
}
