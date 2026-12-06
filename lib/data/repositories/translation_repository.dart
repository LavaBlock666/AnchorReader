import 'package:drift/drift.dart';

import '../../core/db/app_database.dart';

class TranslationRepository {
  TranslationRepository(this._db);

  final AppDatabase _db;

  Future<TranslationRow?> byId(String id) {
    return (_db.select(_db.translations)..where((t) => t.id.equals(id)))
        .getSingleOrNull();
  }

  Future<void> save({
    required String id,
    required String bookId,
    required String sourceHash,
    required String sourceText,
    required String targetText,
    required String? cfiStart,
    required String? cfiEnd,
    required int paragraphIndex,
    required String glossaryFingerprint,
    required String promptVersion,
    required String modelId,
    required bool fromCache,
  }) {
    final now = DateTime.now();
    return _db.into(_db.translations).insertOnConflictUpdate(
      TranslationsCompanion.insert(
        id: id,
        bookId: bookId,
        sourceHash: sourceHash,
        sourceText: sourceText,
        targetText: targetText,
        cfiStart: Value(cfiStart),
        cfiEnd: Value(cfiEnd),
        paragraphIndex: Value(paragraphIndex),
        glossaryFingerprint: glossaryFingerprint,
        promptVersion: promptVersion,
        modelId: modelId,
        status: Value(fromCache ? 'cache' : 'machine'),
        createdAt: now,
        updatedAt: now,
      ),
    );
  }

  Future<void> clearBook(String bookId) async {
    await (_db.delete(_db.translations)
          ..where((t) => t.bookId.equals(bookId)))
        .go();
  }

  Future<void> clearAll() async {
    await _db.delete(_db.translations).go();
  }

  Future<void> saveUserEdit(String id, String targetText) async {
    await (_db.update(_db.translations)..where((t) => t.id.equals(id))).write(
      TranslationsCompanion(
        targetText: Value(targetText),
        userEdited: const Value(true),
        status: const Value('edited'),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }
}
