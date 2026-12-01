import '../glossary/glossary_term.dart';
import 'prompt_budget.dart';

class TermRepair {
  const TermRepair({
    required this.termId,
    required this.wrongText,
    required this.correctText,
  });

  final String termId;
  final String wrongText;
  final String correctText;
}

class TranslationBlockResult {
  const TranslationBlockResult({
    required this.sourceText,
    required this.targetText,
    required this.matches,
    required this.repairs,
    required this.warnings,
    required this.report,
    required this.fromCache,
  });

  final String sourceText;
  final String targetText;
  final List<GlossaryTerm> matches;
  final List<TermRepair> repairs;
  final List<String> warnings;
  final PromptBudgetReport report;
  final bool fromCache;
}
