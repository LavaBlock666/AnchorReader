import 'dart:convert';

import 'package:characters/characters.dart';

enum PostReplaceScope {
  collection('collection', '本合集'),
  book('book', '本书');

  const PostReplaceScope(this.id, this.label);

  final String id;
  final String label;

  static PostReplaceScope fromId(String? raw) {
    final clean = (raw ?? '').trim().toLowerCase();
    if (clean == collection.id || clean == collection.label || clean == '合集') {
      return PostReplaceScope.collection;
    }
    return PostReplaceScope.book;
  }
}

class PostReplaceRule {
  const PostReplaceRule({
    required this.id,
    required this.from,
    required this.to,
    this.enabled = true,
    this.scope = PostReplaceScope.book,
    this.updatedAt = 0,
  });

  final String id;
  final String from;
  final String to;
  final bool enabled;
  final PostReplaceScope scope;
  final int updatedAt;

  bool get isSingleCharFrom =>
      fromTokens.any((token) => token.characters.length == 1);

  /// Expands multi-source `|` syntax (e.g. `其他人|别人` -> `['其他人', '别人']`).
  List<String> get fromTokens {
    final out = <String>[];
    final seen = <String>{};
    for (final part in from.split(RegExp(r'[|｜]'))) {
      final clean = part.trim();
      if (clean.isEmpty) continue;
      if (seen.add(clean)) out.add(clean);
    }
    return out;
  }

  PostReplaceRule copyWith({
    String? id,
    String? from,
    String? to,
    bool? enabled,
    PostReplaceScope? scope,
    int? updatedAt,
  }) {
    return PostReplaceRule(
      id: id ?? this.id,
      from: from ?? this.from,
      to: to ?? this.to,
      enabled: enabled ?? this.enabled,
      scope: scope ?? this.scope,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'from': from,
    'to': to,
    'enabled': enabled,
    'scope': scope.id,
    'updatedAt': updatedAt,
  };

  static PostReplaceRule? fromJson(
    Object? raw, {
    PostReplaceScope fallbackScope = PostReplaceScope.book,
  }) {
    if (raw is! Map) return null;
    final id = (raw['id'] as String?)?.trim() ?? '';
    final from = (raw['from'] as String?)?.trim() ?? '';
    if (from.isEmpty) return null;
    final to = (raw['to'] as String?) ?? '';
    final enabled = raw['enabled'] != false;
    final scope = raw['scope'] is String
        ? PostReplaceScope.fromId(raw['scope'] as String)
        : fallbackScope;
    final updatedAt = (raw['updatedAt'] as num?)?.toInt() ?? 0;
    return PostReplaceRule(
      id: id.isNotEmpty ? id : 'pr_${from.hashCode}_$updatedAt',
      from: from,
      to: to,
      enabled: enabled,
      scope: scope,
      updatedAt: updatedAt,
    );
  }

  static String encodeList(List<PostReplaceRule> rules) =>
      jsonEncode([for (final r in rules) r.toJson()]);

  static List<PostReplaceRule> decodeList(
    String? raw, {
    PostReplaceScope fallbackScope = PostReplaceScope.book,
  }) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) return const <PostReplaceRule>[];
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is! List) return const <PostReplaceRule>[];
      final out = <PostReplaceRule>[];
      for (final entry in decoded) {
        final item = fromJson(entry, fallbackScope: fallbackScope);
        if (item != null) out.add(item);
      }
      return List<PostReplaceRule>.unmodifiable(out);
    } catch (_) {
      return const <PostReplaceRule>[];
    }
  }
}

const List<String> defaultHumanExcludeSourceWords = <String>[
  'human',
  'humans',
  'man',
  'woman',
  'person',
  'people',
];

class SubjectReplaceSubItem {
  const SubjectReplaceSubItem({
    required this.key,
    required this.label,
    required this.from,
    required this.to,
    required this.enabled,
  });

  final String key;
  final String label;
  final String from;
  final String to;
  final bool enabled;
}

/// Collapsible high-level replacement pack that maps generic Chinese human
/// references to a book's chosen subject noun + classifier without forcing
/// readers to type 6 separate rules manually.
class SubjectReplacePack {
  const SubjectReplacePack({
    this.enabled = false,
    this.noun = '',
    this.classifier = '个',
    this.disabledKeys = defaultDisabledKeys,
  });

  static const List<String> defaultDisabledKeys = <String>['people'];
  static const SubjectReplacePack empty = SubjectReplacePack();

  final bool enabled;
  final String noun;
  final String classifier;
  final List<String> disabledKeys;

  bool get isConfigured => noun.trim().isNotEmpty;
  bool get isActive => enabled && isConfigured;

  String get effectiveClassifier =>
      classifier.trim().isEmpty ? '个' : classifier.trim();

  List<SubjectReplaceSubItem> expandItems() {
    final targetNoun = noun.trim();
    if (targetNoun.isEmpty) return const <SubjectReplaceSubItem>[];
    final cls = effectiveClassifier;
    final disabled = disabledKeys.toSet();
    return <SubjectReplaceSubItem>[
      SubjectReplaceSubItem(
        key: 'others',
        label: '其他人|别人 → 其他$targetNoun',
        from: '其他人|别人',
        to: '其他$targetNoun',
        enabled: !disabled.contains('others'),
      ),
      SubjectReplaceSubItem(
        key: 'you_each',
        label: '你们每个人 → 你们',
        from: '你们每个人',
        to: '你们',
        enabled: !disabled.contains('you_each'),
      ),
      SubjectReplaceSubItem(
        key: 'each',
        label: '每个人 → 每$cls$targetNoun',
        from: '每个人',
        to: '每$cls$targetNoun',
        enabled: !disabled.contains('each'),
      ),
      SubjectReplaceSubItem(
        key: 'nobody',
        label: '没有人 → 没有$targetNoun',
        from: '没有人',
        to: '没有$targetNoun',
        enabled: !disabled.contains('nobody'),
      ),
      SubjectReplaceSubItem(
        key: 'everyone',
        label: '所有人 → 所有$targetNoun',
        from: '所有人',
        to: '所有$targetNoun',
        enabled: !disabled.contains('everyone'),
      ),
      SubjectReplaceSubItem(
        key: 'people',
        label: '人们 → $targetNoun群',
        from: '人们',
        to: '$targetNoun群',
        enabled: !disabled.contains('people'),
      ),
    ];
  }

  int get activeSubRuleCount => expandItems().where((i) => i.enabled).length;

  SubjectReplacePack copyWith({
    bool? enabled,
    String? noun,
    String? classifier,
    List<String>? disabledKeys,
  }) {
    return SubjectReplacePack(
      enabled: enabled ?? this.enabled,
      noun: noun ?? this.noun,
      classifier: classifier ?? this.classifier,
      disabledKeys: disabledKeys ?? this.disabledKeys,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'enabled': enabled,
    'noun': noun,
    'classifier': classifier,
    'disabledKeys': disabledKeys,
  };

  static SubjectReplacePack? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final noun = (raw['noun'] as String?)?.trim() ?? '';
    final enabled = raw['enabled'] == true;
    final classifierRaw = (raw['classifier'] as String?)?.trim() ?? '';
    final rawDisabled = raw['disabledKeys'];
    final disabledKeys = rawDisabled is List
        ? rawDisabled
              .map((e) => '$e'.trim())
              .where((e) => e.isNotEmpty)
              .toList(growable: false)
        : defaultDisabledKeys;
    if (noun.isEmpty && !enabled) return null;
    return SubjectReplacePack(
      enabled: enabled,
      noun: noun,
      classifier: classifierRaw.isEmpty ? '个' : classifierRaw,
      disabledKeys: List<String>.unmodifiable(disabledKeys),
    );
  }
}

class PostReplaceScopeData {
  const PostReplaceScopeData({
    this.rules = const <PostReplaceRule>[],
    this.excludeSourceWords = const <String>[],
    this.subjectPack,
  });

  static const empty = PostReplaceScopeData();

  final List<PostReplaceRule> rules;
  final List<String> excludeSourceWords;
  final SubjectReplacePack? subjectPack;

  bool get isEmpty =>
      rules.isEmpty &&
      excludeSourceWords.isEmpty &&
      (subjectPack == null || !subjectPack!.isConfigured);

  static List<String> parseExcludeWords(String raw) {
    if (raw.trim().isEmpty) return const <String>[];
    final seen = <String>{};
    final out = <String>[];
    for (final part in raw.split(RegExp(r'[|｜,，;\n]'))) {
      final clean = part.trim();
      if (clean.isEmpty) continue;
      if (seen.add(clean.toLowerCase())) {
        out.add(clean);
      }
    }
    return List<String>.unmodifiable(out);
  }

  PostReplaceScopeData copyWith({
    List<PostReplaceRule>? rules,
    List<String>? excludeSourceWords,
    SubjectReplacePack? subjectPack,
    bool clearSubjectPack = false,
  }) {
    return PostReplaceScopeData(
      rules: rules ?? this.rules,
      excludeSourceWords: excludeSourceWords ?? this.excludeSourceWords,
      subjectPack: clearSubjectPack ? null : (subjectPack ?? this.subjectPack),
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'rules': [for (final r in rules) r.toJson()],
    'excludeSourceWords': excludeSourceWords,
    if (subjectPack != null) 'subjectPack': subjectPack!.toJson(),
  };

  String encode() => jsonEncode(toJson());

  static PostReplaceScopeData fromJson(
    Object? raw, {
    PostReplaceScope fallbackScope = PostReplaceScope.book,
  }) {
    if (raw is! Map) return empty;
    final rawRules = raw['rules'];
    final rules = <PostReplaceRule>[];
    if (rawRules is List) {
      for (final item in rawRules) {
        final parsed = PostReplaceRule.fromJson(
          item,
          fallbackScope: fallbackScope,
        );
        if (parsed != null) rules.add(parsed);
      }
    }
    final rawExcludes = raw['excludeSourceWords'];
    final excludes = <String>[];
    final seen = <String>{};
    if (rawExcludes is List) {
      for (final item in rawExcludes) {
        final clean = '$item'.trim();
        if (clean.isNotEmpty && seen.add(clean.toLowerCase())) {
          excludes.add(clean);
        }
      }
    } else if (rawExcludes is String) {
      excludes.addAll(parseExcludeWords(rawExcludes));
    }
    final subjectPack = SubjectReplacePack.fromJson(raw['subjectPack']);
    return PostReplaceScopeData(
      rules: List<PostReplaceRule>.unmodifiable(rules),
      excludeSourceWords: List<String>.unmodifiable(excludes),
      subjectPack: subjectPack,
    );
  }

  static PostReplaceScopeData decode(
    String? raw, {
    PostReplaceScope fallbackScope = PostReplaceScope.book,
  }) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) return empty;
    try {
      return fromJson(jsonDecode(trimmed), fallbackScope: fallbackScope);
    } catch (_) {
      return empty;
    }
  }
}

class PostReplaceBundle {
  const PostReplaceBundle({
    this.collection = PostReplaceScopeData.empty,
    this.book = PostReplaceScopeData.empty,
  });

  static const empty = PostReplaceBundle();

  final PostReplaceScopeData collection;
  final PostReplaceScopeData book;

  bool get isEmpty => collection.isEmpty && book.isEmpty;

  /// Expands active rules (`collection` subject pack -> `book` subject pack ->
  /// `collection` explicit rules -> `book` explicit rules), splitting multi-source
  /// `|` tokens into flat `(from, to)` pairs sorted longest-`from`-first.
  List<({String from, String to})> composeActivePairs() {
    final byFrom = <String, String>{};

    void addSubjectPack(SubjectReplacePack? pack) {
      if (pack == null || !pack.isActive) return;
      for (final item in pack.expandItems()) {
        if (!item.enabled) continue;
        for (final token in item.from.split(RegExp(r'[|｜]'))) {
          final clean = token.trim();
          if (clean.isNotEmpty) byFrom[clean] = item.to;
        }
      }
    }

    void addExplicitRules(List<PostReplaceRule> rules) {
      for (final rule in rules) {
        for (final token in rule.fromTokens) {
          if (rule.enabled) {
            byFrom[token] = rule.to;
          } else {
            byFrom.remove(token);
          }
        }
      }
    }

    addSubjectPack(collection.subjectPack);
    addSubjectPack(book.subjectPack);
    addExplicitRules(collection.rules);
    addExplicitRules(book.rules);

    final pairs = [
      for (final e in byFrom.entries) (from: e.key, to: e.value),
    ]..sort((a, b) => b.from.length.compareTo(a.from.length));
    return pairs;
  }

  /// Backward-compatible view of active explicit rules (longest-first).
  List<PostReplaceRule> composeActiveRules() {
    final byFrom = <String, PostReplaceRule>{};
    for (final rule in collection.rules) {
      final key = rule.from.trim();
      if (key.isEmpty) continue;
      byFrom[key] = rule;
    }
    for (final rule in book.rules) {
      final key = rule.from.trim();
      if (key.isEmpty) continue;
      byFrom[key] = rule;
    }
    final active = byFrom.values
        .where((r) => r.enabled && r.from.trim().isNotEmpty)
        .toList()
      ..sort((a, b) => b.from.trim().length.compareTo(a.from.trim().length));
    return active;
  }

  /// Union of exclude source words across collection and book, deduplicated
  /// case-insensitively.
  List<String> composeExcludeSourceWords() {
    final seen = <String>{};
    final out = <String>[];
    for (final word in <String>[
      ...collection.excludeSourceWords,
      ...book.excludeSourceWords,
    ]) {
      final clean = word.trim();
      if (clean.isEmpty) continue;
      if (seen.add(clean.toLowerCase())) {
        out.add(clean);
      }
    }
    return out;
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'collection': collection.toJson(),
    'book': book.toJson(),
  };

  factory PostReplaceBundle.fromJson(Object? raw) {
    if (raw is! Map) return empty;
    return PostReplaceBundle(
      collection: PostReplaceScopeData.fromJson(
        raw['collection'],
        fallbackScope: PostReplaceScope.collection,
      ),
      book: PostReplaceScopeData.fromJson(
        raw['book'],
        fallbackScope: PostReplaceScope.book,
      ),
    );
  }
}

final RegExp _asciiTokenRegex = RegExp(r"^[A-Za-z0-9_'\-]+$");
final RegExp _inlineHtmlTagRegex = RegExp(r'</?(?:i|b)>', caseSensitive: false);

bool sourceMatchesExcludeWords(String sourceText, List<String> excludeWords) {
  final src = sourceText.trim();
  if (src.isEmpty || excludeWords.isEmpty) return false;
  final srcLower = src.toLowerCase();
  for (final raw in excludeWords) {
    final token = raw.trim();
    if (token.isEmpty) continue;
    if (_asciiTokenRegex.hasMatch(token)) {
      final re = RegExp(
        r'\b' + RegExp.escape(token) + r'\b',
        caseSensitive: false,
      );
      if (re.hasMatch(src)) return true;
    } else if (srcLower.contains(token.toLowerCase())) {
      return true;
    }
  }
  return false;
}

/// Lossless, single-pass, non-cascading post-replace over translated text.
///
/// - Skips replacement entirely if [sourceText] matches any exclude word.
/// - Matches longest `from` token first in a single alternation regex pass so
///   replacement outputs never cascade into subsequent rules.
/// - Applies replacement strictly outside `<i>`/`<b>` inline format tags.
String applyPostReplaceRules({
  required String translated,
  required String sourceText,
  required PostReplaceBundle bundle,
}) {
  if (translated.isEmpty || bundle.isEmpty) return translated;
  final activePairs = bundle.composeActivePairs();
  if (activePairs.isEmpty) return translated;

  final excludes = bundle.composeExcludeSourceWords();
  if (sourceMatchesExcludeWords(sourceText, excludes)) {
    return translated;
  }

  final replaceMap = <String, String>{
    for (final pair in activePairs) pair.from: pair.to,
  };
  final pattern = RegExp(
    activePairs.map((pair) => RegExp.escape(pair.from)).join('|'),
  );

  String replacePlain(String segment) {
    if (segment.isEmpty) return segment;
    return segment.replaceAllMapped(
      pattern,
      (m) => replaceMap[m.group(0)!] ?? m.group(0)!,
    );
  }

  if (!translated.contains('<')) {
    return replacePlain(translated);
  }

  final out = StringBuffer();
  var cursor = 0;
  for (final match in _inlineHtmlTagRegex.allMatches(translated)) {
    if (match.start > cursor) {
      out.write(replacePlain(translated.substring(cursor, match.start)));
    }
    out.write(match.group(0));
    cursor = match.end;
  }
  if (cursor < translated.length) {
    out.write(replacePlain(translated.substring(cursor)));
  }
  return out.toString();
}
