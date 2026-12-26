import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../glossary/punctuation_normalizer.dart';

/// 查词弹窗词中点按（以及阅读正文带点缩写整体识别）的可维护规则集。
@immutable
class LookupTokenRules {
  const LookupTokenRules({
    required this.posTags,
    required this.blockedAbbreviations,
    required this.blockedSingleLetters,
    required this.allowedSingleLetters,
  });

  static const defaults = LookupTokenRules(
    posTags: {
      'n',
      'v',
      'vt',
      'vi',
      'adj',
      'adv',
      'prep',
      'conj',
      'pron',
      'num',
      'art',
      'int',
      'interj',
      'aux',
      'abbr',
      'pl',
      'sing',
      'phr',
      'det',
      'part',
      'suff',
      'pref',
      'modal',
      'ad',
      'adl',
    },
    blockedAbbreviations: {
      'i.e.',
      'e.g.',
      'etc.',
      'cf.',
      'vs.',
      'sb.',
      'sth.',
      'esp.',
      'approx.',
      'fig.',
      'no.',
    },
    blockedSingleLetters: {'a'},
    allowedSingleLetters: {'r', 's'},
  );

  final Set<String> posTags;
  final Set<String> blockedAbbreviations;
  final Set<String> blockedSingleLetters;
  final Set<String> allowedSingleLetters;

  int get totalRuleCount =>
      posTags.length +
      blockedAbbreviations.length +
      blockedSingleLetters.length +
      allowedSingleLetters.length;

  factory LookupTokenRules.parseJson(String raw) {
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException catch (e) {
      throw FormatException('JSON 语法错误：${e.message}');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('模板根节点必须是 JSON 对象（{ ... }）。');
    }
    final map = decoded;

    Set<String> readList(
      String field,
      Set<String> fallback, {
      required String Function(String item) normalize,
    }) {
      if (!map.containsKey(field)) return fallback;
      final value = map[field];
      if (value is! List) {
        throw FormatException('字段 "$field" 必须是字符串数组。');
      }
      final out = <String>{};
      for (final item in value) {
        if (item is! String) {
          throw FormatException('字段 "$field" 内存在非字符串元素：$item');
        }
        final normalized = normalize(item);
        if (normalized.isNotEmpty) {
          out.add(normalized);
        }
      }
      return out;
    }

    final posTags = readList(
      'posTags',
      defaults.posTags,
      normalize: _normalizePosTag,
    );
    final blockedAbbreviations = readList(
      'blockedAbbreviations',
      defaults.blockedAbbreviations,
      normalize: _normalizeAbbreviation,
    );
    final blockedSingleLetters = readList(
      'blockedSingleLetters',
      defaults.blockedSingleLetters,
      normalize: _normalizeSingleLetter,
    );
    final allowedSingleLetters = readList(
      'allowedSingleLetters',
      defaults.allowedSingleLetters,
      normalize: _normalizeSingleLetter,
    );

    return LookupTokenRules(
      posTags: posTags,
      blockedAbbreviations: blockedAbbreviations,
      blockedSingleLetters: blockedSingleLetters,
      allowedSingleLetters: allowedSingleLetters,
    );
  }

  static LookupTokenRules tryParseJson(String? raw) {
    if (raw == null || raw.trim().isEmpty) return defaults;
    try {
      return LookupTokenRules.parseJson(raw);
    } on FormatException {
      return defaults;
    }
  }

  String toPrettyJson() {
    List<String> sorted(Set<String> set) => set.toList()..sort();
    const encoder = JsonEncoder.withIndent('  ');
    return '${encoder.convert(<String, Object?>{
      'version': 1,
      'posTags': sorted(posTags),
      'blockedAbbreviations': sorted(blockedAbbreviations),
      'blockedSingleLetters': sorted(blockedSingleLetters),
      'allowedSingleLetters': sorted(allowedSingleLetters),
    })}\n';
  }

  /// 判断英文 token 在词中查词弹窗里是否允许点击。
  /// 优先级：单字母白名单 (如 r/s) > 缩写黑名单 (如 i.e./e.g./etc.) > 词性表 > 单字母黑名单 (如 a)。
  bool isClickableToken(String rawToken) {
    final clean = _cleanEdgePunctuation(rawToken);
    if (clean.isEmpty) return false;
    final bare = clean.endsWith('.') ? clean.substring(0, clean.length - 1) : clean;
    if (bare.isEmpty) return false;

    final rawLower = clean.toLowerCase();
    final bareLower = bare.toLowerCase();

    if (bareLower.length == 1 && allowedSingleLetters.contains(bareLower)) {
      return true;
    }
    if (blockedAbbreviations.contains(rawLower) ||
        blockedAbbreviations.contains('$bareLower.')) {
      return false;
    }
    if (posTags.contains(bareLower)) {
      return false;
    }
    if (bareLower.length == 1 && blockedSingleLetters.contains(bareLower)) {
      return false;
    }
    return _hasAsciiLetter.hasMatch(bare);
  }

  static final RegExp _hasAsciiLetter = RegExp('[A-Za-z]');

  static String _normalizePosTag(String item) {
    var trimmed = item.trim().toLowerCase();
    while (trimmed.endsWith('.')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    return trimmed;
  }

  static String _normalizeAbbreviation(String item) => item.trim().toLowerCase();

  static String _normalizeSingleLetter(String item) {
    var trimmed = item.trim().toLowerCase();
    while (trimmed.endsWith('.')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    if (trimmed.length != 1 || !_hasAsciiLetter.hasMatch(trimmed)) {
      return '';
    }
    return trimmed;
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is LookupTokenRules &&
        setEquals(other.posTags, posTags) &&
        setEquals(other.blockedAbbreviations, blockedAbbreviations) &&
        setEquals(other.blockedSingleLetters, blockedSingleLetters) &&
        setEquals(other.allowedSingleLetters, allowedSingleLetters);
  }

  @override
  int get hashCode => Object.hash(
        Object.hashAllUnordered(posTags),
        Object.hashAllUnordered(blockedAbbreviations),
        Object.hashAllUnordered(blockedSingleLetters),
        Object.hashAllUnordered(allowedSingleLetters),
      );
}

@immutable
class LookupTokenSpan {
  const LookupTokenSpan({
    required this.text,
    required this.clickable,
    required this.lookupText,
  });

  final String text;
  final bool clickable;
  final String lookupText;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is LookupTokenSpan &&
        other.text == text &&
        other.clickable == clickable &&
        other.lookupText == lookupText;
  }

  @override
  int get hashCode => Object.hash(text, clickable, lookupText);
}

final RegExp _dictionaryTokenRegex =
    RegExp(r"(?:[A-Za-z]+\.){2,}|[A-Za-z][A-Za-z'\u2019\-]*\.?");
final RegExp _multiDotRegex = RegExp(r'^(?:[A-Za-z]+\.){2,}$');
final RegExp _multiDotBodyRegex = RegExp(r'(?:[A-Za-z]+\.){2,}');
final RegExp _asciiWordCharRegex = RegExp(r"[A-Za-z'\u2019\-]");
final RegExp _asciiLetterRegex = RegExp('[A-Za-z]');

String _cleanEdgePunctuation(String token) {
  var start = 0;
  var end = token.length;
  while (start < end &&
      (token[start] == "'" ||
          token[start] == '\u2019' ||
          token[start] == '\u2018' ||
          token[start] == '-')) {
    start++;
  }
  while (end > start &&
      (token[end - 1] == "'" ||
          token[end - 1] == '\u2019' ||
          token[end - 1] == '\u2018' ||
          token[end - 1] == '-')) {
    end--;
  }
  return token.substring(start, end);
}

/// 清理点击或框选查词的原始文本：剥离首尾标点符号与不可见字符、折叠空白，
/// 同时保留多点缩写（如 `i.e.`、`e.g.`）。若结果不含有效内容返回空串。
String sanitizeLookupText(String raw, LookupTokenRules rules) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return '';
  if (_multiDotRegex.hasMatch(trimmed)) {
    return trimmed;
  }
  return stripEdgePunctuationAndCollapseSpaces(trimmed);
}

/// 将词典释义文本拆分为“不可点击片段”和“可点查词片段”。
/// 会优先整体识别 `i.e.` / `e.g.` 等带点缩写，并对普通句尾词剥离结尾句号。
List<LookupTokenSpan> tokenizeDictionaryText(
  String text,
  LookupTokenRules rules,
) {
  if (text.isEmpty) return const [];
  final spans = <LookupTokenSpan>[];
  var cursor = 0;

  for (final match in _dictionaryTokenRegex.allMatches(text)) {
    if (match.start > cursor) {
      spans.add(
        LookupTokenSpan(
          text: text.substring(cursor, match.start),
          clickable: false,
          lookupText: '',
        ),
      );
    }

    final token = match.group(0)!;
    final hasSingleTrailingDot =
        token.endsWith('.') && !_multiDotRegex.hasMatch(token);
    if (!hasSingleTrailingDot) {
      final clickable = rules.isClickableToken(token);
      final lookupWord = _cleanEdgePunctuation(token);
      spans.add(
        LookupTokenSpan(
          text: token,
          clickable: clickable && lookupWord.isNotEmpty,
          lookupText: clickable ? lookupWord : '',
        ),
      );
    } else {
      final clickable = rules.isClickableToken(token);
      if (!clickable) {
        spans.add(
          LookupTokenSpan(
            text: token,
            clickable: false,
            lookupText: '',
          ),
        );
      } else {
        final bare = token.substring(0, token.length - 1);
        final lookupWord = _cleanEdgePunctuation(bare);
        if (lookupWord.isNotEmpty) {
          spans.add(
            LookupTokenSpan(
              text: bare,
              clickable: true,
              lookupText: lookupWord,
            ),
          );
          spans.add(
            const LookupTokenSpan(
              text: '.',
              clickable: false,
              lookupText: '',
            ),
          );
        } else {
          spans.add(
            LookupTokenSpan(
              text: token,
              clickable: false,
              lookupText: '',
            ),
          );
        }
      }
    }

    cursor = match.end;
  }

  if (cursor < text.length) {
    spans.add(
      LookupTokenSpan(
        text: text.substring(cursor),
        clickable: false,
        lookupText: '',
      ),
    );
  }
  return spans;
}

/// 阅读正文点按取词范围：保留普通英文词（含 `a` / `I` / `r` / `s` 及弯撇号词如 `O’Brien`）可查，
/// 同时整体识别 `i.e.` / `e.g.` 等多点缩写，避免被拆成单个字母。
/// 当 [allowPreviousFallback] 为 false 时，直接点中标点符号或空白将直接忽略返回 null。
/// 当 [stripTrailingPossessive] 为 true 时，自动剥离词尾英文所有格 `'s` / `’s`（如 `Frostpaw’s` -> `Frostpaw`）。
({int start, int end})? findBodyWordRangeAtOffset(
  String text,
  int offset,
  LookupTokenRules rules, {
  bool allowPreviousFallback = true,
  bool stripTrailingPossessive = true,
}) {
  if (text.isEmpty) return null;
  var index = offset.clamp(0, text.length - 1);

  for (final match in _multiDotBodyRegex.allMatches(text)) {
    if (index >= match.start && index < match.end) {
      return (start: match.start, end: match.end);
    }
  }

  bool isWordChar(int i) => _asciiWordCharRegex.hasMatch(text[i]);

  if (!isWordChar(index)) {
    if (allowPreviousFallback && index > 0 && isWordChar(index - 1)) {
      index--;
    } else {
      return null;
    }
  }
  var start = index;
  var end = index + 1;
  while (start > 0 && isWordChar(start - 1)) {
    start--;
  }
  while (end < text.length && isWordChar(end)) {
    end++;
  }
  while (start < end && !_asciiLetterRegex.hasMatch(text[start])) {
    start++;
  }
  while (end > start && !_asciiLetterRegex.hasMatch(text[end - 1])) {
    end--;
  }
  // 单击查词自动剥离词尾英文所有格 `'s` / `’s`，保持词根查词体验（如 `Frostpaw’s` -> `Frostpaw`）。
  if (stripTrailingPossessive &&
      end - start >= 3 &&
      (text[end - 2] == "'" || text[end - 2] == '\u2019') &&
      (text[end - 1] == 's' || text[end - 1] == 'S')) {
    end -= 2;
    while (end > start && !_asciiLetterRegex.hasMatch(text[end - 1])) {
      end--;
    }
  }
  if (start >= end) return null;
  return (start: start, end: end);
}

const String _singlePosAbbrPattern =
    r'(?:link-v\.|v\.aux\.|v\.t\.|v\.i\.|interj\.|modal\.|prep\.|conj\.|pron\.|abbr\.|pref\.|suff\.|comb\.|adj\.|adv\.|art\.|num\.|aux\.|det\.|int\.|phr\.|pl\.|vt\.|vi\.|ad\.|n\.|v\.|a\.|s\.|r\.)';

final RegExp _leadingBracketPosRegex = RegExp(r'^\[[^\[\]\n]{1,12}\]');
final RegExp _leadingAbbrPosRegex = RegExp(
  '^$_singlePosAbbrPattern(?:\\s*[&/]\\s*$_singlePosAbbrPattern)*(?=\$|\\s|[^\\x00-\\x7F])',
  caseSensitive: false,
);

/// Splits a leading dictionary part-of-speech or bracketed domain tag (such as
/// `n.`, `vt.& vi.`, `adj.`, `r.`, `[计]`) from the remainder of [line].
///
/// Always preserves UTF-16 offsets strictly (`posTag + rest == line`).
({String posTag, String rest})? splitLeadingDictionaryPosTag(String line) {
  if (line.isEmpty) return null;
  final bracket = _leadingBracketPosRegex.firstMatch(line);
  if (bracket != null) {
    final tag = bracket.group(0)!;
    return (posTag: tag, rest: line.substring(tag.length));
  }
  final abbr = _leadingAbbrPosRegex.firstMatch(line);
  if (abbr != null) {
    final tag = abbr.group(0)!;
    return (posTag: tag, rest: line.substring(tag.length));
  }
  return null;
}
