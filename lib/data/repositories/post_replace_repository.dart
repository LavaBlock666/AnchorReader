import 'package:uuid/uuid.dart';

import '../../core/db/app_database.dart';
import '../../domain/translation/post_replace_rules.dart';

/// Persists lossless book- and collection-level post-processing replacement
/// rules and exclude-source words in `AppSettings` (zero DB migration).
class PostReplaceRepository {
  PostReplaceRepository(this._db);

  final AppDatabase _db;
  static const _uuid = Uuid();

  static String collectionKey(String collectionId) =>
      'post_replace.collection.$collectionId';

  static String bookKey(String bookId) => 'post_replace.book.$bookId';

  String? _keyForScope(
    PostReplaceScope scope, {
    String? bookId,
    String? collectionId,
  }) {
    switch (scope) {
      case PostReplaceScope.collection:
        if (collectionId == null || collectionId.isEmpty) return null;
        return collectionKey(collectionId);
      case PostReplaceScope.book:
        if (bookId == null || bookId.isEmpty) return null;
        return bookKey(bookId);
    }
  }

  Future<PostReplaceBundle> loadForBook(
    String bookId, {
    String? collectionId,
  }) async {
    final effectiveCollectionId =
        collectionId ?? (await _db.bookById(bookId))?.collectionId;
    final colRaw = effectiveCollectionId == null
        ? null
        : await _db.setting(collectionKey(effectiveCollectionId));
    final bookRaw = await _db.setting(bookKey(bookId));
    return PostReplaceBundle(
      collection: PostReplaceScopeData.decode(
        colRaw,
        fallbackScope: PostReplaceScope.collection,
      ),
      book: PostReplaceScopeData.decode(
        bookRaw,
        fallbackScope: PostReplaceScope.book,
      ),
    );
  }

  Stream<PostReplaceBundle> watchForBook(
    String bookId, {
    String? collectionId,
  }) {
    final bKey = bookKey(bookId);
    final cKey = collectionId == null ? null : collectionKey(collectionId);
    return _db.watchAllSettings().map(
      (all) => PostReplaceBundle(
        collection: PostReplaceScopeData.decode(
          cKey == null ? null : all[cKey],
          fallbackScope: PostReplaceScope.collection,
        ),
        book: PostReplaceScopeData.decode(
          all[bKey],
          fallbackScope: PostReplaceScope.book,
        ),
      ),
    );
  }

  Future<PostReplaceScopeData> _loadScope(
    String key,
    PostReplaceScope scope,
  ) async {
    return PostReplaceScopeData.decode(
      await _db.setting(key),
      fallbackScope: scope,
    );
  }

  Future<void> _saveScope(String key, PostReplaceScopeData data) async {
    if (data.isEmpty) {
      await (_db.delete(_db.appSettings)..where((s) => s.key.equals(key)))
          .go();
    } else {
      await _db.setSetting(key, data.encode());
    }
  }

  Future<PostReplaceRule?> upsertRule({
    required PostReplaceScope scope,
    String? id,
    required String from,
    required String to,
    bool enabled = true,
    String? bookId,
    String? collectionId,
    PostReplaceScope? previousScope,
  }) async {
    final cleanFrom = from.trim();
    if (cleanFrom.isEmpty) return null;
    final key = _keyForScope(
      scope,
      bookId: bookId,
      collectionId: collectionId,
    );
    if (key == null) return null;

    if (id != null && previousScope != null && previousScope != scope) {
      await deleteRule(
        scope: previousScope,
        id: id,
        bookId: bookId,
        collectionId: collectionId,
      );
    }

    final current = await _loadScope(key, scope);
    final rules = List<PostReplaceRule>.from(current.rules);
    final now = DateTime.now().millisecondsSinceEpoch;
    final effectiveId = (id != null && id.isNotEmpty) ? id : _uuid.v4();
    final nextRule = PostReplaceRule(
      id: effectiveId,
      from: cleanFrom,
      to: to,
      enabled: enabled,
      scope: scope,
      updatedAt: now,
    );

    final idx = rules.indexWhere((r) => r.id == effectiveId);
    if (idx >= 0) {
      rules[idx] = nextRule;
    } else {
      final dupIdx = rules.indexWhere((r) => r.from.trim() == cleanFrom);
      if (dupIdx >= 0) {
        rules[dupIdx] = nextRule.copyWith(id: rules[dupIdx].id);
      } else {
        rules.add(nextRule);
      }
    }
    await _saveScope(key, current.copyWith(rules: rules));
    return nextRule;
  }

  Future<void> toggleRule({
    required PostReplaceScope scope,
    required String id,
    required bool enabled,
    String? bookId,
    String? collectionId,
  }) async {
    final key = _keyForScope(
      scope,
      bookId: bookId,
      collectionId: collectionId,
    );
    if (key == null) return;
    final current = await _loadScope(key, scope);
    final rules = List<PostReplaceRule>.from(current.rules);
    final idx = rules.indexWhere((r) => r.id == id);
    if (idx < 0) return;
    rules[idx] = rules[idx].copyWith(
      enabled: enabled,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    await _saveScope(key, current.copyWith(rules: rules));
  }

  Future<void> deleteRule({
    required PostReplaceScope scope,
    required String id,
    String? bookId,
    String? collectionId,
  }) async {
    final key = _keyForScope(
      scope,
      bookId: bookId,
      collectionId: collectionId,
    );
    if (key == null) return;
    final current = await _loadScope(key, scope);
    final rules = current.rules.where((r) => r.id != id).toList();
    await _saveScope(key, current.copyWith(rules: rules));
  }

  Future<void> setExcludeSourceWords({
    required PostReplaceScope scope,
    required List<String> words,
    String? bookId,
    String? collectionId,
  }) async {
    final key = _keyForScope(
      scope,
      bookId: bookId,
      collectionId: collectionId,
    );
    if (key == null) return;
    final current = await _loadScope(key, scope);
    final cleaned = PostReplaceScopeData.parseExcludeWords(words.join('|'));
    await _saveScope(key, current.copyWith(excludeSourceWords: cleaned));
  }

  Future<void> saveSubjectPack({
    required PostReplaceScope scope,
    required SubjectReplacePack? pack,
    String? bookId,
    String? collectionId,
  }) async {
    final key = _keyForScope(
      scope,
      bookId: bookId,
      collectionId: collectionId,
    );
    if (key == null) return;
    final current = await _loadScope(key, scope);
    if (pack == null || (!pack.enabled && !pack.isConfigured)) {
      await _saveScope(key, current.copyWith(clearSubjectPack: true));
    } else {
      await _saveScope(key, current.copyWith(subjectPack: pack));
    }
  }

  Future<void> deleteForBook(String bookId) async {
    final key = bookKey(bookId);
    await (_db.delete(_db.appSettings)..where((s) => s.key.equals(key))).go();
  }

  Future<void> deleteForCollection(String collectionId) async {
    final key = collectionKey(collectionId);
    await (_db.delete(_db.appSettings)..where((s) => s.key.equals(key))).go();
  }
}
