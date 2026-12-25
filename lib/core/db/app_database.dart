import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

import 'tables.dart';

part 'app_database.g.dart';

@DriftDatabase(
  tables: [
    Collections,
    Books,
    ReadingProgress,
    AppSettings,
    GlossaryTerms,
    TermVariants,
    Translations,
    CustomTermTypes,
    TermAttributeDefs,
    TermOptionValues,
    WordFavorites,
    UnifiedNotes,
    ReaderHighlights,
    Bookmarks,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(driftDatabase(name: 'anchor_reader'));

  AppDatabase.forTesting(super.e);

  @override
  int get schemaVersion => 13;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
    },
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        await m.createTable(glossaryTerms);
        await m.createTable(termVariants);
        await m.createTable(translations);
      }
      if (from < 3) {
        await m.createTable(collections);
        await m.addColumn(books, books.collectionId);
        await m.addColumn(glossaryTerms, glossaryTerms.collectionId);
        await m.addColumn(glossaryTerms, glossaryTerms.attributes);
        await m.createTable(customTermTypes);
        await m.createTable(termAttributeDefs);
      }
      if (from < 4) {
        await m.createTable(termOptionValues);
      }
      if (from < 5) {
        await m.createTable(wordFavorites);
      }
      if (from < 6) {
        await m.addColumn(glossaryTerms, glossaryTerms.sourceAliases);
        await m.addColumn(termAttributeDefs, termAttributeDefs.defaultValue);
        await m.createTable(unifiedNotes);
      }
      if (from < 7) {
        await m.addColumn(customTermTypes, customTermTypes.bookId);
      }
      if (from < 8) {
        await m.createTable(readerHighlights);
        await m.createTable(bookmarks);
      }
      if (from < 9) {
        await m.addColumn(translations, translations.sentenceTargets);
      }
      if (from < 10) {
        await m.addColumn(glossaryTerms, glossaryTerms.groupName);
      }
      if (from < 11) {
        await m.addColumn(glossaryTerms, glossaryTerms.mode);
      }
      if (from < 12) {
        if (await _tableExists('word_favorites')) {
          await _deduplicateWordFavoritesForV12();
        } else {
          await m.createTable(wordFavorites);
        }
        await customStatement(
          'CREATE UNIQUE INDEX IF NOT EXISTS idx_word_favorites_word '
          'ON word_favorites (word)',
        );
      }
      if (from < 13) {
        await customStatement('DROP TABLE IF EXISTS book_tag_links');
        await customStatement('DROP TABLE IF EXISTS book_tags');
      }
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );

  Future<bool> _tableExists(String tableName) async {
    final rows = await customSelect(
      "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ? LIMIT 1",
      variables: [Variable<String>(tableName)],
    ).get();
    return rows.isNotEmpty;
  }

  /// Losslessly deduplicates `word_favorites` before adding the case-sensitive
  /// unique index in schema v12.
  ///
  /// - Trims surrounding whitespace and removes blank entries.
  /// - Preserves exact case (e.g. `Black` and `black` remain distinct).
  /// - When duplicates exist for the same trimmed word, keeps the row with the
  ///   richest translation/phonetic and latest `created_at`, merging missing
  ///   fields from redundant rows before deleting them.
  Future<void> _deduplicateWordFavoritesForV12() async {
    final rows = await customSelect(
      'SELECT id, word, phonetic, translation, created_at '
      'FROM word_favorites ORDER BY id ASC',
    ).get();
    if (rows.isEmpty) return;

    final groups = <String, List<QueryRow>>{};
    final deleteIds = <int>[];
    for (final row in rows) {
      final trimmed = row.read<String>('word').trim();
      if (trimmed.isEmpty) {
        deleteIds.add(row.read<int>('id'));
        continue;
      }
      groups.putIfAbsent(trimmed, () => <QueryRow>[]).add(row);
    }

    int scoreRow(QueryRow row) {
      final hasTranslation =
          row.read<String>('translation').trim().isNotEmpty ? 2 : 0;
      final hasPhonetic =
          row.read<String>('phonetic').trim().isNotEmpty ? 1 : 0;
      return hasTranslation + hasPhonetic;
    }

    int createdAtValue(QueryRow row) {
      final raw = row.data['created_at'];
      if (raw is int) return raw;
      if (raw is num) return raw.toInt();
      if (raw is String) {
        final parsedInt = int.tryParse(raw);
        if (parsedInt != null) return parsedInt;
        return DateTime.tryParse(raw)?.millisecondsSinceEpoch ?? 0;
      }
      return 0;
    }

    final updates =
        <({int id, String word, String phonetic, String translation})>[];

    for (final entry in groups.entries) {
      final trimmed = entry.key;
      final list = entry.value;
      list.sort((a, b) {
        final scoreCmp = scoreRow(b).compareTo(scoreRow(a));
        if (scoreCmp != 0) return scoreCmp;
        final timeCmp = createdAtValue(b).compareTo(createdAtValue(a));
        if (timeCmp != 0) return timeCmp;
        return b.read<int>('id').compareTo(a.read<int>('id'));
      });

      final keeper = list.first;
      final keeperId = keeper.read<int>('id');
      final origWord = keeper.read<String>('word');
      var mergedPhonetic = keeper.read<String>('phonetic');
      var mergedTranslation = keeper.read<String>('translation');

      for (var i = 1; i < list.length; i++) {
        final dup = list[i];
        deleteIds.add(dup.read<int>('id'));
        if (mergedPhonetic.trim().isEmpty) {
          final candidate = dup.read<String>('phonetic');
          if (candidate.trim().isNotEmpty) mergedPhonetic = candidate;
        }
        if (mergedTranslation.trim().isEmpty) {
          final candidate = dup.read<String>('translation');
          if (candidate.trim().isNotEmpty) mergedTranslation = candidate;
        }
      }

      if (origWord != trimmed ||
          mergedPhonetic != keeper.read<String>('phonetic') ||
          mergedTranslation != keeper.read<String>('translation')) {
        updates.add((
          id: keeperId,
          word: trimmed,
          phonetic: mergedPhonetic,
          translation: mergedTranslation,
        ));
      }
    }

    for (final id in deleteIds) {
      await customStatement('DELETE FROM word_favorites WHERE id = ?', [id]);
    }
    for (final update in updates) {
      await customStatement(
        'UPDATE word_favorites SET word = ?, phonetic = ?, translation = ? '
        'WHERE id = ?',
        [update.word, update.phonetic, update.translation, update.id],
      );
    }
  }

  Stream<List<BookRow>> watchBooks() {
    final query = select(books)
      ..orderBy([
        (b) => OrderingTerm(
          expression: b.lastOpenedAt,
          mode: OrderingMode.desc,
        ),
        (b) => OrderingTerm(expression: b.addedAt, mode: OrderingMode.desc),
      ]);
    return query.watch();
  }

  Future<BookRow?> bookById(String id) {
    return (select(books)..where((b) => b.id.equals(id))).getSingleOrNull();
  }

  Future<BookRow?> bookBySha256(String sha256) {
    return (select(books)..where((b) => b.fileSha256.equals(sha256)))
        .getSingleOrNull();
  }

  Future<void> insertBook(BooksCompanion entry) {
    return into(books).insertOnConflictUpdate(entry);
  }

  Future<void> updateBookMetadata({
    required String bookId,
    String? title,
    String? author,
  }) async {
    await (update(books)..where((b) => b.id.equals(bookId))).write(
      BooksCompanion(
        title: title == null ? const Value.absent() : Value(title),
        author: author == null ? const Value.absent() : Value(author),
      ),
    );
  }

  Future<void> updateBookCover(String bookId, String? coverPath) async {
    await (update(books)..where((b) => b.id.equals(bookId))).write(
      BooksCompanion(coverPath: Value(coverPath)),
    );
  }

  Future<void> updateBookFileMetadata({
    required String bookId,
    required String fileSha256,
    required int fileSize,
  }) async {
    await (update(books)..where((b) => b.id.equals(bookId))).write(
      BooksCompanion(
        fileSha256: Value(fileSha256),
        fileSize: Value(fileSize),
      ),
    );
  }

  Future<void> touchBook(String bookId, DateTime openedAt) async {
    await (update(books)..where((b) => b.id.equals(bookId))).write(
      BooksCompanion(lastOpenedAt: Value(openedAt)),
    );
  }

  Future<ReadingProgressRow?> progressFor(String bookId) {
    return (select(readingProgress)..where((p) => p.bookId.equals(bookId)))
        .getSingleOrNull();
  }

  Future<void> saveProgress(ReadingProgressCompanion entry) {
    return into(readingProgress).insertOnConflictUpdate(entry);
  }

  Future<String?> setting(String key) async {
    final row = await (select(appSettings)..where((s) => s.key.equals(key)))
        .getSingleOrNull();
    return row?.value;
  }

  Future<void> setSetting(String key, String value) {
    return into(appSettings).insertOnConflictUpdate(
      AppSettingsCompanion.insert(key: key, value: value),
    );
  }

  Stream<Map<String, String>> watchAllSettings() {
    return select(appSettings).watch().map(
      (rows) => {for (final row in rows) row.key: row.value},
    );
  }

  Future<Map<String, String>> allSettings() async {
    final rows = await select(appSettings).get();
    return {for (final row in rows) row.key: row.value};
  }
}
