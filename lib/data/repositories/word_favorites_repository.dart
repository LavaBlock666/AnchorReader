import 'package:drift/drift.dart';

import '../../core/db/app_database.dart';

class WordFavoritesRepository {
  WordFavoritesRepository(this._db);

  final AppDatabase _db;

  Stream<List<WordFavoriteRow>> watch({String? bookId}) {
    final query = _db.select(_db.wordFavorites);
    if (bookId != null) {
      query.where((t) => t.bookId.equals(bookId));
    }
    query.orderBy([(t) => OrderingTerm.desc(t.createdAt)]);
    return query.watch();
  }

  Future<List<WordFavoriteRow>> list({String? bookId}) async {
    final query = _db.select(_db.wordFavorites);
    if (bookId != null) {
      query.where((t) => t.bookId.equals(bookId));
    }
    query.orderBy([(t) => OrderingTerm.desc(t.createdAt)]);
    return query.get();
  }

  Future<bool> isFavorite(String word, {String? bookId}) async {
    final rows = await (_db.select(_db.wordFavorites)
          ..where((t) => t.word.equals(word))
          ..limit(1))
        .get();
    return rows.isNotEmpty;
  }

  Future<void> add(
    String word, {
    String phonetic = '',
    String translation = '',
    String? bookId,
  }) async {
    final normalized = word.trim();
    if (normalized.isEmpty) return;
    final existing = await (_db.select(_db.wordFavorites)
          ..where((t) => t.word.equals(normalized))
          ..limit(1))
        .get();
    if (existing.isNotEmpty) return;
    await _db.into(_db.wordFavorites).insert(
      WordFavoritesCompanion.insert(
        word: normalized,
        phonetic: Value(phonetic),
        translation: translation,
        bookId: const Value(null),
        createdAt: DateTime.now(),
      ),
    );
  }

  String _noteKey(String word, String? bookId) =>
      'word.note.${bookId ?? 'global'}.$word';

  Future<String> getNote(String word, {String? bookId}) async {
    final value = await _db.setting(_noteKey(word, bookId));
    return value ?? '';
  }

  Future<void> setNote(String word, String note, {String? bookId}) async {
    await _db.setSetting(_noteKey(word, bookId), note);
  }

  Future<void> updateMeaning(
    String word, {
    required String phonetic,
    required String translation,
    String? bookId,
  }) async {
    final query = _db.update(_db.wordFavorites);
    query.where((t) => t.word.equals(word));
    await query.write(
      WordFavoritesCompanion(
        phonetic: Value(phonetic),
        translation: Value(translation),
      ),
    );
  }

  Future<void> updateTranslation(String word, String translation) async {
    await (_db.update(_db.wordFavorites)
          ..where((t) => t.word.equals(word)))
        .write(WordFavoritesCompanion(translation: Value(translation)));
  }

  Future<void> removeNote(String word) async {
    final escaped = word
        .replaceAll('\\', '\\\\')
        .replaceAll('%', '\\%')
        .replaceAll('_', '\\_');
    await _db.customStatement(
      "DELETE FROM app_settings WHERE key LIKE 'word.note.%.$escaped' ESCAPE '\\'",
    );
  }

  Future<void> removeByBook(String bookId) async {
    final rows = await (_db.select(_db.wordFavorites)
          ..where((t) => t.bookId.equals(bookId)))
        .get();
    for (final row in rows) {
      await remove(row.id);
      await removeNote(row.word);
    }
  }

  Future<void> remove(int id) async {
    await (_db.delete(_db.wordFavorites)..where((t) => t.id.equals(id))).go();
  }

  Future<void> removeWord(String word) async {
    await (_db.delete(_db.wordFavorites)
          ..where((t) => t.word.equals(word)))
        .go();
  }
}
