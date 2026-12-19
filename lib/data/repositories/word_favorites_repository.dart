import 'package:drift/drift.dart';

import '../../core/db/app_database.dart';
import 'note_repository.dart';

class WordFavoritesRepository {
  WordFavoritesRepository(this._db, [NoteRepository? notes])
      : _notes = notes ?? NoteRepository(_db);

  final AppDatabase _db;
  final NoteRepository _notes;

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
    final normalized = word.trim();
    if (normalized.isEmpty) return false;
    final rows = await (_db.select(_db.wordFavorites)
          ..where((t) => t.word.equals(normalized))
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
    await _db.into(_db.wordFavorites).insert(
      WordFavoritesCompanion.insert(
        word: normalized,
        phonetic: Value(phonetic),
        translation: translation,
        bookId: const Value(null),
        createdAt: DateTime.now(),
      ),
      mode: InsertMode.insertOrIgnore,
    );
  }

  Future<String> getNote(String word, {String? bookId}) =>
      _notes.getNoteForText(word, bookId: bookId);

  Future<void> setNote(String word, String note, {String? bookId}) =>
      _notes.saveForText(targetText: word, bookId: bookId, content: note);

  Future<void> updateMeaning(
    String word, {
    required String phonetic,
    required String translation,
    String? bookId,
  }) async {
    final normalized = word.trim();
    if (normalized.isEmpty) return;
    final query = _db.update(_db.wordFavorites);
    query.where((t) => t.word.equals(normalized));
    await query.write(
      WordFavoritesCompanion(
        phonetic: Value(phonetic),
        translation: Value(translation),
      ),
    );
  }

  Future<void> updateTranslation(String word, String translation) async {
    final normalized = word.trim();
    if (normalized.isEmpty) return;
    await (_db.update(_db.wordFavorites)
          ..where((t) => t.word.equals(normalized)))
        .write(WordFavoritesCompanion(translation: Value(translation)));
  }

  Future<void> removeNote(String word) => _notes.deleteAllForText(word);

  Future<void> onFavoriteRemoved(String word) =>
      _notes.onFavoriteWordRemoved(word);

  Future<void> removeByBook(String bookId) async {
    final rows = await (_db.select(_db.wordFavorites)
          ..where((t) => t.bookId.equals(bookId)))
        .get();
    for (final row in rows) {
      await remove(row.id);
      await onFavoriteRemoved(row.word);
    }
  }

  Future<void> remove(int id) async {
    await (_db.delete(_db.wordFavorites)..where((t) => t.id.equals(id))).go();
  }

  Future<void> removeWord(String word) async {
    final normalized = word.trim();
    if (normalized.isEmpty) return;
    await (_db.delete(_db.wordFavorites)
          ..where((t) => t.word.equals(normalized)))
        .go();
  }
}
