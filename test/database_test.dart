import 'package:anchor_reader/core/db/app_database.dart';
import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  test('book and CFI progress round-trip', () async {
    await db.insertBook(
      BooksCompanion.insert(
        id: 'book-1',
        title: 'Test Book',
        author: const Value('Test Author'),
        filePath: '/tmp/test.epub',
        fileSha256: 'abc123',
        fileSize: 1024,
        addedAt: DateTime(2026, 1, 1),
      ),
    );

    await db.saveProgress(
      ReadingProgressCompanion.insert(
        bookId: 'book-1',
        cfi: 'epubcfi(/6/2!/4/2/14/1:0)',
        cfiEnd: const Value('epubcfi(/6/2!/4/2/14/1:12)'),
        progress: const Value(0.5),
        updatedAt: DateTime(2026, 1, 2),
      ),
    );

    final book = await db.bookById('book-1');
    final progress = await db.progressFor('book-1');

    expect(book?.title, 'Test Book');
    expect(progress?.cfi, 'epubcfi(/6/2!/4/2/14/1:0)');
    expect(progress?.progress, 0.5);
  });

  test('progress upsert replaces the previous CFI', () async {
    await db.insertBook(
      BooksCompanion.insert(
        id: 'book-2',
        title: 'Book 2',
        author: const Value(''),
        filePath: '/tmp/book2.epub',
        fileSha256: 'def456',
        fileSize: 2048,
        addedAt: DateTime(2026, 1, 1),
      ),
    );

    await db.saveProgress(
      ReadingProgressCompanion.insert(
        bookId: 'book-2',
        cfi: 'epubcfi(/6/2!/4/2/2/1:0)',
        updatedAt: DateTime(2026, 1, 2),
      ),
    );
    await db.saveProgress(
      ReadingProgressCompanion.insert(
        bookId: 'book-2',
        cfi: 'epubcfi(/6/2!/4/2/10/1:4)',
        progress: const Value(0.7),
        updatedAt: DateTime(2026, 1, 3),
      ),
    );

    final progress = await db.progressFor('book-2');
    expect(progress?.cfi, 'epubcfi(/6/2!/4/2/10/1:4)');
    expect(progress?.progress, 0.7);
  });

  test('settings round-trip and font size default', () async {
    expect(await db.setting('reader.font_size'), isNull);
    await db.setSetting('reader.font_size', '22.0');
    expect(await db.setting('reader.font_size'), '22.0');
  });

  test('schema v8 supports ReaderHighlights and Bookmarks with cascade delete', () async {
    await db.insertBook(
      BooksCompanion.insert(
        id: 'book-v8',
        title: 'V8 Book',
        author: const Value('Author'),
        filePath: '/tmp/v8.epub',
        fileSha256: 'v8hash',
        fileSize: 512,
        addedAt: DateTime(2026, 1, 1),
      ),
    );
    final now = DateTime(2026, 2, 1);
    await db.into(db.readerHighlights).insert(
      ReaderHighlightsCompanion.insert(
        id: 'hl-1',
        bookId: 'book-v8',
        chapter: 0,
        startBlock: 1,
        startOffset: 0,
        endBlock: 1,
        endOffset: 10,
        selectedText: 'First line',
        note: const Value('My note'),
        createdAt: now,
        updatedAt: now,
      ),
    );
    await db.into(db.bookmarks).insert(
      BookmarksCompanion.insert(
        id: 'bm-1',
        bookId: 'book-v8',
        chapter: 0,
        block: 2,
        chapterTitle: const Value('Chapter 1'),
        excerpt: const Value('Opening sentence'),
        progress: const Value(0.25),
        createdAt: now,
      ),
    );

    expect((await db.select(db.readerHighlights).get()).length, 1);
    expect((await db.select(db.bookmarks).get()).length, 1);

    await (db.delete(db.books)..where((b) => b.id.equals('book-v8'))).go();
    expect(await db.select(db.readerHighlights).get(), isEmpty);
    expect(await db.select(db.bookmarks).get(), isEmpty);
  });
}
