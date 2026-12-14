import 'dart:convert';

import 'package:characters/characters.dart';

import '../glossary/term_matcher.dart';
import '../glossary/term_type.dart';
import 'prompt_budget.dart';
import 'translation_style.dart';

class PromptBuildResult {
  const PromptBuildResult({
    required this.system,
    required this.user,
    required this.report,
    required this.matches,
    required this.fingerprint,
  });

  final String system;
  final String user;
  final PromptBudgetReport report;
  final List<TermMatch> matches;
  final String fingerprint;
}

/// Hy-MT3 prompt template, following the official terminology example:
/// https://huggingface.co/tencent/Hy-MT3-1.8B-GGUF
///
/// Hy-MT3 has no default system prompt, so everything is sent as one user
/// message. No few-shot translation examples are used; only matched glossary
/// entries are included, under the hard caps in [PromptBudget].
class PromptBuilder {
  static const String promptVersion = 'p0.2-v3';

  static String _collapseSingleLine(String raw) =>
      raw.replaceAll(RegExp(r'\s+'), ' ').trim();

  PromptBuildResult build({
    required String sourceText,
    required List<TermMatch> matches,
    TranslationStyle style = TranslationStyle.literary,
    int maxTerms = PromptBudget.maxTerms,
    bool injectTermAttributes = false,
    bool injectTermNotes = false,
    bool hasItalicTags = false,
    bool hasBoldTags = false,
  }) {
    var truncated = false;
    final source = PromptBudget.truncate(
      sourceText.trim(),
      PromptBudget.sourceMaxChars,
    );
    if (source.characters.length < sourceText.trim().characters.length) {
      truncated = true;
    }

    // Deduplicate by term.id keeping earliest occurrence, then cap by
    // priority DESC -> firstStart ASC -> matchedText.length DESC, and restore
    // natural first-appearance order for prompt stability.
    final dedupByTerm = <String, TermMatch>{};
    for (final m in matches) {
      final existing = dedupByTerm[m.term.id];
      if (existing == null || m.start < existing.start) {
        dedupByTerm[m.term.id] = m;
      }
    }
    final ranked = dedupByTerm.values.toList()
      ..sort((a, b) {
        final pDiff = b.term.priority.compareTo(a.term.priority);
        if (pDiff != 0) return pDiff;
        final sDiff = a.start.compareTo(b.start);
        if (sDiff != 0) return sDiff;
        return b.matchedText.length.compareTo(a.matchedText.length);
      });
    final effectiveCap = maxTerms.clamp(
      PromptBudget.minMaxTerms,
      PromptBudget.maxMaxTerms,
    );
    if (ranked.length > effectiveCap) {
      truncated = true;
    }
    final selected = ranked.take(effectiveCap).toList()
      ..sort((a, b) => a.start.compareTo(b.start));

    final glossaryLines = <String>[];
    final seenLines = <String>{};
    for (final match in selected) {
      final details = <String>[];
      if (injectTermAttributes) {
        for (final attr in match.term.visibleAttributes) {
          final val = _collapseSingleLine(attr.value);
          if (val.isNotEmpty) {
            details.add('${attributeLabelFor(attr.key)}：$val');
          }
        }
      }
      if (injectTermNotes) {
        final rawNote = _collapseSingleLine(match.term.note);
        if (rawNote.isNotEmpty) {
          final clipped = PromptBudget.truncate(
            rawNote,
            PromptBudget.termNoteMaxChars,
          );
          if (clipped.characters.length < rawNote.characters.length) {
            truncated = true;
          }
          details.add('备注：$clipped');
        }
      }
      final base = '${match.matchedText} 翻译成 ${match.term.target}';
      final raw = details.isEmpty ? base : '$base（${details.join('；')}）';
      final line = PromptBudget.truncate(
        raw,
        PromptBudget.termLineMaxChars,
      );
      if (line.characters.length < raw.characters.length) {
        truncated = true;
      }
      if (seenLines.add(line)) {
        glossaryLines.add(line);
      }
    }

    final tagClause = switch ((hasItalicTags, hasBoldTags)) {
      (true, true) => '保留原文中的<i></i>和<b></b>标签包裹对应的中文译词，',
      (true, false) => '保留原文中的<i></i>标签包裹对应的中文译词，',
      (false, true) => '保留原文中的<b></b>标签包裹对应的中文译词，',
      (false, false) => '',
    };
    final styleSuffix = style.instruction.trim().isEmpty
        ? ''
        : ' ${style.instruction.trim()}';
    final instruction =
        '将以下文本翻译为中文，$tagClause注意只需要输出翻译后的结果，不要额外解释：'
        '$styleSuffix';
    final user = selected.isEmpty
        ? '$instruction\n\n$source'
        : '参考下面的翻译：\n'
              '${glossaryLines.join('\n')}\n\n'
              '$instruction\n\n'
              '$source';

    final fingerprintSource = jsonEncode(<String, Object?>{
      'terms': selected.map((m) => m.term.fingerprintJson()).toList(),
      'lines': glossaryLines,
      'hasItalicTags': hasItalicTags,
      'hasBoldTags': hasBoldTags,
    });
    final report = PromptBudgetReport(
      systemChars: 0,
      sourceChars: source.characters.length,
      glossaryChars: glossaryLines.join('\n').characters.length,
      termCount: selected.length,
      promptChars: user.characters.length,
      truncated: truncated,
    );
    if (report.promptChars > PromptBudget.promptMaxChars) {
      throw StateError('Prompt exceeds hard cap: ${report.promptChars}');
    }

    return PromptBuildResult(
      system: '',
      user: user,
      report: report,
      matches: selected,
      fingerprint: fingerprintSource,
    );
  }
}
