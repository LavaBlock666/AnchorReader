import 'package:drift/drift.dart';

import '../../core/db/app_database.dart';
import '../../domain/translation/worldbook_config.dart';

/// Persists collection-level and book-level worldbook background settings in
/// `AppSettings` without altering SQLite schema.
class WorldbookRepository {
  WorldbookRepository(this._db);

  final AppDatabase _db;

  static String bookKey(String bookId) => 'worldbook.book.$bookId';

  static String collectionKey(String collectionId) =>
      'worldbook.collection.$collectionId';

  static String enabledKey(String bookId) => 'worldbook.enabled.book.$bookId';

  Future<WorldbookData> loadForBook(
    String bookId, {
    String? collectionId,
  }) async {
    final effectiveCollectionId =
        collectionId ?? (await _db.bookById(bookId))?.collectionId;
    final bookText = await _db.setting(bookKey(bookId)) ?? '';
    final collectionText = effectiveCollectionId == null
        ? ''
        : (await _db.setting(collectionKey(effectiveCollectionId)) ?? '');
    final rawEnabled = await _db.setting(enabledKey(bookId));
    return WorldbookData(
      bookText: bookText,
      collectionText: collectionText,
      enabledForBook: rawEnabled != '0',
    );
  }

  Stream<WorldbookData> watchForBook(
    String bookId, {
    String? collectionId,
  }) {
    final bKey = bookKey(bookId);
    final eKey = enabledKey(bookId);
    final cKey = collectionId == null ? null : collectionKey(collectionId);
    return _db.watchAllSettings().map(
      (all) => WorldbookData(
        bookText: all[bKey] ?? '',
        collectionText: cKey == null ? '' : (all[cKey] ?? ''),
        enabledForBook: all[eKey] != '0',
      ),
    );
  }

  Future<void> _writeOrDelete(String key, String value) async {
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      await (_db.delete(_db.appSettings)..where((s) => s.key.equals(key)))
          .go();
    } else {
      await _db.setSetting(key, trimmed);
    }
  }

  Future<void> saveBookText(String bookId, String text) =>
      _writeOrDelete(bookKey(bookId), text);

  Future<void> saveCollectionText(String collectionId, String text) =>
      _writeOrDelete(collectionKey(collectionId), text);

  Future<void> setEnabledForBook(String bookId, bool enabled) =>
      _db.setSetting(enabledKey(bookId), enabled ? '1' : '0');

  Future<void> deleteForBook(String bookId) async {
    final bKey = bookKey(bookId);
    final eKey = enabledKey(bookId);
    await (_db.delete(_db.appSettings)
          ..where((s) => s.key.equals(bKey) | s.key.equals(eKey)))
        .go();
  }

  Future<void> deleteForCollection(String collectionId) async {
    final cKey = collectionKey(collectionId);
    await (_db.delete(_db.appSettings)..where((s) => s.key.equals(cKey))).go();
  }
}
