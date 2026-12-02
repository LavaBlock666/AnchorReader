import 'package:characters/characters.dart';

import 'term_type.dart';

enum GlossaryScope { global, book, collection }

class GlossaryTerm {
  const GlossaryTerm({
    required this.id,
    required this.bookId,
    required this.collectionId,
    required this.source,
    required this.target,
    required this.typeKey,
    required this.typeLabel,
    required this.note,
    required this.priority,
    required this.active,
    required this.caseSensitive,
    required this.attributes,
    required this.createdAt,
    required this.updatedAt,
    this.variants = const <String>[],
    this.variantHits = const <String, int>{},
  });

  final String id;
  final String? bookId;
  final String? collectionId;
  final String source;
  final String target;
  final String typeKey;
  final String typeLabel;
  final String note;
  final int priority;
  final bool active;
  final bool caseSensitive;
  final Map<String, String> attributes;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<String> variants;

  /// Repair count per wrong variant, shown in the glossary UI.
  final Map<String, int> variantHits;

  GlossaryScope get scope {
    if (bookId != null) return GlossaryScope.book;
    if (collectionId != null) return GlossaryScope.collection;
    return GlossaryScope.global;
  }

  bool get isGlobal => scope == GlossaryScope.global;

  String get scopeLabel => switch (scope) {
    GlossaryScope.book => '本书',
    GlossaryScope.collection => '本合集',
    GlossaryScope.global => '全局（旧）',
  };

  List<MapEntry<String, String>> get visibleAttributes => attributes.entries
      .where((entry) => entry.value.trim().isNotEmpty)
      .toList(growable: false);

  String get attributeSummary => visibleAttributes
      .map((entry) => '${attributeLabelFor(entry.key)}：${entry.value}')
      .join(' · ');

  String promptLine({int maxChars = 150}) {
    final buffer = StringBuffer('[$typeLabel] $source => $target');
    for (final entry in visibleAttributes) {
      buffer.write(' | ${attributeLabelFor(entry.key)}=${entry.value.trim()}');
    }
    if (note.trim().isNotEmpty) {
      buffer.write(' | ${note.trim()}');
    }
    final line = buffer.toString();
    if (line.characters.length <= maxChars) return line;
    return line.characters.take(maxChars).toString();
  }

  Map<String, Object?> fingerprintJson() => <String, Object?>{
    'id': id,
    'bookId': bookId,
    'collectionId': collectionId,
    'source': source,
    'target': target,
    'typeKey': typeKey,
    'note': note,
    'caseSensitive': caseSensitive,
    'attributes': <String, String>{
      for (final key in attributes.keys.toList()..sort())
        key: attributes[key]!,
    },
    'updatedAt': updatedAt.toIso8601String(),
    'variants': variants,
  };

  GlossaryTerm copyWith({
    String? source,
    String? target,
    String? typeKey,
    String? typeLabel,
    String? note,
    int? priority,
    bool? active,
    bool? caseSensitive,
    Map<String, String>? attributes,
    List<String>? variants,
    Map<String, int>? variantHits,
    DateTime? updatedAt,
  }) {
    return GlossaryTerm(
      id: id,
      bookId: bookId,
      collectionId: collectionId,
      source: source ?? this.source,
      target: target ?? this.target,
      typeKey: typeKey ?? this.typeKey,
      typeLabel: typeLabel ?? this.typeLabel,
      note: note ?? this.note,
      priority: priority ?? this.priority,
      active: active ?? this.active,
      caseSensitive: caseSensitive ?? this.caseSensitive,
      attributes: attributes ?? this.attributes,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      variants: variants ?? this.variants,
      variantHits: variantHits ?? this.variantHits,
    );
  }
}

class GlossaryTermDraft {
  const GlossaryTermDraft({
    required this.source,
    required this.target,
    required this.typeKey,
    required this.typeLabel,
    required this.scope,
    this.note = '',
    this.priority = 0,
    this.active = true,
    this.caseSensitive = false,
    this.attributes = const <String, String>{},
    this.variants = const <String>[],
  });

  final String source;
  final String target;
  final String typeKey;
  final String typeLabel;
  final GlossaryScope scope;
  final String note;
  final int priority;
  final bool active;
  final bool caseSensitive;
  final Map<String, String> attributes;
  final List<String> variants;
}
