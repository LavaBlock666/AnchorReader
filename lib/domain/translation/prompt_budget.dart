import 'package:characters/characters.dart';

class PromptBudget {
  const PromptBudget._();

  static const int worldbookMaxChars = 600;
  static const int contextMaxChars = 2000;
  static const int slidingContextMaxChars = 400;
  static const int maxTerms = 10;
  static const int defaultMaxTerms = 12;
  static const int minMaxTerms = 5;
  static const int maxMaxTerms = 30;
  static const int termNoteMaxChars = 40;
  static const int termLineMaxChars = 220;
  static const int promptMaxChars = 12000;
  static const int sourceMaxChars = 6000;

  static String truncate(String value, int maxChars) {
    if (value.characters.length <= maxChars) return value;
    return value.characters.take(maxChars).toString();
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
    'usedCustomTemplate': usedCustomTemplate,
  };
}
