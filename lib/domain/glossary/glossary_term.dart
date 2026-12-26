import 'package:characters/characters.dart';

import 'term_type.dart';

enum GlossaryScope { global, book, collection }

enum GlossaryTermMode {
  fixed('fixed', '固定译名'),
  guidance('guidance', '译法建议');

  const GlossaryTermMode(this.id, this.label);

  final String id;
  final String label;

  static GlossaryTermMode fromId(String? raw) {
    final clean = raw?.trim().toLowerCase() ?? '';
    if (clean == 'guidance' || clean == '译法建议' || clean == '建议') {
      return GlossaryTermMode.guidance;
    }
    return GlossaryTermMode.fixed;
  }
}

/// Wildcard symbol used in glossary source aliases and error variants to refer
/// to the entry's base [GlossaryTerm.source] or [GlossaryTerm.target].
///
/// Chosen because `^` never appears in normal English/Chinese novel prose, is
/// safe in Excel/XLSX cells (unlike `=`/`+`/`-`), and is easy to type on both
/// desktop and mobile keyboards.
const String glossaryWildcardSymbol = '^';

/// Expands a glossary wildcard token where `^` represents [baseWord]:
/// - `'^'` -> `baseWord`
/// - `'^s'`, `'^ed'`, `"^'s"`, `'^们'` -> `'${baseWord}s'`, etc.
/// - `'re^'`, `'un^'`, `'老^'` -> `'re${baseWord}'`, etc.
/// - `'re^ing'`, `'老^们'` -> `'re${baseWord}ing'`, etc.
/// Tokens without `^` (including hyphens like `'-s'`, `'two-leg'`, `'self-'`)
/// are kept strictly literal.
String expandGlossaryWildcard(String rawToken, String baseWord) {
  final token = rawToken.trim();
  final base = baseWord.trim();
  if (token.isEmpty || base.isEmpty || !token.contains(glossaryWildcardSymbol)) {
    return token;
  }
  return token.replaceAll(glossaryWildcardSymbol, base);
}

class GlossaryTerm {
  const GlossaryTerm({
    required this.id,
    required this.bookId,
    required this.collectionId,
    required this.source,
    required this.target,
    required this.typeKey,
    required this.typeLabel,
    this.mode = GlossaryTermMode.fixed,
    this.groupName = '',
    required this.note,
    required this.priority,
    required this.active,
    required this.caseSensitive,
    required this.attributes,
    required this.createdAt,
    required this.updatedAt,
    this.sourceAliases = const <String>[],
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
  final GlossaryTermMode mode;
  /// Display-only glossary group name (never injected into translation prompts).
  final String groupName;
  final String note;
  final int priority;
  final bool active;
  final bool caseSensitive;
  final Map<String, String> attributes;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<String> sourceAliases;
  final List<String> variants;

  /// Repair count per wrong variant, shown in the glossary UI.
  final Map<String, int> variantHits;

  GlossaryScope get scope {
    if (bookId != null) return GlossaryScope.book;
    if (collectionId != null) return GlossaryScope.collection;
    return GlossaryScope.global;
  }

  bool get isGlobal => scope == GlossaryScope.global;
  bool get isGuidance => mode == GlossaryTermMode.guidance;

  /// Source aliases with `^` wildcard expanded against [source], deduplicated.
  List<String> get resolvedSourceAliases {
    if (sourceAliases.isEmpty) return const <String>[];
    final seen = <String>{};
    final out = <String>[];
    for (final raw in sourceAliases) {
      final expanded = expandGlossaryWildcard(raw, source);
      if (expanded.isNotEmpty && seen.add(expanded)) {
        out.add(expanded);
      }
    }
    return out;
  }

  /// Error variants with `^` wildcard expanded against [target], deduplicated.
  List<String> get resolvedVariants {
    if (variants.isEmpty) return const <String>[];
    final seen = <String>{};
    final out = <String>[];
    for (final raw in variants) {
      final expanded = expandGlossaryWildcard(raw, target);
      if (expanded.isNotEmpty && seen.add(expanded)) {
        out.add(expanded);
      }
    }
    return out;
  }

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
    'mode': mode.id,
    'note': note,
    'caseSensitive': caseSensitive,
    'attributes': <String, String>{
      for (final key in attributes.keys.toList()..sort())
        key: attributes[key]!,
    },
    'updatedAt': updatedAt.toIso8601String(),
    'sourceAliases': sourceAliases,
    'variants': variants,
  };

  GlossaryTerm copyWith({
    String? source,
    String? target,
    String? typeKey,
    String? typeLabel,
    GlossaryTermMode? mode,
    String? groupName,
    String? note,
    int? priority,
    bool? active,
    bool? caseSensitive,
    Map<String, String>? attributes,
    List<String>? sourceAliases,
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
      mode: mode ?? this.mode,
      groupName: groupName ?? this.groupName,
      note: note ?? this.note,
      priority: priority ?? this.priority,
      active: active ?? this.active,
      caseSensitive: caseSensitive ?? this.caseSensitive,
      attributes: attributes ?? this.attributes,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      sourceAliases: sourceAliases ?? this.sourceAliases,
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
    this.mode = GlossaryTermMode.fixed,
    this.groupName = '',
    this.note = '',
    this.priority = 0,
    this.active = true,
    this.caseSensitive = true,
    this.attributes = const <String, String>{},
    this.sourceAliases = const <String>[],
    this.variants = const <String>[],
  });

  final String source;
  final String target;
  final String typeKey;
  final String typeLabel;
  final GlossaryScope scope;
  final GlossaryTermMode mode;
  final String groupName;
  final String note;
  final int priority;
  final bool active;
  final bool caseSensitive;
  final Map<String, String> attributes;
  final List<String> sourceAliases;
  final List<String> variants;
}

class GlossaryDefaults {
  const GlossaryDefaults({
    this.typeKey = 'character',
    this.caseSensitive = true,
    this.active = true,
    this.scope = GlossaryScope.book,
  });

  final String typeKey;
  final bool caseSensitive;
  final bool active;
  final GlossaryScope scope;

  GlossaryDefaults copyWith({
    String? typeKey,
    bool? caseSensitive,
    bool? active,
    GlossaryScope? scope,
  }) {
    return GlossaryDefaults(
      typeKey: typeKey ?? this.typeKey,
      caseSensitive: caseSensitive ?? this.caseSensitive,
      active: active ?? this.active,
      scope: scope ?? this.scope,
    );
  }
}

class GlossaryAttributeOptionDef {
  const GlossaryAttributeOptionDef({
    required this.label,
    this.defaultValue = '',
  });

  final String label;
  final String defaultValue;
}

/// Complete per-book "类型与选项设置" snapshot used for template/data
/// import & export.
class GlossaryBookSettingsSnapshot {
  const GlossaryBookSettingsSnapshot({
    this.defaults = const GlossaryDefaults(),
    this.defaultTypeLabel = '角色名',
    this.customTypes = const <String>[],
    this.optionsByTypeLabel = const <String, List<GlossaryAttributeOptionDef>>{},
  });

  final GlossaryDefaults defaults;
  final String defaultTypeLabel;
  final List<String> customTypes;
  final Map<String, List<GlossaryAttributeOptionDef>> optionsByTypeLabel;
}
