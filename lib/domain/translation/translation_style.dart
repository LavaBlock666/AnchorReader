/// Optional translation-style hook. The default literary style intentionally
/// leaves the official Hy-MT3 instruction unchanged. Future styles can add a
/// short instruction without touching the reader or cache layers.
class TranslationStyle {
  const TranslationStyle({
    required this.id,
    required this.label,
    this.instruction = '',
  });

  final String id;
  final String label;
  final String instruction;

  static const literary = TranslationStyle(id: 'literary', label: '文学');
  static const literal = TranslationStyle(
    id: 'literal',
    label: '直译',
    instruction: '尽量贴近原文句式，少做润色。',
  );
}
