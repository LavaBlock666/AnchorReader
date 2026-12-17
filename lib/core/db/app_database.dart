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
  int get schemaVersion => 11;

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
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );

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
