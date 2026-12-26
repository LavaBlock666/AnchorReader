import 'dart:convert';
import 'dart:math' as math;

import 'package:characters/characters.dart';

import '../glossary/term_matcher.dart';
import '../glossary/term_type.dart';
import 'inline_format_tags.dart';
import 'model_profile.dart';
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

/// Selects preceding context sentences from **newest to oldest** under a
/// character budget [maxChars], cutting strictly at sentence boundaries.
///
/// - Whole sentences are accumulated backwards while `used + added <= maxChars`.
/// - If even the single nearest sentence exceeds [maxChars]:
///   - Within soft tolerance (`<= maxChars * 1.35`), keep the whole sentence.
///   - Beyond that, keep the **trailing** [maxChars] chars snapped cleanly to a
///     whitespace word boundary so the immediately preceding clause stays intact.
/// - Returns entries in chronological order `[older, ..., newest]`.
List<ContextSentenceEntry> selectContextByCharBudget(
  List<ContextSentenceEntry> entries, {
  required int maxChars,
  int maxSentences = 12,
}) {
  if (maxChars <= 0 || maxSentences <= 0 || entries.isEmpty) {
    return const <ContextSentenceEntry>[];
  }
  String collapse(String raw) => raw.replaceAll(RegExp(r'\s+'), ' ').trim();
  String tailAtWordBoundary(String text, int limit) {
    final chars = text.characters;
    if (chars.length <= limit) return text;
    final tail = chars.skip(chars.length - limit).toString();
    final wsMatch = RegExp(r'\s').firstMatch(tail);
    if (wsMatch != null && wsMatch.end < tail.length) {
      final snapped = tail.substring(wsMatch.end).trim();
      if (snapped.isNotEmpty) return snapped;
    }
    return tail.trim();
  }

  final softCap = (maxChars * 1.35).round();
  final pickedReversed = <ContextSentenceEntry>[];
  var usedChars = 0;

  for (var i = entries.length - 1;
      i >= 0 && pickedReversed.length < maxSentences;
      i--) {
    final entry = entries[i];
    final source = collapse(entry.source);
    if (source.isEmpty) continue;
    final target = collapse(entry.target ?? '');
    final formattedLen = source.characters.length +
        (target.isEmpty ? 0 : 4 + target.characters.length);
    final addedLen = formattedLen + (pickedReversed.isEmpty ? 0 : 1);

    if (usedChars + addedLen <= maxChars) {
      pickedReversed.add(
        target.isEmpty
            ? ContextSentenceEntry(source: source)
            : ContextSentenceEntry(source: source, target: target),
      );
      usedChars += addedLen;
      continue;
    }

    if (pickedReversed.isEmpty) {
      if (formattedLen <= softCap) {
        pickedReversed.add(
          target.isEmpty
              ? ContextSentenceEntry(source: source)
              : ContextSentenceEntry(source: source, target: target),
        );
      } else {
        pickedReversed.add(
          ContextSentenceEntry(source: tailAtWordBoundary(source, maxChars)),
        );
      }
    }
    break;
  }

  return pickedReversed.reversed.toList(growable: false);
}

/// Hy-MT3 prompt template, following the official terminology example:
/// https://huggingface.co/tencent/Hy-MT3-1.8B-GGUF
///
/// Hy-MT3 has no default system prompt, so everything is sent as one user
/// message. No few-shot translation examples are used; only matched glossary
/// entries are included, under the hard caps in [PromptBudget].
class PromptBuilder {
  static const String promptVersion = 'p0.2-v5';
  static const String guidanceHeader = '参考译法（按语境灵活选择）：';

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
    List<String> preferences = const <String>[],
    String customPromptTemplate = '',
    int contextSize = 2048,
    ModelProfile? modelProfile,
  }) {
    final effectiveProfile = modelProfile ?? ModelProfile.hyMt;
    final systemPrompt = effectiveProfile.supportsSystemPrompt
        ? effectiveProfile.defaultSystemPrompt
        : '';
    var truncated = false;
    final trimmedSections = <String>[];
    void markTrimmed(String section) {
      truncated = true;
      if (!trimmedSections.contains(section)) {
        trimmedSections.add(section);
      }
    }

    final source = PromptBudget.truncate(
      sourceText.trim(),
      PromptBudget.sourceMaxChars,
    );
    if (source.characters.length < sourceText.trim().characters.length) {
      markTrimmed('source');
    }

    // Deduplicate fixed terms and guidance entries separately, keeping earliest
    // occurrence, then rank by priority DESC -> firstStart ASC -> length DESC.
    List<TermMatch> selectMatches(
      Iterable<TermMatch> pool,
      int cap,
      String overflowSection,
    ) {
      final dedup = <String, TermMatch>{};
      for (final m in pool) {
        final existing = dedup[m.term.id];
        if (existing == null || m.start < existing.start) {
          dedup[m.term.id] = m;
        }
      }
      final ranked = dedup.values.toList()
        ..sort((a, b) {
          final pDiff = b.term.priority.compareTo(a.term.priority);
          if (pDiff != 0) return pDiff;
          final sDiff = a.start.compareTo(b.start);
          if (sDiff != 0) return sDiff;
          return b.matchedText.length.compareTo(a.matchedText.length);
        });
      if (ranked.length > cap) {
        markTrimmed(overflowSection);
      }
      return ranked.take(cap).toList()
        ..sort((a, b) => a.start.compareTo(b.start));
    }

    final effectiveCap = maxTerms.clamp(
      PromptBudget.minMaxTerms,
      PromptBudget.maxMaxTerms,
    );
    final selectedFixed = selectMatches(
      matches.where((m) => !m.term.isGuidance),
      effectiveCap,
      'glossary',
    );
    final selectedGuidance = selectMatches(
      matches.where((m) => m.term.isGuidance),
      PromptBudget.maxGuidanceTerms,
      'guidance',
    );

    String formatFixedLine(TermMatch match) {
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
      final line = PromptBudget.truncate(raw, PromptBudget.termLineMaxChars);
      if (line.characters.length < raw.characters.length) {
        truncated = true;
      }
      return line;
    }

    String formatGuidanceLine(TermMatch match) {
      final rawTarget = _collapseSingleLine(match.term.target);
      final raw = '${match.matchedText}：$rawTarget';
      final line = PromptBudget.truncate(raw, PromptBudget.guidanceLineMaxChars);
      if (line.characters.length < raw.characters.length) {
        markTrimmed('guidance');
      }
      return line;
    }

    final tagClause = switch ((hasItalicTags, hasBoldTags)) {
      (true, true) =>
        '原文中的$inlineItalicWireOpen$inlineItalicWireClose和$inlineBoldWireOpen$inlineBoldWireClose为格式分隔符，你必须在译文中保留等量的分隔符，绝对不可遗漏、转义或翻译该符号，并注意分隔符的位置。',
      (true, false) =>
        '原文中的$inlineItalicWireOpen$inlineItalicWireClose为格式分隔符，你必须在译文中保留等量的分隔符，绝对不可遗漏、转义或翻译该符号，并注意分隔符的位置。',
      (false, true) =>
        '原文中的$inlineBoldWireOpen$inlineBoldWireClose为格式分隔符，你必须在译文中保留等量的分隔符，绝对不可遗漏、转义或翻译该符号，并注意分隔符的位置。',
      (false, false) => '',
    };

    final rawWorldbook = worldbookText.trim();
    var currentWorldbook = rawWorldbook.isEmpty
        ? ''
        : PromptBudget.truncate(rawWorldbook, worldbookMaxChars);
    if (currentWorldbook.characters.length < rawWorldbook.characters.length) {
      markTrimmed('worldbook');
    }

    // Enforce sliding context char budget selecting **newest-first** strictly
    // at sentence boundaries (keeps whole nearest sentence within soft 1.35x).
    final selectedContext = selectContextByCharBudget(
      contextEntries,
      maxChars: contextMaxChars,
    );
    if (selectedContext.length < contextEntries.length) {
      markTrimmed('context');
    }
    final initialContextLines = <String>[];
    for (final entry in selectedContext) {
      final s = _collapseSingleLine(entry.source);
      if (s.isEmpty) continue;
      final t = _collapseSingleLine(entry.target ?? '');
      final line = t.isEmpty ? s : '$s —— $t';
      initialContextLines.add(line);
      if (contextEntries.any(
        (orig) =>
            _collapseSingleLine(orig.source).characters.length >
            s.characters.length &&
            _collapseSingleLine(orig.source).endsWith(s),
      )) {
        markTrimmed('context');
      }
    }

    // Enforce preferences item count & total char cap.
    final currentPreferences = <String>[];
    var prefChars = 0;
    for (final item in preferences) {
      final clean = _collapseSingleLine(item);
      if (clean.isEmpty) continue;
      if (currentPreferences.length >= PromptBudget.maxPreferences) {
        markTrimmed('preferences');
        break;
      }
      final remaining = PromptBudget.preferencesMaxChars - prefChars;
      if (remaining <= 0) {
        markTrimmed('preferences');
        break;
      }
      final clipped = PromptBudget.truncate(clean, remaining);
      if (clipped.characters.length < clean.characters.length) {
        markTrimmed('preferences');
      }
      if (clipped.isNotEmpty) {
        currentPreferences.add(clipped);
        prefChars += clipped.characters.length;
      }
    }

    final currentContextLines = List<String>.from(initialContextLines);
    final currentFixed = List<TermMatch>.from(selectedFixed);
    final currentGuidance = List<TermMatch>.from(selectedGuidance);

    final trimmedTemplate = customPromptTemplate.trim();
    final validation = validatePromptTemplate(trimmedTemplate);
    final effectiveTemplate =
        (trimmedTemplate.isNotEmpty && validation.isValid)
            ? trimmedTemplate
            : '';

    final styleTask = style.instruction.trim().isEmpty
        ? ''
        : '注意翻译的风格要严格符合【${style.label}】，${style.instruction.trim()}';

    ({
      String user,
      List<String> fixedLines,
      List<String> guidanceLines,
    }) renderCurrent() {
      final seenFixed = <String>{};
      final fixedLines = <String>[];
      for (final m in currentFixed) {
        final line = formatFixedLine(m);
        if (seenFixed.add(line)) fixedLines.add(line);
      }

      final seenGuidance = <String>{};
      final guidanceLines = <String>[];
      for (final m in currentGuidance) {
        final line = formatGuidanceLine(m);
        if (seenGuidance.add(line)) guidanceLines.add(line);
      }

      final glossaryBlock = fixedLines.isEmpty
          ? ''
          : '参考下面的翻译：\n${fixedLines.join('\n')}';
      final guidanceBlock = guidanceLines.isEmpty
          ? ''
          : '$guidanceHeader\n${guidanceLines.join('\n')}';
      final contextBlock = currentContextLines.isEmpty
          ? ''
          : '前文参考：\n${currentContextLines.join('\n')}';

      final backgroundBlock = currentWorldbook.isEmpty
          ? ''
          : '【背景信息】\n$currentWorldbook';

      final taskItems = <String>[
        if (styleTask.isNotEmpty) styleTask,
        ...currentPreferences,
      ];
      final worldbookBlock =
          currentWorldbook.isEmpty ? '' : '背景设定：\n$currentWorldbook';
      final preferencesBlock = currentPreferences.isEmpty
          ? ''
          : currentPreferences.join('\n');

      final user = renderPromptTemplate(
        template: effectiveTemplate,
        worldbookBlock: worldbookBlock,
        glossaryBlock: glossaryBlock,
        guidanceBlock: guidanceBlock,
        contextBlock: contextBlock,
        preferencesBlock: preferencesBlock,
        backgroundBlock: backgroundBlock,
        taskItems: taskItems,
        styleInstruction: styleTask,
        sourceText: source,
        tagClause: tagClause,
      );
      return (
        user: user,
        fixedLines: fixedLines,
        guidanceLines: guidanceLines,
      );
    }

    var rendered = renderCurrent();
    final maxPromptTokens = PromptBudget.maxPromptTokensFor(contextSize, source);
    var estimatedTokens = PromptBudget.estimatePromptTokens(rendered.user);

    // Priority pruning when prompt exceeds contextSize budget:
    // 1. Worldbook -> 2. Context (oldest first) -> 3. Preferences ->
    // 4. Guidance -> 5. Excess fixed terms (> 2) while protecting source/tags.
    while (estimatedTokens > maxPromptTokens && currentWorldbook.isNotEmpty) {
      markTrimmed('worldbook');
      final excessTokens = estimatedTokens - maxPromptTokens;
      final charsToDrop = math.max(120, (excessTokens / 0.65).ceil());
      final curLen = currentWorldbook.characters.length;
      if (curLen <= charsToDrop || curLen - charsToDrop < 80) {
        currentWorldbook = '';
      } else {
        currentWorldbook = PromptBudget.truncate(
          currentWorldbook,
          curLen - charsToDrop,
        );
      }
      rendered = renderCurrent();
      estimatedTokens = PromptBudget.estimatePromptTokens(rendered.user);
    }

    while (estimatedTokens > maxPromptTokens && currentContextLines.isNotEmpty) {
      markTrimmed('context');
      currentContextLines.removeAt(0);
      rendered = renderCurrent();
      estimatedTokens = PromptBudget.estimatePromptTokens(rendered.user);
    }

    while (estimatedTokens > maxPromptTokens && currentPreferences.isNotEmpty) {
      markTrimmed('preferences');
      currentPreferences.removeLast();
      rendered = renderCurrent();
      estimatedTokens = PromptBudget.estimatePromptTokens(rendered.user);
    }

    while (estimatedTokens > maxPromptTokens && currentGuidance.isNotEmpty) {
      markTrimmed('guidance');
      currentGuidance.removeLast();
      rendered = renderCurrent();
      estimatedTokens = PromptBudget.estimatePromptTokens(rendered.user);
    }

    while (estimatedTokens > maxPromptTokens && currentFixed.length > 2) {
      markTrimmed('glossary');
      currentFixed.removeLast();
      rendered = renderCurrent();
      estimatedTokens = PromptBudget.estimatePromptTokens(rendered.user);
    }

    final survivingMatches = <TermMatch>[
      ...currentFixed,
      ...currentGuidance,
    ]..sort((a, b) => a.start.compareTo(b.start));

    final fingerprintSource = jsonEncode(<String, Object?>{
      'terms': survivingMatches.map((m) => m.term.fingerprintJson()).toList(),
      'lines': rendered.fixedLines,
      if (rendered.guidanceLines.isNotEmpty)
        'guidanceLines': rendered.guidanceLines,
      'hasItalicTags': hasItalicTags,
      'hasBoldTags': hasBoldTags,
      if (hasItalicTags || hasBoldTags) 'inlineTagWire': inlineTagWireVersion,
      if (currentWorldbook.isNotEmpty) 'worldbook': currentWorldbook,
      if (currentContextLines.isNotEmpty) 'context': currentContextLines,
      if (currentPreferences.isNotEmpty) 'preferences': currentPreferences,
      if (effectiveTemplate.isNotEmpty) 'template': effectiveTemplate,
      if (effectiveProfile.family != ModelFamily.hyMt)
        'modelFamily': effectiveProfile.family.id,
    });
    final report = PromptBudgetReport(
      systemChars: systemPrompt.characters.length,
      sourceChars: source.characters.length,
      glossaryChars: rendered.fixedLines.join('\n').characters.length,
      termCount: currentFixed.length,
      promptChars: rendered.user.characters.length,
      truncated: truncated,
      worldbookChars: currentWorldbook.characters.length,
      contextChars: currentContextLines.join('\n').characters.length,
      guidanceCount: currentGuidance.length,
      guidanceChars: rendered.guidanceLines.join('\n').characters.length,
      preferencesChars: currentPreferences.join('\n').characters.length,
      estimatedTokens: estimatedTokens,
      contextSize: contextSize,
      trimmedSections: List<String>.unmodifiable(trimmedSections),
      usedCustomTemplate: effectiveTemplate.isNotEmpty,
    );
    if (report.promptChars > PromptBudget.promptMaxChars) {
      throw StateError('Prompt exceeds hard cap: ${report.promptChars}');
    }

    return PromptBuildResult(
      system: systemPrompt,
      user: rendered.user,
      report: report,
      matches: survivingMatches,
      fingerprint: fingerprintSource,
    );
  }
}
