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

  static const literary = TranslationStyle(id: 'literary', label: '默认文学');
  static const literal = TranslationStyle(
    id: 'literal',
    label: '偏直译',
    instruction: '尽量贴近原文句式，少做润色。',
  );
  static const colloquial = TranslationStyle(
    id: 'colloquial',
    label: '自然口语',
    instruction: '译文自然流畅、口语化，对话贴合中文日常表达。',
  );
  static const formal = TranslationStyle(
    id: 'formal',
    label: '严谨书面',
    instruction: '使用严谨凝练的书面语，保持庄重典雅的文风。',
  );

  static const all = <TranslationStyle>[
    literary,
    literal,
    colloquial,
    formal,
  ];

  static TranslationStyle byId(String? id) {
    for (final style in all) {
      if (style.id == id) return style;
    }
    return literary;
  }
}
