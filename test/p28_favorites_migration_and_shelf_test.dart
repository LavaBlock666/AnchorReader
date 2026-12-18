import 'package:anchor_reader/app/providers.dart';
import 'package:anchor_reader/app/theme.dart';
import 'package:anchor_reader/core/db/app_database.dart';
import 'package:anchor_reader/data/models/shelf_book.dart';
import 'package:anchor_reader/data/repositories/book_repository.dart';
import 'package:anchor_reader/data/repositories/word_favorites_repository.dart';
import 'package:anchor_reader/domain/library/shelf_sort.dart';
import 'package:anchor_reader/features/library/library_page.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite3;

ShelfBook _sampleShelfBook({
  required String id,
  required String title,
  required DateTime addedAt,
  DateTime? lastOpenedAt,
  double progress = 0,
  String? collectionId,
  String? collectionName,
  List<BookTag> tags = const <BookTag>[],
}) {
  return ShelfBook(
    id: id,
    title: title,
    author: 'Author',
    filePath: '/tmp/$id.epub',
    sha256: id.padRight(64, '0'),
    sizeBytes: 1024,
    addedAt: addedAt,
    lastOpenedAt: lastOpenedAt,
    progress: progress,
    collectionId: collectionId,
    collectionName: collectionName,
    tags: tags,
  );
}

void main() {
  group('P2.8 DB v11 -> v12 migration & word_favorites unique constraint', () {
    test('migrates v11 DB with duplicate favorites losslessly while preserving case sensitivity', () async {
      final rawDb = sqlite3.sqlite3.openInMemory();
      rawDb.execute('PRAGMA user_version = 11;');
      rawDb.execute('''
        CREATE TABLE collections (
          id TEXT NOT NULL PRIMARY KEY,
          name TEXT NOT NULL,
          created_at INTEGER NOT NULL,
          updated_at INTEGER NOT NULL
        );
      ''');
      rawDb.execute('''
        CREATE TABLE books (
          id TEXT NOT NULL PRIMARY KEY,
          title TEXT NOT NULL,
          author TEXT NOT NULL DEFAULT '',
          file_path TEXT NOT NULL,
          file_sha256 TEXT NOT NULL UNIQUE,
          file_size INTEGER NOT NULL,
          cover_path TEXT,
          collection_id TEXT REFERENCES collections(id) ON DELETE SET NULL,
          added_at INTEGER NOT NULL,
          last_opened_at INTEGER
        );
      ''');
      rawDb.execute('''
        CREATE TABLE reading_progress (
          book_id TEXT NOT NULL PRIMARY KEY REFERENCES books(id) ON DELETE CASCADE,
          cfi TEXT NOT NULL,
          cfi_end TEXT,
          progress REAL NOT NULL DEFAULT 0,
          chapter_title TEXT,
          updated_at INTEGER NOT NULL
        );
      ''');
      rawDb.execute('''
        CREATE TABLE glossary_terms (
          id TEXT NOT NULL PRIMARY KEY,
          book_id TEXT REFERENCES books(id) ON DELETE CASCADE,
          collection_id TEXT REFERENCES collections(id) ON DELETE CASCADE,
          source TEXT NOT NULL,
          target TEXT NOT NULL,
          type TEXT NOT NULL,
          mode TEXT NOT NULL DEFAULT 'fixed',
          group_name TEXT NOT NULL DEFAULT '',
          note TEXT NOT NULL DEFAULT '',
          priority INTEGER NOT NULL DEFAULT 0,
          active INTEGER NOT NULL DEFAULT 1,
          case_sensitive INTEGER NOT NULL DEFAULT 0,
          attributes TEXT NOT NULL DEFAULT '{}',
          source_aliases TEXT NOT NULL DEFAULT '[]',
          gender TEXT,
          species TEXT,
          is_nonhuman INTEGER NOT NULL DEFAULT 0,
          region TEXT,
          org_kind TEXT,
          created_at INTEGER NOT NULL,
          updated_at INTEGER NOT NULL
        );
      ''');
      rawDb.execute('''
        CREATE TABLE app_settings (
          key TEXT NOT NULL PRIMARY KEY,
          value TEXT NOT NULL
        );
      ''');
      rawDb.execute('''
        CREATE TABLE word_favorites (
          id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
          word TEXT NOT NULL,
          phonetic TEXT NOT NULL DEFAULT '',
          translation TEXT NOT NULL,
          book_id TEXT,
          created_at INTEGER NOT NULL
        );
      ''');

      // Seed duplicates for 'Black':
      // 1) Older row has phonetic only, empty translation
      // 2) Newer row has translation, empty phonetic
      // 3) Padded whitespace duplicate ' Black ' with empty fields
      // 4) Distinct-case 'black' must remain separate
      // 5) Blank whitespace-only row must be deleted
      rawDb.execute(
        "INSERT INTO word_favorites (word, phonetic, translation, book_id, created_at) "
        "VALUES ('Black', '/blæk/', '', 'b1', 1000);",
      );
      rawDb.execute(
        "INSERT INTO word_favorites (word, phonetic, translation, book_id, created_at) "
        "VALUES ('Black', '', '黑色', NULL, 2000);",
      );
      rawDb.execute(
        "INSERT INTO word_favorites (word, phonetic, translation, book_id, created_at) "
        "VALUES (' Black ', '', '', NULL, 3000);",
      );
      rawDb.execute(
        "INSERT INTO word_favorites (word, phonetic, translation, book_id, created_at) "
        "VALUES ('black', '/blæk/', 'adj. 黑色的', NULL, 1500);",
      );
      rawDb.execute(
        "INSERT INTO word_favorites (word, phonetic, translation, book_id, created_at) "
        "VALUES ('   ', '', 'ignored', NULL, 1200);",
      );

      final db = AppDatabase.forTesting(NativeDatabase.opened(rawDb));
      addTearDown(db.close);

      final favRepo = WordFavoritesRepository(db);
      final migrated = await favRepo.list();

      expect(db.schemaVersion, 12);
      expect(migrated, hasLength(2));
      final byWord = {for (final row in migrated) row.word: row};
      expect(byWord.keys, containsAll(['Black', 'black']));
      expect(byWord['Black']!.translation, '黑色');
      expect(byWord['Black']!.phonetic, '/blæk/');
      expect(byWord['black']!.translation, 'adj. 黑色的');

      // Database-level unique constraint rejects raw duplicate insert.
      await expectLater(
        db.customStatement(
          "INSERT INTO word_favorites (word, phonetic, translation, created_at) "
          "VALUES ('Black', '', 'dup', 4000)",
        ),
        throwsA(isA<Exception>()),
      );

      // Repository add() is idempotent even under concurrent calls.
      await Future.wait([
        favRepo.add('Hero', translation: '英雄'),
        favRepo.add('Hero', translation: '英雄重复'),
        favRepo.add('  Hero  ', translation: '英雄空白'),
      ]);
      final afterConcurrent = await favRepo.list();
      expect(afterConcurrent.where((r) => r.word == 'Hero'), hasLength(1));

      // BookTags & BookTagLinks tables are created and cascade-delete works.
      final now = DateTime(2026, 12, 18);
      await db.insertBook(
        BooksCompanion.insert(
          id: 'book-1',
          title: 'Thunder',
          filePath: '/tmp/thunder.epub',
          fileSha256: 'sha-thunder',
          fileSize: 500,
          addedAt: now,
        ),
      );
      final bookRepo = BookRepository(db);
      final tag = await bookRepo.createTag('奇幻');
      await bookRepo.setBookTags('book-1', [tag.id]);
      expect((await bookRepo.findBook('book-1'))!.tags.map((t) => t.name), ['奇幻']);

      await bookRepo.deleteTag(tag.id);
      expect((await bookRepo.findBook('book-1'))!.tags, isEmpty);
    });
  });

  group('P2.8 Shelf sorting & tag filtering pure logic', () {
    final t1 = DateTime(2026, 12, 1);
    final t2 = DateTime(2026, 12, 5);
    final t3 = DateTime(2026, 12, 10);

    final tagFantasy = const BookTag(id: 't-fantasy', name: '奇幻');
    final tagFavorite = const BookTag(id: 't-fav', name: '精读');

    final books = [
      _sampleShelfBook(
        id: 'b-charlie',
        title: 'Charlie',
        addedAt: t3,
        lastOpenedAt: null,
        progress: 0.0,
        tags: [tagFantasy],
      ),
      _sampleShelfBook(
        id: 'b-alpha',
        title: 'alpha',
        addedAt: t1,
        lastOpenedAt: t2,
        progress: 0.85,
        tags: [tagFantasy, tagFavorite],
      ),
      _sampleShelfBook(
        id: 'b-bravo',
        title: 'Bravo',
        addedAt: t2,
        lastOpenedAt: t3,
        progress: 0.40,
        tags: [tagFavorite],
      ),
    ];

    test('ShelfSortConfig encodes/decodes cleanly and falls back safely', () {
      const cfg = ShelfSortConfig(
        field: ShelfSortField.progress,
        descending: false,
      );
      expect(ShelfSortConfig.decode(cfg.encode()), cfg);
      expect(ShelfSortConfig.decode(null), ShelfSortConfig.defaults);
      expect(ShelfSortConfig.decode('{bad json'), ShelfSortConfig.defaults);
    });

    test('sortShelfBooks supports recentRead, addedAt, title, and progress in both directions', () {
      // Recent read DESC: opened newest first, unopened last
      expect(
        sortShelfBooks(
          books,
          const ShelfSortConfig(field: ShelfSortField.recentRead, descending: true),
        ).map((b) => b.id).toList(),
        ['b-bravo', 'b-alpha', 'b-charlie'],
      );
      // Recent read ASC: opened oldest first, unopened still last
      expect(
        sortShelfBooks(
          books,
          const ShelfSortConfig(field: ShelfSortField.recentRead, descending: false),
        ).map((b) => b.id).toList(),
        ['b-alpha', 'b-bravo', 'b-charlie'],
      );
      // Added time DESC / ASC
      expect(
        sortShelfBooks(
          books,
          const ShelfSortConfig(field: ShelfSortField.addedAt, descending: true),
        ).map((b) => b.id).toList(),
        ['b-charlie', 'b-bravo', 'b-alpha'],
      );
      expect(
        sortShelfBooks(
          books,
          const ShelfSortConfig(field: ShelfSortField.addedAt, descending: false),
        ).map((b) => b.id).toList(),
        ['b-alpha', 'b-bravo', 'b-charlie'],
      );
      // Title ASC / DESC (case-insensitive)
      expect(
        sortShelfBooks(
          books,
          const ShelfSortConfig(field: ShelfSortField.title, descending: false),
        ).map((b) => b.id).toList(),
        ['b-alpha', 'b-bravo', 'b-charlie'],
      );
      expect(
        sortShelfBooks(
          books,
          const ShelfSortConfig(field: ShelfSortField.title, descending: true),
        ).map((b) => b.id).toList(),
        ['b-charlie', 'b-bravo', 'b-alpha'],
      );
      // Progress DESC / ASC
      expect(
        sortShelfBooks(
          books,
          const ShelfSortConfig(field: ShelfSortField.progress, descending: true),
        ).map((b) => b.id).toList(),
        ['b-alpha', 'b-bravo', 'b-charlie'],
      );
      expect(
        sortShelfBooks(
          books,
          const ShelfSortConfig(field: ShelfSortField.progress, descending: false),
        ).map((b) => b.id).toList(),
        ['b-charlie', 'b-bravo', 'b-alpha'],
      );
    });

    test('filterShelfBooksByTags supports single and multi-tag AND intersection', () {
      expect(filterShelfBooksByTags(books, const {}).length, 3);
      expect(
        filterShelfBooksByTags(books, {'t-fantasy'}).map((b) => b.id).toList(),
        ['b-charlie', 'b-alpha'],
      );
      expect(
        filterShelfBooksByTags(books, {'t-fantasy', 't-fav'})
            .map((b) => b.id)
            .toList(),
        ['b-alpha'],
      );
      expect(
        filterShelfBooksByTags(books, {'t-missing'}),
        isEmpty,
      );
    });
  });

  group('P2.8 BookRepository & LibraryPage integration', () {
    test('BookRepository manages tags, enforces uniqueness, cascades on deleteBook, and persists sort', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = BookRepository(db);
      final now = DateTime(2026, 12, 18);

      await db.insertBook(
        BooksCompanion.insert(
          id: 'b1',
          title: 'Zeta',
          filePath: '/tmp/zeta.epub',
          fileSha256: 'sha-zeta',
          fileSize: 200,
          addedAt: now,
        ),
      );
      final t1 = await repo.createTag('猫武士');
      await Future<void>.delayed(const Duration(milliseconds: 5));
      final t2 = await repo.createTag('已读');
      await expectLater(repo.createTag(' 猫武士 '), throwsArgumentError);

      await repo.setBookTags('b1', [t1.id, t2.id]);
      final shelf = await repo.watchShelf().first;
      expect(
        shelf.single.tags.map((t) => t.name).toSet(),
        {'猫武士', '已读'},
      );

      await repo.renameTag(t1.id, 'Warriors');
      final renamedShelf = await repo.watchShelf().first;
      expect(
        renamedShelf.single.tags.map((t) => t.name).toSet(),
        {'Warriors', '已读'},
      );

      const customSort = ShelfSortConfig(
        field: ShelfSortField.title,
        descending: false,
      );
      await repo.setShelfSort(customSort);
      expect(await repo.getShelfSort(), customSort);
      expect(await repo.watchShelfSort().first, customSort);

      // Deleting the book cascades book_tag_links without deleting the tags themselves.
      await repo.deleteBook('b1');
      final remainingLinks = await db.select(db.bookTagLinks).get();
      expect(remainingLinks, isEmpty);
      expect(await repo.tags(), hasLength(2));
    });

    testWidgets('LibraryPage supports persisted sorting, multi-tag filtering, and tag management', (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final repo = BookRepository(db);

      final t1 = DateTime(2026, 12, 1);
      final t2 = DateTime(2026, 12, 10);
      await tester.runAsync(() async {
        await db.insertBook(
          BooksCompanion.insert(
            id: 'b-z',
            title: 'Zeta Chronicles',
            filePath: '/tmp/z.epub',
            fileSha256: 'sha-z',
            fileSize: 100,
            addedAt: t2,
            lastOpenedAt: Value(t2),
          ),
        );
        await db.insertBook(
          BooksCompanion.insert(
            id: 'b-a',
            title: 'Alpha Tale',
            filePath: '/tmp/a.epub',
            fileSha256: 'sha-a',
            fileSize: 100,
            addedAt: t1,
            lastOpenedAt: Value(t1),
          ),
        );

        final tagFantasy = await repo.createTag('奇幻');
        final tagStudy = await repo.createTag('精读');
        await repo.setBookTags('b-a', [tagFantasy.id, tagStudy.id]);
        await repo.setBookTags('b-z', [tagFantasy.id]);
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            bookRepositoryProvider.overrideWithValue(repo),
          ],
          child: MaterialApp(
            theme: buildAnchorTheme(),
            home: const LibraryPage(seedSample: false),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Default sort: recentRead DESC -> Zeta Chronicles appears above Alpha Tale.
      expect(find.text('最近阅读 ↓'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Zeta Chronicles')).dy,
        lessThan(tester.getTopLeft(find.text('Alpha Tale')).dy),
      );

      // Switch sort to title (default ASC) -> Alpha Tale moves above Zeta Chronicles.
      await tester.tap(find.byTooltip('书架排序'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('书名'));
      await tester.pumpAndSettle();

      expect(find.text('书名 ↑'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Alpha Tale')).dy,
        lessThan(tester.getTopLeft(find.text('Zeta Chronicles')).dy),
      );
      expect(
        await tester.runAsync(repo.getShelfSort),
        const ShelfSortConfig(field: ShelfSortField.title, descending: false),
      );

      // Tap '精读' FilterChip -> only Alpha Tale remains and count shows 1/2 本.
      await tester.tap(find.widgetWithText(FilterChip, '精读'));
      await tester.pumpAndSettle();
      expect(find.text('Alpha Tale'), findsOneWidget);
      expect(find.text('Zeta Chronicles'), findsNothing);
      expect(find.text('1/2 本'), findsOneWidget);

      // Tap '全部' FilterChip -> restores both books.
      await tester.tap(find.widgetWithText(FilterChip, '全部'));
      await tester.pumpAndSettle();
      expect(find.text('Zeta Chronicles'), findsOneWidget);
      expect(find.text('2 本'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.runAsync(db.close);
    });
  });
}
