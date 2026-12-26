/// Optional translation-profile hook (P3.6-D).
///
/// The default `literary` profile ("通用小说") leaves the official Hy-MT3
/// instruction untouched; other profiles append one short, 1.8B-safe sentence.
/// Profiles intentionally avoid global pronoun-override rules (which corrupt
/// first/second-person dialogue on small MT models).
class TranslationStyle {
  const TranslationStyle({
    required this.id,
    required this.label,
    this.instruction = '',
  });

  final String id;
  final String label;
  final String instruction;

  static const literary = TranslationStyle(id: 'literary', label: '通用小说');
  static const colloquial = TranslationStyle(
    id: 'colloquial',
    label: '轻快口语',
    instruction: '人物对话自然口语化，英文习语尽量意译，不逐字硬译。',
  );
  static const formal = TranslationStyle(
    id: 'formal',
    label: '严肃文学',
    instruction: '使用凝练克制的书面语，保持原作叙述口吻与文学质感。',
  );
  static const literal = TranslationStyle(
    id: 'literal',
    label: '贴近原文',
    instruction: '尽量贴近原文句式与用词，少做意译润色。',
  );

  static const all = <TranslationStyle>[
    literary,
    colloquial,
    formal,
    literal,
  ];

  static TranslationStyle byId(String? id) {
    for (final style in all) {
      if (style.id == id) return style;
    }
    return literary;
  }
}
