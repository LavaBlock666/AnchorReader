import 'dart:convert';

import 'package:drift/drift.dart';

import '../../core/db/app_database.dart';

class TranslationRepository {
  TranslationRepository(this._db);

  final AppDatabase _db;

  static List<String>? decodeSentenceTargets(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return null;
      final list = <String>[];
      for (final item in decoded) {
        if (item is! String) return null;
        list.add(item);
      }
      return list.isEmpty ? null : List<String>.unmodifiable(list);
    } catch (_) {
      return null;
    }
  }

  Future<TranslationRow?> byId(String id) {
    return (_db.select(_db.translations)..where((t) => t.id.equals(id)))
        .getSingleOrNull();
  }

  /// Returns the latest cached `targetText` keyed by non-empty `cfiStart`
  /// (e.g. `canvas:<chapter>:<block>`) for a given [bookId].
  Future<Map<String, String>> latestTargetsByCfiForBook(String bookId) async {
    final query = _db.select(_db.translations)
      ..where((t) => t.bookId.equals(bookId) & t.cfiStart.isNotNull())
      ..orderBy([(t) => OrderingTerm.desc(t.updatedAt)]);
    final rows = await query.get();
    final map = <String, String>{};
    for (final row in rows) {
      final key = row.cfiStart?.trim() ?? '';
      if (key.isEmpty || map.containsKey(key)) continue;
      map[key] = row.targetText;
    }
    return map;
  }

  Future<void> save({
    required String id,
    required String bookId,
    required String sourceHash,
    required String sourceText,
    required String targetText,
    List<String>? sentenceTargets,
    required String? cfiStart,
    required String? cfiEnd,
    required int paragraphIndex,
    required String glossaryFingerprint,
    required String promptVersion,
    required String modelId,
    required bool fromCache,
  }) {
    final now = DateTime.now();
    final encodedSentences =
        sentenceTargets == null || sentenceTargets.isEmpty
            ? null
            : jsonEncode(sentenceTargets);
    return _db.into(_db.translations).insertOnConflictUpdate(
      TranslationsCompanion.insert(
        id: id,
        bookId: bookId,
        sourceHash: sourceHash,
        sourceText: sourceText,
        targetText: targetText,
        sentenceTargets: Value(encodedSentences),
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
}
