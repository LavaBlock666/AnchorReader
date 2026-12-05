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
    final query = _db.select(_db.wordFavorites);
    query.where((t) => t.word.lower().equals(word.toLowerCase()));
    if (bookId != null) {
      query.where((t) => t.bookId.equals(bookId));
    }
    query.limit(1);
    final rows = await query.get();
    return rows.isNotEmpty;
  }

  Future<void> add(
    String word, {
    String phonetic = '',
    String translation = '',
    String? bookId,
  }) async {
    final normalized = word.trim().toLowerCase();
    if (normalized.isEmpty) return;
    final query = _db.select(_db.wordFavorites);
    query.where((t) => t.word.equals(normalized));
    if (bookId != null) {
      query.where((t) => t.bookId.equals(bookId));
    }
    query.limit(1);
    final existing = await query.get();
    if (existing.isNotEmpty) return;
    await _db.into(_db.wordFavorites).insert(
      WordFavoritesCompanion.insert(
        word: normalized,
        phonetic: Value(phonetic),
        translation: translation,
        bookId: Value(bookId),
        createdAt: DateTime.now(),
      ),
    );
  }

  String _noteKey(String word, String? bookId) =>
      'word.note.${bookId ?? 'global'}.${word.toLowerCase()}';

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
    query.where((t) => t.word.equals(word.toLowerCase()));
    if (bookId != null) {
      query.where((t) => t.bookId.equals(bookId));
    }
    await query.write(
      WordFavoritesCompanion(
        phonetic: Value(phonetic),
        translation: Value(translation),
      ),
    );
  }

  Future<void> remove(int id) async {
    await (_db.delete(_db.wordFavorites)..where((t) => t.id.equals(id))).go();
  }

  Future<void> removeWord(String word) async {
    await (_db.delete(_db.wordFavorites)
          ..where((t) => t.word.equals(word.toLowerCase())))
        .go();
  }
}
