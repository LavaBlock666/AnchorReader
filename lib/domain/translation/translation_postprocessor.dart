import '../glossary/glossary_term.dart';
import '../glossary/punctuation_normalizer.dart';
import '../glossary/term_type.dart';
import 'inline_format_tags.dart';
import 'model_profile.dart';
import 'sentence_splitter.dart';
import 'translation_result.dart';

final RegExp _unicodeLetterRegex = RegExp(r'\p{L}', unicode: true);

bool _isHanOrAsciiLetter(int rune) {
  if ((rune >= 0x41 && rune <= 0x5A) || (rune >= 0x61 && rune <= 0x7A)) {
    return true;
  }
  if (rune == 0x3007 ||
      (rune >= 0x4E00 && rune <= 0x9FFF) ||
      (rune >= 0x3400 && rune <= 0x4DBF) ||
      (rune >= 0xF900 && rune <= 0xFAFF) ||
      (rune >= 0x20000 && rune <= 0x2EBFF)) {
    return true;
  }
  return false;
}

/// Counts characters in [translated] that are Unicode letters outside both
/// Chinese Han (`\u4E00-\u9FFF`, etc.) and Basic Latin `[A-Za-z]`, excluding
/// characters already present (case-insensitively) in [source].
int countUnexpectedForeignChars(String source, String translated) {
  final plain = stripInlineFormatTags(translated);
  if (!_unicodeLetterRegex.hasMatch(plain)) return 0;
  final sourceLower = source.toLowerCase();
  var count = 0;
  for (final match in _unicodeLetterRegex.allMatches(plain)) {
    final letter = match.group(0)!;
    final rune = letter.runes.first;
    if (_isHanOrAsciiLetter(rune)) continue;
    if (!sourceLower.contains(letter.toLowerCase())) {
      count++;
    }
  }
  return count;
}

/// Returns true if [translated] contains any non-Han, non-ASCII-Latin script
/// letters (e.g. Japanese, Korean, Cyrillic, Arabic, Thai, Greek) that did not
/// appear in [source].
bool hasUnexpectedForeignScript(String source, String translated) =>
    countUnexpectedForeignChars(source, translated) > 0;

/// Backward-compatible alias for [hasUnexpectedForeignScript].
bool hasUnexpectedJapaneseOrKorean(String source, String translated) =>
    hasUnexpectedForeignScript(source, translated);

class TranslationPostprocessor {
  ({String text, List<TermRepair> repairs, List<String> warnings}) apply({
    required String translated,
    required List<GlossaryTerm> matchedTerms,
    required Map<String, List<String>> variantsByTerm,
    bool expectItalicTags = false,
    bool expectBoldTags = false,
    bool invertItalic = false,
    bool invertBold = false,
    bool coupledBoldToItalic = false,
    bool wholeSliceItalic = false,
    bool wholeSliceBold = false,
    QuoteContinuationPosition quotePosition = QuoteContinuationPosition.none,
    String sourceText = '',
    bool stripThinking = false,
  }) {
    final preCleaned = stripThinkingBlocks(
      translated,
      stripUnclosed: stripThinking,
    );
    var text = _clean(preCleaned);
    final repairs = <TermRepair>[];

    final replacements = <({String wrong, String right, String termId})>[];
    for (final term in matchedTerms) {
      if (term.isGuidance) continue;
      for (final rawWrong in variantsByTerm[term.id] ?? const <String>[]) {
        final wrong = expandGlossaryWildcard(rawWrong, term.target);
        if (wrong.isEmpty || wrong == term.target.trim()) {
          continue;
        }
        replacements.add((
          wrong: wrong,
          right: term.target.trim(),
          termId: term.id,
        ));
      }
    }
    replacements.sort((a, b) => b.wrong.length.compareTo(a.wrong.length));

    for (final replacement in replacements) {
      final before = text;
      if (text.contains(replacement.wrong)) {
        text = text.replaceAll(replacement.wrong, replacement.right);
      } else {
        final canonNeedle = canonicalizeWordPunctuation(replacement.wrong);
        final canonText = canonicalizeWordPunctuation(text);
        if (canonText.contains(canonNeedle)) {
          final buf = StringBuffer();
          var cursor = 0;
          while (true) {
            final idx = canonText.indexOf(canonNeedle, cursor);
            if (idx < 0) {
              buf.write(text.substring(cursor));
              break;
            }
            buf.write(text.substring(cursor, idx));
            buf.write(replacement.right);
            cursor = idx + canonNeedle.length;
          }
          text = buf.toString();
        }
      }
      if (text != before) {
        repairs.add(
          TermRepair(
            termId: replacement.termId,
            wrongText: replacement.wrong,
            correctText: replacement.right,
          ),
        );
      }
    }

    final tagCheck = validateAndNormalizeInlineTags(
      translated: text,
      expectItalic: expectItalicTags,
      expectBold: expectBoldTags,
      invertItalic: invertItalic,
      invertBold: invertBold,
      coupledBoldToItalic: coupledBoldToItalic,
      wholeSliceItalic: wholeSliceItalic,
      wholeSliceBold: wholeSliceBold,
      sourceText: sourceText,
    );
    text = _cleanChineseInlineSpacing(tagCheck.text);
    text = _repairTrailingDuplicateAspectParticle(text);

    if (quotePosition != QuoteContinuationPosition.none) {
      text = _stripSpuriousContinuationQuotes(text, quotePosition);
    } else {
      text = _restoreDroppedOuterDialogueQuotes(text, sourceText);
    }

    text = _stripLeakedTermAttributes(text, matchedTerms);

    final plainForCheck = stripInlineFormatTags(text);
    final warnings = <String>[];
    for (final term in matchedTerms) {
      if (term.isGuidance) continue;
      if (term.target.trim().isEmpty) continue;
      if (!plainForCheck.contains(term.target.trim())) {
        warnings.add('可能漏译专名：${term.source} → ${term.target}');
      }
    }

    return (text: text, repairs: repairs, warnings: warnings);
  }

  /// `#21` narrow guardrail: fixes duplicated aspect particles right after
  /// closing inline tags (e.g. `<i>失败了</i>了` -> `<i>失败了</i>`).
  static final RegExp _dupAspectParticleRe = RegExp(
    r'<(i|b)>([^<>]+?)(了|着|过)</\1>\3',
  );

  String _repairTrailingDuplicateAspectParticle(String text) {
    if (!text.contains('</')) return text;
    return text.replaceAllMapped(
      _dupAspectParticleRe,
      (m) => '<${m.group(1)}>${m.group(2)}${m.group(3)}</${m.group(1)}>',
    );
  }

  /// `#6` / `#16` conservative dialogue quote recovery:
  /// - Only fires when the translated output contains ZERO quote/wire markers.
  /// - Case A (whole-sentence): entire source is wrapped in one single pair of
  ///   dialogue quotes (no internal quotes) -> wraps entire output in `“…”`.
  /// - Case B (leading-dialogue + narration): source starts with one complete
  ///   quoted sentence followed by whitespace + uppercase unquoted narration
  ///   (no further quotes anywhere), and output splits cleanly at the first
  ///   Chinese sentence terminator (`。`/`！`/`？`) into 2+ non-empty sentences
  ///   -> wraps the first sentence in `“…”`.
  String _restoreDroppedOuterDialogueQuotes(String text, String sourceText) {
    final trimmedText = text.trim();
    if (trimmedText.isEmpty || sourceText.trim().isEmpty) return text;
    if (RegExp(r'["\u201C\u201D「」『』]').hasMatch(trimmedText)) {
      return text;
    }
    final cleanSrc = stripInlineFormatTags(stripWireInlineMarkers(sourceText))
        .trim();
    if (cleanSrc.length < 3) return text;
    final startsQuote =
        cleanSrc.startsWith('\u201C') || cleanSrc.startsWith('"');
    if (!startsQuote) return text;
    final openChar = cleanSrc[0];
    final closeChar = openChar == '\u201C' ? '\u201D' : '"';
    final endsQuote = cleanSrc.endsWith(closeChar);

    if (endsQuote) {
      final inner = cleanSrc.substring(1, cleanSrc.length - 1);
      if (inner.trim().isEmpty || RegExp(r'["\u201C\u201D]').hasMatch(inner)) {
        return text;
      }
      var body = trimmedText;
      final lastSrcChar = inner.trimRight()[inner.trimRight().length - 1];
      final hasEndPunct = RegExp(r'[。！？…—.!?;；，,]$').hasMatch(body);
      if (!hasEndPunct) {
        body = switch (lastSrcChar) {
          '.' => '$body。',
          '!' => '$body！',
          '?' => '$body？',
          _ => body,
        };
      }
      return '\u201C$body\u201D';
    }

    // Case B: Leading quoted sentence followed by unquoted narration sentence.
    final closeIdx = cleanSrc.indexOf(closeChar, 1);
    if (closeIdx <= 1 || closeIdx + 1 >= cleanSrc.length) return text;
    final srcDialogue = cleanSrc.substring(1, closeIdx);
    final srcAfter = cleanSrc.substring(closeIdx + 1);
    if (RegExp(r'["\u201C\u201D]').hasMatch(srcDialogue) ||
        RegExp(r'["\u201C\u201D]').hasMatch(srcAfter)) {
      return text;
    }
    // Require complete sentence punctuation before close quote AND whitespace
    // followed by uppercase letter (excludes attribution like `“Hi,” he said.`).
    if (!RegExp(r'[.!?…—]$').hasMatch(srcDialogue.trimRight()) ||
        !RegExp(r'^\s+[A-Z]').hasMatch(srcAfter)) {
      return text;
    }
    final firstEnd = RegExp(r'[。！？]').firstMatch(trimmedText);
    if (firstEnd == null) return text;
    final splitAt = firstEnd.end;
    final firstPart = trimmedText.substring(0, splitAt).trim();
    final restPart = trimmedText.substring(splitAt).trim();
    if (firstPart.isEmpty || restPart.isEmpty) return text;
    return '\u201C$firstPart\u201D$restPart';
  }

  static const Set<String> _knownAttrLabels = <String>{
    '备注',
    '性别',
    '物种',
    '种族',
    '非人类',
    '非人',
    '地区',
    '地域',
    '组织类型',
    '身份',
    '阵营',
  };

  /// Removes parenthetical term metadata leaked verbatim from prompt hints,
  /// e.g. `赤杨心（性别：公猫；备注：雷族巫医）` -> `赤杨心`, while keeping normal
  /// literary parentheses untouched.
  String _stripLeakedTermAttributes(
    String text,
    List<GlossaryTerm> matchedTerms,
  ) {
    if (text.isEmpty || (!text.contains('（') && !text.contains('('))) {
      return text;
    }
    final labels = <String>{..._knownAttrLabels};
    for (final term in matchedTerms) {
      for (final attr in term.visibleAttributes) {
        final label = attributeLabelFor(attr.key).trim();
        if (label.isNotEmpty) labels.add(label);
      }
    }

    bool isAttributePayload(String inner) {
      final clean = inner.trim();
      if (clean.isEmpty) return false;
      final parts = clean
          .split(RegExp(r'[；;，,]'))
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList(growable: false);
      if (parts.isEmpty) return false;
      for (final part in parts) {
        final colonIdx = part.indexOf(RegExp(r'[：:]'));
        if (colonIdx <= 0) return false;
        final label = part.substring(0, colonIdx).trim();
        final value = part.substring(colonIdx + 1).trim();
        if (value.isEmpty || !labels.contains(label)) return false;
      }
      return true;
    }

    final parenRe = RegExp(r' *(?:（([^（）\n]{2,140})）|\(([^\(\)\n]{2,140})\))');
    return text.replaceAllMapped(parenRe, (m) {
      final inner = m.group(1) ?? m.group(2) ?? '';
      return isAttributePayload(inner) ? '' : m.group(0)!;
    }).trim();
  }

  /// Removes spurious whitespace around inline format tags and between Chinese
  /// characters/punctuation (e.g. `……保暖。 <i>我</i> <i>怎么</i>`), while
  /// preserving normal spaces inside English phrases and numbers.
  String _cleanChineseInlineSpacing(String text) {
    if (text.isEmpty) return text;
    var out = text.replaceAll(
      RegExp(r'[\u00A0\u2000-\u200A\u202F\u205F\u3000]'),
      ' ',
    );
    // Strip spaces immediately inside `<i> ... </i>` or `<b> ... </b>`.
    out = out.replaceAllMapped(RegExp(r'(<(?:i|b)>) +'), (m) => m.group(1)!);
    out = out.replaceAllMapped(RegExp(r' +(</(?:i|b)>)'), (m) => m.group(1)!);

    // Strip spaces adjacent to inline tags when touching CJK/Chinese punctuation.
    const zhOrPunct =
        r'[\u4E00-\u9FFF\u3400-\u4DBF。！？，、；：（）【】《》“”‘’「」『』…—]';
    out = out.replaceAllMapped(
      RegExp('($zhOrPunct) +(</?[ib]>)'),
      (m) => '${m.group(1)}${m.group(2)}',
    );
    out = out.replaceAllMapped(
      RegExp('(</?[ib]>) +($zhOrPunct)'),
      (m) => '${m.group(1)}${m.group(2)}',
    );

    // Collapse spaces strictly between `</i> <i>` or `</b> <b>` when either
    // adjacent side contains CJK characters (e.g. `<i>我</i> <i>怎么</i>`).
    out = out.replaceAllMapped(
      RegExp(r'([\u4E00-\u9FFF\u3400-\u4DBF。！？，、；：”’》」』])(</(?:i|b)>) +(<(?:i|b)>)'),
      (m) => '${m.group(1)}${m.group(2)}${m.group(3)}',
    );
    out = out.replaceAllMapped(
      RegExp(r'(</(?:i|b)>) +(<(?:i|b)>)([\u4E00-\u9FFF\u3400-\u4DBF“‘《「『])'),
      (m) => '${m.group(1)}${m.group(2)}${m.group(3)}',
    );

    // Collapse stray spaces between Chinese punctuation and Chinese text/quotes/tags.
    out = out.replaceAllMapped(
      RegExp(r'([。！？，、；：]) +([\u4E00-\u9FFF\u3400-\u4DBF“‘「『（《<])'),
      (m) => '${m.group(1)}${m.group(2)}',
    );
    return out;
  }

  static int _countChar(String s, String ch) {
    var count = 0;
    for (var i = 0; i < s.length; i++) {
      if (s[i] == ch) count++;
    }
    return count;
  }

  /// Conservative repair for overlong-quote interior slices when the model
  /// fabricates a balancing quote at the edge of an unclosed slice.
  String _stripSpuriousContinuationQuotes(
    String text,
    QuoteContinuationPosition position,
  ) {
    var out = text.trim();
    if (out.isEmpty) return out;
    final openCurly = _countChar(out, '\u201C');
    final closeCurly = _countChar(out, '\u201D');
    final asciiCount = _countChar(out, '"');

    bool startsWithOpenQuote(String s) =>
        s.startsWith('\u201C') || s.startsWith('"');
    bool endsWithCloseQuote(String s) =>
        s.endsWith('\u201D') || s.endsWith('"');

    // For middleInside with an even balanced wrapper pair of quotes fabricated
    // by the model around the entire slice (e.g. `"..."` or `“...”`), strip both
    // outer quotes together so ASCII parity never leaves a dangling trailing `"`.
    // When multiple separate balanced quote pairs appear inside the slice
    // (e.g. `“甲”和“乙”`), keep them intact instead of stripping the outer ends.
    if (position == QuoteContinuationPosition.middleInside && out.length >= 2) {
      if (out.startsWith('\u201C') &&
          out.endsWith('\u201D') &&
          openCurly == closeCurly) {
        if (openCurly == 1) {
          return out.substring(1, out.length - 1).trim();
        }
        var depth = 1;
        var singleOuter = true;
        for (var i = 1; i < out.length - 1; i++) {
          final code = out.codeUnitAt(i);
          if (code == 0x201C) {
            depth++;
          } else if (code == 0x201D) {
            depth--;
            if (depth <= 0) {
              singleOuter = false;
              break;
            }
          }
        }
        if (singleOuter && depth == 1) {
          return out.substring(1, out.length - 1).trim();
        }
        return out;
      }
      if (out.startsWith('"') && out.endsWith('"') && asciiCount == 2) {
        return out.substring(1, out.length - 1).trim();
      }
    }

    if ((position == QuoteContinuationPosition.middleInside ||
            position == QuoteContinuationPosition.closesOpened) &&
        startsWithOpenQuote(out)) {
      if (out.startsWith('\u201C') && openCurly >= closeCurly) {
        out = out.substring(1).trimLeft();
      } else if (out.startsWith('"') && asciiCount.isEven) {
        // Only strip leading ASCII `"` when no balanced trailing `"` belongs
        // exclusively to an embedded phrase at the end of a closesOpened slice.
        if (position == QuoteContinuationPosition.middleInside ||
            !out.endsWith('"')) {
          out = out.substring(1).trimLeft();
        }
      }
    }

    if ((position == QuoteContinuationPosition.opensUnclosed ||
            position == QuoteContinuationPosition.middleInside) &&
        endsWithCloseQuote(out)) {
      final curOpen = _countChar(out, '\u201C');
      final curClose = _countChar(out, '\u201D');
      final curAscii = _countChar(out, '"');
      if (out.endsWith('\u201D') && curClose >= curOpen) {
        out = out.substring(0, out.length - 1).trimRight();
      } else if (out.endsWith('"') && curAscii.isEven) {
        if (position == QuoteContinuationPosition.middleInside ||
            !out.startsWith('"')) {
          out = out.substring(0, out.length - 1).trimRight();
        }
      }
    }
    return out;
  }

  /// Models occasionally echo the glossary or instruction wrapper. Strip it
  /// before it reaches the reader; the glossary is a control channel only.
  String _clean(String translated) {
    var text = translated.replaceAll('\r\n', '\n').trim();
    text = text
        .replaceAll(RegExp(r'```[a-zA-Z]*\n?'), '')
        .replaceAll('```', '');

    final sourceBlocks = RegExp(
      r'<(?:SOURCE|来源)>([\s\S]*?)</(?:SOURCE|来源)>',
      caseSensitive: false,
    ).allMatches(text).toList();
    if (sourceBlocks.isNotEmpty) {
      text = sourceBlocks.last.group(1)!.trim();
    }

    text = text.replaceAll(
      RegExp(
        r'<(?:GLOSSARY|词汇表)>[\s\S]*?</(?:GLOSSARY|词汇表)>',
        caseSensitive: false,
      ),
      '',
    );
    text = text.replaceAll(
      RegExp(
        r'</?(?:GLOSSARY|SOURCE|词汇表|来源|PASSAGE)>',
        caseSensitive: false,
      ),
      '',
    );

    final kept = <String>[];
    for (final line in text.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) {
        kept.add('');
        continue;
      }
      if (RegExp(
        r'^\[(?:character|location|organization|term|人名|地名|组织|专名)\].*=>',
        caseSensitive: false,
      ).hasMatch(trimmed)) {
        continue;
      }
      if (RegExp(r'^.+\s*=>\s*.+$').hasMatch(trimmed)) {
        continue;
      }
      if (RegExp(
        r'^.+\s+翻译成\s+.+$',
      ).hasMatch(trimmed)) {
        continue;
      }
      if (RegExp(
        r'^(?:背景设定|前文参考|词汇表|术语表|参考下面的翻译|译法建议|参考译法|参考术语|GLOSSARY|SOURCE|PASSAGE|来源|原文|译文|【背景信息】|【翻译要求】|【格式要求】|【翻译任务】|【待翻译文本】)[:：]?$',
        caseSensitive: false,
      ).hasMatch(trimmed)) {
        continue;
      }
      if (RegExp(
        r'^(?:背景设定|前文参考|参考术语|参考下面的翻译|译法建议（仅供参考|参考译法（按语境|【背景信息】|【翻译要求】|【格式要求】|【翻译任务】|【待翻译文本】)[:：]?',
        caseSensitive: false,
      ).hasMatch(trimmed)) {
        continue;
      }
      kept.add(line);
    }
    final cleanedLines = kept.join('\n').trim();
    if (cleanedLines.isNotEmpty) {
      text = cleanedLines;
    }

    final firstBreak = text.indexOf('\n');
    if (firstBreak > 0) {
      final first = text.substring(0, firstBreak).trim();
      if (first.length <= 40 &&
          RegExp(r'^(?:这段|以下|翻译|译文|中文|根据|参考|背景设定|前文参考).*(?:如下|：|:)$')
              .hasMatch(first)) {
        final rest = text.substring(firstBreak + 1).trim();
        if (rest.isNotEmpty) {
          text = rest;
        }
      }
    }
    final withoutInlinePrefix = text.replaceFirst(
      RegExp(r'^(?:这段文字|以下内容).*?如下[:：]\s*|^(?:背景设定|前文参考|参考术语|参考下面的翻译|译文)[:：]\s*'),
      '',
    ).trim();
    if (withoutInlinePrefix.isNotEmpty) {
      text = withoutInlinePrefix;
    }
    text = text.replaceAll(
      RegExp(
        r'\[(?:character|location|organization|term|人名|地名|组织|专名)\][^\n]*=>[^\n]*\n?',
        caseSensitive: false,
      ),
      '',
    );
    return text.trim();
  }
}
