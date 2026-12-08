enum NoteKind {
  term('term', '术语'),
  word('word', '单词'),
  selection('selection', '句段');

  const NoteKind(this.key, this.label);

  final String key;
  final String label;

  static NoteKind fromKey(String raw) {
    for (final value in NoteKind.values) {
      if (value.key == raw) return value;
    }
    return NoteKind.word;
  }
}

enum NoteDeletePolicy {
  keep('keep', '保留笔记（推荐）'),
  cascade('cascade', '随条目同步删除');

  const NoteDeletePolicy(this.key, this.label);

  final String key;
  final String label;

  static NoteDeletePolicy fromKey(String? raw) {
    for (final value in NoteDeletePolicy.values) {
      if (value.key == raw) return value;
    }
    return NoteDeletePolicy.keep;
  }
}

class UnifiedNote {
  const UnifiedNote({
    required this.id,
    required this.kind,
    required this.targetKey,
    required this.targetText,
    this.bookId,
    required this.content,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final NoteKind kind;
  final String targetKey;
  final String targetText;
  final String? bookId;
  final String content;
  final DateTime createdAt;
  final DateTime updatedAt;
}

String normalizeNoteTargetKey(String text) =>
    text.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();

NoteKind inferNoteKindForText(String text) {
  final clean = text.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (clean.isEmpty) return NoteKind.word;
  final words = clean.split(' ').where((part) => part.isNotEmpty).toList();
  if (clean.length > 32 || words.length >= 3) {
    return NoteKind.selection;
  }
  if (words.length >= 2 && RegExp(r'[,.!?;:"\u201C\u201D]').hasMatch(clean)) {
    return NoteKind.selection;
  }
  return NoteKind.word;
}
