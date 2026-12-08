import 'dart:convert';

import 'package:characters/characters.dart';

import '../glossary/term_matcher.dart';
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

  PromptBuildResult build({
    required String sourceText,
    required List<TermMatch> matches,
    TranslationStyle style = TranslationStyle.literary,
  }) {
    var truncated = false;
    final source = PromptBudget.truncate(
      sourceText.trim(),
      PromptBudget.sourceMaxChars,
    );
    if (source.characters.length < sourceText.trim().characters.length) {
      truncated = true;
    }

    final selected = matches.take(PromptBudget.maxTerms).toList();
    final glossaryLines = <String>[];
    final seenLines = <String>{};
    for (final match in selected) {
      final raw = '${match.matchedText} 翻译成 ${match.term.target}';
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

    final styleSuffix = style.instruction.trim().isEmpty
        ? ''
        : ' ${style.instruction.trim()}';
    final instruction =
        '将以下文本翻译为中文，注意只需要输出翻译后的结果，不要额外解释：'
        '$styleSuffix';
    final user = selected.isEmpty
        ? '$instruction\n\n$source'
        : '参考下面的翻译：\n'
              '${glossaryLines.join('\n')}\n\n'
              '$instruction\n\n'
              '$source';

    final fingerprintSource = jsonEncode(
      selected.map((m) => m.term.fingerprintJson()).toList(),
    );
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
