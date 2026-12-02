/// Optional translation-style hook. The default literary style leaves the
/// official Hy-MT3 instruction unchanged; other styles append one short
/// instruction sentence.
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

  static const all = <TranslationStyle>[literary, literal];

  static TranslationStyle byId(String? id) {
    for (final style in all) {
      if (style.id == id) return style;
    }
    return literary;
  }
}
