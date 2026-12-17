import 'dart:convert';

import 'package:characters/characters.dart';

enum TranslationPreferenceScope {
  global('global', '全局'),
  collection('collection', '本合集'),
  book('book', '本书');

  const TranslationPreferenceScope(this.id, this.label);

  final String id;
  final String label;

  static TranslationPreferenceScope fromId(String? raw) {
    for (final scope in values) {
      if (scope.id == raw) return scope;
    }
    return TranslationPreferenceScope.global;
  }
}

const List<String> builtInTranslationPreferencePresets = <String>[
  '人物对话自然口语化，避免生硬书面腔',
  '英文习语和固定搭配尽量意译，不逐字硬译',
  '未收录的人名与地名按发音自然音译并保持前后一致',
  '动作与神态描写简洁流畅，保留原文节奏感',
  '拟声词转换为地道自然的中文表达',
  '严格保持原文的人称视角与叙述口吻',
];

class TranslationPreferenceItem {
  const TranslationPreferenceItem({
    required this.id,
    required this.text,
    this.enabled = true,
    required this.scope,
    required this.updatedAt,
  });

  final String id;
  final String text;
  final bool enabled;
  final TranslationPreferenceScope scope;
  final int updatedAt;

  TranslationPreferenceItem copyWith({
    String? id,
    String? text,
    bool? enabled,
    TranslationPreferenceScope? scope,
    int? updatedAt,
  }) {
    return TranslationPreferenceItem(
      id: id ?? this.id,
      text: text ?? this.text,
      enabled: enabled ?? this.enabled,
      scope: scope ?? this.scope,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'text': text,
    'enabled': enabled,
    'scope': scope.id,
    'updatedAt': updatedAt,
  };

  static TranslationPreferenceItem? fromJson(
    Object? raw, {
    TranslationPreferenceScope fallbackScope = TranslationPreferenceScope.global,
  }) {
    if (raw is! Map) return null;
    final id = (raw['id'] as String?)?.trim() ?? '';
    final text = (raw['text'] as String?)?.trim() ?? '';
    if (id.isEmpty || text.isEmpty) return null;
    final enabled = raw['enabled'] != false;
    final scope = raw['scope'] is String
        ? TranslationPreferenceScope.fromId(raw['scope'] as String)
        : fallbackScope;
    final updatedAt = (raw['updatedAt'] as num?)?.toInt() ?? 0;
    return TranslationPreferenceItem(
      id: id,
      text: text,
      enabled: enabled,
      scope: scope,
      updatedAt: updatedAt,
    );
  }

  static String encodeList(List<TranslationPreferenceItem> items) =>
      jsonEncode([for (final item in items) item.toJson()]);

  static List<TranslationPreferenceItem> decodeList(
    String? raw, {
    TranslationPreferenceScope fallbackScope = TranslationPreferenceScope.global,
  }) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) return const <TranslationPreferenceItem>[];
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is! List) return const <TranslationPreferenceItem>[];
      final out = <TranslationPreferenceItem>[];
      for (final entry in decoded) {
        final item = fromJson(entry, fallbackScope: fallbackScope);
        if (item != null) out.add(item);
      }
      return List<TranslationPreferenceItem>.unmodifiable(out);
    } catch (_) {
      return const <TranslationPreferenceItem>[];
    }
  }
}

class TranslationPreferencesData {
  const TranslationPreferencesData({
    this.global = const <TranslationPreferenceItem>[],
    this.collection = const <TranslationPreferenceItem>[],
    this.book = const <TranslationPreferenceItem>[],
  });

  final List<TranslationPreferenceItem> global;
  final List<TranslationPreferenceItem> collection;
  final List<TranslationPreferenceItem> book;

  List<String> composeActive({
    int maxItems = 12,
    int maxTotalChars = 400,
  }) =>
      composeActiveTranslationPreferences(
        global: global,
        collection: collection,
        book: book,
        maxItems: maxItems,
        maxTotalChars: maxTotalChars,
      );
}

/// Composes active translation preferences across `global -> collection -> book`,
/// deduplicating identical texts and capping both item count and total characters.
List<String> composeActiveTranslationPreferences({
  required List<TranslationPreferenceItem> global,
  required List<TranslationPreferenceItem> collection,
  required List<TranslationPreferenceItem> book,
  int maxItems = 12,
  int maxTotalChars = 400,
}) {
  final seen = <String>{};
  final out = <String>[];
  var usedChars = 0;

  void addPool(List<TranslationPreferenceItem> pool) {
    for (final item in pool) {
      if (!item.enabled) continue;
      final normalized = item.text.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (normalized.isEmpty) continue;
      if (!seen.add(normalized)) continue;
      final len = normalized.characters.length;
      if (out.length >= maxItems || usedChars + len > maxTotalChars) {
        continue;
      }
      out.add(normalized);
      usedChars += len;
    }
  }

  addPool(global);
  addPool(collection);
  addPool(book);
  return List<String>.unmodifiable(out);
}
