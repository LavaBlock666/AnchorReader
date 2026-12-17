import 'package:uuid/uuid.dart';

import '../../core/db/app_database.dart';
import '../../domain/translation/translation_preference.dart';

/// Persists global, collection-level, and book-level translation preferences
/// in `AppSettings` without modifying SQLite schema.
class TranslationPreferencesRepository {
  TranslationPreferencesRepository(this._db);

  final AppDatabase _db;
  static const _uuid = Uuid();

  static const String globalKey = 'translation_prefs.global';

  static String collectionKey(String collectionId) =>
      'translation_prefs.collection.$collectionId';

  static String bookKey(String bookId) => 'translation_prefs.book.$bookId';

  String? _keyForScope(
    TranslationPreferenceScope scope, {
    String? bookId,
    String? collectionId,
  }) {
    switch (scope) {
      case TranslationPreferenceScope.global:
        return globalKey;
      case TranslationPreferenceScope.collection:
        if (collectionId == null || collectionId.isEmpty) return null;
        return collectionKey(collectionId);
      case TranslationPreferenceScope.book:
        if (bookId == null || bookId.isEmpty) return null;
        return bookKey(bookId);
    }
  }

  Future<TranslationPreferencesData> loadForBook(
    String bookId, {
    String? collectionId,
  }) async {
    final effectiveCollectionId =
        collectionId ?? (await _db.bookById(bookId))?.collectionId;
    final globalRaw = await _db.setting(globalKey);
    final collectionRaw = effectiveCollectionId == null
        ? null
        : await _db.setting(collectionKey(effectiveCollectionId));
    final bookRaw = await _db.setting(bookKey(bookId));
    return TranslationPreferencesData(
      global: TranslationPreferenceItem.decodeList(
        globalRaw,
        fallbackScope: TranslationPreferenceScope.global,
      ),
      collection: TranslationPreferenceItem.decodeList(
        collectionRaw,
        fallbackScope: TranslationPreferenceScope.collection,
      ),
      book: TranslationPreferenceItem.decodeList(
        bookRaw,
        fallbackScope: TranslationPreferenceScope.book,
      ),
    );
  }

  Stream<TranslationPreferencesData> watchForBook(
    String bookId, {
    String? collectionId,
  }) {
    final bKey = bookKey(bookId);
    final cKey = collectionId == null ? null : collectionKey(collectionId);
    return _db.watchAllSettings().map(
      (all) => TranslationPreferencesData(
        global: TranslationPreferenceItem.decodeList(
          all[globalKey],
          fallbackScope: TranslationPreferenceScope.global,
        ),
        collection: TranslationPreferenceItem.decodeList(
          cKey == null ? null : all[cKey],
          fallbackScope: TranslationPreferenceScope.collection,
        ),
        book: TranslationPreferenceItem.decodeList(
          all[bKey],
          fallbackScope: TranslationPreferenceScope.book,
        ),
      ),
    );
  }

  Future<List<TranslationPreferenceItem>> _loadScopeList(
    String key,
    TranslationPreferenceScope scope,
  ) async {
    final raw = await _db.setting(key);
    return TranslationPreferenceItem.decodeList(
      raw,
      fallbackScope: scope,
    ).toList();
  }

  Future<void> _saveScopeList(
    String key,
    List<TranslationPreferenceItem> items,
  ) async {
    if (items.isEmpty) {
      await (_db.delete(_db.appSettings)..where((s) => s.key.equals(key)))
          .go();
    } else {
      await _db.setSetting(key, TranslationPreferenceItem.encodeList(items));
    }
  }

  Future<TranslationPreferenceItem?> upsertItem({
    required TranslationPreferenceScope scope,
    String? id,
    required String text,
    bool enabled = true,
    String? bookId,
    String? collectionId,
    TranslationPreferenceScope? previousScope,
  }) async {
    final trimmed = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (trimmed.isEmpty) return null;
    final key = _keyForScope(
      scope,
      bookId: bookId,
      collectionId: collectionId,
    );
    if (key == null) return null;

    if (id != null && previousScope != null && previousScope != scope) {
      await deleteItem(
        scope: previousScope,
        id: id,
        bookId: bookId,
        collectionId: collectionId,
      );
    }

    final list = await _loadScopeList(key, scope);
    final now = DateTime.now().millisecondsSinceEpoch;
    final effectiveId = (id != null && id.isNotEmpty) ? id : _uuid.v4();
    final nextItem = TranslationPreferenceItem(
      id: effectiveId,
      text: trimmed,
      enabled: enabled,
      scope: scope,
      updatedAt: now,
    );

    final idx = list.indexWhere((e) => e.id == effectiveId);
    if (idx >= 0) {
      list[idx] = nextItem;
    } else {
      list.add(nextItem);
    }
    await _saveScopeList(key, list);
    return nextItem;
  }

  Future<void> toggleItem({
    required TranslationPreferenceScope scope,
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
    final list = await _loadScopeList(key, scope);
    final idx = list.indexWhere((e) => e.id == id);
    if (idx < 0) return;
    list[idx] = list[idx].copyWith(
      enabled: enabled,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    await _saveScopeList(key, list);
  }

  Future<void> deleteItem({
    required TranslationPreferenceScope scope,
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
    final list = await _loadScopeList(key, scope);
    list.removeWhere((e) => e.id == id);
    await _saveScopeList(key, list);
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
