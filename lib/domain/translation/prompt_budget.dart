import 'dart:math' as math;

import 'package:characters/characters.dart';

class PromptBudget {
  const PromptBudget._();

  static const int worldbookMaxChars = 1000;
  static const int contextMaxChars = 2000;
  static const int slidingContextMaxChars = 400;
  static const int maxTerms = 10;
  static const int defaultMaxTerms = 12;
  static const int minMaxTerms = 5;
  static const int maxMaxTerms = 30;
  static const int termNoteMaxChars = 40;
  static const int termLineMaxChars = 220;
  static const int maxGuidanceTerms = 6;
  static const int guidanceLineMaxChars = 100;
  static const int maxPreferences = 6;
  static const int preferencesMaxChars = 240;
  static const int promptMaxChars = 12000;
  static const int sourceMaxChars = 6000;

  static String truncate(String value, int maxChars) {
    if (value.characters.length <= maxChars) return value;
    return value.characters.take(maxChars).toString();
  }

  /// Estimates Hy-MT3 token count for [text], calibrated against real Q8_0
  /// runs (CN+EN mixed ~1.9–2.1 chars/token, EN ~2.75 chars/token, plus ~32
  /// chat-template overhead tokens with a conservative safety margin).
  static int estimatePromptTokens(String text) {
    if (text.isEmpty) return 0;
    var ascii = 0;
    var nonAscii = 0;
    for (final unit in text.runes) {
      if (unit < 0x80) {
        ascii++;
      } else {
        nonAscii++;
      }
    }
    return (nonAscii * 0.65 + ascii * 0.32 + 32).ceil();
  }

  /// Returns the safe maximum prompt token budget inside [contextSize] after
  /// reserving output tokens for [sourceText] plus KV-cache headroom.
  static int maxPromptTokensFor(int contextSize, String sourceText) {
    final sourceTokens = estimatePromptTokens(sourceText);
    final reservedOutput = (sourceTokens * 2.2).ceil().clamp(256, 768);
    return math.max(384, contextSize - reservedOutput - 64);
  }
}

class PromptBudgetReport {
  const PromptBudgetReport({
    required this.systemChars,
    required this.sourceChars,
    required this.glossaryChars,
    required this.termCount,
    required this.promptChars,
    required this.truncated,
    this.worldbookChars = 0,
    this.contextChars = 0,
    this.guidanceCount = 0,
    this.guidanceChars = 0,
    this.preferencesChars = 0,
    this.estimatedTokens = 0,
    this.contextSize = 2048,
    this.trimmedSections = const <String>[],
    this.usedCustomTemplate = false,
  });

  final int systemChars;
  final int sourceChars;
  final int glossaryChars;
  final int termCount;
  final int promptChars;
  final bool truncated;
  final int worldbookChars;
  final int contextChars;
  final int guidanceCount;
  final int guidanceChars;
  final int preferencesChars;
  final int estimatedTokens;
  final int contextSize;
  final List<String> trimmedSections;
  final bool usedCustomTemplate;

  Map<String, Object?> toJson() => <String, Object?>{
    'systemChars': systemChars,
    'sourceChars': sourceChars,
    'glossaryChars': glossaryChars,
    'termCount': termCount,
    'promptChars': promptChars,
    'truncated': truncated,
    'worldbookChars': worldbookChars,
    'contextChars': contextChars,
    'guidanceCount': guidanceCount,
    'guidanceChars': guidanceChars,
    'preferencesChars': preferencesChars,
    'estimatedTokens': estimatedTokens,
    'contextSize': contextSize,
    'trimmedSections': trimmedSections,
    'usedCustomTemplate': usedCustomTemplate,
  };
}
