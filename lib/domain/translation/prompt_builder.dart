import 'dart:convert';

import 'package:characters/characters.dart';

import '../glossary/term_matcher.dart';
import '../glossary/term_type.dart';
import 'prompt_budget.dart';
import 'prompt_template.dart';
import 'translation_style.dart';

class ContextSentenceEntry {
  const ContextSentenceEntry({
    required this.source,
    this.target,
  });

  final String source;
  final String? target;
}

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
    String worldbookText = '',
    int worldbookMaxChars = PromptBudget.worldbookMaxChars,
    List<ContextSentenceEntry> contextEntries = const <ContextSentenceEntry>[],
    int contextMaxChars = PromptBudget.slidingContextMaxChars,
    String customPromptTemplate = '',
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

    final rawWorldbook = worldbookText.trim();
    final clippedWorldbook = rawWorldbook.isEmpty
        ? ''
        : PromptBudget.truncate(rawWorldbook, worldbookMaxChars);
    if (clippedWorldbook.characters.length < rawWorldbook.characters.length) {
      truncated = true;
    }
    final worldbookBlock =
        clippedWorldbook.isEmpty ? '' : '背景设定：\n$clippedWorldbook';

    final glossaryBlock = selected.isEmpty
        ? ''
        : '参考下面的翻译：\n${glossaryLines.join('\n')}';

    final contextLines = <String>[];
    var usedContextChars = 0;
    for (final entry in contextEntries) {
      final s = _collapseSingleLine(entry.source);
      if (s.isEmpty) continue;
      final t = _collapseSingleLine(entry.target ?? '');
      final line = t.isEmpty ? s : '$s => $t';
      final addedLen = line.characters.length + (contextLines.isEmpty ? 0 : 1);
      if (usedContextChars + addedLen > contextMaxChars) {
        if (contextLines.isEmpty) {
          contextLines.add(PromptBudget.truncate(line, contextMaxChars));
          truncated = true;
        } else {
          truncated = true;
        }
        break;
      }
      contextLines.add(line);
      usedContextChars += addedLen;
    }
    final contextBlock =
        contextLines.isEmpty ? '' : '前文参考：\n${contextLines.join('\n')}';

    final trimmedTemplate = customPromptTemplate.trim();
    final validation = validatePromptTemplate(trimmedTemplate);
    final effectiveTemplate =
        (trimmedTemplate.isNotEmpty && validation.isValid)
            ? trimmedTemplate
            : '';

    final user = renderPromptTemplate(
      template: effectiveTemplate,
      worldbookBlock: worldbookBlock,
      glossaryBlock: glossaryBlock,
      contextBlock: contextBlock,
      styleInstruction: style.instruction,
      sourceText: source,
      tagClause: tagClause,
    );

    final fingerprintSource = jsonEncode(<String, Object?>{
      'terms': selected.map((m) => m.term.fingerprintJson()).toList(),
      'lines': glossaryLines,
      'hasItalicTags': hasItalicTags,
      'hasBoldTags': hasBoldTags,
      if (clippedWorldbook.isNotEmpty) 'worldbook': clippedWorldbook,
      if (contextLines.isNotEmpty) 'context': contextLines,
      if (effectiveTemplate.isNotEmpty) 'template': effectiveTemplate,
    });
    final report = PromptBudgetReport(
      systemChars: 0,
      sourceChars: source.characters.length,
      glossaryChars: glossaryLines.join('\n').characters.length,
      termCount: selected.length,
      promptChars: user.characters.length,
      truncated: truncated,
      worldbookChars: clippedWorldbook.characters.length,
      contextChars: contextLines.join('\n').characters.length,
      usedCustomTemplate: effectiveTemplate.isNotEmpty,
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
