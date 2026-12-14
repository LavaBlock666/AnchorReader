import '../glossary/glossary_term.dart';
import 'inline_format_tags.dart';
import 'translation_result.dart';

class TranslationPostprocessor {
  ({String text, List<TermRepair> repairs, List<String> warnings}) apply({
    required String translated,
    required List<GlossaryTerm> matchedTerms,
    required Map<String, List<String>> variantsByTerm,
    bool expectItalicTags = false,
    bool expectBoldTags = false,
  }) {
    var text = _clean(translated);
    final repairs = <TermRepair>[];

    final replacements = <({String wrong, String right, String termId})>[];
    for (final term in matchedTerms) {
      for (final wrong in variantsByTerm[term.id] ?? const <String>[]) {
        if (wrong.trim().isEmpty || wrong.trim() == term.target.trim()) {
          continue;
        }
        replacements.add((
          wrong: wrong.trim(),
          right: term.target.trim(),
          termId: term.id,
        ));
      }
    }
    replacements.sort((a, b) => b.wrong.length.compareTo(a.wrong.length));

    for (final replacement in replacements) {
      if (!text.contains(replacement.wrong)) continue;
      final before = text;
      text = text.replaceAll(replacement.wrong, replacement.right);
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
    );
    text = tagCheck.text;

    final plainForCheck = stripInlineFormatTags(text);
    final warnings = <String>[];
    for (final term in matchedTerms) {
      if (term.target.trim().isEmpty) continue;
      if (!plainForCheck.contains(term.target.trim())) {
        warnings.add('可能漏译专名：${term.source} → ${term.target}');
      }
    }

    return (text: text, repairs: repairs, warnings: warnings);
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
        r'^(?:背景设定|前文参考|词汇表|术语表|参考下面的翻译|参考术语|GLOSSARY|SOURCE|PASSAGE|来源|原文|译文)[:：]?$',
        caseSensitive: false,
      ).hasMatch(trimmed)) {
        continue;
      }
      if (RegExp(
        r'^(?:背景设定|前文参考|参考术语|参考下面的翻译)[:：]',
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
