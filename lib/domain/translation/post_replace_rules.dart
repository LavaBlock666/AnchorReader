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

  bool get isSingleCharFrom => from.trim().characters.length == 1;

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

class PostReplaceScopeData {
  const PostReplaceScopeData({
    this.rules = const <PostReplaceRule>[],
    this.excludeSourceWords = const <String>[],
  });

  static const empty = PostReplaceScopeData();

  final List<PostReplaceRule> rules;
  final List<String> excludeSourceWords;

  bool get isEmpty => rules.isEmpty && excludeSourceWords.isEmpty;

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
  }) {
    return PostReplaceScopeData(
      rules: rules ?? this.rules,
      excludeSourceWords: excludeSourceWords ?? this.excludeSourceWords,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'rules': [for (final r in rules) r.toJson()],
    'excludeSourceWords': excludeSourceWords,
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
    return PostReplaceScopeData(
      rules: List<PostReplaceRule>.unmodifiable(rules),
      excludeSourceWords: List<String>.unmodifiable(excludes),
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

  /// Merges active rules (`collection` then `book` so book rules override
  /// identical `from` keys), keeping only enabled non-empty entries sorted by
  /// longest `from` first.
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
  final activeRules = bundle.composeActiveRules();
  if (activeRules.isEmpty) return translated;

  final excludes = bundle.composeExcludeSourceWords();
  if (sourceMatchesExcludeWords(sourceText, excludes)) {
    return translated;
  }

  final replaceMap = <String, String>{
    for (final r in activeRules) r.from.trim(): r.to,
  };
  final pattern = RegExp(
    activeRules.map((r) => RegExp.escape(r.from.trim())).join('|'),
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
